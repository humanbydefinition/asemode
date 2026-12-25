local Parser = require("src.fonts.parser")
local Metrics = require("src.core.metrics")
local Render = require("src.fonts.render")
local Loader = require("src.fonts.loader")
local Tileset = require("src.fonts.tileset")
local Theme = require("src.ui.theme")
local M = {}

M.WIDTH = 326
M.HEIGHT = 120
M.MIN_WIDTH = 300
M.MIN_HEIGHT = 112

local LIST_MIN_WIDTH = 144
local LIST_MAX_WIDTH = 210
local LIST_RATIO = 0.45
local PANE_GAP = 6
local LIST_INSET = 3
local LIST_PAD = 5
local ROW_HEIGHT = 18
local DEFAULT_VISIBLE_ROWS = math.max(1, math.floor((M.HEIGHT - 2 * LIST_PAD) / ROW_HEIGHT))
local SCROLL_TRACK_WIDTH = 9
local SCROLL_WIDTH = 8
local SCROLL_THUMB_BOTTOM_INSET = 1
local SCROLL_GAP = 3
local SPECIMEN_HEIGHT = 82
local SPECIMEN_META_RESERVE = 62
local SPECIMEN_ROW_GAP = 3
local SPECIMEN_COLS = 8
local SPECIMEN_COL_GAP = 1
local SPECIMEN_REF_CELL = 8
local SPECIMEN_REF_WIDTH = (SPECIMEN_REF_CELL + SPECIMEN_COL_GAP) * SPECIMEN_COLS - SPECIMEN_COL_GAP
local SPECIMEN_REF_HEIGHT = SPECIMEN_REF_CELL * 2 + SPECIMEN_ROW_GAP
local TILESET_REF_WIDTH = SPECIMEN_REF_WIDTH
local TILESET_REF_HEIGHT = SPECIMEN_REF_HEIGHT
local SPECIMEN_SAMPLE = { "AaBb 012", "CcDd @#?" }
local BUTTON_HEIGHT = 18
local BUTTON_GAP = 4
local CACHE_LIMIT = 32

---Compute perceived brightness in [0, 255] for a color.
---@param color Color|table? Color value.
---@return number luma Perceived brightness.
local function luma(color)
  if not color then
    return 0
  end
  return 0.299 * (color.red or 0) + 0.587 * (color.green or 0) + 0.114 * (color.blue or 0)
end

---Choose a high-contrast monochrome specimen ink color for the current editor surface.
---@param colors table Theme colors.
---@return integer r Red byte.
---@return integer g Green byte.
---@return integer b Blue byte.
local function specimenInkRgb(colors)
  local surface = colors and (colors.editor_face or colors.window_face)
  if surface and luma(surface) > 150 then
    return 24, 24, 28
  end
  return 255, 255, 255
end

---Blend two RGB colors into a Color object or table.
---@param a Color|table First color.
---@param b Color|table Second color.
---@param t number Blend factor in [0, 1].
---@return Color|table blended Blended color.
local function blend(a, b, t)
  local r = math.floor((a.red or 0) + ((b.red or 0) - (a.red or 0)) * t + 0.5)
  local g = math.floor((a.green or 0) + ((b.green or 0) - (a.green or 0)) * t + 0.5)
  local bl = math.floor((a.blue or 0) + ((b.blue or 0) - (a.blue or 0)) * t + 0.5)
  local al = math.floor((a.alpha or 255) + ((b.alpha or 255) - (a.alpha or 255)) * t + 0.5)
  if type(Color) == "function" or type(Color) == "table" then
    local ok, value = pcall(Color, { r = r, g = g, b = bl, a = al })
    if ok and value then
      return value
    end
  end
  return { red = r, green = g, blue = bl, alpha = al }
end

---Return a clean display title without redundant parenthesized type suffixes.
---@param entry table Catalog entry.
---@return string title Clean display name.
local function cleanDisplayName(entry)
  local raw = entry.name or entry.label or entry.id or ""
  local cleaned =
    raw:gsub("%s*%(Tileset%s*·%s*User%)$", ""):gsub("%s*%(Tileset%)$", ""):gsub("%s*%(User%)$", "")
  return cleaned ~= "" and cleaned or raw
end

