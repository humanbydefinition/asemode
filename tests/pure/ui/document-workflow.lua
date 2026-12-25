local DialogFake = require("tests.pure.helpers.dialog_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

local function withPatches(entries, fn)
  local function step(i)
    local entry = entries[i]
    if not entry then
      return fn()
    end
    return Sandbox.withPatch(entry[1], entry[2], entry[3], function()
      return step(i + 1)
    end)
  end
  return step(1)
end

return function(test)
  test("copy requires an active Asemode selection", function()
    local sprite, layer = { selection = { isEmpty = true } }, {}
    Sandbox.withEnv({
      hostDefaults = true,
      app = {
        sprite = sprite,
        layer = layer,
        isUIAvailable = true,
      },
      reload = { "src.ui.document_workflow" },
    }, function()
      local model = require("src.document.model")
      Sandbox.withPatch(model, "textLayer", function(s, l)
        return s == sprite and l == layer
      end, function()
        local document = require("src.ui.document_workflow").new({ drawing = {}, library = {} })
        assert(not document:canCopyCells())
        sprite.selection.isEmpty = false
        assert(document:canCopyCells())
        sprite.selection.isEmpty = true
        assert(not document:canCopyCells(), "empty selection enabled copy")
        sprite.selection.isEmpty = false
        app.layer = {}
        assert(not document:canCopyCells(), "ordinary layer enabled copy")
      end)
    end)
  end)

  test("cell paste confirms missing glyphs before changing the document", function()
    local sprite, layer, selection = {}, {}, {}
    sprite.selection = selection
    local confirm, applied, cancels = 2, 0, 0
    Sandbox.withEnv({
      hostDefaults = true,
      app = {
        isUIAvailable = true,
        frame = 1,
        command = {
          Cancel = function(params)
            assert(params and params.type == "noop")
            cancels = cancels + 1
          end,
        },
        alert = function()
          return confirm
        end,
        tip = function() end,
        refresh = function() end,
      },
      reload = { "src.ui.document_workflow" },
    }, function()
      local workflow = require("src.ui.document_workflow")
      local clipboard = require("src.document.clipboard")
      withPatches({
        {
          clipboard,
          "copy",
          function()
            return { cells = { {}, {} } }
          end,
        },
        {
          clipboard,
          "prepare",
          function(_, _, _, selected, copied)
            assert(selected == selection and #copied.cells == 2)
            return { missing = 2 }
          end,
        },
        {
          clipboard,
          "apply",
          function()
            applied = applied + 1
          end,
        },
      }, function()
        local drawing = {
          target = function()
            return sprite, layer
          end,
          ensureActive = function() end,
          flush = function() end,
          withSuppression = function(_, fn)
            fn()
          end,
        }
        local document =
          workflow.new({ drawing = drawing, library = {}, invalidate = function() end })
        document:copyCells()
        document:pasteCells()
        assert(applied == 0, "cancel changed the document")
        confirm = 1
        document:pasteCells()
        assert(applied == 1, "confirmed paste was not applied")
        assert(cancels == 3, "copy and paste should commit any floating selection move")
      end)
    end)
  end)

  test("DocumentWorkflow.regrid opens Grid dialog with Cell Size and Grid Size tabs", function()
    local opened = {}
    local resized = nil
    local sprite = Host.fakeSprite({ width = 80, height = 64, frames = 1 })
    local layer = sprite:newLayer()
    layer.isTilemap = true
    layer.name = "Text 1"
    local TimerCtor = Host.fakeTimerFactory()

    Sandbox.withEnv({
      hostDefaults = true,
      app = {
        isUIAvailable = true,
        sprite = sprite,
        layer = layer,
        frame = sprite.frames[1],
      },
      modules = {
        ["src.document.model"] = {
          supported = function()
            return true
          end,
          geometry = function()
            return { cellWidth = 8, cellHeight = 8, originX = 0, originY = 0 }
          end,
          coverage = function()
            return { firstCol = 0, firstRow = 0, columns = 10, rows = 8 }
          end,
        },
        ["src.document.edit"] = {
          previewRegrid = function(_, w, h)
            return {
              mixed = false,
              width = 10 * w,
              height = 8 * h,
              clipped = 0,
              hidden = 0,
              coverage = { columns = 10, rows = 8 },
            }
          end,
          previewGridSize = function(_, c, r)
            return {
              width = c * 8,
              height = r * 8,
              columns = c,
              rows = r,
              hidesRight = false,
              hidesBottom = false,
              expandsRight = c > 10,
              expandsBottom = r > 8,
            }
          end,
          resizeGrid = function(_, c, r)
            resized = { cols = c, rows = r }
            return c, r
          end,
          prepareRegrid = function()
            return {}
          end,
        },
        ["src.document.profile"] = {
          invalidate = function() end,
        },
        ["src.document.clipboard"] = {},
      },
      reload = { "src.ui.controls", "src.ui.document_workflow" },
    }, function()
      local Controls = require("src.ui.controls")
      local DocumentWorkflow = require("src.ui.document_workflow")
      local wf = DocumentWorkflow.new({
        preferences = {},
        library = {},
        drawing = {
          withSuppression = function(_, fn)
            return fn()
          end,
          invalidateStamps = function() end,
        },
        controls = Controls.new(),
        font = {},
        portable = {},
        dialog = DialogFake.makeClass(opened),
        focusDialog = function()
          return false
        end,
        timer = TimerCtor,
        guard = function(fn)
          return fn
        end,
        invalidate = function() end,
        openPanel = function() end,
        positionPanel = function() end,
      })
      wf:regrid()
      assert(#opened == 1)
      assert(opened[1].controls.grid and opened[1].controls.cell)
      assert(opened[1].controls.width and opened[1].controls.height)
      assert(opened[1].controls.columns and opened[1].controls.rows)

      -- Trigger Grid Size confirmation dialog and confirm resize
      opened[1].data.columns = "12"
      opened[1].data.rows = "10"
      opened[1]:click("resizeGrid")
      assert(#opened == 2)
      opened[2]:click("Apply canvas size")
      assert(resized and resized.cols == 12 and resized.rows == 10)
    end)
  end)
end
