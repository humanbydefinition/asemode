local U = require("src.core.util")
local Loader = require("src.fonts.loader")
local Tileset = require("src.fonts.tileset")
local Charmap = require("src.fonts.charmap")
local FontNames = require("src.fonts.names")
local Controls = require("src.ui.controls")
local Theme = require("src.ui.theme")
local ImportPreviewDeck = require("src.ui.import_preview_deck")
local M = {}

M.CANVAS_WIDTH = ImportPreviewDeck.CANVAS_WIDTH
M.CANVAS_HEIGHT = ImportPreviewDeck.CANVAS_HEIGHT

local COLOR_LABELS = { "Color-remapped (monochrome)", "Native tile colors (RGBA)" }

---Build a cached monochrome preview using the textmode threshold.
---@param sheetImage Image Source tileset sheet image.
---@param inkR integer Monochrome ink red channel.
---@param inkG integer Monochrome ink green channel.
---@param inkB integer Monochrome ink blue channel.
---@return Image? masked Rendered monochrome sheet image, or nil when unsupported in hostless tests.
local function renderMaskedSheet(sheetImage, inkR, inkG, inkB)
  local pc = app and app.pixelColor
  if
    not (
      pc
      and sheetImage
      and sheetImage.getPixel
      and (type(Image) == "function" or type(Image) == "table")
    )
  then
    return nil
  end
  local w, h = sheetImage.width, sheetImage.height
  if w <= 0 or h <= 0 or w * h > 1024 * 1024 then
    return nil
  end
  local out = Image(w, h, ColorMode.RGB)
  local mode = sheetImage.colorMode
  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local p = sheetImage:getPixel(x, y)
      local r, g, b, a = 0, 0, 0, 0
      if mode == ColorMode.RGB then
        r, g, b, a = pc.rgbaR(p), pc.rgbaG(p), pc.rgbaB(p), pc.rgbaA(p)
      elseif mode == ColorMode.GRAY then
        local v = pc.grayaV(p)
        r, g, b, a = v, v, v, pc.grayaA(p)
      end
      local lum = 0.299 * r + 0.587 * g + 0.114 * b
      if a > 0 and lum > 127.5 then
        out:drawPixel(x, y, pc.rgba(inkR, inkG, inkB, 255))
      end
    end
  end
  return out
end

