local Icons = require("src.ui.icons")
local Theme = require("src.ui.theme")
local M = {
  WIDTH = 18,
  GAP = 4,
  BUTTON_SIZE = 18,
  STACK_STEP = 16,
  GROUP_GAP = 5,
  MIN_MIDDLE_GAP = 4,
}

local STAMP_ITEMS = {
  { id = "swapColors", kind = "stamp", title = "Swap Ink and Cell Colors" },
  { id = "flipHorizontal", kind = "stamp", title = "Flip Horizontally" },
  { id = "flipVertical", kind = "stamp", title = "Flip Vertically" },
  { id = "rotateCounterclockwise", kind = "stamp", title = "Rotate 90° Counterclockwise" },
  { id = "rotateClockwise", kind = "stamp", title = "Rotate 90° Clockwise" },
  { id = "resetOrientation", kind = "stamp", title = "Reset Orientation" },
}

local SELECTION_ITEMS = {
  { id = "replaceSelection", kind = "selection", title = "Replace Selection.." },
  { id = "copySelection", kind = "selection", title = "Copy Selected Cells" },
  { id = "pasteSelection", kind = "selection", title = "Paste Cells" },
}

local STAMP_STACK_HEIGHT = (#STAMP_ITEMS - 1) * M.STACK_STEP + M.BUTTON_SIZE
local SELECTION_STACK_HEIGHT = (#SELECTION_ITEMS - 1) * M.STACK_STEP + M.BUTTON_SIZE
M.MIN_HEIGHT = M.BUTTON_SIZE
  + M.GROUP_GAP
  + STAMP_STACK_HEIGHT
  + M.MIN_MIDDLE_GAP
  + SELECTION_STACK_HEIGHT
  + M.GROUP_GAP
  + M.BUTTON_SIZE

---Compute vertical button rectangles for the right-side tool rail.
---@param rect table Rail container rectangle `{ x, y, width, height }`.
---@return table[] items Ordered list of rail button descriptors with bounds.
function M.layout(rect)
  local x = rect.x
  local w = M.BUTTON_SIZE
  local items = {}

  local y = rect.y
  items[#items + 1] = {
    id = "stampTarget",
    kind = "target",
    x = x,
    y = y,
    width = w,
    height = M.BUTTON_SIZE,
    clipBottom = false,
  }
  y = y + M.BUTTON_SIZE + M.GROUP_GAP

  for i, def in ipairs(STAMP_ITEMS) do
    local isLast = i == #STAMP_ITEMS
    items[#items + 1] = {
      id = def.id,
      kind = def.kind,
      title = def.title,
      x = x,
      y = y,
      width = w,
      height = isLast and M.BUTTON_SIZE or M.STACK_STEP,
      clipBottom = not isLast,
    }
    y = y + (isLast and M.BUTTON_SIZE or M.STACK_STEP)
  end
  local stampEndY = y

  local bottomY = rect.y + rect.height
  local preferredGearY = bottomY - M.BUTTON_SIZE
  local preferredSelY = preferredGearY - M.GROUP_GAP - SELECTION_STACK_HEIGHT
  local selY = math.max(stampEndY + M.MIN_MIDDLE_GAP, preferredSelY)
  local gearY = math.max(selY + SELECTION_STACK_HEIGHT + M.GROUP_GAP, preferredGearY)

  local sy = selY
  for i, def in ipairs(SELECTION_ITEMS) do
    local isLast = i == #SELECTION_ITEMS
    items[#items + 1] = {
      id = def.id,
      kind = def.kind,
      title = def.title,
      x = x,
      y = sy,
      width = w,
      height = isLast and M.BUTTON_SIZE or M.STACK_STEP,
      clipBottom = not isLast,
    }
    sy = sy + (isLast and M.BUTTON_SIZE or M.STACK_STEP)
  end

  items[#items + 1] = {
    id = "settings",
    kind = "settings",
    title = "Asemode Settings..",
    x = x,
    y = gearY,
    width = w,
    height = M.BUTTON_SIZE,
    clipBottom = false,
  }

  return items
end

---Create an interactive vertical tool rail controller.
---@param options table Host callbacks for state queries, execution, repaint, and tooltips.
---@return table rail Vertical tool rail instance.
function M.new(options)
  local self = {
    items = {},
    hotId = nil,
    downId = nil,
    downButton = nil,
  }

  ---Check whether a stamp action can execute for a given mouse button.
  ---@param id string Stamp action identifier.
  ---@param button? integer MouseButton value, or nil to check any supported button.
  ---@return boolean enabled True when executable.
  local function stampEnabled(id, button)
    local leftBtn = MouseButton and MouseButton.LEFT or 1
    local rightBtn = MouseButton and MouseButton.RIGHT or 2
    local function canTarget(btn)
      local target = btn
      if btn == leftBtn and options.stampClickTarget() == "both" then
        target = "both"
      end
      if not options.canRunStampAction(id, target) then
        return false
      end
      if id == "resetOrientation" and options.hasOrientationFlags then
        return options.hasOrientationFlags(target)
      end
      return true
    end
    if button then
      return canTarget(button)
    end
    return canTarget(leftBtn) or canTarget(rightBtn)
  end

  ---Check whether a rail button is enabled for interaction.
  ---@param item table Rail item descriptor.
  ---@param button? integer Optional mouse button being pressed.
  ---@return boolean enabled True when the item accepts the interaction.
  local function itemEnabled(item, button)
    local leftBtn = MouseButton and MouseButton.LEFT or 1
    if item.kind == "target" or item.kind == "settings" then
      return not button or button == leftBtn
    end
    if item.kind == "stamp" then
      return stampEnabled(item.id, button)
    end
    if item.kind == "selection" then
      if button and button ~= leftBtn then
        return false
      end
      return options.canRunSelectionAction(item.id)
    end
    return false
  end

  ---Build tooltip text for a rail item.
  ---@param item table Rail item descriptor.
  ---@return string tooltip Human-readable tooltip string.
  local function itemTooltip(item)
    if item.kind == "target" then
      if options.stampClickTarget() == "both" then
        return "Stamp click target: Both stamps (click for Primary)"
      end
      return "Stamp click target: Primary stamp (click for Both)"
    end
    return item.title or item.id
  end

  ---Resolve the rail item under workspace canvas coordinates.
  ---@param x number Horizontal coordinate in canvas space.
  ---@param y number Vertical coordinate in canvas space.
  ---@return table? item Matched item descriptor or nil.
  function self:itemAt(x, y)
    for _, item in ipairs(self.items) do
      if x >= item.x and x < item.x + item.width and y >= item.y and y < item.y + item.height then
        return item
      end
    end
    return nil
  end

  ---Clear any active hover highlight when the pointer leaves the rail.
  ---@return boolean changed True if hover state changed.
  function self:clearHover()
    if self.hotId ~= nil then
      self.hotId = nil
      return true
    end
    return false
  end

  ---Paint a single rail button and its centered 10x10 2-tone icon.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@param item table Rail item descriptor.
  local function paintItem(gc, item)
    local enabled = itemEnabled(item)
    local isActive = item.kind == "target" and options.stampClickTarget() == "both"
    local isHot = enabled and self.hotId == item.id
    local isDown = enabled and self.downId == item.id and isHot
    local state = isDown and "pushed" or (isActive and "active" or (isHot and "hot" or "normal"))

    Theme.toolButton(gc, item, state, item.clipBottom)
    local primary, secondary = Theme.toolIconColors(gc.theme.color, state, enabled)
    local iconName = item.id
    if item.kind == "target" then
      iconName = isActive and "targetBoth" or "targetPrimary"
    end
    -- Aseprite's buttonset_item_* interior face starts after the 2px top/left border+highlight
    -- and ends 1px above the bottom on clipped items (14x13) or 4px above on full caps (14x12).
    local faceRect = {
      x = item.x + 2,
      y = item.y + 2,
      width = item.width - 4,
      height = item.clipBottom and (item.height - 3) or (item.height - 6),
    }
    Icons.drawCentered(gc, iconName, faceRect, primary, secondary, isDown and 1 or 0)
  end

  ---Lay out and paint all vertical rail buttons inside the given rectangle.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@param rect table Rail container rectangle `{ x, y, width, height }`.
  function self:paint(gc, rect)
    self.items = M.layout(rect)
    for _, item in ipairs(self.items) do
      paintItem(gc, item)
    end
  end

  ---Handle mouse movement across the workspace canvas.
  ---@param ev table Mouse event with x and y coordinates.
  ---@return boolean consumed True when the pointer is over a rail button.
  function self:handleMouseMove(ev)
    local item = self:itemAt(ev.x, ev.y)
    local nextHot = item and item.id or nil
    if nextHot ~= self.hotId then
      self.hotId = nextHot
      if item and options.tooltip then
        options.tooltip(itemTooltip(item))
      end
      if options.repaint then
        options.repaint()
      end
    end
    return item ~= nil
  end

  ---Handle mouse button press inside the rail.
  ---@param ev table Mouse event with x, y, and button fields.
  ---@return boolean consumed True when the press landed inside the rail.
  function self:handleMouseDown(ev)
    local item = self:itemAt(ev.x, ev.y)
    if not item then
      return false
    end
    local leftBtn = MouseButton and MouseButton.LEFT or 1
    local rightBtn = MouseButton and MouseButton.RIGHT or 2
    if ev.button ~= leftBtn and ev.button ~= rightBtn then
      return true
    end
    if itemEnabled(item, ev.button) then
      self.downId = item.id
      self.downButton = ev.button
      self.hotId = item.id
      if options.repaint then
        options.repaint()
      end
    end
    return true
  end

  ---Handle mouse button release and trigger any activated rail action.
  ---@param ev table Mouse event with x, y, and button fields.
  ---@return boolean consumed True when a rail press was active or pointer is over the rail.
  function self:handleMouseUp(ev)
    local pressedId = self.downId
    local pressedButton = self.downButton
    local item = self:itemAt(ev.x, ev.y)
    self.downId = nil
    self.downButton = nil
    self.hotId = item and item.id or nil
    if pressedId then
      if options.repaint then
        options.repaint()
      end
      if
        item
        and item.id == pressedId
        and ev.button == pressedButton
        and itemEnabled(item, ev.button)
      then
        if item.kind == "target" then
          options.toggleTarget()
        elseif item.kind == "settings" then
          options.openSettings()
        elseif item.kind == "selection" then
          options.runSelectionAction(item.id)
        elseif item.kind == "stamp" then
          local leftBtn = MouseButton and MouseButton.LEFT or 1
          local target = ev.button
          if ev.button == leftBtn and options.stampClickTarget() == "both" then
            target = "both"
          end
          options.runStampAction(item.id, target)
        end
      end
      return true
    end
    return item ~= nil
  end

  ---Reset transient hover and press state.
  function self:clear()
    self.items = {}
    self.hotId = nil
    self.downId = nil
    self.downButton = nil
  end

  return self
end

return M
