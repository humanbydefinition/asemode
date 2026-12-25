local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  test("recent history retains complete stamps and projects them in all four modes", function()
    Sandbox.withEnv({ hostDefaults = true }, function()
      local X, Y = app.pixelColor.TILE_XFLIP, app.pixelColor.TILE_YFLIP
      local Transforms = require("src.document.transforms")
      local RecentHistory = require("src.session.recent_history")
      for bits = 0, 7 do
        assert(Transforms.toBits(Transforms.fromBits(bits)) == bits)
      end

      assert(#RecentHistory.read({}) == 0)
      local legacyPrefs = { recent = { "B", "A", "B", "" } }
      assert(#RecentHistory.read(legacyPrefs) == 0)
      legacyPrefs.recentStampsJson = "{ invalid"
      assert(#RecentHistory.read(legacyPrefs) == 0)
      legacyPrefs.recentStampsJson = [[{"version":1,"entries":[
          {"g":"B","b":0},
          {"g":"C","b":1,"fg":"#ff0000ff","bg":"#000000ff"},
          "D",
          {"g":"E","b":0,"fg":"#00ff00ff"},
          {"g":"F","b":8,"fg":"#ff0000ff","bg":"#000000ff"},
          {"g":"G","fg":"#ff0000ff","bg":"#000000ff"},
          {"g":"H","b":false,"flags":0,"fg":"#ff0000ff","bg":"#000000ff"}
        ]}]]
      local upgraded = RecentHistory.read(legacyPrefs)
      assert(#upgraded == 1 and upgraded[1].glyph == "C" and upgraded[1].flags == X)
      assert(#RecentHistory.recordMany(legacyPrefs, {
        { glyph = "I", flags = 0.0, fg = "#ffffffff", bg = "#000000ff" },
        { glyph = "J", bits = false, flags = 0, fg = "#ffffffff", bg = "#000000ff" },
      }) == 1)
      RecentHistory.recordMany(
        legacyPrefs,
        { { glyph = "A", flags = 0, fg = "#ffffffff", bg = "#000000ff" } }
      )
      assert(
        #legacyPrefs.recent == 2 and legacyPrefs.recent[1] == "A" and legacyPrefs.recent[2] == "C"
      )
      assert(#RecentHistory.read(legacyPrefs) == 2)

      -- Recording drawn stamps keeps MRU order and deduplicates equivalent transparent colors.
      local prefs = {}
      local r180 = { glyph = "A", flags = X | Y, fg = "#ffffffff", bg = "#00000000" }
      local r0 = { glyph = "A", flags = 0, fg = "#ffffffff", bg = "#00000000" }
      local redA = { glyph = "A", flags = 0, fg = "#ff0000ff", bg = "#ffffff00" }
      local redADup = { glyph = "A", flags = 0, fg = "#ff0000ff", bg = "#00000000" }
      RecentHistory.recordMany(prefs, { r180, r0, redA, redADup })
      local raw = RecentHistory.read(prefs)
      assert(#raw == 3)

      -- Project across all 4 modes.
      local charOnly = RecentHistory.project(raw, { orientation = false, colors = false })
      assert(#charOnly == 1 and charOnly[1].glyph == "A" and charOnly[1].flags == nil)

      local orientOnly = RecentHistory.project(raw, { orientation = true, colors = false })
      assert(#orientOnly == 2 and orientOnly[1].flags == 0 and orientOnly[2].flags == (X | Y))
      assert(orientOnly[1].fg == nil and orientOnly[1].bg == nil)

      local colorOnly = RecentHistory.project(raw, { orientation = false, colors = true })
      assert(#colorOnly == 2 and colorOnly[1].fg == "#ff0000ff" and colorOnly[2].fg == "#ffffffff")
      assert(colorOnly[1].flags == nil)

      local full = RecentHistory.project(raw, { orientation = true, colors = true })
      assert(#full == 3)
      assert(full[1].fg == "#ff0000ff" and full[1].bg == "#00000000" and full[1].flags == 0)
      assert(full[2].fg == "#ffffffff" and full[2].flags == 0)
      assert(full[3].fg == "#ffffffff" and full[3].flags == (X | Y))

      -- Clear wipes both rich JSON and legacy array.
      RecentHistory.clear(prefs)
      assert(#RecentHistory.read(prefs) == 0 and #prefs.recent == 0)
    end)
  end)
end
