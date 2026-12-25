-- Characterization tests for Drawing session lifecycle:
-- listener teardown, flushDeferred, ColorSync debounce, and HostContext mode restore.
local Mock = require("tests.pure.helpers.mock")

return function(test)
  test("Drawing start/close detaches all app and sprite listeners without leaks", function()
    local oldApp, oldTimer, oldColor, oldTilemapMode, oldTilesetMode, oldMouseButton =
      app, Timer, Color, TilemapMode, TilesetMode, MouseButton
    local appEvents = Mock.events()
    local spriteEvents = Mock.events()
    local sprite = { isValid = true, events = spriteEvents }
    local layer = { id = 1, isTilemap = true, sprite = sprite }
    local frame = { frameNumber = 1 }
    local timerStopped = false

    TilemapMode = { PIXELS = 0, TILES = 1 }
    TilesetMode = { MANUAL = 0, AUTO = 1, STACK = 2 }
    MouseButton = { LEFT = 1, RIGHT = 2 }
    Color = function(r, g, b, a)
      if type(r) == "table" then
        return { red = r.red, green = r.green, blue = r.blue, alpha = r.alpha }
      end
      return { red = r, green = g, blue = b, alpha = a or 255 }
    end
    Timer = function(opts)
      return {
        start = function() end,
        stop = function()
          timerStopped = true
        end,
        ontick = opts.ontick,
      }
    end
    local commands = {}
    local gridSnap = { snap = true }
    local colorBar = { show_color_and_tiles = false }
    app = {
      isUIAvailable = true,
      sprite = sprite,
      layer = layer,
      frame = frame,
      fgTile = 0,
      bgTile = 0,
      fgColor = Color(255, 255, 255, 255),
      bgColor = Color(0, 0, 0, 255),
      site = { tilemapMode = TilemapMode.PIXELS, tilesetMode = TilesetMode.AUTO },
      events = appEvents,
      pixelColor = Mock.pixelColor(),
      preferences = {
        color_bar = colorBar,
        document = function()
          return { grid = gridSnap }
        end,
      },
      command = {
        TilesetMode = function(params)
          commands[#commands + 1] = "TilesetMode:" .. params.mode
          app.site.tilesetMode = params.mode == "manual" and TilesetMode.MANUAL or TilesetMode.AUTO
        end,
        ToggleTilesMode = function()
          commands[#commands + 1] = "ToggleTilesMode"
          app.site.tilemapMode = app.site.tilemapMode == TilemapMode.TILES and TilemapMode.PIXELS
            or TilemapMode.TILES
        end,
      },
    }

    local ok, err = xpcall(function()
      Mock.withModules({
        ["src.document.model"] = {
          textLayer = function(s, l)
            return s == sprite and l == layer
          end,
          markedLayer = function(s, l)
            return s == sprite and l == layer
          end,
          meta = function()
            return { fontProfileId = "p1" }
          end,
          celProfileId = function()
            return "p1", false, nil
          end,
          editable = function()
            return "p1"
          end,
        },
        ["src.document.profile"] = {
          invalidate = function() end,
          index = function()
            return {
              id = "p1",
              profile = { name = "Font1", cellWidth = 8, cellHeight = 8 },
              glyphs = { ["0"] = {}, ["1"] = {} },
              supportedOrder = { "0", "1" },
              order = { "0", "1" },
            }
          end,
          paintVariants = function()
            return {
              ["0\0#ffffffff#000000ff:0"] = 1,
              ["1\0#ffffffff#000000ff:0"] = 2,
            }
          end,
          defaultStamps = function()
            return "0", "1"
          end,
          orientedTile = function(_, _, glyph)
            return glyph == "0" and 1 or 2
          end,
          decode = function(_, tile)
            if tile == 0 then
              return nil, 0
            end
            return {
              fontProfileId = "p1",
              glyphKey = tile == 1 and "0" or "1",
              foregroundRGBA = "#ffffffff",
              backgroundRGBA = "#000000ff",
            },
              0
          end,
        },
        ["src.document.stamp_state"] = {
          read = function()
            return nil
          end,
          encode = function(v)
            return v.primary.glyph .. ":" .. v.primary.fg .. ":" .. v.primary.bg
          end,
          write = function()
            return true
          end,
        },
        ["src.session.stamps"] = {},
        ["src.document.rotate"] = {},
        ["src.document.flip"] = {},
        ["src.session.native_operations"] = {
          classify = function()
            return { action = "allow" }
          end,
        },
        ["src.session.canvas_stamps"] = {
          snapshot = function()
            return nil
          end,
          changedTiles = function()
            return {}
          end,
        },
      }, {
        "src.session.host_modes",
        "src.session.stamp_session",
        "src.session.drawing",
      }, function()
        local Drawing = require("src.session.drawing")
        local session = Drawing.new({
          blocksDrawing = function()
            return false
          end,
          panelOpen = function()
            return false
          end,
          guard = function(fn)
            return fn
          end,
          changed = function() end,
        })
        session:start()
        assert(appEvents.count() == 6)

        -- Enter tile mode via tick -> switches to Manual/Tiles and disables grid snap
        session:tick(false)
        assert(spriteEvents.count() == 2)
        assert(app.site.tilemapMode == TilemapMode.TILES)
        assert(app.site.tilesetMode == TilesetMode.MANUAL)
        assert(gridSnap.snap == false)
        assert(colorBar.show_color_and_tiles == true)

        -- ColorSync debounce: external color change commits after 2 quiet ticks
        app.fgColor = Color(16, 32, 48, 255)
        appEvents:emit("fgcolorchange")
        assert(session:snapshot().pendingColors ~= nil)
        session:tick(false)
        assert(session:snapshot().pendingColors ~= nil)
        session:tick(false)
        assert(session:snapshot().pendingColors == nil)
        assert(session:snapshot().fg == "#102030ff")

        -- Close restores host modes, stops timer, and detaches all listeners
        session:close()
        assert(timerStopped)
        assert(appEvents.count() == 0)
        assert(spriteEvents.count() == 0)
        assert(gridSnap.snap == true)
        assert(colorBar.show_color_and_tiles == false)
        assert(app.site.tilemapMode == TilemapMode.PIXELS)
        assert(app.site.tilesetMode == TilesetMode.AUTO)
      end)
    end, debug.traceback)

    app, Timer, Color, TilemapMode, TilesetMode, MouseButton =
      oldApp, oldTimer, oldColor, oldTilemapMode, oldTilesetMode, oldMouseButton
    if not ok then
      error(err, 0)
    end
  end)

  test(
    "Drawing flushDeferred writes queued stamps for the active sprite and drops stale ones",
    function()
      local oldApp, oldColor, oldMouseButton = app, Color, MouseButton
      MouseButton = { LEFT = 1, RIGHT = 2 }
      Color = function(r, g, b, a)
        return { red = r, green = g, blue = b, alpha = a or 255 }
      end
      local sprite = { isValid = true, events = Mock.events() }
      local layer1 = { id = 1, isTilemap = true, sprite = sprite }
      local layer2 = { id = 2, isTilemap = true, sprite = sprite }
      local frame1 = { frameNumber = 1 }
      local writes = {}
      local appEvents = Mock.events()
      app = {
        isUIAvailable = false,
        sprite = sprite,
        layer = layer1,
        frame = frame1,
        fgTile = 1,
        bgTile = 2,
        fgColor = Color(255, 255, 255, 255),
        bgColor = Color(0, 0, 0, 255),
        events = appEvents,
        pixelColor = Mock.pixelColor(),
      }

      local ok, err = xpcall(function()
        Mock.withModules({
          ["src.document.model"] = {
            textLayer = function(s, l)
              return s == sprite and (l == layer1 or l == layer2)
            end,
            markedLayer = function(s, l)
              return s == sprite and (l == layer1 or l == layer2)
            end,
            meta = function(l)
              return { fontProfileId = l == layer1 and "p1" or "p2" }
            end,
            celProfileId = function(_, l)
              return l == layer1 and "p1" or "p2", false, nil
            end,
            editable = function(_, l)
              return l == layer1 and "p1" or "p2"
            end,
          },
          ["src.document.profile"] = {
            invalidate = function() end,
            index = function(_, id)
              return {
                id = id,
                profile = { name = id, cellWidth = 8, cellHeight = 8 },
                glyphs = { ["0"] = {}, ["1"] = {}, A = {} },
                supportedOrder = { "0", "1", "A" },
                order = { "0", "1", "A" },
              }
            end,
            paintVariants = function()
              return {
                ["0\0#ffffffff#000000ff:0"] = 1,
                ["1\0#ffffffff#000000ff:0"] = 2,
                ["A\0#ffffffff#000000ff:0"] = 3,
              }
            end,
            defaultStamps = function()
              return "0", "1"
            end,
            orientedTile = function(_, _, glyph)
              return glyph == "A" and 3 or (glyph == "0" and 1 or 2)
            end,
            decode = function(_, tile)
              if tile == 0 then
                return nil, 0
              end
              return {
                fontProfileId = app.layer == layer1 and "p1" or "p2",
                glyphKey = tile == 3 and "A" or (tile == 1 and "0" or "1"),
                foregroundRGBA = "#ffffffff",
                backgroundRGBA = "#000000ff",
              },
                0
            end,
          },
          ["src.document.stamp_state"] = {
            read = function()
              return nil
            end,
            encode = function(v)
              return v.primary.glyph
            end,
            write = function(_, targetLayer, snapshot, profileId)
              writes[#writes + 1] = {
                layer = targetLayer,
                glyph = snapshot.primary.glyph,
                profileId = profileId,
              }
              return true
            end,
          },
          ["src.session.stamps"] = {},
          ["src.document.rotate"] = {},
          ["src.document.flip"] = {},
          ["src.session.native_operations"] = {
            classify = function()
              return { action = "allow" }
            end,
          },
          ["src.session.canvas_stamps"] = {
            snapshot = function()
              return nil
            end,
            changedTiles = function()
              return {}
            end,
          },
        }, {
          "src.session.host_modes",
          "src.session.stamp_session",
          "src.session.drawing",
        }, function()
          local Drawing = require("src.session.drawing")
          local busy = false
          local session = Drawing.new({
            blocksDrawing = function()
              return busy
            end,
            panelOpen = function()
              return false
            end,
            guard = function(fn)
              return fn
            end,
            changed = function() end,
          })
          session:start()
          session:ensureActive()
          session:selectGlyph(MouseButton.LEFT, "A")
          -- While busy, beforesitechange queues deferred stamps instead of writing immediately
          busy = true
          appEvents:emit("beforesitechange")
          assert(#writes == 0)
          busy = false
          session:flushDeferred(sprite)
          assert(
            #writes == 1
              and writes[1].layer == layer1
              and writes[1].glyph == "A"
              and writes[1].profileId == "p1"
          )
          session:close()
        end)
      end, debug.traceback)

      app, Color, MouseButton = oldApp, oldColor, oldMouseButton
      if not ok then
        error(err, 0)
      end
    end
  )
end
