local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  test(
    "stroke detection only returns brush tiles that changed at their canvas coordinates",
    function()
      Sandbox.withEnv({
        hostDefaults = true,
        reload = { "src.session.canvas_stamps" },
      }, function()
        local CanvasStamps = require("src.session.canvas_stamps")
        local Model = require("src.document.model")
        Sandbox.withPatch(Model, "geometry", function()
          return { cellWidth = 8, cellHeight = 16 }
        end, function()
          local primary, secondary, unrelated = 1, 0x80000002, 3
          local function snapshot(x, y, width, ...)
            local values = { ... }
            return {
              x = x,
              y = y,
              width = width,
              height = #values // width,
              stride = width * 4,
              bytes = string.pack(("=I4"):rep(#values), table.unpack(values)),
            }
          end

          local before = snapshot(8, 16, 2, primary, unrelated)
          local after = snapshot(0, 0, 3, 0, secondary, 0, 0, primary, unrelated)
          local tiles = CanvasStamps.changedTiles({}, before, after, primary, secondary)
          assert(#tiles == 1 and tiles[1] == secondary)

          local replaced = snapshot(8, 16, 2, secondary, secondary)
          tiles = CanvasStamps.changedTiles({}, before, replaced, primary, secondary)
          assert(#tiles == 1 and tiles[1] == secondary)
          assert(#CanvasStamps.changedTiles({}, before, before, primary, secondary) == 0)
          assert(#CanvasStamps.changedTiles({}, before, nil, primary, secondary) == 0)
          assert(
            #CanvasStamps.changedTiles({}, before, snapshot(8, 16, 2, 0, unrelated), 0, secondary)
              == 0
          )

          local firstStroke = snapshot(8, 16, 2, primary, primary)
          tiles = CanvasStamps.changedTiles({}, nil, firstStroke, primary, primary)
          assert(#tiles == 1 and tiles[1] == primary)
        end)
      end)
    end
  )
end
