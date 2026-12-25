local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  test(
    "replace preview renders native tiles with real orientation transforms and caching",
    function()
      Sandbox.withEnv({
        hostDefaults = true,
        app = { frame = 1 },
        globals = { Image = Host.fakeImage },
        reload = { "src.document.transforms", "src.document.profile", "src.ui.replace_preview" },
      }, function()
        local preview = require("src.ui.replace_preview")
        local pc = app.pixelColor
        local red = pc.rgba(255, 0, 0, 255)
        local green = pc.rgba(0, 255, 0, 255)
        local mask = Host.fakeImage(8, 8, ColorMode.RGB)
        mask:drawPixel(0, 0, red)
        mask:drawPixel(7, 0, green)

        local index = {
          profile = { kind = "tileset", colorMode = "native", cellWidth = 8, cellHeight = 8 },
          glyphs = { A = { tile = { image = mask }, meta = {} } },
        }
        local renderer = preview.createRenderer(index)

        local upright = renderer({
          glyphKey = "A",
          foregroundRGBA = "#0000ffff",
          backgroundRGBA = "#000000ff",
          flags = 0,
        })
        assert(not rawequal(upright, mask))
        assert(upright:getPixel(0, 0) == red and upright:getPixel(7, 0) == green)

        local cached = renderer({
          glyphKey = "A",
          foregroundRGBA = "#0000ffff",
          backgroundRGBA = "#000000ff",
          flags = 0,
        })
        assert(rawequal(cached, upright))

        local flipped = renderer({
          glyphKey = "A",
          foregroundRGBA = "#0000ffff",
          backgroundRGBA = "#000000ff",
          flags = pc.TILE_XFLIP,
        })
        assert(not rawequal(flipped, upright))
        assert(flipped:getPixel(0, 0) == green and flipped:getPixel(7, 0) == red)

        local fallback = renderer({
          glyphKey = "missing",
          foregroundRGBA = "#ff0000ff",
          backgroundRGBA = "#00000000",
          flags = 0,
        })
        assert(fallback.width == 8 and fallback.height == 8 and fallback:isEmpty())
      end)
    end
  )
end
