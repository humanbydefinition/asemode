local DialogFake = require("tests.pure.helpers.dialog_fake")
local GcFake = require("tests.pure.helpers.gc_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  test("open dialogs repaint on theme changes and stop watching after close", function()
    local colors = GcFake.themeColors("dark")
    local TimerCtor, timers = Host.fakeTimerFactory()
    Sandbox.withEnv({
      hostDefaults = true,
      app = {
        isUIAvailable = true,
        theme = { color = colors },
      },
      globals = {
        Timer = TimerCtor,
        Dialog = DialogFake.makeClass(),
      },
    }, function()
      local manager = require("src.ui.dialog_manager").new()
      local first, second = manager:open("First"), manager:open("Second")
      local timer = timers[1]
      timer:tick()
      assert(first.repaintCount == 0 and second.repaintCount == 0)
      colors.selected.red = 4
      timer:tick()
      assert(first.repaintCount == 1 and second.repaintCount == 1)
      first:close()
      colors.text.red = 5
      timer:tick()
      assert(first.repaintCount == 1 and second.repaintCount == 2 and not timer.stopped)
      second:close()
      assert(timer.stopped)
    end)
  end)

  test("singleton dialogs refocus when already open and release key on close", function()
    local shows, dialogs = 0, {}
    local TimerCtor = Host.fakeTimerFactory()
    local baseDialog = DialogFake.makeClass(dialogs)
    Sandbox.withEnv({
      hostDefaults = true,
      app = { isUIAvailable = false },
      globals = {
        Dialog = function(titleOrOpts, opts)
          local d = baseDialog(titleOrOpts, opts)
          local baseShow = d.show
          function d:show(showOpts)
            shows = shows + 1
            return baseShow(self, showOpts)
          end
          return d
        end,
        Timer = TimerCtor,
      },
    }, function()
      local manager = require("src.ui.dialog_manager").new()
      assert(manager:focus("test") == false)
      local first = manager:open("Test Dialog", { singleton = "test" })
      assert(manager:focus("test") == true)
      assert(shows == 1)
      assert(#dialogs == 1)
      first:close()
      assert(manager:focus("test") == false)
    end)
  end)
end
