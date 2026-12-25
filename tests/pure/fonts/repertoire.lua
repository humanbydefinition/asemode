local Repertoire = require("src.fonts.repertoire")

return function(test, T)
  test("font repertoire", function()
    assert(Repertoire.scalar("😀") == 0x1f600)
    local missing = Repertoire.missing({ A = true }, { "Z", "B", "Z", "A" })
    assert(table.concat(missing) == "BZ")
    assert(Repertoire.fallback("Z").renderFallback == "space")
    T.throws(function()
      Repertoire.scalar("AB")
    end)
    T.throws(function()
      Repertoire.budget({ kind = "truetype", cellWidth = 8, cellHeight = 8 }, 16385)
    end)
  end)

  test("adding zero-advance glyphs preserves their placement", function()
    local Loader = require("src.fonts.loader")
    local Metrics = require("src.fonts.metrics")
    local key = utf8.char(0x3099)
    local full = Loader.bundled("bescii", { pixelSize = 8 })
    local partial = Loader.bundled("bescii", { pixelSize = 8, characters = "A" })
    assert(#Loader.ensureCharacters(partial, { key }) == 0)
    local function find(job)
      for _, glyph in ipairs(job.glyphs) do
        if glyph.glyphKey == key then
          return glyph
        end
      end
      error("missing glyph")
    end
    local expected, actual = find(full), find(partial)
    assert(actual.advance == 0 and actual.offsetX == expected.offsetX)
    assert(not Metrics.isClipped(partial.profile, actual))
  end)

  test(
    "requested mapped control characters use real glyphs and missing characters fall back",
    function()
      local Loader = require("src.fonts.loader")
      local Metrics = require("src.fonts.metrics")
      local function find(job, key)
        for _, glyph in ipairs(job.glyphs) do
          if glyph.glyphKey == key then
            return glyph
          end
        end
      end
      local rook = Loader.bundled("rook", { pixelSize = 16, cellWidth = 16, cellHeight = 16 })
      local carriageReturn, unavailable = "\r", utf8.char(0x10ffff)
      assert(not find(rook, carriageReturn))
      local originalCount = #rook.glyphs
      local originalWidth, originalBaseline = rook.profile.cellWidth, rook.profile.baseline
      local existingMask = {}
      rook.masks[1], rook.position = existingMask, 1
      local missing = Loader.ensureCharacters(rook, { carriageReturn, unavailable })
      assert(#missing == 1 and missing[1] == unavailable)
      local cr = assert(find(rook, carriageReturn))
      assert(cr.glyphIndex == 1 and not cr.renderFallback and #cr.contours == 0)
      assert(find(rook, unavailable).renderFallback == "space")
      assert(#rook.glyphs == originalCount + 2)
      assert(rook.profile.cellWidth == originalWidth and rook.profile.baseline == originalBaseline)
      assert(rook.position == 1 and rook.masks[1] == existingMask)
      Loader.ensureCharacters(rook, { carriageReturn, unavailable })
      assert(#rook.glyphs == originalCount + 2)

      local unscii = Loader.bundled("unscii-8", { pixelSize = 16, cellWidth = 1, cellHeight = 1 })
      local key = utf8.char(0x80)
      assert(not find(unscii, key))
      local clippedBefore = unscii.profile.clippedGlyphs
      assert(#Loader.ensureCharacters(unscii, { key }) == 0)
      local glyph = assert(find(unscii, key))
      assert(not glyph.renderFallback and #glyph.contours > 0)
      assert(Metrics.isClipped(unscii.profile, glyph))
      assert(unscii.profile.clippedGlyphs == clippedBefore + 1)

      local bitmap = Loader.job(
        { kind = "bitmap", cellWidth = 8, cellHeight = 8, scale = 1, clippedGlyphs = 0 },
        {},
        function()
          return {}
        end
      )
      local bitmapMissing = Loader.ensureCharacters(bitmap, { "A" })
      assert(#bitmapMissing == 1 and bitmapMissing[1] == "A")
      assert(bitmap.glyphs[1].renderFallback == "space")
    end
  )
end
