local Controls = require("src.ui.controls")
local Theme = require("src.ui.theme")
local M = {}

M.WIDTH = 296
M.LIST_HEIGHT = 96
M.META_HEIGHT = 16

local LIST_INSET = 3
local LIST_PAD = 5
local ROW_HEIGHT = 17
local SCROLL_TRACK_WIDTH = 9
local SCROLL_WIDTH = 8
local SCROLL_THUMB_BOTTOM_INSET = 1
local SCROLL_GAP = 3
local SCROLL_MIN_THUMB = 18
local LABEL_WIDTH = 66

---Check whether a point falls inside a rectangle.
---@param x number Pointer X.
---@param y number Pointer Y.
---@param rect table? Rectangle `{ x, y, width, height }`.
---@return boolean inside True when inside bounds.
local function inRect(x, y, rect)
  return rect ~= nil
    and x >= rect.x
    and x < rect.x + rect.width
    and y >= rect.y
    and y < rect.y + rect.height
end

---Create the scrollable Layers tab workspace (FontBrowser-style snapshot list + editor).
---@param args table Configuration and callbacks from `portableImportOptions`.
---@return table controller Layer list controller `{ update, setVisible, selectIndex, selectedIndex }`.
function M.create(args)
  local d = args.dialog
  local items = {}
  for frameIndex, frame in ipairs(args.frames) do
    for layerIndex, layer in ipairs(frame.layers) do
      items[#items + 1] = {
        index = #items + 1,
        frame = frameIndex,
        layer = layerIndex,
        layerData = layer,
      }
    end
  end

  if #items == 0 then
    return {
      update = function() end,
      setVisible = function()
        return false
      end,
      selectIndex = function() end,
      selectedIndex = function()
        return nil
      end,
    }
  end

  local selected = 1
  local scroll = 0
  local hoverIndex = nil
  local scrollbarHot, dragging, dragGrabY = false, false, 0
  local visible = false
  local layout = nil
  local metaSourceText = ""
  local metaSourceError = false
  local metaCoordText = ""

  local function clampScroll()
    local page = layout and layout.visibleRows or 5
    local maxScroll = math.max(0, #items - page)
    scroll = math.max(0, math.min(maxScroll, scroll))
  end

  local function ensureSelectedVisible()
    local page = layout and layout.visibleRows or 5
    if selected - 1 < scroll then
      scroll = selected - 1
    elseif selected > scroll + page then
      scroll = selected - page
    end
    clampScroll()
  end

  local function ready()
    return args.isReady() and not args.isSyncing()
  end

  local function badgeFor(item)
    local st = args.layerState[item.index]
    if not st.selected then
      return "OFF", "muted"
    end
    if args.invalidFonts[item.index] and st.font == "Choose a font" then
      return "FIX!", "accent"
    end
    if st.font == "Use default font" then
      return "DEFAULT", "muted"
    end
    return st.font, "active"
  end

  local function syncEditor()
    local item = items[selected]
    local st = item and args.layerState[item.index]
    local _, sourceFont = nil, nil
    if item then
      _, sourceFont = args.layerDetails(item.index)
    end
    metaCoordText = item and string.format("F%d · L%d", item.frame, item.layer) or ""
    metaSourceText = sourceFont or "Using document default font"
    metaSourceError = item ~= nil
      and args.invalidFonts[item.index] ~= nil
      and st ~= nil
      and st.font == "Choose a font"

    args.setSyncing(true)
    d:modify({
      id = "source",
      selected = st and st.selected or false,
      visible = visible and item ~= nil,
    })
    d:modify({
      id = "fontOverride",
      options = item and args.invalidFonts[item.index] and args.recoveryOverrides or args.overrides,
      option = st and st.font or "Use default font",
      visible = visible and item ~= nil,
    })
    args.setSyncing(false)
    d:repaint()
  end

  local function selectIndex(nextIndex)
    if #items == 0 then
      return
    end
    nextIndex = math.max(1, math.min(#items, math.floor(nextIndex)))
    selected = nextIndex
    ensureSelectedVisible()
    syncEditor()
  end

  local function hitRow(x, y)
    if not layout then
      return nil
    end
    if
      x >= layout.rowX
      and x < layout.rowX + layout.rowW
      and y >= layout.rowY
      and y < layout.rowY + layout.visibleRows * ROW_HEIGHT
    then
      local row = math.floor((y - layout.rowY) / ROW_HEIGHT)
      local idx = scroll + row + 1
      if idx >= 1 and idx <= #items then
        return idx
      end
    end
    return nil
  end

  -- 1. Scrollable FontBrowser-style snapshot list
  d
    :canvas({
      id = "importLayerList",
      width = M.WIDTH,
      height = M.LIST_HEIGHT,
      hexpand = true,
      vexpand = false,
      autoscaling = true,
      visible = false,
      onpaint = function(ev)
        local gc = ev.context
        local colors = gc.theme.color
        local w, h = gc.width, gc.height

        local innerH = math.max(ROW_HEIGHT, h - 2 * LIST_PAD)
        local visibleRows = math.max(1, innerH // ROW_HEIGHT)
        local maxScroll = math.max(0, #items - visibleRows)
        scroll = math.max(0, math.min(maxScroll, scroll))

        local needsScroll = #items > visibleRows
        local rowW =
          math.max(20, w - 2 * LIST_PAD - (needsScroll and (SCROLL_TRACK_WIDTH + SCROLL_GAP) or 0))
        local track, thumb, travel
        if needsScroll then
          track = {
            x = w - LIST_PAD - SCROLL_TRACK_WIDTH,
            y = LIST_PAD,
            width = SCROLL_TRACK_WIDTH,
            height = innerH,
          }
          local usable = math.max(1, track.height - SCROLL_THUMB_BOTTOM_INSET)
          local thumbH = math.min(
            usable,
            math.max(SCROLL_MIN_THUMB, math.floor(usable * visibleRows / #items) + 2)
          )
          travel = math.max(0, usable - thumbH)
          thumb = {
            x = track.x,
            y = track.y + (maxScroll > 0 and math.floor(travel * scroll / maxScroll + 0.5) or 0),
            width = SCROLL_WIDTH,
            height = thumbH,
          }
        end
        layout = {
          rowX = LIST_PAD,
          rowY = LIST_PAD,
          rowW = rowW,
          visibleRows = visibleRows,
          maxScroll = maxScroll,
          track = track,
          thumb = thumb,
          travel = travel,
        }

        gc:drawThemeRect("sunken_normal", Rectangle(0, 0, w, h))
        gc.color = colors.window_face
        gc:fillRect(
          Rectangle(
            LIST_INSET,
            LIST_INSET,
            math.max(0, w - 2 * LIST_INSET),
            math.max(0, h - 2 * LIST_INSET)
          )
        )

        local mutedText = Theme.blendColor(colors.window_face, colors.text, 0.58)
        local subtleBorder = Theme.disabledIconColor(colors)
        local selectedFill = Theme.blendColor(colors.window_face, colors.selected, 0.16)
        local selectedEdge = Theme.blendColor(colors.window_face, colors.selected, 0.36)
        local hoverFill = Theme.blendColor(colors.window_face, colors.text, 0.08)
        local textH = gc:measureText("Ag").height or 8

        for row = 0, visibleRows - 1 do
          local idx = scroll + row + 1
          local item = items[idx]
          if not item then
            break
          end
          local ry = LIST_PAD + row * ROW_HEIGHT
          local isSelected = idx == selected
          local isHover = hoverIndex == idx
          local st = args.layerState[item.index]
          local rowFill = colors.window_face

          if isSelected then
            rowFill = selectedFill
            gc.color = selectedFill
            gc:fillRect(Rectangle(LIST_PAD, ry, rowW, ROW_HEIGHT))
            gc.color = selectedEdge
            gc:fillRect(Rectangle(LIST_PAD, ry, rowW, 1))
            gc:fillRect(Rectangle(LIST_PAD, ry + ROW_HEIGHT - 1, rowW, 1))
            gc:fillRect(Rectangle(LIST_PAD + rowW - 1, ry, 1, ROW_HEIGHT))
            gc.color = colors.selected
            gc:fillRect(Rectangle(LIST_PAD, ry, 2, ROW_HEIGHT))
          elseif isHover then
            rowFill = hoverFill
            gc.color = hoverFill
            gc:fillRect(Rectangle(LIST_PAD, ry, rowW, ROW_HEIGHT))
          end

          local badgeText, badgeTone = badgeFor(item)
          local maxBadgeW = math.max(36, rowW // 3)
          local fittedBadge = Theme.fitText(gc, badgeText, maxBadgeW - 6)
          local badgeW = gc:measureText(fittedBadge).width + 6
          local badgeH = 12
          local badgeX = LIST_PAD + rowW - badgeW - 3
          local badgeY = ry + (ROW_HEIGHT - badgeH) // 2
          local badgeBorder = badgeTone == "accent" and colors.selected
            or (badgeTone == "active" and Theme.blendColor(colors.window_face, colors.text, 0.45))
            or subtleBorder
          local badgeFill = badgeTone == "accent"
              and Theme.blendColor(rowFill, colors.selected, 0.18)
            or rowFill
          local badgeInk = badgeTone == "muted" and mutedText or colors.text
          Theme.paintBadgePill(
            gc,
            badgeX,
            badgeY,
            badgeW,
            badgeH,
            fittedBadge,
            badgeBorder,
            badgeFill,
            badgeInk
          )

          local coord = string.format("F%d·L%d", item.frame, item.layer)
          local coordX = LIST_PAD + 5
          local coordW = gc:measureText(coord).width
          local textY = ry + (ROW_HEIGHT - textH) // 2 + 1
          gc.color = mutedText
          gc:fillText(coord, coordX, textY)

          local nameLeft = coordX + coordW + 6
          local maxNameW = math.max(12, badgeX - nameLeft - 5)
          local rawName = args.layerLabel(item.index)
          gc.color = st.selected and colors.text or mutedText
          gc:fillText(Theme.fitText(gc, rawName, maxNameW), nameLeft, textY)
        end

        if track and thumb then
          local suffix = (scrollbarHot or dragging) and "_hot" or ""
          gc:drawThemeRect(
            "mini_scrollbar_bg" .. suffix,
            Rectangle(track.x, track.y, track.width, track.height)
          )
          gc:drawThemeRect(
            "mini_scrollbar_thumb" .. suffix,
            Rectangle(thumb.x, thumb.y, thumb.width, thumb.height)
          )
        end
      end,
      onmousedown = function(ev)
        local cur = layout
        if not cur then
          return
        end
        if cur.track and inRect(ev.x, ev.y, cur.track) then
          if cur.thumb and ev.y >= cur.thumb.y and ev.y < cur.thumb.y + cur.thumb.height then
            dragging = true
            dragGrabY = ev.y - cur.thumb.y
            d:repaint()
          elseif cur.thumb and cur.travel > 0 and cur.maxScroll > 0 then
            local rel = math.max(0, math.min(cur.travel, ev.y - cur.track.y - cur.thumb.height / 2))
            scroll = math.floor(rel / cur.travel * cur.maxScroll + 0.5)
            d:repaint()
          end
          return
        end
        local idx = hitRow(ev.x, ev.y)
        if idx then
          selectIndex(idx)
        end
      end,
      onmousemove = function(ev)
        local cur = layout
        if not cur then
          return
        end
        if dragging and cur.track and cur.thumb then
          if cur.travel > 0 and cur.maxScroll > 0 then
            local rel = math.max(0, math.min(cur.travel, ev.y - cur.track.y - dragGrabY))
            local nextScroll = math.floor(rel / cur.travel * cur.maxScroll + 0.5)
            if nextScroll ~= scroll then
              scroll = nextScroll
              d:repaint()
            end
          end
          return
        end
        local nextHot = cur.track ~= nil and inRect(ev.x, ev.y, cur.track)
        local nextHover = nextHot and nil or hitRow(ev.x, ev.y)
        if nextHot ~= scrollbarHot or nextHover ~= hoverIndex then
          scrollbarHot = nextHot
          hoverIndex = nextHover
          d:repaint()
        end
      end,
      onmouseup = function()
        if dragging then
          dragging = false
          d:repaint()
        end
      end,
      onwheel = function(ev)
        local delta = ev and ev.deltaY or 0
        if delta ~= 0 then
          local prev = scroll
          scroll = scroll + (delta > 0 and 2 or -2)
          clampScroll()
          if scroll ~= prev then
            d:repaint()
          end
        end
      end,
      onkeydown = function(ev)
        if not ev then
          return
        end
        local page = layout and layout.visibleRows or 5
        local code = ev.code or ev.key or ""
        if code == "ArrowUp" then
          selectIndex(selected - 1)
        elseif code == "ArrowDown" then
          selectIndex(selected + 1)
        elseif code == "PageUp" then
          selectIndex(selected - page)
        elseif code == "PageDown" then
          selectIndex(selected + page)
        elseif code == "Home" then
          selectIndex(1)
        elseif code == "End" then
          selectIndex(#items)
        end
      end,
    })
    :newrow()

  -- 2. Selected snapshot source metadata strip + Frame/Layer badge
  d
    :canvas({
      id = "importLayerMeta",
      width = M.WIDTH,
      height = M.META_HEIGHT,
      hexpand = true,
      vexpand = false,
      autoscaling = true,
      visible = false,
      onpaint = function(ev)
        local gc = ev.context
        local colors = gc.theme.color
        local w, h = gc.width, gc.height
        gc.color = colors.window_face
        gc:fillRect(Rectangle(0, 0, w, h))

        local mutedText = Theme.blendColor(colors.window_face, colors.text, 0.58)
        local textH = gc:measureText("Ag").height or 8
        local textY = math.max(0, (h - textH) // 2)

        local badgeW = 0
        if metaCoordText ~= "" then
          badgeW = gc:measureText(metaCoordText).width + 8
          local badgeH = 13
          Theme.paintBadgePill(
            gc,
            w - badgeW,
            math.max(0, (h - badgeH) // 2),
            badgeW,
            badgeH,
            metaCoordText,
            Theme.disabledIconColor(colors),
            colors.window_face,
            mutedText
          )
        end

        local maxSrcW = math.max(20, w - (badgeW > 0 and (badgeW + 6) or 0))
        gc.color = metaSourceError and colors.selected or mutedText
        gc:fillText(Theme.fitText(gc, metaSourceText, maxSrcW), 1, textY)
      end,
    })
    :newrow()

  -- 3. Include toggle & Layer font selector (flush, no dead left gutter)
  d:check({
    id = "source",
    text = "Include this frame's layer",
    selected = true,
    visible = false,
    onclick = function()
      local item = items[selected]
      if ready() and item then
        args.layerState[item.index].selected = d.data.source
        syncEditor()
        args.onChange()
      end
    end,
  }):newrow()

  Controls.addAlignedLabel(d, "fontOverrideLabel", "Layer font", LABEL_WIDTH, false)
  d:samerow()
    :combobox({
      id = "fontOverride",
      options = args.overrides,
      hexpand = true,
      visible = false,
      onchange = function()
        local item = items[selected]
        if ready() and item then
          args.layerState[item.index].font = d.data.fontOverride
          syncEditor()
          args.onChange()
        end
      end,
    })
    :newrow()

  local controller = {}
  function controller:setVisible(isVisible)
    local nextVisible = isVisible == true
    local changed = visible ~= nextVisible
    visible = nextVisible
    d:modify({ id = "importLayerList", visible = visible })
    d:modify({ id = "importLayerMeta", visible = visible })
    d:modify({ id = "fontOverrideLabel", visible = visible })
    syncEditor()
    return changed
  end
  function controller:update()
    syncEditor()
  end
  function controller:selectIndex(idx)
    selectIndex(idx)
  end
  function controller:selectedIndex()
    return items[selected] and items[selected].index or nil
  end
  function controller:count()
    return #items
  end
  return controller
end

return M