---Create a stateful live sprite-sheet slicer controller backed by ImportPreviewDeck.
---@return table preview Slicer preview controller.
function M.newPreview()
  local self = {
    imagePath = nil,
    charPath = nil,
    charMap = nil,
    charReadError = nil,
    sheetImage = nil,
    sheetPalette = nil,
    sheetWidth = 0,
    sheetHeight = 0,
    layout = nil,
    layoutError = nil,
    characters = nil,
    charMapError = nil,
    colorMode = "remap",
    hoverTile = nil,
    drawRect = nil,
    maskCacheKey = nil,
    maskCacheImage = nil,
  }

  ---Reload the optional `.char` character map or compute auto-assigned characters.
  local function refreshCharacters()
    self.characters = nil
    self.charMapError = self.charReadError
    if not self.layout or self.charMapError then
      return
    end
    local ok, chars = pcall(Charmap.resolve, self.charMap, self.layout.columns, self.layout.count)
    if ok then
      self.characters = chars
    else
      self.charMapError = U.cleanError(chars)
    end
  end

  ---Build a tile item table for a given 0-based sheet index.
  ---@param index integer Zero-based tile index.
  ---@return table? item Tile descriptor `{ index, col, row, srcX, srcY, char }` or nil.
  local function tileByIndex(index)
    local layout = self.layout
    if not (layout and self.sheetImage) or index < 0 or index >= layout.count then
      return nil
    end
    local col = index % layout.columns
    local row = index // layout.columns
    local stepX = layout.tileWidth + layout.spacingX
    local stepY = layout.tileHeight + layout.spacingY
    return {
      index = index,
      col = col,
      row = row,
      srcX = layout.marginX + col * stepX,
      srcY = layout.marginY + row * stepY,
      char = self.characters and self.characters[index + 1] or nil,
    }
  end

  ---Resolve the active display image (raw sheet or cached monochrome mask image).
  ---@param viewState table Current deck view flags.
  ---@param colors table Theme colors.
  ---@return Image image Sheet image to draw.
  local function activeSheetImage(viewState, colors)
    if not viewState.showOverlay or self.colorMode == "native" then
      return self.sheetImage
    end
    local r, g, b = ImportPreviewDeck.specimenInkRgb(colors)
    local key = string.format("%s|%d,%d,%d", tostring(self.imagePath), r, g, b)
    if self.maskCacheKey ~= key then
      self.maskCacheKey = key
      self.maskCacheImage = renderMaskedSheet(self.sheetImage, r, g, b)
    end
    return self.maskCacheImage or self.sheetImage
  end

  local adapter = {
    mode = "tileset",
    overlayLabel = "Mask",
    initialZoom = 2,
    initialFit = false,
    defaultOverlay = false,
  }

  ---Check whether a valid tileset image is loaded.
  ---@return boolean loaded True when sheet image is ready.
  function adapter:hasContent()
    return self.sheetImage ~= nil and self.sheetWidth > 0 and self.sheetHeight > 0
  end

  ---Return placeholder text when no image is loaded.
  ---@return string message Placeholder copy.
  function adapter:emptyText()
    return "Choose a tileset image sheet\n(PNG, BMP, GIF, WebP, or TGA)"
  end

  ---Return image load error when no image is loaded.
  ---@return string? message Error copy or nil.
  function adapter:errorText()
    return not self.sheetImage and self.layoutError or nil
  end

  ---Return unscaled tileset sheet dimensions.
  ---@return number width Sheet width in pixels.
  ---@return number height Sheet height in pixels.
  function adapter:contentSize()
    return self.sheetWidth, self.sheetHeight
  end

  ---Return total sliced tile count.
  ---@return integer count Tile count.
  function adapter:itemCount()
    return self.layout and self.layout.count or 0
  end

  ---Return number of columns in the slice grid for arrow-key navigation.
  ---@return integer columns Column count.
  function adapter:gridColumns()
    return self.layout and self.layout.columns or 16
  end

  ---Return tile descriptor for a 0-based index.
  ---@param index integer Zero-based tile index.
  ---@return table? item Tile descriptor.
  function adapter:itemByIndex(index)
    return tileByIndex(index)
  end

  ---Return tile 0 as the default inspected tile.
  ---@return table? item First tile descriptor.
  function adapter:defaultItem()
    return tileByIndex(0)
  end

  ---Hit-test pointer coordinates against sliced tiles inside `drawRect`.
  ---@param x number Pointer X.
  ---@param y number Pointer Y.
  ---@param dr table Scaled content draw rectangle `{ x, y, width, height }`.
  ---@return table? hit Tile descriptor or nil.
  function adapter:hitTest(x, y, dr)
    local layout = self.layout
    if not (dr and layout and self.sheetImage) then
      return nil
    end
    if x < dr.x or y < dr.y or x >= dr.x + dr.width or y >= dr.y + dr.height then
      return nil
    end
    local sx = ((x - dr.x) / dr.width) * self.sheetWidth
    local sy = ((y - dr.y) / dr.height) * self.sheetHeight
    local stepX = layout.tileWidth + layout.spacingX
    local stepY = layout.tileHeight + layout.spacingY
    local rx = sx - layout.marginX
    local ry = sy - layout.marginY
    if rx < 0 or ry < 0 or stepX <= 0 or stepY <= 0 then
      return nil
    end
    local col = math.floor(rx / stepX)
    local row = math.floor(ry / stepY)
    if col < 0 or col >= layout.columns or row < 0 or row >= layout.rows then
      return nil
    end
    local inTileX = rx - col * stepX
    local inTileY = ry - row * stepY
    if inTileX >= layout.tileWidth or inTileY >= layout.tileHeight then
      return nil
    end
    return tileByIndex(row * layout.columns + col)
  end

  ---Paint the sprite sheet, slice grid overlay, unused tile dimmers, and pin/hover frames.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@param dr table Scaled sheet draw rectangle.
  ---@param viewState table Current deck view flags.
  ---@param colors table Theme colors.
  function adapter:paintContent(gc, dr, viewState, colors)
    local img = activeSheetImage(viewState, colors)
    gc:drawImage(
      img,
      Rectangle(0, 0, self.sheetWidth, self.sheetHeight),
      Rectangle(dr.x, dr.y, dr.width, dr.height)
    )
    local layout = self.layout
    if not (layout and layout.columns * layout.rows <= 4096) then
      return
    end
    local sx = dr.width / self.sheetWidth
    local sy = dr.height / self.sheetHeight
    local stepX = layout.tileWidth + layout.spacingX
    local stepY = layout.tileHeight + layout.spacingY
    local gridColor = ImportPreviewDeck.makeColor(96, 198, 255, 130)
    local unusedColor = ImportPreviewDeck.makeColor(0, 0, 0, 135)
    local inner = dr.inner
    gc.color = gridColor
    for r = 0, layout.rows - 1 do
      local ty = dr.y + math.floor((layout.marginY + r * stepY) * sy)
      local th = math.max(1, math.floor(layout.tileHeight * sy))
      if not inner or (ty + th >= inner.y and ty <= inner.y + inner.height) then
        for c = 0, layout.columns - 1 do
          local tx = dr.x + math.floor((layout.marginX + c * stepX) * sx)
          local tw = math.max(1, math.floor(layout.tileWidth * sx))
          if not inner or (tx + tw >= inner.x and tx <= inner.x + inner.width) then
            local idx = r * layout.columns + c
            if idx >= layout.count then
              gc.color = unusedColor
              gc:fillRect(Rectangle(tx, ty, tw, th))
              gc.color = gridColor
            elseif viewState.showGrid and tw >= 4 and th >= 4 and gc.strokeRect then
              gc:strokeRect(Rectangle(tx, ty, tw, th))
            end
          end
        end
      end
    end

    ---Stroke a highlighted rectangle around one tile in the zoomed sheet viewport.
    ---@param tile? table Tile descriptor `{ srcX, srcY }`.
    ---@param strokeColor Color|table Outline color.
    local function strokeTile(tile, strokeColor)
      if not (tile and gc.strokeRect) then
        return
      end
      local hx = dr.x + math.floor(tile.srcX * sx)
      local hy = dr.y + math.floor(tile.srcY * sy)
      local hw = math.max(2, math.floor(layout.tileWidth * sx))
      local hh = math.max(2, math.floor(layout.tileHeight * sy))
      gc.color = strokeColor
      gc:strokeRect(Rectangle(hx, hy, hw, hh))
    end

    if viewState.pinnedIndex ~= nil then
      strokeTile(
        tileByIndex(viewState.pinnedIndex),
        ImportPreviewDeck.makeColor(100, 210, 255, 255)
      )
    end
    if viewState.hoverItem then
      strokeTile(viewState.hoverItem, ImportPreviewDeck.makeColor(255, 224, 92, 255))
    end
  end

  ---Paint the magnified tile inside the docked HUD loupe well.
  ---@param gc GraphicsContext Canvas graphics context.
  ---@param wellInner table Inner loupe rectangle.
  ---@param item table Inspected tile descriptor.
  ---@param viewState table Current deck view flags.
  ---@param colors table Theme colors.
  function adapter:paintLoupe(gc, wellInner, item, viewState, colors)
    local layout = self.layout
    if not (layout and item and self.sheetImage) then
      return
    end
    local _, tw, th = Theme.fitScale(
      6,
      math.max(1, wellInner.width - 2),
      math.max(1, wellInner.height - 2),
      layout.tileWidth,
      layout.tileHeight
    )
    local img = activeSheetImage(viewState, colors)
    gc:drawImage(
      img,
      Rectangle(item.srcX, item.srcY, layout.tileWidth, layout.tileHeight),
      Rectangle(
        wellInner.x + (wellInner.width - tw) // 2,
        wellInner.y + (wellInner.height - th) // 2,
        tw,
        th
      )
    )
  end

  ---Produce HUD readout lines and metadata chips for the docked inspector strip.
  ---@param item? table Currently inspected tile descriptor.
  ---@param viewState table Current deck view flags.
  ---@return table summary `{ title, subtitle, chips }`.
  function adapter:hudSummary(item, viewState)
    if not self.sheetImage then
      return {
        title = "No tileset image selected",
        subtitle = "Wheel to zoom · Drag to pan · Click any tile to pin",
        chips = { { text = "PNG / BMP / GIF / WebP / TGA" } },
      }
    end
    if self.layoutError then
      return {
        title = "Invalid slice grid",
        subtitle = self.layoutError,
        chips = {
          { text = string.format("Sheet %d×%d", self.sheetWidth, self.sheetHeight) },
          { text = "Check grid inputs", kind = "warn" },
        },
      }
    end
    local layout = self.layout
    local chips = {
      { text = string.format("Sheet %d×%d", self.sheetWidth, self.sheetHeight) },
    }
    if layout then
      chips[#chips + 1] = {
        text = string.format(
          "Tiles %d×%d (%d)",
          layout.tileWidth,
          layout.tileHeight,
          layout.count
        ),
      }
    end
    if self.charMapError then
      chips[#chips + 1] = { text = "Map error", kind = "warn" }
    end
    local map = self.charMap
    local title = "Hover a tile to inspect"
    local subtitle = self.charMapError or "Wheel to zoom · Drag to pan · Click to pin"
    if map and map.format == "playscii" and not self.charMapError then
      title = string.format("Playscii grid %d × %d", map.columns, map.rows)
      subtitle = string.format("%d generated keys", map.generated)
      if map.selectors > 0 then
        subtitle = subtitle .. string.format(" · %d presentation selectors removed", map.selectors)
      end
      if map.filename ~= "" and U.basename(map.filename) ~= U.basename(self.imagePath) then
        subtitle = subtitle .. " · Header names " .. U.basename(map.filename)
      end
    end
    if item then
      local charLabel = ImportPreviewDeck.formatCharLabel(item.char)
      title = string.format("#%d (%d,%d) · %s", item.index, item.col, item.row, charLabel)
      if self.charMapError then
        subtitle = self.charMapError
      elseif map and map.format == "playscii" then
        local i = item.index + 1
        local authored = map.authored[i]
        if authored ~= item.char then
          title = string.format("(%d,%d) · %s", item.col, item.row, charLabel)
          subtitle = string.format("Tileset glyph #%d", item.index)
          if authored and authored ~= " " then
            subtitle = subtitle .. " · Variant of " .. ImportPreviewDeck.formatCharLabel(authored)
          end
        elseif map.labels[i] then
          subtitle = "Authored " .. map.labels[i] .. " · Presentation selector removed"
        else
          subtitle = ImportPreviewDeck.unicodeName(item.char)
        end
      else
        local uname = ImportPreviewDeck.unicodeName(item.char)
        subtitle = uname ~= "" and uname or "Auto-assigned character"
      end
    end
    return { title = title, subtitle = subtitle, chips = chips }
  end

  -- Bind self into adapter methods so `adapter` reads controller fields directly.
  setmetatable(adapter, { __index = self })
  local deck = ImportPreviewDeck.new(adapter)
  self.deck = deck

  ---Synchronize public fields exposed for direct inspection and tests.
  local function syncState()
    self.drawRect = deck.drawRect
    self.hoverTile = deck.hoverItem
  end

  ---Load a sheet image from disk (or accept an injected image in tests).
  ---@param path string? Image file path.
  ---@param injectedImage? Image Optional preloaded image (for tests).
  ---@param reload? boolean Reload an already selected path.
  ---@return boolean loaded True when a valid image is loaded.
  function self:setImage(path, injectedImage, reload)
    if type(path) ~= "string" or path == "" then
      self.imagePath = nil
      self.sheetImage = nil
      self.sheetPalette = nil
      self.sheetWidth, self.sheetHeight = 0, 0
      self.layout, self.layoutError = nil, nil
      self.characters, self.charMapError = nil, nil
      self.maskCacheKey, self.maskCacheImage = nil, nil
      deck:resetView()
      syncState()
      return false
    end
    if self.imagePath == path and self.sheetImage and not reload then
      return true
    end
    local img, palette = injectedImage, nil
    if not img then
      local ok, loaded = pcall(Tileset.loadSheet, path)
      if not ok or not loaded or loaded.width <= 0 or loaded.height <= 0 then
        self.imagePath = path
        self.sheetImage = nil
        self.sheetPalette = nil
        self.sheetWidth, self.sheetHeight = 0, 0
        self.layout = nil
        self.layoutError = "Could not read image file"
        self.maskCacheKey, self.maskCacheImage = nil, nil
        deck:resetView()
        syncState()
        return false
      end
      img, palette = loaded.image, loaded.palette
    end
    self.imagePath = path
    self.sheetImage = img
    self.sheetPalette = palette
    self.sheetWidth, self.sheetHeight = img.width, img.height
    self.layoutError = nil
    self.maskCacheKey, self.maskCacheImage = nil, nil
    -- Start every sheet at crisp 2x zoom, as in the Import Font panel.
    deck:resetView()
    syncState()
    return true
  end

  ---Update `.char` map path and refresh character assignments.
  ---@param path string? Optional `.char` file path.
  ---@param reload? boolean Reload an already selected path.
  function self:setCharPath(path, reload)
    path = (type(path) == "string" and path ~= "") and path or nil
    if path == self.charPath and not reload then
      return
    end
    self.charPath, self.charMap, self.charReadError = path, nil, nil
    if path then
      local ok, result = pcall(Charmap.readFile, path)
      if ok then
        self.charMap = result
      else
        self.charReadError = U.cleanError(result)
      end
    end
    refreshCharacters()
    if deck.hoverItem and deck.hoverItem.index ~= nil then
      deck.hoverItem = tileByIndex(deck.hoverItem.index)
    end
    syncState()
  end

  ---Resolve and validate grid slicing parameters against the loaded image.
  ---@param params table `{ columns, rows, count, margin, spacing, colorMode }`.
  ---@return boolean valid True when slicing parameters are valid.
  function self:setLayout(params)
    params = params or {}
    self.colorMode = params.colorMode == "native" and "native" or "remap"
    if not self.sheetImage or self.sheetWidth <= 0 or self.sheetHeight <= 0 then
      self.layout = nil
      syncState()
      return false
    end
    local ok, layout = pcall(function()
      local function number(value, name)
        if value ~= nil and value ~= "" then
          return U.check(tonumber(value), name .. " must be a number")
        end
      end
      return Loader.resolveTilesetLayout(self.sheetWidth, self.sheetHeight, self.charMap, {
        columns = number(params.columns, "Columns"),
        rows = number(params.rows, "Rows"),
        count = number(params.count, "Count"),
        margin = number(params.margin, "Margin"),
        spacing = number(params.spacing, "Spacing"),
      })
    end)
    if ok then
      self.layout = layout
      self.layoutError = nil
      if deck.pinnedIndex ~= nil and deck.pinnedIndex >= layout.count then
        deck.pinnedIndex = nil
      end
      if deck.hoverItem and deck.hoverItem.index >= layout.count then
        deck.hoverItem = nil
      end
      refreshCharacters()
      if deck.hoverItem then
        deck.hoverItem = tileByIndex(deck.hoverItem.index)
      end
      syncState()
      return true
    end
    self.layout = nil
    self.layoutError = U.cleanError(layout)
    self.characters = nil
    self.charMapError = self.charReadError
    deck.hoverItem = nil
    deck.pinnedIndex = nil
    syncState()
    return false
  end

  ---Compute the tile under pointer coordinates in the sheet preview well.
  ---@param x number Pointer X.
  ---@param y number Pointer Y.
  ---@return table? hit Tile descriptor or nil.
  function self:hitTest(x, y)
    return adapter:hitTest(x, y, deck.drawRect)
  end

  ---Handle mouse movement across the preview deck.
  ---@param ev table Mouse event `{ x, y }`.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleMouseMove(ev)
    local dirty = deck:handleMouseMove(ev)
    syncState()
    return dirty
  end

  ---Handle mouse down on toolbar buttons or viewport.
  ---@param ev table Mouse event `{ x, y, button }`.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleMouseDown(ev)
    local dirty = deck:handleMouseDown(ev)
    syncState()
    return dirty
  end

  ---Handle mouse up on toolbar buttons or viewport.
  ---@param ev table Mouse event `{ x, y, button }`.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleMouseUp(ev)
    local dirty = deck:handleMouseUp(ev)
    syncState()
    return dirty
  end

  ---Handle mouse wheel zoom inside the grid viewport.
  ---@param ev table Mouse wheel event.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleWheel(ev)
    local dirty = deck:handleWheel(ev)
    syncState()
    return dirty
  end

  ---Handle trackpad pinch zoom inside the grid viewport.
  ---@param ev table Touch magnify event.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleTouchMagnify(ev)
    local dirty = deck:handleTouchMagnify(ev)
    syncState()
    return dirty
  end

  ---Handle double-click zoom toggle inside the grid viewport.
  ---@param ev table Mouse event.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleDoubleClick(ev)
    local dirty = deck:handleDoubleClick(ev)
    syncState()
    return dirty
  end

  ---Handle keyboard navigation and zoom shortcuts.
  ---@param ev table Key event.
  ---@return boolean dirty True when canvas needs repaint.
  function self:handleKeyDown(ev)
    local dirty = deck:handleKeyDown(ev)
    syncState()
    return dirty
  end

  ---Paint the Canvas-First Loupe Deck for the tileset slicer.
  ---@param gc GraphicsContext Canvas graphics context.
  function self:paint(gc)
    deck:paint(gc)
    syncState()
  end

  return self
end

---Open the library-only Import Tileset dialog with Canvas-First Loupe Deck preview.
---@param deps table `{ dialog, library, guard, onLibraryChanged? }`.
---@param options? table `{ title?, singleton? }`.
---@return Dialog? dialog Opened dialog, or nil when an existing singleton dialog was focused.
function M.open(deps, options)
  options = options or {}
  local library = deps.library
  local singleton = options.singleton or "importTileset"
  if deps.focusDialog and deps.focusDialog(singleton) then
    return
  end

  local d = deps.dialog(options.title or "Import Tileset", {
    singleton = singleton,
    resizeable = true,
  })
  local preview = M.newPreview()

  ---Synchronize preview canvas and dependent controls with current dialog inputs.
  ---@param source? "image"|"map" File picker that changed.
  local function syncPreview(source)
    local path = d.data.tsPath
    local prevPath = preview.imagePath
    local previousMap = preview.charMap
    local loaded = preview:setImage(path, nil, source == "image")
    local charPath = d.data.tsCharPath
    local hasChar = type(charPath) == "string" and charPath ~= ""
    d:modify({ id = "tsClearChar", enabled = hasChar })
    preview:setCharPath(charPath, source == "map")
    if loaded and path ~= prevPath then
      local baseName = U.basename(path):gsub("%.[A-Za-z0-9]+$", "")
      local clean = FontNames.clean(baseName)
      if clean then
        d:modify({ id = "tsDisplayName", text = clean })
      end
    end
    local map = preview.charMap
    if source and map and map.format == "playscii" then
      d:modify({ id = "tsColumns", text = tostring(map.columns) })
      d:modify({ id = "tsRows", text = tostring(map.rows) })
      d:modify({ id = "tsCount", text = tostring(map.count) })
    elseif
      loaded
      and (
        (source == "image" and path ~= prevPath)
        or (source == "map" and previousMap and previousMap.format == "playscii")
      )
    then
      local cols, rows = Tileset.suggestGrid(preview.sheetWidth, preview.sheetHeight)
      d:modify({ id = "tsColumns", text = tostring(cols) })
      d:modify({ id = "tsRows", text = tostring(rows) })
      d:modify({ id = "tsCount", text = "" })
    end
    local isNative = d.data.tsColorMode == COLOR_LABELS[2]
    preview:setLayout({
      columns = d.data.tsColumns,
      rows = d.data.tsRows,
      count = d.data.tsCount,
      margin = d.data.tsMargin,
      spacing = d.data.tsSpacing,
      colorMode = isNative and "native" or "remap",
    })
    d:modify({
      id = "tsSaveLibrary",
      enabled = not library.error and preview.layout ~= nil and preview.characters ~= nil,
    })
    d:repaint()
  end

  ---Validate current tileset form inputs and build a candidate from the preview snapshot.
  ---@return table candidate Inspected tileset candidate.
  ---@return string displayName Validated display name.
  local function buildCandidate()
    local data = d.data
    local imgPath = data.tsPath
    U.check(type(imgPath) == "string" and imgPath ~= "", "Choose a tileset image file")
    local layout = U.check(preview.layout, preview.layoutError or "Check the slice grid")
    U.check(preview.characters, preview.charMapError or "Check the .char map")
    local candidate = Loader.tilesetCandidate({
      imagePath = imgPath,
      charPath = data.tsCharPath,
      image = U.check(preview.sheetImage, "Tileset image is unavailable. Select it again."),
      palette = preview.sheetPalette,
      map = preview.charMap,
      layout = layout,
      colorMode = preview.colorMode,
      maskMode = "textmode",
    })
    local name = U.check(
      FontNames.clean(data.tsDisplayName),
      "Enter a display name of 1–128 characters without control characters"
    )
    candidate.portableName = name
    candidate.portableTileset.name = name
    return candidate, name
  end

  local saveOnly = deps.guard(function()
    U.check(not library.error, "Saved Library unavailable")
    local candidate, name = buildCandidate()
    local staged = library:stageTileset(candidate, name)
    library:commit(staged)
    if staged.duplicate then
      app.alert({
        text = {
          "This tileset is already in your Library.",
          "Its existing name will be used.",
        },
      })
    end
    if deps.onLibraryChanged then
      deps.onLibraryChanged({ id = staged.id, kind = "user" })
    end
    d:close()
  end)

  -- Zone 1: Source image
  d:label({ text = "Tileset image", hexpand = false })
    :samerow()
    :file({
      id = "tsPath",
      title = "Choose a tileset image sheet",
      open = true,
      filetypes = { "png", "bmp", "gif", "webp", "tga" },
      onchange = function()
        syncPreview("image")
      end,
    })
    :newrow()

  -- Zone 2: Full-Width Canvas-First Loupe Deck
  ImportPreviewDeck.attachCanvas(d, "tsPreview", preview, {
    width = M.CANVAS_WIDTH,
    height = M.CANVAS_HEIGHT,
    vexpand = true,
  })

  -- Zone 3: Compact Parameter Deck
  d:separator({})
  Controls.addAlignedLabel(d, "tsCharPathLabel", ".char map")
    :samerow()
    :file({
      id = "tsCharPath",
      title = "Choose an optional .char character map",
      open = true,
      filetypes = { "char", "txt" },
      onchange = function()
        syncPreview("map")
      end,
    })
    :samerow()
    :button({
      id = "tsClearChar",
      text = "Clear",
      enabled = false,
      hexpand = false,
      onclick = function()
        d:modify({ id = "tsCharPath", filename = "" })
        syncPreview("map")
      end,
    })
    :newrow()
  Controls.addAlignedLabel(d, "tsColumnsLabel", "Cols", 50)
    :samerow()
    :entry({
      id = "tsColumns",
      text = "16",
      onchange = function()
        syncPreview()
      end,
    })
    :samerow()
    :label({ text = "Rows", hexpand = false })
    :samerow()
    :entry({
      id = "tsRows",
      text = "16",
      onchange = function()
        syncPreview()
      end,
    })
    :samerow()
    :label({ text = "Count", hexpand = false })
    :samerow()
    :entry({
      id = "tsCount",
      text = "",
      onchange = function()
        syncPreview()
      end,
    })
    :newrow()
  Controls.addAlignedLabel(d, "tsMarginLabel", "Margin")
    :samerow()
    :entry({
      id = "tsMargin",
      text = "0",
      onchange = function()
        syncPreview()
      end,
    })
    :samerow()
    :label({ text = "Spacing", hexpand = false })
    :samerow()
    :entry({
      id = "tsSpacing",
      text = "0",
      onchange = function()
        syncPreview()
      end,
    })
    :newrow()
  Controls.addAlignedLabel(d, "tsColorModeLabel", "Color")
    :samerow()
    :combobox({
      id = "tsColorMode",
      options = COLOR_LABELS,
      option = COLOR_LABELS[1],
      onchange = function()
        syncPreview()
      end,
    })
    :separator({})

  -- Zone 4: Library identity & save action
  Controls.addAlignedLabel(d, "tsDisplayNameLabel", "Display name")
    :samerow()
    :entry({
      id = "tsDisplayName",
      text = "",
    })
    :newrow()
    :button({
      id = "tsCancel",
      text = "Cancel",
      onclick = function()
        d:close()
      end,
    })
    :samerow()
    :button({
      id = "tsSaveLibrary",
      text = "Save to Library",
      focus = true,
      enabled = false,
      onclick = saveOnly,
    })

  d:show({ wait = false })
  d:repaint()
  return d
end

return M
