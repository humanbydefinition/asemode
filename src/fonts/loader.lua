local U = require("src.core.util")
local Metrics = require("src.core.metrics")
local Parser = require("src.fonts.parser")
local Render = require("src.fonts.render")
local Resources = require("src.fonts.resources")
local Bundled = require("src.fonts.bundled")
local okBundledTs, BundledTilesets = pcall(require, "src.fonts.bundled_tilesets")
if not okBundledTs then
  BundledTilesets = {}
end
local okTsRes, TilesetResources = pcall(require, "src.fonts.tileset_resources")
if not okTsRes then
  TilesetResources = {}
end
local Names = require("src.fonts.names")
local Repertoire = require("src.fonts.repertoire")
local Identity = require("src.fonts.identity")
local Charmap = require("src.fonts.charmap")
local Tileset = require("src.fonts.tileset")
local M = {}

---Build a font preparation job from raw SFNT font bytes.
---@param bytes string Binary font file contents.
---@param name string Display name for the font.
---@param source AsemodeFontSource Font source descriptor.
---@param hash string 8-character FNV-1a hash of bytes.
---@param options? table Optional measurement and subset options.
---@param parsed? table Optional pre-parsed font table from inspect.
---@return AsemodeFontJob job Incremental font preparation job.
local function fromBytes(bytes, name, source, hash, options, parsed)
  options = options or {}
  local font = parsed or Parser.parse(bytes)
  local glyphs = font:characters(options.characters)
  local profile, primaryClipped, primarySupported
  if options.fit then
    local available = {}
    for _, glyph in ipairs(glyphs) do
      available[glyph.glyphKey] = true
    end
    local required = Repertoire.keys(options.fit.characters or {})
    local missing = Repertoire.missing(available, required)
    if #missing > 0 then
      for _, glyph in ipairs(font:characters(table.concat(missing))) do
        glyphs[#glyphs + 1] = glyph
      end
    end
    local primary = {}
    if #required == 0 then
      for cp = 32, 126 do
        primary[utf8.char(cp)] = true
      end
    else
      for _, key in ipairs(required) do
        primary[key] = true
      end
    end
    profile, primaryClipped = Metrics.fit(font, glyphs, options, primary)
    primarySupported = 0
    for _, glyph in ipairs(glyphs) do
      if primary[glyph.glyphKey] and not glyph.renderFallback and #glyph.contours > 0 then
        primarySupported = primarySupported + 1
      end
    end
  else
    profile = Metrics.measure(font, glyphs, options)
  end
  -- Persisted kind stays "truetype" for SFNT vector fonts; outlineKind
  -- records the glyf/CFF backend without breaking stored profiles.
  profile.kind, profile.source, profile.name = "truetype", source, name
  profile.outlineKind = font.outlineKind or "glyf"
  profile.sourceHash = hash
  profile.portableFont = source.kind == "bundled" and U.copy(Resources[source.id].portableFont)
    or Identity.identify(bytes, options.checkpoint)
  profile.portableFont.name = font.displayName
  local job = M.job(profile, glyphs, function(glyph)
    return Render.mask(glyph, profile)
  end)
  if options.fit then
    job.fit = {
      primaryClipped = primaryClipped,
      primarySupported = primarySupported,
      scope = #Repertoire.keys(options.fit.characters or {}) > 0 and "Used" or "ASCII",
    }
  end
  job.resolveCharacters = function(keys)
    local resolved = font:characters(keys)
    for _, glyph in ipairs(resolved) do
      if glyph.renderFallback then
        glyph.advance = profile.cellWidth / profile.scale
      else
        glyph.offsetX = Metrics.offsetX(profile, glyph)
      end
    end
    return resolved
  end
  return job
end

---Read and inspect a standalone font file.
---@param path string Font file path.
---@return table candidate Font bytes, parsed metadata, and source hash.
function M.inspect(path)
  local bytes = U.read(path, 16 * 1024 * 1024)
  local font = Parser.parse(bytes)
  return {
    path = path,
    bytes = bytes,
    font = font,
    outlineKind = font.outlineKind or "glyf",
    extractedName = font.displayName,
    extractedAuthor = font.designer,
    name = font.displayName or Names.fallback(path),
    sourceHash = U.hash(bytes),
  }
end

---Create a font preparation job from an inspected candidate.
---@param candidate table Candidate returned by inspect.
---@param name string Font display name.
---@param options table? Font measurement and glyph options.
---@param source AsemodeFontSource? Override for the font source descriptor.
---@return AsemodeFontJob job Incremental font rendering job.
function M.candidate(candidate, name, options, source)
  return fromBytes(
    candidate.bytes,
    name,
    source or { kind = "file", path = candidate.path },
    candidate.sourceHash,
    options,
    candidate.font
  )
end

---Inspect a font file and prepare its glyph rendering job.
---@param path string Font file path.
---@param options table? Font measurement and glyph options.
---@return AsemodeFontJob job Incremental font rendering job.
function M.vector(path, options)
  local candidate = M.inspect(path)
  return M.candidate(candidate, candidate.name, options)
end

---Prepare a font job from a saved library resource.
---@param id string Saved font identifier.
---@param options table? Font measurement and glyph options.
---@param resolve function Saved resource resolver.
---@param name string Font display name.
---@param digest string Expected source digest.
---@return AsemodeFontJob job Incremental font rendering job.
function M.user(id, options, resolve, name, digest)
  U.check(
    type(resolve) == "function",
    "Saved font library is unavailable. Restore the same font or replace it."
  )
  local resource = resolve(id, digest)
  return fromBytes(
    resource.bytes,
    name,
    { kind = "user", id = id, sha256 = resource.sha256 },
    resource.sourceHash,
    options
  )
end

---Retrieve a complete bundled font resource or raise an error.
---@param id string Bundled font identifier.
---@return table resource Font bytes and resource metadata.
function M.resource(id)
  local resource = Resources[id]
  U.check(
    resource and type(resource.bytes) == "string" and #resource.bytes == resource.byteLength,
    "Font unavailable: " .. tostring(id) .. ". Obtain and upload the original font or replace it."
  )
  return resource
end

---Prepare a font job from a bundled resource.
---@param id string Bundled font identifier.
---@param options table? Font measurement and glyph options.
---@return AsemodeFontJob job Incremental font rendering job.
function M.bundled(id, options)
  local resource = M.resource(id)
  local name
  for _, font in ipairs(Bundled) do
    if font.id == id then
      name = font.name
      break
    end
  end
  U.check(name, "Unknown bundled font: " .. tostring(id))
  return fromBytes(
    resource.bytes,
    name,
    { kind = "bundled", id = id, sha256 = resource.sha256 },
    resource.sourceHash,
    options
  )
end

---Return a portable reference only when the original source revision is verifiable.
---Returns `(reference, kind)` where `kind` is `"font"` or `"tileset"`.
---@param profile AsemodeFontProfile Font or tileset profile.
---@param resolve? function Saved resource resolver.
---@param checkpoint? fun(message: string) Cooperative progress callback.
---@return table? reference Portable identity, or nil when unavailable.
---@return string? kind `"font"` or `"tileset"`.
function M.reference(profile, resolve, checkpoint)
  if profile.kind == "tileset" then
    local source = profile.source
    if source and source.kind == "user" and resolve then
      local ok, resource = pcall(resolve, source.id, source.sha256, checkpoint)
      if ok and resource and resource.portableTileset then
        local ref = U.copy(resource.portableTileset)
        ref.colorMode = profile.colorMode or "remap"
        return ref, "tileset"
      end
    end
    if profile.portableTileset then
      local ref = U.copy(profile.portableTileset)
      ref.colorMode = profile.colorMode or "remap"
      return ref, "tileset"
    end
    if source and source.kind == "bundled" then
      local resource = TilesetResources[source.id]
      if resource and resource.sha256 == source.sha256 then
        local ref = U.copy(resource.portableTileset)
        ref.colorMode = profile.colorMode or "remap"
        return ref, "tileset"
      end
    end
    return nil, nil
  end
  if profile.portableFont then
    return U.copy(profile.portableFont), "font"
  end
  local source = profile.source
  if not source then
    return nil, nil
  end
  if source.kind == "bundled" then
    local resource = Resources[source.id]
    if resource and resource.sha256 == source.sha256 then
      return U.copy(resource.portableFont), "font"
    end
  elseif source.kind == "user" and resolve then
    local ok, resource = pcall(resolve, source.id, source.sha256, checkpoint)
    if ok and resource and resource.sha256 == source.sha256 then
      return Identity.identify(resource.bytes, checkpoint), "font"
    end
  end
  -- File-only legacy profiles have a non-cryptographic integrity hash. Do not
  -- infer a portable revision from that hash or from embedded glyph masks.
  return nil, nil
end

---Build an incremental tileset rendering job from unpacked native RGBA tile pixels and characters.
---@param data table Tileset data (`tileWidth`, `tileHeight`, `columns`, `rows`, `count`, `characters`, `tilePixels`, etc.).
---@param name string Display name.
---@param source AsemodeFontSource Source descriptor.
---@param options? table Sizing, colorMode, maskMode, and checkpoint options.
---@return AsemodeFontJob job Incremental tileset rendering job.
function M.tilesetFromData(data, name, source, options)
  options = options or {}
  local nativeW, nativeH = data.tileWidth, data.tileHeight
  local targetW = options.cellWidth or nativeW
  local targetH = options.cellHeight or nativeH
  if not options.cellWidth and not options.cellHeight and options.pixelSize then
    local effH = U.integer(options.pixelSize, "Cell height", 1, 512)
    targetH = effH
    targetW = math.max(1, math.floor(nativeW * (effH / nativeH) + 0.5))
  end
  targetW = U.integer(targetW, "Cell width", 1, 512)
  targetH = U.integer(targetH, "Cell height", 1, 512)

  local colorMode = options.colorMode or data.defaultColorMode or "remap"
  U.check(colorMode == "remap" or colorMode == "native", "Invalid tileset color mode")
  local maskMode = options.maskMode or data.defaultMaskMode or "textmode"
  U.check(
    maskMode == "textmode" or maskMode == "luminance" or maskMode == "alpha",
    "Invalid tileset mask mode"
  )

  local characters = Charmap.validate(data.characters)
  local glyphs = {}
  for i, key in ipairs(characters) do
    glyphs[i] = {
      glyphKey = key,
      codePoint = utf8.codepoint(key),
      advance = targetW,
      xMin = 0,
      xMax = targetW,
      yMin = 0,
      yMax = targetH,
      offsetX = 0,
      sheetIndex = i - 1,
    }
  end

  local portableTileset = data.portableTileset and U.copy(data.portableTileset)
    or Identity.identifyTileset(
      nativeW,
      nativeH,
      characters,
      data.tilePixels,
      data.portableName or name,
      options.checkpoint
    )
  if not portableTileset.name then
    portableTileset.name = data.portableName or name
  end

  local profile = {
    schemaVersion = 1,
    kind = "tileset",
    name = name,
    source = source,
    sourceHash = data.sourceHash or U.hash(data.tilePixels),
    cellWidth = targetW,
    cellHeight = targetH,
    naturalWidth = nativeW,
    naturalHeight = nativeH,
    tileWidth = nativeW,
    tileHeight = nativeH,
    columns = data.columns,
    rows = data.rows,
    count = #characters,
    marginX = data.marginX or 0,
    marginY = data.marginY or 0,
    spacingX = data.spacingX or 0,
    spacingY = data.spacingY or 0,
    hasExplicitMap = data.hasExplicitMap == true,
    baseline = targetH,
    originX = 0,
    pixelSize = targetH,
    scale = targetH / nativeH,
    unitsPerEm = nativeH,
    clippedGlyphs = 0,
    colorMode = colorMode,
    maskMode = maskMode,
    portableTileset = portableTileset,
  }

  return M.job(profile, glyphs, function(glyph)
    return Tileset.renderTileImage(
      data.tilePixels,
      glyph.sheetIndex,
      nativeW,
      nativeH,
      targetW,
      targetH,
      colorMode,
      maskMode
    )
  end)
end

---Resolve slicing geometry for preview and import.
---@param width integer Sheet width.
---@param height integer Sheet height.
---@param map? AsemodeCharMap Parsed character map.
---@param options table Slicing options.
---@return table layout Resolved tileset geometry.
function M.resolveTilesetLayout(width, height, map, options)
  local cols, rows, count = options.columns, options.rows, options.count
  if map and map.format == "playscii" then
    U.check(
      (cols == nil or cols == map.columns)
        and (rows == nil or rows == map.rows)
        and (count == nil or count == map.count),
      string.format(
        "The Playscii .char file declares a %d × %d grid with %d tiles",
        map.columns,
        map.rows,
        map.count
      )
    )
    cols, rows, count = map.columns, map.rows, map.count
  elseif not cols or not rows then
    cols, rows = Tileset.suggestGrid(width, height)
  end
  return Tileset.resolveLayout(width, height, {
    columns = cols,
    rows = rows,
    count = count,
    marginX = options.marginX or options.margin or 0,
    marginY = options.marginY or options.margin or 0,
    spacingX = options.spacingX or options.spacing or 0,
    spacingY = options.spacingY or options.spacing or 0,
  })
end

---Build a tileset candidate from an already decoded image and parsed map.
---This function performs no file access and is used to save an inspected preview snapshot.
---@param source table Decoded preview source (`imagePath`, optional `charPath`, `image`, optional `palette`, optional `map`, `layout`, `colorMode`, `maskMode`, and `checkpoint`).
---@return table candidate Inspected tileset data, layout, characters, pixels, and portableTileset identity.
function M.tilesetCandidate(source)
  U.check(type(source) == "table", "Provide a tileset preview snapshot")
  U.check(
    type(source.imagePath) == "string" and source.imagePath ~= "",
    "Choose a tileset image file"
  )
  local imagePath = source.imagePath
  local image =
    U.check(source.image, "Tileset image is unavailable. Select it again to refresh the preview.")
  local width, height = image.width, image.height
  local layout =
    Tileset.resolveLayout(width, height, U.check(source.layout, "Check the slice grid"))
  local hasExplicitMap = type(source.charPath) == "string" and source.charPath ~= ""
  local map = hasExplicitMap
      and U.check(source.map, ".char map is unavailable. Select it again to refresh the preview.")
    or nil
  local characters = Charmap.resolve(map, layout.columns, layout.count)
  local sheetRgba = Tileset.imageToRgba(image, source.palette)
  local tilePixels = Tileset.sliceTiles(sheetRgba, width, layout, source.checkpoint)
  local baseName = U.basename(imagePath):gsub("%.[A-Za-z0-9]+$", "")
  local displayName = Names.clean(baseName) or "Untitled Tileset"
  local portableTileset = Identity.identifyTileset(
    layout.tileWidth,
    layout.tileHeight,
    characters,
    tilePixels,
    displayName,
    source.checkpoint
  )
  return {
    assetKind = "tileset",
    path = imagePath,
    charPath = hasExplicitMap and source.charPath or nil,
    sheetWidth = width,
    sheetHeight = height,
    tileWidth = layout.tileWidth,
    tileHeight = layout.tileHeight,
    columns = layout.columns,
    rows = layout.rows,
    count = layout.count,
    marginX = layout.marginX,
    marginY = layout.marginY,
    spacingX = layout.spacingX,
    spacingY = layout.spacingY,
    hasExplicitMap = hasExplicitMap,
    characters = characters,
    tilePixels = tilePixels,
    name = displayName,
    portableName = displayName,
    defaultColorMode = source.colorMode or "remap",
    defaultMaskMode = source.maskMode or "textmode",
    sourceHash = U.hash(tilePixels),
    portableTileset = portableTileset,
  }
end

---Read and inspect a tileset image file and optional .char map file.
---@param imagePath string Image sheet file path.
---@param charPath? string Optional .char map file path.
---@param options? table Layout and rendering options.
---@return table candidate Inspected tileset data, layout, characters, pixels, and portableTileset identity.
function M.inspectTileset(imagePath, charPath, options)
  options = options or {}
  local hasExplicitMap = type(charPath) == "string" and charPath ~= ""
  local map = hasExplicitMap and Charmap.readFile(charPath) or nil
  local sheet = Tileset.loadSheet(imagePath)
  local layout = M.resolveTilesetLayout(sheet.width, sheet.height, map, options)
  return M.tilesetCandidate({
    imagePath = imagePath,
    charPath = hasExplicitMap and charPath or nil,
    image = sheet.image,
    palette = sheet.palette,
    map = map,
    layout = layout,
    colorMode = options.colorMode,
    maskMode = options.maskMode,
    checkpoint = options.checkpoint,
  })
end

---Load a bundled tileset resource with decoded packed tile RGBA bytes.
---@param id string Bundled tileset identifier.
---@return table resource Decoded bundled tileset resource.
function M.tilesetResource(id)
  local resource = TilesetResources[id]
  U.check(resource, "Tileset unavailable: " .. tostring(id))
  if not resource.tilePixels then
    resource.tilePixels = Tileset.decodeRle(resource.rleBytes, resource.byteLength)
  end
  return resource
end

---Prepare a tileset job from a bundled tileset resource.
---@param id string Bundled tileset identifier.
---@param options? table Sizing, colorMode, and maskMode options.
---@return AsemodeFontJob job Incremental tileset rendering job.
function M.bundledTileset(id, options)
  local resource = M.tilesetResource(id)
  local name
  for _, entry in ipairs(BundledTilesets) do
    if entry.id == id then
      name = entry.name
      break
    end
  end
  U.check(name, "Unknown bundled tileset: " .. tostring(id))
  return M.tilesetFromData(resource, name, {
    kind = "bundled",
    assetKind = "tileset",
    id = id,
    sha256 = resource.sha256,
    tilesetId = resource.portableTileset.id,
  }, options)
end

---Prepare a tileset job from a saved user tileset resource.
---@param id string Saved user tileset identifier.
---@param options? table Sizing, colorMode, and maskMode options.
---@param resolve function Saved resource resolver.
---@param name string Display name.
---@param digest? string Expected SHA-256 digest.
---@return AsemodeFontJob job Incremental tileset rendering job.
function M.userTileset(id, options, resolve, name, digest)
  U.check(
    type(resolve) == "function",
    "Saved library is unavailable. Restore the same tileset or replace it."
  )
  local resource = resolve(id, digest)
  return M.tilesetFromData(resource, name, {
    kind = "user",
    assetKind = "tileset",
    id = id,
    sha256 = resource.sha256,
    tilesetId = resource.portableTileset and resource.portableTileset.id or nil,
  }, options)
end

---Recreate a font or tileset job from a verifiable stored source.
---@param profile AsemodeFontProfile Stored font or tileset profile.
---@param options table? New measurement and glyph options.
---@param resolve? function Saved resource resolver.
---@return AsemodeFontJob job Incremental rendering job.
function M.fromProfile(profile, options, resolve)
  local source = profile.source
  if profile.kind == "tileset" then
    U.check(
      type(source) == "table" and (source.kind == "bundled" or source.kind == "user"),
      "Tileset source is unavailable. Save the tileset to the Library or reimport it before changing cell size."
    )
    local tsOptions = U.copy(options or {})
    tsOptions.colorMode = tsOptions.colorMode or profile.colorMode
    tsOptions.maskMode = tsOptions.maskMode or profile.maskMode
    if source.kind == "bundled" then
      return M.bundledTileset(source.id, tsOptions)
    end
    return M.userTileset(source.id, tsOptions, resolve, profile.name, source.sha256)
  end
  U.check(
    type(source) == "table"
      and (source.kind == "bundled" or source.kind == "file" or source.kind == "user"),
    "Font source is unavailable. Replace or reimport the font before changing cell size."
  )
  if source.kind == "user" then
    U.check(
      type(source.id) == "string"
        and U.isSha256(source.sha256)
        and source.id == "user-" .. source.sha256,
      "Saved font source descriptor is invalid. Restore the same font or replace it."
    )
    return M.user(source.id, options, resolve, profile.name, source.sha256)
  end
  if source.kind == "bundled" then
    local resource = Resources[source.id]
    if not resource and resolve and type(source.sha256) == "string" then
      local userId = "user-" .. source.sha256
      local ok, restored = pcall(resolve, userId, source.sha256)
      if ok and restored then
        return M.user(userId, options, resolve, profile.name, source.sha256)
      end
    end
    resource = resource or M.resource(source.id)
    U.check(
      resource.sha256 == source.sha256,
      "Bundled font has changed. Replace or reimport the font before changing cell size."
    )
    return M.bundled(source.id, options)
  end
  U.check(
    type(source.path) == "string" and source.path ~= "",
    "Font file path is missing. Replace or reimport the font."
  )
  local bytes = U.read(source.path, 16 * 1024 * 1024)
  local hash = U.hash(bytes)
  U.check(
    hash == profile.sourceHash,
    "Font file has changed. Replace or reimport the font before changing cell size."
  )
  return fromBytes(bytes, profile.name, { kind = "file", path = source.path }, hash, options)
end

---Create a batched glyph rendering job, updating fallback advances in place.
---@param profile AsemodeFontProfile Font metrics and rendering settings.
---@param glyphs table[] Glyphs to render.
---@param render fun(glyph: table): Image Render one supported glyph.
---@return AsemodeFontJob job Incremental glyph rendering job.
function M.job(profile, glyphs, render)
  Repertoire.budget(profile, #glyphs)
  for _, glyph in ipairs(glyphs) do
    if glyph.renderFallback then
      glyph.advance = profile.cellWidth / (profile.scale or 1)
    end
  end
  local job = { profile = profile, glyphs = glyphs, masks = {}, position = 0 }
  ---Render the next batch of font masks.
  ---@param batch? integer Maximum glyphs to render; defaults to 16.
  ---@return boolean done Whether all glyphs are rendered.
  function job:step(batch)
    for i = self.position + 1, math.min(#self.glyphs, self.position + (batch or 16)) do
      self.masks[i] = self.glyphs[i].renderFallback
          and Image(profile.cellWidth, profile.cellHeight, ColorMode.RGB)
        or render(self.glyphs[i])
      self.position = i
    end
    return self.position == #self.glyphs
  end

  ---Render all remaining masks.
  ---@return AsemodeFontJob job Completed rendering job.
  function job:finish()
    while not self:step(64) do
    end
    return self
  end
  return job
end

-- Appending glyphs keeps the existing cell geometry and completed masks.
---Resolve requested characters in a font job, adding fallbacks where needed.
---@param job AsemodeFontJob Font job to update.
---@param keys string|string[] Requested characters.
---@return string[] missing Character keys that could not be resolved.
function M.ensureCharacters(job, keys)
  local available = {}
  for _, glyph in ipairs(job.glyphs) do
    available[glyph.glyphKey] = true
  end
  local requested = Repertoire.missing(available, keys)
  Repertoire.budget(job.profile, #job.glyphs + #requested)
  local missing = {}
  if #requested == 0 then
    return missing
  end
  local resolved = job.resolveCharacters and job.resolveCharacters(requested) or {}
  if not job.resolveCharacters then
    for _, key in ipairs(requested) do
      resolved[#resolved + 1] = Repertoire.fallback(key, job.profile)
    end
  end
  for _, glyph in ipairs(resolved) do
    job.glyphs[#job.glyphs + 1] = glyph
    if glyph.renderFallback then
      missing[#missing + 1] = glyph.glyphKey
    elseif Metrics.isClipped(job.profile, glyph) then
      job.profile.clippedGlyphs = job.profile.clippedGlyphs + 1
    end
  end
  return missing
end

---Parse and validate a bitmap character map.
---@param value string|table UTF-8 text, JSON, or mapping entries.
---@return string[] keys Unique character keys in sheet order.
function M.mapping(value)
  if type(value) == "string" then
    value = value:gsub("^\239\187\191", "")
    if value:match("^%s*[%[{]") then
      local decoded = U.decode(value)
      value = decoded.glyphs or decoded.map or decoded
    else
      value = U.characters(value:gsub("[\r\n]", ""))
    end
  end
  U.check(type(value) == "table" and #value > 0, "Provide a UTF-8 character map or JSON array")
  local result, seen = {}, {}
  for _, entry in ipairs(value) do
    local key = type(entry) == "table" and (entry.glyphKey or entry.character) or entry
    U.check(
      type(key) == "string" and #U.characters(key) == 1,
      "Each mapping entry must contain one Unicode character"
    )
    local cp = utf8.codepoint(key)
    U.check(
      cp >= 32 and not (cp >= 127 and cp < 160),
      "Character maps cannot contain control characters"
    )
    U.check(not seen[key], "Duplicate character in mapping: " .. key)
    seen[key] = true
    result[#result + 1] = key
  end
  return result
end

---Prepare a bitmap font job from an image sheet and character map.
---@param path string Image sheet path.
---@param mapping string|table Character map or atlas manifest.
---@param options table? Cell size, margins, spacing, and mask mode.
---@return AsemodeFontJob job Incremental bitmap rendering job.
function M.bitmap(path, mapping, options)
  options = options or {}
  local w = U.integer(options.cellWidth or 8, "Cell width", 1, 512)
  local h = U.integer(options.cellHeight or 8, "Cell height", 1, 512)
  local margin = U.integer(options.margin or 0, "Margin", 0, 1024)
  local spacing = U.integer(options.spacing or 0, "Spacing", 0, 1024)
  local sheet = Image({ fromFile = path })
  U.check(
    sheet and sheet.colorMode == ColorMode.RGB,
    "Use an RGBA PNG sheet (convert indexed sheets to RGB first)"
  )
  U.check(
    (sheet.width - margin * 2 + spacing) % (w + spacing) == 0
      and (sheet.height - margin * 2 + spacing) % (h + spacing) == 0,
    "Sheet dimensions contain partial cells"
  )
  local cols = (sheet.width - margin * 2 + spacing) // (w + spacing)
  local rows = (sheet.height - margin * 2 + spacing) // (h + spacing)
  local manifest
  if type(mapping) == "string" and mapping:match("^%s*{") then
    manifest = U.decode(mapping)
  end
  local keys = M.mapping(mapping)
  local declared = manifest
    and manifest.format == "asemode-atlas"
    and manifest.version == 1
    and manifest.glyphCount == #keys
    and manifest.columns == cols
    and manifest.rows == rows
    and manifest.cellWidth == w
    and manifest.cellHeight == h
  U.check(
    cols > 0
      and rows > 0
      and (
        #keys == cols * rows or (declared and #keys > (rows - 1) * cols and #keys <= cols * rows)
      ),
    "Character-map length must match the sheet (or an explicit Asemode final-row glyphCount)"
  )
  local glyphs = {}
  for i, key in ipairs(keys) do
    local entry = declared and manifest.glyphs and manifest.glyphs[i]
    local fallback
    if type(entry) == "table" then
      fallback = entry.renderFallback
    end
    U.check(fallback == nil or fallback == "space", "Invalid atlas fallback marker")
    glyphs[#glyphs + 1] = {
      glyphKey = key,
      codePoint = utf8.codepoint(key),
      advance = w,
      xMin = 0,
      xMax = w,
      yMin = 0,
      yMax = h,
      offsetX = 0,
      sheetIndex = i - 1,
      renderFallback = fallback,
    }
    if fallback then
      for y = 0, h - 1 do
        for x = 0, w - 1 do
          local ox, oy =
            margin + ((i - 1) % cols) * (w + spacing), margin + ((i - 1) // cols) * (h + spacing)
          U.check(
            app.pixelColor.rgbaA(sheet:getPixel(ox + x, oy + y)) == 0,
            "Atlas fallback mask must be blank"
          )
        end
      end
      glyphs[#glyphs].xMax, glyphs[#glyphs].yMax = 0, 0
    end
  end
  local profile = {
    schemaVersion = 1,
    kind = "bitmap",
    name = U.basename(path),
    sourcePath = path,
    sourceHash = U.hash(sheet.bytes),
    cellWidth = w,
    cellHeight = h,
    naturalWidth = w,
    naturalHeight = h,
    baseline = h,
    originX = 0,
    pixelSize = h,
    scale = 1,
    unitsPerEm = h,
    clippedGlyphs = 0,
    margin = margin,
    spacing = spacing,
    maskMode = options.maskMode or "alpha",
  }
  return M.withBitmap(
    { profile = profile, glyphs = glyphs },
    sheet,
    cols,
    margin,
    spacing,
    options.maskMode or "alpha"
  )
end

-- Keep bitmap rendering incremental without holding an editor cel or document open.
---Create an incremental mask-rendering job for a bitmap sheet.
---@param job table Font profile and mapped glyphs.
---@param sheet Image Source image sheet.
---@param cols integer Number of sheet columns.
---@param margin integer Sheet margin in pixels.
---@param spacing integer Spacing between cells.
---@param mode string Mask mode, including luminance or alpha.
---@return AsemodeFontJob job Incremental bitmap rendering job.
function M.withBitmap(job, sheet, cols, margin, spacing, mode)
  local profile = job.profile
  local pc = app.pixelColor
  return M.job(profile, job.glyphs, function(glyph)
    local index = glyph.sheetIndex
    local image = Image(profile.cellWidth, profile.cellHeight, ColorMode.RGB)
    local ox = margin + (index % cols) * (profile.cellWidth + spacing)
    local oy = margin + (index // cols) * (profile.cellHeight + spacing)
    for y = 0, image.height - 1 do
      for x = 0, image.width - 1 do
        local pixel = sheet:getPixel(ox + x, oy + y)
        local alpha = pc.rgbaA(pixel)
        if mode == "luminance" then
          alpha = math.floor(
            alpha
                * (pc.rgbaR(pixel) * 0.2126 + pc.rgbaG(pixel) * 0.7152 + pc.rgbaB(pixel) * 0.0722)
                / 255
              + 0.5
          )
        end
        image:drawPixel(x, y, alpha == 0 and 0 or pc.rgba(255, 255, 255, alpha))
      end
    end
    return image
  end)
end

return M
