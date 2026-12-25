-- Characterization tests for DocumentWorkflow.regrid and Controller panel lifecycle.
local Mock = require("tests.pure.helpers.mock")

return function(test)
  local function makeFakeDialogClass(opened)
    return function(title, opts)
      local d = {
        title = title,
        opts = opts,
        data = {},
        controls = {},
        modified = {},
        bounds = { x = 10, y = 10, width = 300, height = 360 },
        sizeHint = { width = 300, height = 360 },
        closed = false,
        repaints = 0,
      }
      local function add(kind, spec)
        if spec then
          if spec.id then
            d.controls[spec.id] = spec
            if spec.text ~= nil then
              d.data[spec.id] = spec.text
            elseif spec.option ~= nil then
              d.data[spec.id] = spec.option
            elseif spec.selected ~= nil then
              d.data[spec.id] = spec.selected
            elseif spec.color ~= nil then
              d.data[spec.id] = spec.color
            end
          end
          if kind == "button" and spec.text then
            d.buttons = d.buttons or {}
            d.buttons[spec.text] = spec
          end
        end
        d._last = { kind = kind, spec = spec }
        return d
      end
      for _, kind in ipairs({
        "label",
        "entry",
        "number",
        "combobox",
        "button",
        "check",
        "canvas",
        "tab",
        "endtabs",
        "separator",
        "color",
        "file",
      }) do
        d[kind] = function(_, spec)
          return add(kind, spec)
        end
      end
      function d:newrow()
        return self
      end
      function d:samerow()
        return self
      end
      function d:modify(spec)
        if spec.id then
          self.modified[spec.id] = spec
          if spec.text ~= nil then
            self.data[spec.id] = spec.text
          end
          if spec.option ~= nil then
            self.data[spec.id] = spec.option
          end
        end
        return self
      end
      function d:show()
        return self
      end
      function d:repaint()
        self.repaints = self.repaints + 1
      end
      function d:close()
        if not self.closed then
          self.closed = true
          if opts and opts.onclose then
            opts.onclose()
          end
        end
      end
      opened[#opened + 1] = d
      return d
    end
  end

  test("DocumentWorkflow.regrid opens Grid dialog with Cell Size and Grid Size tabs", function()
    local oldApp, oldRectangle = app, Rectangle
    local opened = {}
    local resized = nil
    local sprite =
      { isValid = true, width = 80, height = 64, layers = {}, frames = { { frameNumber = 1 } } }
    app = {
      isUIAvailable = true,
      sprite = sprite,
      layer = { isTilemap = true, sprite = sprite, name = "Text 1" },
      frame = sprite.frames[1],
      pixelColor = Mock.pixelColor(),
    }
    Rectangle = function(x, y, w, h)
      return { x = x, y = y, width = w, height = h }
    end
    local ok, err = xpcall(function()
      Mock.withModules({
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
      }, { "src.ui.controls", "src.ui.document_workflow" }, function()
        local Controls = require("src.ui.controls")
        local DocumentWorkflow = require("src.ui.document_workflow")
        local makeDialog = makeFakeDialogClass(opened)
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
          dialog = makeDialog,
          focusDialog = function()
            return false
          end,
          timer = function(o)
            return { start = function() end, stop = function() end, ontick = o.ontick }
          end,
          guard = function(fn)
            return fn
          end,
          invalidate = function() end,
          openPanel = function() end,
          positionPanel = function() end,
        })
        wf:regrid()
        assert(#opened == 1 and opened[1].title == "Grid")
        assert(opened[1].controls.grid and opened[1].controls.cell)
        assert(opened[1].controls.width and opened[1].controls.height)
        assert(opened[1].controls.columns and opened[1].controls.rows)

        -- Trigger Grid Size confirmation dialog and confirm resize
        opened[1].data.columns = "12"
        opened[1].data.rows = "10"
        opened[1].controls.resizeGrid.onclick()
        assert(#opened == 2 and opened[2].title == "Confirm canvas size")
        opened[2].buttons["Apply canvas size"].onclick()
        assert(resized and resized.cols == 12 and resized.rows == 10)
      end)
    end, debug.traceback)
    app, Rectangle = oldApp, oldRectangle
    if not ok then
      error(err, 0)
    end
  end)

  test(
    "Controller open, refresh header with cel override, and close cleans timers/listeners",
    function()
      local oldApp, oldDialog, oldTimer, oldRectangle, oldColor, oldMouseButton =
        app, Dialog, Timer, Rectangle, Color, MouseButton
      local appEvents = Mock.events()
      local opened = {}
      local timers = {}
      local sprite = {
        isValid = true,
        id = 1,
        events = Mock.events(),
        layers = {},
        frames = { { frameNumber = 1 } },
      }
      local layer = { name = "Layer 1", isTilemap = true, sprite = sprite }
      local isOverride = false

      MouseButton = { LEFT = 1, RIGHT = 2 }
      Rectangle = function(x, y, w, h)
        return { x = x, y = y, width = w, height = h }
      end
      Color = function(r, g, b, a)
        return { red = r, green = g, blue = b, alpha = a or 255 }
      end
      Timer = function(opts)
        local t = { running = false, ontick = opts.ontick }
        function t:start()
          self.running = true
        end
        function t:stop()
          self.running = false
        end
        timers[#timers + 1] = t
        return t
      end
      local makeDialog = makeFakeDialogClass(opened)
      Dialog = function(opts)
        return makeDialog(opts.title, opts)
      end
      app = {
        isUIAvailable = true,
        uiScale = 1,
        window = { width = 1280, height = 800 },
        sprite = sprite,
        sprites = { sprite },
        layer = layer,
        frame = sprite.frames[1],
        events = appEvents,
        pixelColor = Mock.pixelColor(),
        theme = {
          color = setmetatable({
            window_face = Color(200, 200, 200, 255),
            text = Color(0, 0, 0, 255),
            face = Color(220, 220, 220, 255),
          }, {
            __index = function()
              return Color(128, 128, 128, 255)
            end,
          }),
          dimension = { mini_scrollbar_size = 8 },
        },
      }

      local ok, err = xpcall(function()
        Mock.withModules({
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
        }, { "src.ui.document_workflow", "src.ui.controller" }, function()
          local Controller = require("src.ui.controller")
          local controller = Controller.new({ preferences = {} })
          controller:open()
          assert(controller.panel ~= nil)
          assert(controller.documentLayerName == "Layer 1")
          assert(controller.documentFontName == "ATASCII · 8×8 cells")

          isOverride = true
          controller:refresh()
          assert(controller.documentFontName == "BESCII (cel) · 8×8 cells")

          controller:close()
          assert(controller.panel == nil)
          assert(appEvents.count() == 0)
          for _, t in ipairs(timers) do
            assert(not t.running, "Expected all controller timers to stop on close")
          end
        end)
      end, debug.traceback)

      app, Dialog, Timer, Rectangle, Color, MouseButton =
        oldApp, oldDialog, oldTimer, oldRectangle, oldColor, oldMouseButton
      if not ok then
        error(err, 0)
      end
    end
  )
end
