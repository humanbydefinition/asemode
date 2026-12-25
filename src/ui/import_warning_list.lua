local Theme = require("src.ui.theme")
local M = {}

M.WIDTH = 296
M.HEIGHT = 132

local LIST_INSET = 3
local LIST_PAD = 5
local FILTER_HEIGHT = 18
local FILTER_GAP = 4
local TAG_WIDTH = 44
local TAG_GAP = 6
local TAG_HEIGHT = 11
local SCROLL_TRACK_WIDTH = 9
local SCROLL_WIDTH = 8
local SCROLL_THUMB_BOTTOM_INSET = 1
local SCROLL_GAP = 3
local SCROLL_MIN_THUMB = 18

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
  local entries, lines, offset = {}, {}, 0
  local activeFilter = "ALL"
  local hoverFilter = nil
  local filterRects = {}
  local layoutKey, layout
  local scrollbarHot, dragging, dragGrabY = false, false, 0

  local function scroll(nextOffset)
    local last = layout and layout.last or 0
    nextOffset = math.max(0, math.min(last, nextOffset))
    if nextOffset ~= offset then
      offset = nextOffset
      d:repaint()
    end
  end

  local function pick(y)
    local current = layout
    if not current or not current.track or not current.thumb or current.travel <= 0 then
      return
    end
    local rel =
      math.max(0, math.min(current.travel, y - current.track.y - current.thumb.height / 2))
    scroll(math.floor(rel / current.travel * current.last + 0.5))
  end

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

  d
    :canvas({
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
        local textWidth =
          math.max(20, w - 2 * LIST_PAD - SCROLL_TRACK_WIDTH - SCROLL_GAP - textInset)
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
        local page = math.max(1, (listH - 2 * LIST_PAD) // lineHeight)
        local last = math.max(0, #lines - page)
        offset = math.min(offset, last)

        gc:drawThemeRect("sunken_normal", Rectangle(0, listY, w, listH))
        gc.color = colors.window_face
        gc:fillRect(
          Rectangle(
            LIST_INSET,
            listY + LIST_INSET,
            math.max(0, w - 2 * LIST_INSET),
            math.max(0, listH - 2 * LIST_INSET)
          )
        )

        if #lines == 0 then
          gc.color = mutedText
          Theme.drawCenteredText(gc, {
            x = LIST_INSET,
            y = listY + LIST_INSET,
            width = w - 2 * LIST_INSET,
            height = listH - 2 * LIST_INSET,
          }, "No import notices. Ready to import.")
        else
          for i = 1, math.min(page, #lines - offset) do
            local row = lines[offset + i]
            local ry = listY + LIST_PAD + (i - 1) * lineHeight
            if row.tag and row.tag ~= "" then
              local tagBorder = row.accent and colors.selected or subtleBorder
              local tagFill = row.accent
                  and Theme.blendColor(colors.window_face, colors.selected, 0.16)
                or colors.window_face
              local tagInk = row.accent and colors.text or mutedText
              Theme.paintBadgePill(
                gc,
                LIST_PAD,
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
            gc:fillText(row.text, LIST_PAD + textInset, ry)
          end
        end

        local track, thumb, travel
        if last > 0 then
          track = {
            x = w - LIST_PAD - SCROLL_TRACK_WIDTH,
            y = listY + LIST_PAD,
            width = SCROLL_TRACK_WIDTH,
            height = math.max(1, listH - 2 * LIST_PAD),
          }
          local usable = math.max(1, track.height - SCROLL_THUMB_BOTTOM_INSET)
          local thumbHeight =
            math.min(usable, math.max(SCROLL_MIN_THUMB, math.floor(usable * page / #lines) + 2))
          travel = math.max(0, usable - thumbHeight)
          thumb = {
            x = track.x,
            y = track.y + math.floor(travel * offset / last + 0.5),
            width = SCROLL_WIDTH,
            height = thumbHeight,
          }
          local suffix = (scrollbarHot or dragging) and "_hot" or ""
          gc:drawThemeRect("mini_scrollbar_bg" .. suffix, track)
          gc:drawThemeRect("mini_scrollbar_thumb" .. suffix, thumb)
        end
        layout = {
          page = page,
          last = last,
          track = track,
          thumb = thumb,
          travel = travel,
        }
      end,
      onwheel = function(ev)
        local delta = ev.deltaY or 0
        if delta ~= 0 then
          scroll(offset + (delta > 0 and 2 or -2))
        end
      end,
      onmousedown = function(ev)
        for _, rect in ipairs(filterRects) do
          if inRect(ev.x, ev.y, rect) then
            if activeFilter ~= rect.id then
              activeFilter = rect.id
              layoutKey, offset = nil, 0
              d:repaint()
            end
            return
          end
        end
        local current = layout
        if not current or not inRect(ev.x, ev.y, current.track) then
          return
        end
        if
          current.thumb
          and ev.y >= current.thumb.y
          and ev.y < current.thumb.y + current.thumb.height
        then
          dragging = true
          dragGrabY = ev.y - current.thumb.y
          d:repaint()
        else
          pick(ev.y)
        end
      end,
      onmousemove = function(ev)
        local current = layout
        if dragging and current and current.track and current.thumb then
          if current.travel > 0 then
            local rel = math.max(0, math.min(current.travel, ev.y - current.track.y - dragGrabY))
            scroll(math.floor(rel / current.travel * current.last + 0.5))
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
        local hot = current ~= nil and inRect(ev.x, ev.y, current.track)
        if hot ~= scrollbarHot or nextHoverFilter ~= hoverFilter then
          scrollbarHot = hot
          hoverFilter = nextHoverFilter
          d:repaint()
        end
      end,
      onmouseup = function()
        if dragging then
          dragging = false
          d:repaint()
        end
      end,
      onkeydown = function(ev)
        local current = layout or { page = 1, last = 0 }
        local keys = {
          ArrowUp = offset - 1,
          ArrowDown = offset + 1,
          PageUp = offset - current.page,
          PageDown = offset + current.page,
          Home = 0,
          End = current.last,
        }
        if keys[ev.code] ~= nil then
          scroll(keys[ev.code])
        end
      end,
    })
    :newrow()

  return function(nextMessages)
    entries = normalizeEntries(nextMessages)
    activeFilter, hoverFilter = "ALL", nil
    layoutKey, layout, offset = nil, nil, 0
    scrollbarHot, dragging, dragGrabY = false, false, 0
    d:repaint()
  end
end

return M
