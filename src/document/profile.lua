local U = require("src.core.util")
local Repertoire = require("src.fonts.repertoire")
local Base = require("src.document.base")
local Transforms = require("src.document.transforms")
local M = {}
local pc = app.pixelColor
local cached

---Return the cache belonging to a sprite.
---@param sprite Sprite Document to inspect.
---@return table state Profile and paint-variant caches for the sprite.
local function cacheFor(sprite)
  if not cached or cached.sprite ~= sprite then
    cached = { sprite = sprite, profiles = {}, paintVariants = {} }
  end
  return cached
end

---Choose readable primary and secondary glyphs from a profile or font job.
---@param indexOrGlyphs table Stored font profile index or list of glyph records.
---@param includeMissingSecond? boolean Whether to fall back to missing second glyph.
---@return string primary Selected primary glyph key.
---@return string secondary Selected secondary glyph key.
function M.defaultStamps(indexOrGlyphs, includeMissingSecond)
  local available, supported, all = {}, {}, {}
  if indexOrGlyphs.glyphs then
    local index = indexOrGlyphs
    supported, all = index.supportedOrder or {}, index.order or {}
    for _, key in ipairs({ "0", "1" }) do
      local entry = index.glyphs[key]
      available[key] = entry and entry.meta and not entry.meta.renderFallback
    end
  else
    for _, glyph in ipairs(indexOrGlyphs) do
      all[#all + 1] = glyph.glyphKey
      if not glyph.renderFallback then
        available[glyph.glyphKey] = true
        supported[#supported + 1] = glyph.glyphKey
      end
    end
  end
  local primary = available["0"] and "0" or supported[1] or all[1]
  local secondary = available["1"] and "1"
    or supported[2]
    or (includeMissingSecond and all[2])
    or primary
  return primary, secondary
end

---Return the default foreground and background RGBA colors for a font profile.
---@param profile table? Font or tileset profile metadata.
---@return string fg Foreground RGBA color.
---@return string bg Background RGBA color.
function M.defaultStampColors(profile)
  if M.isNativeColor(profile) then
    return "#ffffffff", "#00000000"
  end
  return "#ffffffff", "#000000ff"
end

---Discard the cached font profile index.
function M.invalidate()
  cached = nil
end

---List stored font profiles and their mask tilesets.
---@param sprite Sprite Document to inspect.
---@return table[] profiles Stored profile records.
function M.profiles(sprite)
  local result = {}
  for _, ts in ipairs(sprite.tilesets) do
    local meta = Base.meta(ts)
    if meta.schemaVersion == 1 and meta.role == "masks" then
      local ok, profile = pcall(U.decode, meta.profileJson or "")
      if ok and type(profile) == "table" then
        result[#result + 1] = { id = meta.fontProfileId, profile = profile, masks = ts }
      end
    end
  end
  return result
end

---Build shared metadata for a rendered paint tile.
---@param id string Font profile identifier.
---@param glyph string Glyph key character.
---@param fg string Hexadecimal foreground color in #rrggbbaa format.
---@param bg string Hexadecimal background color in #rrggbbaa format.
---@param orientation? integer Native tile orientation flags.
---@param image Image Rendered tile image.
---@return table metadata Metadata record for the paint tile.
local function paintMeta(id, glyph, fg, bg, orientation, image)
  return {
    schemaVersion = orientation and orientation ~= 0 and 2 or 1,
    fontProfileId = id,
    glyphKey = glyph,
    foregroundRGBA = fg,
    backgroundRGBA = bg,
    orientation = orientation,
    imageHash = U.hash(image.bytes),
  }
end

---Check tile-count and memory limits before adding a paint variant.
---@param count integer Current variant tile count.
---@param cellWidth integer Cell width in pixels.
---@param cellHeight integer Cell height in pixels.
---@return boolean countOk Whether the count is below 65,535 tiles.
---@return boolean bytesOk Whether total memory is below 128 MiB.
function M.checkVariantBudget(count, cellWidth, cellHeight)
  return count < 65535, (count + 1) * cellWidth * cellHeight * 4 < 128 * 1024 * 1024
end

---Bind a text layer to a font profile and its paint tileset.
---@param layer Layer Target text layer.
---@param targetId string Font profile identifier.
---@param targetIndex table Font profile index containing the paint tileset.
function M.bindLayer(layer, targetId, targetIndex)
  layer.tileset = targetIndex.paint
  local metadata = Base.meta(layer)
  metadata.schemaVersion = Base.schemaVersion(layer.sprite) or metadata.schemaVersion
  metadata.fontProfileId = targetId
  Base.setMeta(layer, metadata)
end

---Bind a cel to a profile while preserving other cel properties.
---@param cel Cel Target cel.
---@param targetId string Effective profile identifier.
---@param layerDefaultId string Layer's default profile identifier.
function M.bindCel(cel, targetId, layerDefaultId)
  local metadata = Base.meta(cel)
  if targetId == layerDefaultId then
    metadata.fontProfileId = nil
  else
    metadata.fontProfileId = targetId
  end
  Base.setMeta(cel, metadata)
end

---Resolve a font profile from its tileset metadata without reading tile entries.
---@param sprite Sprite Document containing the profile.
---@param profileId string Font profile identifier.
---@return table binding Font profile and its mask and paint tilesets.
function M.binding(sprite, profileId)
  local state = cacheFor(sprite)
  if state.profiles[profileId] then
    return state.profiles[profileId]
  end
  local result = { sprite = sprite, id = profileId }
  local version = Base.schemaVersion(sprite)
  local paintCount = 0
  for _, ts in ipairs(sprite.tilesets) do
    local meta = Base.meta(ts)
    if meta.schemaVersion == 1 and meta.fontProfileId == profileId then
      if meta.role == "masks" then
        result.masks = ts
        result.profile = U.decode(meta.profileJson)
      elseif meta.role == "paint" and version == 1 then
        result.paint = ts
      end
    end
  end
  if version == 2 then
    result.paint, paintCount = Base.sharedPaintTileset(sprite)
    U.check(not paintCount, "Document has more than one shared paint tileset")
  end
  U.check(
    result.masks and result.paint and result.profile,
    "Font data is incomplete. Try undoing recent edits or restoring an earlier .aseprite file."
  )
  state.profiles[profileId] = result
  return result
end

---Build or reuse the glyph index for a profile.
---@param sprite Sprite Document containing the profile.
---@param profileId string Font profile identifier.
---@return table index Cached font profile index.
function M.index(sprite, profileId)
  local result = M.binding(sprite, profileId)
  if result.glyphs then
    return result
  end
  result.glyphs, result.order, result.supportedOrder, result.missingOrder = {}, {}, {}, {}
  for i = 1, #result.masks - 1 do
    local tile = result.masks:tile(i)
    local meta = Base.meta(tile)
    if meta.glyphKey then
      result.glyphs[meta.glyphKey] = { tile = tile, meta = meta }
      result.order[#result.order + 1] = meta.glyphKey
      local order = meta.renderFallback == "space" and result.missingOrder or result.supportedOrder
      order[#order + 1] = meta.glyphKey
    end
  end
  table.sort(result.missingOrder, function(a, b)
    return utf8.codepoint(a) < utf8.codepoint(b)
  end)
  return result
end

---Index paint variants the first time a caller needs to resolve a tile by stamp.
---@param index table Font profile index.
---@return table variants Tile indices keyed by glyph, colors, and orientation.
function M.paintVariants(index)
  if not index.variants then
    local state = cacheFor(index.sprite)
    local byProfile = state.paintVariants[index.paint]
    if not byProfile then
      byProfile = {}
      for i = 1, #index.paint - 1 do
        local meta = Base.meta(index.paint:tile(i))
        local profileId = meta.fontProfileId
        if profileId and meta.glyphKey and meta.foregroundRGBA and meta.backgroundRGBA then
          local variants = byProfile[profileId]
          if not variants then
            variants = {}
            byProfile[profileId] = variants
          end
          variants[U.key(
            meta.glyphKey,
            meta.foregroundRGBA,
            meta.backgroundRGBA,
            meta.orientation or 0
          )] =
            i
        end
      end
      state.paintVariants[index.paint] = byProfile
    end
    index.variants = byProfile[index.id] or {}
  end
  return index.variants
end

---Compare nested profile values used by profile reuse.
---@param first any First value.
---@param second any Second value.
---@return boolean equal Whether the values match exactly.
local function sameValue(first, second)
  if type(first) ~= type(second) then
    return false
  end
  if type(first) ~= "table" then
    return first == second
  end
  for key, value in pairs(first) do
    if not sameValue(value, second[key]) then
      return false
    end
  end
  for key in pairs(second) do
    if first[key] == nil then
      return false
    end
  end
  return true
end

---Resolve a stable source identity for a stored or prepared profile.
---@param profile AsemodeFontProfile Profile to inspect.
---@return string? identity Source identity, or nil when no stable identity exists.
local function profileIdentity(profile)
  local portable = profile.portableFont or profile.portableTileset
  if portable and portable.id then
    return tostring(profile.kind) .. "\0portable\0" .. tostring(portable.id)
  end
  local source = profile.source
  if source then
    return table.concat({
      tostring(source.kind or ""),
      tostring(source.id or ""),
      tostring(source.sha256 or ""),
    }, "\0")
  end
end

---Find an installed profile with the same renderer settings and source identity.
---@param sprite Sprite Document to inspect.
---@param jobProfile AsemodeFontProfile Prepared profile metadata.
---@return string? profileId Matching installed profile identifier.
function M.findMatching(sprite, jobProfile)
  local identity = profileIdentity(jobProfile)
  if not identity then
    return nil
  end
  local keys = {
    "kind",
    "cellWidth",
    "cellHeight",
    "colorMode",
    "maskMode",
    "pixelSize",
    "originX",
    "baseline",
    "scale",
    "advance",
  }
  for _, entry in ipairs(M.profiles(sprite)) do
    if profileIdentity(entry.profile) == identity then
      local matches = true
      for _, key in ipairs(keys) do
        if not sameValue(entry.profile[key], jobProfile[key]) then
          matches = false
          break
        end
      end
      if matches then
        return entry.id
      end
    end
  end
end

---Append or improve canonical glyph masks in an installed profile.
---@param sprite Sprite Document containing the profile.
---@param id string Installed profile identifier.
---@param job AsemodeFontJob Prepared source glyphs and masks.
local function mergeMasks(sprite, id, job)
  local index = M.index(sprite, id)
  local additions, upgraded = {}, {}
  for i, glyph in ipairs(job.glyphs) do
    local existing = index.glyphs[glyph.glyphKey]
    if not existing or (existing.meta.renderFallback == "space" and not glyph.renderFallback) then
      additions[#additions + 1] = { glyph = glyph, image = job.masks[i], existing = existing }
      if existing and existing.meta.renderFallback == "space" and not glyph.renderFallback then
        upgraded[glyph.glyphKey] = true
      end
    end
  end
  for _, addition in ipairs(additions) do
    local tile = addition.existing and addition.existing.tile or sprite:newTile(index.masks)
    tile.image = addition.image
    Base.setMeta(tile, Repertoire.metadata(addition.glyph, tile.image))
  end
  if #additions > 0 then
    M.invalidate()
    if next(upgraded) then
      index = M.index(sprite, id)
      for i = 1, #index.paint - 1 do
        local tile = index.paint:tile(i)
        local metadata = Base.meta(tile)
        local glyph = metadata.glyphKey
        if
          metadata.fontProfileId == id
          and upgraded[glyph]
          and metadata.foregroundRGBA
          and metadata.backgroundRGBA
        then
          local source = index.glyphs[glyph]
          local orientation = metadata.orientation or 0
          tile.image = M.renderVariantImage(
            index.profile,
            source.tile.image,
            metadata.foregroundRGBA,
            metadata.backgroundRGBA,
            orientation
          )
          Base.setMeta(
            tile,
            paintMeta(
              id,
              glyph,
              metadata.foregroundRGBA,
              metadata.backgroundRGBA,
              orientation ~= 0 and orientation or nil,
              tile.image
            )
          )
        end
      end
      M.invalidate()
    end
  end
end

---Install a completed font job and optional paint variants in the document.
---@param sprite Sprite Destination document.
---@param job AsemodeFontJob Completed font job.
---@param allowClipping boolean Whether clipped glyphs are approved.
---@param variants? table[] Prepared paint variants.
---@return string id Installed or reused profile identifier.
---@return table<integer, integer> variantTileIndices Prepared variant index to paint tile index.
function M.install(sprite, job, allowClipping, variants)
  local geometry = Base.geometry(sprite)
  U.check(job.position == #job.glyphs, "Font import is not complete")
  U.check(
    job.profile.cellWidth == geometry.cellWidth and job.profile.cellHeight == geometry.cellHeight,
    "Font cell size differs from the document. Fit it to the document grid or use Regrid."
  )
  U.check(
    job.profile.clippedGlyphs == 0 or allowClipping,
    "Glyphs would be clipped; confirm clipping in the preview"
  )
  local version = Base.schemaVersion(sprite)
  U.check(version == 1 or version == 2, "Initialize the Asemode document before installing fonts")
  local id = (version == 2 and M.findMatching(sprite, job.profile)) or tostring(Uuid())
  local reused = false
  for _, entry in ipairs(M.profiles(sprite)) do
    if entry.id == id then
      reused = true
      break
    end
  end
  local variantTileIndices = {}
  app.transaction("Import Asemode Font", function()
    if reused then
      mergeMasks(sprite, id, job)
    else
      local profile = U.copy(job.profile)
      profile.id = id
      local masks =
        sprite:newTileset(Grid({ 0, 0, geometry.cellWidth, geometry.cellHeight }), #job.glyphs + 1)
      masks.name = "Asemode masks: " .. profile.name
      Base.setMeta(masks, {
        schemaVersion = 1,
        fontProfileId = id,
        role = "masks",
        profileJson = json.encode(profile),
      })
      for i, glyph in ipairs(job.glyphs) do
        local tile = masks:tile(i)
        tile.image = job.masks[i]
        Base.setMeta(tile, Repertoire.metadata(glyph, tile.image))
      end
    end

    local paint
    if version == 2 then
      local duplicate
      paint, duplicate = Base.sharedPaintTileset(sprite)
      U.check(not duplicate, "Document has more than one shared paint tileset")
      if not paint then
        paint = Base.createSharedPaint(sprite, geometry.cellWidth, geometry.cellHeight)
      end
      for i, variant in ipairs(variants or {}) do
        if reused then
          variantTileIndices[i] = M.variant(
            sprite,
            id,
            variant.glyphKey,
            variant.foregroundRGBA,
            variant.backgroundRGBA,
            variant.orientation
          )
        else
          local countOk, bytesOk =
            M.checkVariantBudget(#paint - 1, geometry.cellWidth, geometry.cellHeight)
          U.check(countOk, "Font has 65535 color variants; use a new font profile")
          U.check(bytesOk, "Paint tiles exceed 128 MiB; use a smaller cell size or fewer colors")
          local tile = sprite:newTile(paint)
          tile.image = variant.image
          Base.setMeta(
            tile,
            paintMeta(
              id,
              variant.glyphKey,
              variant.foregroundRGBA,
              variant.backgroundRGBA,
              variant.orientation,
              tile.image
            )
          )
          variantTileIndices[i] = tile.index
        end
      end
    else
      -- A Schema v1 profile cannot be indexed until its paint tileset exists.
      -- Use the completed job metadata while creating that first tileset.
      local profile = U.copy(job.profile)
      profile.id = id
      paint = sprite:newTileset(
        Grid({ 0, 0, geometry.cellWidth, geometry.cellHeight }),
        1 + #(variants or {})
      )
      paint.name = "Asemode paint: " .. profile.name
      Base.setMeta(paint, { schemaVersion = 1, fontProfileId = id, role = "paint" })
      for i, variant in ipairs(variants or {}) do
        local tile = paint:tile(i)
        tile.image = variant.image
        Base.setMeta(
          tile,
          paintMeta(
            id,
            variant.glyphKey,
            variant.foregroundRGBA,
            variant.backgroundRGBA,
            variant.orientation,
            tile.image
          )
        )
        variantTileIndices[i] = tile.index
      end
    end
  end)
  M.invalidate()
  return id, variantTileIndices
end

---Composite foreground and background colors through a glyph mask.
---@param mask Image Glyph alpha mask.
---@param fg string Foreground RGBA color.
---@param bg string Background RGBA color.
---@param checkpoint? fun() Cooperative callback invoked per row.
---@return Image image Colorized glyph image.
function M.colorize(mask, fg, bg, checkpoint)
  local fr, fgc, fb, fa = U.rgba(fg)
  local br, bgc, bb, ba = U.rgba(bg)
  local image = Image(mask.width, mask.height, ColorMode.RGB)
  for y = 0, image.height - 1 do
    if checkpoint then
      checkpoint()
    end
    for x = 0, image.width - 1 do
      local coverage = pc.rgbaA(mask:getPixel(x, y)) / 255
      local alpha = coverage * fa / 255
      local bgAlpha = ba / 255 * (1 - alpha)
      local outAlpha = alpha + bgAlpha
      ---Blend single color channel components with alpha coverage.
      ---@param f integer Foreground color channel value (0-255).
      ---@param b integer Background color channel value (0-255).
      ---@return integer blended Blended channel value.
      local function channel(f, b)
        return outAlpha == 0 and 0 or math.floor((f * alpha + b * bgAlpha) / outAlpha + 0.5)
      end
      image:drawPixel(
        x,
        y,
        pc.rgba(
          channel(fr, br),
          channel(fgc, bgc),
          channel(fb, bb),
          math.floor(outAlpha * 255 + 0.5)
        )
      )
    end
  end
  return image
end

-- Explicit new character requests may extend a profile; broken stored references may not.
---Add fallback masks for requested characters missing from a profile.
---@param sprite Sprite Document containing the profile.
---@param id string Font profile identifier.
---@param keys string|string[] Requested characters.
---@return string[] missing Added fallback character keys.
function M.ensureCharacters(sprite, id, keys)
  local index = M.index(sprite, id)
  local missing = Repertoire.missing(index.glyphs, keys)
  Repertoire.budget(index.profile, #index.order + #missing)
  if #missing == 0 then
    return missing
  end
  local wanted = {}
  for _, key in ipairs(missing) do
    wanted[key] = true
  end
  for i = 1, #index.paint - 1 do
    local metadata = Base.meta(index.paint:tile(i))
    U.check(
      metadata.fontProfileId ~= id or not wanted[metadata.glyphKey],
      "A stored tile has no matching glyph. Try undoing recent edits or restoring an earlier .aseprite file."
    )
  end
  app.transaction("Prepare Missing Asemode Characters", function()
    for _, key in ipairs(missing) do
      local glyph = Repertoire.fallback(key, index.profile)
      local tile = sprite:newTile(index.masks)
      tile.image = Image(index.profile.cellWidth, index.profile.cellHeight, ColorMode.RGB)
      Base.setMeta(tile, Repertoire.metadata(glyph, tile.image))
    end
  end)
  M.invalidate()
  return missing
end

---Return whether a profile uses native full-color RGBA tiles instead of monochrome color remapping.
---@param profile? AsemodeFontProfile Font or tileset profile.
---@return boolean native True when profile is a native-color tileset.
function M.isNativeColor(profile)
  return type(profile) == "table" and profile.kind == "tileset" and profile.colorMode == "native"
end

---Render a paint variant image from a canonical mask/tile image, orientation, and colors.
---@param profile AsemodeFontProfile Font or tileset profile.
---@param mask Image Canonical glyph mask or native RGBA tile image.
---@param fg string Foreground RGBA hex color.
---@param bg string Background RGBA hex color.
---@param orientation? integer Native tile orientation flags.
---@param checkpoint? fun() Cooperative progress callback.
---@return Image image Rendered paint tile image.
function M.renderVariantImage(profile, mask, fg, bg, orientation, checkpoint)
  local oriented = orientation
      and orientation ~= 0
      and Transforms.renderMask(mask, orientation, checkpoint)
    or mask
  if M.isNativeColor(profile) then
    return oriented == mask and mask:clone() or oriented
  end
  return M.colorize(oriented, fg, bg, checkpoint)
end

---Find or create a colorized glyph variant in the profile paint tileset.
---@param sprite Sprite Document containing the profile.
---@param id string Font profile identifier.
---@param glyph string Unicode character.
---@param fg string Foreground RGBA color.
---@param bg string Background RGBA color.
---@param orientation? integer Baked transform flags.
---@return integer index Paint tile index.
function M.variant(sprite, id, glyph, fg, bg, orientation)
  orientation = orientation or 0
  local index = M.index(sprite, id)
  if M.isNativeColor(index.profile) then
    fg, bg = "#ffffffff", "#00000000"
  end
  Repertoire.scalar(glyph)
  local source = index.glyphs[glyph]
  if not source then
    local result
    app.transaction("Prepare Asemode Stamp", function()
      M.ensureCharacters(sprite, id, { glyph })
      result = M.variant(sprite, id, glyph, fg, bg, orientation)
    end)
    return result
  end
  if Base.meta(source.tile).glyphKey ~= glyph then
    M.invalidate()
    return M.variant(sprite, id, glyph, fg, bg, orientation)
  end
  U.check(
    source.meta.imageHash == U.hash(source.tile.image.bytes),
    "Canonical glyph was edited. Restore the font before creating variants."
  )
  local key = U.key(glyph, fg, bg, orientation)
  local variants = M.paintVariants(index)
  local paintVariants = cacheFor(sprite).paintVariants[index.paint]
  if variants[key] then
    local candidate = index.paint:tile(variants[key])
    local meta = candidate and Base.meta(candidate)
    if
      not meta
      or meta.glyphKey ~= glyph
      or meta.foregroundRGBA ~= fg
      or meta.backgroundRGBA ~= bg
      or (meta.orientation or 0) ~= orientation
    then
      M.invalidate()
      return M.variant(sprite, id, glyph, fg, bg, orientation)
    end
    U.check(
      meta.imageHash == U.hash(candidate.image.bytes),
      "Selected tile was edited. Try undoing the pixel edit or restoring an earlier .aseprite file."
    )
    return variants[key]
  end
  local countOk, bytesOk =
    M.checkVariantBudget(#index.paint - 1, index.profile.cellWidth, index.profile.cellHeight)
  U.check(countOk, "Font has 65535 color variants; use a new font profile")
  U.check(bytesOk, "Paint tiles exceed 128 MiB; use a smaller cell size or fewer colors")
  local image = M.renderVariantImage(index.profile, source.tile.image, fg, bg, orientation)
  local tile
  app.transaction("Prepare Asemode Stamp", function()
    tile = sprite:newTile(index.paint)
    tile.image = image
    Base.setMeta(
      tile,
      paintMeta(id, glyph, fg, bg, orientation ~= 0 and orientation or nil, tile.image)
    )
  end)
  -- Sprite change events can invalidate the cache during the transaction. Reuse
  -- the existing shared index and add this tile without rescanning the tileset.
  variants[key] = tile.index
  local state = cacheFor(sprite)
  state.profiles[id] = index
  paintVariants[id] = variants
  state.paintVariants[index.paint] = paintVariants
  index.variants = variants
  return tile.index
end

---Create a native tile value with an orientation appropriate to cell shape.
---@param sprite Sprite Document containing the profile.
---@param id string Font profile identifier.
---@param glyph string Unicode character.
---@param fg string Foreground RGBA color.
---@param bg string Background RGBA color.
---@param flags integer Native orientation flags.
---@return integer tile Encoded native tile value.
function M.orientedTile(sprite, id, glyph, fg, bg, flags)
  return pc.tile(M.variant(sprite, id, glyph, fg, bg, flags), 0)
end

---Read and validate metadata and transform flags from a native tile value.
---@param layer Layer Text tilemap layer.
---@param value integer Encoded native tile value.
---@return table? metadata Tile metadata, or nil for an empty tile.
---@return integer flags Decoded orientation flags.
function M.decode(layer, value)
  local ti, flags = pc.tileI(value), pc.tileF(value)
  if ti == 0 then
    return nil, flags
  end
  local tile = layer.tileset:tile(ti)
  U.check(tile, "Tile reference is out of range")
  local meta = Base.meta(tile)
  U.check(
    (meta.schemaVersion == 1 or meta.schemaVersion == 2)
      and meta.glyphKey
      and meta.foregroundRGBA
      and meta.backgroundRGBA,
    "Unknown tile " .. ti .. ". Try undoing recent edits or restoring an earlier .aseprite file."
  )
  if meta.schemaVersion == 2 then
    U.check(
      Transforms.validFlags(meta.orientation) and meta.orientation ~= 0,
      "Invalid tile orientation"
    )
    U.check(flags & pc.TILE_DFLIP == 0, "Diagonal native flags are unsupported on oriented tiles")
    flags = meta.orientation ~ flags
  end
  return meta, flags
end

return M
