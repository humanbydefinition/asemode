local U = require("src.core.util")
local Json = require("src.portable.json")
local Repertoire = require("src.fonts.repertoire")
local M = {}

local MAX_ENTRIES = 64
local PREF_JSON_KEY = "recentStampsJson"
local PREF_LEGACY_KEY = "recent"

---Encode native tile transform flags into a portable 3-bit integer (0..7).
---@param flags? integer Native tile transform flags.
---@return integer bits Compact 3-bit mask (0..7).
local function flagsToBits(flags)
  local pc = app and app.pixelColor
  if not pc or type(flags) ~= "number" or flags == 0 then
    return 0
  end
  return ((flags & pc.TILE_XFLIP ~= 0) and 1 or 0)
    | ((flags & pc.TILE_YFLIP ~= 0) and 2 or 0)
    | ((flags & pc.TILE_DFLIP ~= 0) and 4 or 0)
end

---Decode a portable 3-bit integer (0..7) into native tile transform flags.
---@param bits? integer Compact 3-bit mask (0..7).
---@return integer flags Native tile transform flags.
local function bitsToFlags(bits)
  local pc = app and app.pixelColor
  if not pc or math.type(bits) ~= "integer" or bits < 0 or bits > 7 then
    return 0
  end
  return ((bits & 1 ~= 0) and pc.TILE_XFLIP or 0)
    | ((bits & 2 ~= 0) and pc.TILE_YFLIP or 0)
    | ((bits & 4 ~= 0) and pc.TILE_DFLIP or 0)
end

---Validate and normalize a candidate recent entry into a canonical rich record.
---@param raw any Bare glyph string or stamp table.
---@return table? record Normalized `{ glyph, bits, flags, fg, bg }` record, or nil when invalid.
local function normalizeRecord(raw)
  if type(raw) == "string" then
    if raw == "" or not pcall(Repertoire.scalar, raw) then
      return nil
    end
    return { glyph = raw, bits = 0, flags = 0, fg = nil, bg = nil }
  end
  if type(raw) ~= "table" then
    return nil
  end
  local glyph = raw.glyph or raw.g
  if type(glyph) ~= "string" or glyph == "" or not pcall(Repertoire.scalar, glyph) then
    return nil
  end
  local bits
  if math.type(raw.bits) == "integer" and raw.bits >= 0 and raw.bits <= 7 then
    bits = raw.bits
  elseif math.type(raw.b) == "integer" and raw.b >= 0 and raw.b <= 7 then
    bits = raw.b
  elseif type(raw.flags) == "number" then
    bits = flagsToBits(raw.flags)
  else
    bits = 0
  end
  local fg = U.normalizeColorKey(raw.fg)
  local bg = U.normalizeColorKey(raw.bg)
  if (fg == nil) ~= (bg == nil) then
    fg, bg = nil, nil
  end
  return {
    glyph = glyph,
    bits = bits,
    flags = bitsToFlags(bits),
    fg = fg,
    bg = bg,
  }
end

---Compute the exact deduplication key for a rich recent record.
---@param record table Normalized recent record.
---@return string key Exact storage identity key.
local function exactKey(record)
  return record.glyph
    .. "\0"
    .. tostring(record.bits or 0)
    .. "\0"
    .. (record.fg or "")
    .. "\0"
    .. (record.bg or "")
end

