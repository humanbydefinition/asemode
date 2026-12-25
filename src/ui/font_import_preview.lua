local Metrics = require("src.core.metrics")
local Render = require("src.fonts.render")
local Theme = require("src.ui.theme")
local ImportPreviewDeck = require("src.ui.import_preview_deck")
local M = {}

M.CANVAS_WIDTH = ImportPreviewDeck.CANVAS_WIDTH
M.CANVAS_HEIGHT = ImportPreviewDeck.CANVAS_HEIGHT

local GRID_COLS = 16
local CELL_GAP = 2
local MASK_CACHE_LIMIT = 512
local OVERFLOW_PAD_LIMIT = 16

---Create a live interactive SFNT font preview controller backed by ImportPreviewDeck.
---@return table preview Font import preview controller.
function M.new()
  local self = {
    candidate = nil,
    allGlyphs = {},
    profile = nil,
    clippedSet = {},
    loadError = nil,
    pixelSize = 8,
    cellWidth = nil,
    cellHeight = nil,
    maskCache = {},
    maskOrder = {},
    overflowCache = {},
    profileSig = nil,
    hoverGlyph = nil,
    drawRect = nil,
  }

  ---Clear lazy glyph raster caches.
  local function clearCaches()
    self.maskCache = {}
    self.maskOrder = {}
    self.overflowCache = {}
  end

  ---Store a rasterized glyph mask in the bounded cache.
  ---@param key string Cache key.
  ---@param value Image|false Cached image or sentinel.
  local function cacheMask(key, value)
    if self.maskCache[key] == nil then
      self.maskOrder[#self.maskOrder + 1] = key
      if #self.maskOrder > MASK_CACHE_LIMIT then
        local oldest = table.remove(self.maskOrder, 1)
        self.maskCache[oldest] = nil
      end
    end
    self.maskCache[key] = value
  end

  ---Lazily render and tint a single glyph mask for preview painting.
  ---@param glyph table Glyph outline descriptor.
  ---@param inkR integer Ink red channel.
  ---@param inkG integer Ink green channel.
  ---@param inkB integer Ink blue channel.
  ---@return Image? mask Tinted glyph mask image or nil.
  local function getGlyphMask(glyph, inkR, inkG, inkB)
    if not (self.profile and glyph) then
      return nil
    end
    if type(Image) ~= "function" and type(Image) ~= "table" then
      return nil
    end
    local key = string.format("%d|%d,%d,%d", glyph.codePoint, inkR, inkG, inkB)
    local cached = self.maskCache[key]
    if cached ~= nil then
      return cached ~= false and cached or nil
    end
    local ok, mask = pcall(Render.mask, glyph, self.profile)
    if not ok or not mask then
      cacheMask(key, false)
      return nil
    end
    local pc = app and app.pixelColor
    if pc and (inkR ~= 255 or inkG ~= 255 or inkB ~= 255) then
      for pixel in mask:pixels() do
        local a = pc.rgbaA(pixel())
        if a > 0 then
          pixel(pc.rgba(inkR, inkG, inkB, a))
        end
      end
    end
    cacheMask(key, mask)
    return mask
  end

  ---Lazily render amber overflow pixels outside the cell box for a clipped glyph.
  ---@param glyph table Clipped glyph outline descriptor.
  ---@return table? overflow `{ image, left, top, right, bottom }` or nil.
  local function getOverflow(glyph)
    local p = self.profile
    if
      not (
        p
        and glyph
        and self.clippedSet[glyph.codePoint]
        and glyph.contours
        and #glyph.contours > 0
      )
    then
      return nil
    end
    local pc = app and app.pixelColor
    if not (pc and (type(Image) == "function" or type(Image) == "table")) then
      return nil
    end
    local cached = self.overflowCache[glyph.codePoint]
    if cached ~= nil then
      return cached ~= false and cached or nil
    end
    local x = p.originX + (glyph.offsetX or 0)
    local padLeft =
      math.min(OVERFLOW_PAD_LIMIT, math.max(0, math.ceil(-(x + glyph.xMin * p.scale))))
    local padRight =
      math.min(OVERFLOW_PAD_LIMIT, math.max(0, math.ceil(x + glyph.xMax * p.scale - p.cellWidth)))
    local padTop =
      math.min(OVERFLOW_PAD_LIMIT, math.max(0, math.ceil(glyph.yMax * p.scale - p.baseline)))
    local padBottom = math.min(
      OVERFLOW_PAD_LIMIT,
      math.max(0, math.ceil(p.baseline - glyph.yMin * p.scale - p.cellHeight))
    )
    if padLeft + padRight + padTop + padBottom == 0 then
      self.overflowCache[glyph.codePoint] = false
      return nil
    end
    local width = p.cellWidth + padLeft + padRight
    local height = p.cellHeight + padTop + padBottom
    local ok, raster = pcall(Render.mask, glyph, {
      cellWidth = width,
      cellHeight = height,
      originX = p.originX + padLeft,
      baseline = p.baseline + padTop,
      scale = p.scale,
    })
    if not ok or not raster then
      self.overflowCache[glyph.codePoint] = false
      return nil
    end
    local overflowImg = Image(width, height, ColorMode.RGB)
    for y = 0, height - 1 do
      for xPixel = 0, width - 1 do
        if
          xPixel < padLeft
          or xPixel >= padLeft + p.cellWidth
          or y < padTop
          or y >= padTop + p.cellHeight
        then
          local alpha = pc.rgbaA(raster:getPixel(xPixel, y))
          if alpha > 0 then
            overflowImg:drawPixel(xPixel, y, pc.rgba(255, 193, 72, math.min(220, alpha)))
          end
        end
      end
    end
    local record = {
      image = overflowImg,
      left = padLeft,
      top = padTop,
      right = padRight,
      bottom = padBottom,
    }
    self.overflowCache[glyph.codePoint] = record
    return record
  end

  ---Build a grid item descriptor for a 0-based index in `allGlyphs`.
  ---@param index integer Zero-based index into the glyph atlas.
  ---@return table? item Glyph descriptor or nil.
  local function itemByIndex(index)
    local glyph = self.allGlyphs[index + 1]
    if not glyph then
      return nil
    end
    return {
      index = index,
      col = index % GRID_COLS,
      row = index // GRID_COLS,
      char = glyph.glyphKey,
      codePoint = glyph.codePoint,
      glyph = glyph,
      clipped = self.clippedSet[glyph.codePoint] == true,
    }
  end

  ---Recompute font cell metrics and clipping markers.
  local function recomputeProfile()
    if not (self.candidate and self.candidate.font and #self.allGlyphs > 0) then
      self.profile = nil
      self.clippedSet = {}
      clearCaches()
      return
    end
    local font = self.candidate.font
    local opts = {
      pixelSize = self.pixelSize,
      cellWidth = self.cellWidth,
      cellHeight = self.cellHeight,
    }
    local ok, measured = pcall(Metrics.measure, font, self.allGlyphs, opts)
    if not ok or not measured then
      self.profile = nil
      self.loadError = type(measured) == "string" and measured or "Could not measure font metrics"
      clearCaches()
      return
    end
    self.loadError = nil
    self.profile = measured
    local clippedSet = {}
    for _, glyph in ipairs(self.allGlyphs) do
      if Metrics.isClipped(measured, glyph) then
        clippedSet[glyph.codePoint] = true
      end
    end
    self.clippedSet = clippedSet

    local sig = string.format(
      "%d|%d|%d|%.4f|%.4f|%.6f",
      measured.pixelSize,
      measured.cellWidth,
      measured.cellHeight,
      measured.baseline,
      measured.originX,
      measured.scale
    )
    if sig ~= self.profileSig then
      self.profileSig = sig
      clearCaches()
    end
  end

  local adapter = {
    mode = "font",
    overlayLabel = "Guides",
    retainLastHover = true,
    initialZoom = 2,
    initialFit = false,
    defaultOverlay = true,
  }

  ---Check whether a parsed font and measured profile are ready.
  ---@return boolean loaded True when ready to paint.
  function adapter:hasContent()
    return self.profile ~= nil and #self.allGlyphs > 0
  end

  ---Return placeholder text when no font file is selected.
  ---@return string message Placeholder copy.
  function adapter:emptyText()
    return "Select a TrueType (.ttf) or OpenType (.otf) font file"
  end

  ---Return load or metric error text if any.
  ---@return string? message Error text or nil.
  function adapter:errorText()
    return self.loadError
  end

  ---Return unscaled glyph-atlas dimensions in content pixels.
  ---@return number width Atlas width.
  ---@return number height Atlas height.
  function adapter:contentSize()
    if not self.profile or #self.allGlyphs == 0 then
      return 0, 0
    end
    local cols = math.min(GRID_COLS, #self.allGlyphs)
    local rows = math.max(1, math.ceil(#self.allGlyphs / GRID_COLS))
    local cw, ch = self.profile.cellWidth, self.profile.cellHeight
    return cols * (cw + CELL_GAP) + CELL_GAP, rows * (ch + CELL_GAP) + CELL_GAP
  end

  ---Return the total glyph count in the atlas.
  ---@return integer count Glyph count.
  function adapter:itemCount()
    return #self.allGlyphs
  end

  ---Return fixed grid columns for keyboard navigation.
  ---@return integer columns Column count.
  function adapter:gridColumns()
    return GRID_COLS
  end

  ---Return glyph item descriptor for a 0-based index.
  ---@param index integer Zero-based glyph index.
  ---@return table? item Glyph descriptor.
  function adapter:itemByIndex(index)
    return itemByIndex(index)
  end

  ---Return the default inspected glyph (prefers 'A', otherwise index 0).
  ---@return table? item Default glyph descriptor.
  function adapter:defaultItem()
    for i, glyph in ipairs(self.allGlyphs) do
      if glyph.codePoint == 65 then
        return itemByIndex(i - 1)
      end
    end
    return itemByIndex(0)
  end

  ---Hit-test pointer coordinates against glyph cells in the atlas.
  ---@param x number Pointer X.
  ---@param y number Pointer Y.
  ---@param dr table Scaled content draw rectangle.
  ---@return table? hit Glyph descriptor or nil.
  function adapter:hitTest(x, y, dr)
    local p = self.profile
    if not (dr and p and #self.allGlyphs > 0) then
      return nil
    end
    local zoom = dr.zoom or 1
    if zoom <= 0 then
      return nil
    end
    local rx = (x - dr.x) / zoom - CELL_GAP
    local ry = (y - dr.y) / zoom - CELL_GAP
    if rx < 0 or ry < 0 then
      return nil
    end
    local stepX = p.cellWidth + CELL_GAP
    local stepY = p.cellHeight + CELL_GAP
    local col = math.floor(rx / stepX)
    local row = math.floor(ry / stepY)
    if col < 0 or col >= GRID_COLS or row < 0 then
      return nil
    end
    if rx - col * stepX >= p.cellWidth or ry - row * stepY >= p.cellHeight then
      return nil
    end
    return itemByIndex(row * GRID_COLS + col)
  end

  ---Paint visible glyph cells in the zoomable atlas.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@param dr table Scaled atlas draw rectangle.
  ---@param viewState table Current deck view flags.
  ---@param colors table Theme colors.
  function adapter:paintContent(gc, dr, viewState, colors)
    local p = self.profile
    if not (p and #self.allGlyphs > 0) then
      return
    end
    local zoom = dr.zoom or 1
    local inner = dr.inner
    local cw, ch = p.cellWidth, p.cellHeight
    local stepX = (cw + CELL_GAP) * zoom
    local stepY = (ch + CELL_GAP) * zoom
    local cellPxW = math.max(1, math.floor(cw * zoom + 0.5))
    local cellPxH = math.max(1, math.floor(ch * zoom + 0.5))
    local originX = dr.x + CELL_GAP * zoom
    local originY = dr.y + CELL_GAP * zoom

    local totalRows = math.max(1, math.ceil(#self.allGlyphs / GRID_COLS))
    local minRow = 0
    local maxRow = totalRows - 1
    local minCol = 0
    local maxCol = GRID_COLS - 1
    if inner and stepX > 0 and stepY > 0 then
      minRow = math.max(0, math.floor((inner.y - originY) / stepY) - 1)
      maxRow = math.min(totalRows - 1, math.ceil((inner.y + inner.height - originY) / stepY))
      minCol = math.max(0, math.floor((inner.x - originX) / stepX) - 1)
      maxCol = math.min(GRID_COLS - 1, math.ceil((inner.x + inner.width - originX) / stepX))
    end

    local inkR, inkG, inkB = ImportPreviewDeck.specimenInkRgb(colors)
    -- Aseprite uses the current color alpha when drawing images.
    local cellBg =
      ImportPreviewDeck.blend(colors.editor_face, ImportPreviewDeck.makeColor(0, 0, 0, 255), 0.2)
    local gridColor = ImportPreviewDeck.makeColor(115, 175, 225, 95)
    local clipGridColor = ImportPreviewDeck.makeColor(255, 193, 72, 185)
    local baseColor = ImportPreviewDeck.makeColor(116, 208, 241, 165)
    local pinColor = ImportPreviewDeck.makeColor(100, 210, 255, 255)
    local hoverColor = ImportPreviewDeck.makeColor(255, 224, 92, 255)

    for r = minRow, maxRow do
      local cy = math.floor(originY + r * stepY + 0.5)
      for c = minCol, maxCol do
        local idx = r * GRID_COLS + c
        local glyph = self.allGlyphs[idx + 1]
        if glyph then
          local cx = math.floor(originX + c * stepX + 0.5)
          local isClipped = self.clippedSet[glyph.codePoint] == true
          gc.color = cellBg
          gc:fillRect(Rectangle(cx, cy, cellPxW, cellPxH))

          if viewState.showOverlay and isClipped and zoom >= 1 then
            local ov = getOverflow(glyph)
            if ov then
              gc:drawImage(
                ov.image,
                Rectangle(0, 0, ov.image.width, ov.image.height),
                Rectangle(
                  cx - math.floor(ov.left * zoom + 0.5),
                  cy - math.floor(ov.top * zoom + 0.5),
                  math.max(1, math.floor(ov.image.width * zoom + 0.5)),
                  math.max(1, math.floor(ov.image.height * zoom + 0.5))
                )
              )
            end
          end

          local mask = getGlyphMask(glyph, inkR, inkG, inkB)
          if mask then
            gc:drawImage(mask, Rectangle(0, 0, cw, ch), Rectangle(cx, cy, cellPxW, cellPxH))
          end

          if viewState.showGrid and cellPxW >= 6 and gc.strokeRect then
            gc.color = isClipped and clipGridColor or gridColor
            gc:strokeRect(Rectangle(cx, cy, cellPxW, cellPxH))
          end

          if
            viewState.showOverlay
            and cellPxH >= 10
            and p.baseline >= 0
            and p.baseline <= p.cellHeight
          then
            local baseY = cy + math.floor((p.baseline / p.cellHeight) * cellPxH + 0.5)
            gc.color = baseColor
            gc:fillRect(Rectangle(cx, baseY, cellPxW, 1))
          end

          if viewState.pinnedIndex == idx and gc.strokeRect then
            gc.color = pinColor
            gc:strokeRect(Rectangle(cx, cy, cellPxW, cellPxH))
          end
          if viewState.hoverItem and viewState.hoverItem.index == idx and gc.strokeRect then
            gc.color = hoverColor
            gc:strokeRect(Rectangle(cx, cy, cellPxW, cellPxH))
          end
        end
      end
    end
  end

  ---Paint the magnified glyph with cell frame, baseline ticks, and clipping overflow in the loupe.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@param wellInner table Inner loupe rectangle.
  ---@param item table Inspected glyph descriptor.
  ---@param _viewState table Current deck view flags.
  ---@param colors table Theme colors.
  function adapter:paintLoupe(gc, wellInner, item, _viewState, colors)
    local p = self.profile
    if not (p and item and item.glyph) then
      return
    end
    local glyph = item.glyph
    local ov = item.clipped and getOverflow(glyph) or nil
    local totalW = p.cellWidth + (ov and (ov.left + ov.right) or 0)
    local totalH = p.cellHeight + (ov and (ov.top + ov.bottom) or 0)
    local scale = Theme.fitScale(
      6,
      math.max(1, wellInner.width - 6),
      math.max(1, wellInner.height - 4),
      math.max(1, totalW),
      math.max(1, totalH)
    )
    local cellW = math.max(1, math.floor(p.cellWidth * scale + 0.5))
    local cellH = math.max(1, math.floor(p.cellHeight * scale + 0.5))
    local leftPad = ov and math.floor(ov.left * scale + 0.5) or 0
    local topPad = ov and math.floor(ov.top * scale + 0.5) or 0
    local rightPad = ov and math.floor(ov.right * scale + 0.5) or 0
    local bottomPad = ov and math.floor(ov.bottom * scale + 0.5) or 0
    local fullW = leftPad + cellW + rightPad
    local fullH = topPad + cellH + bottomPad
    local cellX = wellInner.x + (wellInner.width - fullW) // 2 + leftPad
    local cellY = wellInner.y + (wellInner.height - fullH) // 2 + topPad

    if ov then
      gc:drawImage(
        ov.image,
        Rectangle(0, 0, ov.image.width, ov.image.height),
        Rectangle(cellX - leftPad, cellY - topPad, fullW, fullH)
      )
    end
    local inkR, inkG, inkB = ImportPreviewDeck.specimenInkRgb(colors)
    local mask = getGlyphMask(glyph, inkR, inkG, inkB)
    if mask then
      gc:drawImage(
        mask,
        Rectangle(0, 0, p.cellWidth, p.cellHeight),
        Rectangle(cellX, cellY, cellW, cellH)
      )
    end
    if gc.strokeRect then
      gc.color = item.clipped and ImportPreviewDeck.makeColor(255, 193, 72, 255) or colors.selected
      gc:strokeRect(Rectangle(cellX - 1, cellY - 1, cellW + 2, cellH + 2))
    end
    if p.baseline >= 0 and p.baseline <= p.cellHeight then
      local baseY = cellY + math.floor((p.baseline / p.cellHeight) * cellH + 0.5)
      gc.color = ImportPreviewDeck.makeColor(116, 208, 241, 255)
      gc:fillRect(Rectangle(cellX - 4, baseY, 3, 1))
      gc:fillRect(Rectangle(cellX + cellW + 1, baseY, 3, 1))
    end
  end

  ---Produce HUD readout lines and metadata chips for the docked inspector strip.
  ---@param item? table Currently inspected glyph descriptor.
  ---@param viewState table Current deck view flags.
  ---@return table summary `{ title, subtitle, chips }`.
  function adapter:hudSummary(item, viewState)
    if not self.candidate or not self.profile then
      return {
        title = "No font file selected",
        subtitle = self.loadError or "Wheel to zoom · Drag to pan · Click any glyph to pin",
        chips = { { text = "TrueType (.ttf) / OpenType (.otf)" } },
      }
    end
    local p = self.profile
    local fmt = self.candidate.outlineKind == "cff" and "OTF" or "TTF"
    local chips = {
      { text = string.format("%s · %d glyphs", fmt, #self.allGlyphs) },
      { text = string.format("Cell %d×%d", p.cellWidth, p.cellHeight) },
    }
    local title = "Hover a glyph to inspect"
    local subtitle
    if item then
      title = string.format("#%d (%d,%d) · U+%04X", item.index, item.col, item.row, item.codePoint)
      subtitle = ImportPreviewDeck.unicodeName(item.char)
    end
    return { title = title, subtitle = subtitle, chips = chips }
  end

  setmetatable(adapter, { __index = self })
  local deck = ImportPreviewDeck.new(adapter)
  self.deck = deck

  ---Sync public drawRect and hoverGlyph fields for tests and callers.
  local function syncState()
    self.drawRect = deck.drawRect
    self.hoverGlyph = deck.hoverItem
  end

  ---Load an inspected SFNT font candidate and build its glyph repertoire.
  ---@param candidate table? Candidate from `Loader.inspect(path)`, or nil to clear.
  function self:setCandidate(candidate)
    self.candidate = candidate
    self.loadError = nil
    self.allGlyphs = {}
    clearCaches()
    self.profileSig = nil
    if candidate and candidate.font then
      local ok, glyphs = pcall(candidate.font.characters, candidate.font)
      if ok and glyphs and #glyphs > 0 then
        self.allGlyphs = glyphs
      else
        self.loadError = type(glyphs) == "string" and glyphs or "Font contains no supported glyphs"
      end
    end
    recomputeProfile()
    deck:resetView()
    syncState()
  end

  ---Update rasterization and preview cell sizing options and refresh live font metrics.
  ---@param params table `{ pixelSize, cellWidth, cellHeight }`.
  function self:setOptions(params)
    params = params or {}
    local size = tonumber(params.pixelSize)
    if size and size >= 1 and size <= 128 then
      self.pixelSize = math.floor(size + 0.5)
    end
    local cw = tonumber(params.cellWidth)
    local ch = tonumber(params.cellHeight)
    self.cellWidth = (cw and cw >= 1 and cw <= 128) and math.floor(cw + 0.5) or nil
    self.cellHeight = (ch and ch >= 1 and ch <= 128) and math.floor(ch + 0.5) or nil
    recomputeProfile()
    if deck.hoverItem then
      deck.hoverItem = itemByIndex(deck.hoverItem.index)
    end
    syncState()
  end

  ---Release cached raster images when the dialog closes.
  function self:clearCache()
    clearCaches()
  end

  ---Hit-test pointer coordinates in the glyph atlas.
  ---@param x number Pointer X.
  ---@param y number Pointer Y.
  ---@return table? hit Glyph descriptor or nil.
  function self:hitTest(x, y)
    return adapter:hitTest(x, y, deck.drawRect)
  end

  ---Handle mouse movement across the preview deck.
  ---@param ev table Mouse event.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleMouseMove(ev)
    local dirty = deck:handleMouseMove(ev)
    syncState()
    return dirty
  end

  ---Handle mouse press on toolbar buttons or viewport.
  ---@param ev table Mouse event.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleMouseDown(ev)
    local dirty = deck:handleMouseDown(ev)
    syncState()
    return dirty
  end

  ---Handle mouse release on toolbar buttons or viewport.
  ---@param ev table Mouse event.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleMouseUp(ev)
    local dirty = deck:handleMouseUp(ev)
    syncState()
    return dirty
  end

  ---Handle mouse wheel zoom inside the viewport.
  ---@param ev table Wheel event.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleWheel(ev)
    local dirty = deck:handleWheel(ev)
    syncState()
    return dirty
  end

  ---Handle trackpad pinch zoom inside the viewport.
  ---@param ev table Touch event.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleTouchMagnify(ev)
    local dirty = deck:handleTouchMagnify(ev)
    syncState()
    return dirty
  end

  ---Handle double-click zoom toggle inside the viewport.
  ---@param ev table Mouse event.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleDoubleClick(ev)
    local dirty = deck:handleDoubleClick(ev)
    syncState()
    return dirty
  end

  ---Handle keyboard shortcuts inside the viewport.
  ---@param ev table Key event.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleKeyDown(ev)
    local dirty = deck:handleKeyDown(ev)
    syncState()
    return dirty
  end

  ---Paint the Canvas-First Loupe Deck for the font importer.
  ---@param gc GraphicsContext Canvas graphics context.
  function self:paint(gc)
    deck:paint(gc)
    syncState()
  end

  return self
end

return M
