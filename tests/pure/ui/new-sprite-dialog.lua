local DialogFake = require("tests.pure.helpers.dialog_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

local function withNewSpriteDialog(fn)
  Sandbox.withEnv({
    hostDefaults = true,
    app = { isUIAvailable = true },
    reload = { "src.ui.document_workflow" },
  }, function()
    local model = require("src.document.model")
    local created
    Sandbox.withPatch(model, "create", function(job, cols, rows)
      created = { width = job.profile.cellWidth * cols, height = job.profile.cellHeight * rows }
    end, function()
      local TimerCtor, timers = Host.fakeTimerFactory()
      local dialogs, selected = {}, { kind = "bundled", id = "atascii" }
      local fontChanged, measurements, renders = nil, 0, 0
      local library = {
        job = function(_, font, options)
          assert(font == selected)
          if font.id == "missing" then
            error("Missing font")
          end
          measurements = measurements + 1
          return {
            profile = { cellWidth = options.pixelSize, cellHeight = options.pixelSize * 2 },
            glyphs = {},
            finish = function(self)
              renders = renders + 1
              return self
            end,
          }
        end,
      }
      local changes = {}
      local controls = {
        addNumericInput = function(_, d, id, _, value, options)
          d.data[id], changes[id] = value, options.onchange
        end,
        addFontSizeInput = function(_, d, value, options)
          d.data.size, changes.size = value, options.onchange
        end,
        addBackgroundInput = function()
          return function()
            return "transparent"
          end
        end,
        clampInt = require("src.ui.controls").new().clampInt,
      }
      local workflow = require("src.ui.document_workflow").new({
        preferences = {},
        library = library,
        dialog = DialogFake.makeClass(dialogs),
        controls = controls,
        font = {
          libraryControl = function(_, _, _, _, _, onchange)
            fontChanged = onchange
            return {
              selected = function()
                return selected
              end,
            }
          end,
          defaultBrushes = function()
            return nil, nil
          end,
        },
        drawing = { setImportedStamps = function() end, prepareBoth = function() end },
        timer = TimerCtor,
        guard = function(callback)
          return callback
        end,
        positionPanel = function() end,
        openPanel = function() end,
      })
      fn({
        open = function()
          workflow:newDocument()
          return dialogs[#dialogs]
        end,
        timers = timers,
        changes = changes,
        setFont = function(font)
          selected = font
          fontChanged()
        end,
        measurements = function()
          return measurements
        end,
        renders = function()
          return renders
        end,
        created = function()
          return created
        end,
      })
    end)
  end)
end

return function(test)
  test("new sprite preview debounces font switches and reuses grid measurements", function()
    withNewSpriteDialog(function(ctx)
      local dialog = ctx.open()
      assert(not dialog.controls.createSprite.enabled and ctx.timers[#ctx.timers].isRunning)
      ctx.timers[#ctx.timers]:tick()
      assert(
        dialog.controls.createSprite.enabled and ctx.measurements() == 1 and ctx.renders() == 0
      )

      dialog.data.cols, dialog.data.rows = "3", "2"
      ctx.changes.cols()
      ctx.changes.rows()
      assert(ctx.measurements() == 1, "changing the grid must reuse font measurements")

      dialog.data.size = "16"
      ctx.changes.size()
      local oldTimer = ctx.timers[#ctx.timers]
      ctx.setFont({ kind = "bundled", id = "other" })
      assert(not oldTimer.isRunning and not dialog.controls.createSprite.enabled)
      ctx.timers[#ctx.timers]:tick()
      assert(ctx.measurements() == 2 and dialog.controls.createSprite.enabled)
    end)
  end)

  test("new sprite dialog disables creation for invalid dimensions and missing fonts", function()
    withNewSpriteDialog(function(ctx)
      local dialog = ctx.open()
      ctx.timers[#ctx.timers]:tick()
      assert(dialog.controls.createSprite.enabled)

      dialog.data.cols = ""
      ctx.changes.cols()
      assert(not dialog.controls.createSprite.enabled)

      dialog.data.cols, dialog.data.size = "1024", "128"
      ctx.changes.size()
      ctx.timers[#ctx.timers]:tick()
      assert(not dialog.controls.createSprite.enabled, "oversized canvas must not be created")

      ctx.setFont({ kind = "bundled", id = "missing" })
      ctx.timers[#ctx.timers]:tick()
      assert(not dialog.controls.createSprite.enabled, "unavailable font must not be created")
    end)
  end)

  test("new sprite dialog defers rendering until create and cancels timers on close", function()
    withNewSpriteDialog(function(ctx)
      local dialog = ctx.open()
      ctx.timers[#ctx.timers]:tick()
      assert(ctx.renders() == 0)

      dialog.data.cols, dialog.data.rows, dialog.data.size = "3", "2", "16"
      ctx.setFont({ kind = "bundled", id = "other" })
      ctx.timers[#ctx.timers]:tick()
      assert(ctx.renders() == 0)

      dialog:click("createSprite")
      local created = ctx.created()
      assert(created.width == 48 and created.height == 64 and ctx.renders() == 1)
      assert(not ctx.timers[#ctx.timers].isRunning)

      local second = ctx.open()
      local pending = ctx.timers[#ctx.timers]
      local count = ctx.measurements()
      second:close()
      assert(not pending.isRunning)
      pending:tick()
      assert(ctx.measurements() == count, "closed dialogs must not continue measuring")
    end)
  end)
end
