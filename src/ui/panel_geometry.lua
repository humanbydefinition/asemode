local M = {}
local LEFT_SIDEBAR_WIDTH, TOP_CHROME_HEIGHT, PANEL_MAX_HEIGHT_RATIO = 110, 52, 0.65

---Position panel bounds beside the left sidebar without shrinking below natural content height.
---@param bounds Rectangle Current dialog bounds.
---@param minHeight? number Minimum natural content height to preserve when space permits.
---@return Rectangle positioned Positioned panel bounds.
function M.atLeftSidebar(bounds, minHeight)
  local scale = app.uiScale or 1
  local x = math.floor(LEFT_SIDEBAR_WIDTH * scale)
  local y = math.floor(TOP_CHROME_HEIGHT * scale)
  local bottomMargin = math.floor(8 * scale)
  local availableHeight = math.max(1, app.window.height - y - bottomMargin)
  local maxHeight = math.floor(availableHeight * PANEL_MAX_HEIGHT_RATIO)
  local floorHeight = math.min(availableHeight, math.max(0, math.floor(minHeight or 0)))
  local targetHeight =
    math.min(availableHeight, math.max(floorHeight, math.min(bounds.height, maxHeight)))
  return Rectangle(x, y, bounds.width, targetHeight)
end

---Expand bounds to at least the dialog's minimum size hint while keeping it onscreen.
---@param bounds Rectangle Current dialog bounds.
---@param minSize? Size|table Minimum size with width and height fields.
---@return Rectangle fitted Fitted bounds clamped onscreen.
function M.fitMinimum(bounds, minSize)
  if not (bounds and minSize) then
    return M.keepOnscreen(bounds)
  end
  local width = math.max(bounds.width, math.floor(minSize.width or 0))
  local height = math.max(bounds.height, math.floor(minSize.height or 0))
  return M.keepOnscreen(Rectangle(bounds.x, bounds.y, width, height))
end

function M.fromPreferences(value)
  local valueType = type(value)
  if valueType ~= "table" and valueType ~= "userdata" then
    return nil
  end
  local x, y, width, height = value.x, value.y, value.width, value.height
  if
    type(x) ~= "number"
    or type(y) ~= "number"
    or type(width) ~= "number"
    or type(height) ~= "number"
    or x ~= x
    or y ~= y
    or width ~= width
    or height ~= height
    or math.abs(x) > 100000
    or math.abs(y) > 100000
    or width < 1
    or width > 100000
    or height < 1
    or height > 100000
  then
    return nil
  end
  return Rectangle(math.floor(x), math.floor(y), math.floor(width), math.floor(height))
end

function M.keepOnscreen(bounds)
  local window = app.window
  if not (bounds and window and window.width and window.height) then
    return bounds
  end
  local width, height = math.max(1, window.width), math.max(1, window.height)
  local panelWidth = math.min(bounds.width, width)
  local panelHeight = math.min(bounds.height, height)
  local x = math.max(0, math.min(bounds.x, width - panelWidth))
  local y = math.max(0, math.min(bounds.y, height - panelHeight))
  return Rectangle(x, y, panelWidth, panelHeight)
end

return M