---Read recent stamp entries from plugin preferences, migrating legacy string lists if needed.
---@param preferences? table Plugin preferences table.
---@return table[] entries Ordered MRU list of normalized `{ glyph, bits, flags, fg, bg }` records.
function M.read(preferences)
  if type(preferences) ~= "table" and type(preferences) ~= "userdata" then
    return {}
  end
  local rawJson = preferences[PREF_JSON_KEY]
  if type(rawJson) == "string" and rawJson ~= "" then
    local ok, decoded = pcall(Json.parse, rawJson)
    if
      ok
      and type(decoded) == "table"
      and decoded.version == 1
      and type(decoded.entries) == "table"
    then
      local result, seen = {}, {}
      for _, item in ipairs(decoded.entries) do
        local record = normalizeRecord(item)
        if record then
          local key = exactKey(record)
          if not seen[key] then
            seen[key] = true
            result[#result + 1] = record
            if #result >= MAX_ENTRIES then
              break
            end
          end
        end
      end
      return result
    end
  end

  local legacy = preferences[PREF_LEGACY_KEY]
  if type(legacy) ~= "table" and type(legacy) ~= "userdata" then
    return {}
  end
  local copied = U.copy(legacy)
  local result, seen = {}, {}
  for _, item in ipairs(copied) do
    local record = normalizeRecord(item)
    if record then
      local key = exactKey(record)
      if not seen[key] then
        seen[key] = true
        result[#result + 1] = record
        if #result >= MAX_ENTRIES then
          break
        end
      end
    end
  end
  return result
end

---Persist normalized recent stamp records into plugin preferences.
---@param preferences table Plugin preferences table.
---@param entries table[] Ordered MRU list of records.
function M.write(preferences, entries)
  local payloadEntries = {}
  local legacyGlyphs, seenGlyph = {}, {}
  for _, item in ipairs(entries or {}) do
    local record = normalizeRecord(item)
    if record then
      local encoded = { g = record.glyph, b = record.bits }
      if record.fg and record.bg then
        encoded.fg = record.fg
        encoded.bg = record.bg
      end
      payloadEntries[#payloadEntries + 1] = encoded
      if not seenGlyph[record.glyph] and #legacyGlyphs < MAX_ENTRIES then
        seenGlyph[record.glyph] = true
        legacyGlyphs[#legacyGlyphs + 1] = record.glyph
      end
      if #payloadEntries >= MAX_ENTRIES then
        break
      end
    end
  end
  preferences[PREF_JSON_KEY] = Json.stringify(
    { version = 1, entries = Json.array(payloadEntries) },
    { pretty = false }
  )
  preferences[PREF_LEGACY_KEY] = legacyGlyphs
end

---Record a batch of drawn stamps, newest first in the resulting history.
---@param preferences table Plugin preferences table.
---@param entries table[] Stamp records in write order.
---@return table[] entries Updated MRU entries.
function M.recordMany(preferences, entries)
  local result, seen = {}, {}
  local current = M.read(preferences)
  local function append(record)
    if record then
      local key = exactKey(record)
      if not seen[key] and #result < MAX_ENTRIES then
        seen[key] = true
        result[#result + 1] = record
      end
    end
  end
  for i = #entries, 1, -1 do
    append(normalizeRecord(entries[i]))
    if #result == MAX_ENTRIES then
      break
    end
  end
  if #result == 0 then
    return current
  end
  for _, old in ipairs(current) do
    append(old)
  end
  M.write(preferences, result)
  return result
end

---Project recent records according to orientation and color awareness options.
---@param entries? table[] Raw recent entries (strings or rich records).
---@param mode? table Projection options `{ orientation = boolean, colors = boolean }`.
---@return table[] projected Deduplicated MRU list of `{ glyph, flags?, fg?, bg? }` items.
function M.project(entries, mode)
  if type(entries) ~= "table" then
    return {}
  end
  local orientation = mode ~= nil and mode.orientation == true
  local colors = mode ~= nil and mode.colors == true
  local result, seen = {}, {}
  for _, raw in ipairs(entries) do
    local record = normalizeRecord(raw)
    if record then
      local key = record.glyph
      if orientation then
        key = key .. "\0f:" .. tostring(record.bits)
      end
      if colors then
        key = key .. "\0c:" .. (record.fg or "") .. ":" .. (record.bg or "")
      end
      if not seen[key] then
        seen[key] = true
        result[#result + 1] = {
          glyph = record.glyph,
          flags = orientation and record.flags or nil,
          fg = colors and record.fg or nil,
          bg = colors and record.bg or nil,
        }
      end
    end
  end
  return result
end

---Clear all persisted recent stamp history.
---@param preferences table Plugin preferences table.
function M.clear(preferences)
  preferences[PREF_JSON_KEY] = nil
  preferences[PREF_LEGACY_KEY] = {}
end

return M
