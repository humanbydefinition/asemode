-- SFNT font dispatcher. Routes standalone TrueType ("glyf") and OpenType
-- fonts to the matching outline backend, mirroring the signature dispatch
-- in textmode.js (parseFontBuffer) with Asemode's bounded validation.
local U = require("src.core.util")
local Sfnt = require("src.fonts.sfnt")
local Truetype = require("src.fonts.truetype")
local Cff = require("src.fonts.cff")
local M = {}

---Parse a standalone TrueType or OpenType font from binary data.
---@param data string Font file bytes.
---@return table font Parsed font metrics and glyph accessors.
function M.parse(data)
  U.check(type(data) == "string" and #data <= 16 * 1024 * 1024, "Font exceeds the 16 MiB limit")
  local signature = data:sub(1, 4)
  if signature == "ttcf" then
    error("Font collections (.ttc) are not supported; use a standalone .ttf or .otf font", 2)
  elseif signature == "wOF2" then
    error("WOFF2 fonts are not supported. Use .ttf, .otf, or .woff decoded to SFNT data", 2)
  elseif signature == "wOFF" then
    error("WOFF fonts are not supported. Use a decoded standalone .ttf or .otf font", 2)
  end
  U.check(
    signature == "\0\1\0\0" or signature == "true" or signature == "OTTO",
    "Use a standalone TrueType (.ttf) or OpenType (.otf) font"
  )
  local tables = Sfnt.directory(data)
  for _, tag in ipairs({ "fvar", "COLR", "CBDT", "sbix", "SVG " }) do
    U.check(
      not tables[tag],
      "Unsupported font table: " .. tag .. "; use a static monochrome TrueType or OpenType font"
    )
  end
  U.check(
    not tables["CFF2"],
    "Unsupported font table: CFF2; variable OpenType (CFF2) fonts are not supported"
  )
  for _, tag in ipairs({ "head", "maxp", "hhea", "hmtx", "cmap" }) do
    U.check(tables[tag], "Missing font table: " .. tag)
  end
  local hasGlyf = tables.glyf ~= nil and tables.loca ~= nil
  local hasCff = tables["CFF "] ~= nil
  U.check(
    not (hasGlyf and hasCff),
    "Font has both glyf and CFF outlines; use a font with one outline format"
  )
  U.check(
    hasGlyf or hasCff,
    "Missing font outline table: use a TrueType (glyf) or OpenType (CFF) font"
  )
  local font = { glyphCache = {} }
  Sfnt.metrics(font, tables)
  Sfnt.cmap(font, tables)
  if hasCff then
    Cff.attach(font, tables)
    font.outlineKind = "cff"
  else
    Truetype.attach(font, tables)
    font.outlineKind = "glyf"
  end
  Sfnt.attachCharacters(font)
  return font
end

return M
