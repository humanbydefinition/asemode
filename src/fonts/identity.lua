-- Portable sfnt-v1 identity. Raw resource hashes keep their existing meaning.
local U = require("src.core.util")
local Binary = require("src.core.binary")
local M = {}

---Calculate a portable SFNT identity after validating the font directory.
---@param bytes string Standalone SFNT font data.
---@param checkpoint? fun(message: string) Cooperative progress callback.
---@return table identity Portable identity containing the sfnt-v1 identifier.
function M.identify(bytes, checkpoint)
  U.check(type(bytes) == "string" and #bytes >= 12, "INVALID_FONT: truncated SFNT header")
  U.check(#bytes <= 16 * 1024 * 1024, "LIMIT_EXCEEDED: font exceeds 16 MiB")
  local flavor, count = string.unpack(">I4I2", bytes)
  U.check(
    flavor == 0x00010000 or flavor == 0x74727565 or flavor == 0x4f54544f,
    "UNSUPPORTED_FONT: use decoded standalone TTF or OTF data"
  )
  U.check(count > 0 and count <= 256, "LIMIT_EXCEEDED: SFNT requires 1–256 tables")
  local directoryEnd = 12 + count * 16
  U.check(directoryEnd <= #bytes, "INVALID_FONT: truncated directory")
  local tables, tags, ranges, head = {}, {}, {}, nil
  for i = 1, count do
    local tag, _, offset, length = string.unpack(">c4I4I4I4", bytes, 13 + (i - 1) * 16)
    U.check(
      not tags[tag] and offset >= directoryEnd and offset + length <= #bytes,
      "INVALID_FONT: duplicate or out-of-bounds table"
    )
    tags[tag] = true
    local entry = { tag = tag, offset = offset, length = length }
    if tag ~= "DSIG" then
      tables[#tables + 1] = entry
    end
    if length > 0 then
      ranges[#ranges + 1] = entry
    end
    if tag == "head" then
      head = entry
    end
  end
  U.check(head and head.length >= 12, "INVALID_FONT: missing or truncated head table")
  table.sort(ranges, function(a, b)
    return a.offset < b.offset
  end)
  for i = 2, #ranges do
    U.check(
      ranges[i].offset >= ranges[i - 1].offset + ranges[i - 1].length,
      "INVALID_FONT: overlapping tables"
    )
  end
  table.sort(tables, function(a, b)
    return string.unpack(">I4", a.tag) < string.unpack(">I4", b.tag)
  end)
  local chunks = { "textmode.font.sfnt.v1\0", bytes:sub(1, 4), string.pack(">I2", #tables) }
  for idx, entry in ipairs(tables) do
    if checkpoint then
      checkpoint("Identifying font tables", idx / math.max(1, #tables * 2))
    end
    chunks[#chunks + 1] = entry.tag .. string.pack(">I4", entry.length)
    local data = bytes:sub(entry.offset + 1, entry.offset + entry.length)
    if entry.tag == "head" then
      data = data:sub(1, 8) .. "\0\0\0\0" .. data:sub(13)
    end
    chunks[#chunks + 1] = data
  end
  local hashCheckpoint = checkpoint
    and function(msg, frac)
      checkpoint(msg, 0.5 + 0.5 * (frac or 0))
    end
  return { id = "sfnt-v1-sha256:" .. Binary.sha256(table.concat(chunks), hashCheckpoint) }
end

---Calculate a canonical portable tileset-v1-sha256 identity from native tile RGBA pixels and character map.
---@param tileWidth integer Native tile width in pixels (1..1024).
---@param tileHeight integer Native tile height in pixels (1..1024).
---@param characters string[] Unique UTF-8 character strings for tiles 0..count-1.
---@param tilePixels string Tightly packed RGBA8 bytes (count * tileWidth * tileHeight * 4).
---@param name? string Optional display name.
---@param checkpoint? fun(message: string, fraction?: number) Cooperative progress callback.
---@return table identity Portable identity `{ id = "tileset-v1-sha256:...", name = ... }`.
function M.identifyTileset(tileWidth, tileHeight, characters, tilePixels, name, checkpoint)
  U.check(
    math.type(tileWidth) == "integer" and tileWidth >= 1 and tileWidth <= 1024,
    "INVALID_TILESET: invalid tile width"
  )
  U.check(
    math.type(tileHeight) == "integer" and tileHeight >= 1 and tileHeight <= 1024,
    "INVALID_TILESET: invalid tile height"
  )
  U.check(
    type(characters) == "table" and #characters >= 1 and #characters <= 65534,
    "INVALID_TILESET: invalid tileset character count"
  )
  local count = #characters
  local tileBytes = tileWidth * tileHeight * 4
  local expectedBytes = count * tileBytes
  U.check(expectedBytes <= 64 * 1024 * 1024, "LIMIT_EXCEEDED: tileset pixels exceed 64 MiB")
  U.check(
    type(tilePixels) == "string" and #tilePixels == expectedBytes,
    "INVALID_TILESET: tile pixel buffer length mismatch"
  )
  local entries, seen = {}, {}
  for i = 1, count do
    local ch = characters[i]
    U.check(type(ch) == "string" and #ch > 0, "INVALID_TILESET: empty character entry")
    local scalars = utf8.len(ch)
    U.check(scalars ~= nil, "INVALID_TILESET: character contains invalid UTF-8")
    U.check(scalars <= 64, "LIMIT_EXCEEDED: tileset character exceeds 64 Unicode scalars")
    U.check(not seen[ch], "INVALID_TILESET: duplicate character in tileset")
    seen[ch] = true
    entries[i] = { char = ch, index = i - 1 }
  end
  -- The portable format orders unsigned UTF-8 bytes independently of Lua's collation locale.
  table.sort(entries, function(a, b)
    local left, right = a.char, b.char
    for i = 1, math.min(#left, #right) do
      local x, y = left:byte(i), right:byte(i)
      if x ~= y then
        return x < y
      end
    end
    return #left < #right
  end)
  local chunks = {
    "textmode.tileset.v1\0",
    string.pack(">I4I4I4", tileWidth, tileHeight, count),
  }
  for idx, entry in ipairs(entries) do
    if checkpoint and idx % 32 == 0 then
      checkpoint("Identifying tileset", (idx / count) * 0.5)
    end
    local start = entry.index * tileBytes + 1
    local raw = tilePixels:sub(start, start + tileBytes - 1)
    -- Normalize transparent pixels (a == 0 -> 0,0,0,0) if any non-zero RGB under alpha 0 exists.
    local dirty = false
    for off = 1, tileBytes, 4 do
      local r, g, b, a = raw:byte(off, off + 3)
      if a == 0 and (r ~= 0 or g ~= 0 or b ~= 0) then
        dirty = true
        break
      end
    end
    if dirty then
      local norm = {}
      local n = 0
      for off = 1, tileBytes, 4 do
        n = n + 1
        local a = raw:byte(off + 3)
        norm[n] = a == 0 and "\0\0\0\0" or raw:sub(off, off + 3)
      end
      raw = table.concat(norm)
    end
    chunks[#chunks + 1] = string.pack(">I4", #entry.char) .. entry.char .. raw
  end
  local hashCheckpoint = checkpoint
    and function(msg, frac)
      checkpoint(msg, 0.5 + 0.5 * (frac or 0))
    end
  return {
    id = "tileset-v1-sha256:" .. Binary.sha256(table.concat(chunks), hashCheckpoint),
    name = name,
  }
end

-- Known bitmap tilesets that have a pixel-identical bundled SFNT font in Asemode.
-- Default textmode.js UrsaFont (UrsaFont.png + UrsaFont.char) matches bundled UrsaFont.ttf
-- at 8x8 across all 255 visible glyphs (tile #0 U+E000 is blank).
local TILESET_FONT_ALIASES = {
  ["tileset-v1-sha256:39c1672dba08de5355855792f057e5e303f5aeee6e8fe5e3f8e58188aef92a47"] = {
    fontId = "ursafont",
    sfntId = "sfnt-v1-sha256:82312690f7a5e14b7aea54a8232edf8a22bddefdbef880eae2fe653942ee9a96",
    name = "UrsaFont",
    remapOnly = true,
  },
}

---Look up an equivalent bundled SFNT font alias for a known tileset identity.
---Native RGBA layers are excluded when `remapOnly` is set because SFNT fonts cannot render native tile colors.
---@param tilesetId? string Portable `tileset-v1-sha256:...` identifier.
---@param colorMode? string Layer color mode (`"remap"` or `"native"`).
---@return table? alias Alias descriptor `{ fontId, sfntId, name, remapOnly }`, or nil.
function M.tilesetFontAlias(tilesetId, colorMode)
  if type(tilesetId) ~= "string" then
    return nil
  end
  local alias = TILESET_FONT_ALIASES[tilesetId]
  if not alias then
    return nil
  end
  if alias.remapOnly and colorMode == "native" then
    return nil
  end
  return alias
end

---Check whether a candidate SFNT font ID satisfies a known tileset-to-font alias.
---@param tilesetId? string Portable `tileset-v1-sha256:...` identifier.
---@param colorMode? string Layer color mode (`"remap"` or `"native"`).
---@param sfntId? string Candidate `sfnt-v1-sha256:...` identifier.
---@return boolean matched True when `sfntId` is the canonical alias for `tilesetId`.
function M.matchesTilesetFontAlias(tilesetId, colorMode, sfntId)
  local alias = M.tilesetFontAlias(tilesetId, colorMode)
  return alias ~= nil and type(sfntId) == "string" and alias.sfntId == sfntId
end

return M
