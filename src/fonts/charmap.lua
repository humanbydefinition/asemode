local U = require("src.core.util")
local Repertoire = require("src.fonts.repertoire")
local Grapheme = require("src.unicode.grapheme")
local M = { MAX_TILES = 65534, MAX_FILE_BYTES = 4 * 1024 * 1024 }

---@class AsemodeCharMap
---@field source string
---@field format "grid"|"playscii"
---@field filename? string
---@field columns? integer
---@field rows? integer
---@field count? integer
---@field characters? string[]
---@field authored? string[]
---@field labels? table<integer, string>
---@field generated? integer
---@field selectors? integer
---@field lines? string[]

---Generate deterministic auto-assigned characters matching @textmode/document/tileset.
---Maps 0..94 to U+0020..U+007E, skips 0x7F..0x9F and surrogates 0xD800..0xDFFF.
---@param count integer Number of tiles (1..65534).
---@return string[] characters Unique single-scalar characters in tile index order.
function M.autoAssign(count)
  count = U.integer(count, "Tile count", 1, M.MAX_TILES)
  local result = {}
  for i = 0, count - 1 do
    local cp = 32 + i
    if cp >= 0x7f then
      cp = cp + 33
    end
    if cp >= 0xd800 then
      cp = cp + 0x800
    end
    result[i + 1] = utf8.char(cp)
  end
  return result
end

