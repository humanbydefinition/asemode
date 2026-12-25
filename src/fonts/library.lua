local U = require("src.core.util")
local Binary = require("src.core.binary")
local Names = require("src.fonts.names")
local Bundled = require("src.fonts.bundled")
local okBundledTs, BundledTilesets = pcall(require, "src.fonts.bundled_tilesets")
if not okBundledTs then
  BundledTilesets = {}
end
local Loader = require("src.fonts.loader")
local Identity = require("src.fonts.identity")
local Resources = require("src.fonts.resources")
local okTsRes, TilesetResources = pcall(require, "src.fonts.tileset_resources")
if not okTsRes then
  TilesetResources = {}
end
local Parser = require("src.fonts.parser")
local Tileset = require("src.fonts.tileset")
local Charmap = require("src.fonts.charmap")
local M = { MAX_FONT = 16 * 1024 * 1024, MAX_BYTES = 32 * 1024 * 1024, MAX_COUNT = 64 }

---Check whether a bundled font resource is installed in this build.
---@param entry table Bundled font registry entry.
---@return boolean installed True when the font resource is present.
local function bundledFontInstalled(entry)
  return entry.available ~= false and Resources[entry.id] ~= nil
end

---Check whether a bundled tileset resource is installed in this build.
---@param entry table Bundled tileset registry entry.
---@return boolean installed True when the tileset resource is present.
local function bundledTilesetInstalled(entry)
  return entry.available ~= false and TilesetResources[entry.id] ~= nil
end

---Detect SFNT outline kind from the first 4 bytes of a Base64-encoded font.
---@param base64 string? Base64-encoded SFNT font bytes.
---@return string? outlineKind `"cff"` for OTTO headers, `"glyf"` for TrueType headers, or nil.
local function sfntOutlineKind(base64)
  if type(base64) ~= "string" or #base64 < 8 then
    return nil
  end
  local ok, header = pcall(Binary.decode, base64:sub(1, 8), 6)
  if not ok or type(header) ~= "string" or #header < 4 then
    return nil
  end
  local sig = header:sub(1, 4)
  if sig == "OTTO" then
    return "cff"
  elseif sig == "\0\1\0\0" or sig == "true" then
    return "glyf"
  end
  return nil
end

---Look up the author of an exact bundled font by its SHA-256 digest.
---@param digest string SHA-256 digest.
---@return string? author Author name if matched in curated fonts.
local function registeredAuthor(digest)
  for _, font in ipairs(Bundled) do
    local resource = Resources[font.id]
    if digest == (font.sourceSha256 or (resource and resource.sha256)) then
      return font.author
    end
  end
end

