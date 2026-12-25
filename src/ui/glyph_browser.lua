local U = require("src.core.util")
local Profile = require("src.document.profile")
local UnicodeBlocks = require("src.unicode.blocks")
local UnicodeNames = require("src.unicode.names")
local Settings = require("src.core.settings")
local RecentHistory = require("src.core.recent_history")
local UsedGlyphs = require("src.document.used_glyphs")
local Transforms = require("src.document.transforms")
local Theme = require("src.ui.theme")
local ToolRail = require("src.ui.tool_rail")
local M = {}
local GRID_CELL_SIZES, GRID_CELL_DEFAULT = Settings.GRID_CELL_SIZES, Settings.GRID_CELL_DEFAULT
local GRID_PADDING, SCROLL_WIDTH, SCROLL_GAP, SCROLL_GUTTER = 4, 8, 3, 3
local SCROLL_TRACK_WIDTH = 9
local FOOTER_HEIGHT = 18
local SWATCH_SIZE = 10
local GRID_MIN_COLUMNS = 6
local GRID_DEFAULT_COLUMNS, GRID_DEFAULT_ROWS = 8, 9
local GRID_BOTTOM_MARGIN = 2
local GRID_MIN_WIDTH = GRID_MIN_COLUMNS * GRID_CELL_DEFAULT
  + 2 * GRID_PADDING
  + SCROLL_TRACK_WIDTH
  + SCROLL_GAP
  + SCROLL_GUTTER
local GRID_MIN_ROWS = 4
local GRID_MIN_HEIGHT = math.max(
  ToolRail.MIN_HEIGHT,
  GRID_MIN_ROWS * GRID_CELL_DEFAULT + GRID_PADDING + GRID_BOTTOM_MARGIN + FOOTER_HEIGHT
)
local GRID_DEFAULT_HEIGHT = math.max(
  GRID_MIN_HEIGHT,
  GRID_DEFAULT_ROWS * GRID_CELL_DEFAULT + GRID_PADDING + GRID_BOTTOM_MARGIN + FOOTER_HEIGHT
)

---Format native tile transform flags into a concise orientation badge.
---@param flags? integer Native tile transform flags.
---@return string badge Compact orientation string, or empty string when upright.
local function orientationBadge(flags)
  if not flags or flags == 0 then
    return ""
  end
  local pc = app and app.pixelColor
  if not pc then
    return ""
  end
  local X, Y, D = pc.TILE_XFLIP, pc.TILE_YFLIP, pc.TILE_DFLIP
  if flags == X then
    return "H"
  elseif flags == Y then
    return "V"
  elseif flags == (X | Y) then
    return "180°"
  elseif flags == (D | X) then
    return "90°"
  elseif flags == (D | Y) then
    return "270°"
  elseif flags == D then
    return "90°H"
  elseif flags == (D | X | Y) then
    return "270°H"
  end
  return ""
end

---Normalize glyph view mode options with view-specific defaults.
---@param mode? table Optional `{ orientation = boolean?, colors = boolean? }` table.
---@param defaultOrientation boolean Default orientation awareness when omitted.
---@return table normalized Normalized `{ orientation = boolean, colors = boolean }`.
local function normalizeViewMode(mode, defaultOrientation)
  return {
    orientation = mode and mode.orientation ~= nil and mode.orientation == true
      or (mode == nil or mode.orientation == nil) and defaultOrientation
      or false,
    colors = mode ~= nil and mode.colors == true,
  }
end

---Compute a stable signature for a recent-entries list and view mode.
---@param entries table[] Recent stamp records.
---@param mode table Normalized `{ orientation = boolean, colors = boolean }`.
---@return string signature Cache key string.
local function recentSignature(entries, mode)
  local parts = {
    mode.orientation and "1" or "0",
    mode.colors and "1" or "0",
  }
  for _, entry in ipairs(entries) do
    parts[#parts + 1] = table.concat({
      entry.glyph or "",
      tostring(entry.bits ~= nil and entry.bits or entry.flags),
      entry.fg or "",
      entry.bg or "",
    }, "\1")
  end
  return table.concat(parts, "\0")
end

---Format a hovered glyph item label for the embedded footer or status tooltip.
---@param item string|table Hovered glyph string or projected item table.
---@param source? table Optional font profile glyph source.
---@param forTooltip boolean True for status bar tooltip formatting, false for footer formatting.
---@return string label Formatted hover text.
local function formatHoverLabel(item, source, forTooltip)
  local key = type(item) == "table" and item.glyph or item
  local cp = utf8.codepoint(key)
  local name = UnicodeNames.name(cp) or (forTooltip and "Unnamed character" or "UNKNOWN CHARACTER")
  if type(item) == "table" and item.flags ~= nil then
    local badge = orientationBadge(item.flags)
    if badge ~= "" then
      name = name .. " · " .. badge
    end
  end
  if type(item) == "table" and item.count ~= nil then
    if forTooltip then
      local missing = source and source.meta.renderFallback and " · Missing in font" or ""
      return string.format("%s · %d cells%s", name, item.count, missing)
    end
    return string.format("%s: %d cells", name, item.count)
  end
  if forTooltip and source and source.meta.renderFallback then
    return string.format("%s · Missing in font · shown as space", name)
  end
  return name
