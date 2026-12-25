-- Shared SFNT container reader. Table directory, horizontal metrics, cmap,
-- and repertoire resolution are identical for TrueType ("glyf") and OpenType
-- CFF ("CFF ") outline fonts; only the outline backend differs.
local U = require("src.core.util")
local Names = require("src.fonts.names")
local Repertoire = require("src.fonts.repertoire")
local M = {}

---Create a bounded binary buffer reader.
---@param data string Binary data string.
---@param start? integer 0-based starting offset in data.
---@param length? integer Length of this reader slice in bytes.
---@return table reader Reader with bounds checks and unpack helpers.
local function reader(data, start, length)
  local r = { data = data, start = start or 0, length = length or #data }

  ---Compute 1-based string index and verify bounds.
  ---@param offset integer 0-based offset within slice.
  ---@param count integer Number of bytes to read.
  ---@return integer index 1-based byte index.
  function r:at(offset, count)
    U.check(offset >= 0 and count >= 0 and offset + count <= self.length, "Truncated font table")
    return self.start + offset + 1
  end

  ---Read an unsigned 8-bit integer.
  ---@param o integer 0-based offset.
  ---@return integer byte Value (0-255).
  function r:u8(o)
    return self.data:byte(self:at(o, 1))
  end

  ---Read a signed 8-bit integer.
  ---@param o integer 0-based offset.
  ---@return integer byte Signed value (-128 to 127).
  function r:i8(o)
    local n = self:u8(o)
    return n >= 128 and n - 256 or n
  end

  ---Read an unsigned big-endian 16-bit integer.
  ---@param o integer 0-based offset.
  ---@return integer word Value (0-65535).
  function r:u16(o)
    return string.unpack(">I2", self.data, self:at(o, 2))
  end

  ---Read a signed big-endian 16-bit integer.
  ---@param o integer 0-based offset.
  ---@return integer word Signed value (-32768 to 32767).
  function r:i16(o)
    return string.unpack(">i2", self.data, self:at(o, 2))
  end

  ---Read an unsigned big-endian 32-bit integer.
  ---@param o integer 0-based offset.
  ---@return integer dword 32-bit integer.
  function r:u32(o)
    return string.unpack(">I4", self.data, self:at(o, 4))
  end

  ---Create a sub-reader for a nested table slice.
  ---@param o integer 0-based offset.
  ---@param n integer Slice length in bytes.
  ---@return table slice Child reader for the slice.
  function r:sub(o, n)
    self:at(o, n)
    return reader(self.data, self.start + o, n)
  end

  return r
end

---Read the SFNT table directory into tag-keyed bounded readers.
---@param data string Font file bytes.
---@return table tables Table readers keyed by four-character tag.
function M.directory(data)
  local root = reader(data)
  local count = root:u16(4)
  U.check(count > 0 and count <= 256, "Invalid SFNT table count")
  local tables = {}
  for i = 0, count - 1 do
    local pos = 12 + 16 * i
    local tag = data:sub(root:at(pos, 4), root:at(pos, 4) + 3)
    U.check(not tables[tag], "Duplicate font table: " .. tag)
    tables[tag] = root:sub(root:u32(pos + 8), root:u32(pos + 12))
  end
  return tables
end

---Normalize the name table and read the shared horizontal metrics.
---@param font table Font record being built.
---@param tables table Table readers keyed by tag.
function M.metrics(font, tables)
  local head, maxp, hhea = tables.head, tables.maxp, tables.hhea
  local displayName, designer = Names.read(tables.name)
  font.displayName = displayName
  font.designer = designer
  font.unitsPerEm = head:u16(18)
  font.ascender = hhea:i16(4)
  font.descender = hhea:i16(6)
  font.lineGap = hhea:i16(8)
  font.maxAdvance = hhea:u16(10)
  font.glyphCount = maxp:u16(4)
  U.check(font.unitsPerEm > 0 and font.glyphCount > 0, "Invalid font dimensions")
  local metricsCount = hhea:u16(34)
  U.check(metricsCount > 0 and metricsCount <= font.glyphCount, "Invalid horizontal metrics count")
  local advances = {}
  for i = 0, font.glyphCount - 1 do
    advances[i] = tables.hmtx:u16(math.min(i, metricsCount - 1) * 4)
    if i >= metricsCount then
      tables.hmtx:i16(metricsCount * 4 + (i - metricsCount) * 2)
    end
  end
  font.advances = advances
  font.tables = tables
end

---Parse Unicode cmap format 4 and 12 subtables into a codepoint map.
---@param font table Font record with glyphCount set.
---@param tables table Table readers keyed by tag.
function M.cmap(font, tables)
  local cmap, subtables = tables.cmap, {}
  for i = 0, cmap:u16(2) - 1 do
    local pos = 4 + i * 8
    local platform, encoding, offset = cmap:u16(pos), cmap:u16(pos + 2), cmap:u32(pos + 4)
    local format = cmap:u16(offset)
    if
      (platform == 0 or (platform == 3 and (encoding == 1 or encoding == 10)))
      and (format == 4 or format == 12)
    then
      local length = format == 12 and cmap:u32(offset + 4) or cmap:u16(offset + 2)
      subtables[#subtables + 1] = {
        table = cmap:sub(offset, length),
        format = format,
        rank = (format == 12 and 100 or 0) + (platform == 0 and 10 or 0),
      }
    end
  end
  table.sort(subtables, function(a, b)
    return a.rank > b.rank
  end)
  U.check(#subtables > 0, "Font has no supported Unicode cmap (format 4 or 12)")
  font.mapping = {}

  ---Add a codepoint-to-glyph mapping if valid and not already mapped.
  ---@param cp integer Unicode scalar codepoint.
  ---@param gid integer Glyph ID in font.
  local function add(cp, gid)
    if
      cp <= 0x10ffff
      and (cp < 0xd800 or cp > 0xdfff)
      and gid > 0
      and gid < font.glyphCount
      and not font.mapping[cp]
    then
      font.mapping[cp] = gid
    end
  end
  for _, record in ipairs(subtables) do
    local t = record.table
    if record.format == 12 then
      local groups = t:u32(12)
      U.check(groups <= 100000, "Too many cmap groups")
      local last = -1
      for i = 0, groups - 1 do
        local pos = 16 + i * 12
        local first, finish, gid = t:u32(pos), t:u32(pos + 4), t:u32(pos + 8)
        U.check(first <= finish and first > last and finish <= 0x10ffff, "Invalid cmap range")
        for cp = first, finish do
          add(cp, gid + cp - first)
        end
        last = finish
      end
    else
      local segments = t:u16(6) // 2
      U.check(segments > 0 and segments <= 32767, "Invalid cmap segments")
      local ends, starts = 14, 16 + 2 * segments
      local deltas, ranges = 16 + 4 * segments, 16 + 6 * segments
      local last = -1
      for i = 0, segments - 1 do
        local first, finish = t:u16(starts + 2 * i), t:u16(ends + 2 * i)
        U.check(first <= finish and first > last, "Invalid or overlapping cmap segment")
        last = finish
        local delta, range = t:i16(deltas + 2 * i), t:u16(ranges + 2 * i)
        for cp = first, math.min(finish, 0xfffe) do
          local gid
          if range == 0 then
            gid = (cp + delta) & 0xffff
          else
            gid = t:u16(ranges + 2 * i + range + 2 * (cp - first))
            if gid ~= 0 then
              gid = (gid + delta) & 0xffff
            end
          end
          add(cp, gid)
        end
      end
    end
  end
end

---Resolve font glyphs for a character subset or the full supported repertoire.
---@param font table Parsed font with mapping and outline().
---@param subset? string Optional UTF-8 string of characters to extract.
---@return table[] glyphs Resolved glyph records.
local function characters(font, subset)
  local cps = {}
  if subset and subset ~= "" then
    local seen = {}
    for _, key in ipairs(Repertoire.keys(subset)) do
      local cp = utf8.codepoint(key)
      if not seen[cp] then
        cps[#cps + 1] = cp
        seen[cp] = true
      end
    end
  else
    for cp in pairs(font.mapping) do
      if cp >= 32 and not (cp >= 127 and cp < 160) then
        cps[#cps + 1] = cp
      end
    end
    table.sort(cps)
  end
  U.check(#cps > 0 and #cps <= 16384, "Font has too many supported characters (maximum 16384)")
  local glyphs, missing = {}, {}
  for _, cp in ipairs(cps) do
    if not font.mapping[cp] then
      missing[#missing + 1] = cp
    else
      local outline = font:outline(font.mapping[cp])
      local glyph = {}
      for k, v in pairs(outline) do
        glyph[k] = v
      end
      glyph.glyphKey = utf8.char(cp)
      glyph.codePoint = cp
      glyphs[#glyphs + 1] = glyph
    end
  end
  table.sort(missing)
  for _, cp in ipairs(missing) do
    glyphs[#glyphs + 1] = Repertoire.fallback(utf8.char(cp))
  end
  return glyphs
end

---Attach the shared characters() method to a font record.
---@param font table Font record to extend.
function M.attachCharacters(font)
  ---Resolve font glyphs for a character subset or the full supported repertoire.
  ---@param subset? string Optional UTF-8 string of characters to extract.
  ---@return table[] glyphs Resolved glyph records.
  function font:characters(subset)
    return characters(self, subset)
  end
end

return M