---Paint a crisp 1px-bordered pill badge matching Asemode's footer size pill style.
---@param gc GraphicsContext Canvas graphics context.
---@param x integer Pill left edge.
---@param y integer Pill top edge.
---@param width integer Pill width.
---@param height integer Pill height.
---@param label string Badge text.
---@param borderColor Color|table Border color.
---@param fillColor Color|table Interior fill color.
---@param textColor Color|table Label text color.
local function paintBadgePill(gc, x, y, width, height, label, borderColor, fillColor, textColor)
  gc.color = borderColor
  gc:fillRect(Rectangle(x, y, width, height))
  gc.color = fillColor
  gc:fillRect(Rectangle(x + 1, y + 1, math.max(0, width - 2), math.max(0, height - 2)))
  gc.color = textColor
  local measured = gc:measureText(label)
  local textY = y + math.max(0, (height - (measured.height or 8)) // 2) + 1
  Theme.drawCenteredText(gc, { x = x, y = y, width = width, height = height }, label, textY)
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

---Determine the concise badge text for a catalog entry.
---@param entry table Catalog entry.
---@return string badge Short uppercase tag.
local function entryBadge(entry)
  if entry.assetKind == "tileset" then
    if entry.tileWidth and entry.tileHeight then
      return string.format("%dx%d", entry.tileWidth, entry.tileHeight)
    end
    return entry.defaultColorMode == "native" and "RGBA" or "TILE"
  end
  if entry.outlineKind == "cff" then
    return "OTF"
  end
  local file = type(entry.file) == "string" and entry.file:lower() or ""
  if file:match("%.otf$") then
    return "OTF"
  end
  return "TTF"
end

---Render a compact specimen image for an SFNT font byte buffer.
---@param bytes string Raw TTF/OTF bytes.
---@param inkR integer Specimen ink red.
---@param inkG integer Specimen ink green.
---@param inkB integer Specimen ink blue.
---@return Image? image Rendered specimen image.
---@return integer? glyphCount Total mapped glyphs in font.
---@return table? cellDimensions Default cell dimensions `{ width, height }` at 8px.
function M.renderSfntSpecimen(bytes, inkR, inkG, inkB)
  if type(Image) ~= "function" and type(Image) ~= "table" then
    return nil, nil
  end
  local ok, font = pcall(Parser.parse, bytes)
  if not ok or not font then
    return nil, nil
  end
  local glyphCount = 0
  for _ in pairs(font.mapping or {}) do
    glyphCount = glyphCount + 1
  end
  local rows, supported, maxCols = {}, {}, 0
  for _, line in ipairs(SPECIMEN_SAMPLE) do
    local row = {}
    for _, cp in utf8.codes(line) do
      local key = utf8.char(cp)
      row[#row + 1] = key
      if font.mapping[cp] then
        supported[#supported + 1] = key
      end
    end
    rows[#rows + 1] = row
    maxCols = math.max(maxCols, #row)
  end
  if #supported < 3 then
    -- Symbol or non-ASCII font: fall back to first 16 mapped visible glyphs.
    rows, supported, maxCols = { {}, {} }, {}, 0
    local cps = {}
    for cp in pairs(font.mapping or {}) do
      if cp > 32 then
        cps[#cps + 1] = cp
      end
    end
    table.sort(cps)
    for i = 1, math.min(16, #cps) do
      local key = utf8.char(cps[i])
      local rowIndex = i <= 8 and 1 or 2
      rows[rowIndex][#rows[rowIndex] + 1] = key
      supported[#supported + 1] = key
      maxCols = math.max(maxCols, #rows[rowIndex])
    end
  end
  local keys = table.concat(supported)
  if keys == "" or maxCols == 0 then
    return nil, glyphCount
  end
  local glyphs = font:characters(keys)
  local profile = Metrics.measure(font, glyphs, { pixelSize = 8 })
  local masks = {}
  local pc = app and app.pixelColor
  for _, glyph in ipairs(glyphs) do
    local mask = Render.mask(glyph, profile)
    if mask and pc and (inkR ~= 255 or inkG ~= 255 or inkB ~= 255) then
      for pixel in mask:pixels() do
        local a = pc.rgbaA(pixel())
        if a > 0 then
          pixel(pc.rgba(inkR, inkG, inkB, a))
        end
      end
    end
    masks[glyph.glyphKey] = mask
  end
  local rowCount = #rows[2] > 0 and 2 or 1
  local imgW = math.max(1, (profile.cellWidth + SPECIMEN_COL_GAP) * maxCols - SPECIMEN_COL_GAP)
  local imgH = math.max(1, profile.cellHeight * rowCount + SPECIMEN_ROW_GAP * (rowCount - 1))
  local image = Image(imgW, imgH, ColorMode.RGB)
  for rowIndex = 1, rowCount do
    for colIndex, key in ipairs(rows[rowIndex]) do
      local mask = masks[key]
      if mask then
        image:drawImage(
          mask,
          Point(
            (colIndex - 1) * (profile.cellWidth + SPECIMEN_COL_GAP),
            (rowIndex - 1) * (profile.cellHeight + SPECIMEN_ROW_GAP)
          )
        )
      end
    end
  end
  return image, glyphCount, { width = profile.cellWidth, height = profile.cellHeight }
end

---Render a compact specimen image for a decoded tileset payload.
---@param data table Tileset payload `{ tileWidth, tileHeight, characters, tilePixels }`.
---@param colorMode string `"remap"` or `"native"`.
---@param inkR integer Remap ink red.
---@param inkG integer Remap ink green.
---@param inkB integer Remap ink blue.
---@return Image? image Rendered specimen image.
function M.renderTilesetSpecimen(data, colorMode, inkR, inkG, inkB)
  if type(Image) ~= "function" and type(Image) ~= "table" then
    return nil
  end
  if not (data and data.tileWidth and data.tileHeight and data.characters) then
    return nil
  end
  local tilePixels = data.tilePixels
  if not tilePixels and data.rleBytes and data.byteLength then
    tilePixels = Tileset.decodeRle(data.rleBytes, data.byteLength)
  end
  if type(tilePixels) ~= "string" then
    return nil
  end
  local tw, th = data.tileWidth, data.tileHeight
  local tileBytes = tw * th * 4
  local count = #data.characters
  if count == 0 or #tilePixels < tileBytes then
    return nil
  end
  local byChar = {}
  for i, ch in ipairs(data.characters) do
    byChar[ch] = i
  end
  local indices, seen = {}, {}
  local maskMode = data.defaultMaskMode or "textmode"
  local function isVisible(i)
    if not i or i < 1 or i > count then
      return false
    end
    local base = (i - 1) * tileBytes
    if base + tileBytes > #tilePixels then
      return false
    end
    for p = base + 1, base + tileBytes, 4 do
      local r, g, b, a = tilePixels:byte(p, p + 3)
      if
        a > 0
        and (
          colorMode == "native"
          or maskMode == "alpha"
          or (0.299 * r + 0.587 * g + 0.114 * b) > 127.5
        )
      then
        return true
      end
    end
    return false
  end
  local supported = 0
  for _, line in ipairs(SPECIMEN_SAMPLE) do
    for _, cp in utf8.codes(line) do
      local ch = utf8.char(cp)
      local i = ch ~= " " and byChar[ch] or nil
      if isVisible(i) then
        supported = supported + 1
        indices[#indices + 1] = i - 1
      else
        indices[#indices + 1] = false
      end
    end
  end
  if supported < 3 then
    indices = {}
    for i = 1, count do
      if #indices >= 16 then
        break
      end
      if not seen[i] and isVisible(i) then
        seen[i] = true
        indices[#indices + 1] = i - 1
      end
    end
    if #indices == 0 then
      return nil
    end
  end
  local cols = math.min(SPECIMEN_COLS, #indices)
  local rows = #indices > SPECIMEN_COLS and 2 or 1
  local img = Image(
    cols * tw + (cols - 1) * SPECIMEN_COL_GAP,
    rows * th + (rows - 1) * SPECIMEN_ROW_GAP,
    ColorMode.RGB
  )
  local pc = app and app.pixelColor
  for n, sheetIndex in ipairs(indices) do
    local col = (n - 1) % 8
    local row = (n - 1) // 8
    local tileImg = sheetIndex ~= false
      and Tileset.renderTileImage(tilePixels, sheetIndex, tw, th, tw, th, colorMode, maskMode)
    if tileImg and pc then
      if colorMode ~= "native" and (inkR ~= 255 or inkG ~= 255 or inkB ~= 255) then
        for pixel in tileImg:pixels() do
          local a = pc.rgbaA(pixel())
          if a > 0 then
            pixel(pc.rgba(inkR, inkG, inkB, a))
          end
        end
      end
      img:drawImage(tileImg, Point(col * (tw + SPECIMEN_COL_GAP), row * (th + SPECIMEN_ROW_GAP)))
    end
  end
  return img
end

---Compute uniform display scale and dimensions for a specimen image inside the preview well.
---Clamps narrow/short specimens to at least an 8x8 8-column reference footprint so
---6x8 and 8x8 assets always render at the same integer pixel scale at any dialog size.
---@param assetKind string? `"tileset"` or `"sfnt"`.
---@param specimenW number Unscaled specimen image width.
---@param specimenH number Unscaled specimen image height.
---@param availW number Available preview width.
---@param availH number Available preview height.
---@return number scale Display scale factor.
---@return integer width Scaled pixel width.
---@return integer height Scaled pixel height.
function M.specimenScale(assetKind, specimenW, specimenH, availW, availH)
  local refW = assetKind == "tileset" and TILESET_REF_WIDTH or SPECIMEN_REF_WIDTH
  local refH = assetKind == "tileset" and TILESET_REF_HEIGHT or SPECIMEN_REF_HEIGHT
  local scale =
    Theme.fitScale(3, availW, availH, math.max(specimenW, refW), math.max(specimenH, refH))
  return scale,
    math.max(1, math.floor(specimenW * scale)),
    math.max(1, math.floor(specimenH * scale))
end

---Paint a subtle checkerboard pattern inside a rectangle for RGBA tileset previews.
---@param gc GraphicsContext Canvas graphics context.
---@param rect table Interior bounds `{ x, y, width, height }`.
---@param colors table Theme colors.
local function paintCheckerboard(gc, rect, colors)
  local base = colors.editor_face or colors.window_face
  local alt = blend(base, colors.text or colors.button_normal_text, 0.08)
  local step = 6
  local xEnd = rect.x + rect.width
  local yEnd = rect.y + rect.height
  gc.color = alt
  for y = rect.y, yEnd - 1, step do
    local rowParity = ((y - rect.y) // step) % 2
    for x = rect.x, xEnd - 1, step do
      if (((x - rect.x) // step) + rowParity) % 2 == 1 then
        gc:fillRect(Rectangle(x, y, math.min(step, xEnd - x), math.min(step, yEnd - y)))
      end
    end
  end
end

---Create a stateful Studio Browser canvas controller for fonts and tilesets.
---@param options table `{ library, geometry, onSelect, onOpenLink, onActivate, tooltip }`.
---@return table browser FontBrowser instance.
function M.new(options)
  options = options or {}
  local library = options.library
  local self = {
    entries = {},
    filtered = {},
    filter = "all",
    search = "",
    selectedKey = nil,
    selectedEntry = nil,
    tilesetColorMode = "remap",
    scroll = 0,
    hoverIndex = nil,
    hoverButton = nil,
    pressedButton = nil,
    scrollbarHot = false,
    draggingScrollbar = false,
    dragGrabY = 0,
    lastClickKey = nil,
    lastClickTime = 0,
    specimenCache = {},
    specimenOrder = {},
    glyphCounts = {},
    cellDimensions = {},
    layout = nil,
  }

  local function entryKey(entry)
    return entry and (entry.kind .. ":" .. entry.id) or nil
  end

  ---Store a rendered specimen in the bounded cache.
  ---@param cacheKey string Cache key.
  ---@param value any Cached image or `false` sentinel.
  local function cacheSet(cacheKey, value)
    if self.specimenCache[cacheKey] == nil then
      self.specimenOrder[#self.specimenOrder + 1] = cacheKey
      if #self.specimenOrder > CACHE_LIMIT then
        local oldest = table.remove(self.specimenOrder, 1)
        self.specimenCache[oldest] = nil
      end
    end
    self.specimenCache[cacheKey] = value
  end

  ---Compute filtered entry list and keep selection valid.
  local function rebuildFilter()
    local q = self.search:lower():gsub("^%s+", ""):gsub("%s+$", "")
    local filtered = {}
    for _, entry in ipairs(self.entries) do
      local kindOk = self.filter == "all"
        or (self.filter == "tileset" and entry.assetKind == "tileset")
        or (self.filter == "sfnt" and entry.assetKind ~= "tileset")
      if kindOk then
        local nameLower = (entry.name or entry.label or ""):lower()
        local labelLower = (entry.label or ""):lower()
        local match = q == ""
          or nameLower:find(q, 1, true) ~= nil
          or labelLower:find(q, 1, true) ~= nil
          or (library and (library:author(entry) or ""):lower():find(q, 1, true) ~= nil)
        if match then
          filtered[#filtered + 1] = entry
        end
      end
    end
    self.filtered = filtered
    local found
    if self.selectedKey then
      for _, entry in ipairs(filtered) do
        if entryKey(entry) == self.selectedKey then
          found = entry
          break
        end
      end
    end
    if not found and #filtered > 0 then
      found = filtered[1]
      self.selectedKey = entryKey(found)
    elseif not found then
      self.selectedEntry = nil
      return
    end
    self.selectedEntry = found
  end

  ---Clamp scroll offset to valid range for current layout and filtered list.
  local function clampScroll()
    local visible = self.layout and self.layout.visibleRows or DEFAULT_VISIBLE_ROWS
    local maxScroll = math.max(0, #self.filtered - visible, self.scrollFloor or 0)
    self.scroll = math.max(0, math.min(maxScroll, self.scroll))
  end

  ---Ensure the currently selected item index is scrolled into view.
  local function ensureSelectedVisible()
    local selectedIndex
    for i, entry in ipairs(self.filtered) do
      if entryKey(entry) == self.selectedKey then
        selectedIndex = i
        break
      end
    end
    if not selectedIndex then
      clampScroll()
      return
    end
    local visible = self.layout and self.layout.visibleRows or DEFAULT_VISIBLE_ROWS
    if selectedIndex - 1 < self.scroll then
      self.scroll = selectedIndex - 1
    elseif selectedIndex > self.scroll + visible then
      self.scroll = selectedIndex - visible
    end
    clampScroll()
  end

  ---Clear cached specimens and release image references.
  function self:clearCache()
    self.specimenCache = {}
    self.specimenOrder = {}
    self.glyphCounts = {}
    self.cellDimensions = {}
  end

  ---Load catalog entries and select an optional target entry.
  ---@param entries table[] Catalog entries from `library:catalog()`.
  ---@param preferred? table Optional `{ id, kind }` or full entry to select.
  function self:setEntries(entries, preferred)
    self.scrollFloor = nil
    self.entries = entries or {}
    if preferred then
      self.selectedKey = entryKey(preferred)
    end
    rebuildFilter()
    ensureSelectedVisible()
  end

  ---Set asset type filter (`"all"`, `"sfnt"`, or `"tileset"`).
  ---@param filter string Filter mode.
  function self:setFilter(filter)
    local nextFilter = (filter == "sfnt" or filter == "tileset") and filter or "all"
    if self.filter == nextFilter then
      return
    end
    local prevKey = self.selectedKey
    self.scrollFloor = nil
    self.filter = nextFilter
    self.scroll = 0
    rebuildFilter()
    ensureSelectedVisible()
    if prevKey ~= self.selectedKey and options.onSelect then
      options.onSelect(self.selectedEntry)
    end
  end

  ---Set live search query string.
  ---@param query string Search query.
  function self:setSearch(query)
    local nextQuery = type(query) == "string" and query or ""
    if self.search == nextQuery then
      return
    end
    local prevKey = self.selectedKey
    self.scrollFloor = nil
    self.search = nextQuery
    self.scroll = 0
    rebuildFilter()
    ensureSelectedVisible()
    if prevKey ~= self.selectedKey and options.onSelect then
      options.onSelect(self.selectedEntry)
    end
  end

  ---Set active tileset preview color mode (`"remap"` or `"native"`).
  ---@param mode string Color mode.
  function self:setTilesetColorMode(mode)
    self.tilesetColorMode = mode == "native" and "native" or "remap"
  end

  ---Select a catalog entry by label or entry key (used by sync/tests).
  ---@param labelOrEntry string|table Entry label or entry table.
  ---@return boolean changed True if selection changed.
  function self:select(labelOrEntry)
    local target
    if type(labelOrEntry) == "table" then
      local key = entryKey(labelOrEntry)
      for _, entry in ipairs(self.entries) do
        if entryKey(entry) == key then
          target = entry
          break
        end
      end
    elseif type(labelOrEntry) == "string" then
      for _, entry in ipairs(self.entries) do
        if entry.label == labelOrEntry or entry.name == labelOrEntry then
          target = entry
          break
        end
      end
    end
    if not target then
      return false
    end
    local nextKey = entryKey(target)
    local changed = nextKey ~= self.selectedKey
    self.selectedKey = nextKey
    self.selectedEntry = target
    ensureSelectedVisible()
    if changed and options.onSelect then
      options.onSelect(self.selectedEntry)
    end
    return changed
  end

  ---Return the currently selected catalog entry, if any.
  ---@return table? entry Selected catalog entry.
  function self:selected()
    return self.selectedEntry
  end

  ---Resolve or lazily render the specimen image for an entry.
  ---@param entry table Catalog entry.
  ---@param colors table Theme colors.
  ---@return Image? image Rendered specimen or nil.
  local function resolveSpecimen(entry, colors)
    if not entry then
      return nil
    end
    local inkR, inkG, inkB = specimenInkRgb(colors)
    local mode = entry.assetKind == "tileset" and self.tilesetColorMode or "sfnt"
    local cacheKey = string.format("%s|%s|%d,%d,%d", entryKey(entry), mode, inkR, inkG, inkB)
    local cached = self.specimenCache[cacheKey]
    if cached ~= nil then
      return cached ~= false and cached or nil
    end
    local image
    if entry.assetKind == "tileset" then
      local ok, res = pcall(function()
        if entry.kind == "bundled" then
          return Loader.tilesetResource(entry.id)
        end
        return library and library:resource(entry.id, entry.sha256)
      end)
      if ok and res then
        image = M.renderTilesetSpecimen(res, mode, inkR, inkG, inkB)
        if res.characters then
          self.glyphCounts[entryKey(entry)] = #res.characters
        end
      end
    else
      local ok, res = pcall(function()
        if entry.kind == "bundled" then
          return Loader.resource(entry.id)
        end
        return library and library:resource(entry.id, entry.sha256)
      end)
      if ok and res and res.bytes then
        local count, dims
        image, count, dims = M.renderSfntSpecimen(res.bytes, inkR, inkG, inkB)
        if count then
          self.glyphCounts[entryKey(entry)] = count
        end
        if dims then
          self.cellDimensions[entryKey(entry)] = dims
        end
      end
    end
    cacheSet(cacheKey, image or false)
    return image
  end

  ---Compute split geometry rectangles for the given canvas dimensions.
  ---@param width number Canvas width.
  ---@param height number Canvas height.
  ---@return table layout Layout rectangles and scrollbar metrics.
  function self:computeLayout(width, height)
    local listW = math.max(LIST_MIN_WIDTH, math.min(LIST_MAX_WIDTH, math.floor(width * LIST_RATIO)))
    local listRect = { x = 0, y = 0, width = listW, height = height }
    local inspX = listW + PANE_GAP
    local inspW = math.max(80, width - inspX)
    local specH = math.max(48, math.min(SPECIMEN_HEIGHT, height - SPECIMEN_META_RESERVE))
    local specRect = { x = inspX, y = 0, width = inspW, height = specH }
    local metaRect = {
      x = inspX,
      y = specH + 4,
      width = inspW,
      height = math.max(20, height - specH - 4),
    }

    local innerListH = math.max(ROW_HEIGHT, height - 2 * LIST_PAD)
    local visibleRows = math.max(1, math.floor(innerListH / ROW_HEIGHT))
    local previous = self.layout
    local selectedIndex
    if previous and previous.visibleRows ~= visibleRows then
      for i, entry in ipairs(self.filtered) do
        if entryKey(entry) == self.selectedKey then
          selectedIndex = i
          break
        end
      end
      if
        selectedIndex
        and (selectedIndex <= self.scroll or selectedIndex > self.scroll + previous.visibleRows)
      then
        selectedIndex = nil
      end
    end
    local maxScroll = math.max(0, #self.filtered - visibleRows, self.scrollFloor or 0)
    self.scroll = math.max(0, math.min(maxScroll, self.scroll))
    if selectedIndex then
      self.scroll =
        math.max(0, math.min(maxScroll, math.max(self.scroll, selectedIndex - visibleRows)))
    end
    local needsScroll = #self.filtered > visibleRows
    local rowAreaW = listW - 2 * LIST_PAD - (needsScroll and (SCROLL_TRACK_WIDTH + SCROLL_GAP) or 0)
    local scrollTrack = needsScroll
        and {
          x = listW - LIST_PAD - SCROLL_TRACK_WIDTH,
          y = LIST_PAD,
          width = SCROLL_TRACK_WIDTH,
          height = innerListH,
        }
      or nil
    local scrollThumb, scrollTravel
    if scrollTrack then
      -- Aseprite's mini_scrollbar_thumb 9-slice includes 1px transparent top/left
      -- padding but is opaque on its bottom/right edges; reserve 1px at the bottom
      -- of the track (mirroring SCROLL_TRACK_WIDTH - SCROLL_WIDTH horizontally) so
      -- the black rail frames the thumb symmetrically on all four sides.
      local trackUsableH = math.max(1, scrollTrack.height - SCROLL_THUMB_BOTTOM_INSET)
      local thumbH = math.min(
        trackUsableH,
        math.max(18, math.floor(trackUsableH * (visibleRows / math.max(1, #self.filtered))) + 2)
      )
      local travel = math.max(0, trackUsableH - thumbH)
      local ratio = maxScroll > 0 and (self.scroll / maxScroll) or 0
      local thumbY = scrollTrack.y + math.floor(travel * ratio + 0.5)
      scrollThumb = {
        x = scrollTrack.x,
        y = thumbY,
        width = SCROLL_WIDTH,
        height = thumbH,
      }
      scrollTravel = travel
    end

    -- Compute clickable link buttons at bottom of metadata pane
    local buttons = {}
    local entry = self.selectedEntry
    if entry then
      local btnY = metaRect.y + metaRect.height - BUTTON_HEIGHT
      local items = {}
      if entry.authorUrl then
        items[#items + 1] = { id = "authorUrl", label = "Author website" }
      end
      if entry.sourceUrl then
        items[#items + 1] = {
          id = "sourceUrl",
          label = entry.assetKind == "tileset" and "Tileset source" or "Font source",
        }
      end
      if #items > 0 then
        local totalGap = BUTTON_GAP * (#items - 1)
        local btnW = math.floor((metaRect.width - totalGap) / #items)
        for i, item in ipairs(items) do
          buttons[#buttons + 1] = {
            id = item.id,
            label = item.label,
            x = metaRect.x + (i - 1) * (btnW + BUTTON_GAP),
            y = btnY,
            width = i == #items and (metaRect.width - (i - 1) * (btnW + BUTTON_GAP)) or btnW,
            height = BUTTON_HEIGHT,
          }
        end
      end
    end

    local layout = {
      width = width,
      height = height,
      listRect = listRect,
      specRect = specRect,
      metaRect = metaRect,
      rowX = LIST_PAD,
      rowY = LIST_PAD,
      rowW = math.max(20, rowAreaW),
      visibleRows = visibleRows,
      scrollTrack = scrollTrack,
      scrollThumb = scrollThumb,
      scrollTravel = scrollTravel,
      buttons = buttons,
    }
    self.layout = layout
    return layout
  end

  ---Paint the two-column Studio Browser canvas.
  ---@param gc GraphicsContext Canvas graphics context.
  function self:paint(gc)
    local colors = gc.theme.color
    local w, h = gc.width, gc.height
    clampScroll()
    local layout = self:computeLayout(w, h)
    clampScroll()

    -- Clear background
    gc.color = colors.window_face
    gc:fillRect(Rectangle(0, 0, w, h))

    -- 1. Left pane: Scrollable asset list using native sunken chrome + window_face contrast
    local lr = layout.listRect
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
    local mutedText = blend(colors.window_face, colors.text or colors.button_normal_text, 0.58)
    local subtleBorder = Theme.disabledIconColor(colors)
    if #self.filtered == 0 then
      gc.color = mutedText
      if options.libraryEmptyState then
        local hasError = options.libraryError and options.libraryError()
        local title = hasError and "Library unavailable"
          or (#self.entries == 0 and "No saved items" or "No matching items")
        Theme.drawCenteredText(gc, lr, title, lr.y + lr.height // 2 - 9)
        local hint = hasError and "See recovery below"
          or (#self.entries == 0 and "Import a font or tileset" or "Change search or filter")
        Theme.drawCenteredText(gc, lr, hint, lr.y + lr.height // 2 + 5)
      elseif options.emptyMessage then
        Theme.drawCenteredText(gc, lr, options.emptyMessage)
      elseif self.filter == "tileset" and self.search == "" then
        local midY = lr.y + lr.height // 2
        Theme.drawCenteredText(gc, lr, "No tilesets yet", midY - 10)
        Theme.drawCenteredText(gc, lr, "Click + Tileset..", midY + 3)
      else
        Theme.drawCenteredText(gc, layout.listRect, "No matching items")
      end
    else
      local selectedKey = self.selectedKey
      local selectedFill = blend(colors.window_face, colors.selected or colors.text, 0.16)
      local selectedEdge = blend(colors.window_face, colors.selected or colors.text, 0.36)
      local hoverFill = blend(colors.window_face, colors.text or colors.selected, 0.08)
      for row = 0, layout.visibleRows - 1 do
        local idx = self.scroll + row + 1
        local entry = self.filtered[idx]
        if not entry then
          break
        end
        local ry = layout.rowY + row * ROW_HEIGHT
        local isSelected = entryKey(entry) == selectedKey
        local isHover = self.hoverIndex == idx
        local rowFill = colors.window_face
        if isSelected then
          rowFill = selectedFill
          gc.color = selectedFill
          gc:fillRect(Rectangle(layout.rowX, ry, layout.rowW, ROW_HEIGHT))
          gc.color = selectedEdge
          gc:fillRect(Rectangle(layout.rowX, ry, layout.rowW, 1))
          gc:fillRect(Rectangle(layout.rowX, ry + ROW_HEIGHT - 1, layout.rowW, 1))
          gc:fillRect(Rectangle(layout.rowX + layout.rowW - 1, ry, 1, ROW_HEIGHT))
          gc.color = colors.selected
          gc:fillRect(Rectangle(layout.rowX, ry, 2, ROW_HEIGHT))
        elseif isHover then
          rowFill = hoverFill
          gc.color = hoverFill
          gc:fillRect(Rectangle(layout.rowX, ry, layout.rowW, ROW_HEIGHT))
        end

        local badge = entryBadge(entry)
        local badgeW = gc:measureText(badge).width + 6
        local badgeH = 12
        local badgeX = layout.rowX + layout.rowW - badgeW - 3
        local badgeY = ry + (ROW_HEIGHT - badgeH) // 2
        local badgeBorder = entry.assetKind == "tileset" and colors.selected or subtleBorder
        paintBadgePill(gc, badgeX, badgeY, badgeW, badgeH, badge, badgeBorder, rowFill, colors.text)

        local nameText = cleanDisplayName(entry)
        local nameLeft = layout.rowX + 5
        local maxNameW = math.max(10, badgeX - nameLeft - 4)
        local fitted = Theme.fitText(gc, nameText, maxNameW)
        local nm = gc:measureText(fitted)
        gc.color = colors.text
        gc:fillText(fitted, nameLeft, ry + (ROW_HEIGHT - (nm.height or 8)) // 2 + 1)
      end

      -- Native Aseprite mini_scrollbar (identical to main Asemode panel)
      if layout.scrollTrack and layout.scrollThumb then
        local suffix = (self.scrollbarHot or self.draggingScrollbar) and "_hot" or ""
        gc:drawThemeRect(
          "mini_scrollbar_bg" .. suffix,
          Rectangle(
            layout.scrollTrack.x,
            layout.scrollTrack.y,
            layout.scrollTrack.width,
            layout.scrollTrack.height
          )
        )
        gc:drawThemeRect(
          "mini_scrollbar_thumb" .. suffix,
          Rectangle(
            layout.scrollThumb.x,
            layout.scrollThumb.y,
            layout.scrollThumb.width,
            layout.scrollThumb.height
          )
        )
      end
    end

    -- 2. Right pane top: Live Specimen Well
    Theme.previewSurface(gc, layout.specRect, 3)
    local entry = self.selectedEntry
    if not entry then
      gc.color = Theme.placeholderColor(colors)
      local emptySpec = (options.libraryEmptyState and "No preview available")
        or options.emptyPreview
        or (self.filter == "tileset" and self.search == "") and "Import a PNG sheet with + Tileset.."
        or "Select a font or tileset"
      Theme.drawCenteredText(gc, layout.specRect, emptySpec)
    else
      local innerSpec = {
        x = layout.specRect.x + 3,
        y = layout.specRect.y + 3,
        width = math.max(1, layout.specRect.width - 6),
        height = math.max(1, layout.specRect.height - 6),
      }
      if entry.assetKind == "tileset" and self.tilesetColorMode == "native" then
        paintCheckerboard(gc, innerSpec, colors)
      end
      local specimen = resolveSpecimen(entry, colors)
      if specimen then
        local _, sw, sh = M.specimenScale(
          entry.assetKind,
          specimen.width,
          specimen.height,
          math.max(1, innerSpec.width - 12),
          math.max(1, innerSpec.height - 12)
        )
        gc:drawImage(
          specimen,
          Rectangle(0, 0, specimen.width, specimen.height),
          Rectangle(
            innerSpec.x + (innerSpec.width - sw) // 2,
            innerSpec.y + (innerSpec.height - sh) // 2,
            sw,
            sh
          )
        )
      else
        gc.color = Theme.placeholderColor(colors)
        Theme.drawCenteredText(gc, innerSpec, "Preview unavailable")
      end
    end

    -- 3. Right pane bottom: Metadata & Interactive Links
    if entry then
      local mx, my, mw = layout.metaRect.x, layout.metaRect.y, layout.metaRect.width
      local kindTag = entry.assetKind == "tileset"
          and (entry.kind == "user" and "User Tileset" or "Tileset")
        or (entry.kind == "user" and "User Font" or "Font")
      local tagW = gc:measureText(kindTag).width + 8
      local tagX = mx + mw - tagW
      local tagBorder = entry.assetKind == "tileset" and colors.selected or subtleBorder
      paintBadgePill(gc, tagX, my, tagW, 13, kindTag, tagBorder, colors.window_face, colors.text)

      local title = Theme.fitText(gc, cleanDisplayName(entry), math.max(20, tagX - mx - 6))
      gc.color = colors.text
      gc:fillText(title, mx, my + 2)

      local author = library and library:author(entry) or "Unknown"
      local authorLine = Theme.fitText(gc, "Author: " .. author, mw)
      gc.color = mutedText
      gc:fillText(authorLine, mx, my + 16)

      local detailParts = {}
      if entry.assetKind == "tileset" then
        if entry.tileWidth and entry.tileHeight then
          detailParts[#detailParts + 1] =
            string.format("%d×%d px", entry.tileWidth, entry.tileHeight)
        end
        local count = entry.count or entry.tileCount or self.glyphCounts[entryKey(entry)]
        if count then
          detailParts[#detailParts + 1] = tostring(count) .. " tiles"
        end
        if options.geometry then
          local g = options.geometry
          if entry.tileWidth == g.cellWidth and entry.tileHeight == g.cellHeight then
            detailParts[#detailParts + 1] = "matches grid"
          else
            detailParts[#detailParts + 1] =
              string.format("scales to %d×%d", g.cellWidth, g.cellHeight)
          end
        end
      else
        local dims = self.cellDimensions[entryKey(entry)]
        if dims and dims.width and dims.height then
          detailParts[#detailParts + 1] = string.format("%d×%d px", dims.width, dims.height)
        end
        local count = self.glyphCounts[entryKey(entry)]
        if count then
          detailParts[#detailParts + 1] = tostring(count) .. " glyphs"
        end
        if options.geometry then
          detailParts[#detailParts + 1] =
            string.format("grid %d×%d px", options.geometry.cellWidth, options.geometry.cellHeight)
        end
      end
      local detailText = Theme.fitText(gc, table.concat(detailParts, " · "), mw)
      gc.color = mutedText
      gc:fillText(detailText, mx, my + 29)

      for _, btn in ipairs(layout.buttons) do
        local state = self.pressedButton == btn.id and "pushed"
          or (self.hoverButton == btn.id and "hot" or "normal")
        Theme.toolButton(gc, btn, state, false)
        gc.color =
          Theme.actionColor(colors, "button_" .. (state == "pushed" and "selected" or state), true)
        local label = Theme.fitText(gc, btn.label, math.max(8, btn.width - 8))
        local lm = gc:measureText(label)
        gc:fillText(
          label,
          btn.x + (btn.width - lm.width) // 2,
          btn.y + (btn.height - (lm.height or 8)) // 2 + (state == "pushed" and 1 or 0)
        )
      end
    end
  end

  ---Locate list index under pointer coordinates.
  ---@param x number Pointer X.
  ---@param y number Pointer Y.
  ---@return integer? index 1-based filtered list index.
  local function hitListIndex(x, y)
    local layout = self.layout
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
      local idx = self.scroll + row + 1
      if idx >= 1 and idx <= #self.filtered then
        return idx
      end
    end
    return nil
  end

  ---Locate interactive link button under pointer coordinates.
  ---@param x number Pointer X.
  ---@param y number Pointer Y.
  ---@return table? button Button descriptor.
  local function hitButton(x, y)
    local layout = self.layout
    if not layout then
      return nil
    end
    for _, btn in ipairs(layout.buttons) do
      if inRect(x, y, btn) then
        return btn
      end
    end
    return nil
  end

  ---Handle mouse down events on the canvas.
  ---@param ev table Mouse event `{ x, y, button }`.
  ---@return boolean dirty True if canvas needs repaint.
  function self:handleMouseDown(ev)
    local layout = self.layout
    if not layout then
      return false
    end
    if layout.scrollTrack and inRect(ev.x, ev.y, layout.scrollTrack) then
      self.scrollFloor = nil
      if
        layout.scrollThumb
        and ev.y >= layout.scrollThumb.y
        and ev.y < layout.scrollThumb.y + layout.scrollThumb.height
      then
        self.draggingScrollbar = true
        self.dragGrabY = ev.y - layout.scrollThumb.y
      elseif layout.scrollThumb then
        local travel = layout.scrollTravel or 0
        local maxScroll = math.max(0, #self.filtered - layout.visibleRows)
        if travel > 0 and maxScroll > 0 then
          local rel = math.max(
            0,
            math.min(travel, ev.y - layout.scrollTrack.y - layout.scrollThumb.height / 2)
          )
          self.scroll = math.floor((rel / travel) * maxScroll + 0.5)
        else
          self.scroll = 0
        end
        clampScroll()
      end
      return true
    end
    local btn = hitButton(ev.x, ev.y)
    if btn then
      self.pressedButton = btn.id
      return true
    end
    local idx = hitListIndex(ev.x, ev.y)
    if idx then
      local entry = self.filtered[idx]
      local key = entryKey(entry)
      local now = os.clock()
      local isDouble = (key == self.lastClickKey) and (now - self.lastClickTime <= 0.35)
      self.lastClickKey = key
      self.lastClickTime = now
      local changed = key ~= self.selectedKey
      self.selectedKey = key
      self.selectedEntry = entry
      if changed and options.onSelect then
        local scroll = self.scroll
        self.scrollFloor = scroll
        options.onSelect(entry)
        self.scroll = scroll
      end
      if isDouble and options.onActivate then
        options.onActivate(entry)
      end
      return true
    end
    return false
  end

  ---Handle mouse move events on the canvas.
  ---@param ev table Mouse event `{ x, y }`.
  ---@return boolean dirty True if canvas needs repaint.
  function self:handleMouseMove(ev)
    local layout = self.layout
    if not layout then
      return false
    end
    if self.draggingScrollbar and layout.scrollTrack and layout.scrollThumb then
      local travel = layout.scrollTravel or 0
      if travel <= 0 then
        return false
      end
      local rel = math.max(0, math.min(travel, ev.y - layout.scrollTrack.y - self.dragGrabY))
      local maxScroll = math.max(0, #self.filtered - layout.visibleRows)
      local nextScroll = math.floor((rel / travel) * maxScroll + 0.5)
      if nextScroll ~= self.scroll then
        self.scroll = nextScroll
        clampScroll()
        return true
      end
      return false
    end
    local nextScrollHot = layout.scrollTrack ~= nil and inRect(ev.x, ev.y, layout.scrollTrack)
    local nextHoverIndex = nextScrollHot and nil or hitListIndex(ev.x, ev.y)
    local btn = hitButton(ev.x, ev.y)
    local nextHoverBtn = btn and btn.id or nil
    if
      nextScrollHot ~= self.scrollbarHot
      or nextHoverIndex ~= self.hoverIndex
      or nextHoverBtn ~= self.hoverButton
    then
      self.scrollbarHot = nextScrollHot
      self.hoverIndex = nextHoverIndex
      self.hoverButton = nextHoverBtn
      return true
    end
    return false
  end

  ---Handle mouse up events on the canvas.
  ---@param ev table Mouse event `{ x, y }`.
  ---@return boolean dirty True if canvas needs repaint.
  function self:handleMouseUp(ev)
    local dirty = false
    if self.draggingScrollbar then
      self.draggingScrollbar = false
      dirty = true
    end
    if self.pressedButton then
      local pressed = self.pressedButton
      self.pressedButton = nil
      local btn = ev and hitButton(ev.x, ev.y)
      if btn and btn.id == pressed and options.onOpenLink then
        options.onOpenLink(pressed)
      end
      dirty = true
    end
    return dirty
  end

  ---Handle mouse wheel events over the list pane.
  ---@param ev table Wheel event `{ x, y, deltaY }`.
  ---@return boolean dirty True if scroll offset changed.
  function self:handleWheel(ev)
    local layout = self.layout
    if not layout or not inRect(ev.x, ev.y, layout.listRect) then
      return false
    end
    local delta = ev.deltaY or 0
    if delta == 0 then
      return false
    end
    local prev = self.scroll
    self.scrollFloor = nil
    self.scroll = self.scroll + (delta > 0 and 2 or -2)
    clampScroll()
    return self.scroll ~= prev
  end

  ---Handle keyboard navigation events on the canvas.
  ---@param ev table Key event `{ code }`.
  ---@return boolean handled True if key changed selection.
  function self:handleKeyDown(ev)
    if #self.filtered == 0 or not ev then
      return false
    end
    local current = 1
    for i, entry in ipairs(self.filtered) do
      if entryKey(entry) == self.selectedKey then
        current = i
        break
      end
    end
    local page = self.layout and self.layout.visibleRows or DEFAULT_VISIBLE_ROWS
    local nextIndex = current
    if ev.code == "ArrowUp" then
      nextIndex = math.max(1, current - 1)
    elseif ev.code == "ArrowDown" then
      nextIndex = math.min(#self.filtered, current + 1)
    elseif ev.code == "Home" then
      nextIndex = 1
    elseif ev.code == "End" then
      nextIndex = #self.filtered
    elseif ev.code == "PageUp" then
      nextIndex = math.max(1, current - page)
    elseif ev.code == "PageDown" then
      nextIndex = math.min(#self.filtered, current + page)
    else
      return false
    end
    if nextIndex == current then
      return false
    end
    self.scrollFloor = nil
    self.selectedEntry = self.filtered[nextIndex]
    self.selectedKey = entryKey(self.selectedEntry)
    ensureSelectedVisible()
    if options.onSelect then
      options.onSelect(self.selectedEntry)
    end
    return true
  end

  return self
end

return M