end

---Find the nearest valid grid cell size from supported presets.
---@param value any Target numeric size.
---@return integer size Closest supported grid cell size.
local function validGridCellSize(value)
  if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
    return GRID_CELL_DEFAULT
  end
  local nearest, distance
  for _, size in ipairs(GRID_CELL_SIZES) do
    local nextDistance = math.abs(value - size)
    if not distance or nextDistance < distance then
      nearest, distance = size, nextDistance
    end
  end
  return nearest
end

---Step to the next or previous supported grid cell size preset.
---@param current integer Current grid cell size.
---@param delta integer Step direction (+1 for larger, -1 for smaller).
---@return integer nextSize Next grid cell size preset.
function M.nextGridCellSize(current, delta)
  local count = #GRID_CELL_SIZES
  local index = 1
  for i, size in ipairs(GRID_CELL_SIZES) do
    if size == current then
      index = i
      break
    end
  end
  local step = delta < 0 and -1 or 1
  local target = ((index - 1 + step) % count) + 1
  return GRID_CELL_SIZES[target]
end

---Organize font glyphs into Unicode block groups ordered by first codepoint.
---@param index table Font profile index table.
---@return table[] groups List of groups with name and glyph keys.
local function unicodeGroups(index)
  local byName, first = {}, {}
  for _, key in ipairs(index.supportedOrder) do
    local cp = utf8.codepoint(key)
    for _, block in ipairs(UnicodeBlocks) do
      if cp >= block.first and cp <= block.last then
        local group = byName[block.name]
        if not group then
          group = { name = block.name, glyphs = {} }
          byName[block.name] = group
          first[block.name] = cp
        end
        group.glyphs[#group.glyphs + 1] = key
        break
      end
    end
  end
  local groups = {}
  for _, group in pairs(byName) do
    groups[#groups + 1] = group
  end
  table.sort(groups, function(a, b)
    return first[a.name] < first[b.name]
  end)
  return groups
end

---Check whether coordinates fall inside a rectangle.
---@param rect table? Rectangle with x, y, width, height.
---@param x number Horizontal coordinate.
---@param y number Vertical coordinate.
---@return boolean hit True when point lies within rect.
local function pointInRect(rect, x, y)
  return rect ~= nil
    and x >= rect.x
    and x < rect.x + rect.width
    and y >= rect.y
    and y < rect.y + rect.height
end

---Create a glyph browser using the supplied selection and repaint callbacks.
---@param options table Grid size and host callbacks.
---@return table browser Glyph browser.
function M.new(options)
  local self = {
    index = nil,
    groupList = {},
    filtered = {},
    previews = {},
    swatchCache = {},
    currentScrollRow = 0,
    gridLayoutCellSize = validGridCellSize(options.gridCellSize),
    query = "",
    groupName = "All characters",
    sizePillRect = nil,
    sizePillHot = false,
  }

  ---Bind an active font profile index and rebuild character groups.
  ---@param index table? Font profile index table or nil.
  function self:setProfile(index)
    if self.index == index then
      return
    end
    self.index, self.groupList, self.filtered, self.previews = index, {}, {}, {}
    self.swatchCache = {}
    self.filterValid = false
    self.previewKey = nil
    if index then
      self.groupList = unicodeGroups(index)
      if #index.missingOrder > 0 then
        self.groupList[#self.groupList + 1] =
          { name = "Missing in font", glyphs = index.missingOrder }
      end
    end
  end

  ---Set the current usage result. Nil disables the Used view.
  ---@param result? table Scan result `{ entries = table[], invalid = integer }`, or nil.
  ---@param status? string Optional status message shown in footer/empty grid.
  ---@param detail? string Optional detailed error message for tooltip.
  ---@param mode? table Optional projection mode `{ orientation = boolean?, colors = boolean? }`.
  function self:setUsed(result, status, detail, mode)
    local usedMode = normalizeViewMode(mode, true)
    local sameMode = self.usedMode ~= nil
      and self.usedMode.orientation == usedMode.orientation
      and self.usedMode.colors == usedMode.colors
    if
      self.used == result
      and self.usedStatus == status
      and self.usedDetail == detail
      and sameMode
    then
      return
    end
    self.used, self.usedStatus, self.usedDetail, self.usedMode, self.hoverGlyph =
      result, status, detail, usedMode, nil
    self.errorTipShown = false
    self.filterValid = false
  end

  ---Set the ordered list of recently used glyph entries. Nil disables the Recently used view.
  ---@param keys? table[] MRU stamp records, or nil to disable.
  ---@param status? string Optional status message when no active layer is selected.
  ---@param mode? table Optional projection mode `{ orientation = boolean?, colors = boolean? }`.
  function self:setRecent(keys, status, mode)
    local recentMode = normalizeViewMode(mode, false)
    local keySig = keys and recentSignature(keys, recentMode) or nil
    if self.recentKey == keySig and self.recentStatus == status then
      return
    end
    self.recent, self.recentKey, self.recentStatus, self.recentMode, self.hoverGlyph =
      keys, keySig, status, recentMode, nil
    self.filterValid = false
  end

  ---Filter visible glyphs by search query and group category.
  ---@param query? string Substring or codepoint query.
  ---@param groupName? string Category group name.
  function self:setQuery(query, groupName)
    query, groupName = (query or ""):lower(), groupName or "All characters"
    if self.filterValid and self.query == query and self.groupName == groupName then
      return
    end
    self.query, self.groupName, self.filtered, self.filterValid = query, groupName, {}, true
    if self.index then
      if self.recent and not self.used then
        local mode = self.recentMode or normalizeViewMode(nil, false)
        local keepTable = mode.orientation or mode.colors
        local projected = RecentHistory.project(self.recent, mode)
        for _, item in ipairs(projected) do
          local source = self.index.glyphs[item.glyph]
          if source and not source.meta.renderFallback then
            local cp = utf8.codepoint(item.glyph)
            local codepointMatch = tonumber(query:match("^u%+(%x+)$") or "", 16) == cp
            if UnicodeNames.matches(cp, query) or codepointMatch then
              self.filtered[#self.filtered + 1] = keepTable and item or item.glyph
            end
          end
        end
      else
        local selected
        for _, group in ipairs(self.groupList) do
          if group.name == groupName then
            selected = group
            break
          end
        end
        local order = selected and selected.glyphs or self.index.supportedOrder
        local allowed = {}
        for _, key in ipairs(order) do
          allowed[key] = true
        end
        local items = self.used and UsedGlyphs.project(self.used, self.usedMode).entries or order
        for _, item in ipairs(items) do
          local key = type(item) == "table" and item.glyph or item
          local cp = utf8.codepoint(key)
          local codepointMatch = tonumber(query:match("^u%+(%x+)$") or "", 16) == cp
          local missingMatch = groupName == "Missing in font" and query == key:lower()
          if
            self.index.glyphs[key]
            and (not self.used or groupName == "All characters" or allowed[key])
            and (UnicodeNames.matches(cp, query) or codepointMatch or missingMatch)
          then
            self.filtered[#self.filtered + 1] = item
          end
        end
      end
    end
    self.currentScrollRow = math.max(0, math.min(self.currentScrollRow, self:maxScrollRow()))
  end

  ---Change the display size of glyph cells in the grid.
  ---@param value any Target numeric cell size.
  ---@return integer size Applied cell size.
  function self:setGridCellSize(value)
    self.gridLayoutCellSize = validGridCellSize(value)
    return self.gridLayoutCellSize
  end

  ---Find the glyph key under pixel coordinates in the grid.
  ---@param x number Horizontal coordinate relative to canvas.
  ---@param y number Vertical coordinate relative to canvas.
  ---@return string? key Glyph key if hit.
  function self:glyphAt(x, y)
    local grid = self.gridLayout
    if not grid then
      return nil
    end
    x, y = x - grid.x, y - grid.y
    if x < 0 or y < 0 or x >= grid.width or y >= grid.height then
      return nil
    end
    return self.filtered[self.currentScrollRow * grid.columns + y // self.gridLayoutCellSize * grid.columns + x // self.gridLayoutCellSize + 1]
  end

  ---Check whether coordinates fall inside the scrollbar track.
  ---@param grid table Grid layout metrics.
  ---@param x number Horizontal coordinate.
  ---@param y number Vertical coordinate.
  ---@return boolean hit True if hit.
  local function trackAt(grid, x, y)
    return x >= grid.trackX - SCROLL_GAP
      and x < grid.trackX + SCROLL_TRACK_WIDTH
      and y >= grid.trackY
      and y < grid.trackY + grid.trackHeight
  end

  ---Clear hover state when the pointer moves outside the glyph viewport.
  ---@return boolean changed True when any hover state changed.
  function self:clearHover()
    local changed = self.hoverGlyph ~= nil or self.scrollbarHot or self.sizePillHot
    self.hoverGlyph = nil
    self.scrollbarHot = false
    self.sizePillHot = false
    if changed and options.changed then
      options.changed()
    end
    return changed
  end

  ---Handle mouse down event for glyph selection, footer tile-size pill, or scrollbar interaction.
  ---@param ev table Mouse event.
  function self:handleMouseDown(ev)
    if pointInRect(self.sizePillRect, ev.x, ev.y) then
      local leftBtn = MouseButton and MouseButton.LEFT or 1
      local rightBtn = MouseButton and MouseButton.RIGHT or 2
      if ev.button == leftBtn or ev.button == rightBtn then
        local delta = ev.button == rightBtn and -1 or 1
        local nextSize = M.nextGridCellSize(self.gridLayoutCellSize, delta)
        if options.onGridSizeChange then
          options.onGridSizeChange(nextSize)
        else
          self:setGridCellSize(nextSize)
          options.changed()
        end
      end
      return
    end
    local grid = self.gridLayout
    if not grid then
      return
    end
    if trackAt(grid, ev.x, ev.y) then
      local thumbY, thumbHeight = self:scrollMetrics()
      local leftBtn = MouseButton and MouseButton.LEFT or 1
      if self:maxScrollRow() == 0 or ev.button ~= leftBtn then
        return
      end
      if ev.y >= thumbY and ev.y < thumbY + thumbHeight then
        self.scrollbarDrag = ev.y - thumbY
      else
        self:setScrollRow(self.currentScrollRow + (ev.y < thumbY and -grid.rows or grid.rows))
      end
      return
    end
    local key = self:glyphAt(ev.x, ev.y)
    if key then
      if type(key) == "table" then
        options.select(key.glyph, ev.button, key.flags, key.fg, key.bg)
      else
        options.select(key, ev.button, nil, nil, nil)
      end
    end
  end

  ---Handle mouse movement across the glyph viewport, scrollbar, and footer controls.
  ---@param ev table Mouse event.
  function self:handleMouseMove(ev)
    local grid = self.gridLayout
    if not grid then
      return
    end
    local pillHot = pointInRect(self.sizePillRect, ev.x, ev.y)
    if self.sizePillHot ~= pillHot then
      self.sizePillHot = pillHot
      if pillHot and options.tooltip then
        options.tooltip(
          string.format("Glyph tile size: %dpx (click to cycle)", self.gridLayoutCellSize)
        )
      end
      options.changed()
    end
    local key = pillHot and nil or self:glyphAt(ev.x, ev.y)
    if not key and self.usedDetail and not self.errorTipShown and options.tooltip then
      options.tooltip(self.usedDetail)
      self.errorTipShown = true
    end
    if key ~= self.hoverGlyph then
      self.hoverGlyph = key
      options.changed()
      local item = key
      key = type(item) == "table" and item.glyph or item
      local source = self.index and self.index.glyphs[key]
      if type(item) == "table" and item.count ~= nil and options.tooltip then
        options.tooltip(formatHoverLabel(item, source, true))
      elseif source and source.meta.renderFallback and options.tooltip then
        options.tooltip(formatHoverLabel(item, source, true))
      end
      options.changed()
    end
    local hot = trackAt(grid, ev.x, ev.y)
    if self.scrollbarHot ~= hot then
      self.scrollbarHot = hot
      options.changed()
    end
    if self.scrollbarDrag ~= nil then
      self:scrollToThumb(ev.y - self.scrollbarDrag)
    end
  end

  ---Check whether the user is actively dragging the scrollbar thumb.
  ---@return boolean dragging True when a scrollbar thumb drag is in progress.
  function self:isDraggingScrollbar()
    return self.scrollbarDrag ~= nil
  end

  ---Handle mouse release to terminate scrollbar thumb drag.
  function self:handleMouseUp()
    if self.scrollbarDrag ~= nil then
      self.scrollbarDrag = nil
      options.changed()
    end
  end

  ---Scroll the grid vertically on mouse wheel motion.
  ---@param ev table Mouse wheel event.
  function self:handleWheel(ev)
    if ev.deltaY ~= 0 then
      self:setScrollRow(self.currentScrollRow + (ev.deltaY > 0 and 1 or -1))
    end
  end

  ---Compute grid column, row, scrollbar, and footer layout for given viewport dimensions.
  ---@param width number Viewport pixel width.
  ---@param height number Viewport pixel height.
  ---@param originX? number Optional viewport left offset; defaults to 0.
  ---@param originY? number Optional viewport top offset; defaults to 0.
  function self:layoutGrid(width, height, originX, originY)
    originX = originX or 0
    originY = originY or 0
    local old = self.gridLayout
    local cell = self.gridLayoutCellSize
    local available =
      math.max(cell, width - 2 * GRID_PADDING - SCROLL_TRACK_WIDTH - SCROLL_GAP - SCROLL_GUTTER)
    local columns = math.max(1, available // cell)
    local footerHeight = math.min(FOOTER_HEIGHT, math.max(0, height - cell - GRID_PADDING - 4))
    local gridAreaHeight = math.max(cell + GRID_PADDING, height - footerHeight)
    local rows = math.max(1, (gridAreaHeight - GRID_PADDING - GRID_BOTTOM_MARGIN) // cell)
    self.gridLayout = {
      columns = columns,
      rows = rows,
      canvasWidth = width,
      canvasHeight = height,
      viewportX = originX,
      viewportY = originY,
      x = originX + GRID_PADDING + (available - columns * cell) // 2,
      y = originY + GRID_PADDING,
      width = columns * cell,
      height = rows * cell,
      trackX = originX + width - GRID_PADDING - SCROLL_GUTTER - SCROLL_TRACK_WIDTH,
      trackY = originY + GRID_PADDING,
      trackHeight = math.max(1, gridAreaHeight - GRID_PADDING - GRID_BOTTOM_MARGIN),
      footerY = originY + gridAreaHeight,
      footerHeight = footerHeight,
    }
    if old and old.columns ~= columns then
      -- Keep the same part of the font in view when columns wrap.
      self.currentScrollRow = self.currentScrollRow * old.columns // columns
    end
    self.currentScrollRow = math.min(self.currentScrollRow, self:maxScrollRow())
    if old and (old.columns ~= columns or old.rows ~= rows) then
      self.scrollbarDrag = nil
    end
  end

  ---Compute maximum vertical scroll row offset.
  ---@return integer maxRow Maximum allowed scroll row.
  function self:maxScrollRow()
    local grid = self.gridLayout
    return math.max(
      0,
      math.ceil(#self.filtered / (grid and grid.columns or GRID_DEFAULT_COLUMNS))
        - (grid and grid.rows or GRID_DEFAULT_ROWS)
    )
  end

  ---Clamp and apply new vertical scroll row position.
  ---@param row number Requested row offset.
  function self:setScrollRow(row)
    self.currentScrollRow = math.max(0, math.min(self:maxScrollRow(), math.floor(row)))
    options.changed()
  end

  ---Calculate vertical geometry and travel distance for the scrollbar thumb.
  ---@return integer thumbY Vertical start coordinate of the thumb.
  ---@return integer thumbHeight Height of thumb in pixels.
  ---@return integer travel Total allowable travel distance.
  ---@return integer maxRow Maximum row offset.
  function self:scrollMetrics()
    local grid = self.gridLayout
    local maxRow = self:maxScrollRow()
    local thumbHeight = math.min(
      grid.trackHeight,
      math.max(
        18,
        math.floor(
          grid.trackHeight
            * grid.rows
            / math.max(grid.rows, math.ceil(#self.filtered / grid.columns))
        ) + 2
      )
    )
    local travel = grid.trackHeight - thumbHeight
    local thumbY = grid.trackY
    if maxRow > 0 and travel > 0 then
      thumbY = thumbY + math.floor(self.currentScrollRow / maxRow * travel + 0.5)
    end
    return thumbY, thumbHeight, travel, maxRow
  end

  ---Scroll the grid according to a pixel coordinate on the scrollbar track.
  ---@param y number Target vertical pixel position.
  function self:scrollToThumb(y)
    local _, _, travel, maxRow = self:scrollMetrics()
    if maxRow == 0 or travel <= 0 then
      return
    end
    local position = math.max(0, math.min(travel, y - self.gridLayout.trackY))
    self:setScrollRow(position / travel * maxRow + 0.5)
  end

  ---Render and cache a colorized, transformed glyph preview image for a swatch.
  ---@param slot string Cache slot identifier ("primary" or "secondary").
  ---@param glyphKey string? Glyph key.
  ---@param fg string Foreground RGBA hex string.
  ---@param bg string Background RGBA hex string.
  ---@param flags integer Native tile transform flags.
  ---@return Image? image Rendered preview image or nil.
  local function swatchImage(slot, glyphKey, fg, bg, flags)
    if not (self.index and glyphKey and glyphKey ~= "") then
      return nil
    end
    local source = self.index.glyphs[glyphKey]
    if not source then
      return nil
    end
    local cacheKey = table.concat({ glyphKey, fg or "", bg or "", tostring(flags or 0) }, "\0")
    local cached = self.swatchCache[slot]
    if cached and cached.key == cacheKey then
      return cached.image
    end
    local image
    if Profile.renderVariantImage then
      image = Profile.renderVariantImage(self.index.profile, source.tile.image, fg, bg, flags)
    else
      local mask = source.tile.image
      local transformed = (flags and flags ~= 0) and Transforms.renderMask(mask, flags) or mask
      image = Profile.colorize(transformed, fg, bg)
    end
    self.swatchCache[slot] = { key = cacheKey, image = image }
    return image
  end

  ---Paint one framed live stamp swatch inside the embedded footer.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@param x integer Swatch left edge.
  ---@param y integer Swatch top edge.
  ---@param image Image? Rendered glyph image.
  ---@param borderColor Color|table Frame outline color.
  ---@param emptyColor Color|table Fill color when no image is available.
  local function paintSwatch(gc, x, y, image, borderColor, emptyColor)
    gc.color = borderColor
    gc:fillRect(Rectangle(x, y, SWATCH_SIZE, SWATCH_SIZE))
    local inner = SWATCH_SIZE - 2
    gc.color = emptyColor
    gc:fillRect(Rectangle(x + 1, y + 1, inner, inner))
    if image then
      local scale = math.min(inner / image.width, inner / image.height)
      local w = math.max(1, math.floor(image.width * scale))
      local h = math.max(1, math.floor(image.height * scale))
      gc:drawImage(
        image,
        Rectangle(0, 0, image.width, image.height),
        Rectangle(x + 1 + (inner - w) // 2, y + 1 + (inner - h) // 2, w, h)
      )
    end
  end

  ---Paint the embedded bottom status bar inside the sunken glyph frame.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@param bounds table Viewport bounds `{ x, y, width, height }`.
  ---@param drawing table Drawing session snapshot.
  local function paintFooter(gc, bounds, drawing)
    local grid = self.gridLayout
    local footerHeight = grid and grid.footerHeight or 0
    if footerHeight < 12 then
      self.sizePillRect = nil
      return
    end
    local colors = gc.theme.color
    local innerX = bounds.x + 3
    local innerW = math.max(0, bounds.width - 6)
    local fy = grid.footerY
    local fh = math.max(0, bounds.y + bounds.height - fy - 3)
    if innerW <= 0 or fh <= 0 then
      self.sizePillRect = nil
      return
    end

    -- Top hairline divider + native window_face fill for guaranteed text contrast in dark & light themes.
    gc.color = Theme.disabledIconColor(colors)
    gc:fillRect(Rectangle(innerX, fy, innerW, 1))
    gc.color = colors.window_face
    gc:fillRect(Rectangle(innerX, fy + 1, innerW, math.max(0, fh - 1)))

    -- Right-anchored clickable tile-size pill (e.g. "20px").
    local pillLabel = tostring(self.gridLayoutCellSize) .. "px"
    local measuredPill = gc:measureText(pillLabel)
    local pillW = measuredPill.width + 8
    local pillH = math.min(12, math.max(10, fh - 2))
    local pillX = innerX + innerW - pillW - 2
    local pillY = fy + 1 + math.max(0, (fh - 1 - pillH) // 2)
    self.sizePillRect = { x = pillX, y = pillY, width = pillW, height = pillH }

    gc.color = self.sizePillHot and colors.selected or Theme.disabledIconColor(colors)
    gc:fillRect(Rectangle(pillX, pillY, pillW, pillH))
    gc.color = colors.window_face
    gc:fillRect(Rectangle(pillX + 1, pillY + 1, math.max(0, pillW - 2), math.max(0, pillH - 2)))
    gc.color = self.sizePillHot and (colors.button_hot_text or colors.text) or colors.text
    -- Shift +1px downward to optically center cap-height on the shared footer baseline.
    local pillTextY = pillY + math.max(0, (pillH - (measuredPill.height or 8)) // 2) + 1
    Theme.drawCenteredText(gc, self.sizePillRect, pillLabel, pillTextY)

    -- Left-anchored live Primary & Secondary stamp swatches when profile is available.
    local contentX = innerX + 3
    local showSwatches = self.index ~= nil
      and not drawing.missingPrimary
      and not drawing.invalidSaved
    if showSwatches then
      local swatchY = fy + 1 + math.max(0, (fh - 1 - SWATCH_SIZE) // 2)
      local primaryImg = not drawing.primaryEmpty
          and swatchImage("primary", drawing.glyph, drawing.fg, drawing.bg, drawing.flags)
        or nil
      local secondaryImg = swatchImage(
        "secondary",
        drawing.bgGlyph,
        drawing.secondaryFg or drawing.fg,
        drawing.secondaryBg or drawing.bg,
        drawing.bgFlags or 0
      )
      paintSwatch(gc, contentX, swatchY, primaryImg, colors.selected, colors.editor_face)
      paintSwatch(
        gc,
        contentX + SWATCH_SIZE + 2,
        swatchY,
        secondaryImg,
        Theme.disabledIconColor(colors),
        colors.editor_face
      )
      contentX = contentX + SWATCH_SIZE * 2 + 6
    end

    -- Middle status text: warning, hovered glyph name, or active primary glyph name + orientation badge.
    local label
    if self.usedStatus then
      label = self.usedStatus
    elseif drawing.missingPrimary then
      label = "Select a primary stamp"
    elseif drawing.missingSecondary then
      label = "Right-click a glyph for secondary"
    elseif drawing.invalidSaved then
      label = "Select a glyph to restore stamps"
    elseif self.hoverGlyph then
      label = formatHoverLabel(self.hoverGlyph, nil, false)
    else
      local name = self:glyphInfo(drawing)
      local badge = orientationBadge(drawing.flags)
      label = badge ~= "" and (name .. " · " .. badge) or name
    end

    local maxLabelW = pillX - contentX - 4
    if maxLabelW > 0 then
      local fitted = Theme.fitText(gc, label, maxLabelW)
      if fitted ~= "" then
        local textSize = gc:measureText(fitted)
        local textY = fy + 1 + math.max(0, (fh - 1 - (textSize.height or 8)) // 2) + 1
        gc.color = (drawing.missingPrimary or drawing.missingSecondary or drawing.invalidSaved)
            and colors.selected
          or colors.text
        gc:fillText(fitted, contentX, textY)
      end
    end
  end

  ---Paint the visible grid of glyph cells, active selections, scrollbar, and embedded footer.
  ---@param ev table Canvas paint event with graphics context.
  ---@param drawing table Drawing session snapshot containing selected glyphs and colors.
  ---@param bounds? table Optional sub-rectangle `{ x, y, width, height }` within the canvas.
  function self:paint(ev, drawing, bounds)
    local gc = ev.context
    local rect = bounds or { x = 0, y = 0, width = gc.width, height = gc.height }
    self:layoutGrid(rect.width, rect.height, rect.x, rect.y)
    local grid = self.gridLayout
    Theme.previewSurface(gc, rect, GRID_PADDING)
    if (self.used or self.recent) and #self.filtered == 0 then
      local message
      if self.used then
        message = self.usedStatus
          or (#self.used.entries == 0 and "No used glyphs" or "No matching glyphs")
      else
        local hasSupportedRecent = false
        if self.index then
          for _, entry in ipairs(self.recent) do
            local source = self.index.glyphs[entry.glyph]
            if source and not source.meta.renderFallback then
              hasSupportedRecent = true
              break
            end
          end
        end
        message = self.recentStatus
          or (hasSupportedRecent and "No matching glyphs" or "No recently used glyphs")
      end
      if gc:measureText(message).width > rect.width - 12 then
        while #message > 0 and gc:measureText(message .. "...").width > rect.width - 12 do
          message = message:sub(1, -2)
        end
        message = message .. "..."
      end
      gc.color = gc.theme.color.text
      Theme.drawCenteredText(
        gc,
        { x = rect.x, y = rect.y, width = rect.width, height = grid.height },
        message
      )
    end
    local cell = self.gridLayoutCellSize
    local visible = {}
    for n = 0, (self.index and grid.columns * grid.rows or 0) - 1 do
      local item = self.filtered[self.currentScrollRow * grid.columns + n + 1]
      if not item then
        break
      end
      local key = type(item) == "table" and item.glyph or item
      local itemFlags = type(item) == "table" and item.flags or nil
      local itemFg = type(item) == "table" and item.fg or nil
      local itemBg = type(item) == "table" and item.bg or nil
      local flags = itemFlags ~= nil and itemFlags or drawing.flags
      local fg = itemFg ~= nil and itemFg or drawing.fg
      local bg = itemBg ~= nil and itemBg or drawing.bg
      local previewId = key .. "\0" .. flags .. "\0" .. fg .. "\0" .. bg
      local x, y = grid.x + n % grid.columns * cell + 1, grid.y + n // grid.columns * cell + 1
      local source = self.index.glyphs[key]
      if source then
        visible[previewId] = true
        local image = self.previews[previewId]
        if not image then
          if Profile.renderVariantImage then
            image = Profile.renderVariantImage(self.index.profile, source.tile.image, fg, bg, flags)
          else
            local mask = source.tile.image
            local transformed = flags ~= 0 and Transforms.renderMask(mask, flags) or mask
            image = Profile.colorize(transformed, fg, bg)
          end
          self.previews[previewId] = image
        end
        local previewSize = math.max(1, cell - 4)
        local scale = math.min(previewSize / image.width, previewSize / image.height)
        local w, h =
          math.max(1, math.floor(image.width * scale)),
          math.max(1, math.floor(image.height * scale))
        local previewX = x + (cell - 2 - w) // 2
        local previewY = y + (cell - 2 - h) // 2
        gc:drawImage(
          image,
          Rectangle(0, 0, image.width, image.height),
          Rectangle(previewX, previewY, w, h)
        )
        local primary = not drawing.primaryEmpty
          and key == drawing.glyph
          and (itemFlags == nil or itemFlags == drawing.flags)
          and (itemFg == nil or U.colorsEqual(itemFg, drawing.fg))
          and (itemBg == nil or U.colorsEqual(itemBg, drawing.bg))
        local secondary = key == drawing.bgGlyph
          and (itemFlags == nil or itemFlags == drawing.bgFlags)
          and (itemFg == nil or U.colorsEqual(itemFg, drawing.secondaryFg or drawing.fg))
          and (itemBg == nil or U.colorsEqual(itemBg, drawing.secondaryBg or drawing.bg))
        Theme.glyphSelection(gc, x, y, cell, primary, secondary)
      end
    end
    for previewId in pairs(self.previews) do
      if not visible[previewId] then
        self.previews[previewId] = nil
      end
    end
    if self.index and self:maxScrollRow() > 0 then
      local thumbY, thumbHeight = self:scrollMetrics()
      local suffix = (self.scrollbarHot or self.scrollbarDrag ~= nil) and "_hot" or ""
      gc.color = gc.theme.color.editor_face
      gc:fillRect(
        Rectangle(grid.trackX + SCROLL_TRACK_WIDTH, grid.trackY, SCROLL_GUTTER, grid.trackHeight)
      )
      gc:drawThemeRect(
        "mini_scrollbar_bg" .. suffix,
        Rectangle(grid.trackX, grid.trackY, SCROLL_TRACK_WIDTH, grid.trackHeight)
      )
      gc:drawThemeRect(
        "mini_scrollbar_thumb" .. suffix,
        Rectangle(grid.trackX, thumbY, SCROLL_WIDTH, thumbHeight)
      )
    end
    paintFooter(gc, rect, drawing)
  end

  ---Format character name and pagination range for the info strip.
  ---@param drawing table Drawing session snapshot.
  ---@return string name Descriptive character or stamp name.
  ---@return string range Formatted pagination count string.
  function self:glyphInfo(drawing)
    local columns = self.gridLayout and self.gridLayout.columns or GRID_DEFAULT_COLUMNS
    local rows = self.gridLayout and self.gridLayout.rows or GRID_DEFAULT_ROWS
    local first = #self.filtered > 0 and self.currentScrollRow * columns + 1 or 0
    local last = math.min(#self.filtered, (self.currentScrollRow + rows) * columns)
    -- Keep this UI text in the native bitmap font: an en dash selects a
    -- fallback font with different baseline metrics in Aseprite.
    local range = first == 0 and "0 glyphs"
      or string.format("%d-%d of %d glyphs", first, last, #self.filtered)
    if self.used and self.usedStatus then
      return self.usedStatus, range
    end
    if type(self.hoverGlyph) == "table" then
      return formatHoverLabel(self.hoverGlyph, nil, false), range
    end
    if drawing.primaryEmpty then
      return "NO PRIMARY STAMP", range
    end
    local codepoint = utf8.codepoint(drawing.glyph)
    local name = UnicodeNames.name(codepoint) or "UNKNOWN CHARACTER"
    if
      self.index
      and self.index.glyphs[drawing.glyph]
      and self.index.glyphs[drawing.glyph].meta.renderFallback
    then
      name = string.format("%s · Missing in font · shown as space", name)
    end
    return name, range
  end

  ---Handle keyboard navigation shortcuts across grid pages and rows.
  ---@param ev table Key event.
  ---@return boolean handled True if key navigated the browser.
  function self:navigateGlyphs(ev)
    if
      not self.gridLayout
      or ev.altKey
      or ev.ctrlKey
      or ev.metaKey
      or ev.shiftKey
      or ev.spaceKey
    then
      return false
    end
    local row, code = self.currentScrollRow, ev.code
    if code == "ArrowDown" then
      row = row + 1
    elseif code == "ArrowUp" then
      row = row - 1
    elseif code == "PageDown" then
      row = row + self.gridLayout.rows
    elseif code == "PageUp" then
      row = row - self.gridLayout.rows
    elseif code == "Home" then
      row = 0
    elseif code == "End" then
      row = self:maxScrollRow()
    else
      return false
    end
    self:setScrollRow(row)
    ev:stopPropagation()
    return true
  end

  ---Return the current grid cell size in pixels.
  ---@return integer size Grid cell pixel size.
  function self:cellSize()
    return self.gridLayoutCellSize
  end

  ---Return the minimum allowable width for the glyph viewport.
  ---@return integer width Minimum width in pixels.
  function self:minimumWidth()
    return GRID_MIN_WIDTH
  end

  ---Return default viewport width matching standard column presets.
  ---@return integer width Default width in pixels.
  function self:defaultWidth()
    return GRID_DEFAULT_COLUMNS * GRID_CELL_DEFAULT
      + 2 * GRID_PADDING
      + SCROLL_TRACK_WIDTH
      + SCROLL_GAP
      + SCROLL_GUTTER
      + 3
  end

  ---Return minimum allowable height for the glyph viewport including embedded footer.
  ---@return integer height Minimum height in pixels.
  function self:minimumHeight()
    return GRID_MIN_HEIGHT
  end

  ---Return default viewport height fitting GRID_DEFAULT_ROWS rows with no bottom gap.
  ---@return integer height Default height in pixels.
  function self:defaultHeight()
    return GRID_DEFAULT_HEIGHT
  end

  ---Return default target row count for fresh panels.
  ---@return integer rows Default grid row count.
  function self:defaultRows()
    return GRID_DEFAULT_ROWS
  end

  ---Forward layout computation for given dimensions.
  ---@param width number Viewport width.
  ---@param height number Viewport height.
  function self:layout(width, height)
    self:layoutGrid(width, height)
  end

  ---Return a copy of the current grid layout metrics.
  ---@return table? geometry Layout geometry table.
  function self:geometry()
    return self.gridLayout and U.copy(self.gridLayout) or nil
  end

  ---Return names of all available character groups.
  ---@return string[] groups List of group names.
  function self:groups()
    local out = {}
    for i, group in ipairs(self.groupList) do
      out[i] = group.name
    end
    return out
  end

  ---Return list of currently filtered glyph keys.
  ---@return string[] keys Filtered glyph keys.
  function self:keys()
    return U.copy(self.filtered)
  end

  ---Check whether an active font profile is bound.
  ---@return boolean has True if font profile exists.
  function self:hasProfile()
    return self.index ~= nil
  end

  ---Return display name of active font profile.
  ---@return string? name Font display name.
  function self:profileName()
    return self.index and self.index.profile.name
  end

  ---Return current vertical scroll row.
  ---@return integer row Current row offset.
  function self:scrollRow()
    return self.currentScrollRow
  end

  ---Format character information for display.
  ---@param drawing table Drawing session snapshot.
  ---@return string name Character name.
  ---@return string range Pagination range.
  function self:information(drawing)
    return self:glyphInfo(drawing)
  end

  ---Handle key down navigation.
  ---@param ev table Key event.
  ---@return boolean handled True if key was handled.
  function self:handleKeyDown(ev)
    return self:navigateGlyphs(ev)
  end

  ---Clear active profile, cached previews, and transient pointer state.
  function self:clear()
    self:setProfile(nil)
    self:setUsed(nil, nil)
    self:setRecent(nil, nil)
    self.scrollbarDrag, self.scrollbarHot = nil, false
    self.hoverGlyph, self.sizePillHot, self.sizePillRect = nil, false, nil
  end

  return self
end

return M
