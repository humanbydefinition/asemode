local U = require("src.core.util")
local Charmap = require("src.fonts.charmap")
local M = {
  MAX_DIMENSION = 1024,
  MAX_TILES = Charmap.MAX_TILES,
  MAX_PIXEL_BYTES = 64 * 1024 * 1024,
}

---Encode packed RGBA8 pixel bytes into compact lossless rle-rgba-v1 packets.
---@param rgba string Packed RGBA8 byte string (length multiple of 4).
---@return string rle Encoded RLE byte string.
function M.encodeRle(rgba)
  U.check(type(rgba) == "string" and #rgba % 4 == 0, "Invalid RGBA pixel buffer")
  local count = #rgba // 4
  local out, i = {}, 0
  while i < count do
    local base = i * 4 + 1
    local px = rgba:sub(base, base + 3)
    local run = 1
    while i + run < count and run < 128 do
      local off = (i + run) * 4 + 1
      if rgba:sub(off, off + 3) ~= px then
        break
      end
      run = run + 1
    end
    if run >= 2 then
      out[#out + 1] = string.char(128 + run - 1) .. px
      i = i + run
    else
      local start = i
      local lit = 1
      i = i + 1
      while i < count and lit < 128 do
        local cur = i * 4 + 1
        local nxt = (i + 1) * 4 + 1
        if i + 1 < count and rgba:sub(cur, cur + 3) == rgba:sub(nxt, nxt + 3) then
          break
        end
        lit = lit + 1
        i = i + 1
      end
      out[#out + 1] = string.char(lit - 1) .. rgba:sub(start * 4 + 1, (start + lit) * 4)
    end
  end
  return table.concat(out)
end

---Decode an rle-rgba-v1 stream into packed RGBA8 pixel bytes.
---@param rle string Encoded RLE byte string.
---@param expectedBytes integer Expected decoded byte length.
---@param checkpoint? fun(message: string) Cooperative progress callback.
---@return string rgba Decoded packed RGBA8 pixel bytes.
function M.decodeRle(rle, expectedBytes, checkpoint)
  U.check(
    type(rle) == "string"
      and type(expectedBytes) == "number"
      and expectedBytes >= 0
      and expectedBytes % 4 == 0,
    "Invalid RLE tileset stream"
  )
  local out, pos, written, n, packets = {}, 1, 0, #rle, 0
  while pos <= n do
    packets = packets + 1
    if checkpoint and packets % 1024 == 0 then
      checkpoint("Decoding tileset pixels")
    end
    local ctrl = rle:byte(pos)
    pos = pos + 1
    if ctrl >= 128 then
      local run = ctrl - 128 + 1
      U.check(pos + 3 <= n, "Truncated RLE run packet")
      local px = rle:sub(pos, pos + 3)
      pos = pos + 4
      written = written + run * 4
      U.check(written <= expectedBytes, "RLE tileset data exceeds expected size")
      out[#out + 1] = string.rep(px, run)
    else
      local lit = ctrl + 1
      local bytes = lit * 4
      U.check(pos + bytes - 1 <= n, "Truncated RLE literal packet")
      written = written + bytes
      U.check(written <= expectedBytes, "RLE tileset data exceeds expected size")
      out[#out + 1] = rle:sub(pos, pos + bytes - 1)
      pos = pos + bytes
    end
  end
  U.check(written == expectedBytes, "RLE tileset data length mismatch")
  return table.concat(out)
end

---Convert an Aseprite Image (RGB, GRAY, or INDEXED with palette) to tight RGBA8 bytes.
---@param image Image Source Aseprite image.
---@param palette? Palette Palette used when image.colorMode == ColorMode.INDEXED.
---@return string rgba Tightly packed [R, G, B, A] bytes with a == 0 normalized to 0.
function M.imageToRgba(image, palette)
  local pc = app.pixelColor
  local w, h = image.width, image.height
  U.check(w > 0 and h > 0, "Tileset image must have positive dimensions")
  local rows = {}
  local mode = image.colorMode
  for y = 0, h - 1 do
    local buf = {}
    for x = 0, w - 1 do
      local p = image:getPixel(x, y)
      local r, g, b, a
      if mode == ColorMode.RGB then
        r, g, b, a = pc.rgbaR(p), pc.rgbaG(p), pc.rgbaB(p), pc.rgbaA(p)
      elseif mode == ColorMode.GRAY then
        local v = pc.grayaV(p)
        r, g, b, a = v, v, v, pc.grayaA(p)
      elseif mode == ColorMode.INDEXED then
        U.check(
          palette and p < #palette,
          "Indexed tileset sheet has no usable palette; convert to RGB first"
        )
        local c = palette:getColor(p)
        r, g, b, a = c.red, c.green, c.blue, c.alpha
      else
        error("Unsupported tileset image color mode; use an RGBA, grayscale, or indexed PNG")
      end
      if a == 0 then
        buf[x + 1] = "\0\0\0\0"
      else
        buf[x + 1] = string.char(r, g, b, a)
      end
    end
    rows[y + 1] = table.concat(buf)
  end
  return table.concat(rows)
end

---Build a cached monochrome sheet preview using the textmode luminance threshold.
---@param sheetImage Image Source tileset sheet image.
---@param inkR integer Monochrome ink red channel.
---@param inkG integer Monochrome ink green channel.
---@param inkB integer Monochrome ink blue channel.
---@return Image? masked Rendered monochrome sheet image, or nil when unsupported.
function M.renderMaskedSheet(sheetImage, inkR, inkG, inkB)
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

---Load an image sheet and its palette, if indexed, with one file access.
---The temporary sprite shares one host read between the rendered image and palette.
---@param path string Image file path.
---@return table sheet Loaded sheet containing `image`, optional independent `palette`, `width`, and `height`.
function M.loadSheet(path)
  U.check(type(path) == "string" and path ~= "", "Choose a tileset image file")
  local previous = app.activeSprite
  -- Wrap Sprite() in a Lua function so Aseprite attributes file access to this module instead of [C].
  local opened, sprite = pcall(function()
    return Sprite({ fromFile = path, oneFrame = true })
  end)
  if not opened then
    error(sprite, 0)
  end
  local ok, result = pcall(function()
    U.check(sprite, "Could not read tileset image file")
    local image = Image(sprite)
    U.check(image and image.width > 0 and image.height > 0, "Could not read tileset image file")
    local palette
    if image.colorMode == ColorMode.INDEXED then
      local source = sprite.palettes and sprite.palettes[1]
      U.check(source, "Indexed tileset sheet has no usable palette; convert to RGB first")
      palette = Palette(source)
    end
    return { image = image, palette = palette, width = image.width, height = image.height }
  end)
  -- Restore the user's document before closing the temporary loader sprite.
  if previous then
    app.activeSprite = previous
  end
  local closed, closeError = true, nil
  if sprite then
    closed, closeError = pcall(function()
      sprite:close()
    end)
  end
  if previous then
    app.activeSprite = previous
  end
  if not closed then
    error(closeError, 0)
  end
  if not ok then
    error(result, 0)
  end
  return result
end

---Resolve and validate tileset sheet layout parameters against image dimensions.
---@param width integer Sheet width in pixels.
---@param height integer Sheet height in pixels.
---@param options table Layout options (`columns`, `rows`, `count?`, `marginX?`, `marginY?`, `spacingX?`, `spacingY?`).
---@return table layout Validated layout containing tileWidth, tileHeight, columns, rows, count, margins, spacing.
function M.resolveLayout(width, height, options)
  options = options or {}
  width = U.integer(width, "Image width", 1, 65535)
  height = U.integer(height, "Image height", 1, 65535)
  local columns = U.integer(options.columns, "Columns", 1, M.MAX_TILES)
  local rows = U.integer(options.rows, "Rows", 1, M.MAX_TILES)
  local marginX = U.integer(options.marginX or options.margin or 0, "Margin X", 0, 1024)
  local marginY = U.integer(options.marginY or options.margin or 0, "Margin Y", 0, 1024)
  local spacingX = U.integer(options.spacingX or options.spacing or 0, "Spacing X", 0, 1024)
  local spacingY = U.integer(options.spacingY or options.spacing or 0, "Spacing Y", 0, 1024)

  local usableW = width - marginX * 2 - spacingX * (columns - 1)
  local usableH = height - marginY * 2 - spacingY * (rows - 1)
  U.check(usableW > 0 and usableH > 0, "Tileset margins and spacing leave no usable tile area")
  U.check(
    usableW % columns == 0 and usableH % rows == 0,
    "Tileset dimensions do not divide evenly. Check columns, rows, margins, and spacing."
  )
  local tileWidth = usableW // columns
  local tileHeight = usableH // rows
  U.check(
    tileWidth >= 1
      and tileWidth <= M.MAX_DIMENSION
      and tileHeight >= 1
      and tileHeight <= M.MAX_DIMENSION,
    "Tile dimensions must be between 1 and " .. M.MAX_DIMENSION .. " pixels"
  )
  local maxCount = math.min(columns * rows, M.MAX_TILES)
  local count = options.count ~= nil and U.integer(options.count, "Tile count", 1, maxCount)
    or columns * rows
  U.check(count >= 1 and count <= maxCount, "Tile count must be between 1 and " .. maxCount)
  U.check(
    count * tileWidth * tileHeight * 4 <= M.MAX_PIXEL_BYTES,
    "Tileset pixel data exceeds 64 MiB"
  )
  return {
    columns = columns,
    rows = rows,
    count = count,
    marginX = marginX,
    marginY = marginY,
    spacingX = spacingX,
    spacingY = spacingY,
    tileWidth = tileWidth,
    tileHeight = tileHeight,
  }
end

---Slice tightly packed RGBA8 tile bytes from a decoded RGBA8 sheet buffer.
---@param sheetRgba string Full sheet RGBA8 bytes (width * height * 4).
---@param sheetWidth integer Sheet width in pixels.
---@param layout table Validated layout returned by resolveLayout.
---@param checkpoint? fun(message: string) Cooperative progress callback.
---@return string tilePixels Packed RGBA8 bytes for tiles 0..count-1.
function M.sliceTiles(sheetRgba, sheetWidth, layout, checkpoint)
  local tw, th, cols = layout.tileWidth, layout.tileHeight, layout.columns
  local mx, my, sxStep, syStep = layout.marginX, layout.marginY, layout.spacingX, layout.spacingY
  local rowBytes = sheetWidth * 4
  local tileRowBytes = tw * 4
  local chunks = {}
  for i = 0, layout.count - 1 do
    if checkpoint and i % 32 == 0 then
      checkpoint("Slicing tileset")
    end
    local col = i % cols
    local row = i // cols
    local ox = mx + col * (tw + sxStep)
    local oy = my + row * (th + syStep)
    for y = 0, th - 1 do
      local start = (oy + y) * rowBytes + ox * 4 + 1
      chunks[#chunks + 1] = sheetRgba:sub(start, start + tileRowBytes - 1)
    end
  end
  return table.concat(chunks)
end

---Suggest default columns and rows for a newly selected tileset image.
---@param width integer Sheet width in pixels.
---@param height integer Sheet height in pixels.
---@return integer columns Suggested column count.
---@return integer rows Suggested row count.
function M.suggestGrid(width, height)
  if width % 16 == 0 and height % 16 == 0 and width >= 128 and height >= 128 then
    return 16, 16
  end
  for _, size in ipairs({ 8, 16, 12, 32, 6, 10 }) do
    if width % size == 0 and height % size == 0 and width // size >= 2 and height // size >= 1 then
      return width // size, height // size
    end
  end
  return 1, 1
end

---Render one extracted tile into an Aseprite RGB Image with nearest-neighbor scaling and mask/color mode.
---@param tilePixels string Packed RGBA8 bytes for all tiles.
---@param tileIndex integer Zero-based tile index.
---@param nativeW integer Native tile width in pixels.
---@param nativeH integer Native tile height in pixels.
---@param targetW integer Destination cell width in pixels.
---@param targetH integer Destination cell height in pixels.
---@param colorMode string "remap" or "native".
---@param maskMode? string "textmode", "luminance", or "alpha" (used in remap mode).
---@return Image image Rendered Aseprite RGB tile image.
function M.renderTileImage(
  tilePixels,
  tileIndex,
  nativeW,
  nativeH,
  targetW,
  targetH,
  colorMode,
  maskMode
)
  local pc = app.pixelColor
  local image = Image(targetW, targetH, ColorMode.RGB)
  local tileBytes = nativeW * nativeH * 4
  local base = tileIndex * tileBytes
  local mode = maskMode or "textmode"
  for y = 0, targetH - 1 do
    local sy = (y * nativeH) // targetH
    local rowOff = base + sy * nativeW * 4
    for x = 0, targetW - 1 do
      local sx = (x * nativeW) // targetW
      local off = rowOff + sx * 4 + 1
      local r, g, b, a = tilePixels:byte(off, off + 3)
      if colorMode == "native" then
        image:drawPixel(x, y, a == 0 and 0 or pc.rgba(r, g, b, a))
      else
        local alpha
        if mode == "alpha" then
          alpha = a
        elseif mode == "luminance" then
          alpha = math.floor(a * (r * 0.2126 + g * 0.7152 + b * 0.0722) / 255 + 0.5)
        else
          -- Exact parity with textmode.js ascii.frag (Rec. 601 luminance > 0.5 and alpha > 0).
          local luma = r * 0.299 + g * 0.587 + b * 0.114
          alpha = (a > 0 and luma > 127.5) and 255 or 0
        end
        image:drawPixel(x, y, alpha == 0 and 0 or pc.rgba(255, 255, 255, alpha))
      end
    end
  end
  return image
end

return M
