-- Read-only usage counts for the active text layer.
local U = require("src.core.util")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Repertoire = require("src.fonts.repertoire")
local Transforms = require("src.document.transforms")
local Task = require("src.core.task")
local pc = app.pixelColor
local M = {}

---Create a cooperative scan of visible canvas cells in one text layer.
---@param sprite Sprite Source document.
---@param layer Layer Source text layer.
---@param frame? integer Restrict to one frame, or nil for all frames.
---@return AsemodeTask task Cancelable scan task.
function M.new(sprite, layer, frame)
  return Task.new(function(checkpoint)
    local geometry = Model.geometry(sprite)
    U.check(Model.layerManaged(layer) and layer.sprite == sprite, "Select an Asemode text layer")
    local w, h = geometry.cellWidth, geometry.cellHeight
    local entries, byKey, indices, decoded, masks = {}, {}, {}, {}, {}
    local invalid, visited = 0, 0
    local function indexFor(id)
      local index = indices[id]
      if not index then
        index = Profile.index(sprite, id)
        U.check(index.paint == layer.tileset, "Missing or foreign Asemode paint tileset")
        U.check(
          index.profile.cellWidth == w and index.profile.cellHeight == h,
          "Font profile grid differs from document"
        )
        U.check(
          index.paint.grid.tileSize.width == w and index.paint.grid.tileSize.height == h,
          "Paint tileset dimensions differ from document"
        )
        indices[id] = index
      end
      return index
    end
    local function decode(id, index, value)
      local cacheKey = id .. "\0" .. tostring(value)
      local cached = decoded[cacheKey]
      if cached ~= nil then
        return cached or nil
      end
      local ok, result = pcall(function()
        local meta, flags = Profile.decode(layer, value)
        U.check(meta and Transforms.validFlags(flags), "Invalid tile transform")
        U.check(
          not (w ~= h and pc.tileF(value) & pc.TILE_DFLIP ~= 0),
          "Native diagonal transforms require square cells"
        )
        Repertoire.scalar(meta.glyphKey)
        U.rgba(meta.foregroundRGBA)
        U.rgba(meta.backgroundRGBA)
        U.check(meta.fontProfileId == id, "Foreign font binding")
        local source = index.glyphs[meta.glyphKey]
        U.check(source and source.tile, "Missing glyph mask")
        local tile = index.paint:tile(pc.tileI(value))
        local mask = source.tile.image
        U.check(
          tile.image.width == w and tile.image.height == h and mask.width == w and mask.height == h,
          "Edited tile dimensions"
        )
        local maskKey = id .. "\0" .. meta.glyphKey
        local validMask = masks[maskKey]
        if validMask == nil then
          validMask = source.meta.imageHash == U.hash(mask.bytes, checkpoint)
          masks[maskKey] = validMask
        end
        U.check(
          validMask and meta.imageHash == U.hash(tile.image.bytes, checkpoint),
          "Edited glyph pixels"
        )
        U.check(
          source.meta.schemaVersion == 1
            and (source.meta.renderFallback == nil or source.meta.renderFallback == "space"),
          "Invalid glyph metadata"
        )
        U.check(source.meta.renderFallback ~= "space" or mask:isEmpty(), "Invalid fallback mask")
        return {
          glyph = meta.glyphKey,
          flags = flags,
          fg = meta.foregroundRGBA:lower(),
          bg = meta.backgroundRGBA:lower(),
        }
      end)
      decoded[cacheKey] = ok and result or false
      return decoded[cacheKey] or nil
    end
    for _, cel in ipairs(layer.cels) do
      if not frame or cel.frameNumber == frame then
        local id = Model.celProfileId(sprite, layer, cel)
        local index = indexFor(id)
        U.check(cel.image.colorMode == ColorMode.TILEMAP, "Cel is not a tilemap")
        U.check(
          (cel.position.x - geometry.originX) % w == 0
            and (cel.position.y - geometry.originY) % h == 0,
          "Cel is not aligned to the grid"
        )
        local image = cel.image
        local firstX = math.max(0, -cel.position.x // w)
        local firstY = math.max(0, -cel.position.y // h)
        local lastX = math.min(image.width - 1, (sprite.width - 1 - cel.position.x) // w)
        local lastY = math.min(image.height - 1, (sprite.height - 1 - cel.position.y) // h)
        for y = firstY, lastY do
          for x = firstX, lastX do
            visited = visited + 1
            if visited % 256 == 0 then
              checkpoint()
            end
            local left, top = cel.position.x + x * w, cel.position.y + y * h
            if left < sprite.width and top < sprite.height and left + w > 0 and top + h > 0 then
              local value = image:getPixel(x, y)
              if pc.tileI(value) ~= 0 then
                local cell = decode(id, index, value)
                if cell then
                  local key = cell.glyph .. "\0" .. cell.flags
                  local entry = byKey[key]
                  if not entry then
                    entry = { glyph = cell.glyph, flags = cell.flags, count = 0, colors = {} }
                    byKey[key] = entry
                    entries[#entries + 1] = entry
                  end
                  entry.count = entry.count + 1
                  local colorKey = cell.fg .. cell.bg
                  local colors = entry.colors[colorKey]
                  if not colors then
                    colors = { foregroundRGBA = cell.fg, backgroundRGBA = cell.bg, count = 0 }
                    entry.colors[colorKey] = colors
                  end
                  colors.count = colors.count + 1
                else
                  invalid = invalid + 1
                end
              end
            end
          end
        end
      end
    end
    table.sort(entries, function(a, b)
      if a.count ~= b.count then
        return a.count > b.count
      end
      local ac, bc = utf8.codepoint(a.glyph), utf8.codepoint(b.glyph)
      if ac ~= bc then
        return ac < bc
      end
      return a.flags < b.flags
    end)
    return { entries = entries, invalid = invalid }
  end)
end

---Project a scanned used-glyph result according to orientation and color awareness options.
---@param result? table Raw scan result `{ entries = table[], invalid = integer }`.
---@param mode? table Projection options `{ orientation = boolean, colors = boolean }`.
---@return table projected `{ entries = table[], invalid = integer }`.
function M.project(result, mode)
  local invalid = result and result.invalid or 0
  if not result or type(result.entries) ~= "table" then
    return { entries = {}, invalid = invalid }
  end
  local orientation = not mode or mode.orientation ~= false
  local colors = mode ~= nil and mode.colors == true

  if orientation and not colors then
    local out = {}
    for _, e in ipairs(result.entries) do
      out[#out + 1] = {
        glyph = e.glyph,
        flags = e.flags,
        count = e.count,
      }
    end
    return { entries = out, invalid = invalid }
  end

  local entries, byKey = {}, {}
  local function add(glyph, flags, fg, bg, count)
    local normFg = fg and U.normalizeColorKey(fg) or ""
    local normBg = bg and U.normalizeColorKey(bg) or ""
    local key = glyph
      .. "\0"
      .. (flags ~= nil and tostring(flags) or "*")
      .. "\0"
      .. normFg
      .. "\0"
      .. normBg
    local bucket = byKey[key]
    if not bucket then
      bucket = {
        glyph = glyph,
        flags = flags,
        fg = fg and normFg or nil,
        bg = bg and normBg or nil,
        count = 0,
      }
      byKey[key] = bucket
      entries[#entries + 1] = bucket
    end
    bucket.count = bucket.count + count
  end

  for _, e in ipairs(result.entries) do
    local flags = orientation and (e.flags or 0) or nil
    if colors and type(e.colors) == "table" and next(e.colors) ~= nil then
      for _, c in pairs(e.colors) do
        add(e.glyph, flags, c.foregroundRGBA, c.backgroundRGBA, c.count)
      end
    else
      add(e.glyph, flags, nil, nil, e.count or 0)
    end
  end

  table.sort(entries, function(a, b)
    if a.count ~= b.count then
      return a.count > b.count
    end
    local ac, bc = utf8.codepoint(a.glyph), utf8.codepoint(b.glyph)
    if ac ~= bc then
      return ac < bc
    end
    local af, bf = a.flags or 0, b.flags or 0
    if af ~= bf then
      return af < bf
    end
    if (a.fg or "") ~= (b.fg or "") then
      return (a.fg or "") < (b.fg or "")
    end
    return (a.bg or "") < (b.bg or "")
  end)

  return { entries = entries, invalid = invalid }
end

return M
