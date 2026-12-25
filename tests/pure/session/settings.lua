return function(test, T)
  test("new sprite defaults validate and resolve stable font identity", function()
    local Settings = require("src.session.settings")
    local prefs = {}
    local has_user = true
    local library = {
      catalog = function()
        local fonts = { { id = "atascii", kind = "bundled", label = "ATASCII" } }
        if has_user then
          fonts[#fonts + 1] = { id = "user-abc", kind = "user", label = "Renamed" }
        end
        return fonts
      end,
    }
    local defaults = Settings.read(prefs, library)
    assert(
      defaults.columns == 40
        and defaults.rows == 25
        and defaults.size == 8
        and defaults.backgroundColor == "#ffffff00"
    )
    assert(Settings.update(prefs, library, "columns", 100))
    assert(Settings.update(prefs, library, "rows", 30))
    assert(Settings.update(prefs, library, "size", 12))
    assert(Settings.update(prefs, library, "font", { id = "user-abc", kind = "user" }))
    assert(Settings.update(prefs, library, "backgroundColor", "#11223344"))
    local saved, missing = Settings.read(prefs, library)
    assert(
      saved.columns == 100
        and saved.rows == 30
        and saved.size == 12
        and saved.fontId == "user-abc"
        and saved.backgroundColor == "#11223344"
        and not missing
    )
    assert(Settings.update(prefs, library, "backgroundColor", "#AABBCCDD"))
    assert(Settings.read(prefs, library).backgroundColor == "#aabbccdd")
    assert(not Settings.update(prefs, library, "backgroundColor", "invalid"))
    assert(Settings.read(prefs, library).backgroundColor == "#aabbccdd")
    assert(not Settings.update(prefs, library, "columns", 0))
    assert(not Settings.update(prefs, library, "backgroundColor", "not-a-color"))
    assert(prefs.newSpriteDefaults.columns == 100)
    has_user = false
    saved, missing = Settings.read(prefs, library)
    assert(missing and saved.fontId == "atascii" and saved.columns == 100)
    local ok = Settings.update(prefs, library, "rows", 31)
    assert(ok and prefs.newSpriteDefaults.fontId == "user-abc")
    has_user = true
    local recovered, stillMissing = Settings.read(prefs, library)
    assert(not stillMissing and recovered.fontId == "user-abc" and recovered.rows == 31)
    ok = Settings.update(prefs, library, "columns", 1024)
    assert(ok)
    ok = Settings.update(prefs, library, "rows", 1024)
    assert(ok)
    ok = Settings.update(prefs, library, "columns", 1025)
    assert(not ok and prefs.newSpriteDefaults.columns == 1024)
    ok = Settings.update(prefs, library, "size", 128)
    assert(ok)
    ok = Settings.update(prefs, library, "size", 129)
    assert(not ok and prefs.newSpriteDefaults.size == 128)
    prefs.newSpriteDefaults.columns, prefs.newSpriteDefaults.rows = 1025, 1025
    local repaired = Settings.read(prefs, library)
    assert(repaired.columns == 40 and repaired.rows == 25)
    T.throws(function()
      Settings.update(prefs, library, "unknown", 1)
    end)
    Settings.reset(prefs)
    assert(
      prefs.newSpriteDefaults.fontId == "atascii"
        and prefs.newSpriteDefaults.backgroundColor == "#ffffff00"
    )
    prefs.newSpriteDefaults.columns = 0 / 0
    prefs.newSpriteDefaults.backgroundColor = "bad"
    local fallback = Settings.read(prefs, library)
    assert(fallback.columns == 40 and fallback.backgroundColor == "#ffffff00")

    -- Color normalization treats any alpha==00 color as equivalent transparent.
    local Util = require("src.core.util")
    assert(Util.normalizeColorKey("#FFFFFF00") == "#00000000")
    assert(Util.normalizeColorKey("#00000000") == "#00000000")
    assert(Util.normalizeColorKey("#AABBCCFF") == "#aabbccff")
    assert(Util.normalizeColorKey("bad") == nil)
    assert(Util.colorsEqual("#ffffff00", "#00000000"))
    assert(Util.colorsEqual("#FF00AAFF", "#ff00aaff"))
    assert(not Util.colorsEqual("#ff00aaff", "#ff00aafe"))

    -- Glyph view awareness settings default, validate, persist, and reset independently.
    local viewPrefs = {}
    local viewDefaults = Settings.readGlyphViews(viewPrefs)
    assert(
      viewDefaults.recentOrientation == false
        and viewDefaults.recentColors == false
        and viewDefaults.usedOrientation == true
        and viewDefaults.usedColors == false
        and viewDefaults.confirmClearRecent == true
    )
    assert(Settings.updateGlyphView(viewPrefs, "recentOrientation", true))
    assert(Settings.updateGlyphView(viewPrefs, "recentColors", true))
    assert(Settings.updateGlyphView(viewPrefs, "usedOrientation", false))
    assert(Settings.updateGlyphView(viewPrefs, "usedColors", true))
    assert(Settings.updateGlyphView(viewPrefs, "confirmClearRecent", false))
    local updatedViews = Settings.readGlyphViews(viewPrefs)
    assert(
      updatedViews.recentOrientation == true
        and updatedViews.recentColors == true
        and updatedViews.usedOrientation == false
        and updatedViews.usedColors == true
        and updatedViews.confirmClearRecent == false
    )
    assert(not Settings.updateGlyphView(viewPrefs, "recentColors", "yes"))
    T.throws(function()
      Settings.updateGlyphView(viewPrefs, "unknownView", true)
    end)
    viewPrefs.glyphViews.usedColors = "corrupt"
    assert(Settings.readGlyphViews(viewPrefs).usedColors == false)
    Settings.resetGlyphViews(viewPrefs)
    local resetViews = Settings.readGlyphViews(viewPrefs)
    assert(
      resetViews.recentOrientation == false
        and resetViews.recentColors == false
        and resetViews.usedOrientation == true
        and resetViews.usedColors == false
        and resetViews.confirmClearRecent == true
    )
  end)
end
