local DialogFake = require("tests.pure.helpers.dialog_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

local function findResetButton(dialog)
  if dialog.buttonsById.resetDefaults then
    return dialog.buttonsById.resetDefaults
  end
  for _, button in ipairs(dialog.buttons) do
    if button.text and button.text:lower():find("reset", 1, true) then
      return button
    end
  end
  error("reset defaults button not found")
end

return function(test, _T)
  test("settings panel suppresses range errors and auto-corrects minimums and on close", function()
    local TimerCtor, timers = Host.fakeTimerFactory()
    Sandbox.withEnv({
      hostDefaults = true,
      globals = {
        Timer = TimerCtor,
      },
    }, function()
      local Controller = require("src.ui.controller")
      local prefs = {}
      local controller = Controller.new({ preferences = prefs })
      local registeredClose
      local d = DialogFake.new("Asemode Settings")
      d.data = {
        defaultColumns = 40,
        defaultRows = 25,
        defaultFont = "ATASCII",
        size = 8,
        defaultBackgroundColor = { red = 255, green = 255, blue = 255, alpha = 0 },
      }
      local baseModify = d.modify
      function d:modify(arg)
        baseModify(self, arg)
        if type(arg) == "table" and arg.id and arg.text and self.data[arg.id] ~= nil then
          self.data[arg.id] = tonumber(arg.text) or arg.text
        end
        return self
      end
      local confirmDialogs = {}
      controller.dialog = function(_, title, options)
        if title == "Asemode Settings" then
          registeredClose = options and options.onclose
          return d
        end
        local sub = DialogFake.new(title, options)
        sub.data.dontAskAgain = false
        confirmDialogs[#confirmDialogs + 1] = sub
        return sub
      end

      controller:settings()
      assert(d.controls.glyphGridSize == nil and d.controls.stampClickTarget == nil)
      assert(
        d.controls.recentOrientation ~= nil
          and d.controls.recentColors ~= nil
          and d.controls.usedOrientation ~= nil
          and d.controls.usedColors ~= nil
          and d.controls.clearRecent ~= nil
      )
      assert(
        d.controls.recentOrientation.selected == false
          and d.controls.recentColors.selected == false
          and d.controls.usedOrientation.selected == true
          and d.controls.usedColors.selected == false
      )

      -- Toggling glyph view checkboxes persists via controller and updates settings immediately.
      d.data.recentOrientation = true
      d:click("recentOrientation")
      d.data.usedColors = true
      d:click("usedColors")
      assert(prefs.glyphViews.recentOrientation == true and prefs.glyphViews.usedColors == true)

      -- Clear recent history opens a confirmation dialog without closing Settings.
      local Settings = require("src.session.settings")
      local RecentHistory = require("src.session.recent_history")
      RecentHistory.recordMany(
        prefs,
        { { glyph = "A", flags = 0, fg = "#ffffffff", bg = "#000000ff" } }
      )
      assert(#RecentHistory.read(prefs) == 1)
      d:click("clearRecent")
      assert(#confirmDialogs == 1)
      assert(not d.closed and #RecentHistory.read(prefs) == 1)

      -- Checking "Don't ask again" and clicking Cancel preserves history AND keeps prompt enabled.
      confirmDialogs[1].data.dontAskAgain = true
      confirmDialogs[1]:click("cancelClear")
      assert(confirmDialogs[1].closed and not d.closed)
      assert(
        #RecentHistory.read(prefs) == 1
          and Settings.readGlyphViews(prefs).confirmClearRecent == true
      )

      -- Confirming Clear with "Don't ask again" clears history, saves preference, and keeps Settings open.
      d:click("clearRecent")
      assert(#confirmDialogs == 2)
      confirmDialogs[2].data.dontAskAgain = true
      confirmDialogs[2]:click("confirmClear")
      assert(confirmDialogs[2].closed and not d.closed)
      assert(#RecentHistory.read(prefs) == 0)
      assert(
        prefs.glyphViews.recentOrientation == true
          and prefs.glyphViews.usedColors == true
          and prefs.glyphViews.confirmClearRecent == false
      )

      -- Subsequent Clear recent history clicks skip the confirmation dialog while Don't ask again is active.
      RecentHistory.recordMany(
        prefs,
        { { glyph = "B", flags = 0, fg = "#ffffffff", bg = "#000000ff" } }
      )
      d:click("clearRecent")
      assert(#confirmDialogs == 2 and #RecentHistory.read(prefs) == 0 and not d.closed)

      -- Reset defaults restores both checkboxes and confirmClearRecent while preserving recent history.
      RecentHistory.recordMany(
        prefs,
        { { glyph = "C", flags = 0, fg = "#ffffffff", bg = "#000000ff" } }
      )
      findResetButton(d).onclick({})
      assert(
        prefs.glyphViews.recentOrientation == false
          and prefs.glyphViews.usedOrientation == true
          and prefs.glyphViews.confirmClearRecent == true
      )
      assert(#RecentHistory.read(prefs) == 1)
      -- Clearing again now opens the confirmation dialog once more.
      d:click("clearRecent")
      assert(#confirmDialogs == 3 and not d.closed)
      confirmDialogs[3]:click("cancelClear")

      -- Typing 400000 into defaultColumns auto-clamps without error to 1024
      d.data.defaultColumns = "400000"
      d:trigger("defaultColumns", "onchange")
      assert(d.data.defaultColumns == 1024)
      assert(d.modified.defaultColumns and d.modified.defaultColumns.text == "1024")
      assert(not d.modified.settingsError or d.modified.settingsError.visible == false)
      assert(prefs.newSpriteDefaults.columns == 1024)

      -- Typing 5000 into size auto-clamps without error to 128
      d.data.size = "5000"
      d:trigger("size", "onchange")
      assert(d.data.size == 128)
      assert(d.modified.size and d.modified.size.text == "128")
      assert(not d.modified.settingsError or d.modified.settingsError.visible == false)
      assert(prefs.newSpriteDefaults.size == 128)

      -- Typing 0 into defaultColumns immediately resets to 1
      d.data.defaultColumns = 0
      d:trigger("defaultColumns", "onchange")
      assert(d.data.defaultColumns == 1)
      assert(d.modified.defaultColumns and d.modified.defaultColumns.text == "1")
      assert(not d.modified.settingsError or d.modified.settingsError.visible == false)
      assert(prefs.newSpriteDefaults.columns == 1)

      -- Typing 0 into size (min = 8) schedules debounced auto-correction to 8
      d.data.size = 0
      d:trigger("size", "onchange")
      local activeTimer = timers[#timers]
      assert(activeTimer ~= nil and activeTimer.isRunning)
      activeTimer:tick()
      assert(d.data.size == 8)
      assert(d.modified.size and d.modified.size.text == "8")
      assert(prefs.newSpriteDefaults.size == 8)

      -- Closing the dialog also guarantees valid bounds
      d.data.size = 2
      registeredClose()
      assert(prefs.newSpriteDefaults.size == 8)
    end)
  end)
end
