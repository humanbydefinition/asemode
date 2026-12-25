local U = require("src.core.util")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Validate = require("src.document.validate")
local Repertoire = require("src.fonts.repertoire")
local Loader = require("src.fonts.loader")
local Metrics = require("src.core.metrics")
local M = {}

---Calculate the grid column and row coordinates of a selection's top-left bounds.
---@param selection Selection Aseprite selection.
---@param geometry table Grid geometry containing originX, originY, cellWidth, cellHeight.
---@return integer col Top-left column index.
---@return integer row Top-left row index.
local function origin(selection, geometry)
  local bounds = selection.bounds
  return (bounds.x - geometry.originX) // geometry.cellWidth,
    (bounds.y - geometry.originY) // geometry.cellHeight
end

---Check whether a grid cell's on-canvas center lies inside the active selection.
---@param sprite Sprite Document containing the cell.
---@param geometry table Grid geometry.
---@param col integer Grid column index.
---@param row integer Grid row index.
---@param selection Selection Aseprite selection.
---@return boolean selected True when the cell center is contained in the selection.
local function isGridCellSelected(sprite, geometry, col, row, selection)
  local x = geometry.originX + col * geometry.cellWidth
  local y = geometry.originY + row * geometry.cellHeight
  local left, top = math.max(0, x), math.max(0, y)
  local right = math.min(sprite.width, x + geometry.cellWidth)
  local bottom = math.min(sprite.height, y + geometry.cellHeight)
  return right > left
    and bottom > top
    and not selection.isEmpty
    and selection:contains((left + right) // 2, (top + bottom) // 2)
end

---Check whether any on-canvas pixel inside a grid cell is contained in the selection mask.
---@param sprite Sprite Document containing the cell.
---@param geometry table Grid geometry.
---@param col integer Grid column index.
---@param row integer Grid row index.
---@param selection Selection Aseprite selection.
---@param bounds Rectangle|table Selection bounding rectangle.
---@return boolean intersects True when at least one on-canvas pixel of the cell is selected.
local function cellIntersectsSelection(sprite, geometry, col, row, selection, bounds)
  if selection.isEmpty then
    return false
  end
  local x = geometry.originX + col * geometry.cellWidth
  local y = geometry.originY + row * geometry.cellHeight
  local left = math.max(0, x, bounds.x)
  local top = math.max(0, y, bounds.y)
  local right = math.min(sprite.width, x + geometry.cellWidth, bounds.x + bounds.width)
  local bottom = math.min(sprite.height, y + geometry.cellHeight, bounds.y + bounds.height)
  for py = top, bottom - 1 do
    for px = left, right - 1 do
      if selection:contains(px, py) then
        return true
      end
    end
  end
  return false
end

---Capture semantic cell data, independent of source sprite and tile indices.
---Includes both occupied Asemode cells and selected empty space.
---@param sprite Sprite Source document.
---@param layer Layer Source text layer.
---@param frame Frame|integer Source frame or frame number.
---@param selection Selection Selection containing cells to copy.
---@return table clipboard Captured cells and anchor coordinates.
function M.copy(sprite, layer, frame, selection)
  U.check(selection and not selection.isEmpty, "Select the cells to copy first")
  Model.editable(sprite, layer)
  Validate.requireValid(sprite, layer)
  local g = Model.geometry(sprite)
  local extent = Model.coverage(sprite, g)
  local col, row = origin(selection, g)
  local bounds = selection.bounds
  local cel = layer:cel(U.frameNumber(frame))
  local celCol, celRow
  if cel then
    celCol, celRow = Model.celOrigin(cel, g)
  end

  ---Read an occupied or empty clipboard cell entry at grid coordinates.
  ---@param gx integer Grid column index.
  ---@param gy integer Grid row index.
  ---@return table entry Semantic cell entry or empty marker.
  local function readCell(gx, gy)
    if cel then
      local px, py = gx - celCol, gy - celRow
      if px >= 0 and px < cel.image.width and py >= 0 and py < cel.image.height then
        local meta, flags = Profile.decode(layer, cel.image:getPixel(px, py))
        if meta then
          return {
            col = gx - col,
            row = gy - row,
            glyph = meta.glyphKey,
            fg = meta.foregroundRGBA,
            bg = meta.backgroundRGBA,
            flags = flags or 0,
          }
        end
      end
    end
    return {
      col = gx - col,
      row = gy - row,
      empty = true,
    }
  end

  local firstCol = math.max(extent.firstCol, (bounds.x - g.originX) // g.cellWidth)
  local lastCol = math.min(
    extent.firstCol + extent.columns - 1,
    (bounds.x + bounds.width - 1 - g.originX) // g.cellWidth
  )
  local firstRow = math.max(extent.firstRow, (bounds.y - g.originY) // g.cellHeight)
  local lastRow = math.min(
    extent.firstRow + extent.rows - 1,
    (bounds.y + bounds.height - 1 - g.originY) // g.cellHeight
  )

  local result = { col = col, row = row, cells = {} }
  for gy = firstRow, lastRow do
    for gx = firstCol, lastCol do
      if isGridCellSelected(sprite, g, gx, gy, selection) then
        result.cells[#result.cells + 1] = readCell(gx, gy)
      end
    end
  end

  -- Support sub-cell or irregular selections that intersect the canvas without covering a cell center.
  if #result.cells == 0 and firstCol <= lastCol and firstRow <= lastRow then
    for gy = firstRow, lastRow do
      for gx = firstCol, lastCol do
        if cellIntersectsSelection(sprite, g, gx, gy, selection, bounds) then
          result.cells[#result.cells + 1] = readCell(gx, gy)
        end
      end
    end
  end

  return result
end

---Check whether a grid coordinate lies inside the sprite canvas extent.
---@param x integer Grid column index.
---@param y integer Grid row index.
---@param extent table Canvas grid extent `{ firstCol, firstRow, columns, rows }`.
---@return boolean inside True when `(x, y)` is inside the canvas extent.
local function inExtent(x, y, extent)
  return x >= extent.firstCol
    and x < extent.firstCol + extent.columns
    and y >= extent.firstRow
    and y < extent.firstRow + extent.rows
end

---Prepare the target cells and any font masks without changing the document.
---Cells that extend past the canvas extent are naturally clipped.
---@param sprite Sprite Destination document.
---@param layer Layer Destination text layer.
---@param frame Frame|integer Target frame or frame number.
---@param selection? Selection Target paste selection or anchor.
---@param clipboard table Copied clipboard payload.
---@param resolve? fun(id: string, digest: string): table User font resource resolver.
---@return table prepared Staged write operations, additions, and missing counts.
function M.prepare(sprite, layer, frame, selection, clipboard, resolve)
  U.check(clipboard and type(clipboard.cells) == "table", "Copy Asemode cells first")
  local id = Model.editable(sprite, layer, frame)
  Validate.requireValid(sprite, layer)
  local g, extent = Model.geometry(sprite), Model.coverage(sprite)
  local col, row = clipboard.col, clipboard.row
  if selection and not selection.isEmpty then
    col, row = origin(selection, g)
  end
  local index, keys, unseen, visibleCells = Profile.index(sprite, id), {}, {}, {}
  for _, cell in ipairs(clipboard.cells) do
    local x, y = col + cell.col, row + cell.row
    if inExtent(x, y, extent) then
      visibleCells[#visibleCells + 1] = { cell = cell, x = x, y = y }
      if
        not cell.empty
        and cell.glyph ~= " "
        and not index.glyphs[cell.glyph]
        and not unseen[cell.glyph]
      then
        unseen[cell.glyph] = true
        keys[#keys + 1] = cell.glyph
      end
    end
  end
  local additions, resolved = {}, {}
  if #keys > 0 and index.profile.kind == "truetype" then
    local p = index.profile
    local job = Loader.fromProfile(p, {
      pixelSize = p.pixelSize,
      cellWidth = p.cellWidth,
      cellHeight = p.cellHeight,
      characters = table.concat(index.order),
    }, resolve)
    Loader.ensureCharacters(job, keys)
    -- Keep the destination's existing layout even when its stored repertoire
    -- was extended with fallback characters after the font was imported.
    local advance = p.advance
    for _, key in ipairs(advance and {} or index.supportedOrder) do
      local meta = index.glyphs[key].meta
      if
        type(meta.advance) == "number"
        and meta.advance ~= 0
        and type(meta.offsetX) == "number"
      then
        advance = 2 * meta.offsetX + meta.advance * p.scale
        break
      end
    end
    advance = advance or p.cellWidth
    for _, glyph in ipairs(job.glyphs) do
      if unseen[glyph.glyphKey] and not glyph.renderFallback and advance then
        glyph.offsetX = Metrics.offsetX({ advance = advance, scale = p.scale }, glyph)
      end
    end
    job.profile.originX, job.profile.baseline, job.profile.scale = p.originX, p.baseline, p.scale
    job:finish()
    for i, glyph in ipairs(job.glyphs) do
      if unseen[glyph.glyphKey] then
        resolved[glyph.glyphKey] = not glyph.renderFallback
        if not glyph.renderFallback then
          additions[#additions + 1] = { glyph = glyph, image = job.masks[i] }
        end
      end
    end
  end
  local writes, missing = {}, 0
  for _, entryData in ipairs(visibleCells) do
    local cell = entryData.cell
    if cell.empty then
      writes[#writes + 1] = {
        col = entryData.x,
        row = entryData.y,
        empty = true,
      }
    else
      local entry = index.glyphs[cell.glyph]
      local supported = cell.glyph == " "
        or entry and entry.meta.renderFallback ~= "space"
        or resolved[cell.glyph]
      if not supported then
        missing = missing + 1
      end
      writes[#writes + 1] = {
        col = entryData.x,
        row = entryData.y,
        glyph = supported and cell.glyph or " ",
        fg = cell.fg,
        bg = cell.bg,
        flags = cell.flags,
      }
    end
  end
  local needsSpace = false
  for _, cell in ipairs(writes) do
    needsSpace = needsSpace or (not cell.empty and cell.glyph == " ")
  end
  Repertoire.budget(
    index.profile,
    #index.order + #additions + (needsSpace and not index.glyphs[" "] and 1 or 0)
  )
  return {
    sprite = sprite,
    layer = layer,
    frame = U.frameNumber(frame),
    id = id,
    geometry = g,
    extent = extent,
    writes = writes,
    additions = additions,
    missing = missing,
    needsSpace = needsSpace,
  }
end

---Commit a prepared paste as one undoable operation.
---@param prepared table Staged paste operations returned by prepare.
function M.apply(prepared)
  local sprite, layer, g, extent =
    prepared.sprite, prepared.layer, prepared.geometry, prepared.extent
  U.check(
    app.sprite == sprite and app.layer == layer and app.frame.frameNumber == prepared.frame,
    "The destination changed; paste again"
  )
  Model.editable(sprite, layer, prepared.frame)
  Validate.requireValid(sprite, layer)
  local current = Model.geometry(sprite)
  U.check(
    current.cellWidth == g.cellWidth
      and current.cellHeight == g.cellHeight
      and current.originX == g.originX
      and current.originY == g.originY,
    "The destination grid changed; paste again"
  )
  U.check(
    Model.celProfileId(sprite, layer, prepared.frame) == prepared.id,
    "The destination font changed; paste again"
  )
  if #prepared.writes == 0 then
    return
  end
  local hasOccupiedWrite = false
  for _, cell in ipairs(prepared.writes) do
    if not cell.empty then
      hasOccupiedWrite = true
      break
    end
  end
  if not hasOccupiedWrite and not layer:cel(prepared.frame) then
    return
  end
  local image, cel, minX, minY = Model.expandTilemapCel(
    sprite,
    layer,
    prepared.frame,
    g,
    extent.firstCol,
    extent.firstRow,
    extent.columns,
    extent.rows
  )
  local ok, problem = pcall(app.transaction, "Paste Asemode Cells", function()
    local index = Profile.index(sprite, prepared.id)
    for _, item in ipairs(prepared.additions) do
      local tile = sprite:newTile(index.masks)
      tile.image = item.image
      Model.setMeta(tile, Repertoire.metadata(item.glyph, tile.image))
    end
    Profile.invalidate()
    if prepared.needsSpace then
      Profile.ensureCharacters(sprite, prepared.id, { " " })
    end
    for _, cell in ipairs(prepared.writes) do
      local value = cell.empty and 0
        or Profile.orientedTile(sprite, prepared.id, cell.glyph, cell.fg, cell.bg, cell.flags)
      image:drawPixel(cell.col - minX, cell.row - minY, value)
    end
    local position = Point(g.originX + minX * g.cellWidth, g.originY + minY * g.cellHeight)
    if cel then
      cel.image = image
      cel.position = position
    else
      sprite:newCel(layer, prepared.frame, image, position)
    end
  end)
  Profile.invalidate()
  if not ok then
    error(problem, 0)
  end
end

return M
