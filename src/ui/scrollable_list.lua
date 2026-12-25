local Theme = require("src.ui.theme")
local M = {}

M.INSET = 3
M.PAD = 5
M.SCROLL_TRACK_WIDTH = 9
M.SCROLL_WIDTH = 8
M.SCROLL_THUMB_BOTTOM_INSET = 1
M.SCROLL_GAP = 3
M.SCROLL_MIN_THUMB = 18

local inRect = Theme.inRect

---Paint a sunken list surface (`sunken_normal` frame + `window_face` fill).
---@param gc GraphicsContext Canvas graphics context.
---@param rect table Bounding rectangle `{ x, y, width, height }`.
function M.paintSurface(gc, rect)
  local colors = gc.theme.color
  gc:drawThemeRect("sunken_normal", Rectangle(rect.x, rect.y, rect.width, rect.height))
  gc.color = colors.window_face
  gc:fillRect(
    Rectangle(
      rect.x + M.INSET,
      rect.y + M.INSET,
      math.max(0, rect.width - 2 * M.INSET),
      math.max(0, rect.height - 2 * M.INSET)
    )
  )
end

---Paint selected or hovered row background chrome and return the active row fill color.
---@param gc GraphicsContext Canvas graphics context.
---@param x integer Row left coordinate.
---@param y integer Row top coordinate.
---@param w integer Row width.
---@param h integer Row height.
---@param selected boolean Whether the row is selected.
---@param hovered boolean Whether the row is hovered.
---@return Color|table rowFill Background color used for the row.
function M.paintRowChrome(gc, x, y, w, h, selected, hovered)
  local colors = gc.theme.color
  if selected then
    local selectedFill = Theme.blendColor(colors.window_face, colors.selected or colors.text, 0.16)
    local selectedEdge = Theme.blendColor(colors.window_face, colors.selected or colors.text, 0.36)
    gc.color = selectedFill
    gc:fillRect(Rectangle(x, y, w, h))
    gc.color = selectedEdge
    gc:fillRect(Rectangle(x, y, w, 1))
    gc:fillRect(Rectangle(x, y + h - 1, w, 1))
    gc:fillRect(Rectangle(x + w - 1, y, 1, h))
    gc.color = colors.selected
    gc:fillRect(Rectangle(x, y, 2, h))
    return selectedFill
  end
  if hovered then
    local hoverFill = Theme.blendColor(colors.window_face, colors.text or colors.selected, 0.08)
    gc.color = hoverFill
    gc:fillRect(Rectangle(x, y, w, h))
    return hoverFill
  end
  return colors.window_face
end

---Paint Aseprite's native `mini_scrollbar` for a computed list layout.
---@param gc GraphicsContext Canvas graphics context.
---@param layout table Layout containing `track` and `thumb`.
---@param hot boolean Whether the scrollbar is hovered or dragged.
function M.paintScrollbar(gc, layout, hot)
  if not (layout and layout.track and layout.thumb) then
    return
  end
  local suffix = hot and "_hot" or ""
  gc:drawThemeRect(
    "mini_scrollbar_bg" .. suffix,
    Rectangle(layout.track.x, layout.track.y, layout.track.width, layout.track.height)
  )
  gc:drawThemeRect(
    "mini_scrollbar_thumb" .. suffix,
    Rectangle(layout.thumb.x, layout.thumb.y, layout.thumb.width, layout.thumb.height)
  )
end