---Create a user font library backed by plugin preferences.
---@param preferences table Plugin preferences containing saved font data.
---@return table library Font catalog and resource management methods.
function M.new(preferences)
  local self = {
    preferences = preferences,
    records = {},
    tilesetRecords = {},
    cache = {},
    revision = 0,
  }
  -- Keep the local record IDs used by existing sprites. Derive portable IDs from the saved asset.
  local verifiedTilesetIds = setmetatable({}, { __mode = "k" })

  ---Validate saved user font & tileset library payload schema and resource bounds.
  ---@param payload table Decoded user library table.
  local function validate(payload)
    U.check(
      type(payload) == "table"
        and (payload.schemaVersion == 1 or payload.schemaVersion == 2)
        and type(payload.fonts) == "table",
      "Unsupported user font library schema"
    )
    local count, total = 0, 0
    for id, r in pairs(payload.fonts) do
      U.check(
        type(r) == "table"
          and U.isSha256(r.sha256)
          and id == "user-" .. r.sha256
          and r.schemaVersion == 1,
        "Invalid user font identity"
      )
      U.check(
        Names.clean(r.displayName) == r.displayName
          and type(r.filename) == "string"
          and #r.filename <= 4096
          and (r.extractedName == nil or Names.clean(r.extractedName) == r.extractedName),
        "Invalid user font metadata"
      )
      U.integer(r.byteLength, "Font length", 1, M.MAX_FONT)
      U.check(
        type(r.base64) == "string"
          and #r.base64 == 4 * ((r.byteLength + 2) // 3)
          and not r.base64:find("[^A-Za-z0-9+/=]"),
        "Invalid encoded user font"
      )
      count, total = count + 1, total + r.byteLength
    end
    if payload.tilesets ~= nil then
      U.check(type(payload.tilesets) == "table", "Invalid user tileset library")
      for id, r in pairs(payload.tilesets) do
        U.check(
          type(r) == "table"
            and r.schemaVersion == 1
            and type(r.tilesetId) == "string"
            and #r.tilesetId == 82
            and r.tilesetId:match("^tileset%-v1%-sha256:[0-9a-f]+$")
            and id == "user-ts-" .. r.tilesetId:sub(19)
            and U.isSha256(r.sha256),
          "Invalid user tileset identity"
        )
        U.check(
          Names.clean(r.displayName) == r.displayName
            and type(r.filename) == "string"
            and #r.filename <= 4096
            and (
              r.charFilename == nil
              or (type(r.charFilename) == "string" and #r.charFilename <= 4096)
            ),
          "Invalid user tileset metadata"
        )
        local tw = U.integer(r.tileWidth, "Tile width", 1, Tileset.MAX_DIMENSION)
        local th = U.integer(r.tileHeight, "Tile height", 1, Tileset.MAX_DIMENSION)
        local cnt = U.integer(r.count, "Tile count", 1, Tileset.MAX_TILES)
        local columns = U.integer(r.columns, "Columns", 1, Tileset.MAX_TILES)
        local rows = U.integer(r.rows, "Rows", 1, Tileset.MAX_TILES)
        U.check(
          type(r.characters) == "table" and #r.characters == cnt,
          "Invalid user tileset character map"
        )
        Charmap.validate(r.characters)
        U.check(r.pixelEncoding == "rle-rgba-v1", "Unsupported tileset pixel encoding")
        U.integer(r.encodedLength, "Encoded tileset length", 1, M.MAX_FONT)
        U.check(
          r.byteLength == cnt * tw * th * 4 and r.byteLength <= Tileset.MAX_PIXEL_BYTES,
          "Invalid tileset pixel byte length"
        )
        U.check(
          type(r.base64) == "string"
            and #r.base64 == 4 * ((r.encodedLength + 2) // 3)
            and not r.base64:find("[^A-Za-z0-9+/=]"),
          "Invalid encoded user tileset"
        )
        U.check(
          r.defaultColorMode == "remap" or r.defaultColorMode == "native",
          "Invalid user tileset color mode"
        )
        U.check(
          r.defaultMaskMode == "textmode"
            or r.defaultMaskMode == "luminance"
            or r.defaultMaskMode == "alpha",
          "Invalid user tileset mask mode"
        )
        -- Aseprite's JSON decoder returns numbers as floats.
        r.tileWidth, r.tileHeight, r.count =
          math.tointeger(tw), math.tointeger(th), math.tointeger(cnt)
        r.columns, r.rows = math.tointeger(columns), math.tointeger(rows)
        count, total = count + 1, total + r.encodedLength
      end
    end
    U.check(
      count <= M.MAX_COUNT and total <= M.MAX_BYTES,
      "User font library exceeds storage limits"
    )
  end
  local raw = preferences.userFontLibraryJson
  if raw ~= nil then
    local ok, err = pcall(function()
      U.check(
        type(raw) == "string" and #raw <= 48 * 1024 * 1024,
        "Invalid user font library payload"
      )
      local payload = U.decode(raw)
      validate(payload)
      self.records = payload.fonts
      self.tilesetRecords = payload.tilesets or {}
    end)
    if not ok then
      self.error = "Saved font library could not be read: " .. tostring(err)
    end
  end

  ---Prepare a rendering job for a catalog entry.
  ---@param entry table Bundled or user font/tileset catalog entry.
  ---@param options table? Measurement and rendering options.
  ---@return AsemodeFontJob job Prepared rendering job.
  function self:job(entry, options)
    if entry.assetKind == "tileset" then
      if entry.kind == "user" then
        return Loader.userTileset(entry.id, options, function(id, digest)
          return self:resource(id, digest)
        end, entry.name, entry.sha256)
      end
      return Loader.bundledTileset(entry.id, options)
    end
    if entry.kind == "user" then
      return Loader.user(entry.id, options, function(id, digest)
        return self:resource(id, digest)
      end, entry.name, entry.sha256)
    end
    U.check(
      entry.available ~= false,
      "This font is not bundled. Visit its source and upload the TTF or OTF in the Font dialog."
    )
    return Loader.bundled(entry.id, options)
  end

  ---Count saved fonts and tilesets and their stored byte sizes.
  ---@return integer count Number of user library items.
  ---@return integer bytes Total stored bytes.
  function self:usage()
    local count, total = 0, 0
    for _, r in pairs(self.records) do
      count, total = count + 1, total + r.byteLength
    end
    for _, r in pairs(self.tilesetRecords) do
      count, total = count + 1, total + r.encodedLength
    end
    return count, total
  end

  ---Load and verify a saved font or tileset resource, using the in-memory cache.
  ---@param id string User font or tileset identifier.
  ---@param digest? string Expected SHA-256 digest.
  ---@param checkpoint? fun(message: string) Cooperative progress callback.
  ---@return table resource Verified bytes/pixels and hashes.
  function self:resource(id, digest, checkpoint)
    U.check(not self.error, self.error)
    local ts = self.tilesetRecords[id]
    if ts then
      U.check(
        not digest or ts.sha256 == digest,
        "Saved tileset revision differs. Restore the same tileset or replace it."
      )
      if not self.cache[id] then
        local rleBytes = Binary.decode(ts.base64, M.MAX_FONT, checkpoint)
        U.check(#rleBytes == ts.encodedLength, "Saved tileset resource is corrupt.")
        local tilePixels = Tileset.decodeRle(rleBytes, ts.byteLength, checkpoint)
        U.check(
          Binary.sha256(tilePixels, checkpoint) == ts.sha256,
          "Saved tileset resource is corrupt. Remove it and import the same tileset again."
        )
        if not verifiedTilesetIds[ts] then
          verifiedTilesetIds[ts] = Identity.identifyTileset(
            ts.tileWidth,
            ts.tileHeight,
            ts.characters,
            tilePixels,
            nil,
            checkpoint
          ).id
        end
        self.cache[id] = {
          assetKind = "tileset",
          tileWidth = ts.tileWidth,
          tileHeight = ts.tileHeight,
          columns = ts.columns,
          rows = ts.rows,
          count = ts.count,
          marginX = ts.marginX or 0,
          marginY = ts.marginY or 0,
          spacingX = ts.spacingX or 0,
          spacingY = ts.spacingY or 0,
          hasExplicitMap = ts.hasExplicitMap == true,
          characters = U.copy(ts.characters),
          tilePixels = tilePixels,
          byteLength = #tilePixels,
          sha256 = ts.sha256,
          sourceHash = U.hash(tilePixels),
          defaultColorMode = ts.defaultColorMode,
          defaultMaskMode = ts.defaultMaskMode,
          portableName = ts.displayName,
          portableTileset = { id = verifiedTilesetIds[ts], name = ts.displayName },
        }
      end
      return self.cache[id]
    end
    local r = self.records[id]
    U.check(r, "Saved font is missing. Import the same font into the Library or replace it.")
    U.check(
      not digest or r.sha256 == digest,
      "Saved font revision differs. Restore the same font or replace it."
    )
    if not self.cache[id] then
      local bytes = Binary.decode(r.base64, M.MAX_FONT, checkpoint)
      U.check(
        #bytes == r.byteLength and Binary.sha256(bytes, checkpoint) == r.sha256,
        "Saved font resource is corrupt. Remove it and import the same font again."
      )
      self.cache[id] =
        { bytes = bytes, sha256 = r.sha256, byteLength = #bytes, sourceHash = U.hash(bytes) }
    end
    return self.cache[id]
  end

  ---Resolve an inspected font author and cache its source digest.
  ---@param candidate table Inspected font candidate.
  ---@return string author Registered or extracted author, or Unknown.
  function self:authorForCandidate(candidate)
    candidate.sha256 = candidate.sha256 or Binary.sha256(candidate.bytes)
    return registeredAuthor(candidate.sha256) or candidate.extractedAuthor or "Unknown"
  end

  ---Resolve the author of a catalog entry.
  ---@param entry table? Font catalog entry.
  ---@return string author Author name, or Unknown.
  function self:author(entry)
    if not entry then
      return "Unknown"
    end
    if entry.kind ~= "user" then
      return entry.author or "Unknown"
    end
    if entry.assetKind == "tileset" then
      return "Unknown"
    end
    local ok, result = pcall(function()
      local resource = self:resource(entry.id, entry.sha256)
      if not resource.authorResolved then
        local curated = registeredAuthor(resource.sha256)
        if curated then
          resource.author = curated
        else
          local parser = package.loaded["src.fonts.parser"] or Parser
          resource.author = parser.parse(resource.bytes).designer
        end
        resource.authorResolved = true
      end
      return resource.author
    end)
    return ok and result or "Unknown"
  end

  local function encodePayload(fontRecords, tilesetRecords)
    if next(tilesetRecords) ~= nil then
      return json.encode({ schemaVersion = 2, fonts = fontRecords, tilesets = tilesetRecords })
    end
    return json.encode({ schemaVersion = 1, fonts = fontRecords })
  end

  ---Prepare a user font library update without persisting it.
  ---@param candidate table Inspected font candidate; its digest may be cached.
  ---@param name string Requested display name.
  ---@return table stage Staged record, payload, and library revision.
  function self:stage(candidate, name)
    U.check(not self.error, self.error)
    if candidate.assetKind == "tileset" then
      return self:stageTileset(candidate, name)
    end
    name = U.check(
      Names.clean(name),
      "Enter a display name of 1–128 characters without control characters"
    )
    U.check(
      type(candidate.bytes) == "string" and #candidate.bytes > 0 and #candidate.bytes <= M.MAX_FONT,
      "Font exceeds 16 MiB"
    )
    local digest = candidate.sha256 or Binary.sha256(candidate.bytes)
    candidate.sha256 = digest
    local id = "user-" .. digest
    local existing = self.records[id]
    if existing then
      return {
        id = id,
        sha256 = digest,
        name = existing.displayName,
        duplicate = true,
        revision = self.revision,
      }
    end
    local count, total = self:usage()
    U.check(
      count < M.MAX_COUNT and total + #candidate.bytes <= M.MAX_BYTES,
      "User Library is full (64 items / 32 MiB). Remove an item or clear Save to Library."
    )
    local record = {
      schemaVersion = 1,
      sha256 = digest,
      byteLength = #candidate.bytes,
      base64 = Binary.encode(candidate.bytes),
      displayName = name,
      extractedName = candidate.extractedName,
      filename = U.basename(candidate.path or ""):sub(1, 4096),
    }
    local records = {}
    for key, value in pairs(self.records) do
      records[key] = value
    end
    records[id] = record
    return {
      id = id,
      sha256 = digest,
      name = name,
      record = record,
      records = records,
      tilesetRecords = self.tilesetRecords,
      payload = encodePayload(records, self.tilesetRecords),
      revision = self.revision,
    }
  end

  ---Prepare a user tileset library update without persisting it.
  ---@param candidate table Inspected tileset candidate from Loader.inspectTileset.
  ---@param name string Requested display name.
  ---@return table stage Staged tileset record, payload, and library revision.
  function self:stageTileset(candidate, name)
    U.check(not self.error, self.error)
    name = U.check(
      Names.clean(name),
      "Enter a display name of 1–128 characters without control characters"
    )
    U.check(
      type(candidate.tilePixels) == "string"
        and #candidate.tilePixels > 0
        and #candidate.tilePixels <= Tileset.MAX_PIXEL_BYTES,
      "Tileset exceeds pixel budget"
    )
    local portable = candidate.portableTileset
      or Identity.identifyTileset(
        candidate.tileWidth,
        candidate.tileHeight,
        candidate.characters,
        candidate.tilePixels,
        name
      )
    candidate.portableTileset = portable
    local tilesetId = portable.id
    local id = "user-ts-" .. tilesetId:sub(19)
    local pixelSha = candidate.sha256 or Binary.sha256(candidate.tilePixels)
    candidate.sha256 = pixelSha
    local existing = self.tilesetRecords[id]
    if existing then
      return {
        assetKind = "tileset",
        id = id,
        sha256 = existing.sha256,
        tilesetId = tilesetId,
        name = existing.displayName,
        duplicate = true,
        revision = self.revision,
      }
    end
    local rle = Tileset.encodeRle(candidate.tilePixels)
    U.check(#rle <= M.MAX_FONT, "Encoded tileset exceeds 16 MiB")
    local count, total = self:usage()
    U.check(
      count < M.MAX_COUNT and total + #rle <= M.MAX_BYTES,
      "User Library is full (64 items / 32 MiB). Remove an item or clear Save to Library."
    )
    local record = {
      schemaVersion = 1,
      tilesetId = tilesetId,
      sha256 = pixelSha,
      tileWidth = candidate.tileWidth,
      tileHeight = candidate.tileHeight,
      columns = candidate.columns,
      rows = candidate.rows,
      count = candidate.count,
      marginX = candidate.marginX or 0,
      marginY = candidate.marginY or 0,
      spacingX = candidate.spacingX or 0,
      spacingY = candidate.spacingY or 0,
      hasExplicitMap = candidate.hasExplicitMap == true,
      characters = U.copy(candidate.characters),
      pixelEncoding = "rle-rgba-v1",
      byteLength = #candidate.tilePixels,
      encodedLength = #rle,
      base64 = Binary.encode(rle),
      defaultColorMode = candidate.defaultColorMode or "remap",
      defaultMaskMode = candidate.defaultMaskMode or "textmode",
      displayName = name,
      filename = U.basename(candidate.path or ""):sub(1, 4096),
      charFilename = candidate.charPath and U.basename(candidate.charPath):sub(1, 4096) or nil,
    }
    local tsRecords = {}
    for key, value in pairs(self.tilesetRecords) do
      tsRecords[key] = value
    end
    tsRecords[id] = record
    return {
      assetKind = "tileset",
      id = id,
      sha256 = pixelSha,
      tilesetId = tilesetId,
      name = name,
      record = record,
      records = self.records,
      tilesetRecords = tsRecords,
      payload = encodePayload(self.records, tsRecords),
      revision = self.revision,
    }
  end

  ---Reject a staged font or tileset update if the library changed.
  ---@param stage table Staged library update.
  function self:checkStage(stage)
    U.check(
      not self.error and stage.revision == self.revision,
      "Library changed while the preview was open. Import again."
    )
  end

  ---Persist a previously validated staged font or tileset update.
  ---@param stage table Staged library update.
  function self:commit(stage)
    -- Called only after a successful document operation; stage was revalidated before it.
    if stage.duplicate then
      return
    end
    self.preferences.userFontLibraryJson = stage.payload
    self.records = stage.records
    self.tilesetRecords = stage.tilesetRecords or self.tilesetRecords
    self.revision = self.revision + 1
  end

  ---Serialize and persist user library records into plugin preferences.
  ---@param records table Map from font ID to font record.
  ---@param tsRecords? table Map from tileset ID to tileset record.
  local function save(records, tsRecords)
    tsRecords = tsRecords or self.tilesetRecords
    local payload = encodePayload(records, tsRecords)
    self.preferences.userFontLibraryJson = payload
    self.records = records
    self.tilesetRecords = tsRecords
    self.revision = self.revision + 1
  end

  ---Rename a saved user font or tileset.
  ---@param id string User font or tileset identifier.
  ---@param name string New display name.
  function self:rename(id, name)
    U.check(not self.error, self.error)
    U.check(self.records[id] or self.tilesetRecords[id], "Select a user font or tileset")
    name = U.check(
      Names.clean(name),
      "Enter a display name of 1–128 characters without control characters"
    )
    if self.tilesetRecords[id] then
      local tsRecords = U.copy(self.tilesetRecords)
      tsRecords[id].displayName = name
      save(self.records, tsRecords)
      self.cache[id] = nil
      return
    end
    local records = U.copy(self.records)
    records[id].displayName = name
    save(records, self.tilesetRecords)
  end

  ---Remove a saved user font or tileset and its cached resource.
  ---@param id string User font or tileset identifier.
  function self:remove(id)
    U.check(not self.error, self.error)
    U.check(self.records[id] or self.tilesetRecords[id], "Select a user font or tileset")
    if self.tilesetRecords[id] then
      local tsRecords = {}
      for key, r in pairs(self.tilesetRecords) do
        if key ~= id then
          tsRecords[key] = r
        end
      end
      save(self.records, tsRecords)
      self.cache[id] = nil
      return
    end
    local records = {}
    for key, r in pairs(self.records) do
      if key ~= id then
        records[key] = r
      end
    end
    save(records, self.tilesetRecords)
    self.cache[id] = nil
  end

  ---Clear the saved font and tileset library and any cached error or resources.
  function self:reset()
    save({}, {})
    self.cache = {}
    self.error = nil
  end

  ---Resolve a catalog entry to a portable font or tileset identity.
  ---@param entry table Font or tileset catalog entry.
  ---@param checkpoint? fun(message: string) Cooperative progress callback.
  ---@return table? reference Portable identity if available.
  ---@return string? kind `"font"` or `"tileset"`.
  function self:portableReference(entry, checkpoint)
    if entry.assetKind == "tileset" then
      if entry.kind == "bundled" then
        local resource = TilesetResources[entry.id]
        return resource and resource.portableTileset or nil, "tileset"
      end
      local ts = self.tilesetRecords[entry.id]
      if ts then
        if not verifiedTilesetIds[ts] then
          local wasLoaded = self.cache[entry.id] ~= nil
          local resource = self:resource(entry.id, entry.sha256, checkpoint)
          verifiedTilesetIds[ts] = resource.portableTileset.id
          -- Matching the catalog needs the verified ID and can release the decoded pixels.
          if not wasLoaded then
            self.cache[entry.id] = nil
          end
        end
        return { id = verifiedTilesetIds[ts], name = ts.displayName }, "tileset"
      end
      return nil, nil
    end
    if entry.kind == "bundled" then
      local resource = Resources[entry.id]
      return resource and resource.portableFont or nil, "font"
    end
    local resource = self:resource(entry.id, entry.sha256, checkpoint)
    if not resource.portableFont then
      resource.portableFont = Identity.identify(resource.bytes, checkpoint)
    end
    return resource.portableFont, "font"
  end

  ---Find a saved font matching a bundled font source digest.
  ---@param font table Bundled font registry entry.
  ---@return string? id Matching user font identifier.
  ---@return table? record Matching saved font record.
  function self:matchingUser(font)
    local id = font.sourceSha256 and "user-" .. font.sourceSha256
    local record = id and self.records[id]
    if record and record.sha256 == font.sourceSha256 then
      return id, record
    end
  end

  ---List installed bundled fonts with matching saved user fonts applied.
  ---@return table[] entries Installed bundled font entries.
  function self:installedBundledFonts()
    local entries = {}
    for _, r in ipairs(Bundled) do
      local userId, saved = self:matchingUser(r)
      if saved then
        local e = U.copy(r)
        e.kind, e.id, e.name = "user", userId, saved.displayName
        e.sha256, e.available, e.userId = saved.sha256, true, userId
        if saved.filename and saved.filename ~= "" then
          e.file = saved.filename
        end
        e.outlineKind = sfntOutlineKind(saved.base64)
        entries[#entries + 1] = e
      elseif bundledFontInstalled(r) then
        local e = U.copy(r)
        e.kind = "bundled"
        entries[#entries + 1] = e
      end
    end
    return entries
  end

  ---List bundled and user fonts and tilesets with unique display labels.
  ---@return table[] entries Catalog entries.
  function self:catalog()
    local entries, users, matched = {}, {}, {}
    for _, r in ipairs(Bundled) do
      local userId, saved = self:matchingUser(r)
      if saved then
        local e = U.copy(r)
        e.assetKind = "sfnt"
        e.kind, e.id, e.name = "user", userId, saved.displayName
        e.sha256, e.available = saved.sha256, true
        if saved.filename and saved.filename ~= "" then
          e.file = saved.filename
        end
        e.outlineKind = sfntOutlineKind(saved.base64)
        matched[userId] = true
        entries[#entries + 1] = e
      elseif bundledFontInstalled(r) then
        local e = U.copy(r)
        e.kind = "bundled"
        e.assetKind = "sfnt"
        e.label = e.name
        entries[#entries + 1] = e
      end
    end
    for _, r in ipairs(BundledTilesets) do
      if bundledTilesetInstalled(r) then
        local e = U.copy(r)
        e.kind = "bundled"
        e.assetKind = "tileset"
        e.label = e.name
        entries[#entries + 1] = e
      end
    end
    for id, r in pairs(self.records) do
      if not matched[id] then
        users[#users + 1] = {
          kind = "user",
          assetKind = "sfnt",
          id = id,
          name = r.displayName,
          sha256 = r.sha256,
          file = r.filename,
          outlineKind = sfntOutlineKind(r.base64),
        }
      end
    end
    for id, r in pairs(self.tilesetRecords) do
      users[#users + 1] = {
        kind = "user",
        assetKind = "tileset",
        id = id,
        name = r.displayName,
        sha256 = r.sha256,
        tilesetId = r.tilesetId,
        tileWidth = r.tileWidth,
        tileHeight = r.tileHeight,
        columns = r.columns,
        rows = r.rows,
        count = r.count,
        defaultColorMode = r.defaultColorMode,
      }
    end
    table.sort(users, function(a, b)
      local x, y = a.name:lower(), b.name:lower()
      return x == y and a.id < b.id or x < y
    end)
    for _, e in ipairs(users) do
      entries[#entries + 1] = e
    end
    local used = {}
    local frequencies = {}
    for _, e in ipairs(entries) do
      if e.kind == "user" then
        local freqKey = (e.assetKind or "sfnt") .. "\0" .. e.name
        frequencies[freqKey] = (frequencies[freqKey] or 0) + 1
      else
        used[e.label] = true
      end
    end
    for _, e in ipairs(entries) do
      if e.kind == "user" then
        local tag = e.assetKind == "tileset" and " (User tileset)" or " (User)"
        local freqKey = (e.assetKind or "sfnt") .. "\0" .. e.name
        local digest = e.assetKind == "tileset" and e.tilesetId:sub(19) or e.sha256
        local suffix = frequencies[freqKey] > 1 and (" " .. digest:sub(1, 8)) or ""
        e.label = e.name .. suffix .. tag
        local n = 8
        while used[e.label] and n < 64 do
          n = n + 1
          e.label = e.name .. " " .. digest:sub(1, n) .. tag
        end
        local extra = 0
        local base = e.label
        while used[e.label] do
          extra = extra + 1
          e.label = base .. " (" .. extra .. ")"
        end
        used[e.label] = true
      end
    end
    return entries
  end
  return self
end
return M
