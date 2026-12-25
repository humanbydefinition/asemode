local Charmap = require("src.fonts.charmap")
local Host = require("tests.pure.helpers.host_fakes")
local Loader = require("src.fonts.loader")
local Sandbox = require("tests.pure.helpers.sandbox")
local Tileset = require("src.fonts.tileset")
local U = require("src.core.util")

return function(test)
  test("tileset RLE encodes and decodes RGBA pixels losslessly", function()
    local raw = string.rep("\255\255\255\255", 10)
      .. "\1\2\3\255\4\5\6\255\7\8\9\128"
      .. string.rep("\0\0\0\0", 200)
    local rle = Tileset.encodeRle(raw)
    assert(#rle < #raw)
    assert(Tileset.decodeRle(rle, #raw) == raw)
    assert(not pcall(Tileset.decodeRle, rle, #raw + 4))
  end)

  test("tileset candidates build from decoded snapshots without file access", function()
    Sandbox.withEnv({ hostDefaults = true }, function()
      Sandbox.withPatch(Tileset, "loadSheet", function()
        error("candidate construction must not read image files")
      end, function()
        Sandbox.withPatch(Charmap, "readFile", function()
          error("candidate construction must not read map files")
        end, function()
          local image = Host.fakeImage(2, 1, ColorMode.RGB)
          image:drawPixel(0, 0, app.pixelColor.rgba(255, 0, 0, 255))
          image:drawPixel(1, 0, app.pixelColor.rgba(10, 20, 30, 0))
          local map = Charmap.parseFile("AB")
          local layout = Loader.resolveTilesetLayout(2, 1, map, { columns = 2, rows = 1 })
          local source = {
            imagePath = "/tmp/sheet.png",
            charPath = "/tmp/sheet.char",
            image = image,
            map = map,
            layout = layout,
            colorMode = "native",
            maskMode = "alpha",
          }
          local candidate = Loader.tilesetCandidate(source)
          assert(candidate.path == "/tmp/sheet.png" and candidate.charPath == "/tmp/sheet.char")
          assert(candidate.sheetWidth == 2 and candidate.sheetHeight == 1)
          assert(candidate.tileWidth == 1 and candidate.tileHeight == 1)
          assert(candidate.columns == 2 and candidate.rows == 1 and candidate.count == 2)
          assert(
            candidate.hasExplicitMap
              and candidate.characters[1] == "A"
              and candidate.characters[2] == "B"
          )
          assert(candidate.tilePixels == "\255\0\0\255\0\0\0\0")
          assert(candidate.defaultColorMode == "native" and candidate.defaultMaskMode == "alpha")
          assert(candidate.portableTileset.id:match("^tileset%-v1%-sha256:"))
          assert(candidate.sourceHash == U.hash(candidate.tilePixels))

          local invalid = U.copy(source)
          invalid.layout = { columns = 1, rows = 1, count = 1 }
          assert(not pcall(Loader.tilesetCandidate, invalid))

          local missingImage = U.copy(source)
          missingImage.image = nil
          assert(not pcall(Loader.tilesetCandidate, missingImage))

          local missingMap = U.copy(source)
          missingMap.map = nil
          local okMap, mapError = pcall(Loader.tilesetCandidate, missingMap)
          assert(not okMap and tostring(mapError):find("refresh the preview", 1, true))
        end)
      end)
    end)
  end)
end
