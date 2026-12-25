local FontPreview = require("src.ui.font_preview")
local Theme = require("src.ui.theme")
local U = require("src.core.util")
local M = {}

M.WIDTH = 356
M.HEIGHT = 200

local HEADER_HEIGHT = 16
local HEADER_GAP = 6
local LIST_RATIO = 0.35
local LIST_MIN_WIDTH = 120
local LIST_MAX_WIDTH = 148
local PANE_GAP = 8
local LIST_INSET = 3
local LIST_PAD = 5
local ROW_HEIGHT = 28
local SCROLL_TRACK_WIDTH = 9
local SCROLL_WIDTH = 8
local SCROLL_THUMB_BOTTOM_INSET = 1
local SCROLL_GAP = 3
local SCROLL_MIN_THUMB = 18
local DETAIL_TITLE_HEIGHT = 13
local WELL_HEIGHT = 90
local LEGEND_HEIGHT = 11
local CHIP_HEIGHT = 12
local MAX_USED_CHIPS = 2
local OVERFLOW_COLOR = { red = 255, green = 193, blue = 72, alpha = 255 }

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

---Truncate text for a native button label.
---@param text string Source text.
---@param maxChars integer Maximum character count.
---@return string truncated Text fitted to the budget.
local function truncateLabel(text, maxChars)
  local chars = U.characters(text)
  if #chars <= maxChars then
    return text
  end
  return table.concat(chars, "", 1, math.max(1, maxChars - 3)) .. "..."
end

---Count glyphs that use fallback rendering for a prepared font job.
---@param job AsemodeFontJob Font job.
---@return integer missing Missing glyph count.
local function countMissingGlyphs(job)
  local missing = 0
  for _, glyph in ipairs(job.glyphs or {}) do
    if glyph.renderFallback then
      missing = missing + 1
    end
  end
  return missing
end

