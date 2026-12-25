local M = {}

-- Canvas surfaces are cached by Aseprite, so callers must repaint after a
-- change. Read colors at paint time instead of caching a light or dark palette.
---Build a signature from the theme colors used by Asemode.
---@param theme Theme Aseprite theme to inspect.
---@return string signature Color signature used to detect changes.
function M.signature(theme)
  local values = {}
  for _, id in ipairs({
    "window_face",
    "editor_face",
    "text",
    "selected",
    "selected_text",
    "button_normal_text",
    "button_hot_text",
    "button_selected_text",
    "disabled",
  }) do
    local c = theme.color[id]
    values[#values + 1] = string.format("%d,%d,%d,%d", c.red, c.green, c.blue, c.alpha)
  end
  return table.concat(values, ";")
end

---Paint the themed background of a preview canvas or well.
---@param gc GraphicsContext Canvas graphics context.
---@param rect? Rectangle|table Bounding rectangle or coordinates.
---@param inset? integer Inset border width; defaults to 3.
function M.previewSurface(gc, rect, inset)
  rect = rect or { x = 0, y = 0, width = gc.width, height = gc.height }
  inset = inset or 3
  gc:drawThemeRect("sunken_normal", Rectangle(rect.x, rect.y, rect.width, rect.height))
  gc.color = gc.theme.color.editor_face
  gc:fillRect(
    Rectangle(
      rect.x + inset,
      rect.y + inset,
      math.max(0, rect.width - 2 * inset),
      math.max(0, rect.height - 2 * inset)
    )
  )
end

---Draw text centered within a rectangle, optionally at a fixed y coordinate.
---@param gc GraphicsContext Canvas graphics context.
---@param rect Rectangle|table Bounding container rectangle.
---@param text string Text string to draw.
---@param y? integer Optional fixed vertical coordinate.
function M.drawCenteredText(gc, rect, text, y)
  local measured = gc:measureText(text)
  local x = rect.x + (rect.width - measured.width) // 2
  local textY = y or (rect.y + (rect.height - (measured.height or 8)) // 2)
  gc:fillText(text, x, textY)
end

---Fit source dimensions within the available area using integer enlargement.
---@param maxScale number Maximum allowable scale factor.
---@param availW number Available horizontal pixel width.
---@param availH number Available vertical pixel height.
---@param srcW number Source unscaled width.
---@param srcH number Source unscaled height.
---@return number scale Chosen scale factor.
---@return integer width Scaled integer width.
---@return integer height Scaled integer height.
function M.fitScale(maxScale, availW, availH, srcW, srcH)
  local scale = math.min(maxScale, availW / srcW, availH / srcH)
  if scale >= 1 then
    scale = math.floor(scale)
  end
  return scale, math.max(1, math.floor(srcW * scale)), math.max(1, math.floor(srcH * scale))
end

---Paint a native Aseprite progress bar with split-clipped percentage label.
---@param gc GraphicsContext Canvas graphics context.
---@param fraction number Progress ratio in [0, 1].
function M.progressBar(gc, fraction)
  local w, h = gc.width, gc.height
  local clamped = math.max(0, math.min(1, tonumber(fraction) or 0))
  local percent = math.floor(clamped * 100 + 0.5)
  local splitX = math.floor(w * clamped + 0.5)
  local colors = gc.theme.color

  gc.color = colors.window_face
  gc:fillRect(Rectangle(0, 0, w, h))

  local rect = Rectangle(0, 0, w, h)
  if percent <= 0 then
    gc:drawThemeRect("slider_empty", rect)
  elseif percent >= 100 then
    gc:drawThemeRect("slider_full", rect)
  else
    gc:save()
    gc:beginPath()
    gc:rect(Rectangle(0, 0, splitX, h))
    gc:clip()
    gc:drawThemeRect("slider_full", rect)
    gc:restore()

    gc:save()
    gc:beginPath()
    gc:rect(Rectangle(splitX, 0, w - splitX, h))
    gc:clip()
    gc:drawThemeRect("slider_empty", rect)
    gc:restore()
  end

  local label = tostring(percent) .. "%"
  local measured = gc:measureText(label)
  local textY = math.max(0, (h - (measured.height or 8) - 1) // 2)

  if splitX > 0 then
    gc:save()
    gc:beginPath()
    gc:rect(Rectangle(0, 0, splitX, h))
    gc:clip()
    gc.color = colors.slider_full_text or colors.selected_text or colors.button_selected_text
    M.drawCenteredText(gc, rect, label, textY)
    gc:restore()
  end

  if splitX < w then
    gc:save()
    gc:beginPath()
    gc:rect(Rectangle(splitX, 0, w - splitX, h))
    gc:clip()
    gc.color = colors.slider_empty_text or colors.text or colors.button_normal_text
    M.drawCenteredText(gc, rect, label, textY)
    gc:restore()
  end
end

---Create a Color value with explicit RGBA channels (or a table fallback in pure Lua).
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

---Check whether a point falls inside a rectangle.
---@param x number Pointer X.
---@param y number Pointer Y.
---@param rect table? Rectangle `{ x, y, width, height }`.
---@return boolean inside True when inside bounds.
function M.inRect(x, y, rect)
  return rect ~= nil
    and x >= rect.x
    and y >= rect.y
    and x < rect.x + rect.width
    and y < rect.y + rect.height
end

---Compute perceived luminance in [0, 255] for a color-like value.
---@param color Color|table? Color with red, green, and blue channels.
---@return number luma Perceived brightness from 0 to 255.
local function colorLuma(color)
  if not color then
    return 0
  end
  return 0.299 * (color.red or 0) + 0.587 * (color.green or 0) + 0.114 * (color.blue or 0)
end

---Choose high-contrast monochrome ink RGB values for the active editor surface.
---@param colors table Theme colors.
---@param darkRgb? integer[] Optional `{ r, g, b }` ink on dark surfaces; defaults to `{ 244, 240, 232 }`.
---@return integer r Red byte.
---@return integer g Green byte.
---@return integer b Blue byte.
function M.specimenInkRgb(colors, darkRgb)
  local surface = colors and (colors.editor_face or colors.window_face)
  if surface and colorLuma(surface) > 150 then
    return 24, 24, 28
  end
  if darkRgb then
    return darkRgb[1], darkRgb[2], darkRgb[3]
  end
  return 244, 240, 232
end

---Linearly interpolate between two colors.
---@param from Color|table Starting color.
---@param to Color|table Target color.
---@param amount number Blend ratio in [0, 1].
---@return Color|table blended Blended color instance.
function M.blendColor(from, to, amount)
  local r = math.floor((from.red or 0) + ((to.red or 0) - (from.red or 0)) * amount + 0.5)
  local g = math.floor((from.green or 0) + ((to.green or 0) - (from.green or 0)) * amount + 0.5)
  local b = math.floor((from.blue or 0) + ((to.blue or 0) - (from.blue or 0)) * amount + 0.5)
  local a =
    math.floor((from.alpha or 255) + ((to.alpha or 255) - (from.alpha or 255)) * amount + 0.5)
  return M.makeColor(r, g, b, a)
end

local blendColor = M.blendColor

---Paint a subtle checkerboard pattern inside a rectangle.
---@param gc GraphicsContext Canvas graphics context.
---@param rect table Rectangle `{ x, y, width, height }`.
---@param colors table Theme colors.
---@param step? integer Checker square size; defaults to 5.
function M.paintChecker(gc, rect, colors, step)
  local base = colors.editor_face or colors.window_face
  local alt = blendColor(base, colors.text or colors.button_normal_text, 0.08)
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

---Paint left- and right-aligned header labels with balanced truncation.
---@param gc GraphicsContext Canvas graphics context.
---@param left string Left-aligned label.
---@param right string Right-aligned label.
---@param options? table Optional `{ prioritizeRight = boolean, rightColor = Color|table }`.
function M.paintSplitHeader(gc, left, right, options)
  options = options or {}
  local colors = gc.theme.color
  gc.color = colors.window_face
  gc:fillRect(Rectangle(0, 0, gc.width, gc.height))

  local gap = left ~= "" and right ~= "" and 8 or 0
  local available = math.max(0, gc.width - gap)
  local leftWidth = gc:measureText(left).width
  local rightWidth = gc:measureText(right).width
  if leftWidth + rightWidth > available then
    local half = available // 2
    if options.prioritizeRight then
      local rightLimit = math.min(rightWidth, math.max(half, available - leftWidth))
      right = M.fitText(gc, right, rightLimit)
      rightWidth = gc:measureText(right).width
      left = M.fitText(gc, left, math.max(0, available - rightWidth))
    else
      local leftLimit = math.min(leftWidth, math.max(half, available - rightWidth))
      left = M.fitText(gc, left, leftLimit)
      right = M.fitText(gc, right, available - gc:measureText(left).width)
    end
  end
  local rightSize = gc:measureText(right)
  local textHeight = options.prioritizeRight and (gc:measureText("Ag").height or 8)
    or gc:measureText(left .. " " .. right).height
  local y = math.max(0, (gc.height - textHeight) // 2)
  gc.color = colors.text
  gc:fillText(left, 0, y)
  if right ~= "" then
    gc.color = options.rightColor or colors.text
    gc:fillText(right, gc.width - rightSize.width, y)
  end
end

---Paint a crisp 1px-bordered pill badge matching Asemode's badge style.
---@param gc GraphicsContext Canvas graphics context.
---@param x integer Pill left edge.
---@param y integer Pill top edge.
---@param width integer Pill width.
---@param height integer Pill height.
---@param label string Badge text.
---@param borderColor Color|table Border color.
---@param fillColor Color|table Interior fill color.
---@param textColor Color|table Label text color.
function M.paintBadgePill(gc, x, y, width, height, label, borderColor, fillColor, textColor)
  gc.color = borderColor
  gc:fillRect(Rectangle(x, y, width, height))
  gc.color = fillColor
  gc:fillRect(Rectangle(x + 1, y + 1, math.max(0, width - 2), math.max(0, height - 2)))
  gc.color = textColor
  local measured = gc:measureText(label)
  local textY = y + math.max(0, (height - (measured.height or 8)) // 2) + 1
  M.drawCenteredText(gc, { x = x, y = y, width = width, height = height }, label, textY)
end

local CHECK_ICON_PIXELS = {
  { 9, 2 },
  { 10, 2 },
  { 8, 3 },
  { 9, 3 },
  { 7, 4 },
  { 8, 4 },
  { 6, 5 },
  { 7, 5 },
  { 2, 6 },
  { 3, 6 },
  { 5, 6 },
  { 6, 6 },
  { 3, 7 },
  { 4, 7 },
  { 5, 7 },
  { 4, 8 },
  { 5, 8 },
}

---Paint a 12x12 pixel checkmark icon at `(x, y)` inside a graphics context.
---@param gc GraphicsContext Canvas graphics context.
---@param x integer Left origin.
---@param y integer Top origin.
---@param color Color|table Ink color.
function M.paintCheckIcon(gc, x, y, color)
  gc.color = color
  for _, pt in ipairs(CHECK_ICON_PIXELS) do
    gc:fillRect(Rectangle(x + pt[1], y + pt[2], 1, 1))
  end
end

---Paint the 12x12 exclamation-mark warning triangle icon at `(x, y)`.
---@param gc GraphicsContext Canvas graphics context.
---@param x integer Left origin.
---@param y integer Top origin.
---@param fillColor Color|table Background cutout color.
---@param inkColor Color|table Triangle ink color.
function M.paintWarningTriangle(gc, x, y, fillColor, inkColor)
  gc.color = inkColor
  for row = 0, 9 do
    local half = row // 2
    gc:fillRect(Rectangle(x + 5 - half, y + row + 1, 1 + half * 2, 1))
  end
  gc.color = fillColor
  gc:fillRect(Rectangle(x + 5, y + 4, 1, 3))
  gc:fillRect(Rectangle(x + 5, y + 8, 1, 1))
end

---Wrap text into at most `maxLines` lines fitting within `maxWidth`.
---@param gc GraphicsContext Canvas graphics context.
---@param text string Source text.
---@param maxWidth integer Maximum line width in pixels.
---@param maxLines integer Maximum number of lines.
---@return string[] lines Wrapped lines.
function M.wrapLines(gc, text, maxWidth, maxLines)
  if not text or text == "" or maxWidth <= 0 or maxLines <= 0 then
    return {}
  end
  local lines, current = {}, ""
  for word in text:gmatch("%S+") do
    local candidate = current == "" and word or (current .. " " .. word)
    if current ~= "" and gc:measureText(candidate).width > maxWidth then
      lines[#lines + 1] = M.fitText(gc, current, maxWidth)
      if #lines >= maxLines then
        return lines
      end
      current = word
    else
      current = candidate
    end
  end
  if current ~= "" and #lines < maxLines then
    lines[#lines + 1] = M.fitText(gc, current, maxWidth)
  end
  return lines
end

---Truncate text with an ellipsis to fit within a given horizontal pixel budget.
---@param gc GraphicsContext Canvas graphics context for text measurement.
---@param text string Original text string.
---@param maxWidth number Maximum width in pixels.
---@return string fitted Fitted text with ellipsis or empty string.
function M.fitText(gc, text, maxWidth)
  if maxWidth <= 0 or text == "" then
    return ""
  end
  if gc:measureText(text).width <= maxWidth then
    return text
  end
  local suffix = "..."
  if gc:measureText(suffix).width > maxWidth then
    return ""
  end
  local length = utf8.len(text) or #text
  local low, high = 0, length
  while low < high do
    local middle = (low + high + 1) // 2
    local nextByte = utf8.offset(text, middle + 1)
    local raw = nextByte and text:sub(1, nextByte - 1) or text
    local prefix = raw:gsub("%s+$", "")
    if gc:measureText(prefix .. suffix).width <= maxWidth then
      low = middle
    else
      high = middle - 1
    end
  end
  local nextByte = utf8.offset(text, low + 1)
  local prefix = (nextByte and text:sub(1, nextByte - 1) or text):gsub("%s+$", "")
  return prefix .. suffix
end

---Select a legible disabled icon color that maintains contrast in both dark and light themes.
---In Aseprite's default dark theme, `disabled` matches `editor_face` (#202125), which has
---almost no contrast against dark button faces (#282b30). Blend between the button surface
---and normal button ink when contrast is insufficient.
---@param colors table Theme colors.
---@return Color|table color Legible disabled ink color.
function M.disabledIconColor(colors)
  local surface = colors.face or colors.window_face or colors.editor_face
  local ink = colors.button_normal_text or colors.text or colors.selected_text
  local disabled = colors.disabled
  if disabled and surface then
    local separation = math.abs(colorLuma(disabled) - colorLuma(surface))
    local matchesEditor = colors.editor_face and disabled == colors.editor_face
    if separation >= 48 and not matchesEditor then
      return disabled
    end
  end
  if surface and ink then
    return blendColor(surface, ink, 0.34)
  end
  return disabled or ink
end

---Select the themed text color for an action button.
---@param colors table Theme colors.
---@param state string Button state.
---@param enabled boolean Whether the action is enabled.
---@return Color|table color Color for the current state.
function M.actionColor(colors, state, enabled)
  if not enabled then
    return M.disabledIconColor(colors)
  end
  return colors[state .. "_text"] or colors.button_normal_text or colors.text
end

---Select primary and secondary 2-tone ink colors for a compact tool button icon.
---@param colors table Theme colors.
---@param state string Tool button visual state ("normal", "hot", "pushed", "active").
---@param enabled boolean Whether the tool button is enabled.
---@return Color|table primary Primary icon ink color.
---@return Color|table secondary Muted accent icon ink color.
function M.toolIconColors(colors, state, enabled)
  local surface = colors.face or colors.window_face or colors.editor_face
  if not enabled then
    local disabled = M.disabledIconColor(colors)
    local secondary = surface and blendColor(surface, disabled, 0.72) or disabled
    return disabled, secondary
  end
  local primary
  if state == "active" or state == "pushed" then
    primary = colors.button_selected_text
      or colors.selected_text
      or colors.button_hot_text
      or colors.button_normal_text
      or colors.text
  elseif state == "hot" then
    primary = colors.button_hot_text or colors.button_normal_text or colors.text
  else
    primary = colors.button_normal_text or colors.text
  end
  if not surface or not primary then
    return primary, primary
  end
  local ratio = (state == "active" or state == "pushed") and 0.18
    or (state == "hot" and 0.25 or 0.42)
  return primary, blendColor(primary, surface, ratio)
end

local TOOL_BUTTON_PARTS = {
  normal = { "buttonset_item_normal", "toolbutton_normal", "button_normal" },
  hot = { "buttonset_item_hot", "toolbutton_hot", "button_hot" },
  pushed = { "buttonset_item_pushed", "toolbutton_pushed", "button_selected" },
  active = { "buttonset_item_active", "toolbutton_pushed", "button_selected" },
}

local TOOL_BUTTON_STACK_OVERLAP = 3

---Paint a compact native Aseprite tool button background using 9-slice theme parts.
---When `clipBottom` is true (non-last item in a vertical segmented stack), the button
---is painted taller and clipped to `rect` so its bottom lip, outer border, and drop
---shadow are clipped away, leaving a single 1px seam with the button below.
---@param gc GraphicsContext Canvas graphics context.
---@param rect Rectangle|table Bounding rectangle.
---@param state string Visual state ("normal", "hot", "pushed", "active").
---@param clipBottom? boolean Clip bottom lip/border/shadow for vertical stack continuity.
function M.toolButton(gc, rect, state, clipBottom)
  local candidates = TOOL_BUTTON_PARTS[state] or TOOL_BUTTON_PARTS.normal
  local drawHeight = clipBottom and (rect.height + TOOL_BUTTON_STACK_OVERLAP) or rect.height
  local drawBounds = Rectangle(rect.x, rect.y, rect.width, drawHeight)
  local clipped = clipBottom and gc.save and gc.beginPath and gc.rect and gc.clip and gc.restore
  if clipped then
    gc:save()
    gc:beginPath()
    gc:rect(Rectangle(rect.x, rect.y, rect.width, rect.height))
    gc:clip()
  end
  for _, partId in ipairs(candidates) do
    local ok = pcall(gc.drawThemeRect, gc, partId, drawBounds)
    if ok then
      break
    end
  end
  if clipped then
    gc:restore()
  end
end

---Paint a compact native tool button with centered text label.
---@param gc GraphicsContext Canvas graphics context.
---@param rect Rectangle|table Bounding rectangle.
---@param label string Button text.
---@param state string Visual state ("normal", "hot", "pushed", "active").
---@param enabled boolean Whether the button is enabled.
function M.paintLabeledButton(gc, rect, label, state, enabled)
  M.toolButton(gc, rect, state, false)
  local measured = gc:measureText(label)
  local textY = rect.y + math.max(0, (rect.height - (measured.height or 8)) // 2)
  gc.color = M.toolIconColors(gc.theme.color, state, enabled)
  M.drawCenteredText(gc, rect, label, textY)
end

---Paint a native Aseprite floating popup frame (matching `popup_window` style).
---@param gc GraphicsContext Canvas graphics context.
---@param rect Rectangle|table Bounding rectangle `{ x, y, width, height }`.
function M.popupSurface(gc, rect)
  local bounds = Rectangle(rect.x, rect.y, rect.width, rect.height)
  gc.color = gc.theme.color.window_face
  gc:fillRect(
    Rectangle(rect.x + 1, rect.y + 1, math.max(0, rect.width - 2), math.max(0, rect.height - 3))
  )
  local ok = pcall(gc.drawThemeRect, gc, "menu", bounds)
  if not ok then
    gc.color = gc.theme.color.window_face
    gc:fillRect(bounds)
    gc.color = gc.theme.color.popup_window_border
      or gc.theme.color.button_normal_text
      or gc.theme.color.text
    if gc.strokeRect then
      gc:strokeRect(bounds)
    end
  end
end

---Select a legible placeholder color for labels drawn on sunken editor surfaces.
---In Aseprite's default dark theme, `disabled` matches `editor_face` (#202125),
---so a muted label color such as `tab_normal_text` or `button_normal_text` is used.
---@param colors table Theme colors.
---@return Color color Legible placeholder text color.
function M.placeholderColor(colors)
  local disabled = colors.disabled
  local surface = colors.editor_face
  if disabled and surface and disabled == surface then
    return colors.tab_normal_text
      or colors.timeline_normal_text
      or colors.text
      or colors.button_normal_text
      or colors.button_selected_text
  end
  return disabled or colors.button_selected_text
end

-- The primary selection has a complete inner outline. The secondary uses
-- four outer corner marks, including when both selections share a glyph.
---Paint primary and secondary selection markers around a glyph.
---@param gc GraphicsContext Canvas graphics context.
---@param x number Cell left edge.
---@param y number Cell top edge.
---@param cell integer Cell size in pixels.
---@param primary boolean Whether to paint the primary selection.
---@param secondary boolean Whether to paint the secondary selection.
function M.glyphSelection(gc, x, y, cell, primary, secondary)
  gc.color = gc.theme.color.selected
  if secondary then
    local length = math.max(2, math.min(4, cell // 3))
    local right, bottom = x + cell - 2, y + cell - 2
    for _, point in ipairs({
      { x - 1, y - 1 },
      { right, y - 1 },
      { x - 1, bottom },
      { right, bottom },
    }) do
      local dx = point[1] == right and -1 or 1
      local dy = point[2] == bottom and -1 or 1
      gc:fillRect(Rectangle(dx < 0 and point[1] - length + 1 or point[1], point[2], length, 1))
      gc:fillRect(Rectangle(point[1], dy < 0 and point[2] - length + 1 or point[2], 1, length))
    end
  end
  if primary then
    gc:strokeRect(Rectangle(x, y, cell - 2, cell - 2))
  end
end

return M