---Create a reusable scrollable list controller with scrollbar drag, wheel, and keyboard navigation.
---@param options? table Optional `{ rowHeight, wheelStep, defaultPage, selectable }`.
---@return table list ScrollableList controller.
function M.new(options)
  options = options or {}
  local self = {
    rowHeight = options.rowHeight or 18,
    wheelStep = options.wheelStep or 2,
    defaultPage = options.defaultPage or 5,
    selectable = options.selectable ~= false,
    scroll = 0,
    hoverIndex = nil,
    scrollbarHot = false,
    dragging = false,
    dragGrabY = 0,
    layout = nil,
  }

  ---Reset transient scroll, hover, and drag state.
  function self:reset()
    self.scroll = 0
    self.hoverIndex = nil
    self.scrollbarHot = false
    self.dragging = false
    self.dragGrabY = 0
    self.layout = nil
  end

  ---Clamp current scroll offset to valid bounds.
  ---@param itemCount integer Total number of rows.
  ---@param scrollFloor? integer Optional lower bound on `maxScroll`.
  function self:clampScroll(itemCount, scrollFloor)
    local page = self.layout and self.layout.visibleRows or self.defaultPage
    local maxScroll = math.max(0, itemCount - page, scrollFloor or 0)
    self.scroll = math.max(0, math.min(maxScroll, self.scroll))
  end

  ---Scroll minimally so a 1-based row index is visible.
  ---@param index integer 1-based item index.
  ---@param itemCount integer Total number of rows.
  function self:ensureVisible(index, itemCount)
    local page = self.layout and self.layout.visibleRows or self.defaultPage
    if index - 1 < self.scroll then
      self.scroll = index - 1
    elseif index > self.scroll + page then
      self.scroll = index - page
    end
    self:clampScroll(itemCount)
  end

  ---Compute layout geometry, visible rows, and optional scrollbar track/thumb rects.
  ---@param rect table Bounding rectangle `{ x, y, width, height }`.
  ---@param itemCount integer Total number of rows.
  ---@param rowHeight? integer Row height in pixels; defaults to `self.rowHeight`.
  ---@param opts? table Optional `{ scrollFloor, minInnerOne, keepVisibleIndex }`.
  ---@return table layout Computed list layout.
  function self:computeLayout(rect, itemCount, rowHeight, opts)
    opts = opts or {}
    rowHeight = rowHeight or self.rowHeight
    local innerH = opts.minInnerOne and math.max(1, rect.height - 2 * M.PAD)
      or math.max(rowHeight, rect.height - 2 * M.PAD)
    local visibleRows = math.max(1, innerH // rowHeight)
    local maxScroll = math.max(0, itemCount - visibleRows, opts.scrollFloor or 0)
    self.scroll = math.max(0, math.min(maxScroll, self.scroll))
    if opts.keepVisibleIndex then
      self.scroll =
        math.max(0, math.min(maxScroll, math.max(self.scroll, opts.keepVisibleIndex - visibleRows)))
    end
    local needsScroll = itemCount > visibleRows
    local rowW = math.max(
      20,
      rect.width - 2 * M.PAD - (needsScroll and (M.SCROLL_TRACK_WIDTH + M.SCROLL_GAP) or 0)
    )
    local track, thumb, travel
    if needsScroll then
      track = {
        x = rect.x + rect.width - M.PAD - M.SCROLL_TRACK_WIDTH,
        y = rect.y + M.PAD,
        width = M.SCROLL_TRACK_WIDTH,
        height = innerH,
      }
      local usable = math.max(1, track.height - M.SCROLL_THUMB_BOTTOM_INSET)
      local thumbH = math.min(
        usable,
        math.max(M.SCROLL_MIN_THUMB, math.floor(usable * visibleRows / math.max(1, itemCount)) + 2)
      )
      travel = math.max(0, usable - thumbH)
      local ratio = maxScroll > 0 and (self.scroll / maxScroll) or 0
      thumb = {
        x = track.x,
        y = track.y + math.floor(travel * ratio + 0.5),
        width = M.SCROLL_WIDTH,
        height = thumbH,
      }
    end
    local layout = {
      rect = rect,
      rowX = rect.x + M.PAD,
      rowY = rect.y + M.PAD,
      rowW = rowW,
      rowHeight = rowHeight,
      visibleRows = visibleRows,
      maxScroll = maxScroll,
      track = track,
      thumb = thumb,
      travel = travel,
    }
    self.layout = layout
    return layout
  end

  ---Hit-test a pointer coordinate against visible rows.
  ---@param x number Pointer X.
  ---@param y number Pointer Y.
  ---@param itemCount integer Total number of rows.
  ---@return integer? index 1-based item index, or nil when outside rows.
  function self:hitRow(x, y, itemCount)
    local cur = self.layout
    if not cur or not self.selectable then
      return nil
    end
    if
      x >= cur.rowX
      and x < cur.rowX + cur.rowW
      and y >= cur.rowY
      and y < cur.rowY + cur.visibleRows * cur.rowHeight
    then
      local row = math.floor((y - cur.rowY) / cur.rowHeight)
      local idx = self.scroll + row + 1
      if idx >= 1 and idx <= itemCount then
        return idx
      end
    end
    return nil
  end

  ---Handle mouse press on the scrollbar or a list row.
  ---@param ev table Mouse event `{ x, y }`.
  ---@param itemCount integer Total number of rows.
  ---@return string? kind `"scrollbar"`, `"row"`, or nil when unhandled.
  ---@return integer? index 1-based row index when `kind == "row"`.
  function self:handleMouseDown(ev, itemCount)
    local cur = self.layout
    if not cur then
      return nil
    end
    if cur.track and inRect(ev.x, ev.y, cur.track) then
      if cur.thumb and ev.y >= cur.thumb.y and ev.y < cur.thumb.y + cur.thumb.height then
        self.dragging = true
        self.dragGrabY = ev.y - cur.thumb.y
      elseif cur.thumb and cur.travel > 0 and cur.maxScroll > 0 then
        local rel = math.max(0, math.min(cur.travel, ev.y - cur.track.y - cur.thumb.height / 2))
        self.scroll = math.floor(rel / cur.travel * cur.maxScroll + 0.5)
      else
        self.scroll = 0
      end
      return "scrollbar"
    end
    local idx = self:hitRow(ev.x, ev.y, itemCount)
    if idx then
      return "row", idx
    end
    return nil
  end

  ---Handle pointer movement for scrollbar dragging and track/row hover tracking.
  ---@param ev table Mouse event `{ x, y }`.
  ---@param itemCount integer Total number of rows.
  ---@return boolean dirty True when hover or scroll position changed.
  ---@return boolean draggingNow True when actively dragging the scrollbar thumb.
  function self:handleMouseMove(ev, itemCount)
    local cur = self.layout
    if not cur then
      return false, false
    end
    if self.dragging and cur.track and cur.thumb then
      if cur.travel > 0 and cur.maxScroll > 0 then
        local rel = math.max(0, math.min(cur.travel, ev.y - cur.track.y - self.dragGrabY))
        local nextScroll = math.floor(rel / cur.travel * cur.maxScroll + 0.5)
        if nextScroll ~= self.scroll then
          self.scroll = nextScroll
          return true, true
        end
      end
      return false, true
    end
    local nextHot = cur.track ~= nil and inRect(ev.x, ev.y, cur.track)
    local nextHover = nextHot and nil or self:hitRow(ev.x, ev.y, itemCount)
    if nextHot ~= self.scrollbarHot or nextHover ~= self.hoverIndex then
      self.scrollbarHot = nextHot
      self.hoverIndex = nextHover
      return true, false
    end
    return false, false
  end

  ---Handle pointer release to stop scrollbar dragging.
  ---@return boolean dirty True when dragging ended.
  function self:handleMouseUp()
    if self.dragging then
      self.dragging = false
      return true
    end
    return false
  end

  ---Handle mouse wheel scrolling.
  ---@param ev table Wheel event `{ deltaY, x?, y? }`.
  ---@param itemCount integer Total number of rows.
  ---@param guardRect? table Optional bounding rectangle that must contain `(ev.x, ev.y)`.
  ---@return boolean dirty True when scroll offset changed.
  function self:handleWheel(ev, itemCount, guardRect)
    if guardRect and (not ev or not inRect(ev.x, ev.y, guardRect)) then
      return false
    end
    local delta = ev and ev.deltaY or 0
    if delta == 0 then
      return false
    end
    local prev = self.scroll
    self.scroll = self.scroll + (delta > 0 and self.wheelStep or -self.wheelStep)
    self:clampScroll(itemCount)
    return self.scroll ~= prev
  end

  ---Compute the next index (selectable) or scroll offset (read-only) for navigation keys.
  ---@param ev table Key event `{ code, key }`.
  ---@param itemCount integer Total number of rows.
  ---@param currentIndex? integer Current 1-based selected index (for selectable lists).
  ---@return boolean handled True when the key was handled.
  ---@return integer? nextIndex Updated 1-based selected index (selectable lists only).
  function self:handleKeyDown(ev, itemCount, currentIndex)
    if not ev then
      return false
    end
    local code = ev.code or ev.key or ""
    local page = self.layout and self.layout.visibleRows or self.defaultPage
    if not self.selectable then
      local last = self.layout and self.layout.maxScroll or 0
      local targets = {
        ArrowUp = self.scroll - 1,
        ArrowDown = self.scroll + 1,
        PageUp = self.scroll - page,
        PageDown = self.scroll + page,
        Home = 0,
        End = last,
      }
      if targets[code] == nil then
        return false
      end
      local nextOffset = math.max(0, math.min(last, targets[code]))
      if nextOffset ~= self.scroll then
        self.scroll = nextOffset
        return true
      end
      return false
    end
    if itemCount <= 0 then
      return false
    end
    local cur = currentIndex or 1
    local targets = {
      ArrowUp = math.max(1, cur - 1),
      ArrowDown = math.min(itemCount, cur + 1),
      PageUp = math.max(1, cur - page),
      PageDown = math.min(itemCount, cur + page),
      Home = 1,
      End = itemCount,
    }
    if targets[code] == nil then
      return false
    end
    return true, targets[code]
  end

  ---Paint the sunken frame, rows (or empty state), and native mini_scrollbar.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@param rect table Bounding rectangle `{ x, y, width, height }`.
  ---@param itemCount integer Total number of rows.
  ---@param opts table `{ rowHeight?, scrollFloor?, minInnerOne?, keepVisibleIndex?, isSelected?, paintRow, paintEmpty? }`.
  ---@return table layout Computed layout.
  function self:paint(gc, rect, itemCount, opts)
    local cur = self:computeLayout(rect, itemCount, opts.rowHeight, opts)
    M.paintSurface(gc, rect)
    if itemCount == 0 then
      if opts.paintEmpty then
        opts.paintEmpty(gc, cur)
      end
    else
      for row = 0, cur.visibleRows - 1 do
        local idx = self.scroll + row + 1
        if idx > itemCount then
          break
        end
        local ry = cur.rowY + row * cur.rowHeight
        local selected = opts.isSelected and opts.isSelected(idx) or false
        local hovered = self.selectable and self.hoverIndex == idx
        local rowFill = self.selectable
            and M.paintRowChrome(gc, cur.rowX, ry, cur.rowW, cur.rowHeight, selected, hovered)
          or gc.theme.color.window_face
        opts.paintRow(gc, idx, cur.rowX, ry, cur.rowW, cur.rowHeight, rowFill, selected, hovered)
      end
      M.paintScrollbar(gc, cur, self.scrollbarHot or self.dragging)
    end
    return cur
  end

  return self
end

return M
