local U = require("src.core.util")
local M = {}

---Return whether Asemode can read a document schema version.
---@param version any Schema version stored in Aseprite properties.
---@return boolean supported Whether the version is supported.
function M.supportedSchema(version)
  return version == 1 or version == 2
end

---Read a supported Asemode schema version from a sprite.
---@param sprite Sprite? Candidate document.
---@return integer? version Supported schema version, or nil when absent or unsupported.
function M.schemaVersion(sprite)
  if not (sprite and sprite.isValid) then
    return nil
  end
  local version = M.meta(sprite).schemaVersion
  return M.supportedSchema(version) and version or nil
end

---Copy the Asemode property namespace from a host object.
---@param object any Aseprite object supporting properties.
---@return table metadata Copy of its Asemode metadata.
function M.meta(object)
  local result = {}
  for k, v in pairs(object.properties("asemode")) do
    result[k] = v
  end
  return result
end

---Replace the Asemode property namespace on a host object.
---@param object any Aseprite object supporting properties.
---@param value table Metadata to persist.
function M.setMeta(object, value)
  object.properties("asemode", value)
end

---Check whether a valid sprite has a supported Asemode schema.
---@param sprite Sprite? Sprite to inspect.
---@return boolean? managed True for a managed sprite; nil when absent.
function M.managed(sprite)
  return sprite and sprite.isValid and M.supportedSchema(M.meta(sprite).schemaVersion)
end

---Check whether a tilemap layer has a supported Asemode schema.
---@param layer Layer? Layer to inspect.
---@return boolean? managed True for a managed layer; nil when absent.
function M.layerManaged(layer)
  return layer and layer.isTilemap and M.supportedSchema(M.meta(layer).schemaVersion)
end

---Read and validate the grid geometry of a managed RGB document.
---@param sprite Sprite Managed sprite.
---@return table geometry Document metadata containing validated grid dimensions and origin.
function M.geometry(sprite)
  U.check(M.managed(sprite), "Open an Asemode document or create one first")
  local d = M.meta(sprite)
  U.check(sprite.colorMode == ColorMode.RGB, "Asemode requires an RGBA document")
  U.integer(d.cellWidth, "Stored cell width", 1, 512)
  U.integer(d.cellHeight, "Stored cell height", 1, 512)
  U.integer(d.originX, "Stored grid origin X", -65535, 65535)
  U.integer(d.originY, "Stored grid origin Y", -65535, 65535)
  return d
end

---Return the grid coordinates of a tilemap cel's origin.
---@param cel Cel Tilemap cel to locate.
---@param geometry table Grid geometry containing originX, originY, cellWidth, cellHeight.
---@return integer col Grid column index.
---@return integer row Grid row index.
function M.celOrigin(cel, geometry)
  return (cel.position.x - geometry.originX) // geometry.cellWidth,
    (cel.position.y - geometry.originY) // geometry.cellHeight
end

-- Includes every cell with a nonempty intersection with the canvas.
---Calculate grid cells that intersect the sprite canvas.
---@param sprite Sprite Document whose canvas is measured.
---@param geometry table? Grid geometry; defaults to the document metadata.
---@return table coverage First row and column, dimensions, and partial-cell flag.
function M.coverage(sprite, geometry)
  local g = geometry or M.geometry(sprite)
  local firstCol, firstRow = -g.originX // g.cellWidth, -g.originY // g.cellHeight
  local lastCol = (sprite.width - 1 - g.originX) // g.cellWidth
  local lastRow = (sprite.height - 1 - g.originY) // g.cellHeight
  local columns, rows = lastCol - firstCol + 1, lastRow - firstRow + 1
  U.check(
    columns <= 4096 and rows <= 4096 and columns * rows <= 4 * 1024 * 1024,
    "Visible Textmode grid exceeds the supported cell limits"
  )
  return {
    firstCol = firstCol,
    firstRow = firstRow,
    columns = columns,
    rows = rows,
    partial = (
      g.originX + firstCol * g.cellWidth ~= 0
      or g.originY + firstRow * g.cellHeight ~= 0
      or g.originX + (lastCol + 1) * g.cellWidth ~= sprite.width
      or g.originY + (lastRow + 1) * g.cellHeight ~= sprite.height
    ),
  }
