local M = {}

-- Tight-bounded 2-tone pixel-art icons crafted for Aseprite's 18px buttonset_item_* chrome.
-- '.' = transparent, '1' = primary icon ink, '2' = muted accent ink.
-- Dimensions match interior face parity for exact 0.0px optical centering:
--   * Standalone / bottom-cap buttons (14x12 face): EVEN x EVEN
--   * Clipped vertical-stack buttons (14x13 face):  EVEN x ODD
local BITMAPS = {
  targetPrimary = {
    "111111....",
    "1....1....",
    "1.11.1....",
    "1.11.1....",
    "1....12222",
    "111111...2",
    "....2....2",
    "....2....2",
    "....2....2",
    "....222222",
  },
  targetBoth = {
    "111111....",
    "1....1....",
    "1.11.1....",
    "1.11.1....",
    "1....11111",
    "111111...1",
    "....1.11.1",
    "....1.11.1",
    "....1....1",
    "....111111",
  },
  swapColors = {
    "..1.......",
    ".11.......",
    "11111111..",
    ".11.......",
    "..1....2..",
    ".......22.",
    "..22222222",
    ".......22.",
    ".......2..",
  },
  flipHorizontal = {
    "....2....",
    "....2....",
    "..1.2.1..",
    ".11.2.11.",
    "111.2.111",
    ".11.2.11.",
    "..1.2.1..",
    "....2....",
    "....2....",
  },
  flipVertical = {
    "....1....",
    "...111...",
    "..11111..",
    ".........",
    "222222222",
    ".........",
    "..11111..",
    "...111...",
    "....1....",
  },
  rotateCounterclockwise = {
    "...1111..",
    "..1....1.",
    "..1.....1",
    "11111...1",
    ".111....1",
    "..1.....1",
    "........1",
    "..1....1.",
    "...1111..",
  },
  rotateClockwise = {
    "..1111...",
    ".1....1..",
    "1.....1..",
    "1...11111",
    "1....111.",
    "1.....1..",
    "1........",
    ".1....1..",
    "..1111...",
  },
  resetOrientation = {
    "2222222222",
    "2........2",
    "2...11...2",
    "2..1111..2",
    "2.111111.2",
    "2...11...2",
    "2...11...2",
    "2...11...2",
    "2........2",
    "2222222222",
  },
  replaceSelection = {
    "2222.1111...",
    "2..2....11..",
    "2..2.....1..",
    "2222...11111",
    "........111.",
    ".........1..",
    "............",
    "........1111",
    "........1111",
    "........1111",
    "........1111",
  },
  copySelection = {
    "222222....",
    "2....2....",
    "2...111111",
    "2...1....1",
    "2...1.22.1",
    "2...1....1",
    "22221.22.1",
    "....1....1",
    "....111111",
  },
  pasteSelection = {
    "..2222....",
    "22222222..",
    "2......2..",
    "2...1..2..",
    "2..11.....",
    "2.11111111",
    "2..11.....",
    "2...1..2..",
    "2......2..",
    "22222222..",
  },
  settings = {
    "....11....",
    ".11.11.11.",
    ".11111111.",
    "..122221..",
    "1112..2111",
    "1112..2111",
    "..122221..",
    ".11111111.",
    ".11.11.11.",
    "....11....",
  },
  moreTools = {
    "11..11..11",
    "11..11..11",
  },
}

---Return the raw tight-bounded bitmap rows for an icon identifier.
---@param name string Icon identifier.
---@return string[]? rows Array of equal-width row strings, or nil if unknown.
function M.bitmap(name)
  return BITMAPS[name]
end

---Return the exact pixel width and height of an icon.
---@param name string Icon identifier.
---@return integer? width Icon width in pixels, or nil if unknown.
---@return integer? height Icon height in pixels, or nil if unknown.
function M.size(name)
  local rows = BITMAPS[name]
  if not rows or #rows == 0 then
    return nil, nil
  end
  return #rows[1], #rows
end

---Draw a crisp 2-tone pixel-art icon at the given top-left coordinates.
---@param gc GraphicsContext Canvas graphics context.
---@param name string Icon identifier.
---@param left integer Left coordinate in logical pixels.
---@param top integer Top coordinate in logical pixels.
---@param primaryColor Color|table Primary foreground ink color.
---@param secondaryColor? Color|table Optional secondary muted ink color.
function M.draw(gc, name, left, top, primaryColor, secondaryColor)
  local rows = BITMAPS[name]
  if not rows then
    return
  end
  local secondary = secondaryColor or primaryColor
  gc.antialias = false
  for row = 1, #rows do
    local line = rows[row]
    local y = top + row - 1
    for col = 1, #line do
      local ch = line:sub(col, col)
      if ch == "1" then
        gc.color = primaryColor
        gc:fillRect(Rectangle(left + col - 1, y, 1, 1))
      elseif ch == "2" then
        gc.color = secondary
        gc:fillRect(Rectangle(left + col - 1, y, 1, 1))
      end
    end
  end
end

---Draw a 2-tone pixel-art icon optically centered within an interior rectangle.
---@param gc GraphicsContext Canvas graphics context.
---@param name string Icon identifier.
---@param rect table Interior bounds `{ x, y, width, height }`.
---@param primaryColor Color|table Primary foreground ink color.
---@param secondaryColor? Color|table Optional secondary muted ink color.
---@param offsetY? integer Optional vertical offset (e.g., +1 when pressed).
function M.drawCentered(gc, name, rect, primaryColor, secondaryColor, offsetY)
  local width, height = M.size(name)
  if not (width and height) then
    return
  end
  local left = rect.x + (rect.width - width) // 2
  local top = rect.y + (rect.height - height) // 2 + (offsetY or 0)
  M.draw(gc, name, left, top, primaryColor, secondaryColor)
end

return M
