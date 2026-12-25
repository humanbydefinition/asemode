local Theme = require("src.ui.theme")
local WarningIcon = require("src.ui.warning_icon")
local M = {}

M.WIDTH = 296
M.HEADER_HEIGHT = 14
M.TABS_HEIGHT = 22
M.CELL_SIZE_HEIGHT = 16
M.PREFLIGHT_HEIGHT = 64

local TAB_GAP = 3
local TAB_PAD_X = 8
local TAB_BADGE_GAP = 5
local TAB_BADGE_H = 12
local CARD_INSET = 3
local CARD_PAD_X = 7
local CARD_PAD_Y = 6
local JUMP_BTN_H = 17

local NOTICE_CATEGORIES = {
  DOCUMENT_VERSION_MIGRATED = { tag = "MIGRATE", summary = "migration", accent = false },
  MISSING_GLYPHS_AS_SPACES = { tag = "GLYPH", summary = "missing glyphs", accent = false },
  FONT_CLIPPING = { tag = "CLIP", summary = "clipping", accent = true },
  CELL_METRICS_CHANGED = { tag = "GRID", summary = "cell size", accent = false },
  LAYER_PRESENTATION_DISCARDED = { tag = "LAYER", summary = "layer transforms", accent = false },
  OPACITY_QUANTIZED = { tag = "LAYER", summary = "opacity", accent = false },
  LAYER_LABEL_CHANGED = { tag = "LAYER", summary = "layer names", accent = false },
  LAYER_NAMES_COLLAPSED = { tag = "LAYER", summary = "layer names", accent = false },
  LAYER_VARIANTS = { tag = "LAYER", summary = "layer splits", accent = false },
  HIDDEN_IMPORTED_CELLS = { tag = "CELL", summary = "hidden cells", accent = false },
  CELL_ROTATION_ROUNDED = { tag = "CELL", summary = "cell rotations", accent = false },
  ERROR = { tag = "ERROR", summary = "errors", accent = true },
}

---Check whether a point falls inside a rectangle.
---@param x number Pointer X.
---@param y number Pointer Y.
---@param rect table? Rectangle `{ x, y, width, height }`.
---@return boolean inside True when the point is inside the rectangle.
local function inRect(x, y, rect)
  return rect ~= nil
    and x >= rect.x
    and x < rect.x + rect.width
    and y >= rect.y
    and y < rect.y + rect.height
end

---Resolve a notice display category from a portable import diagnostic code.
---@param code? string Diagnostic code.
---@return table category `{ tag, summary, accent }`.
function M.classifyNotice(code)
  return NOTICE_CATEGORIES[code] or { tag = "INFO", summary = "changes", accent = false }
end

