local Theme = require("src.ui.theme")
local UnicodeNames = require("src.unicode.names")
local M = {}

M.CANVAS_WIDTH = 264
M.CANVAS_HEIGHT = 206

local TOOLBAR_HEIGHT = 20
local HUD_HEIGHT = 52
local WELL_INSET = 3
local LOUPE_SIZE = 42
local BTN_HEIGHT = 16
local BTN_GAP = 3
local CHIP_PADDING = 8
local CHIP_GAP = 4
local DRAG_THRESHOLD = 3
local ZOOM_STEPS = { 0.5, 1, 2, 3, 4, 6, 8 }

---Create a Color value with explicit RGBA channels.
---@param r integer Red byte.
---@param g integer Green byte.
---@param b integer Blue byte.
---@param a integer Alpha byte.
---@return Color|table color Color instance or table.
function M.makeColor(r, g, b, a)
  if type(Color) == "function" or type(Color) == "table" then
    local ok, value = pcall(Color, { r = r, g = g, b = b, a = a })
    if ok and value then
      return value
    end
  end
  return { red = r, green = g, blue = b, alpha = a }
end

---Blend two RGBA colors linearly.
---@param a Color|table First color.
---@param b Color|table Second color.
---@param t number Blend ratio in [0, 1].
---@return Color|table blended Blended color.
function M.blend(a, b, t)
  local r = math.floor((a.red or 0) + ((b.red or 0) - (a.red or 0)) * t + 0.5)
  local g = math.floor((a.green or 0) + ((b.green or 0) - (a.green or 0)) * t + 0.5)
  local bl = math.floor((a.blue or 0) + ((b.blue or 0) - (a.blue or 0)) * t + 0.5)
  local al = math.floor((a.alpha or 255) + ((b.alpha or 255) - (a.alpha or 255)) * t + 0.5)
  return M.makeColor(r, g, bl, al)
end

---Compute perceived brightness in [0, 255] for a color.
---@param color Color|table? Color value.
---@return number luma Perceived brightness.
local function colorLuma(color)
  if not color then
    return 0
  end
  return 0.299 * (color.red or 0) + 0.587 * (color.green or 0) + 0.114 * (color.blue or 0)
end

---Choose high-contrast monochrome ink RGB values for the active editor surface.
---@param colors table Theme colors.
---@return integer r Red byte.
---@return integer g Green byte.
---@return integer b Blue byte.
function M.specimenInkRgb(colors)
  local surface = colors and (colors.editor_face or colors.window_face)
  if surface and colorLuma(surface) > 150 then
    return 24, 24, 28
  end
  return 244, 240, 232
end

---Format a single Unicode character as its U+XXXX codepoint for readouts.
---The character itself is never painted. The UI font cannot render many glyphs reliably.
---@param ch? string Single Unicode character.
---@return string label Codepoint label or "?" when no codepoint is available.
function M.formatCharLabel(ch)
  if type(ch) ~= "string" or ch == "" then
    return "?"
  end
  local ok, cp = pcall(utf8.codepoint, ch)
  if not ok or not cp then
    return "?"
  end
  return string.format("U+%04X", cp)
end

---Look up the official Unicode character name for a single character.
---@param ch? string Single Unicode character.
---@return string name Unicode name or empty string.
function M.unicodeName(ch)
  if type(ch) ~= "string" or ch == "" then
    return ""
  end
  local ok, cp = pcall(utf8.codepoint, ch)
  if not ok or not cp then
    return ""
  end
  return UnicodeNames.name(cp) or string.format("U+%04X", cp)
end

