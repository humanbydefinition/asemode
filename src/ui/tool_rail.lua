local Icons = require("src.ui.icons")
local Theme = require("src.ui.theme")
local M = {
  WIDTH = 18,
  GAP = 4,
  BUTTON_SIZE = 18,
  STACK_STEP = 16,
  GROUP_GAP = 5,
  MIN_MIDDLE_GAP = 4,
  COMPACT_GAP = 2,
  FLYOUT_PAD_X = 4,
  FLYOUT_PAD_TOP = 4,
  FLYOUT_PAD_BOTTOM = 5,
  FLYOUT_RAIL_GAP = 3,
  FLYOUT_GROUP_GAP = 4,
  FLYOUT_ROW_GAP = 2,
}

local STAMP_ITEMS = {
  { id = "swapColors", kind = "stamp", group = "stamp", title = "Swap Ink and Cell Colors" },
  { id = "flipHorizontal", kind = "stamp", group = "stamp", title = "Flip Horizontally" },
  { id = "flipVertical", kind = "stamp", group = "stamp", title = "Flip Vertically" },
  {
    id = "rotateCounterclockwise",
    kind = "stamp",
    group = "stamp",
    title = "Rotate 90° Counterclockwise",
  },
  { id = "rotateClockwise", kind = "stamp", group = "stamp", title = "Rotate 90° Clockwise" },
  { id = "resetOrientation", kind = "stamp", group = "stamp", title = "Reset Orientation" },
}

local SELECTION_ITEMS = {
  {
    id = "replaceSelection",
    kind = "selection",
    group = "selection",
    title = "Replace Selection..",
  },
  { id = "copySelection", kind = "selection", group = "selection", title = "Copy Selected Cells" },
  { id = "pasteSelection", kind = "selection", group = "selection", title = "Paste Cells" },
}

local ALL_ITEMS = {
  { id = "stampTarget", kind = "target", group = "target", stackable = false },
}
for _, def in ipairs(STAMP_ITEMS) do
  ALL_ITEMS[#ALL_ITEMS + 1] = {
    id = def.id,
    kind = def.kind,
    group = def.group,
    title = def.title,
    stackable = true,
  }
end
for _, def in ipairs(SELECTION_ITEMS) do
  ALL_ITEMS[#ALL_ITEMS + 1] = {
    id = def.id,
    kind = def.kind,
    group = def.group,
    title = def.title,
    stackable = true,
  }