end

---List non-group layers recursively in document order.
---@param sprite Sprite Document to inspect.
---@return Layer[] layers Flattened layer list.
function M.layers(sprite)
  local result = {}
  ---Recursively collect leaf layers from a layer list.
  ---@param layers Layer[] List of layers or groups to traverse.
  local function walk(layers)
    for _, layer in ipairs(layers) do
      if layer.isGroup then
        walk(layer.layers)
      else
        result[#result + 1] = layer
      end
    end
  end
  walk(sprite.layers)
  return result
end

---Find the sprite-wide Schema v2 paint tileset and report duplicate bindings.
---@param sprite Sprite Document to inspect.
---@return Tileset? tileset Shared paint tileset, or nil when absent or ambiguous.
---@return boolean duplicate Whether more than one shared paint tileset exists.
function M.sharedPaintTileset(sprite)
  local found
  for _, tileset in ipairs(sprite.tilesets) do
    local metadata = M.meta(tileset)
    if metadata.schemaVersion == 2 and metadata.role == "paint" then
      if found then
        return nil, true
      end
      found = tileset
    end
  end
  return found, false
end

---Create a Schema v2 shared paint tileset for the given cell dimensions.
---@param sprite Sprite Destination document.
---@param width integer Cell width in pixels.
---@param height integer Cell height in pixels.
---@return Tileset paint New shared paint tileset.
function M.createSharedPaint(sprite, width, height)
  local paint = sprite:newTileset(Grid({ 0, 0, width, height }), 1)
  paint.name = "Asemode paint"
  M.setMeta(paint, { schemaVersion = 2, role = "paint" })
  return paint
end

---Resolve the effective profile used by a cel or an empty frame.
---@param sprite Sprite Managed document.
---@param layer Layer Managed textmode layer.
---@param celOrFrame? Cel|Frame|integer Target cel, frame, or frame number; defaults to app.frame.
---@return string profileId Effective font profile identifier.
---@return boolean isOverride True when the cel explicitly overrides the layer default.
---@return Cel? cel Resolved cel when one exists.
function M.celProfileId(sprite, layer, celOrFrame)
  local cel
  if celOrFrame then
    local ok, owner = pcall(function()
      return celOrFrame.layer
    end)
    if ok and owner then
      cel = celOrFrame
    else
      cel = layer:cel(U.frameNumber(celOrFrame))
    end
  elseif app and app.frame then
    cel = layer:cel(U.frameNumber(app.frame))
  end
  local layerDefault = M.meta(layer).fontProfileId
  if cel then
    local override = M.meta(cel).fontProfileId
    if type(override) == "string" and override ~= "" then
      return override, override ~= layerDefault, cel
    end
  end
  return layerDefault, false, cel
end

---Return every profile used by a layer default or one of its cels.
---@param sprite Sprite Managed document.
---@param layer Layer Managed textmode layer.
---@return table<string, boolean> profiles Set of effective profile identifiers.
function M.layerProfiles(sprite, layer)
  local result = {}
  local defaultId = M.meta(layer).fontProfileId
  if defaultId then
    result[defaultId] = true
  end
  for _, cel in ipairs(layer.cels) do
    local id = M.celProfileId(sprite, layer, cel)
    if id then
      result[id] = true
    end
  end
  return result
end

---Check whether a cell rectangle's on-canvas center lies inside a marquee selection.
---@param sprite Sprite Document containing the cell.
---@param geometry table Grid geometry containing cellWidth and cellHeight.
---@param x integer Cell top-left canvas X coordinate in pixels.
---@param y integer Cell top-left canvas Y coordinate in pixels.
---@param selection Selection Aseprite selection object.
---@return boolean selected True when the cell center is contained in the selection.
function M.isCellSelected(sprite, geometry, x, y, selection)
  local left, top = math.max(0, x), math.max(0, y)
  local right = math.min(sprite.width, x + geometry.cellWidth)
  local bottom = math.min(sprite.height, y + geometry.cellHeight)
  return right > left
    and bottom > top
    and not selection.isEmpty
    and selection:contains((left + right) // 2, (top + bottom) // 2)
end

return M