---Collect readable frame/layer labels for a font entry in a plan.
---@param plan AsemodeImportPlan Prepared import plan.
---@param font table Plan font entry.
---@param sanitize fun(text: string, maxChars: integer): string? Label sanitizer.
---@return string[] layers Affected layer labels.
local function collectSourceLayers(plan, font, sanitize)
  local labels = {}
  for _, entry in ipairs(plan.layers or {}) do
    if entry.font == font then
      local layerName = sanitize(entry.name or "Layer", 16) or "Layer"
      labels[#labels + 1] = string.format("F%d·%s", entry.frameIndex or 0, layerName)
    end
  end
  return labels
end

---Build an initial clipped-source record for a font or tileset job.
---@param key string Stable fit key.
---@param font table Plan font entry.
---@param sanitize fun(text: string, maxChars: integer): string? Label sanitizer.
---@return table record Clipped-source record.
local function newClippedRecord(key, font, sanitize)
  local job = font.job
  local profile = job.profile
  local isTileset = profile.kind == "tileset"
  local requested = isTileset
      and (profile.colorMode == "native" and "Native RGBA" or "Color-remapped")
    or (profile.pixelSize and (tostring(profile.pixelSize) .. " px") or "Font")
  local shortMeta = isTileset and (profile.colorMode == "native" and "RGBA" or "Remap") or requested
  return {
    key = key,
    name = sanitize(profile.name or "Font", 32) or "Font",
    kind = isTileset and "TILESET" or "FONT",
    requested = requested,
    requestedPx = not isTileset and profile.pixelSize or nil,
    listMeta = shortMeta,
    natural = string.format(
      "%d×%d px",
      profile.naturalWidth or profile.cellWidth or 0,
      profile.naturalHeight or profile.cellHeight or 0
    ),
    glyphs = #(job.glyphs or {}),
    missing = countMissingGlyphs(job),
    clipped = profile.clippedGlyphs or 0,
    fitSupported = profile.kind == "truetype",
    layers = {},
    fitted = false,
    job = job,
  }
end

---Refresh clipped-source records from a prepared import plan while keeping fitted items visible.
---@param plan AsemodeImportPlan Prepared import plan.
---@param keysByJob table<table, string>? Map of job objects to fit keys.
---@param fitState table<string, boolean>? Active fit flags.
---@param records table<string, table> Persistent clipped-source record cache.
---@param sanitize fun(text: string, maxChars: integer): string? Label sanitizer.
---@return table[] sources Current clipped sources in plan order.
function M.buildSources(plan, keysByJob, fitState, records, sanitize)
  local byKey = {}
  for _, font in ipairs(plan.fonts or {}) do
    local key = keysByJob and keysByJob[font.job]
    if key then
      byKey[key] = font
    end
  end
  for key in pairs(records) do
    if not byKey[key] then
      records[key] = nil
    end
  end
  local result = {}
  for _, font in ipairs(plan.fonts or {}) do
    local key = keysByJob and keysByJob[font.job]
    if key then
      local profile = font.job.profile
      local fitted = fitState ~= nil and fitState[key] == true
      local clippedNow = profile.clippedGlyphs or 0
      local record = records[key]
      if (clippedNow > 0 and not fitted) or (fitted and not record) then
        record = newClippedRecord(key, font, sanitize)
        records[key] = record
      end
      if record and (fitted or clippedNow > 0) then
        record.job = font.job
        record.layers = collectSourceLayers(plan, font, sanitize)
        record.fitted = fitted
        result[#result + 1] = record
      elseif record then
        records[key] = nil
      end
    end
  end
  return result
end

---Format the concise size-change readout for a source (`8 px` or `8 -> 4 px`).
---@param source table Clipped source record.
---@return string label Formatted size label.
local function sourceSizeLabel(source)
  if source.kind == "TILESET" then
    return source.requested or "Tileset"
  end
  local currentPx = source.job and source.job.profile and source.job.profile.pixelSize
  if source.fitted and source.requestedPx and currentPx and currentPx ~= source.requestedPx then
    return string.format("%d -> %d px", source.requestedPx, currentPx)
  end
  if currentPx then
    return tostring(currentPx) .. " px"
  end
  return source.requested or "Font"
end

---Create the Clipped Fonts inspector panel following Asemode's Studio Browser design system.
---@param args table Panel configuration, dialog, and action callbacks.
---@return table controller Panel controller.
function M.create(args)
  local d = args.dialog
  local guard = args.guard or function(run)
    return run
  end
  local sources = args.sources or {}
  local selectedIndex = 1
  local scroll = 0
  local hoverIndex = nil
  local scrollbarHot, dragging, dragGrabY = false, false, 0
  local pending = false
  local errorMessage = nil
  local headerFile = args.fileName or "Textmode document"
  local cellWidth = args.cellWidth or 8
  local cellHeight = args.cellHeight or 8
  local previewCache = {}
  local layout = nil
  local controlVisible, controlEnabled = {}, {}

  local function modifyIfChanged(id, visible, enabled, extra)
    local patch = {}
    local changed = false
    if visible ~= nil and controlVisible[id] ~= visible then
      controlVisible[id] = visible
      patch.visible = visible
      changed = true
    end
    if enabled ~= nil and controlEnabled[id] ~= enabled then
      controlEnabled[id] = enabled
      patch.enabled = enabled
      changed = true
    end
    if extra then
      for k, v in pairs(extra) do
        patch[k] = v
        changed = true
      end
    end
    if changed then
      patch.id = id
      d:modify(patch)
    end
  end

  local function selectedSource()
    return sources[selectedIndex]
  end

  local function clampScroll()
    local page = layout and layout.visibleRows or 6
    local maxScroll = math.max(0, #sources - page)
    scroll = math.max(0, math.min(maxScroll, scroll))
  end

  local function ensureSelectedVisible()
    local page = layout and layout.visibleRows or 6
    if selectedIndex - 1 < scroll then
      scroll = selectedIndex - 1
    elseif selectedIndex > scroll + page then
      scroll = selectedIndex - page
    end
    clampScroll()
  end

  local function previewFor(source)
    local cached = previewCache[source]
    if cached and cached.job == source.job then
      return cached
    end
    local sample, extent = {}, { left = 0, right = 0, top = 0, bottom = 0 }
    if source.job then
      sample = FontPreview.sample(source.job)
      if #sample > 0 then
        extent = FontPreview.prepare(source.job, sample)
      end
    end
    cached = { job = source.job, sample = sample, extent = extent }
    previewCache[source] = cached
    return cached
  end

  local function fitCounts()
    local fitted, remaining, fittable = 0, 0, 0
    for _, source in ipairs(sources) do
      if source.fitSupported then
        fittable = fittable + 1
      end
      if source.fitted then
        fitted = fitted + 1
      elseif source.fitSupported then
        remaining = remaining + 1
      end
    end
    return fitted, remaining, fittable
  end

  local function fitNoteFor(source)
    if pending then
      return "Checking import choices...", "muted"
    end
    if errorMessage then
      return "Could not check fit: " .. errorMessage, "accent"
    end
    if not source then
      return "", "muted"
    end
    local job = source.job
    local profile = job and job.profile
    if source.fitted then
      local currentClipped = profile and profile.clippedGlyphs or 0
      local primaryClipped = job and job.fit and job.fit.primaryClipped or 0
      if primaryClipped > 0 then
        local size = profile and profile.pixelSize
        return string.format(
          "%d used %s still %s%s. Try wider cells or another font.",
          primaryClipped,
          primaryClipped == 1 and "glyph" or "glyphs",
          primaryClipped == 1 and "clips" or "clip",
          size and (" at " .. tostring(size) .. " px") or ""
        ),
          "accent"
      end
      if currentClipped > 0 then
        return string.format(
          "Used glyphs fit at %s px. %d of %d total glyphs still clip.",
          tostring(profile and profile.pixelSize or "fitted"),
          currentClipped,
          source.glyphs
        ),
          "warn"
      end
      local msg = string.format(
        "Fitted to %s px. All glyphs fit inside %d×%d px cells.",
        tostring(profile and profile.pixelSize or "fitted"),
        cellWidth,
        cellHeight
      )
      if profile and (profile.naturalHeight or 0) < (profile.cellHeight or cellHeight) then
        msg = msg .. " Lower half of cell stays empty."
      end
      return msg, "ok"
    end
    if not source.fitSupported then
      return "Tilesets scale to the cell grid and cannot be refitted.", "muted"
    end
    return string.format(
      "Fit scales %s down to fit %d×%d px cells without changing the grid.",
      source.name,
      cellWidth,
      cellHeight
    ),
      "muted"
  end

  local function headerSummary()
    if pending then
      return "Checking..."
    end
    local fitted = fitCounts()
    local total = #sources
    local target = string.format("Target %d×%d px", cellWidth, cellHeight)
    if total == 0 then
      return target .. " · No clipping"
    end
    if fitted == total then
      return target .. " · All fit"
    end
    local remaining = total - fitted
    return string.format(
      "%s · %d %s",
      target,
      remaining,
      remaining == 1 and "source clips" or "sources clip"
    )
  end

  local syncButtons
  local function selectIndex(nextIndex)
    if #sources == 0 then
      selectedIndex = 1
      syncButtons()
      d:repaint()
      return
    end
    nextIndex = math.max(1, math.min(#sources, math.floor(nextIndex)))
    if nextIndex == selectedIndex then
      return
    end
    selectedIndex = nextIndex
    hoverIndex = nil
    ensureSelectedVisible()
    syncButtons()
    d:repaint()
  end

  ---Compute dynamic two-pane layout rectangles for the active canvas size.
  ---@param w number Canvas width.
  ---@param h number Canvas height.
  ---@return table nextLayout Computed pane and scrollbar geometry.
  local function computeLayout(w, h)
    local bodyY = HEADER_HEIGHT + HEADER_GAP
    local bodyH = math.max(120, h - bodyY)
    local listW = math.max(LIST_MIN_WIDTH, math.min(LIST_MAX_WIDTH, math.floor(w * LIST_RATIO)))
    local listRect = { x = 0, y = bodyY, width = listW, height = bodyH }
    local detailX = listW + PANE_GAP
    local detailW = math.max(140, w - detailX)
    local detailRect = { x = detailX, y = bodyY, width = detailW, height = bodyH }

    local innerH = math.max(ROW_HEIGHT, bodyH - 2 * LIST_PAD)
    local visibleRows = math.max(1, innerH // ROW_HEIGHT)
    local maxScroll = math.max(0, #sources - visibleRows)
    scroll = math.max(0, math.min(maxScroll, scroll))

    local needsScroll = #sources > visibleRows
    local rowW =
      math.max(20, listW - 2 * LIST_PAD - (needsScroll and (SCROLL_TRACK_WIDTH + SCROLL_GAP) or 0))
    local track, thumb, travel
    if needsScroll then
      track = {
        x = listW - LIST_PAD - SCROLL_TRACK_WIDTH,
        y = bodyY + LIST_PAD,
        width = SCROLL_TRACK_WIDTH,
        height = innerH,
      }
      local usable = math.max(1, track.height - SCROLL_THUMB_BOTTOM_INSET)
      local thumbH = math.min(
        usable,
        math.max(SCROLL_MIN_THUMB, math.floor(usable * visibleRows / #sources) + 2)
      )
      travel = math.max(0, usable - thumbH)
      thumb = {
        x = track.x,
        y = track.y + (maxScroll > 0 and math.floor(travel * scroll / maxScroll + 0.5) or 0),
        width = SCROLL_WIDTH,
        height = thumbH,
      }
    end

    local nextLayout = {
      width = w,
      height = h,
      listRect = listRect,
      detailRect = detailRect,
      rowX = LIST_PAD,
      rowY = bodyY + LIST_PAD,
      rowW = rowW,
      visibleRows = visibleRows,
      maxScroll = maxScroll,
      track = track,
      thumb = thumb,
      travel = travel,
    }
    layout = nextLayout
    return nextLayout
  end

  local function paintHeader(gc, w)
    local colors = gc.theme.color
    local mutedText = Theme.blendColor(colors.window_face, colors.text, 0.58)
    local textH = gc:measureText("Ag").height or 8
    local y = math.max(0, (HEADER_HEIGHT - 1 - textH) // 2)

    local right = headerSummary()
    local left = headerFile
    local gap = 8
    local avail = math.max(0, w - gap)
    local leftW = gc:measureText(left).width
    local rightW = gc:measureText(right).width
    if leftW + rightW > avail then
      local rightLimit = math.min(rightW, math.max(avail // 2, avail - leftW))
      right = Theme.fitText(gc, right, rightLimit)
      rightW = gc:measureText(right).width
      left = Theme.fitText(gc, left, math.max(0, avail - rightW))
    end

    gc.color = colors.text
    gc:fillText(left, 0, y)
    gc.color = mutedText
    gc:fillText(right, w - rightW, y)

    gc.color = Theme.blendColor(colors.window_face, colors.text, 0.24)
    gc:fillRect(Rectangle(0, HEADER_HEIGHT - 1, w, 1))
  end

  local function paintList(gc, cur)
    local colors = gc.theme.color
    local lr = cur.listRect
    gc:drawThemeRect("sunken_normal", Rectangle(lr.x, lr.y, lr.width, lr.height))
    gc.color = colors.window_face
    gc:fillRect(
      Rectangle(
        lr.x + LIST_INSET,
        lr.y + LIST_INSET,
        math.max(0, lr.width - 2 * LIST_INSET),
        math.max(0, lr.height - 2 * LIST_INSET)
      )
    )

    local mutedText = Theme.blendColor(colors.window_face, colors.text, 0.58)
    local subtleBorder = Theme.disabledIconColor(colors)
    if #sources == 0 then
      gc.color = mutedText
      Theme.drawCenteredText(gc, lr, "No clipped sources")
      return
    end

    local selectedFill = Theme.blendColor(colors.window_face, colors.selected, 0.16)
    local selectedEdge = Theme.blendColor(colors.window_face, colors.selected, 0.36)
    local hoverFill = Theme.blendColor(colors.window_face, colors.text, 0.08)

    for row = 0, cur.visibleRows - 1 do
      local idx = scroll + row + 1
      local source = sources[idx]
      if not source then
        break
      end
      local ry = cur.rowY + row * ROW_HEIGHT
      local isSelected = idx == selectedIndex
      local isHover = idx == hoverIndex
      local rowFill = colors.window_face
      if isSelected then
        rowFill = selectedFill
        gc.color = selectedFill
        gc:fillRect(Rectangle(cur.rowX, ry, cur.rowW, ROW_HEIGHT))
        gc.color = selectedEdge
        gc:fillRect(Rectangle(cur.rowX, ry, cur.rowW, 1))
        gc:fillRect(Rectangle(cur.rowX, ry + ROW_HEIGHT - 1, cur.rowW, 1))
        gc:fillRect(Rectangle(cur.rowX + cur.rowW - 1, ry, 1, ROW_HEIGHT))
        gc.color = colors.selected
        gc:fillRect(Rectangle(cur.rowX, ry, 2, ROW_HEIGHT))
      elseif isHover then
        rowFill = hoverFill
        gc.color = hoverFill
        gc:fillRect(Rectangle(cur.rowX, ry, cur.rowW, ROW_HEIGHT))
      end

      -- Line 1: Source name + right-aligned clipping/fit badge.
      local badge = source.fitted and "Fits" or tostring(source.clipped or 0)
      local badgeW = gc:measureText(badge).width + 6
      local badgeX = cur.rowX + cur.rowW - badgeW - 3
      local badgeBorder = source.fitted and subtleBorder or colors.selected
      local badgeFill = source.fitted and rowFill
        or Theme.blendColor(rowFill, colors.selected, 0.14)
      local badgeInk = source.fitted and mutedText or colors.text
      Theme.paintBadgePill(gc, badgeX, ry + 3, badgeW, 11, badge, badgeBorder, badgeFill, badgeInk)

      local nameLeft = cur.rowX + 5
      local maxNameW = math.max(10, badgeX - nameLeft - 4)
      gc.color = colors.text
      gc:fillText(Theme.fitText(gc, source.name, maxNameW), nameLeft, ry + 4)

      -- Line 2: Compact size/kind + layer count.
      local layerCount = #(source.layers or {})
      local meta = source.fitted and sourceSizeLabel(source) or (source.listMeta or "")
      if layerCount > 0 then
        meta = meta .. " · " .. layerCount .. (layerCount == 1 and " layer" or " layers")
      end
      gc.color = mutedText
      gc:fillText(Theme.fitText(gc, meta, math.max(10, cur.rowW - 9)), nameLeft, ry + 16)
    end

    if cur.track and cur.thumb then
      local suffix = (scrollbarHot or dragging) and "_hot" or ""
      gc:drawThemeRect(
        "mini_scrollbar_bg" .. suffix,
        Rectangle(cur.track.x, cur.track.y, cur.track.width, cur.track.height)
      )
      gc:drawThemeRect(
        "mini_scrollbar_thumb" .. suffix,
        Rectangle(cur.thumb.x, cur.thumb.y, cur.thumb.width, cur.thumb.height)
      )
    end
  end

  local function paintDetail(gc, cur)
    local colors = gc.theme.color
    local mutedText = Theme.blendColor(colors.window_face, colors.text, 0.58)
    local subtleBorder = Theme.disabledIconColor(colors)
    local dr = cur.detailRect
    local x, y, w = dr.x, dr.y, dr.width
    local source = selectedSource()
    if not source then
      gc.color = mutedText
      Theme.drawCenteredText(gc, dr, "No clipped sources remain.")
      return
    end

    local currentClipped = source.job and source.job.profile.clippedGlyphs or 0
    local viewClipped = not (source.fitted and currentClipped == 0)
    local outlineColor = viewClipped and colors.selected
      or Theme.blendColor(colors.editor_face, colors.text, 0.45)

    -- 1. Source Title Row: Name + size readout on left, status pill on right.
    local statusText = source.fitted and "Fits" or "May clip"
    local statusW = gc:measureText(statusText).width + 8
    local statusX = x + w - statusW
    local statusBorder = source.fitted and subtleBorder or colors.selected
    local statusFill = source.fitted and colors.window_face
      or Theme.blendColor(colors.window_face, colors.selected, 0.16)
    Theme.paintBadgePill(
      gc,
      statusX,
      y,
      statusW,
      12,
      statusText,
      statusBorder,
      statusFill,
      colors.text
    )

    local kindPrefix = source.kind == "TILESET" and "Tileset" or sourceSizeLabel(source)
    local subText = " · " .. kindPrefix
    local subW = gc:measureText(subText).width
    local titleAvail = math.max(16, statusX - x - 6)
    local nameMax = math.max(12, titleAvail - subW)
    local fittedName = Theme.fitText(gc, source.name, nameMax)
    local nameW = gc:measureText(fittedName).width
    gc.color = colors.text
    gc:fillText(fittedName, x, y + 2)
    if x + nameW + subW <= statusX - 4 then
      gc.color = mutedText
      gc:fillText(subText, x + nameW, y + 2)
    end

    -- 2. Sunken Glyph Clipping Well (direct FontPreview reuse, zero nested card frame).
    local wellY = y + DETAIL_TITLE_HEIGHT + 3
    if source.job then
      local preview = previewFor(source)
      FontPreview.paint(gc, source.job, preview.sample, preview.extent, {
        x = x,
        y = wellY,
        width = w,
        height = WELL_HEIGHT,
        maxScale = 5,
        compact = not viewClipped,
        outlineColor = outlineColor,
        showBaseline = false,
      })
    else
      Theme.previewSurface(gc, { x = x, y = wellY, width = w, height = WELL_HEIGHT })
      gc.color = Theme.placeholderColor(colors)
      Theme.drawCenteredText(
        gc,
        { x = x, y = wellY, width = w, height = WELL_HEIGHT },
        "Preview unavailable"
      )
    end

    -- 3. Crisp Unboxed Legend Strip directly under the well (optically centered icons).
    local legY = wellY + WELL_HEIGHT + 4
    local legTextH = gc:measureText("Ag").height or 8
    local swatchY = legY + math.max(0, (legTextH - 7) // 2) - 1
    gc.color = outlineColor
    gc:fillRect(Rectangle(x + 1, swatchY, 7, 1))
    gc:fillRect(Rectangle(x + 1, swatchY + 6, 7, 1))
    gc:fillRect(Rectangle(x + 1, swatchY, 1, 7))
    gc:fillRect(Rectangle(x + 7, swatchY, 1, 7))
    local cellLabel = string.format("%d×%d cell", cellWidth, cellHeight)
    gc.color = mutedText
    gc:fillText(cellLabel, x + 12, legY)

    local secondX = x + 12 + gc:measureText(cellLabel).width + 12
    if viewClipped then
      gc.color = OVERFLOW_COLOR
      gc:fillRect(Rectangle(secondX, swatchY, 7, 7))
      gc.color = mutedText
      gc:fillText(
        source.kind == "TILESET" and "Clipped tile" or "Clipped pixels",
        secondX + 11,
        legY
      )
    else
      Theme.paintCheckIcon(gc, secondX - 2, swatchY - 2, colors.text)
      gc.color = mutedText
      gc:fillText("No overflow", secondX + 12, legY)
    end

    -- 4. Unboxed Metrics Line (Fonts & Tilesets typographic proximity).
    local statsY = legY + LEGEND_HEIGHT + 4
    local clipCount = source.fitted and currentClipped or (source.clipped or 0)
    local clipPart = string.format("%d of %d clip", clipCount, source.glyphs or 0)
    local restParts = { "Natural " .. (source.natural or "") }
    if (source.missing or 0) > 0 then
      restParts[#restParts + 1] = string.format("%d missing", source.missing)
    end
    local restText = " · " .. table.concat(restParts, " · ")
    local clipW = gc:measureText(clipPart).width
    gc.color = (clipCount > 0) and colors.selected or colors.text
    gc:fillText(Theme.fitText(gc, clipPart, w), x, statsY)
    if clipW < w - 12 then
      gc.color = mutedText
      gc:fillText(Theme.fitText(gc, restText, w - clipW), x + clipW, statsY)
    end

    -- 5. Used-By Layer Chips (at most 2 labeled pills, then +N overflow badge).
    local usedY = statsY + 14
    local labels = {}
    for _, label in ipairs(source.layers or {}) do
      labels[#labels + 1] = label
    end
    if #labels == 0 then
      labels[1] = "Blank"
    end
    gc.color = mutedText
    gc:fillText("Used by", x, usedY + 2)
    local cx = x + gc:measureText("Used by").width + 5
    local limit = x + w
    local maxLabeled = math.min(MAX_USED_CHIPS, #labels)
    local overflowReserve = #labels > MAX_USED_CHIPS
        and (gc:measureText("+" .. (#labels - MAX_USED_CHIPS)).width + 6 + 4)
      or 0
    local budget = math.max(0, limit - cx - overflowReserve)
    local maxPerChip = maxLabeled == 2 and math.max(24, (budget - 4) // 2) or budget
    local shown = 0
    for idx = 1, maxLabeled do
      local remainingLabeled = maxLabeled - idx
      local avail = limit - cx - overflowReserve
      if remainingLabeled == 0 and #labels > idx then
        avail = limit - cx - (gc:measureText("+" .. (#labels - idx)).width + 6 + 4)
      end
      local cap = remainingLabeled > 0 and math.min(maxPerChip, avail) or avail
      if cap < 20 then
        break
      end
      local fitted = Theme.fitText(gc, labels[idx], math.max(8, cap - 6))
      local chipW = gc:measureText(fitted).width + 6
      if fitted == "" or chipW > avail then
        break
      end
      Theme.paintBadgePill(
        gc,
        cx,
        usedY,
        chipW,
        CHIP_HEIGHT,
        fitted,
        subtleBorder,
        colors.window_face,
        colors.text
      )
      cx = cx + chipW + 4
      shown = idx
    end
    local hidden = #labels - shown
    if hidden > 0 then
      local more = "+" .. hidden
      local chipW = gc:measureText(more).width + 6
      if cx + chipW <= limit then
        Theme.paintBadgePill(
          gc,
          cx,
          usedY,
          chipW,
          CHIP_HEIGHT,
          more,
          subtleBorder,
          colors.window_face,
          mutedText
        )
      end
    end

    -- 6. Calm Inline Guidance Note (with leading icon for warning/ok/error, zero nested box).
    local noteY = usedY + CHIP_HEIGHT + 5
    local noteText, tone = fitNoteFor(source)
    local noteX = x
    if tone == "accent" or tone == "warn" then
      Theme.paintWarningTriangle(
        gc,
        x,
        noteY,
        colors.window_face,
        tone == "accent" and colors.selected or colors.text
      )
      noteX = x + 15
    elseif tone == "ok" then
      Theme.paintCheckIcon(gc, x - 1, noteY, colors.text)
      noteX = x + 14
    end
    local lines = Theme.wrapLines(gc, noteText, math.max(20, x + w - noteX), 2)
    local textH = gc:measureText("Ag").height or 8
    gc.color = (tone == "accent") and colors.selected or mutedText
    for i, line in ipairs(lines) do
      gc:fillText(line, noteX, noteY + (i - 1) * (textH + 3))
    end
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
      if idx >= 1 and idx <= #sources then
        return idx
      end
    end
    return nil
  end

  d:canvas({
    id = "clippedFontsBody",
    width = M.WIDTH,
    height = M.HEIGHT,
    hexpand = true,
    vexpand = false,
    autoscaling = true,
    onpaint = function(ev)
      local gc = ev.context
      local colors = gc.theme.color
      local w, h = gc.width, gc.height
      gc.color = colors.window_face
      gc:fillRect(Rectangle(0, 0, w, h))
      local cur = computeLayout(w, h)
      paintHeader(gc, w)
      paintList(gc, cur)
      paintDetail(gc, cur)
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
      local page = layout and layout.visibleRows or 6
      local code = ev.code or ev.key or ""
      if code == "ArrowUp" then
        selectIndex(selectedIndex - 1)
      elseif code == "ArrowDown" then
        selectIndex(selectedIndex + 1)
      elseif code == "PageUp" then
        selectIndex(selectedIndex - page)
      elseif code == "PageDown" then
        selectIndex(selectedIndex + page)
      elseif code == "Home" then
        selectIndex(1)
      elseif code == "End" then
        selectIndex(#sources)
      end
    end,
  }):newrow()

  local function runAction(action, key)
    if pending then
      return
    end
    pending = true
    errorMessage = nil
    syncButtons()
    d:repaint()
    args.onAction(action, key)
  end

  syncButtons = function()
    local source = selectedSource()
    local fittedCount, remaining, fittable = fitCounts()
    local anyFitted = fittedCount > 0
    local busy = pending or errorMessage ~= nil
    local fitText, fitEnabled = "Fit selected", false
    if source then
      if source.fitted then
        fitText = "Undo fit"
        fitEnabled = source.fitSupported and not busy
      elseif source.fitSupported then
        fitText = "Fit " .. truncateLabel(source.name, 13)
        fitEnabled = not busy
      else
        fitText = "Fit unavailable"
        fitEnabled = false
      end
    end
    local showBatch = fittable > 1
    modifyIfChanged("fitSelected", true, fitEnabled, { text = fitText })
    modifyIfChanged("fitAll", showBatch, remaining > 0 and not busy, {
      text = remaining > 0 and ("Fit all (" .. remaining .. ")") or "All fitted",
    })
    modifyIfChanged("resetFit", showBatch, anyFitted and not pending)
  end

  -- Clean single-row footer matching Asemode's dialog standard.
  d:separator({})
  d:button({
    id = "fitSelected",
    text = "Fit selected",
    hexpand = true,
    enabled = false,
    onclick = guard(function()
      local source = selectedSource()
      if source then
        runAction("toggle", source.key)
      end
    end),
  })
    :samerow()
    :button({
      id = "fitAll",
      text = "Fit all",
      hexpand = true,
      visible = false,
      enabled = false,
      onclick = guard(function()
        runAction("all")
      end),
    })
    :samerow()
    :button({
      id = "resetFit",
      text = "Reset fit",
      hexpand = true,
      visible = false,
      enabled = false,
      onclick = guard(function()
        runAction("reset")
      end),
    })
    :samerow()
    :button({
      id = "close",
      text = "Close",
      focus = true,
      hexpand = true,
      onclick = function()
        d:close()
      end,
    })

  syncButtons()

  local controller = { dialog = d }

  ---Show the panel without outer scrollbars (list scrolls internally).
  function controller:show()
    d:show({ wait = false })
  end

  ---Close the panel.
  function controller:close()
    d:close()
  end

  ---Replace the source list and refresh footer state.
  ---@param next table Updated sources and cell dimensions.
  function controller:update(next)
    next = next or {}
    local previousKey = sources[selectedIndex] and sources[selectedIndex].key
    sources = next.sources or {}
    previewCache = {}
    if next.cellWidth then
      cellWidth = next.cellWidth
    end
    if next.cellHeight then
      cellHeight = next.cellHeight
    end
    pending = next.pending == true
    errorMessage = next.error
    selectedIndex = 1
    if previousKey then
      for index, source in ipairs(sources) do
        if source.key == previousKey then
          selectedIndex = index
          break
        end
      end
    end
    if #sources > 0 then
      selectedIndex = math.max(1, math.min(#sources, selectedIndex))
    end
    hoverIndex = nil
    dragging = false
    scrollbarHot = false
    ensureSelectedVisible()
    syncButtons()
    d:repaint()
  end

  ---Show a transient pending state while the import check runs.
  ---@param value boolean Pending flag.
  function controller:setPending(value)
    pending = value == true
    if pending then
      errorMessage = nil
    end
    syncButtons()
    d:repaint()
  end

  ---Show a check failure without closing the panel.
  ---@param message string Error message.
  function controller:setError(message)
    pending = false
    errorMessage = message or "Could not check the import."
    syncButtons()
    d:repaint()
  end

  ---Select a clipped source by its stable key.
  ---@param key string Source key.
  ---@return boolean selected True when the key exists.
  function controller:selectKey(key)
    for index, source in ipairs(sources) do
      if source.key == key then
        selectIndex(index)
        return true
      end
    end
    return false
  end

  ---Return the panel's current source list for inspection and tests.
  ---@return table[] sources Current sources.
  function controller:getSources()
    return sources
  end

  return controller
end

return M
