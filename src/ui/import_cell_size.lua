local M = {}

local MAX_CELL = 512
local MAX_PIXELS = 65535

---Resolve the shared import cell size and whether the user needs to choose one.
---@param layers table[] Flattened source layer snapshots.
---@param selected integer[] Selected snapshot indices.
---@param destination table? Existing Asemode sprite geometry.
---@param blankCols integer? Column count for a document without layers.
---@param blankRows integer? Row count for a document without layers.
---@return table choice Initial size, per-axis limits, and source of the size.
function M.resolve(layers, selected, destination, blankCols, blankRows)
  local source = layers[selected[1]]
  local first = source and source.grid or { cellWidth = 8, cellHeight = 8 }
  local cols, rows = math.max(1, blankCols or 1), math.max(1, blankRows or 1)
  local mixed = false
  for _, index in ipairs(selected) do
    local grid = layers[index].grid
    cols, rows = math.max(cols, grid.cols), math.max(rows, grid.rows)
    mixed = mixed or grid.cellWidth ~= first.cellWidth or grid.cellHeight ~= first.cellHeight
  end
  local maxWidth = math.min(MAX_CELL, math.floor(MAX_PIXELS / cols))
  local maxHeight = math.min(MAX_CELL, math.floor(MAX_PIXELS / rows))
  local unsupported = first.cellWidth > maxWidth or first.cellHeight > maxHeight

  return {
    width = destination and destination.cellWidth or math.min(first.cellWidth, maxWidth),
    height = destination and destination.cellHeight or math.min(first.cellHeight, maxHeight),
    maxWidth = maxWidth,
    maxHeight = maxHeight,
    source = destination and "destination" or (source and "document" or "blank"),
    needsChoice = not destination and (mixed or unsupported),
    mixed = mixed,
    unsupported = unsupported,
  }
end

return M