---Add the persistent top document header canvas (matching Asemode's split header).
---@param d Dialog Target dialog.
---@return fun(fileText: string, statsText: string) setHeader Updater for document text.
function M.addHeader(d)
  local fileText, statsText = "", ""
  d:canvas({
    id = "importHeader",
    width = M.WIDTH,
    height = M.HEADER_HEIGHT,
    hexpand = true,
    vexpand = false,
    autoscaling = true,
    onpaint = function(ev)
      local gc = ev.context
      local colors = gc.theme.color
      gc.color = colors.window_face
      gc:fillRect(Rectangle(0, 0, gc.width, gc.height))

      local left, right = fileText, statsText
      local gap = (left ~= "" and right ~= "") and 8 or 0
      local available = math.max(0, gc.width - gap)
      local leftW = gc:measureText(left).width
      local rightW = gc:measureText(right).width
      if leftW + rightW > available then
        local rightLimit = math.min(rightW, math.max(available // 2, available - leftW))
        right = Theme.fitText(gc, right, rightLimit)
        rightW = gc:measureText(right).width
        left = Theme.fitText(gc, left, math.max(0, available - rightW))
      end

      local textH = gc:measureText("Ag").height or 8
      local y = math.max(0, (gc.height - textH) // 2)
      gc.color = colors.text
      gc:fillText(left, 0, y)
      if right ~= "" then
        gc.color = Theme.blendColor(colors.window_face, colors.text, 0.58)
        gc:fillText(right, gc.width - gc:measureText(right).width, y)
      end
    end,
  }):newrow()

  return function(nextFile, nextStats)
    fileText = nextFile or ""
    statsText = nextStats or ""
    d:repaint()
  end
end

---Add the interactive 3-tab Task Deck strip (`Import`, `Layers`, `Notices`).
---@param d Dialog Target dialog.
---@param options table `{ onSelect: fun(tabId: string) }`.
---@return table controller Tab bar state controller `{ setActive, active, setTabs, rectFor }`.
function M.addTabs(d, options)
  local activeTab = "import"
  local hoverTab = nil
  local tabRects = {}
  local tabs = {
    { id = "import", label = "Import", enabled = true, badge = nil, badgeTone = "muted" },
    { id = "layers", label = "Layers", enabled = true, badge = "0", badgeTone = "muted" },
    { id = "notices", label = "Notices", enabled = true, badge = "0", badgeTone = "muted" },
  }

  local function findTab(id)
    for _, tab in ipairs(tabs) do
      if tab.id == id then
        return tab
      end
    end
    return nil
  end

  local function selectTab(id)
    local tab = findTab(id)
    if not tab or not tab.enabled or activeTab == id then
      return false
    end
    activeTab = id
    if options and options.onSelect then
      options.onSelect(id)
    end
    d:repaint()
    return true
  end

  local function stepTab(dir)
    local enabled = {}
    local currentPos = 1
    for _, tab in ipairs(tabs) do
      if tab.enabled then
        enabled[#enabled + 1] = tab.id
        if tab.id == activeTab then
          currentPos = #enabled
        end
      end
    end
    if #enabled <= 1 then
      return false
    end
    local nextPos = ((currentPos - 1 + dir) % #enabled) + 1
    return selectTab(enabled[nextPos])
  end

  local function hitTab(x, y)
    for _, rect in ipairs(tabRects) do
      if inRect(x, y, rect) then
        return rect.id
      end
    end
    return nil
  end

  d:canvas({
    id = "importTabs",
    width = M.WIDTH,
    height = M.TABS_HEIGHT,
    hexpand = true,
    vexpand = false,
    autoscaling = true,
    onpaint = function(ev)
      local gc = ev.context
      local colors = gc.theme.color
      local w, h = gc.width, gc.height
      gc.color = colors.window_face
      gc:fillRect(Rectangle(0, 0, w, h))

      local border = Theme.blendColor(colors.window_face, colors.text, 0.48)
      local subtleBorder = Theme.disabledIconColor(colors)
      local mutedText = Theme.blendColor(colors.window_face, colors.text, 0.58)
      local idleFill = Theme.blendColor(colors.window_face, colors.text, 0.08)
      local hoverFill = Theme.blendColor(colors.window_face, colors.text, 0.04)
      local activeHi =
        Theme.blendColor(colors.window_face, colors.selected_text or colors.text, 0.18)

      -- Baseline rule across the full tab strip.
      gc.color = border
      gc:fillRect(Rectangle(0, h - 1, w, 1))

      tabRects = {}
      local x = 1
      local textH = gc:measureText("Ag").height or 8
      for _, tab in ipairs(tabs) do
        local labelW = gc:measureText(tab.label).width
        local badgeW = 0
        if tab.badge and tab.badge ~= "" then
          badgeW = gc:measureText(tab.badge).width + 6
        end
        local tabW = TAB_PAD_X * 2 + labelW + (badgeW > 0 and (TAB_BADGE_GAP + badgeW) or 0)
        local isActive = tab.id == activeTab
        local isHover = tab.enabled and hoverTab == tab.id and not isActive
        local topY = isActive and 1 or 3
        local tabH = h - topY

        local fill = isActive and colors.window_face or (isHover and hoverFill or idleFill)
        gc.color = border
        gc:fillRect(Rectangle(x, topY, tabW, tabH))
        gc.color = fill
        gc:fillRect(Rectangle(x + 1, topY + 1, tabW - 2, tabH - (isActive and 1 or 2)))

        if isActive then
          gc.color = activeHi
          gc:fillRect(Rectangle(x + 1, topY + 1, tabW - 2, 1))
          gc.color = colors.window_face
          gc:fillRect(Rectangle(x + 1, h - 1, tabW - 2, 1))
        end

        local contentTop = topY + 1
        local contentH = tabH - (isActive and 1 or 2)
        local textColor = not tab.enabled and Theme.disabledIconColor(colors)
          or (isActive and colors.text or (isHover and colors.text or mutedText))
        gc.color = textColor
        local textY = contentTop + math.max(0, (contentH - textH) // 2)
        gc:fillText(tab.label, x + TAB_PAD_X, textY)

        if badgeW > 0 then
          local badgeX = x + TAB_PAD_X + labelW + TAB_BADGE_GAP
          local badgeY = contentTop + math.max(0, (contentH - TAB_BADGE_H) // 2)
          local badgeBorder = subtleBorder
          local badgeFill = fill
          local badgeText = textColor
          if tab.enabled and tab.badgeTone == "accent" then
            badgeBorder = colors.selected
            badgeFill = Theme.blendColor(fill, colors.selected, 0.16)
            badgeText = colors.text
          elseif tab.enabled and tab.badgeTone == "warn" then
            badgeBorder = Theme.blendColor(colors.window_face, colors.selected, 0.72)
            badgeFill = Theme.blendColor(fill, colors.selected, 0.12)
            badgeText = colors.text
          end
          Theme.paintBadgePill(
            gc,
            badgeX,
            badgeY,
            badgeW,
            TAB_BADGE_H,
            tab.badge,
            badgeBorder,
            badgeFill,
            badgeText
          )
        end

        tabRects[#tabRects + 1] = { id = tab.id, x = x, y = topY, width = tabW, height = tabH }
        x = x + tabW + TAB_GAP
      end
    end,
    onmousedown = function(ev)
      local id = hitTab(ev.x, ev.y)
      if id then
        selectTab(id)
      end
    end,
    onmousemove = function(ev)
      local id = hitTab(ev.x, ev.y)
      if id ~= hoverTab then
        hoverTab = id
        d:repaint()
      end
    end,
    onkeydown = function(ev)
      if not ev then
        return
      end
      local code = ev.code or ev.key or ""
      if code == "ArrowRight" then
        stepTab(1)
      elseif code == "ArrowLeft" then
        stepTab(-1)
      elseif code == "Home" or code == "Digit1" then
        selectTab("import")
      elseif code == "Digit2" then
        selectTab("layers")
      elseif code == "End" or code == "Digit3" then
        selectTab("notices")
      end
    end,
  }):newrow()

  local controller = {}
  function controller:active()
    return activeTab
  end
  function controller:setActive(id)
    local tab = findTab(id)
    if tab and tab.enabled then
      activeTab = id
      d:repaint()
      return true
    end
    return false
  end
  function controller:setTabs(spec)
    if spec.layers then
      tabs[2].enabled = spec.layers.enabled ~= false
      tabs[2].badge = spec.layers.badge
      tabs[2].badgeTone = spec.layers.tone or "muted"
      if not tabs[2].enabled and activeTab == "layers" then
        activeTab = "import"
      end
    end
    if spec.notices then
      tabs[3].enabled = spec.notices.enabled ~= false
      tabs[3].badge = spec.notices.badge
      tabs[3].badgeTone = spec.notices.tone or "muted"
    end
    d:repaint()
  end
  function controller:rectFor(id)
    for _, rect in ipairs(tabRects) do
      if rect.id == id then
        return rect
      end
    end
    return nil
  end
  return controller
end

---Add the read-only cell size canvas showing dimensions on the left and source badge on the right.
---@param d Dialog Target dialog.
---@return fun(sizeText: string, sourceText: string) setCellSize Updater for cell size display.
function M.addCellSizeDisplay(d)
  local sizeText, sourceText = "", ""
  d:canvas({
    id = "cellSize",
    width = M.WIDTH - 74,
    height = M.CELL_SIZE_HEIGHT,
    hexpand = true,
    vexpand = false,
    autoscaling = true,
    onpaint = function(ev)
      local gc = ev.context
      local colors = gc.theme.color
      local w, h = gc.width, gc.height
      gc.color = colors.window_face
      gc:fillRect(Rectangle(0, 0, w, h))

      local textH = gc:measureText("Ag").height or 8
      local textY = math.max(0, (h - textH) // 2)
      local pillW = 0
      if sourceText ~= "" then
        pillW = math.min(w - 20, gc:measureText(sourceText).width + 8)
      end
      local maxSizeW = math.max(10, w - (pillW > 0 and (pillW + 6) or 0))
      gc.color = colors.text
      gc:fillText(Theme.fitText(gc, sizeText, maxSizeW), 1, textY)

      if pillW > 0 then
        local pillH = 13
        local pillX = w - pillW
        local pillY = math.max(0, (h - pillH) // 2)
        local mutedText = Theme.blendColor(colors.window_face, colors.text, 0.58)
        Theme.paintBadgePill(
          gc,
          pillX,
          pillY,
          pillW,
          pillH,
          Theme.fitText(gc, sourceText, pillW - 4),
          Theme.disabledIconColor(colors),
          colors.window_face,
          mutedText
        )
      end
    end,
  }):newrow()

  return function(nextSize, nextSource)
    sizeText = nextSize or ""
    sourceText = nextSource or ""
    d:repaint()
  end
end

---Add the sunken Preflight Summary Card shown on the Import tab.
---@param d Dialog Target dialog.
---@param options table `{ onAction: fun(targetTab: string) }`.
---@return table controller Card controller `{ setState, actionRect }`.
function M.addPreflightCard(d, options)
  local state = {
    kind = "checking",
    title = "Checking import choices...",
    detail = "Matching fonts and validating layer metrics.",
    actionLabel = nil,
    actionTab = nil,
  }
  local jumpRect = nil
  local hoverJump, pressedJump = false, false

  d
    :canvas({
      id = "importPreflight",
      width = M.WIDTH,
      height = M.PREFLIGHT_HEIGHT,
      hexpand = true,
      vexpand = false,
      autoscaling = true,
      onpaint = function(ev)
        local gc = ev.context
        local colors = gc.theme.color
        local w, h = gc.width, gc.height
        gc:drawThemeRect("sunken_normal", Rectangle(0, 0, w, h))
        gc.color = colors.window_face
        gc:fillRect(
          Rectangle(
            CARD_INSET,
            CARD_INSET,
            math.max(0, w - 2 * CARD_INSET),
            math.max(0, h - 2 * CARD_INSET)
          )
        )

        local innerX = CARD_INSET + CARD_PAD_X
        local innerY = CARD_INSET + CARD_PAD_Y
        local innerW = math.max(20, w - 2 * (CARD_INSET + CARD_PAD_X))
        local mutedText = Theme.blendColor(colors.window_face, colors.text, 0.58)
        local textH = gc:measureText("Ag").height or 8

        -- Optional right-aligned jump button (matching FontBrowser link buttons).
        jumpRect = nil
        local titleMaxW = innerW
        if state.actionLabel and state.actionLabel ~= "" then
          local btnW = math.min(innerW // 2, gc:measureText(state.actionLabel).width + 12)
          local btnX = innerX + innerW - btnW
          local btnY = innerY - 1
          jumpRect = { x = btnX, y = btnY, width = btnW, height = JUMP_BTN_H }
          local btnState = pressedJump and "pushed" or (hoverJump and "hot" or "normal")
          Theme.toolButton(gc, jumpRect, btnState, false)
          gc.color = Theme.actionColor(
            colors,
            "button_" .. (btnState == "pushed" and "selected" or btnState),
            true
          )
          local fitted = Theme.fitText(gc, state.actionLabel, math.max(8, btnW - 8))
          local lm = gc:measureText(fitted)
          gc:fillText(
            fitted,
            btnX + (btnW - lm.width) // 2,
            btnY + (JUMP_BTN_H - (lm.height or 8)) // 2 + (btnState == "pushed" and 1 or 0)
          )
          titleMaxW = math.max(16, btnX - innerX - 6)
        end

        -- Status icon + title row.
        local titleX = innerX
        local titleY = innerY + math.max(0, (JUMP_BTN_H - textH) // 2) - 1
        if state.kind == "warn" or state.kind == "error" or state.kind == "blocked" then
          local iconInk = (state.kind == "error" or state.kind == "blocked") and colors.selected
            or colors.text
          Theme.paintWarningTriangle(gc, innerX, innerY + 1, colors.window_face, iconInk)
          titleX = innerX + 16
          titleMaxW = math.max(16, titleMaxW - 16)
        elseif state.kind == "ready" then
          Theme.paintCheckIcon(gc, innerX, innerY + 1, colors.text)
          titleX = innerX + 16
          titleMaxW = math.max(16, titleMaxW - 16)
        end

        gc.color = colors.text
        gc:fillText(Theme.fitText(gc, state.title or "", titleMaxW), titleX, titleY)

        -- Wrapped secondary description (up to 2 lines).
        local detailY = innerY + JUMP_BTN_H + 5
        local lines = Theme.wrapLines(gc, state.detail or "", innerW, 2)
        local lineStep = textH + 4
        gc.color = mutedText
        for i, line in ipairs(lines) do
          gc:fillText(line, innerX, detailY + (i - 1) * lineStep)
        end
      end,
      onmousedown = function(ev)
        if jumpRect and inRect(ev.x, ev.y, jumpRect) then
          pressedJump = true
          d:repaint()
        end
      end,
      onmousemove = function(ev)
        local hot = jumpRect ~= nil and inRect(ev.x, ev.y, jumpRect)
        if hot ~= hoverJump then
          hoverJump = hot
          d:repaint()
        end
      end,
      onmouseup = function(ev)
        if pressedJump then
          pressedJump = false
          local clicked = jumpRect and ev and inRect(ev.x, ev.y, jumpRect)
          d:repaint()
          if clicked and state.actionTab and options and options.onAction then
            options.onAction(state.actionTab)
          end
        end
      end,
    })
    :newrow()

  local controller = {}
  function controller:setState(nextState)
    state = nextState or state
    d:repaint()
  end
  function controller:actionRect()
    return jumpRect
  end
  -- Keep reference to WarningIcon module for consistent icon conventions.
  controller._warningIcon = WarningIcon
  return controller
end

return M
