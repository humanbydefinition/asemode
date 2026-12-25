local Controls = require("src.ui.controls")
local ScrollableList = require("src.ui.scrollable_list")
local Theme = require("src.ui.theme")
local M = {}

M.WIDTH = 296
M.LIST_HEIGHT = 96
M.META_HEIGHT = 16

local ROW_HEIGHT = 17
local LABEL_WIDTH = 66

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
  local list = ScrollableList.new({ rowHeight = ROW_HEIGHT, wheelStep = 2, defaultPage = 5 })
  local visible = false
  local metaSourceText = ""
  local metaSourceError = false
  local metaCoordText = ""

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
    list:ensureVisible(selected, #items)
    syncEditor()
  end

  -- 1. Scrollable FontBrowser-style snapshot list
  d:canvas({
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
      local mutedText = Theme.blendColor(colors.window_face, colors.text, 0.58)
      local subtleBorder = Theme.disabledIconColor(colors)
      local textH = gc:measureText("Ag").height or 8
      list:paint(gc, { x = 0, y = 0, width = gc.width, height = gc.height }, #items, {
        isSelected = function(idx)
          return idx == selected
        end,
        paintRow = function(_, idx, rx, ry, rw, rh, rowFill)
          local item = items[idx]
          local st = args.layerState[item.index]
          local badgeText, badgeTone = badgeFor(item)
          local maxBadgeW = math.max(36, rw // 3)
          local fittedBadge = Theme.fitText(gc, badgeText, maxBadgeW - 6)
          local badgeW = gc:measureText(fittedBadge).width + 6
          local badgeH = 12
          local badgeX = rx + rw - badgeW - 3
          local badgeY = ry + (rh - badgeH) // 2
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
          local coordX = rx + 5
          local coordW = gc:measureText(coord).width
          local textY = ry + (rh - textH) // 2 + 1
          gc.color = mutedText
          gc:fillText(coord, coordX, textY)

          local nameLeft = coordX + coordW + 6
          local maxNameW = math.max(12, badgeX - nameLeft - 5)
          local rawName = args.layerLabel(item.index)
          gc.color = st.selected and colors.text or mutedText
          gc:fillText(Theme.fitText(gc, rawName, maxNameW), nameLeft, textY)
        end,
      })
    end,
    onmousedown = function(ev)
      local kind, idx = list:handleMouseDown(ev, #items)
      if kind == "scrollbar" then
        d:repaint()
      elseif kind == "row" and idx then
        selectIndex(idx)
      end
    end,
    onmousemove = function(ev)
      if list:handleMouseMove(ev, #items) then
        d:repaint()
      end
    end,
    onmouseup = function()
      if list:handleMouseUp() then
        d:repaint()
      end
    end,
    onwheel = function(ev)
      if list:handleWheel(ev, #items) then
        d:repaint()
      end
    end,
    onkeydown = function(ev)
      local handled, nextIdx = list:handleKeyDown(ev, #items, selected)
      if handled and nextIdx then
        selectIndex(nextIdx)
      end
    end,
  }):newrow()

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
  return controller
end

return M
