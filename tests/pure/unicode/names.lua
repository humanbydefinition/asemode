local Sandbox = require("tests.pure.helpers.sandbox")

return function(test, _T)
  test("Unicode names load on demand and handle unpopulated planes gracefully", function()
    local oldLoadfile = loadfile
    local loaded = {}
    Sandbox.withEnv({ reload = { "src.unicode.names" } }, function()
      Sandbox.withPatch(io, "open", function()
        error("Unicode name lookups must not call io.open", 2)
      end, function()
        Sandbox.withPatch(_G, "loadfile", function(path, mode)
          local plane = type(path) == "string" and path:match("plane_(%x+)%.lua$")
          if plane then
            loaded[plane] = (loaded[plane] or 0) + 1
          end
          return oldLoadfile(path, mode)
        end, function()
          local UnicodeNames = require("src.unicode.names")
          -- Plane 0 (BMP): populated plane loaded once on demand
          assert(UnicodeNames.name(0x0041) == "LATIN CAPITAL LETTER A")
          assert(UnicodeNames.name(0x0042) == "LATIN CAPITAL LETTER B" and loaded["00"] == 1)
          -- Plane 1 (SMP): populated plane loaded once on demand
          assert(UnicodeNames.name(0x1f600) == "GRINNING FACE" and loaded["01"] == 1)
          -- Plane 4: unpopulated plane skips disk load and returns reserved range label
          assert(UnicodeNames.name(0x40000) == "<reserved-40000>" and loaded["04"] == nil)
          -- Plane 15: private use area skips disk load and falls back to range label
          assert(UnicodeNames.name(0xf0000) == "<private-use-F0000>")
          assert(UnicodeNames.name(0xf0001) == "<private-use-F0001>" and loaded["0f"] == nil)
          -- Out-of-range codepoints
          assert(UnicodeNames.name(-1) == nil)
          assert(UnicodeNames.name(0x110000) == nil)
          -- Searching / matching
          assert(UnicodeNames.matches(0x0041, "capital"))
          assert(not UnicodeNames.matches(0x0041, "xyz123"))
        end)
      end)
    end)
  end)
end
