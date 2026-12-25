local DialogFake = require("tests.pure.helpers.dialog_fake")
local GcFake = require("tests.pure.helpers.gc_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  local function withController(appOverrides, fn)
    Sandbox.withEnv({
      hostDefaults = true,
      app = appOverrides,
    }, function()
      local Controller = require("src.ui.controller")
      local controller = Controller.new({ preferences = {} })
      fn(controller)
    end)
  end

  test("guarded errors still reach the console and alert", function()
    local logged, alert = nil, nil
    withController({
      isUIAvailable = true,
      alert = function(details)
        alert = details
      end,
    }, function(controller)
      Sandbox.withPatch(_G, "print", function(message)
        logged = message
      end, function()
        controller:guard(function()
          error("example failure")
        end)()
      end)
    end)
    assert(logged and logged:find("[Asemode error]", 1, true))
    assert(logged:find("example failure", 1, true))
    assert(alert)
    assert(table.concat(alert.text, " "):find("example failure", 1, true))
  end)

  test("a timer failure cannot open nested error alerts", function()
    local alerts, callback = 0, nil
    withController({
      isUIAvailable = true,
      alert = function()
        alerts = alerts + 1
        if alerts < 5 then
          callback()
        end
      end,
    }, function(controller)
      Sandbox.withPatch(_G, "print", function() end, function()
        callback = controller:guard(function()
          error("document is locked")
        end)
        callback()
      end)
    end)
    assert(alerts == 1, "timer errors opened nested alerts: " .. alerts)
  end)

  test("background failures are logged once and never open an alert", function()
    local logs, alerts, failing = 0, 0, true
    withController({
      isUIAvailable = true,
      alert = function()
        alerts = alerts + 1
      end,
    }, function(controller)
      Sandbox.withPatch(_G, "print", function()
        logs = logs + 1
      end, function()
        local callback = controller:backgroundGuard(function()
          if failing then
            error("document is locked")
          end
        end)
        callback()
        callback()
        failing = false
        callback()
        failing = true
        callback()
      end)
    end)
    assert(logs == 2 and alerts == 0)
  end)

  test(
    "Controller open, refresh header with cel override, and close cleans timers/listeners",
    function()
      local appEvents = Host.events()
      local opened = {}
      local TimerCtor, timers = Host.fakeTimerFactory()
      local sprite = Host.fakeSprite({ id = 1, frames = 1 })
      local layer = sprite:newLayer()
      layer.name = "Layer 1"
      layer.isTilemap = true
      local isOverride = false

      Sandbox.withEnv({
        hostDefaults = true,
        app = {
          isUIAvailable = true,
          uiScale = 1,
          window = { width = 1280, height = 800 },
          sprite = sprite,
          sprites = { sprite },
          layer = layer,
          frame = sprite.frames[1],
          events = appEvents,
          theme = {
            color = GcFake.themeColors("dark"),
            dimension = { mini_scrollbar_size = 8 },
          },
        },
        globals = {
          Dialog = DialogFake.makeClass(opened),
          Timer = TimerCtor,
        },
        modules = {
          ["src.document.model"] = {
            schemaVersion = 2,
            textLayer = function(s, l)
              return s == sprite and l == layer
            end,
            markedLayer = function(s, l)
              return s == sprite and l == layer
            end,
            celProfileId = function()
              return isOverride and "p2" or "p1", isOverride, nil
            end,
            geometry = function()
              return { cellWidth = 8, cellHeight = 8, originX = 0, originY = 0 }
            end,
            editable = function()
              return isOverride and "p2" or "p1"
            end,
            meta = function()
              return { schemaVersion = 2, fontProfileId = "p1" }
            end,
            hasMarkedLayers = function()
              return true
            end,
            layers = function()
              return { layer }
            end,
          },
          ["src.document.profile"] = {
            invalidate = function() end,
            index = function(_, id)
              return {
                id = id,
                profile = {
                  name = id == "p2" and "BESCII" or "ATASCII",
                  cellWidth = 8,
                  cellHeight = 8,
                },
                order = { "A" },
                supportedOrder = { "A" },
                missingOrder = {},
                glyphs = { A = { meta = { glyphKey = "A" } } },
              }
            end,
          },
          ["src.session.drawing"] = {
            new = function()
              return {
                active = function()
                  return sprite, layer, sprite.frames[1], isOverride and "p2" or "p1"
                end,
                snapshot = function()
                  return { glyph = "A", fg = "#ffffffff", bg = "#000000ff", flags = 0, bgFlags = 0 }
                end,
                canRunAction = function()
                  return true
                end,
                panelOpened = function() end,
                panelClosed = function() end,
                tick = function() end,
                start = function() end,
                close = function() end,
              }
            end,
          },
        },
        reload = { "src.ui.document_workflow", "src.ui.controller" },
      }, function()
        local Controller = require("src.ui.controller")
        local controller = Controller.new({ preferences = {} })
        controller:open()
        assert(controller.panel ~= nil)
        assert(controller.documentLayerName == "Layer 1")
        assert(controller.documentFontName and controller.documentFontName:find("ATASCII", 1, true))

        isOverride = true
        controller:refresh()
        assert(controller.documentFontName and controller.documentFontName:find("BESCII", 1, true))

        controller:close()
        assert(controller.panel == nil)
        assert(appEvents.count() == 0)
        for _, t in ipairs(timers) do
          assert(not t.isRunning, "Expected all controller timers to stop on close")
        end
      end)
    end
  )
end