---Paint a subtle checkerboard pattern inside a rectangle.
---@param gc GraphicsContext Canvas graphics context.
---@param rect table Rectangle `{ x, y, width, height }`.
---@param colors table Theme colors.
---@param step? integer Checker square size; defaults to 5.
function M.paintChecker(gc, rect, colors, step)
  local base = colors.editor_face or colors.window_face
  local alt = M.blend(base, colors.text or colors.button_normal_text, 0.08)
  step = step or 5
  local xEnd = rect.x + rect.width
  local yEnd = rect.y + rect.height
  gc.color = alt
  for y = rect.y, yEnd - 1, step do
    local parity = ((y - rect.y) // step) % 2
    for x = rect.x, xEnd - 1, step do
      if (((x - rect.x) // step) + parity) % 2 == 1 then
        gc:fillRect(Rectangle(x, y, math.min(step, xEnd - x), math.min(step, yEnd - y)))
      end
    end
  end
end

---Paint a crisp 1px-bordered metadata chip matching Asemode's badge style.
---@param gc GraphicsContext Canvas graphics context.
---@param x integer Chip left edge.
---@param y integer Chip top edge.
---@param width integer Chip width.
---@param height integer Chip height.
---@param label string Chip text.
---@param borderColor Color|table Border color.
---@param fillColor Color|table Fill color.
---@param textColor Color|table Text color.
function M.paintBadgePill(gc, x, y, width, height, label, borderColor, fillColor, textColor)
  gc.color = borderColor
  gc:fillRect(Rectangle(x, y, width, height))
  gc.color = fillColor
  gc:fillRect(Rectangle(x + 1, y + 1, math.max(0, width - 2), math.max(0, height - 2)))
  gc.color = textColor
  local measured = gc:measureText(label)
  local textY = y + math.max(0, (height - (measured.height or 8)) // 2) + 1
  Theme.drawCenteredText(gc, { x = x, y = y, width = width, height = height }, label, textY)
end

---Shorten a filename first, then limit the widest badge labels if needed.
---@param gc GraphicsContext Canvas graphics context.
---@param chips table[] Inspector badges.
---@param width integer Available width of the badge row.
---@return integer textLimit Maximum badge label width.
---@return integer? filenameLimit Maximum filename label width when shortened separately.
local function chipTextLimit(gc, chips, width)
  local widths = {}
  local total = 0
  local filenameWidth
  for _, chip in ipairs(chips) do
    if chip.text and chip.text ~= "" then
      local textWidth = gc:measureText(chip.text).width
      widths[#widths + 1] = textWidth
      total = total + textWidth
      if chip.filename then
        filenameWidth = textWidth
      end
    end
  end
  local remaining = width - #widths * CHIP_PADDING - math.max(0, #widths - 1) * CHIP_GAP
  if total <= remaining then
    return width
  end
  if filenameWidth then
    local filenameLimit = filenameWidth - (total - remaining)
    if filenameLimit >= gc:measureText("...").width then
      return width, filenameLimit
    end
  end
  table.sort(widths)
  for i, textWidth in ipairs(widths) do
    local limit = remaining // (#widths - i + 1)
    if textWidth > limit then
      return limit
    end
    remaining = remaining - textWidth
  end
  return width
end

---Check whether a point falls inside a rectangle.
---@param x number Pointer X.
---@param y number Pointer Y.
---@param rect table? Rectangle `{ x, y, width, height }`.
---@return boolean inside True when inside bounds.
local function inRect(x, y, rect)
  return rect ~= nil
    and x >= rect.x
    and y >= rect.y
    and x < rect.x + rect.width
    and y < rect.y + rect.height
end

local function artworkRect(layout, fitMode)
  return layout and (fitMode and layout.fitInner or layout.inner)
end

local function contentTop(inner, drawH)
  if drawH <= inner.height then
    return inner.y + (inner.height - drawH) / 2
  end
  return inner.y + 4
end

local function verticalPanRange(inner, drawH, clearTop)
  local minPanY = drawH > inner.height and inner.height - drawH - 8 or 0
  -- Let the user pull covered rows down past the floating buttons.
  local maxPanY = math.max(0, clearTop - contentTop(inner, drawH))
  return minPanY, maxPanY
end

---Format a numeric zoom factor into a short badge string.
---@param zoom number Zoom multiplier.
---@param fitMode boolean Whether fit-to-view is active.
---@return string label Formatted zoom label.
local function formatZoom(zoom, fitMode)
  if fitMode then
    return "Fit"
  end
  if math.abs(zoom - math.floor(zoom + 0.5)) < 0.05 then
    return string.format("%d×", math.floor(zoom + 0.5))
  end
  return string.format("%.1f×", zoom)
end

---Find the next zoom step above or below the current factor.
---@param current number Current zoom factor.
---@param dir integer Positive to zoom in, negative to zoom out.
---@return number nextZoom Target zoom factor.
local function nextZoomStep(current, dir)
  if dir > 0 then
    for _, step in ipairs(ZOOM_STEPS) do
      if step > current + 0.01 then
        return step
      end
    end
    return ZOOM_STEPS[#ZOOM_STEPS]
  end
  for i = #ZOOM_STEPS, 1, -1 do
    if ZOOM_STEPS[i] < current - 0.01 then
      return ZOOM_STEPS[i]
    end
  end
  return ZOOM_STEPS[1]
end

---Create a unified Canvas-First Loupe Deck controller for Tileset and Font import dialogs.
---@param adapter table Mode adapter implementing tileset or font rendering and hit-testing.
---@return table deck Interactive preview deck controller.
function M.new(adapter)
  local self = {
    adapter = adapter,
    zoom = adapter.initialZoom or 2,
    fitMode = adapter.initialFit == true,
    panX = 0,
    panY = 0,
    showGrid = true,
    showOverlay = adapter.defaultOverlay == true,
    hoverItem = nil,
    lastHoveredIndex = nil,
    pinnedIndex = nil,
    hoverButton = nil,
    pressedButton = nil,
    dragging = false,
    movedDuringDrag = false,
    dragStartX = 0,
    dragStartY = 0,
    panStartX = 0,
    panStartY = 0,
    layout = nil,
    drawRect = nil,
    buttons = {},
  }

  ---Reset zoom, pan, hover, and pin state to defaults for a newly loaded asset.
  function self:resetView()
    self.zoom = adapter.initialZoom or 2
    self.fitMode = adapter.initialFit == true
    self.panX = 0
    self.panY = 0
    self.hoverItem = nil
    self.lastHoveredIndex = nil
    self.pinnedIndex = nil
    self.dragging = false
    self.movedDuringDrag = false
  end

  ---Recenter pan without changing zoom or pinned cell.
  function self:centerPan()
    self.panX = 0
    self.panY = 0
  end

  ---Compute the effective zoom scale for the active content and viewport size.
  ---@param inner table Inner viewport rectangle `{ x, y, width, height }`.
  ---@param contentW number Unscaled content width.
  ---@param contentH number Unscaled content height.
  ---@return number zoom Effective zoom scale.
  function self:effectiveZoom(inner, contentW, contentH)
    if contentW <= 0 or contentH <= 0 then
      return 1
    end
    if self.fitMode then
      local pad = 8
      local availW = math.max(1, inner.width - 2 * pad)
      local availH = math.max(1, inner.height - 2 * pad)
      local scale = math.min(availW / contentW, availH / contentH)
      if scale >= 1 then
        return math.max(1, math.floor(scale * 2) / 2)
      end
      return math.max(0.25, scale)
    end
    return self.zoom
  end

  ---Clamp pan offsets so zoomed content stays reachable inside the viewport.
  ---@param inner table Inner viewport rectangle.
  ---@param drawW number Scaled content width.
  ---@param drawH number Scaled content height.
  ---@param clearTop integer First row below the floating buttons.
  function self:clampPan(inner, drawW, drawH, clearTop)
    if drawW <= inner.width then
      self.panX = 0
    else
      local maxPanX = (drawW - inner.width) / 2 + 8
      self.panX = math.max(-maxPanX, math.min(maxPanX, self.panX))
    end
    local minPanY, maxPanY = verticalPanRange(inner, drawH, clearTop)
    self.panY = math.max(minPanY, math.min(maxPanY, self.panY))
  end

  ---Compute scaled content origin `(drawX, drawY)` from pan offsets and viewport bounds.
  ---@param inner table Inner viewport rectangle.
  ---@param drawW number Scaled content width.
  ---@param drawH number Scaled content height.
  ---@return integer drawX Content left coordinate.
  ---@return integer drawY Content top coordinate.
  local function contentOrigin(inner, drawW, drawH)
    local drawX = inner.x + math.floor((inner.width - drawW) / 2 + self.panX + 0.5)
    local drawY = math.floor(contentTop(inner, drawH) + self.panY + 0.5)
    return drawX, drawY
  end

  ---Step zoom in or out, optionally anchored around a viewport pointer coordinate.
  ---@param dir integer Positive to zoom in, negative to zoom out.
  ---@param anchorX? number Optional pointer X in canvas coordinates.
  ---@param anchorY? number Optional pointer Y in canvas coordinates.
  ---@return boolean changed True when zoom changed.
  function self:stepZoom(dir, anchorX, anchorY)
    local layout = self.layout
    local inner = artworkRect(layout, self.fitMode)
    local cw, ch = adapter:contentSize()
    local cur = (inner and cw > 0 and ch > 0) and self:effectiveZoom(inner, cw, ch) or self.zoom
    local target = nextZoomStep(cur, dir)
    if math.abs(target - cur) < 0.001 and not self.fitMode then
      return false
    end
    if inner and anchorX and anchorY and cur > 0 and cw > 0 and ch > 0 then
      local curW = math.max(1, math.floor(cw * cur + 0.5))
      local curH = math.max(1, math.floor(ch * cur + 0.5))
      local curX, curY = contentOrigin(inner, curW, curH)
      local relX = (anchorX - curX) / cur
      local relY = (anchorY - curY) / cur
      local nextW = math.max(1, math.floor(cw * target + 0.5))
      local nextH = math.max(1, math.floor(ch * target + 0.5))
      local desiredX = anchorX - relX * target
      local desiredY = anchorY - relY * target
      local manual = layout.inner
      self.panX = desiredX - (manual.x + (manual.width - nextW) / 2)
      self.panY = desiredY - contentTop(manual, nextH)
      self:clampPan(manual, nextW, nextH, layout.fitInner.y)
    end
    self.fitMode = false
    self.zoom = target
    return true
  end

  ---Compute canvas sub-regions and clickable toolbar/HUD button rectangles.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@return table layout Computed deck layout.
  function self:computeLayout(gc)
    local w, h = gc.width, gc.height
    local toolbarH = TOOLBAR_HEIGHT
    local hudH = math.min(HUD_HEIGHT, math.max(36, h - toolbarH - 48))
    local viewH = math.max(1, h - hudH)
    local viewRect = { x = 0, y = 0, width = w, height = viewH }
    local inner = {
      x = WELL_INSET,
      y = WELL_INSET,
      width = math.max(1, w - 2 * WELL_INSET),
      height = math.max(1, viewH - 2 * WELL_INSET),
    }
    local toolbar = { x = inner.x, y = inner.y, width = inner.width, height = toolbarH }
    local fitInner = {
      x = inner.x,
      y = inner.y + toolbarH,
      width = inner.width,
      height = math.max(1, inner.height - toolbarH),
    }
    local hudRect = { x = 0, y = viewH, width = w, height = h - viewH }

    local buttons = {}
    ---Append a clickable button descriptor to the deck button list.
    ---@param id string Button identifier.
    ---@param label string Button text.
    ---@param x integer Left coordinate.
    ---@param y integer Top coordinate.
    ---@param bw integer Width in pixels.
    ---@param bh integer Height in pixels.
    ---@param opts? table Optional `{ active, enabled, pill }`.
    ---@return integer nextX Next horizontal button position.
    local function addBtn(id, label, x, y, bw, bh, opts)
      opts = opts or {}
      buttons[#buttons + 1] = {
        id = id,
        label = label,
        x = x,
        y = y,
        width = bw,
        height = bh,
        active = opts.active == true,
        enabled = opts.enabled ~= false,
        pill = opts.pill == true,
      }
      return x + bw + BTN_GAP
    end

    -- Top toolbar: Left zoom controls
    local by = toolbar.y + (toolbar.height - BTN_HEIGHT) // 2
    local cw, ch = adapter:contentSize()
    local curZoom = self:effectiveZoom(fitInner, cw, ch)
    local zoomLabel = formatZoom(curZoom, self.fitMode)
    local lx = toolbar.x + 1
    lx = addBtn("zoomOut", "-", lx, by, 16, BTN_HEIGHT)
    lx = addBtn("zoomCycle", zoomLabel, lx, by, 28, BTN_HEIGHT, { pill = true })
    lx = addBtn("zoomIn", "+", lx, by, 16, BTN_HEIGHT)
    lx = addBtn("zoomFit", "Fit", lx, by, 22, BTN_HEIGHT, { active = self.fitMode })
    lx = addBtn(
      "zoom4x",
      "4×",
      lx,
      by,
      20,
      BTN_HEIGHT,
      { active = not self.fitMode and math.abs(self.zoom - 4) < 0.05 }
    )

    -- Top toolbar: Right view controls (built right-to-left)
    local rx = toolbar.x + toolbar.width - 1
    ---Append a right-aligned toolbar button when horizontal room permits.
    ---@param id string Button identifier.
    ---@param label string Button text.
    ---@param opts? table Optional `{ active, enabled, pill }`.
    local function addRightBtn(id, label, opts)
      local measured = gc:measureText(label)
      local bw = math.max(22, (measured.width or 20) + 10)
      local x = rx - bw
      if x < lx + 4 then
        return
      end
      rx = x - BTN_GAP
      addBtn(id, label, x, by, bw, BTN_HEIGHT, opts)
    end

    local overlayLabel = adapter.overlayLabel or "Guides"
    addRightBtn("toggleOverlay", overlayLabel, { active = self.showOverlay })
    addRightBtn("toggleGrid", "Lines", { active = self.showGrid })

    -- Docked HUD right-side action buttons
    local hudBtnW = 46
    local hudBtnH = 16
    local hudBtnX = w - hudBtnW - 4
    local hudBtnY1 = hudRect.y + math.max(4, (hudRect.height - (hudBtnH * 2 + 4)) // 2)
    local hudBtnY2 = hudBtnY1 + hudBtnH + 4
    local hasPinned = self.pinnedIndex ~= nil
    addBtn("unpin", hasPinned and "Unpin" or "Pin", hudBtnX, hudBtnY1, hudBtnW, hudBtnH, {
      enabled = hasPinned or self.hoverItem ~= nil or adapter:hasContent(),
      active = hasPinned,
    })
    addBtn("center", "Center", hudBtnX, hudBtnY2, hudBtnW, hudBtnH, {
      enabled = adapter:hasContent() and (self.panX ~= 0 or self.panY ~= 0 or not self.fitMode),
    })

    local layout = {
      width = w,
      height = h,
      toolbarRect = toolbar,
      viewRect = viewRect,
      inner = inner,
      fitInner = fitInner,
      hudRect = hudRect,
      loupeRect = {
        x = 4,
        y = hudRect.y + math.max(3, (hudRect.height - LOUPE_SIZE) // 2),
        width = LOUPE_SIZE,
        height = LOUPE_SIZE,
      },
      hudTextX = 4 + LOUPE_SIZE + 8,
      hudTextW = math.max(40, hudBtnX - (4 + LOUPE_SIZE + 8) - 6),
      buttons = buttons,
    }
    self.layout = layout
    self.buttons = buttons
    return layout
  end

  ---Return the pinned, hovered, last hovered, or default item in that order.
  ---@return table? item Inspected tile or glyph item.
  function self:inspectedItem()
    if not adapter:hasContent() then
      return nil
    end
    if self.pinnedIndex ~= nil and adapter.itemByIndex then
      local pinned = adapter:itemByIndex(self.pinnedIndex)
      if pinned then
        return pinned
      end
      self.pinnedIndex = nil
    end
    if self.hoverItem then
      return self.hoverItem
    end
    if self.lastHoveredIndex ~= nil then
      local lastHovered = adapter:itemByIndex(self.lastHoveredIndex)
      if lastHovered then
        return lastHovered
      end
    end
    return adapter.defaultItem and adapter:defaultItem() or nil
  end

  ---Build the shared viewState table passed to adapter paint/hit-test callbacks.
  ---@return table state Current deck view flags.
  function self:viewState()
    return {
      zoom = self.zoom,
      fitMode = self.fitMode,
      panX = self.panX,
      panY = self.panY,
      showGrid = self.showGrid,
      showOverlay = self.showOverlay,
      hoverItem = self.hoverItem,
      pinnedIndex = self.pinnedIndex,
    }
  end

  ---Find a toolbar or HUD button at canvas coordinates.
  ---@param x number Pointer X.
  ---@param y number Pointer Y.
  ---@return table? button Matching button descriptor.
  local function buttonAt(x, y)
    for _, btn in ipairs(self.buttons or {}) do
      if inRect(x, y, btn) then
        return btn
      end
    end
    return nil
  end

  local function artworkAt(ev)
    return inRect(ev.x, ev.y, artworkRect(self.layout, self.fitMode)) and not buttonAt(ev.x, ev.y)
  end

  ---Execute a toolbar or HUD button action.
  ---@param btn table Button descriptor.
  ---@param mouseButton? integer Mouse button constant.
  ---@return boolean dirty True when canvas should repaint.
  local function activateButton(btn, mouseButton)
    if not btn or not btn.enabled then
      return false
    end
    local rightBtn = MouseButton and MouseButton.RIGHT or 2
    local id = btn.id
    if id == "zoomIn" then
      return self:stepZoom(1)
    elseif id == "zoomOut" then
      return self:stepZoom(-1)
    elseif id == "zoomCycle" then
      return self:stepZoom(mouseButton == rightBtn and -1 or 1)
    elseif id == "zoomFit" then
      self.fitMode = true
      self.panX, self.panY = 0, 0
      return true
    elseif id == "zoom4x" then
      self.fitMode = false
      self.zoom = 4
      return true
    elseif id == "toggleGrid" then
      self.showGrid = not self.showGrid
      return true
    elseif id == "toggleOverlay" then
      self.showOverlay = not self.showOverlay
      return true
    elseif id == "unpin" then
      if self.pinnedIndex ~= nil then
        self.pinnedIndex = nil
        return true
      end
      local item = self:inspectedItem()
      if item and item.index ~= nil then
        self.pinnedIndex = item.index
        return true
      end
      return false
    elseif id == "center" then
      self.panX, self.panY = 0, 0
      if not self.fitMode then
        self.fitMode = false
        self.zoom = adapter.initialZoom or 2
      end
      return true
    end
    return false
  end

  ---Handle mouse press on toolbar buttons or grid viewport.
  ---@param ev table Mouse event `{ x, y, button }`.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleMouseDown(ev)
    local btn = buttonAt(ev.x, ev.y)
    if btn then
      if btn.enabled then
        self.pressedButton = btn.id
        return true
      end
      return false
    end
    if inRect(ev.x, ev.y, artworkRect(self.layout, self.fitMode)) and adapter:hasContent() then
      self.dragging = true
      self.movedDuringDrag = false
      self.dragStartX = ev.x
      self.dragStartY = ev.y
      self.panStartX = self.panX
      self.panStartY = self.panY
      return false
    end
    return false
  end

  ---Handle pointer movement for button hover, viewport panning, and cell inspection.
  ---@param ev table Mouse event `{ x, y }`.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleMouseMove(ev)
    local dirty = false
    if self.dragging then
      local dx = ev.x - self.dragStartX
      local dy = ev.y - self.dragStartY
      if math.abs(dx) > DRAG_THRESHOLD or math.abs(dy) > DRAG_THRESHOLD then
        self.movedDuringDrag = true
      end
      if self.movedDuringDrag then
        self.panX = self.panStartX + dx
        self.panY = self.panStartY + dy
        self.hoverItem = nil
        return true
      end
    end

    local btn = buttonAt(ev.x, ev.y)
    local nextHoverBtn = btn and btn.id or nil
    if self.hoverButton ~= nextHoverBtn then
      self.hoverButton = nextHoverBtn
      dirty = true
    end

    local inner = artworkRect(self.layout, self.fitMode)
    if not btn and inRect(ev.x, ev.y, inner) and self.drawRect then
      local hit = adapter:hitTest(ev.x, ev.y, self.drawRect, self:viewState())
      local prevIdx = self.hoverItem and self.hoverItem.index
      local nextIdx = hit and hit.index
      if prevIdx ~= nextIdx then
        self.hoverItem = hit
        if nextIdx ~= nil and adapter.retainLastHover then
          self.lastHoveredIndex = nextIdx
        end
        dirty = true
      end
    elseif self.hoverItem ~= nil then
      self.hoverItem = nil
      dirty = true
    end

    return dirty
  end

  ---Handle pointer release for button activation or click-to-pin cell selection.
  ---@param ev table Mouse event `{ x, y, button }`.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleMouseUp(ev)
    if self.pressedButton then
      local pressed = self.pressedButton
      self.pressedButton = nil
      local btn = buttonAt(ev.x, ev.y)
      if btn and btn.id == pressed then
        activateButton(btn, ev.button)
      end
      return true
    end
    if self.dragging then
      local wasPan = self.movedDuringDrag
      self.dragging = false
      self.movedDuringDrag = false
      if not wasPan and self.drawRect and artworkAt(ev) then
        local hit = adapter:hitTest(ev.x, ev.y, self.drawRect, self:viewState())
        if hit and hit.index ~= nil then
          if self.pinnedIndex == hit.index then
            self.pinnedIndex = nil
          else
            self.pinnedIndex = hit.index
          end
          return true
        end
      end
      return wasPan
    end
    return false
  end

  ---Handle mouse wheel zoom anchored toward the cursor inside the viewport.
  ---@param ev table Mouse wheel event `{ x, y, deltaY }`.
  ---@return boolean dirty True when zoom changed.
  function self:handleWheel(ev)
    if not adapter:hasContent() or not ev or (ev.deltaY or 0) == 0 or not artworkAt(ev) then
      return false
    end
    local dir = (ev.deltaY < 0) and 1 or -1
    return self:stepZoom(dir, ev.x, ev.y)
  end

  ---Handle trackpad pinch-to-zoom events.
  ---@param ev table Touch event `{ magnification, x, y }`.
  ---@return boolean dirty True when zoom changed.
  function self:handleTouchMagnify(ev)
    if not adapter:hasContent() or not ev or (ev.magnification or 0) == 0 or not artworkAt(ev) then
      return false
    end
    return self:stepZoom(ev.magnification > 0 and 1 or -1, ev.x, ev.y)
  end

  ---Handle double-click in viewport to toggle between Fit and 3x inspection zoom.
  ---@param ev table Mouse event `{ x, y }`.
  ---@return boolean dirty True when view changed.
  function self:handleDoubleClick(ev)
    if not (adapter:hasContent() and artworkAt(ev)) then
      return false
    end
    if self.fitMode then
      self.fitMode = false
      self.zoom = 3
    else
      self.fitMode = true
    end
    self.panX, self.panY = 0, 0
    return true
  end

  ---Handle keyboard shortcuts when the preview canvas has focus.
  ---@param ev table Key event `{ code, key }`.
  ---@return boolean dirty True when view or selection changed.
  function self:handleKeyDown(ev)
    if not ev then
      return false
    end
    local code = ev.code or ev.key or ""
    if code == "Equal" or code == "Plus" or code == "+" or code == "=" then
      return self:stepZoom(1)
    elseif code == "Minus" or code == "-" then
      return self:stepZoom(-1)
    elseif code == "Digit0" or code == "0" then
      self.fitMode = true
      self.panX, self.panY = 0, 0
      return true
    elseif code == "Escape" then
      if self.pinnedIndex ~= nil then
        self.pinnedIndex = nil
        return true
      end
      return false
    elseif
      (code == "ArrowRight" or code == "ArrowLeft" or code == "ArrowDown" or code == "ArrowUp")
      and adapter:hasContent()
    then
      local count = adapter:itemCount()
      if count <= 0 then
        return false
      end
      local cols = adapter.gridColumns and adapter:gridColumns() or 16
      local cur = self.pinnedIndex or (self.hoverItem and self.hoverItem.index) or 0
      local delta = 0
      if code == "ArrowRight" then
        delta = 1
      elseif code == "ArrowLeft" then
        delta = -1
      elseif code == "ArrowDown" then
        delta = cols
      elseif code == "ArrowUp" then
        delta = -cols
      end
      local nextIdx = math.max(0, math.min(count - 1, cur + delta))
      if nextIdx ~= self.pinnedIndex then
        self.pinnedIndex = nextIdx
        return true
      end
    end
    return false
  end

  ---Paint one native-styled compact deck button.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@param btn table Button descriptor.
  ---@param colors table Theme colors.
  local function paintButton(gc, btn, colors)
    local state = "normal"
    if not btn.enabled then
      state = "normal"
    elseif self.pressedButton == btn.id then
      state = "pushed"
    elseif btn.active then
      state = "active"
    elseif self.hoverButton == btn.id then
      state = "hot"
    end
    if btn.pill then
      local border = (state == "hot" or state == "active") and colors.selected
        or Theme.disabledIconColor(colors)
      local fill = colors.window_face
      local textColor = Theme.actionColor(colors, "button_" .. state, btn.enabled)
      M.paintBadgePill(gc, btn.x, btn.y, btn.width, btn.height, btn.label, border, fill, textColor)
    else
      Theme.toolButton(gc, btn, state, false)
      local measured = gc:measureText(btn.label)
      local textY = btn.y + math.max(0, (btn.height - (measured.height or 8)) // 2)
      gc.color = Theme.toolIconColors(colors, state, btn.enabled)
      Theme.drawCenteredText(gc, btn, btn.label, textY)
    end
  end

  ---Paint subtle edge pan indicators when zoomed content exceeds the viewport.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@param inner table Inner viewport rectangle.
  ---@param drawW number Scaled content width.
  ---@param drawH number Scaled content height.
  ---@param clearTop integer First row below the floating buttons.
  ---@param colors table Theme colors.
  local function paintPanIndicators(gc, inner, drawW, drawH, clearTop, colors)
    local thumbColor = M.blend(colors.editor_face or colors.window_face, colors.text, 0.35)
    gc.color = thumbColor
    if drawW > inner.width then
      local trackW = math.max(12, inner.width - 12)
      local barW = math.max(18, math.floor(trackW * (inner.width / drawW)))
      local span = math.max(1, (drawW - inner.width) + 16)
      local norm = math.max(0, math.min(1, 0.5 - self.panX / span))
      local bx = inner.x + 6 + math.floor(norm * math.max(0, trackW - barW))
      gc:fillRect(Rectangle(bx, inner.y + inner.height - 4, barW, 2))
    end
    if drawH > inner.height then
      local trackH = math.max(12, inner.height - 12)
      local barH = math.max(18, math.floor(trackH * (inner.height / drawH)))
      local minPanY, maxPanY = verticalPanRange(inner, drawH, clearTop)
      local norm = (maxPanY - self.panY) / (maxPanY - minPanY)
      local by = inner.y + 6 + math.floor(norm * math.max(0, trackH - barH))
      gc:fillRect(Rectangle(inner.x + inner.width - 4, by, 2, barH))
    end
  end

  ---Paint the complete Canvas-First Loupe Deck: toolbar, hero grid, and docked HUD.
  ---@param gc GraphicsContext Canvas graphics context.
  function self:paint(gc)
    local colors = gc.theme.color
    local w, h = gc.width, gc.height
    local layout = self:computeLayout(gc)

    -- Clear window face background
    gc.color = colors.window_face
    gc:fillRect(Rectangle(0, 0, w, h))

    -- 1. Hero Full-Width Viewport Well
    Theme.previewSurface(gc, layout.viewRect, WELL_INSET)
    local inner = artworkRect(layout, self.fitMode)
    local errMsg = adapter.errorText and adapter:errorText() or nil
    if not adapter:hasContent() then
      self.drawRect = nil
      gc.color = errMsg and M.makeColor(235, 110, 96, 255) or Theme.placeholderColor(colors)
      local message = errMsg or adapter:emptyText()
      local lines = {}
      for line in (message .. "\n"):gmatch("(.-)\n") do
        lines[#lines + 1] = line
      end
      if #lines == 1 then
        Theme.drawCenteredText(gc, layout.fitInner, message)
      else
        local lineHeight = gc:measureText(lines[1]).height or 8
        local lineGap = 2
        local blockHeight = #lines * lineHeight + (#lines - 1) * lineGap
        local y = layout.fitInner.y + (layout.fitInner.height - blockHeight) // 2
        for _, line in ipairs(lines) do
          Theme.drawCenteredText(gc, layout.fitInner, line, y)
          y = y + lineHeight + lineGap
        end
      end
    else
      M.paintChecker(gc, layout.inner, colors, 6)
      local contentW, contentH = adapter:contentSize()
      local zoom = self:effectiveZoom(inner, contentW, contentH)
      local drawW = math.max(1, math.floor(contentW * zoom + 0.5))
      local drawH = math.max(1, math.floor(contentH * zoom + 0.5))
      self:clampPan(inner, drawW, drawH, layout.fitInner.y)
      local drawX, drawY = contentOrigin(inner, drawW, drawH)
      self.drawRect = {
        x = drawX,
        y = drawY,
        width = drawW,
        height = drawH,
        zoom = zoom,
        inner = inner,
      }

      local clipped = gc.save and gc.beginPath and gc.rect and gc.clip and gc.restore
      if clipped then
        gc:save()
        gc:beginPath()
        gc:rect(Rectangle(inner.x, inner.y, inner.width, inner.height))
        gc:clip()
      end
      adapter:paintContent(gc, self.drawRect, self:viewState(), colors)
      paintPanIndicators(gc, inner, drawW, drawH, layout.fitInner.y, colors)
      if clipped then
        gc:restore()
      end
    end

    -- 2. Docked Horizontal Inspector HUD Strip
    local hr = layout.hudRect
    local hudFill = M.blend(colors.window_face, colors.editor_face or colors.window_face, 0.08)
    gc.color = hudFill
    gc:fillRect(Rectangle(hr.x, hr.y, hr.width, hr.height))
    gc.color = Theme.disabledIconColor(colors)
    gc:fillRect(Rectangle(hr.x, hr.y, hr.width, 1))

    -- Left: Magnifier Loupe Well
    local lr = layout.loupeRect
    Theme.previewSurface(gc, lr, 2)
    local loupeInner = {
      x = lr.x + 2,
      y = lr.y + 2,
      width = math.max(1, lr.width - 4),
      height = math.max(1, lr.height - 4),
    }
    M.paintChecker(gc, loupeInner, colors, 5)
    local item = self:inspectedItem()
    if item and adapter:hasContent() then
      local clipped = gc.save and gc.beginPath and gc.rect and gc.clip and gc.restore
      if clipped then
        gc:save()
        gc:beginPath()
        gc:rect(Rectangle(loupeInner.x, loupeInner.y, loupeInner.width, loupeInner.height))
        gc:clip()
      end
      adapter:paintLoupe(gc, loupeInner, item, self:viewState(), colors)
      if clipped then
        gc:restore()
      end
    end

    -- Center: Live Readout + Metadata Chips
    local summary = adapter:hudSummary(item, self:viewState())
    local tx = layout.hudTextX
    local tw = layout.hudTextW
    local line1Y = hr.y + 7
    gc.color = colors.text
    gc:fillText(Theme.fitText(gc, summary.title or "", tw), tx, line1Y)

    local line2Y = hr.y + 20
    if summary.subtitle and summary.subtitle ~= "" then
      gc.color = Theme.placeholderColor(colors)
      gc:fillText(Theme.fitText(gc, summary.subtitle, tw), tx, line2Y)
    end

    local chipY = hr.y + 33
    local chipX = tx
    local chipH = 13
    local maxChipX = tx + tw
    local chips = summary.chips or {}
    local textLimit, filenameLimit = chipTextLimit(gc, chips, tw)
    for _, chip in ipairs(chips) do
      local label = Theme.fitText(gc, chip.text or "", chip.filename and filenameLimit or textLimit)
      if label ~= "" then
        local measured = gc:measureText(label)
        local cw = measured.width + CHIP_PADDING
        if chipX + cw <= maxChipX then
          local borderColor = Theme.disabledIconColor(colors)
          local fillColor = colors.window_face
          local textColor = colors.text
          if chip.kind == "warn" then
            borderColor = M.makeColor(215, 95, 78, 255)
            fillColor = M.makeColor(215, 95, 78, 255)
            textColor = M.makeColor(255, 255, 255, 255)
          elseif chip.kind == "accent" then
            borderColor = colors.selected
            fillColor = colors.selected
            textColor = colors.selected_text or M.makeColor(255, 255, 255, 255)
          end
          M.paintBadgePill(gc, chipX, chipY, cw, chipH, label, borderColor, fillColor, textColor)
          chipX = chipX + cw + CHIP_GAP
        end
      end
    end

    -- 3. Paint all Toolbar & HUD Buttons
    for _, btn in ipairs(layout.buttons) do
      paintButton(gc, btn, colors)
    end
  end

  return self
end

---Attach an ImportPreviewDeck canvas widget with full zoom/pan/hover/keyboard handlers.
---@param d Dialog Destination Aseprite dialog.
---@param id string Canvas widget identifier.
---@param deck table Deck controller created by `M.new`.
---@param options? table Optional `{ width, height, vexpand }`.
---@return Dialog dialog Destination dialog for chaining.
function M.attachCanvas(d, id, deck, options)
  options = options or {}
  return d:canvas({
    id = id,
    width = options.width or M.CANVAS_WIDTH,
    height = options.height or M.CANVAS_HEIGHT,
    hexpand = true,
    vexpand = options.vexpand ~= false,
    onpaint = function(ev)
      deck:paint(ev.context)
    end,
    onmousedown = function(ev)
      if deck:handleMouseDown(ev) then
        d:repaint()
      end
    end,
    onmousemove = function(ev)
      if deck:handleMouseMove(ev) then
        d:repaint()
      end
    end,
    onmouseup = function(ev)
      if deck:handleMouseUp(ev) then
        d:repaint()
      end
    end,
    onwheel = function(ev)
      if deck:handleWheel(ev) then
        d:repaint()
      end
    end,
    ontouchmagnify = function(ev)
      if deck:handleTouchMagnify(ev) then
        d:repaint()
      end
    end,
    ondblclick = function(ev)
      if deck:handleDoubleClick(ev) then
        d:repaint()
      end
    end,
    onkeydown = function(ev)
      if deck:handleKeyDown(ev) then
        d:repaint()
      end
    end,
  })
end

return M