end
ALL_ITEMS[#ALL_ITEMS + 1] = {
  id = "settings",
  kind = "settings",
  group = "settings",
  title = "Asemode Settings..",
  stackable = false,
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
M.COMPACT_HEIGHT = M.BUTTON_SIZE
  + M.COMPACT_GAP
  + STAMP_STACK_HEIGHT
  + M.COMPACT_GAP
  + SELECTION_STACK_HEIGHT
  + M.COMPACT_GAP
  + M.BUTTON_SIZE

local COMPACT_GAP_ORDER = { "mid", "top", "bot", "mid", "top", "bot", "top", "bot" }

---Build the full 11-item vertical layout using the given inter-group gaps.
---@param rect table Rail container rectangle `{ x, y, width, height }`.
---@param topGap integer Gap between Target and Stamp stack.
---@param midGap integer Minimum gap between Stamp stack and Selection stack.
---@param botGap integer Gap between Selection stack and Settings.
---@return table[] items Ordered list of rail button descriptors with bounds.
local function layoutFull(rect, topGap, midGap, botGap)
  local x = rect.x
  local w = M.BUTTON_SIZE
  local items = {}

  local y = rect.y
  items[#items + 1] = {
    id = "stampTarget",
    kind = "target",
    group = "target",
    x = x,
    y = y,
    width = w,
    height = M.BUTTON_SIZE,
    clipBottom = false,
  }
  y = y + M.BUTTON_SIZE + topGap

  for i, def in ipairs(STAMP_ITEMS) do
    local isLast = i == #STAMP_ITEMS
    items[#items + 1] = {
      id = def.id,
      kind = def.kind,
      group = def.group,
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
  local preferredSelY = preferredGearY - botGap - SELECTION_STACK_HEIGHT
  local selY = math.max(stampEndY + midGap, preferredSelY)
  local gearY = math.max(selY + SELECTION_STACK_HEIGHT + botGap, preferredGearY)

  local sy = selY
  for i, def in ipairs(SELECTION_ITEMS) do
    local isLast = i == #SELECTION_ITEMS
    items[#items + 1] = {
      id = def.id,
      kind = def.kind,
      group = def.group,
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
    group = "settings",
    title = "Asemode Settings..",
    x = x,
    y = gearY,
    width = w,
    height = M.BUTTON_SIZE,
    clipBottom = false,
  }

  return items
end

---Compute vertical button rectangles and any overflowing items for the right-side tool rail.
---At or above `MIN_HEIGHT`, all 11 items use full spacing with lower controls bottom-aligned.
---Between `COMPACT_HEIGHT` and `MIN_HEIGHT`, inter-group gaps compress smoothly.
---Below `COMPACT_HEIGHT`, Priority+ overflow moves lower items into a bottom `...` button.
---@param rect table Rail container rectangle `{ x, y, width, height }`.
---@return table[] items Ordered list of visible rail button descriptors with bounds.
---@return table[] overflowDefs Ordered list of overflowing button definitions (empty if all fit).
function M.layout(rect)
  if rect.height >= M.MIN_HEIGHT then
    return layoutFull(rect, M.GROUP_GAP, M.MIN_MIDDLE_GAP, M.GROUP_GAP), {}
  end

  if rect.height >= M.COMPACT_HEIGHT then
    local topGap, midGap, botGap = M.COMPACT_GAP, M.COMPACT_GAP, M.COMPACT_GAP
    local extra = math.floor(rect.height) - M.COMPACT_HEIGHT
    for i = 1, math.min(extra, #COMPACT_GAP_ORDER) do
      local which = COMPACT_GAP_ORDER[i]
      if which == "top" then
        topGap = topGap + 1
      elseif which == "mid" then
        midGap = midGap + 1
      else
        botGap = botGap + 1
      end
    end
    return layoutFull(rect, topGap, midGap, botGap), {}
  end

  local x = rect.x
  local w = M.BUTTON_SIZE
  local overflowY = math.max(rect.y, rect.y + rect.height - M.BUTTON_SIZE)
  local availBottom = overflowY - M.COMPACT_GAP
  local items = {}
  local overflowDefs = {}
  local overflowing = false

  for _, def in ipairs(ALL_ITEMS) do
    if not overflowing then
      local prev = items[#items]
      local sameStack = prev ~= nil and prev.group == def.group and def.stackable
      local candY
      if not prev then
        candY = rect.y
      elseif sameStack then
        candY = prev.y + M.STACK_STEP
      else
        candY = prev.y + prev.height + M.COMPACT_GAP
      end
      if candY + M.BUTTON_SIZE <= availBottom then
        if sameStack then
          prev.height = M.STACK_STEP
          prev.clipBottom = true
        end
        items[#items + 1] = {
          id = def.id,
          kind = def.kind,
          group = def.group,
          title = def.title,
          x = x,
          y = candY,
          width = w,
          height = M.BUTTON_SIZE,
          clipBottom = false,
        }
      else
        overflowing = true
      end
    end
    if overflowing then
      overflowDefs[#overflowDefs + 1] = {
        id = def.id,
        kind = def.kind,
        group = def.group,
        title = def.title,
      }
    end
  end

  items[#items + 1] = {
    id = "moreTools",
    kind = "overflow",
    group = "overflow",
    title = "More Tools",
    x = x,
    y = overflowY,
    width = w,
    height = M.BUTTON_SIZE,
    clipBottom = false,
  }

  return items, overflowDefs
end

---Compute popup bounds and horizontal flow-wrapped button rectangles for overflowing rail items.
---@param overflowDefs table[] Ordered list of overflowing button definitions.
---@param overflowBtn table Bounds of the `moreTools` trigger button `{ x, y, width, height }`.
---@param canvasRect table Workspace canvas bounds `{ x, y, width, height }`.
---@return table? flyoutRect Popup container bounds `{ x, y, width, height }`, or nil if empty.
---@return table[] flyoutItems Ordered list of flyout button descriptors with bounds.
function M.layoutFlyout(overflowDefs, overflowBtn, canvasRect)
  if not overflowDefs or #overflowDefs == 0 or not overflowBtn then
    return nil, {}
  end
  canvasRect = canvasRect or overflowBtn
  local anchorRight = overflowBtn.x - M.FLYOUT_RAIL_GAP
  local maxPopupWidth = math.max(M.BUTTON_SIZE + 2 * M.FLYOUT_PAD_X, anchorRight - canvasRect.x)
  local maxRowWidth = math.max(M.BUTTON_SIZE, maxPopupWidth - 2 * M.FLYOUT_PAD_X)

  local runs = {}
  for _, def in ipairs(overflowDefs) do
    local lastRun = runs[#runs]
    if lastRun and lastRun.group == def.group then
      lastRun.defs[#lastRun.defs + 1] = def
    else
      runs[#runs + 1] = { group = def.group, defs = { def } }
    end
  end

  local rows = {}
  local row = { entries = {}, width = 0, lastGroup = nil }
  for _, run in ipairs(runs) do
    local runWidth = #run.defs * M.BUTTON_SIZE
    if
      #row.entries > 0
      and runWidth <= maxRowWidth
      and row.width + M.FLYOUT_GROUP_GAP + runWidth > maxRowWidth
    then
      rows[#rows + 1] = row
      row = { entries = {}, width = 0, lastGroup = nil }
    end
    for _, def in ipairs(run.defs) do
      local rx
      if #row.entries == 0 then
        rx = 0
      else
        local gap = (row.lastGroup == def.group) and 0 or M.FLYOUT_GROUP_GAP
        rx = row.width + gap
      end
      if #row.entries > 0 and rx + M.BUTTON_SIZE > maxRowWidth then
        rows[#rows + 1] = row
        row = { entries = {}, width = 0, lastGroup = nil }
        rx = 0
      end
      row.entries[#row.entries + 1] = { def = def, rx = rx }
      row.width = rx + M.BUTTON_SIZE
      row.lastGroup = def.group
    end
  end
  if #row.entries > 0 then
    rows[#rows + 1] = row
  end

  local contentWidth = 0
  for _, r in ipairs(rows) do
    contentWidth = math.max(contentWidth, r.width)
  end
  local contentHeight = #rows * M.BUTTON_SIZE + math.max(0, #rows - 1) * M.FLYOUT_ROW_GAP
  local popupWidth = contentWidth + 2 * M.FLYOUT_PAD_X
  local popupHeight = contentHeight + M.FLYOUT_PAD_TOP + M.FLYOUT_PAD_BOTTOM

  local popupX = math.max(canvasRect.x, anchorRight - popupWidth)
  local preferredBottom = math.min(
    canvasRect.y + canvasRect.height,
    overflowBtn.y + overflowBtn.height + M.FLYOUT_PAD_BOTTOM
  )
  local popupY = math.max(canvasRect.y, preferredBottom - popupHeight)

  local flyoutRect = {
    x = popupX,
    y = popupY,
    width = popupWidth,
    height = popupHeight,
  }

  local flyoutItems = {}
  for rowIndex, r in ipairs(rows) do
    local y = popupY + M.FLYOUT_PAD_TOP + (rowIndex - 1) * (M.BUTTON_SIZE + M.FLYOUT_ROW_GAP)
    for _, entry in ipairs(r.entries) do
      local def = entry.def
      flyoutItems[#flyoutItems + 1] = {
        id = def.id,
        kind = def.kind,
        group = def.group,
        title = def.title,
        x = popupX + M.FLYOUT_PAD_X + entry.rx,
        y = y,
        width = M.BUTTON_SIZE,
        height = M.BUTTON_SIZE,
        clipBottom = false,
        inFlyout = true,
      }
    end
  end

  return flyoutRect, flyoutItems
end

---Create an interactive vertical tool rail controller with Priority+ overflow support.
---@param options table Host callbacks for state queries, execution, repaint, and tooltips.
---@return table rail Vertical tool rail instance.
function M.new(options)
  local self = {
    items = {},
    overflowDefs = {},
    overflowOpen = false,
    flyoutRect = nil,
    flyoutItems = {},
    canvasRect = nil,
    hotId = nil,
    downId = nil,
    downButton = nil,
  }

  ---Check whether a point falls inside a rectangle.
  ---@param rect? table Rectangle `{ x, y, width, height }`.
  ---@param x number Horizontal coordinate.
  ---@param y number Vertical coordinate.
  ---@return boolean inside True when point is inside rect.
  local function pointInRect(rect, x, y)
    return rect ~= nil
      and x >= rect.x
      and x < rect.x + rect.width
      and y >= rect.y
      and y < rect.y + rect.height
  end

  ---Locate the overflow trigger button in the current rail layout.
  ---@return table? item Overflow trigger button descriptor, or nil when not overflowing.
  local function findOverflowButton()
    for _, item in ipairs(self.items) do
      if item.kind == "overflow" then
        return item
      end
    end
    return nil
  end

  ---Synchronize flyout geometry with the current overflow state and canvas bounds.
  local function syncFlyout()
    local trigger = findOverflowButton()
    if self.overflowOpen and #self.overflowDefs > 0 and trigger then
      self.flyoutRect, self.flyoutItems =
        M.layoutFlyout(self.overflowDefs, trigger, self.canvasRect)
    else
      self.overflowOpen = false
      self.flyoutRect = nil
      self.flyoutItems = {}
    end
  end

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
    if item.kind == "target" or item.kind == "settings" or item.kind == "overflow" then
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

  ---Check whether the overflow flyout is currently open.
  ---@return boolean open True when the overflow flyout is displayed.
  function self:isOverflowOpen()
    return self.overflowOpen == true
  end

  ---Check whether canvas coordinates lie within the open overflow flyout container.
  ---@param x number Horizontal coordinate in canvas space.
  ---@param y number Vertical coordinate in canvas space.
  ---@return boolean inside True when flyout is open and contains `(x, y)`.
  function self:containsFlyout(x, y)
    return self.overflowOpen and pointInRect(self.flyoutRect, x, y)
  end

  ---Close the overflow flyout if open.
  ---@param silent? boolean Skip repaint callback when true.
  ---@return boolean closed True when an open flyout was closed.
  function self:closeOverflow(silent)
    if not self.overflowOpen then
      return false
    end
    for _, item in ipairs(self.flyoutItems) do
      if self.hotId == item.id then
        self.hotId = nil
      end
      if self.downId == item.id then
        self.downId = nil
        self.downButton = nil
      end
    end
    self.overflowOpen = false
    self.flyoutRect = nil
    self.flyoutItems = {}
    if not silent and options.repaint then
      options.repaint()
    end
    return true
  end

  ---Resolve the rail or flyout item under workspace canvas coordinates.
  ---@param x number Horizontal coordinate in canvas space.
  ---@param y number Vertical coordinate in canvas space.
  ---@return table? item Matched item descriptor or nil.
  function self:itemAt(x, y)
    if self.overflowOpen then
      for _, item in ipairs(self.flyoutItems) do
        if pointInRect(item, x, y) then
          return item
        end
      end
    end
    for _, item in ipairs(self.items) do
      if pointInRect(item, x, y) then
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

  ---Paint a single rail or flyout button and its centered 2-tone icon.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@param item table Rail item descriptor.
  local function paintItem(gc, item)
    local enabled = itemEnabled(item)
    local isActive = (item.kind == "target" and options.stampClickTarget() == "both")
      or (item.kind == "overflow" and self.overflowOpen)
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

  ---Lay out and paint all visible rail buttons and any open overflow flyout.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@param rect table Rail container rectangle `{ x, y, width, height }`.
  ---@param canvasRect? table Optional full workspace canvas bounds for anchoring the flyout.
  function self:paint(gc, rect, canvasRect)
    self.canvasRect = canvasRect or rect
    self.items, self.overflowDefs = M.layout(rect)
    syncFlyout()
    for _, item in ipairs(self.items) do
      paintItem(gc, item)
    end
    if self.overflowOpen and self.flyoutRect then
      Theme.popupSurface(gc, self.flyoutRect)
      for _, item in ipairs(self.flyoutItems) do
        paintItem(gc, item)
      end
    end
  end

  ---Handle mouse movement across the workspace canvas.
  ---@param ev table Mouse event with x and y coordinates.
  ---@return boolean consumed True when the pointer is over a rail button or open flyout.
  function self:handleMouseMove(ev)
    local item = self:itemAt(ev.x, ev.y)
    local overFlyout = self:containsFlyout(ev.x, ev.y)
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
    return item ~= nil or overFlyout
  end

  ---Handle mouse button press inside the rail or open flyout.
  ---Clicking outside an open flyout dismisses it and consumes the click.
  ---@param ev table Mouse event with x, y, and button fields.
  ---@return boolean consumed True when the press was handled by the rail or flyout.
  function self:handleMouseDown(ev)
    local item = self:itemAt(ev.x, ev.y)
    if not item then
      if self:containsFlyout(ev.x, ev.y) then
        return true
      end
      if self.overflowOpen then
        self:closeOverflow()
        return true
      end
      return false
    end
    local dismissed = false
    if self.overflowOpen and not item.inFlyout and item.kind ~= "overflow" then
      self:closeOverflow(true)
      dismissed = true
    end
    local leftBtn = MouseButton and MouseButton.LEFT or 1
    local rightBtn = MouseButton and MouseButton.RIGHT or 2
    if ev.button ~= leftBtn and ev.button ~= rightBtn then
      if dismissed and options.repaint then
        options.repaint()
      end
      return true
    end
    if itemEnabled(item, ev.button) then
      self.downId = item.id
      self.downButton = ev.button
      self.hotId = item.id
      if options.repaint then
        options.repaint()
      end
    elseif dismissed and options.repaint then
      options.repaint()
    end
    return true
  end

  ---Handle mouse button release and trigger any activated rail or flyout action.
  ---@param ev table Mouse event with x, y, and button fields.
  ---@return boolean consumed True when a rail press was active or pointer is over rail/flyout.
  function self:handleMouseUp(ev)
    local pressedId = self.downId
    local pressedButton = self.downButton
    local item = self:itemAt(ev.x, ev.y)
    self.downId = nil
    self.downButton = nil
    self.hotId = item and item.id or nil
    if pressedId then
      local activated = item
        and item.id == pressedId
        and ev.button == pressedButton
        and itemEnabled(item, ev.button)
      if activated and item.kind == "overflow" then
        self.overflowOpen = not self.overflowOpen
        syncFlyout()
        if options.repaint then
          options.repaint()
        end
        return true
      end
      if activated and item.inFlyout and (item.kind == "settings" or item.kind == "selection") then
        self:closeOverflow(true)
      end
      if options.repaint then
        options.repaint()
      end
      if activated then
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
    return item ~= nil or self:containsFlyout(ev.x, ev.y)
  end

  ---Handle mouse wheel events while the overflow flyout is open.
  ---@param ev table Wheel event with x and y coordinates.
  ---@return boolean consumed True when the wheel event landed on the flyout.
  function self:handleWheel(ev)
    if not self.overflowOpen then
      return false
    end
    if self:containsFlyout(ev.x, ev.y) then
      return true
    end
    self:closeOverflow()
    return false
  end

  ---Handle keyboard events while the overflow flyout is open.
  ---@param ev table Key event with code/key fields.
  ---@return boolean consumed True when Escape dismissed the flyout.
  function self:handleKeyDown(ev)
    if self.overflowOpen and (ev.code == "Escape" or ev.key == "Escape") then
      self:closeOverflow()
      if ev.stopPropagation then
        ev:stopPropagation()
      end
      return true
    end
    return false
  end

  ---Reset transient hover, press, and overflow flyout state.
  function self:clear()
    self.items = {}
    self.overflowDefs = {}
    self.overflowOpen = false
    self.flyoutRect = nil
    self.flyoutItems = {}
    self.canvasRect = nil
    self.hotId = nil
    self.downId = nil
    self.downButton = nil
  end

  return self
end

return M
