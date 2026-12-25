local Loader = require("src.fonts.loader")
local Specimen = require("src.fonts.specimen")
local ScrollableList = require("src.ui.scrollable_list")
local Theme = require("src.ui.theme")
local M = {}

M.WIDTH = 326
M.HEIGHT = 120

local LIST_MIN_WIDTH = 144
local LIST_MAX_WIDTH = 210
local LIST_RATIO = 0.45
local PANE_GAP = 6
local ROW_HEIGHT = 18
local DEFAULT_VISIBLE_ROWS =
  math.max(1, math.floor((M.HEIGHT - 2 * ScrollableList.PAD) / ROW_HEIGHT))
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
local BUTTON_HEIGHT = 18
local BUTTON_GAP = 4
local CACHE_LIMIT = 32
local DARK_SPECIMEN_INK = { 255, 255, 255 }

local blend = Theme.blendColor
local paintBadgePill = Theme.paintBadgePill
local inRect = Theme.inRect

---Return a clean display title without redundant parenthesized type suffixes.
---@param entry table Catalog entry.
---@return string title Clean display name.
local function cleanDisplayName(entry)
  local raw = entry.name or entry.label or entry.id or ""
  local cleaned =
    raw:gsub("%s*%(Tileset%s*·%s*User%)$", ""):gsub("%s*%(Tileset%)$", ""):gsub("%s*%(User%)$", "")
  return cleaned ~= "" and cleaned or raw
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
  return Specimen.renderSfnt(bytes, {
    inkR = inkR,
    inkG = inkG,
    inkB = inkB,
    fallbackToMapped = true,
  })
end

---Render a compact specimen image for a decoded tileset payload.
---@param data table Tileset payload `{ tileWidth, tileHeight, characters, tilePixels }`.
---@param colorMode string `"remap"` or `"native"`.
---@param inkR integer Remap ink red.
---@param inkG integer Remap ink green.
---@param inkB integer Remap ink blue.
---@return Image? image Rendered specimen image.
function M.renderTilesetSpecimen(data, colorMode, inkR, inkG, inkB)
  return Specimen.renderTileset(data, colorMode, inkR, inkG, inkB)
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

