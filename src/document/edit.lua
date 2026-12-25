local U = require("src.core.util")
local Base = require("src.document.base")
local Migrate = require("src.document.migrate")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Validate = require("src.document.validate")
local Loader = require("src.fonts.loader")
local Repertoire = require("src.fonts.repertoire")
local StampState = require("src.document.stamp_state")
local Remap = require("src.document.remap")
local M = {}
local pc = app.pixelColor

---Capture occupied selected cells and their bounding grid.
---@param sprite Sprite Source document.
---@param layer Layer Text layer to inspect.
---@param frame Frame|integer Frame or frame number.
---@param options table? Detached selection and cooperative checkpoint.
---@return table selection Captured cells, count, and bounding dimensions.
function M.selectedCells(sprite, layer, frame, options)
  options = options or {}
  Model.editable(sprite, layer)
  local cel = layer:cel(U.frameNumber(frame))
  local selected = options.selection or sprite.selection
  if not cel or selected.isEmpty then
    return { cells = {}, count = 0, columns = 0, rows = 0 }
  end
  if not options.validated then
    if options.checkpoint then
      local issues = Validate.run(sprite, layer, { checkpoint = options.checkpoint })
      U.check(#issues == 0, Validate.text(issues))
    else
      Validate.requireValid(sprite, layer)
    end
    options.validationComplete = true
  end
  local geometry = Model.geometry(sprite)
  local cells = {}
  local minX, minY, maxX, maxY
  for pixel in cel.image:pixels() do
    if pixel.x == 0 and options.checkpoint then
      options.checkpoint()
    end
    if
      Base.isCellSelected(
        sprite,
        geometry,
        cel.position.x + pixel.x * geometry.cellWidth,
        cel.position.y + pixel.y * geometry.cellHeight,
        selected
      )
    then
      local meta, flags = Profile.decode(layer, pixel())
      if meta then
        cells[#cells + 1] = {
          col = pixel.x,
          row = pixel.y,
          glyphKey = meta.glyphKey,
          foregroundRGBA = meta.foregroundRGBA,
          backgroundRGBA = meta.backgroundRGBA,
          flags = flags or 0,
        }
        minX = minX and math.min(minX, pixel.x) or pixel.x
        minY = minY and math.min(minY, pixel.y) or pixel.y
        maxX = maxX and math.max(maxX, pixel.x) or pixel.x
        maxY = maxY and math.max(maxY, pixel.y) or pixel.y
      end
    end
  end
  if #cells == 0 then
    return { cells = {}, count = 0, columns = 0, rows = 0 }
  end
  table.sort(cells, function(a, b)
    if a.row ~= b.row then
      return a.row < b.row
    end
    return a.col < b.col
  end)
  return {
    cells = cells,
    count = #cells,
    minCol = minX,
    minRow = minY,
    columns = maxX - minX + 1,
    rows = maxY - minY + 1,
  }
end

---Transform occupied selected cells in a single transaction.
---@param sprite Sprite Source document.
---@param layer Layer Text layer to edit.
---@param frame Frame|integer Frame or frame number.
---@param transform fun(metadata: table, flags: integer): integer? Maps a cell to a replacement tile value.
---@param collectTiles? boolean Collect distinct destination tile values for the changed cells.
---@return integer count Number of changed cells.
---@return integer[]? tiles Distinct written tiles in first-write order, if requested.
function M.change(sprite, layer, frame, transform, collectTiles)
  Model.editable(sprite, layer, frame)
  Validate.requireValid(sprite, layer)
  local cel = layer:cel(U.frameNumber(frame))
  if not cel then
    return 0
  end
  local image, count = cel.image:clone(), 0
  local tiles, seen
  if collectTiles then
    tiles, seen = {}, {}
  end
  local geometry = Model.geometry(sprite)
  local selection = sprite.selection
  app.transaction("Edit Text Cells", function()
    for pixel in image:pixels() do
      if
        Base.isCellSelected(
          sprite,
          geometry,
          cel.position.x + pixel.x * geometry.cellWidth,
          cel.position.y + pixel.y * geometry.cellHeight,
          selection
        )
      then
        local meta, flags = Profile.decode(layer, pixel())
        if meta then
          local newValue = transform(meta, flags)
          if newValue and newValue ~= pixel() then
            pixel(newValue)
            count = count + 1
            if tiles and not seen[newValue] then
              seen[newValue] = true
              tiles[#tiles + 1] = newValue
            end
          end
        end
      end
    end
    if count > 0 then
      cel.image = image
    end
  end)
  return count, tiles
end

---Replace selected cell attributes while preserving unspecified values.
---@param sprite Sprite Source document.
---@param layer Layer Text layer to edit.
---@param frame Frame|integer Frame or frame number.
---@param fg string? Replacement foreground RGBA color.
---@param bg string? Replacement background RGBA color.
---@param glyph string? Replacement glyph.
---@param orientation integer? Replacement orientation flags.
---@return integer count Number of changed cells.
---@return integer[]? tiles Distinct written tiles when replacing glyphs.
function M.recolor(sprite, layer, frame, fg, bg, glyph, orientation)
  local id = Model.editable(sprite, layer, frame)
  if glyph then
    Repertoire.scalar(glyph)
  end
  return M.change(sprite, layer, frame, function(meta, flags)
    return Profile.orientedTile(
      sprite,
      id,
      glyph or meta.glyphKey,
      fg or meta.foregroundRGBA,
      bg or meta.backgroundRGBA,
      orientation == nil and flags or orientation
    )
  end, glyph ~= nil)
end

---Insert text into a text layer, expanding the cel when needed.
---@param sprite Sprite Destination document.
---@param layer Layer Destination text layer.
---@param frame Frame|integer Frame or frame number.
---@param text string Text to insert.
---@param col integer Starting grid column.
---@param row integer Starting grid row.
---@param fg string Foreground RGBA color.
---@param bg string Background RGBA color.
---@param tabSize? integer Tab width in cells; defaults to four.
---@return integer count Number of cells written.
function M.insert(sprite, layer, frame, text, col, row, fg, bg, tabSize)
  local id = Model.editable(sprite, layer, frame)
  Validate.requireValid(sprite, layer)
  U.integer(col, "Column", 0, 4095)
  U.integer(row, "Row", 0, 4095)
  tabSize = U.integer(tabSize or 4, "Tab width", 1, 16)
  local g = Model.geometry(sprite)
  local extent = Model.coverage(sprite, g)
  local cols, rows = extent.columns, extent.rows
  local originalCol, writes, keys = col, {}, {}
  local index = Profile.index(sprite, id)
  for _, cp in utf8.codes(text:gsub("^\239\187\191", ""):gsub("\r\n", "\n"):gsub("\r", "\n")) do
    if cp == 10 then
      col, row = originalCol, row + 1
    elseif cp == 9 then
      col = originalCol + ((col - originalCol) // tabSize + 1) * tabSize
    else
      local key = utf8.char(cp)
      Repertoire.scalar(key)
      keys[#keys + 1] = key
      U.check(
        col < cols and row < rows,
        "Text exceeds the canvas; choose a smaller block or a larger grid"
      )
      writes[#writes + 1] =
        { col = col + extent.firstCol, row = row + extent.firstRow, glyph = key }
      col = col + 1
    end
  end
  Repertoire.budget(index.profile, #index.order + #Repertoire.missing(index.glyphs, keys))
  if #writes == 0 then
    return 0
  end
  local image, cel, minX, minY = Model.expandTilemapCel(
    sprite,
    layer,
    U.frameNumber(frame),
    g,
    extent.firstCol,
    extent.firstRow,
    cols,
    rows
  )
  app.transaction("Insert Text Cells", function()
    Profile.ensureCharacters(sprite, id, keys)
    for _, write in ipairs(writes) do
      image:drawPixel(
        write.col - minX,
        write.row - minY,
        Profile.variant(sprite, id, write.glyph, fg, bg)
      )
    end
    local position = Point(g.originX + minX * g.cellWidth, g.originY + minY * g.cellHeight)
    if cel then
      cel.image = image
      cel.position = position
    else
      sprite:newCel(layer, U.frameNumber(frame), image, position)
    end
  end)
  return #writes
end

---Resolve a frame argument into unique, sorted frame numbers.
---@param layer Layer Text layer to inspect.
---@param frames? any One frame, a frame list, or nil for every cel.
---@return integer[] numbers Selected frame numbers.
local function frameNumbers(layer, frames)
  if frames == nil then
    local result = {}
    for _, cel in ipairs(layer.cels) do
      result[#result + 1] = cel.frameNumber
    end
    table.sort(result)
    return result
  end
  local values = type(frames) == "table" and not frames.frameNumber and not frames.layer and frames
    or { frames }
  local seen, result = {}, {}
  for _, value in ipairs(values) do
    local number = U.frameNumber(value)
    if not seen[number] then
      seen[number] = true
      result[#result + 1] = number
    end
  end
  table.sort(result)
  return result
end

---Validate and collect the cels selected by a frame argument.
---@param sprite Sprite Source document.
---@param layer Layer Text layer to inspect.
---@param frames? any One frame, a frame list, or nil for every cel.
---@return Cel[] cels Selected existing cels.
local function selectedCels(sprite, layer, frames)
  local cels = {}
  if frames == nil then
    Validate.requireValid(sprite, layer)
    for _, cel in ipairs(layer.cels) do
      cels[#cels + 1] = cel
    end
    return cels
  end
  for _, number in ipairs(frameNumbers(layer, frames)) do
    local issues = Validate.run(sprite, layer, { frame = number })
    U.check(#issues == 0, Validate.text(issues))
    local cel = layer:cel(number)
    if cel then
      cels[#cels + 1] = cel
    end
  end
  return cels
end

---List distinct characters used by selected cels of a text layer.
---@param sprite Sprite Source document.
---@param layer Layer Text layer to inspect.
---@param frames? any One frame, a frame list, or nil for every cel.
---@return string[] keys Characters in first-seen order.
function M.characters(sprite, layer, frames)
  local cels = selectedCels(sprite, layer, frames)
  local keys, seen = {}, {}
  for _, cel in ipairs(cels) do
    for pixel in cel.image:pixels() do
      local meta = Profile.decode(layer, pixel())
      if meta and not seen[meta.glyphKey] then
        keys[#keys + 1], seen[meta.glyphKey] = meta.glyphKey, true
      end
    end
  end
  return keys
end

-- Capture all stored frames and bindings, including hidden and linked cels.
---Capture a signature of layer content, bindings, and document geometry.
---@param sprite Sprite Source document.
---@param layer Layer Text layer to inspect.
---@param frames? any One frame, a frame list, or nil for every cel.
---@return string signature Signature used to detect stale operations.
function M.layerSignature(sprite, layer, frames)
  Model.editable(sprite, layer)
  local tilesetIndex = 0
  for i, tileset in ipairs(sprite.tilesets) do
    if tileset == layer.tileset then
      tilesetIndex = i
      break
    end
  end
  local parts = {
    tostring(layer.uuid),
    tilesetIndex,
    json.encode(Model.meta(layer)),
    json.encode(Model.geometry(sprite)),
    sprite.width,
    sprite.height,
    #sprite.frames,
  }
  local ids = { [Model.meta(layer).fontProfileId] = true }
  local selectedFrames = {}
  if frames ~= nil then
    for _, frameNumber in ipairs(frameNumbers(layer, frames)) do
      selectedFrames[frameNumber] = true
    end
  end
  local selected = {}
  for _, cel in ipairs(layer.cels) do
    local frameNumber = cel.frameNumber
    if frames == nil or selectedFrames[frameNumber] then
      selected[frameNumber] = true
      ids[Model.celProfileId(sprite, layer, cel)] = true
      parts[#parts + 1] = json.encode(Model.meta(cel))
    end
  end
  local profileIds = {}
  for id in pairs(ids) do
    profileIds[#profileIds + 1] = id
  end
  table.sort(profileIds)
  for _, id in ipairs(profileIds) do
    local index = Profile.index(sprite, id)
    parts[#parts + 1] = id .. json.encode(Model.meta(index.masks))
    for _, key in ipairs(index.order) do
      local source = index.glyphs[key]
      parts[#parts + 1] = json.encode(Model.meta(source.tile)) .. U.hash(source.tile.image.bytes)
    end
  end
  for _, cel in ipairs(layer.cels) do
    if selected[cel.frameNumber] then
      parts[#parts + 1] = table.concat(
        { cel.frameNumber, cel.image.id, U.hash(cel.image.bytes), cel.position.x, cel.position.y },
        ":"
      )
    end
  end
  return table.concat(parts, "|")
end

---Find selected cel characters absent from the target font profile.
---@param sprite Sprite Source document.
---@param layer Layer Text layer to inspect.
---@param id string Target profile identifier.
---@param frames? any One frame, a frame list, or nil for every cel.
---@return string[] missing Missing character keys.
function M.missing(sprite, layer, id, frames)
  local target = Profile.index(sprite, id)
  local missing = {}
  local cels = selectedCels(sprite, layer, frames)
  for _, cel in ipairs(cels) do
    for pixel in cel.image:pixels() do
      local meta = Profile.decode(layer, pixel())
      if meta and not target.glyphs[meta.glyphKey] then
        missing[meta.glyphKey] = true
      end
    end
  end
  local result = {}
  for key in pairs(missing) do
    result[#result + 1] = key
  end
  table.sort(result)
  return result
end

---Resolve and persist primary and secondary stamps for a replacement target profile.
---@param sprite Sprite Document containing the layer.
---@param layer Layer Text layer to update.
---@param targetId string Installed target font profile identifier.
---@param preferred? table Optional preferred stamp snapshot.
---@param previousStates? table<string, table> Saved stamp states captured before pruning.
local function seedTargetStamps(sprite, layer, targetId, preferred, previousStates)
  local index = Profile.index(sprite, targetId)
  local defaultPrimary, defaultSecondary = Profile.defaultStamps(index)
  if not defaultPrimary then
    return
  end
  local existing = StampState.read(layer, targetId)
  if existing and not preferred then
    StampState.reconcileLayer(sprite, layer, targetId)
    return
  end

  local native = Profile.isNativeColor(index.profile)
  local defaultFg, defaultBg = Profile.defaultStampColors(index.profile)
  local validMask = pc.TILE_XFLIP | pc.TILE_YFLIP | pc.TILE_DFLIP

  local function supportedGlyph(glyph)
    local entry = type(glyph) == "string" and index.glyphs[glyph] or nil
    return entry and entry.meta and not entry.meta.renderFallback and glyph or nil
  end

  local function sanitizeFlags(flags)
    if math.type(flags) == "integer" and flags >= 0 and (flags & ~validMask) == 0 then
      return flags
    end
    return 0
  end

  local fallbackState
  if not preferred and previousStates then
    for _, state in pairs(previousStates) do
      fallbackState = state
      break
    end
  end

  local primaryFg, primaryBg = defaultFg, defaultBg
  local secondaryFg, secondaryBg = defaultFg, defaultBg
  if not native then
    if preferred and U.isHexColor(preferred.fg) and U.isHexColor(preferred.bg) then
      primaryFg, primaryBg = preferred.fg, preferred.bg
      secondaryFg = U.isHexColor(preferred.secondaryFg) and preferred.secondaryFg or primaryFg
      secondaryBg = U.isHexColor(preferred.secondaryBg) and preferred.secondaryBg or primaryBg
    elseif fallbackState and fallbackState.primary then
      primaryFg, primaryBg = fallbackState.primary.fg, fallbackState.primary.bg
      if fallbackState.secondary then
        secondaryFg, secondaryBg = fallbackState.secondary.fg, fallbackState.secondary.bg
      else
        secondaryFg, secondaryBg = primaryFg, primaryBg
      end
    end
  end

  local keptPrimary = preferred and supportedGlyph(preferred.glyph) or nil
  local primaryGlyph = keptPrimary or defaultPrimary
  local primaryFlags = keptPrimary and sanitizeFlags(preferred.flags) or 0
  local primaryEmpty = preferred and preferred.primaryEmpty == true or nil

  local keptSecondary = preferred and supportedGlyph(preferred.bgGlyph) or nil
  local secondaryGlyph = keptSecondary or defaultSecondary or primaryGlyph
  local secondaryFlags = keptSecondary and sanitizeFlags(preferred.bgFlags) or 0

  local targetState = {
    primary = {
      glyph = primaryGlyph,
      fg = primaryFg,
      bg = primaryBg,
      flags = primaryFlags,
      empty = primaryEmpty,
    },
    secondary = {
      glyph = secondaryGlyph,
      fg = secondaryFg,
      bg = secondaryBg,
      flags = secondaryFlags,
    },
  }

  if not targetState.primary.empty then
    Profile.orientedTile(
      sprite,
      targetId,
      targetState.primary.glyph,
      targetState.primary.fg,
      targetState.primary.bg,
      targetState.primary.flags
    )
  end
  Profile.orientedTile(
    sprite,
    targetId,
    targetState.secondary.glyph,
    targetState.secondary.fg,
    targetState.secondary.bg,
    targetState.secondary.flags
  )

  local byProfile = StampState.readAll(layer)
  if byProfile then
    byProfile[targetId] = targetState
    StampState.replaceProfiles(layer, byProfile)
  end
end

---Drop saved stamp profiles that no longer belong to a layer.
---@param sprite Sprite Document containing the layer.
---@param layer Layer Text layer to update.
local function pruneStampProfiles(sprite, layer)
  local saved = {}
  for id in pairs(Model.layerProfiles(sprite, layer)) do
    local state = StampState.read(layer, id)
    if state then
      saved[id] = state
    end
  end
  StampState.replaceProfiles(layer, saved)
end

---Return profile identifiers that are no longer used by any layer or cel.
---@param sprite Sprite Document to inspect.
---@param candidates table<string, boolean> Previous profile identifiers.
---@return boolean unused Whether a candidate profile became unreferenced.
local function hasUnusedProfiles(sprite, candidates)
  local used = {}
  for _, candidate in ipairs(Model.layers(sprite)) do
    if Model.layerManaged(candidate) then
      for id in pairs(Model.layerProfiles(sprite, candidate)) do
        used[id] = true
      end
    end
  end
  for id in pairs(candidates) do
    if not used[id] then
      return true
    end
  end
  return false
end

---Apply a cel-granular or whole-layer font replacement in one transaction.
---@param sprite Sprite Document containing the layer.
---@param layer Layer Text layer to update.
---@param targetId string Installed target font profile identifier.
---@param options table Replacement scope (`title`, `missing`, `descriptors`, `previousIds`, `afterRemap`).
local function applyFontReplacement(sprite, layer, targetId, options)
  app.transaction(options.title, function()
    if Migrate.ensureV2(sprite) then
      Profile.invalidate()
    end
    Profile.ensureCharacters(sprite, targetId, options.missing)
    Remap.cels(sprite, options.descriptors)
    options.afterRemap()
    local previousStates = StampState.readAll(layer)
    pruneStampProfiles(sprite, layer)
    seedTargetStamps(sprite, layer, targetId, options.stamps, previousStates)
    if hasUnusedProfiles(sprite, options.previousIds) then
      Migrate.compactSharedPaint(sprite)
    end
  end)
  Profile.invalidate()
end

---Replace the font used by selected cels on one text layer.
---@param sprite Sprite Document containing the layer.
---@param layer Layer Text layer to update.
---@param frames integer[] Frames to change.
---@param targetId string Installed target font profile identifier.
---@param stamps? table Optional preferred stamp snapshot to carry into the target profile.
function M.replaceCelsFont(sprite, layer, frames, targetId, stamps)
  local numbers = frameNumbers(layer, frames)
  U.check(#numbers > 0, "Select at least one frame")
  Model.editable(sprite, layer, numbers[1])
  Validate.requireValid(sprite, layer)
  Profile.index(sprite, targetId)
  local missing = M.missing(sprite, layer, targetId, numbers)
  local layerDefaultId = Model.meta(layer).fontProfileId
  local previousIds = {}
  local descriptors = {}
  local celsByFrame = {}
  for _, number in ipairs(numbers) do
    local cel = layer:cel(number)
    if cel then
      local sourceId = Model.celProfileId(sprite, layer, cel)
      previousIds[sourceId] = true
      celsByFrame[number] = cel
      if sourceId ~= targetId then
        descriptors[#descriptors + 1] = {
          layer = layer,
          cel = cel,
          sourceId = sourceId,
          targetId = targetId,
        }
      end
    end
  end
  local geometry = Model.geometry(sprite)
  applyFontReplacement(sprite, layer, targetId, {
    title = "Replace Cel Font",
    missing = missing,
    descriptors = descriptors,
    previousIds = previousIds,
    stamps = stamps,
    afterRemap = function()
      for _, number in ipairs(numbers) do
        local cel = celsByFrame[number]
        if cel then
          Profile.bindCel(cel, targetId, layerDefaultId)
        elseif targetId ~= layerDefaultId then
          cel = sprite:newCel(
            layer,
            number,
            Image(1, 1, ColorMode.TILEMAP),
            Point(geometry.originX, geometry.originY)
          )
          Profile.bindCel(cel, targetId, layerDefaultId)
        end
      end
    end,
  })
end

---Replace the font used by one cel.
---@param sprite Sprite Document containing the layer.
---@param layer Layer Text layer to update.
---@param frame Frame|Cel|integer Target cel or frame.
---@param targetId string Installed target font profile identifier.
function M.replaceCelFont(sprite, layer, frame, targetId)
  M.replaceCelsFont(sprite, layer, { U.frameNumber(frame) }, targetId)
end

---Reset one cel to its layer's default font.
---@param sprite Sprite Document containing the layer.
---@param layer Layer Text layer to update.
---@param frame Frame|Cel|integer Target cel or frame.
function M.resetCelFont(sprite, layer, frame)
  M.replaceCelFont(sprite, layer, frame, Model.meta(layer).fontProfileId)
end

---Replace a layer font and remap its cels and saved stamps.
---@param sprite Sprite Document to update.
---@param layer Layer Text layer to update.
---@param id string Target profile identifier.
---@param stamps? table Optional preferred stamp snapshot to carry into the target profile.
function M.replaceFont(sprite, layer, id, stamps)
  Model.editable(sprite, layer)
  Validate.requireValid(sprite, layer)
  local missing = M.missing(sprite, layer, id)
  Profile.index(sprite, id)
  local previousIds = Model.layerProfiles(sprite, layer)
  local descriptors = {}
  for _, cel in ipairs(layer.cels) do
    local sourceId = Model.celProfileId(sprite, layer, cel)
    descriptors[#descriptors + 1] = {
      layer = layer,
      cel = cel,
      sourceId = sourceId,
      targetId = id,
    }
  end
  applyFontReplacement(sprite, layer, id, {
    title = "Replace Text Layer Font",
    missing = missing,
    descriptors = descriptors,
    previousIds = previousIds,
    stamps = stamps,
    afterRemap = function()
      for _, cel in ipairs(layer.cels) do
        Profile.bindCel(cel, id, id)
      end
      local targetIndex = Profile.index(sprite, id)
      Profile.bindLayer(layer, id, targetIndex)
    end,
  })
end

---Remap linked cels across layers before replacing any source image.
M.remapLayers = Remap.layers
M.remapCels = Remap.cels

---Compute a cache signature for the document layout, profiles, and text cel contents.
---@param sprite Sprite Document to fingerprint.
---@return string signature Composite fingerprint string.
local function signature(sprite)
  local parts = {
    json.encode(Model.geometry(sprite)),
    sprite.width,
    sprite.height,
    tostring(Model.composition(sprite).mixed),
  }
  for _, entry in ipairs(Profile.profiles(sprite)) do
    parts[#parts + 1] = entry.id .. ":" .. U.hash(json.encode(entry.profile))
  end
  for _, layer in ipairs(Model.layers(sprite)) do
    parts[#parts + 1] = tostring(layer.uuid)
    if Model.layerManaged(layer) then
      parts[#parts + 1] = Model.meta(layer).fontProfileId
      for _, cel in ipairs(layer.cels) do
        parts[#parts + 1] = json.encode(Model.meta(cel))
        parts[#parts + 1] = Model.celProfileId(sprite, layer, cel)
        parts[#parts + 1] = string.format(
          "%d:%d:%d:%s",
          cel.frameNumber,
          cel.position.x,
          cel.position.y,
          U.hash(cel.image.bytes)
        )
      end
    end
  end
  return table.concat(parts, "|")
end

---Calculate the fractional intersection of a rectangle with the canvas.
---@param x integer Rectangle left pixel coordinate.
---@param y integer Rectangle top pixel coordinate.
---@param w integer Rectangle width in pixels.
---@param h integer Rectangle height in pixels.
---@param canvasWidth integer Canvas width in pixels.
---@param canvasHeight integer Canvas height in pixels.
---@return number fraction Fraction of the rectangle visible on canvas (0.0 to 1.0).
local function visibleFraction(x, y, w, h, canvasWidth, canvasHeight)
  local width = math.max(0, math.min(canvasWidth, x + w) - math.max(0, x))
  local height = math.max(0, math.min(canvasHeight, y + h) - math.max(0, y))
  return width * height / (w * h)
end

---Calculate the canvas and visibility effects of a new cell size.
---@param sprite Sprite Document to inspect.
---@param width integer New cell width.
---@param height integer New cell height.
---@return table preview Target geometry, backgrounds, and clipped or hidden counts.
function M.previewRegrid(sprite, width, height)
  U.integer(width, "Cell width", 1, 512)
  U.integer(height, "Cell height", 1, 512)
  local old, composition = Model.geometry(sprite), Model.composition(sprite)
  local extent = Model.coverage(sprite, old)
  local g = U.copy(old)
  g.cellWidth, g.cellHeight = width, height
  local canvasWidth, canvasHeight = sprite.width, sprite.height
  if not composition.mixed then
    canvasWidth = g.originX + (-g.originX // width + extent.columns) * width
    canvasHeight = g.originY + (-g.originY // height + extent.rows) * height
  end
  U.check(
    canvasWidth <= 65535 and canvasHeight <= 65535,
    "Regrid canvas exceeds Aseprite dimensions"
  )
  local coverage = Model.coverage({ width = canvasWidth, height = canvasHeight }, g)
  local clipped, hidden = 0, 0
  for _, layer in ipairs(Model.layers(sprite)) do
    if Model.layerManaged(layer) then
      for _, cel in ipairs(layer.cels) do
        for pixel in cel.image:pixels() do
          if pc.tileI(pixel()) ~= 0 then
            local baseCol, baseRow = Model.celOrigin(cel, old)
            local col, row = baseCol + pixel.x, baseRow + pixel.y
            local before = visibleFraction(
              old.originX + col * old.cellWidth,
              old.originY + row * old.cellHeight,
              old.cellWidth,
              old.cellHeight,
              sprite.width,
              sprite.height
            )
            local after = visibleFraction(
              g.originX + col * width,
              g.originY + row * height,
              width,
              height,
              canvasWidth,
              canvasHeight
            )
            if after < before - 0.000001 then
              if after == 0 then
                hidden = hidden + 1
              else
                clipped = clipped + 1
              end
            end
          end
        end
      end
    end
  end
  return {
    mixed = composition.mixed,
    backgrounds = composition.backgrounds,
    width = canvasWidth,
    height = canvasHeight,
    coverage = coverage,
    clipped = clipped,
    hidden = hidden,
  }
end

-- Prepare resources before mutation; capture the target to reject stale previews.
---Prepare font jobs and capture document state for regridding.
---@param sprite Sprite Document to regrid.
---@param width integer New cell width.
---@param height integer New cell height.
---@param resolve? function Saved font resource resolver.
---@return table jobs Font jobs and document signature.
function M.prepareRegrid(sprite, width, height, resolve)
  Validate.requireValid(sprite)
  M.previewRegrid(sprite, width, height)
  local usedProfiles = {}
  for _, layer in ipairs(Model.layers(sprite)) do
    if layer.isTilemap and not Model.layerManaged(layer) then
      Model.checkUnmanagedTilemap(
        layer,
        "A native tilemap shares Asemode font tiles; give it an independent tileset before changing cell size"
      )
    elseif Model.layerManaged(layer) then
      usedProfiles[Model.meta(layer).fontProfileId] = true
      for _, cel in ipairs(layer.cels) do
        usedProfiles[Model.celProfileId(sprite, layer, cel)] = true
      end
    end
  end
  local jobs = { context = signature(sprite) }
  for _, entry in ipairs(Profile.profiles(sprite)) do
    if usedProfiles[entry.id] then
      local index = Profile.index(sprite, entry.id)
      local p = index.profile
      U.check(
        p.kind == "truetype" or p.kind == "tileset",
        "Bitmap profiles must be reimported at the new authored cell size"
      )
      local job = Loader.fromProfile(p, {
        pixelSize = p.pixelSize,
        characters = table.concat(index.order),
        cellWidth = width,
        cellHeight = height,
      }, resolve)
      jobs[#jobs + 1] = { oldId = entry.id, job = job }
    end
  end
  return jobs
end

---Calculate canvas changes for a requested grid size.
---@param sprite Sprite Document to inspect.
---@param columns integer Requested columns.
---@param rows integer Requested rows.
---@return table preview Target canvas size and visibility changes.
function M.previewGridSize(sprite, columns, rows)
  columns = U.integer(columns, "Columns", 1, 4096)
  rows = U.integer(rows, "Rows", 1, 4096)
  local g = Model.geometry(sprite)
  local width = g.originX + (-g.originX // g.cellWidth + columns) * g.cellWidth
  local height = g.originY + (-g.originY // g.cellHeight + rows) * g.cellHeight
  U.check(
    width > 0
      and height > 0
      and width <= 65535
      and height <= 65535
      and columns * rows <= 4 * 1024 * 1024,
    "Grid dimensions exceed Aseprite canvas limits"
  )
  return {
    width = width,
    height = height,
    columns = columns,
    rows = rows,
    hidesRight = width < sprite.width,
    hidesBottom = height < sprite.height,
    expandsRight = width > sprite.width,
    expandsBottom = height > sprite.height,
  }
end

-- Changing the canvas extent hides content without cropping stored cel images.
---Resize the canvas to a grid size without cropping stored cel images.
---@param sprite Sprite Document to resize.
---@param columns integer Requested columns.
---@param rows integer Requested rows.
---@return integer columns Applied columns.
---@return integer rows Applied rows.
function M.resizeGrid(sprite, columns, rows)
  Validate.requireValid(sprite)
  local target = M.previewGridSize(sprite, columns, rows)
  if sprite.width == target.width and sprite.height == target.height then
    return columns, rows
  end
  local backgrounds = Model.composition(sprite).backgrounds
  app.transaction("Resize Textmode Grid", function()
    sprite.width, sprite.height = target.width, target.height
    Model.resizeBackgrounds(backgrounds, target.width, target.height)
  end)
  return columns, rows
end

---Apply prepared font jobs and change the document cell size.
---@param sprite Sprite Document to regrid.
---@param jobs table Prepared jobs and original document signature.
---@param width integer New cell width.
---@param height integer New cell height.
---@param allowClipping boolean Whether clipped glyphs are approved.
---@param allowHidden boolean Whether newly clipped or hidden cells are approved.
function M.regrid(sprite, jobs, width, height, allowClipping, allowHidden)
  Validate.requireValid(sprite)
  U.check(
    jobs.context == signature(sprite),
    "The document changed after preparation; preview the cell size again"
  )
  local old, target = Model.geometry(sprite), M.previewRegrid(sprite, width, height)
  U.check(
    target.clipped + target.hidden == 0 or allowHidden,
    "Confirm occupied cells becoming clipped or hidden"
  )
  for _, item in ipairs(jobs) do
    U.check(item.job.position == #item.job.glyphs, "Finish all font imports before regrid")
    U.check(
      item.job.profile.cellWidth == width and item.job.profile.cellHeight == height,
      "Prepared cell size differs"
    )
    U.check(
      item.job.profile.clippedGlyphs == 0 or allowClipping,
      "Regrid clips glyphs; confirm in the preview"
    )
  end
  local oldLayers, oldProfiles = {}, {}
  for _, layer in ipairs(Model.layers(sprite)) do
    if Model.layerManaged(layer) then
      Model.editable(sprite, layer)
      local copies = {}
      for _, cel in ipairs(layer.cels) do
        copies[#copies + 1] = {
          cel = cel,
          profileId = Model.celProfileId(sprite, layer, cel),
          x = cel.position.x,
          y = cel.position.y,
        }
      end
      local stamps = {}
      for profileId in pairs(Model.layerProfiles(sprite, layer)) do
        local state = StampState.read(layer, profileId)
        if state then
          stamps[profileId] = state
        end
      end
      oldLayers[#oldLayers + 1] = {
        layer = layer,
        id = Model.meta(layer).fontProfileId,
        cels = copies,
        stamps = stamps,
      }
    end
  end
  for _, entry in ipairs(Profile.profiles(sprite)) do
    local index = Profile.index(sprite, entry.id)
    oldProfiles[#oldProfiles + 1] = { id = entry.id, masks = index.masks }
  end
  local ok, err = pcall(function()
    app.transaction("Regrid Textmode Sprite", function()
      Migrate.ensureV2(sprite)
      local geometry = U.copy(old)
      geometry.cellWidth, geometry.cellHeight = width, height
      geometry.schemaVersion = 2
      Model.setMeta(sprite, geometry)
      local oldPaint = Base.sharedPaintTileset(sprite)
      U.check(oldPaint, "Document has no unique shared paint tileset")
      local oldPaintMeta = Model.meta(oldPaint)
      oldPaintMeta.role = "retired-paint"
      Model.setMeta(oldPaint, oldPaintMeta)
      Base.createSharedPaint(sprite, width, height)
      Profile.invalidate()
      local replacements = {}
      for _, item in ipairs(jobs) do
        replacements[item.oldId] = Profile.install(sprite, item.job, allowClipping)
      end
      local descriptors = {}
      for _, data in ipairs(oldLayers) do
        U.check(replacements[data.id], "Prepared layer font profile is missing")
        for _, copy in ipairs(data.cels) do
          local targetId =
            U.check(replacements[copy.profileId], "Prepared cel font profile is missing")
          descriptors[#descriptors + 1] = {
            layer = data.layer,
            cel = copy.cel,
            sourceId = copy.profileId,
            targetId = targetId,
          }
        end
      end
      Remap.cels(sprite, descriptors)
      local replacementProfileIds = {}
      for _, data in ipairs(oldLayers) do
        local defaultId = replacements[data.id]
        local targetIndex = Profile.index(sprite, defaultId)
        Profile.bindLayer(data.layer, defaultId, targetIndex)
        local nextStamps = {}
        for _, copy in ipairs(data.cels) do
          local targetId = replacements[copy.profileId]
          Profile.bindCel(copy.cel, targetId, defaultId)
          copy.cel.position = Point(
            old.originX + (copy.x - old.originX) // old.cellWidth * width,
            old.originY + (copy.y - old.originY) // old.cellHeight * height
          )
        end
        for sourceId, state in pairs(data.stamps) do
          local targetId = replacements[sourceId]
          if targetId then
            nextStamps[targetId] = state
          end
        end
        StampState.replaceProfiles(data.layer, nextStamps)
        for targetId in pairs(Model.layerProfiles(sprite, data.layer)) do
          replacementProfileIds[targetId] = true
          StampState.reconcileLayer(sprite, data.layer, targetId)
        end
      end
      sprite.width, sprite.height = target.width, target.height
      if not target.mixed then
        Model.resizeBackgrounds(target.backgrounds, target.width, target.height)
      end
      for _, entry in ipairs(oldProfiles) do
        if not replacementProfileIds[entry.id] then
          sprite:deleteTileset(entry.masks)
        end
      end
      sprite:deleteTileset(oldPaint)
    end)
  end)
  Profile.invalidate()
  if not ok then
    error(err, 0)
  end
end

---Check whether a given layer exists within a target sprite.
---@param sprite Sprite? Target sprite.
---@param layer Layer? Candidate layer.
---@return boolean exists True if candidate is among sprite layers.
function M.hasLayer(sprite, layer)
  if not (sprite and sprite.isValid and layer) then
    return false
  end
  for _, candidate in ipairs(Model.layers(sprite)) do
    if candidate == layer then
      return true
    end
  end
  return false
end

---Check whether two layer references represent the same layer.
---@param candidate Layer? First layer.
---@param target Layer? Second layer.
---@return boolean same True when both layers match by reference or UUID.
local function isSameLayer(candidate, target)
  if candidate == target then
    return true
  end
  if candidate and target and candidate.uuid and target.uuid then
    return candidate.uuid == target.uuid
  end
  return false
end

---Return the active frame or selected frames on the active layer, and whether
---the selection covers the entire layer.
---@param layer Layer Target layer.
---@param sprite Sprite? Owning sprite.
---@return integer[] frames Sorted frame numbers.
---@return boolean wholeLayer True when replacement should update the entire layer.
function M.selectedFrames(layer, sprite)
  sprite = sprite or (layer and layer.sprite) or app.sprite
  local totalFrames = sprite and sprite.frames and #sprite.frames or 1
  local frames, seen = {}, {}
  local rangeType = rawget(_G, "RangeType")
  local range = app.range
  if range and rangeType then
    if rangeType.LAYERS and range.type == rangeType.LAYERS then
      for _, candidate in ipairs(range.layers or {}) do
        if isSameLayer(candidate, layer) then
          for i = 1, totalFrames do
            frames[i] = i
          end
          return frames, true
        end
      end
    elseif rangeType.FRAMES and range.type == rangeType.FRAMES then
      for _, frame in ipairs(range.frames or {}) do
        local number = U.frameNumber(frame)
        if not seen[number] then
          seen[number] = true
          frames[#frames + 1] = number
        end
      end
    elseif rangeType.CELS and range.type == rangeType.CELS then
      for _, cel in ipairs(range.cels or {}) do
        if isSameLayer(cel.layer, layer) then
          local number = U.frameNumber(cel.frame)
          if not seen[number] then
            seen[number] = true
            frames[#frames + 1] = number
          end
        end
      end
      if #frames == 0 and range.layers and range.frames then
        for _, candidate in ipairs(range.layers) do
          if isSameLayer(candidate, layer) then
            for _, frame in ipairs(range.frames) do
              local number = U.frameNumber(frame)
              if not seen[number] then
                seen[number] = true
                frames[#frames + 1] = number
              end
            end
            break
          end
        end
      end
    end
  end
  if #frames == 0 then
    frames[1] = app.frame and U.frameNumber(app.frame) or 1
  end
  table.sort(frames)
  local wholeLayer = totalFrames <= 1 or #frames >= totalFrames
  return frames, wholeLayer
end

---Check whether the selected cels link to cels outside the target scope.
---@param sprite Sprite Target document.
---@param layer Layer Target layer.
---@param frames integer[] Target frames.
---@return boolean linked True when at least one linked peer is outside scope.
function M.hasLinkedCelOutsideScope(sprite, layer, frames)
  local selected, imageIds = {}, {}
  for _, frame in ipairs(frames) do
    selected[tostring(layer.uuid) .. "\0" .. tostring(frame)] = true
    local cel = layer.cel and layer:cel(frame) or nil
    if cel then
      imageIds[cel.image.id] = true
    end
  end
  if next(imageIds) == nil then
    return false
  end
  for _, candidateLayer in ipairs(Model.layers(sprite)) do
    for _, cel in ipairs(candidateLayer.cels or {}) do
      if imageIds[cel.image.id] then
        local key = tostring(candidateLayer.uuid) .. "\0" .. tostring(U.frameNumber(cel.frame))
        if not selected[key] then
          return true
        end
      end
    end
  end
  return false
end

return M
