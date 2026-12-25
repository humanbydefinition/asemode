local U = require("src.core.util")
local Parser = require("src.fonts.parser")
local Metrics = require("src.fonts.metrics")
local Render = require("src.fonts.render")
local Tileset = require("src.fonts.tileset")
local M = {}

local DEFAULT_SAMPLE = { "AaBb 012", "CcDd @#?" }
local SPECIMEN_COLS = 8
local SPECIMEN_COL_GAP = 1
local SPECIMEN_ROW_GAP = 3

---Tint all opaque pixels of a rendered monochrome mask in place.
---@param mask Image? Rendered alpha mask.
---@param inkR integer Red byte.
---@param inkG integer Green byte.
---@param inkB integer Blue byte.
---@return Image? mask Tinted mask image.
function M.tintMask(mask, inkR, inkG, inkB)
  local pc = app and app.pixelColor
  if mask and pc and (inkR ~= 255 or inkG ~= 255 or inkB ~= 255) then
    for pixel in mask:pixels() do
      local a = pc.rgbaA(pixel())
      if a > 0 then
        pixel(pc.rgba(inkR, inkG, inkB, a))
      end
    end
  end
  return mask
end

---Render a compact specimen image for an SFNT font byte buffer.
---@param bytes string Raw TTF/OTF bytes.
---@param options? table Optional `{ lines, rowGap, colGap, inkR, inkG, inkB, fallbackToMapped, requireNonEmpty }`.
---@return Image? image Rendered specimen image.
---@return integer? glyphCount Total mapped glyphs in font.
---@return table? cellDimensions Default cell dimensions `{ width, height }` at 8px.
function M.renderSfnt(bytes, options)
  options = options or {}
  if type(Image) ~= "function" and type(Image) ~= "table" then
    return nil, nil
  end
  local ok, font = pcall(Parser.parse, bytes)
  if not ok or not font then
    if options.requireNonEmpty then
      error(font, 0)
    end
    return nil, nil
  end
  local glyphCount = 0
  for _ in pairs(font.mapping or {}) do
    glyphCount = glyphCount + 1
  end
  local lines = options.lines or DEFAULT_SAMPLE
  if type(lines) == "string" then
    lines = { lines }
  end
  local rows, supported, maxCols = {}, {}, 0
  for _, line in ipairs(lines) do
    local row = {}
    for _, cp in utf8.codes(line) do
      local key = utf8.char(cp)
      row[#row + 1] = key
      if font.mapping[cp] then
        supported[#supported + 1] = key
      end
    end
    rows[#rows + 1] = row
    maxCols = math.max(maxCols, #row)
  end
  if options.fallbackToMapped and #supported < 3 then
    rows, supported, maxCols = { {}, {} }, {}, 0
    local cps = {}
    for cp in pairs(font.mapping or {}) do
      if cp > 32 then
        cps[#cps + 1] = cp
      end
    end
    table.sort(cps)
    for i = 1, math.min(16, #cps) do
      local key = utf8.char(cps[i])
      local rowIndex = i <= 8 and 1 or 2
      rows[rowIndex][#rows[rowIndex] + 1] = key
      supported[#supported + 1] = key
      maxCols = math.max(maxCols, #rows[rowIndex])
    end
  end
  local keys = table.concat(supported)
  if options.requireNonEmpty then
    U.check(keys ~= "", "No specimen characters available")
  elseif keys == "" or maxCols == 0 then
    return nil, glyphCount
  end
  local glyphs = font:characters(keys)
  local profile = Metrics.measure(font, glyphs, { pixelSize = 8 })
  local inkR = options.inkR or 255
  local inkG = options.inkG or 255
  local inkB = options.inkB or 255
  local masks = {}
  for _, glyph in ipairs(glyphs) do
    masks[glyph.glyphKey] = M.tintMask(Render.mask(glyph, profile), inkR, inkG, inkB)
  end
  local rowGap = options.rowGap or SPECIMEN_ROW_GAP
  local colGap = options.colGap or SPECIMEN_COL_GAP
  local rowCount = #rows
  if options.fallbackToMapped and rowCount == 2 and #rows[2] == 0 then
    rowCount = 1
  end
  local imgW = math.max(1, (profile.cellWidth + colGap) * maxCols - colGap)
  local imgH = math.max(1, profile.cellHeight * rowCount + rowGap * (rowCount - 1))
  local image = Image(imgW, imgH, ColorMode.RGB)
  for rowIndex = 1, rowCount do
    for colIndex, key in ipairs(rows[rowIndex]) do
      local mask = masks[key]
      if mask then
        image:drawImage(
          mask,
          Point(
            (colIndex - 1) * (profile.cellWidth + colGap),
            (rowIndex - 1) * (profile.cellHeight + rowGap)
          )
        )
      end
    end
  end
  return image, glyphCount, { width = profile.cellWidth, height = profile.cellHeight }
end

---Render a compact specimen image for a decoded tileset payload.
---@param data table Tileset payload `{ tileWidth, tileHeight, characters, tilePixels }`.
---@param colorMode string `"remap"` or `"native"`.
---@param inkR integer Remap ink red.
---@param inkG integer Remap ink green.
---@param inkB integer Remap ink blue.
---@return Image? image Rendered specimen image.
function M.renderTileset(data, colorMode, inkR, inkG, inkB)
  if type(Image) ~= "function" and type(Image) ~= "table" then
    return nil
  end
  if not (data and data.tileWidth and data.tileHeight and data.characters) then
    return nil
  end
  local tilePixels = data.tilePixels
  if not tilePixels and data.rleBytes and data.byteLength then
    tilePixels = Tileset.decodeRle(data.rleBytes, data.byteLength)
  end
  if type(tilePixels) ~= "string" then
    return nil
  end
  local tw, th = data.tileWidth, data.tileHeight
  local tileBytes = tw * th * 4
  local count = #data.characters
  if count == 0 or #tilePixels < tileBytes then
    return nil
  end
  local byChar = {}
  for i, ch in ipairs(data.characters) do
    byChar[ch] = i
  end
  local indices, seen = {}, {}
  local maskMode = data.defaultMaskMode or "textmode"
  local function isVisible(i)
    if not i or i < 1 or i > count then
      return false
    end
    local base = (i - 1) * tileBytes
    if base + tileBytes > #tilePixels then
      return false
    end
    for p = base + 1, base + tileBytes, 4 do
      local r, g, b, a = tilePixels:byte(p, p + 3)
      if
        a > 0
        and (
          colorMode == "native"
          or maskMode == "alpha"
          or (0.299 * r + 0.587 * g + 0.114 * b) > 127.5
        )
      then
        return true
      end
    end
    return false
  end
  local supported = 0
  for _, line in ipairs(DEFAULT_SAMPLE) do
    for _, cp in utf8.codes(line) do
      local ch = utf8.char(cp)
      local i = ch ~= " " and byChar[ch] or nil
      if isVisible(i) then
        supported = supported + 1
        indices[#indices + 1] = i - 1
      else
        indices[#indices + 1] = false
      end
    end
  end
  if supported < 3 then
    indices = {}
    for i = 1, count do
      if #indices >= 16 then
        break
      end
      if not seen[i] and isVisible(i) then
        seen[i] = true
        indices[#indices + 1] = i - 1
      end
    end
    if #indices == 0 then
      return nil
    end
  end
  local cols = math.min(SPECIMEN_COLS, #indices)
  local rows = #indices > SPECIMEN_COLS and 2 or 1
  local img = Image(
    cols * tw + (cols - 1) * SPECIMEN_COL_GAP,
    rows * th + (rows - 1) * SPECIMEN_ROW_GAP,
    ColorMode.RGB
  )
  for n, sheetIndex in ipairs(indices) do
    local col = (n - 1) % 8
    local row = (n - 1) // 8
    local tileImg = sheetIndex ~= false
      and Tileset.renderTileImage(tilePixels, sheetIndex, tw, th, tw, th, colorMode, maskMode)
    if tileImg then
      if colorMode ~= "native" then
        M.tintMask(tileImg, inkR, inkG, inkB)
      end
      img:drawImage(tileImg, Point(col * (tw + SPECIMEN_COL_GAP), row * (th + SPECIMEN_ROW_GAP)))
    end
  end
  return img
end

---Render amber clipping overflow pixels outside the cell box for a vector glyph.
---@param glyph table Clipped glyph outline descriptor.
---@param profile table Measured font profile (`cellWidth`, `cellHeight`, `originX`, `baseline`, `scale`).
---@param options? table Optional `{ padLimit, maxAlpha, skipEmpty }`.
---@return Image? overflow Rendered overflow image, or nil when unavailable.
---@return table? padding Padding `{ left, right, top, bottom }` in pixels.
function M.renderOverflow(glyph, profile, options)
  options = options or {}
  local pc = app and app.pixelColor
  if not (profile and glyph and glyph.contours and #glyph.contours > 0 and pc) then
    return nil
  end
  if type(Image) ~= "function" and type(Image) ~= "table" then
    return nil
  end
  local padLimit = options.padLimit or 128
  local maxAlpha = options.maxAlpha or 255
  local x = profile.originX + (glyph.offsetX or 0)
  local padding = {
    left = math.min(padLimit, math.max(0, math.ceil(-(x + glyph.xMin * profile.scale)))),
    right = math.min(
      padLimit,
      math.max(0, math.ceil(x + glyph.xMax * profile.scale - profile.cellWidth))
    ),
    top = math.min(padLimit, math.max(0, math.ceil(glyph.yMax * profile.scale - profile.baseline))),
    bottom = math.min(
      padLimit,
      math.max(0, math.ceil(profile.baseline - glyph.yMin * profile.scale - profile.cellHeight))
    ),
  }
  if options.skipEmpty and padding.left + padding.right + padding.top + padding.bottom == 0 then
    return nil
  end
  local width = profile.cellWidth + padding.left + padding.right
  local height = profile.cellHeight + padding.top + padding.bottom
  local ok, raster = pcall(Render.mask, glyph, {
    cellWidth = width,
    cellHeight = height,
    originX = profile.originX + padding.left,
    baseline = profile.baseline + padding.top,
    scale = profile.scale,
  })
  if not ok or not raster then
    return nil
  end
  local overflow = Image(width, height, ColorMode.RGB)
  for y = 0, height - 1 do
    for xPixel = 0, width - 1 do
      if
        xPixel < padding.left
        or xPixel >= padding.left + profile.cellWidth
        or y < padding.top
        or y >= padding.top + profile.cellHeight
      then
        local alpha = pc.rgbaA(raster:getPixel(xPixel, y))
        if alpha > 0 then
          overflow:drawPixel(xPixel, y, pc.rgba(255, 193, 72, math.min(maxAlpha, alpha)))
        end
      end
    end
  end
  return overflow, padding
end

return M
