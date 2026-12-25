local Builders = require("tests.pure.helpers.builders")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  local withFixture = Builders.withDrawingFixture

  local function withDrawingSession(opts, fn)
    local appEvents = Host.events()
    local sprite = Host.fakeSprite()
    local layer1 = { id = 1, isTilemap = true, sprite = sprite }
    local layer2 = { id = 2, isTilemap = true, sprite = sprite }
    local frame1 = { frameNumber = 1 }
    local writes = {}
    local busy = false
    local TimerCtor, timers = nil, nil
    local gridSnap, colorBar, command = nil, nil, nil
    local appConfig = {
      isUIAvailable = opts.ui == true,
      sprite = sprite,
      layer = layer1,
      frame = frame1,
      fgTile = opts.fgTile or 0,
      bgTile = opts.bgTile or 0,
      fgColor = Host.Color(255, 255, 255, 255),
      bgColor = Host.Color(0, 0, 0, 255),
      events = appEvents,
    }
    if opts.ui then
      TimerCtor, timers = Host.fakeTimerFactory()
      gridSnap = { snap = true }
      colorBar = { show_color_and_tiles = false }
      command = {
        TilesetMode = function(params)
          app.site.tilesetMode = params.mode == "manual" and TilesetMode.MANUAL or TilesetMode.AUTO
        end,
        ToggleTilesMode = function()
          app.site.tilemapMode = app.site.tilemapMode == TilemapMode.TILES and TilemapMode.PIXELS
            or TilemapMode.TILES
        end,
      }
      appConfig.site = { tilemapMode = 0, tilesetMode = 1 }
      appConfig.preferences = {
        color_bar = colorBar,
        document = function()
          return { grid = gridSnap }
        end,
      }
      appConfig.command = command
    end
    local function profileFor(layer)
      return layer == layer1 and "p1" or "p2"
    end
    local function isManaged(s, l)
      return s == sprite and (l == layer1 or (opts.multiLayer and l == layer2))
    end
    Sandbox.withEnv({
      hostDefaults = true,
      app = appConfig,
      globals = TimerCtor and { Timer = TimerCtor } or nil,
      modules = {
        ["src.document.model"] = {
          textLayer = isManaged,
          markedLayer = isManaged,
          meta = function(l)
            return { fontProfileId = profileFor(l) }
          end,
          celProfileId = function(_, l)
            return profileFor(l), false, nil
          end,
          editable = function(_, l)
            return profileFor(l)
          end,
        },
        ["src.document.profile"] = {
          invalidate = function() end,
          index = function(_, id)
            return {
              id = id or "p1",
              profile = { name = id or "Font1", cellWidth = 8, cellHeight = 8 },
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
              fontProfileId = profileFor(app.layer),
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
            return v.primary.glyph .. ":" .. v.primary.fg .. ":" .. v.primary.bg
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
      },
      reload = {
        "src.session.host_modes",
        "src.session.stamp_session",
        "src.session.drawing",
      },
    }, function()
      local session = require("src.session.drawing").new({
        blocksDrawing = function()
          return busy
        end,
        panelOpen = function()
          return false
        end,
        guard = function(callback)
          return callback
        end,
        changed = function() end,
      })
      fn({
        session = session,
        appEvents = appEvents,
        sprite = sprite,
        layer1 = layer1,
        layer2 = layer2,
        timers = timers,
        gridSnap = gridSnap,
        colorBar = colorBar,
        writes = writes,
        setBusy = function(value)
          busy = value
        end,
      })
    end)
  end

  test("Drawing start/close detaches all app and sprite listeners without leaks", function()
    withDrawingSession({ ui = true }, function(fx)
      fx.session:start()
      assert(fx.appEvents.count() > 0)

      -- Enter tile mode via tick -> switches to Manual/Tiles and disables grid snap
      fx.session:tick(false)
      assert(fx.sprite.events.count() > 0)
      assert(app.site.tilemapMode == TilemapMode.TILES)
      assert(app.site.tilesetMode == TilesetMode.MANUAL)
      assert(fx.gridSnap.snap == false)
      assert(fx.colorBar.show_color_and_tiles == true)

      -- ColorSync debounce: external color change commits after 2 quiet ticks
      app.fgColor = Color(16, 32, 48, 255)
      fx.appEvents:emit("fgcolorchange")
      assert(fx.session:snapshot().pendingColors ~= nil)
      fx.session:tick(false)
      assert(fx.session:snapshot().pendingColors ~= nil)
      fx.session:tick(false)
      assert(fx.session:snapshot().pendingColors == nil)
      assert(fx.session:snapshot().fg == "#102030ff")

      -- Close restores host modes, stops timer, and detaches all listeners
      fx.session:close()
      assert(fx.timers[1] and fx.timers[1].stopped)
      assert(fx.appEvents.count() == 0)
      assert(fx.sprite.events.count() == 0)
      assert(fx.gridSnap.snap == true)
      assert(fx.colorBar.show_color_and_tiles == false)
      assert(app.site.tilemapMode == TilemapMode.PIXELS)
      assert(app.site.tilesetMode == TilesetMode.AUTO)
    end)
  end)

  test(
    "Drawing flushDeferred writes queued stamps for the active sprite and drops stale ones",
    function()
      withDrawingSession({ multiLayer = true, fgTile = 1, bgTile = 2 }, function(fx)
        fx.session:start()
        fx.session:ensureActive()
        fx.session:selectGlyph(MouseButton.LEFT, "A")
        fx.setBusy(true)
        fx.appEvents:emit("beforesitechange")

        fx.setBusy(false)
        app.layer = fx.layer2
        fx.session:ensureActive()
        fx.session:selectGlyph(MouseButton.LEFT, "A")
        fx.setBusy(true)
        fx.appEvents:emit("beforesitechange")
        assert(#fx.writes == 0)

        -- Detach layer2 so its deferred entry is stale when flushed.
        fx.layer2.sprite = nil
        fx.setBusy(false)
        fx.session:flushDeferred(fx.sprite)
        assert(
          #fx.writes == 1
            and fx.writes[1].layer == fx.layer1
            and fx.writes[1].glyph == "A"
            and fx.writes[1].profileId == "p1"
        )

        -- Re-attaching layer2 must not replay the dropped deferred entry.
        fx.layer2.sprite = fx.sprite
        fx.session:flushDeferred(fx.sprite)
        assert(#fx.writes == 1)
        fx.session:close()
      end)
    end
  )

  test("tile drawing mode persists after closing panel and recovers from ColorBar drift", function()
    withFixture(function(ctx)
      local layer, model = ctx.layer, ctx.model
      local prefs = { grid = { snap = true }, show = { grid = false } }
      local colorBar = { show_color_and_tiles = false }
      local tips = {}
      local toggleCount = 0
      local TimerCtor = Host.fakeTimerFactory()
      Sandbox.withPatch(_G, "Timer", TimerCtor, function()
        app.isUIAvailable = true
        app.site = { tilemapMode = 0, tilesetMode = 1 }
        app.tip = function(msg)
          tips[#tips + 1] = msg
        end
        app.preferences = {
          document = function()
            return prefs
          end,
          color_bar = colorBar,
        }
        app.command = {
          TilesetMode = function(options)
            app.site.tilesetMode = options.mode == "manual" and 0
              or (options.mode == "stack" and 2 or 1)
            -- Mirrors Aseprite ColorBar::setTilesetMode forcing Pixels mode.
            if app.site.tilemapMode == 1 then
              app.site.tilemapMode = 0
            end
          end,
          ToggleTilesMode = function()
            toggleCount = toggleCount + 1
            app.site.tilemapMode = app.site.tilemapMode == 1 and 0 or 1
          end,
        }
        local regular = { isTilemap = false }
        local rawTilemap = { isTilemap = true }
        layer.isTilemap = true
        model.textLayer = function(_, candidate)
          return candidate == layer
        end
        rawset(model, "markedLayer", function(_, candidate)
          return candidate == layer
        end)

        local panelIsOpen = true
        local guardedDrawing = require("src.session.drawing").new({
          blocksDrawing = function()
            return false
          end,
          panelOpen = function()
            return panelIsOpen
          end,
          guard = function(callback)
            return callback
          end,
          changed = function() end,
          remember = function() end,
        })
        guardedDrawing:start()

        -- 1. Entering Asemode layer enables TILES + MANUAL + split ColorBar + snap=false.
        app.layer = layer
        guardedDrawing:tick(true)
        assert(app.site.tilemapMode == 1 and app.site.tilesetMode == 0)
        assert(prefs.grid.snap == false and colorBar.show_color_and_tiles == true)

        -- 2. Closing the panel keeps TILES + MANUAL + snap=false while still on the Asemode layer.
        panelIsOpen = false
        guardedDrawing:panelClosed()
        assert(app.site.tilemapMode == 1 and app.site.tilesetMode == 0)
        assert(prefs.grid.snap == false and colorBar.show_color_and_tiles == true)

        -- 3. Silent ColorBar drift (palette/spectrum click) heals automatically even with panel closed.
        app.site.tilemapMode = 0
        app.site.tilesetMode = 1
        guardedDrawing:tick(false)
        assert(app.site.tilemapMode == 1 and app.site.tilesetMode == 0)

        -- 4. Command-based ToggleTilesMode / TilesetMode on Asemode layer are blocked with status tip.
        local canceled = false
        app.events:emit("beforecommand", {
          name = "ToggleTilesMode",
          stopPropagation = function()
            canceled = true
          end,
        })
        assert(canceled and #tips == 1)
        canceled = false
        app.events:emit("beforecommand", {
          name = "TilesetMode",
          params = { mode = "auto" },
          stopPropagation = function()
            canceled = true
          end,
        })
        assert(canceled and #tips == 2)

        -- 5. Leaving to a regular pixel layer restores snap and show_color_and_tiles without
        -- flickering global tile modes when returning to the Asemode layer.
        local togglesBefore = toggleCount
        app.layer = regular
        app.events:emit("sitechange")
        assert(prefs.grid.snap == true and colorBar.show_color_and_tiles == false)
        app.layer = layer
        app.events:emit("sitechange")
        assert(app.site.tilemapMode == 1 and app.site.tilesetMode == 0)
        assert(prefs.grid.snap == false and colorBar.show_color_and_tiles == true)
        assert(
          toggleCount == togglesBefore,
          "returning from pixel layer should not flicker tile mode"
        )

        -- 6. Leaving to a non-Asemode tilemap layer restores original AUTO + PIXELS + show_color_and_tiles.
        app.layer = rawTilemap
        app.events:emit("sitechange")
        assert(app.site.tilemapMode == 0 and app.site.tilesetMode == 1)
        assert(prefs.grid.snap == true and colorBar.show_color_and_tiles == false)

        -- 7. Extension close() restores host modes even when an Asemode layer is still active.
        app.layer = layer
        app.events:emit("sitechange")
        assert(app.site.tilemapMode == 1 and app.site.tilesetMode == 0)
        guardedDrawing:close()
        assert(app.site.tilemapMode == 0 and app.site.tilesetMode == 1)
        assert(prefs.grid.snap == true and colorBar.show_color_and_tiles == false)
      end)
    end)
  end)

  test("beforecommand wiring routes resize, color mode, and layer conversion decisions", function()
    withFixture(function(ctx)
      local layer, model = ctx.layer, ctx.model
      local canceled, warning = false, nil
      local function emit(name, params)
        canceled, warning = false, nil
        app.events:emit("beforecommand", {
          name = name,
          params = params,
          stopPropagation = function()
            canceled = true
          end,
        })
      end

      rawset(model, "markedLayer", function(_, candidate)
        return candidate == layer
      end)
      app.isUIAvailable = false
      ctx.drawing:start()
      app.isUIAvailable, app.layer = true, {}
      rawset(app, "alert", function(details)
        warning, canceled = details, false
      end)

      -- Sprite-wide resize commands stay blocked even from a non-Asemode layer.
      for _, name in ipairs({ "SpriteSize", "CanvasSize" }) do
        emit(name)
        assert(canceled and warning and warning.title == "Asemode")
      end

      -- Color mode blocks non-RGB/UI/omitted params and allows RGB recovery.
      for _, params in ipairs({
        { format = "grayscale" },
        { format = "indexed" },
        {},
        { format = "rgb", ui = "true" },
      }) do
        emit("ChangePixelFormat", params)
        assert(canceled and warning and warning.title == "Asemode")
        assert(table.concat(warning.text, " "):find("RGB", 1, true))
      end
      emit("ChangePixelFormat", nil)
      assert(canceled and warning, "missing parameters bypassed protection")
      for _, params in ipairs({ { format = "rgb" }, { colorMode = "RGB" } }) do
        emit("ChangePixelFormat", params)
        assert(not canceled and not warning, "RGB recovery was blocked")
      end

      -- Layer conversion blocks only the active Asemode layer.
      app.layer = layer
      for _, target in ipairs({ "layer", "background" }) do
        emit("ConvertLayer", { to = target })
        assert(canceled and warning and warning.title == "Asemode")
      end
      emit("ConvertLayer", {})
      assert(canceled and warning, "missing host parameters bypassed layer protection")
      emit("ConvertLayer", { to = "tilemap" })
      assert(not canceled and not warning)
      app.layer = {}
      emit("ConvertLayer", { to = "layer" })
      assert(not canceled and not warning)

      -- Regular sprites bypass resize and color mode restrictions.
      rawset(model, "markedLayer", function()
        return false
      end)
      for _, command in ipairs({
        { "SpriteSize" },
        { "CanvasSize" },
        { "ChangePixelFormat", { format = "indexed" } },
        { "ChangePixelFormat", {} },
      }) do
        emit(command[1], command[2])
        assert(not canceled and not warning)
      end

      app.isUIAvailable = false
      ctx.drawing:close()
    end)
  end)

  test(
    "beforecommand keeps commands canceled after nested or throwing warnings and honors suppression",
    function()
      withFixture(function(ctx)
        local layer, model = ctx.layer, ctx.model
        local canceled, warnings = false, 0
        rawset(model, "markedLayer", function(_, candidate)
          return candidate == layer
        end)
        app.isUIAvailable, app.layer = false, layer
        ctx.drawing:start()
        app.isUIAvailable = true

        for _, name in ipairs({ "Outline", "Paste" }) do
          local function attempt()
            app.events:emit("beforecommand", {
              name = name,
              stopPropagation = function()
                canceled = true
              end,
            })
          end
          warnings, canceled = 0, false
          rawset(app, "alert", function()
            warnings, canceled = warnings + 1, false
            attempt()
            assert(canceled, "nested " .. name .. " was not canceled")
            canceled = false
          end)
          attempt()
          assert(warnings == 1 and canceled, name .. " warning lost host cancellation")

          canceled = false
          rawset(app, "alert", function()
            canceled = false
            error("alert failed")
          end)
          attempt()
          assert(canceled, name .. " alert failure allowed the operation")

          canceled = false
          ctx.drawing:withSuppression(attempt)
          assert(not canceled, "suppressed " .. name .. " was intercepted")
        end

        local ok = pcall(ctx.drawing.withSuppression, ctx.drawing, function()
          error("boom")
        end)
        assert(not ok)
        canceled = false
        app.events:emit("beforecommand", {
          name = "Outline",
          stopPropagation = function()
            canceled = true
          end,
        })
        assert(canceled, "withSuppression did not reset after an error")

        app.isUIAvailable = false
        ctx.drawing:close()
        assert(app.events.count() == 0, "command listeners were not removed")
      end)
    end
  )
end
