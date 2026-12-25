local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  test("panel geometry preserves natural minimum height at left sidebar and onscreen", function()
    Sandbox.withEnv({
      hostDefaults = true,
      app = {
        uiScale = 2,
        window = { width = 1280, height = 800 },
      },
    }, function()
      local PanelGeometry = require("src.ui.panel_geometry")
      -- availableHeight = 800 - 104 - 16 = 680; 65% cap = 442.
      -- Natural minHeight = 560 must not be shrunk down to 442.
      local positioned = PanelGeometry.atLeftSidebar(Rectangle(0, 0, 440, 560), 560)
      assert(positioned.x == 220 and positioned.y == 104)
      assert(positioned.width == 440 and positioned.height == 560)

      -- Excess height above minHeight still respects the 65% cap when minHeight fits below it.
      local capped = PanelGeometry.atLeftSidebar(Rectangle(0, 0, 440, 620), 400)
      assert(capped.height == 442)

      -- fitMinimum expands undersized bounds to sizeHint and keeps them onscreen.
      local fitted =
        PanelGeometry.fitMinimum(Rectangle(1100, 700, 300, 400), { width = 440, height = 560 })
      assert(fitted.width == 440 and fitted.height == 560)
      assert(fitted.x == 1280 - 440 and fitted.y == 800 - 560)
    end)
  end)
end