---Create a stateful Studio Browser canvas controller for fonts and tilesets.
---@param options table `{ library, geometry, onSelect, onOpenLink, onActivate, tooltip }`.
---@return table browser FontBrowser instance.
function M.new(options)
  options = options or {}
  local library = options.library
  local list = ScrollableList.new({
    rowHeight = ROW_HEIGHT,
    wheelStep = 2,
    defaultPage = DEFAULT_VISIBLE_ROWS,
  })
  local self = {
    library = library,
    geometry = options.geometry,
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
    lastClickKey = nil,
    lastClickTime = 0,
    specimenCache = {},
    specimenOrder = {},
    glyphCounts = {},
    cellDimensions = {},
    layout = nil,
  }

  local function syncFromList()
    self.scroll = list.scroll
    self.hoverIndex = list.hoverIndex
    self.scrollbarHot = list.scrollbarHot
    self.draggingScrollbar = list.dragging
  end

  local function entryKey(entry)
    return entry and (entry.kind .. ":" .. entry.id) or nil
  end

  ---Update the target document grid geometry displayed in the details pane.
  ---@param geometry table? Active document grid geometry, or nil when unmanaged.
  function self:setGeometry(geometry)
    self.geometry = geometry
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
    local inkR, inkG, inkB = Theme.specimenInkRgb(colors, DARK_SPECIMEN_INK)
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

    local innerListH = math.max(ROW_HEIGHT, height - 2 * ScrollableList.PAD)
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
    list.scroll = self.scroll
    local listLayout = list:computeLayout(listRect, #self.filtered, ROW_HEIGHT, {
      scrollFloor = self.scrollFloor,
      keepVisibleIndex = selectedIndex,
    })
    syncFromList()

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
      rowX = listLayout.rowX,
      rowY = listLayout.rowY,
      rowW = listLayout.rowW,
      visibleRows = listLayout.visibleRows,
      scrollTrack = listLayout.track,
      scrollThumb = listLayout.thumb,
      scrollTravel = listLayout.travel,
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
    local mutedText = blend(colors.window_face, colors.text or colors.button_normal_text, 0.58)
    local subtleBorder = Theme.disabledIconColor(colors)
    ScrollableList.paintSurface(gc, lr)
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
      for row = 0, layout.visibleRows - 1 do
        local idx = self.scroll + row + 1
        local entry = self.filtered[idx]
        if not entry then
          break
        end
        local ry = layout.rowY + row * ROW_HEIGHT
        local isSelected = entryKey(entry) == selectedKey
        local isHover = self.hoverIndex == idx
        local rowFill = ScrollableList.paintRowChrome(
          gc,
          layout.rowX,
          ry,
          layout.rowW,
          ROW_HEIGHT,
          isSelected,
          isHover
        )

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
      ScrollableList.paintScrollbar(gc, list.layout, self.scrollbarHot or self.draggingScrollbar)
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
        Theme.paintChecker(gc, innerSpec, colors, 6)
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
        if self.geometry then
          local g = self.geometry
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
        if self.geometry then
          detailParts[#detailParts + 1] =
            string.format("grid %d×%d px", self.geometry.cellWidth, self.geometry.cellHeight)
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
    if not self.layout then
      return false
    end
    list.scroll = self.scroll
    local kind, idx = list:handleMouseDown(ev, #self.filtered)
    if kind == "scrollbar" then
      self.scrollFloor = nil
      syncFromList()
      clampScroll()
      return true
    end
    local btn = hitButton(ev.x, ev.y)
    if btn then
      self.pressedButton = btn.id
      return true
    end
    if kind == "row" and idx then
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
    if not self.layout then
      return false
    end
    list.scroll = self.scroll
    local listDirty, draggingNow = list:handleMouseMove(ev, #self.filtered)
    syncFromList()
    if draggingNow then
      if listDirty then
        clampScroll()
      end
      return listDirty
    end
    local btn = hitButton(ev.x, ev.y)
    local nextHoverBtn = btn and btn.id or nil
    if listDirty or nextHoverBtn ~= self.hoverButton then
      self.hoverButton = nextHoverBtn
      return true
    end
    return false
  end

  ---Handle mouse up events on the canvas.
  ---@param ev table Mouse event `{ x, y }`.
  ---@return boolean dirty True if canvas needs repaint.
  function self:handleMouseUp(ev)
    local dirty = list:handleMouseUp()
    syncFromList()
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
    if not self.layout then
      return false
    end
    self.scrollFloor = nil
    list.scroll = self.scroll
    local dirty = list:handleWheel(ev, #self.filtered, self.layout.listRect)
    syncFromList()
    return dirty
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
    local handled, nextIndex = list:handleKeyDown(ev, #self.filtered, current)
    if not handled or not nextIndex or nextIndex == current then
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

---Attach a FontBrowser canvas with standard paint, pointer, wheel, and key handlers.
---@param d Dialog Target dialog.
---@param id string Canvas widget ID.
---@param browser table Browser controller returned by `M.new`.
---@param options? table Optional `{ width, height, guard }`.
---@return Dialog dialog Target dialog for chaining.
function M.attachCanvas(d, id, browser, options)
  options = options or {}
  local paintFn = function(ev)
    browser:paint(ev.context)
  end
  return d:canvas({
    id = id,
    width = options.width or M.WIDTH,
    height = options.height or M.HEIGHT,
    hexpand = true,
    vexpand = true,
    onpaint = options.guard and options.guard(paintFn) or paintFn,
    onmousedown = function(ev)
      if browser:handleMouseDown(ev) then
        d:repaint()
      end
    end,
    onmousemove = function(ev)
      if browser:handleMouseMove(ev) then
        d:repaint()
      end
    end,
    onmouseup = function(ev)
      if browser:handleMouseUp(ev) then
        d:repaint()
      end
    end,
    onwheel = function(ev)
      if browser:handleWheel(ev) then
        d:repaint()
      end
    end,
    onkeydown = function(ev)
      if browser:handleKeyDown(ev) then
        d:repaint()
      end
    end,
  })
end

return M
