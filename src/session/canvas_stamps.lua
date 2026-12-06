local Model = require("src.document.model")
local M = {}

local TILE_BYTES = 4
local TILE_FORMAT = "=I4"

---Copy the tile values and bounds of a cel at a single point in time.
---@param cel Cel? Active cel.
---@return table? snapshot Tilemap contents in native byte order.
function M.snapshot(cel)
  local image = cel and cel.image
  if not image or image.colorMode ~= ColorMode.TILEMAP then
    return nil
  end
  local pos = cel.position
  return {
    x = pos.x,
    y = pos.y,
    width = image.width,
    height = image.height,
    stride = image.rowStride,
    bytes = image.bytes,
  }
end

---Find the active brush tiles newly written to the cel, once per tile value.
---@param sprite Sprite Active document.
---@param before table? Tilemap snapshot before the change.
---@param after table? Tilemap snapshot after the change.
---@param primary integer Primary brush tile.
---@param secondary integer Secondary brush tile.
---@return integer[] tiles Changed brush tiles.
function M.changedTiles(sprite, before, after, primary, secondary)
  local tiles, candidates, remaining = {}, {}, 0
  if
    not after
    or (
      before
      and before.x == after.x
      and before.y == after.y
      and before.bytes == after.bytes
      and before.width == after.width
      and before.stride == after.stride
    )
  then
    return tiles
  end
  for _, value in ipairs({ primary, secondary }) do
    if app.pixelColor.tileI(value) ~= 0 and not candidates[value] then
      candidates[value] = true
      remaining = remaining + 1
    end
  end
  if remaining == 0 then
    return tiles
  end

  local dx, dy, overlapStart, overlapEnd = 0, 0, 0, 0
  if before then
    if before.x ~= after.x or before.y ~= after.y then
      local geometry = Model.geometry(sprite)
      dx = (after.x - before.x) // geometry.cellWidth
      dy = (after.y - before.y) // geometry.cellHeight
    end
    overlapStart = math.max(0, -dx)
    overlapEnd = math.min(after.width, before.width - dx)
  end

  local function scan(row, first, limit, oldRow)
    for x = first, limit - 1 do
      local value = string.unpack(TILE_FORMAT, after.bytes, row + x * TILE_BYTES)
      if
        candidates[value]
        and (
          not oldRow or value ~= string.unpack(TILE_FORMAT, before.bytes, oldRow + x * TILE_BYTES)
        )
      then
        tiles[#tiles + 1] = value
        candidates[value] = nil
        remaining = remaining - 1
        if remaining == 0 then
          return true
        end
      end
    end
    return false
  end

  for y = 0, after.height - 1 do
    local row = 1 + y * after.stride
    local oldY = y + dy
    if before and oldY >= 0 and oldY < before.height and overlapStart < overlapEnd then
      local oldRow = 1 + oldY * before.stride + dx * TILE_BYTES
      local firstByte, lastByte = overlapStart * TILE_BYTES, overlapEnd * TILE_BYTES - 1
      -- When a stroke expands the cel, compare rows in canvas coordinates.
      if
        scan(row, 0, overlapStart)
        or (after.bytes:sub(row + firstByte, row + lastByte) ~= before.bytes:sub(
          oldRow + firstByte,
          oldRow + lastByte
        ) and scan(row, overlapStart, overlapEnd, oldRow))
        or scan(row, overlapEnd, after.width)
      then
        break
      end
    elseif scan(row, 0, after.width) then
      break
    end
  end
  return tiles
end

return M
