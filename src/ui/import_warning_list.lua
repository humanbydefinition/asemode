local ScrollableList = require("src.ui.scrollable_list")
local Theme = require("src.ui.theme")
local M = {}

M.WIDTH = 296
M.HEIGHT = 132

local FILTER_HEIGHT = 18
local FILTER_GAP = 4
local TAG_WIDTH = 44
local TAG_GAP = 6
local TAG_HEIGHT = 11

local inRect = Theme.inRect

---Normalize string or structured notice rows into `{ tag, accent, message }`.
---@param nextMessages table[]|string[] Raw notice items.
---@return table[] entries Normalized notice entries.
local function normalizeEntries(nextMessages)
  local entries = {}
  for _, item in ipairs(nextMessages or {}) do
    if type(item) == "table" then
      entries[#entries + 1] = {
        tag = item.tag,
        accent = item.accent == true,
        message = tostring(item.message or ""),
      }
    else
      entries[#entries + 1] = {
        tag = nil,
        accent = false,
        message = tostring(item),
      }
    end
  end
  return entries
end

-- Aseprite dialogs do not provide a scrollable list widget.
function M.create(d, options)
  options = options or {}
  local entries, lines = {}, {}
  local activeFilter = "ALL"
  local hoverFilter = nil
  local filterRects = {}
  local layoutKey
  local list = ScrollableList.new({ selectable = false, wheelStep = 2, defaultPage = 1 })

  local function categoryFilters()
    local order, counts = {}, {}
    for _, entry in ipairs(entries) do
      if entry.tag and entry.tag ~= "" then
        if not counts[entry.tag] then
          order[#order + 1] = entry.tag
          counts[entry.tag] = 0
        end
        counts[entry.tag] = counts[entry.tag] + 1
      end
    end
    if #order < 2 then
      return {}
    end
    local filters = { { id = "ALL", label = string.format("All (%d)", #entries) } }
    for _, tag in ipairs(order) do
      filters[#filters + 1] = { id = tag, label = string.format("%s (%d)", tag, counts[tag]) }
    end
    return filters
  end

  local function filteredEntries()
    if activeFilter == "ALL" then
      return entries
    end
    local out = {}
    for _, entry in ipairs(entries) do
      if entry.tag == activeFilter then
        out[#out + 1] = entry
      end
    end
    return out
  end

  d:canvas({
    id = "warningList",
    width = options.width or M.WIDTH,
    height = options.height or M.HEIGHT,
    hexpand = true,
    vexpand = false,
    autoscaling = true,
    visible = options.visible,
    onpaint = function(ev)
      local gc = ev.context
      local colors = gc.theme.color
      local w, h = gc.width, gc.height
      gc.color = colors.window_face
      gc:fillRect(Rectangle(0, 0, w, h))

      local mutedText = Theme.blendColor(colors.window_face, colors.text, 0.58)
      local subtleBorder = Theme.disabledIconColor(colors)

      -- Optional top category filter strip when multiple categories exist.
      local filters = categoryFilters()
      filterRects = {}
      local listY = 0
      if #filters > 0 then
        listY = FILTER_HEIGHT + 3
        local fx = 0
        local chipH = 14
        local chipY = math.max(0, (FILTER_HEIGHT - chipH) // 2)
        for _, f in ipairs(filters) do
          local chipW = gc:measureText(f.label).width + 8
          if fx + chipW > w then
            break
          end
          local isSelected = f.id == activeFilter
          local isHot = f.id == hoverFilter and not isSelected
          local border = isSelected and colors.selected or subtleBorder
          local fill = isSelected and Theme.blendColor(colors.window_face, colors.selected, 0.16)
            or (
              isHot and Theme.blendColor(colors.window_face, colors.text, 0.08)
              or colors.window_face
            )
          local ink = isSelected and colors.text or (isHot and colors.text or mutedText)
          Theme.paintBadgePill(gc, fx, chipY, chipW, chipH, f.label, border, fill, ink)
          filterRects[#filterRects + 1] = {
            id = f.id,
            x = fx,
            y = chipY,
            width = chipW,
            height = chipH,
          }
          fx = fx + chipW + FILTER_GAP
        end
      end

      local listH = math.max(24, h - listY)
      local visibleEntries = filteredEntries()
      local hasTags = false
      for _, entry in ipairs(visibleEntries) do
        if entry.tag and entry.tag ~= "" then
          hasTags = true
          break
        end
      end
      local textInset = hasTags and (TAG_WIDTH + TAG_GAP) or 0
      local textWidth = math.max(
        20,
        w
          - 2 * ScrollableList.PAD
          - ScrollableList.SCROLL_TRACK_WIDTH
          - ScrollableList.SCROLL_GAP
          - textInset
      )
      local nextKey = string.format("%d|%s|%s", textWidth, activeFilter, tostring(hasTags))
      if layoutKey ~= nextKey then
        layoutKey, lines = nextKey, {}
        for _, entry in ipairs(visibleEntries) do
          local line = ""
          local firstLine = true
          for word in entry.message:gmatch("%S+") do
            local joined = line == "" and word or (line .. " " .. word)
            if line ~= "" and gc:measureText(joined).width > textWidth then
              lines[#lines + 1] = {
                text = Theme.fitText(gc, line, textWidth),
                tag = firstLine and entry.tag or nil,
                accent = firstLine and entry.accent or false,
              }
              firstLine = false
              line = word
            else
              line = joined
            end
          end
          if line ~= "" then
            lines[#lines + 1] = {
              text = Theme.fitText(gc, line, textWidth),
              tag = firstLine and entry.tag or nil,
              accent = firstLine and entry.accent or false,
            }
          end
        end
      end

      local textH = gc:measureText("Ag").height or 8
      local lineHeight = textH + 6
      local listRect = { x = 0, y = listY, width = w, height = listH }
      list:paint(gc, listRect, #lines, {
        rowHeight = lineHeight,
        minInnerOne = true,
        paintEmpty = function()
          gc.color = mutedText
          Theme.drawCenteredText(gc, {
            x = ScrollableList.INSET,
            y = listY + ScrollableList.INSET,
            width = w - 2 * ScrollableList.INSET,
            height = listH - 2 * ScrollableList.INSET,
          }, "No import notices. Ready to import.")
        end,
        paintRow = function(_, idx, rx, ry)
          local row = lines[idx]
          if row.tag and row.tag ~= "" then
            local tagBorder = row.accent and colors.selected or subtleBorder
            local tagFill = row.accent
                and Theme.blendColor(colors.window_face, colors.selected, 0.16)
              or colors.window_face
            local tagInk = row.accent and colors.text or mutedText
            Theme.paintBadgePill(
              gc,
              rx,
              ry + math.max(0, (textH - TAG_HEIGHT) // 2),
              TAG_WIDTH,
              TAG_HEIGHT,
              Theme.fitText(gc, row.tag, TAG_WIDTH - 4),
              tagBorder,
              tagFill,
              tagInk
            )
          end
          gc.color = colors.text
          gc:fillText(row.text, rx + textInset, ry)
        end,
      })
    end,
    onwheel = function(ev)
      if list:handleWheel(ev, #lines) then
        d:repaint()
      end
    end,
    onmousedown = function(ev)
      for _, rect in ipairs(filterRects) do
        if inRect(ev.x, ev.y, rect) then
          if activeFilter ~= rect.id then
            activeFilter = rect.id
            layoutKey = nil
            list.scroll = 0
            d:repaint()
          end
          return
        end
      end
      if list:handleMouseDown(ev, #lines) == "scrollbar" then
        d:repaint()
      end
    end,
    onmousemove = function(ev)
      local dirty, draggingNow = list:handleMouseMove(ev, #lines)
      if draggingNow then
        if dirty then
          d:repaint()
        end
        return
      end
      local nextHoverFilter = nil
      for _, rect in ipairs(filterRects) do
        if inRect(ev.x, ev.y, rect) then
          nextHoverFilter = rect.id
          break
        end
      end
      if dirty or nextHoverFilter ~= hoverFilter then
        hoverFilter = nextHoverFilter
        d:repaint()
      end
    end,
    onmouseup = function()
      if list:handleMouseUp() then
        d:repaint()
      end
    end,
    onkeydown = function(ev)
      if list:handleKeyDown(ev, #lines) then
        d:repaint()
      end
    end,
  }):newrow()

  return function(nextMessages)
    entries = normalizeEntries(nextMessages)
    activeFilter, hoverFilter = "ALL", nil
    layoutKey = nil
    list:reset()
    d:repaint()
  end
end

return M