---Split UTF-8 text into lines across CRLF, LF, and CR, stripping at most one trailing empty line.
---@param text string Raw .char file text.
---@return string[] rows Extracted line strings.
local function splitRows(text)
  if text:sub(1, 3) == "\239\187\191" then
    text = text:sub(4)
  end
  local rows, i, n = {}, 1, #text
  while i <= n + 1 do
    local sep = text:find("[\r\n]", i)
    if not sep then
      rows[#rows + 1] = text:sub(i)
      break
    end
    rows[#rows + 1] = text:sub(i, sep - 1)
    if text:byte(sep) == 13 and text:byte(sep + 1) == 10 then
      i = sep + 2
    else
      i = sep + 1
    end
  end
  if #rows > 0 and rows[#rows] == "" then
    rows[#rows] = nil
  end
  return rows
end

local function parseGrid(rows, columns, count)
  local expectedRows = math.ceil(count / columns)
  U.check(
    #rows == expectedRows,
    string.format(
      "Tileset .char map must contain exactly %d row(s) for %d tile(s) (found %d)",
      expectedRows,
      count,
      #rows
    )
  )
  local characters, seen, remaining = {}, {}, count
  for rowIndex, rowText in ipairs(rows) do
    U.check(
      utf8.len(rowText) ~= nil,
      "Tileset .char map row " .. rowIndex .. " contains invalid UTF-8"
    )
    U.check(
      not Grapheme.firstJoin(rowText),
      "Tileset .char map row "
        .. rowIndex
        .. " contains a multi-codepoint grapheme cluster. Asemode requires one Unicode scalar per tile"
    )
    local rowChars = {}
    for _, cp in utf8.codes(rowText) do
      rowChars[#rowChars + 1] = utf8.char(cp)
    end
    local expectedCells = math.min(columns, remaining)
    U.check(
      #rowChars == expectedCells,
      string.format(
        "Tileset .char map row %d must contain exactly %d character(s) (found %d)",
        rowIndex,
        expectedCells,
        #rowChars
      )
    )
    for _, ch in ipairs(rowChars) do
      local first = seen[ch]
      U.check(
        not first,
        string.format(
          "Tileset .char map contains duplicate character %q at tile %d and tile %d",
          ch,
          first or 0,
          #characters + 1
        )
      )
      characters[#characters + 1] = ch
      seen[ch] = #characters
    end
    remaining = remaining - expectedCells
  end
  return characters
end

local imageExtensions = {
  png = true,
  bmp = true,
  gif = true,
  webp = true,
  tga = true,
  jpg = true,
  jpeg = true,
}

---Parse a Playscii mapping row as Unicode scalars, preserving spaces and authored labels.
local function playsciiRow(text, line)
  local keys, labels, selectors = {}, {}, 0
  for _, cp in utf8.codes(text) do
    local ch = utf8.char(cp)
    if cp == 0xfe0e or cp == 0xfe0f then
      local prev = #keys
      U.check(
        prev > 0 and not labels[prev] and Grapheme.firstJoin(keys[prev] .. ch),
        "Playscii .char line " .. line .. " has a presentation selector without a base character"
      )
      labels[prev] = keys[prev] .. ch
      selectors = selectors + 1
    else
      keys[#keys + 1] = ch
    end
  end
  U.check(
    not Grapheme.firstJoin(table.concat(keys)),
    "Playscii .char line " .. line .. " contains a multi-codepoint grapheme cluster"
  )
  return keys, labels, selectors
end

---Assign duplicate and unlabelled tiles private-use keys. Reserve all authored keys first.
local function assignPlaysciiKeys(authored, count)
  local characters, used, generated = {}, {}, 0
  for i, key in ipairs(authored) do
    if not used[key] then
      characters[i], used[key] = key, true
    end
  end
  local fallback = 0x100000
  for i = 1, count do
    if not characters[i] then
      local key = utf8.char(0xf0000 + i - 1)
      if used[key] then
        while used[utf8.char(fallback)] do
          fallback = fallback + 1
        end
        key = utf8.char(fallback)
      end
      characters[i], used[key], generated = key, true, generated + 1
    end
  end
  return characters, generated
end

---Recognize the Playscii header and prepare keys, or retain plain-grid rows for layout validation.
---@param text string Raw UTF-8 map contents.
---@return AsemodeCharMap map Parsed map.
function M.parseFile(text)
  U.check(type(text) == "string", "Provide a UTF-8 .char map")
  U.check(#text <= M.MAX_FILE_BYTES, ".char file exceeds the 4 MiB limit")
  local lines = splitRows(text)
  local header = {}
  for i, line in ipairs(lines) do
    if line:sub(1, 2) ~= "//" then
      header[#header + 1] = i
      if #header == 2 then
        break
      end
    end
  end
  local first, second = header[1], header[2]
  local filename = first and lines[first]:match("^%s*(.-)%s*$") or ""
  local extension = filename:lower():match("%.([a-z]+)$")
  local imageName = extension and imageExtensions[extension]
  local dimensions = second and lines[second] or ""
  local cols, rows = dimensions:match("^%s*([+-]?%d+)%s*,%s*([+-]?%d+)%s*$")
  if
    not ((filename == "" or imageName) and cols)
    and not (imageName and (first > 1 or dimensions:match("^%s*[+-]?%d+%s*,")))
  then
    return { source = text, format = "grid", lines = lines }
  end
  U.check(
    cols,
    "Playscii .char header must declare columns and rows as two integers separated by a comma"
  )
  for i, line in ipairs(lines) do
    U.check(utf8.len(line), "Playscii .char line " .. i .. " contains invalid UTF-8")
  end
  cols = U.integer(tonumber(cols), "Playscii columns", 1, M.MAX_TILES)
  rows = U.integer(tonumber(rows), "Playscii rows", 1, M.MAX_TILES)
  local count = U.integer(cols * rows, "Playscii tile count", 1, M.MAX_TILES)
  local authored, labels, selectors = {}, {}, 0
  local mappedRows, aligned = 0, true
  for i = second + 1, #lines do
    local line = lines[i]
    if line ~= "" and line:sub(1, 2) ~= "//" then
      local keys, rowLabels, removed = playsciiRow(line, i)
      mappedRows = mappedRows + 1
      aligned = aligned and #keys == cols
      selectors = selectors + removed
      U.check(
        #authored + #keys <= count,
        "Playscii .char line " .. i .. " exceeds the declared tile count"
      )
      for j, key in ipairs(keys) do
        local index = #authored + 1
        authored[index], labels[index] = key, rowLabels[j]
      end
    end
  end
  U.check(
    selectors == 0 or (aligned and mappedRows == rows),
    "Playscii .char presentation selectors require one complete mapping row per image row"
  )
  local characters, generated = assignPlaysciiKeys(authored, count)
  return {
    source = text,
    format = "playscii",
    filename = filename,
    columns = cols,
    rows = rows,
    count = count,
    authored = authored,
    labels = labels,
    characters = characters,
    generated = generated,
    selectors = selectors,
  }
end

---Read and parse a bounded .char file.
---@param path string Map file path.
---@return AsemodeCharMap map Parsed map.
function M.readFile(path)
  return M.parseFile(U.read(path, M.MAX_FILE_BYTES))
end

---Resolve a parsed map to keys in tile order.
---@param map? AsemodeCharMap Parsed map, or nil for automatic keys.
---@param columns integer Sheet columns per row.
---@param count integer Number of tiles to assign.
---@return string[] characters Unique single-scalar keys.
function M.resolve(map, columns, count)
  columns = U.integer(columns, "Columns", 1, M.MAX_TILES)
  count = U.integer(count, "Tile count", 1, M.MAX_TILES)
  if not map then
    return M.autoAssign(count)
  end
  if map.format == "playscii" then
    U.check(
      columns == map.columns and count == map.count,
      "The slice grid must match the Playscii .char header"
    )
    return U.copy(map.characters)
  end
  return parseGrid(map.lines, columns, count)
end

---Parse a .char map against supplied tileset geometry.
---@param text string Raw UTF-8 map contents.
---@param columns integer Sheet columns per row.
---@param count integer Number of tiles to assign.
---@return string[] characters Unique single-scalar keys.
function M.parse(text, columns, count)
  return M.resolve(M.parseFile(text), columns, count)
end

---Validate an array of unique single-scalar tileset characters.
---@param characters string[] Character keys in tile order.
---@return string[] validated Validated copy of character keys.
function M.validate(characters)
  U.check(
    type(characters) == "table" and #characters >= 1 and #characters <= M.MAX_TILES,
    "Tileset must contain 1 to " .. M.MAX_TILES .. " characters"
  )
  local result, seen = {}, {}
  for i = 1, #characters do
    local ch = characters[i]
    Repertoire.scalar(ch)
    U.check(not seen[ch], "Duplicate character in tileset at tile " .. i)
    seen[ch] = i
    result[i] = ch
  end
  return result
end

return M
