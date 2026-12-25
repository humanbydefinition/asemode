local Builders = require("tests.pure.helpers.builders")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  local withFixture = Builders.withDrawingFixture

  test("replacing a font selects readable stamps from the new tileset", function()
    withFixture(function(ctx)
      ctx.workflow:importFont(false)
      ctx.buttons["Replace font.."]()
      ctx.buttons["Use font"]()
      ctx.drawing:tick(true)
      assert(app.fgTile == 10 and app.bgTile == 11, "font replacement retained old stamp indices")
      local snapshot = ctx.drawing:snapshot()
      assert(snapshot.glyph == "0" and snapshot.bgGlyph == "1")
    end)
  end)

  test(
    "imported stamps retain drawing colors when sprite activation queues a color change",
    function()
      withFixture(function(ctx)
        ctx.drawing:setColors(nil, "#ffffffff", "#000000ff")
        app.fgColor = Host.Color(0, 0, 0, 0)
        app.bgColor = Host.Color(0, 0, 0, 0)
        ctx.drawing:queueColorCommit("external")
        ctx.drawing:setImportedStamps("0", "1", { destination = "new" })
        ctx.drawing:prepareBoth()
        local snapshot = ctx.drawing:snapshot()
        assert(
          snapshot.fg == "#ffffffff" and snapshot.bg == "#000000ff",
          "import lost stamp colors"
        )
        assert(app.fgTile == 10 and app.bgTile == 11)
      end)
    end
  )

  test("saving flushes pending stamp colors for the active target", function()
    withFixture(function(ctx)
      local sprite, layer, model = ctx.sprite, ctx.layer, ctx.model
      app.sprite, app.layer, app.frame = sprite, layer, { frameNumber = 1 }
      layer.meta.stampStateJson = nil
      model.celProfileId = function()
        return "old"
      end

      local session = require("src.session.drawing").new({
        changed = function() end,
        guard = function(callback)
          return callback
        end,
        blocksDrawing = function()
          return false
        end,
        remember = function() end,
      })
      session:start()
      session:ensureActive()
      session:setColors("dialog", "#aa11eeff", "#112233ff")
      assert(session:snapshot().pendingColors, "color change should wait for synchronization")
      app.events:emit("beforecommand", { name = "SaveFile" })
      app.events:emit("aftercommand", { name = "SaveFile" })

      local savedState = require("src.document.stamp_state").read(layer, "old")
      assert(
        savedState and savedState.primary.fg == "#aa11eeff",
        "save restored stale primary colors"
      )
      assert(
        savedState and savedState.primary.bg == "#112233ff",
        "save restored stale background colors"
      )
      session:close()
    end)
  end)

  test("site changes restore stamps for the incoming cel profile immediately", function()
    withFixture(function(ctx)
      local sprite, layer, model, profile = ctx.sprite, ctx.layer, ctx.model, ctx.profile
      layer.cel = function()
        return nil
      end
      layer.meta.stampStateJson = nil
      local firstFrame, secondFrame = { frameNumber = 1 }, { frameNumber = 2 }
      app.sprite, app.layer, app.frame = sprite, layer, firstFrame
      model.celProfileId = function(_, _, frame)
        return frame.frameNumber == 1 and "old" or "new"
      end
      profile.index = function(_, id)
        local first = id ~= "new"
        return {
          id = id,
          profile = { pixelSize = 8, cellWidth = 8, cellHeight = 8 },
          glyphs = { ["0"] = { meta = {} }, ["1"] = { meta = {} } },
          variants = {
            ["0\0#ffffffff#000000ff:0"] = first and 10 or 20,
            ["1\0#ffffffff#000000ff:0"] = first and 11 or 21,
          },
        }
      end
      profile.orientedTile = function(_, id, glyph, _, _, flags)
        local first = id ~= "new"
        return (first and 10 or 20) + (glyph == "1" and 1 or 0) | (flags or 0)
      end

      local session = require("src.session.drawing").new({
        changed = function() end,
        guard = function(callback)
          return callback
        end,
        blocksDrawing = function()
          return false
        end,
        remember = function() end,
      })
      session:start()
      session:panelOpened(true)
      assert(app.fgTile == 10 and app.bgTile == 11)
      app.frame = secondFrame
      app.events:emit("sitechange")
      assert(app.fgTile == 20 and app.bgTile == 21, "incoming profile stamps waited for the timer")
      session:close()
    end)
  end)

  test("prepared stamps synchronize native buttons when tile preferences are unchanged", function()
    withFixture(function(ctx)
      local stored = { fgTile = 10, bgTile = 11 }
      local native = { fgTile = nil, bgTile = nil }
      app.fgTile, app.bgTile = nil, nil
      setmetatable(app, {
        __index = function(_, key)
          return stored[key]
        end,
        __newindex = function(target, key, value)
          if key == "fgTile" or key == "bgTile" then
            if stored[key] ~= value then
              stored[key], native[key] = value, value
            end
          else
            rawset(target, key, value)
          end
        end,
      })
      ctx.drawing:setImportedStamps("0", "1", { destination = "new" })
      ctx.drawing:prepareBoth()
      assert(native.fgTile == 10 and native.bgTile == 11, "native tile buttons were not updated")
      native.fgTile, native.bgTile = nil, nil
      ctx.workflow:importFont(false)
      ctx.buttons["Replace font.."]()
      ctx.buttons["Use font"]()
      assert(
        native.fgTile == 10 and native.bgTile == 11,
        "font replacement buttons were not updated"
      )
      stored.fgTile, stored.bgTile = 0, 0
      native.fgTile, native.bgTile = nil, nil
      ctx.drawing:setImportedStamps("0", "1", { destination = "existing", paintCount = 1 })
      assert(native.fgTile == 0 and native.bgTile == 0, "empty imported stamps were not updated")
    end)
  end)

  test("tile decode failures are logged once until selection changes", function()
    withFixture(function(ctx)
      ctx.drawing:tick(true)
      local messages = {}
      Sandbox.withPatch(_G, "print", function(message)
        messages[#messages + 1] = message
      end, function()
        app.fgTile, app.bgTile = 99, 98
        ctx.drawing:tick(true)
        ctx.drawing:tick(true)
        app.fgTile, app.bgTile = 10, 11
        ctx.drawing:tick(true)
      end)
      assert(#messages == 2, "expected one error per unreadable tile")
      assert(messages[1]:find("primary tile error", 1, true))
      assert(messages[2]:find("secondary tile error", 1, true))
      assert(messages[1]:find("old tile is outside the new tileset", 1, true))
      assert(messages[2]:find("old tile is outside the new tileset", 1, true))
    end)
  end)

  test("switching sprites repairs stale primary and secondary tile indices", function()
    withFixture(function(ctx)
      local sprite, layer, profile = ctx.sprite, ctx.layer, ctx.profile
      local nextSprite = Host.fakeSprite({ id = 2 })
      local nextLayer = { meta = { fontProfileId = "next" }, tileset = {} }
      nextLayer.sprite = nextSprite
      for i = 1, 12 do
        nextLayer.tileset[i] = {}
      end
      local oldDecode = profile.decode
      profile.decode = function(targetLayer, tile)
        if targetLayer == nextLayer and tile >= #nextLayer.tileset then
          error("Tile reference is out of range")
        end
        return oldDecode(targetLayer, tile)
      end
      ctx.drawing:setImportedStamps("0", "1")
      app.sprite, app.layer, app.fgTile, app.bgTile = sprite, layer, 99, 98
      ctx.drawing:panelOpened(true)
      app.sprite, app.layer = nextSprite, nextLayer
      local messages = {}
      Sandbox.withPatch(_G, "print", function(message)
        messages[#messages + 1] = message
      end, function()
        ctx.drawing:tick(true)
      end)
      assert(#messages == 0, "switch logged stale tile errors")
      assert(app.fgTile == 10 and app.bgTile == 11, "switch did not repair both stamps")
    end)
  end)

  test("restoring missing stamps does not modify the sprite", function()
    withFixture(function(ctx)
      local profile = ctx.profile
      local oldIndex = profile.index
      local transactions = 0
      profile.index = function(...)
        local index = oldIndex(...)
        index.variants = {}
        return index
      end
      app.transaction = function(_, callback)
        transactions = transactions + 1
        callback()
      end
      ctx.drawing:invalidateStamps()
      ctx.drawing:ensureActive()
      local snapshot = ctx.drawing:snapshot()
      assert(snapshot.missingPrimary and snapshot.missingSecondary)
      assert(transactions == 0, "restoration changed the document")
      assert(app.fgTile == 0 and app.bgTile == 0)
    end)
  end)

  test(
    "selecting a new glyph preserves primary orientation and aligns secondary stamp with grid display",
    function()
      withFixture(function(ctx)
        local profile = ctx.profile
        local xflip = app.pixelColor.TILE_XFLIP
        local yflip = app.pixelColor.TILE_YFLIP
        local recordedFlags = {}
        local oldOrientedTile = profile.orientedTile
        profile.orientedTile = function(s, id, glyph, fg, bg, flags)
          table.insert(recordedFlags, { glyph = glyph, flags = flags })
          return oldOrientedTile(s, id, glyph, fg, bg, flags)
        end

        ctx.drawing:setImportedStamps("0", "1")
        ctx.drawing:prepare(MouseButton.LEFT, "0", xflip)
        ctx.drawing:prepare(MouseButton.RIGHT, "1", yflip)
        local before = ctx.drawing:snapshot()
        assert(before.flags == xflip, "initial primary flags not set")
        assert(before.bgFlags == yflip, "initial secondary flags not set")

        recordedFlags = {}
        ctx.drawing:selectGlyph(MouseButton.LEFT, "1")
        local afterPrimary = ctx.drawing:snapshot()
        assert(afterPrimary.glyph == "1", "primary glyph was not updated")
        assert(
          afterPrimary.flags == xflip,
          "primary orientation flags were reset on glyph selection"
        )
        assert(
          afterPrimary.bgFlags == yflip,
          "secondary flags were altered on primary glyph selection"
        )
        assert(
          #recordedFlags == 1 and recordedFlags[1].glyph == "1" and recordedFlags[1].flags == xflip,
          "orientedTile did not receive preserved primary flags"
        )

        recordedFlags = {}
        -- Selecting secondary glyph in the Asemode panel adopts the displayed grid flags (state.flags)
        ctx.drawing:selectGlyph(MouseButton.RIGHT, "0")
        local afterSecondary = ctx.drawing:snapshot()
        assert(afterSecondary.bgGlyph == "0", "secondary glyph was not updated")
        assert(
          afterSecondary.bgFlags == xflip,
          "secondary orientation flags did not adopt displayed primary flags"
        )
        assert(
          afterSecondary.flags == xflip,
          "primary flags were altered on secondary glyph selection"
        )
        assert(
          #recordedFlags == 1 and recordedFlags[1].glyph == "0" and recordedFlags[1].flags == xflip,
          "orientedTile did not receive adopted displayed grid flags"
        )

        ctx.drawing:selectGlyph(MouseButton.RIGHT, "1", yflip)
        local usedSecondary = ctx.drawing:snapshot()
        assert(usedSecondary.bgGlyph == "1" and usedSecondary.bgFlags == yflip)
        assert(usedSecondary.glyph == "1" and usedSecondary.flags == xflip)
        ctx.drawing:selectGlyph(MouseButton.LEFT, "0", 0)
        local usedPrimary = ctx.drawing:snapshot()
        assert(usedPrimary.glyph == "0" and usedPrimary.flags == 0)
        assert(usedPrimary.bgGlyph == "1" and usedPrimary.bgFlags == yflip)
      end)
    end
  )

  test("stamp-only change guard resets after an error", function()
    withFixture(function(ctx)
      local ok = pcall(function()
        ctx.drawing:withUsageUnchanged(function()
          assert(ctx.drawing:isUsageUnchanged())
          error("injected failure")
        end)
      end)
      assert(not ok and not ctx.drawing:isUsageUnchanged())
    end)
  end)

  test(
    "stamp action transforms can target the secondary stamp exclusively via right-click",
    function()
      withFixture(function(ctx)
        local Stamps = require("src.session.stamps")
        local xflip = app.pixelColor.TILE_XFLIP

        ctx.drawing:setImportedStamps("0", "1")
        ctx.drawing:prepare(MouseButton.LEFT, "0", 0)
        ctx.drawing:prepare(MouseButton.RIGHT, "1", 0)

        -- Verify right-clicking flipHorizontal transforms only secondary stamp
        local captured = Stamps.read("flipHorizontal", false)
        local result = Stamps.apply(captured, nil, MouseButton.RIGHT)
        assert(result.primary.flags == 0, "primary stamp flags were altered by right-click action")
        assert(
          result.secondary.flags == xflip,
          "secondary stamp flags were not flipped by right-click action"
        )

        -- Verify left-clicking flipHorizontal transforms only the primary stamp
        captured = Stamps.read("flipHorizontal", false)
        result = Stamps.apply(captured, nil, MouseButton.LEFT)
        assert(result.primary.flags == xflip, "primary stamp was not flipped by left-click action")
        assert(
          result.secondary.flags == xflip,
          "secondary stamp flags were modified by left-click action"
        )

        -- Verify transforming "both" respects different prior orientations
        -- Currently: primary has xflip, secondary has xflip
        -- Let's rotate clockwise for "both":
        captured = Stamps.read("rotateClockwise", false)
        result = Stamps.apply(captured, nil, "both")
        local Transforms = require("src.document.transforms")
        local expectedFlags = Transforms.rotate(xflip, true)
        assert(
          result.primary.flags == expectedFlags,
          "primary stamp did not apply clockwise rotation on both"
        )
        assert(
          result.secondary.flags == expectedFlags,
          "secondary stamp did not apply clockwise rotation on both"
        )

        -- Verify resetting orientation for "both" resets both stamps to 0
        captured = Stamps.read("resetOrientation", false)
        result = Stamps.apply(captured, nil, "both")
        assert(result.primary.flags == 0, "primary stamp was not reset by both reset")
        assert(result.secondary.flags == 0, "secondary stamp was not reset by both reset")

        -- Verify canRunAction enablement for primary, secondary, and both
        assert(ctx.drawing:canRunAction("flipHorizontal", MouseButton.LEFT) == true)
        assert(ctx.drawing:canRunAction("flipHorizontal", MouseButton.RIGHT) == true)
        assert(ctx.drawing:canRunAction("flipHorizontal", "both") == true)

        -- Verify controller stamp click target preferences
        local Controller = require("src.ui.controller")
        local prefs = {}
        local c = Controller.new({ preferences = prefs })
        assert(c:getStampClickTarget() == "primary")
        c:setStampClickTarget("both")
        assert(prefs.stampClickTarget == "both")
        assert(c:getStampClickTarget() == "both")
        c:setStampClickTarget("primary")
        assert(prefs.stampClickTarget == "primary")
        assert(c:getStampClickTarget() == "primary")
      end)
    end
  )

  test("secondary stamp actions work when primary stamp is empty", function()
    withFixture(function(ctx)
      local xflip = app.pixelColor.TILE_XFLIP

      ctx.drawing:setImportedStamps("0", "1")
      ctx.drawing:prepare(MouseButton.LEFT, "0", 0)
      ctx.drawing:prepare(MouseButton.RIGHT, "1", 0)

      -- Select empty tile for primary (e.g. eraser mode)
      app.fgTile = 0
      ctx.drawing:syncNative()
      assert(ctx.drawing:snapshot().primaryEmpty == true, "primary should be empty")

      -- Check canRunAction
      assert(ctx.drawing:canRunAction("flipHorizontal", MouseButton.LEFT) == false)
      assert(ctx.drawing:canRunAction("flipHorizontal", "both") == false)
      assert(ctx.drawing:canRunAction("flipHorizontal", MouseButton.RIGHT) == true)
      assert(ctx.drawing:canRunAction("flipHorizontal", "secondary") == true)

      -- Run action on secondary
      ctx.drawing:runAction("flipHorizontal", "secondary")
      assert(app.fgTile == 0, "app.fgTile was modified from empty tile 0")
      local snap = ctx.drawing:snapshot()
      assert(snap.primaryEmpty == true, "primary should remain empty")
      assert(snap.bgFlags == xflip, "secondary flags were not updated")

      -- Run swapColors on secondary
      ctx.drawing:runAction("swapColors", "secondary")
      assert(app.fgTile == 0, "app.fgTile was modified by secondary swapColors")
    end)
  end)

  test(
    "swapColors resolves pending colors for every target and keeps independent colors",
    function()
      withFixture(function(ctx)
        local red, blue, green = "#ff0000ff", "#0000ffff", "#00ff00ff"
        local white, black = "#ffffffff", "#000000ff"

        -- Primary: red ink on blue. Secondary: green ink on white.
        local function setup()
          ctx.drawing:ensureActive()
          ctx.drawing:setImportedStamps("0", "1")
          ctx.drawing:setColors(nil, green, white)
          ctx.drawing:prepare(MouseButton.RIGHT, "1", 0)
          ctx.drawing:setColors(nil, red, blue)
          ctx.drawing:prepare(MouseButton.LEFT, "0", 0)
        end

        -- Queue an external white-on-black color change that is still in its debounce.
        local function queuePending()
          app.fgColor = Host.Color(255, 255, 255, 255)
          app.bgColor = Host.Color(0, 0, 0, 255)
          ctx.drawing:queueColorCommit("external")
        end

        local function expect(label, fg, bg, secondaryFg, secondaryBg)
          local snap = ctx.drawing:snapshot()
          assert(
            snap.fg == fg and snap.bg == bg,
            label .. ": primary colors are " .. snap.fg .. "/" .. snap.bg
          )
          assert(
            snap.secondaryFg == secondaryFg and snap.secondaryBg == secondaryBg,
            label .. ": secondary colors are " .. snap.secondaryFg .. "/" .. snap.secondaryBg
          )
          assert(snap.pendingColors == nil, label .. ": pending colors were not resolved")
        end

        -- Both stamps, pending colors: both swap the pending colors.
        setup()
        queuePending()
        ctx.drawing:runAction("swapColors", "both")
        expect("both with pending", black, white, black, white)

        -- Both stamps, no pending colors: each stamp swaps its own colors.
        setup()
        ctx.drawing:runAction("swapColors", "both")
        expect("both without pending", blue, red, white, green)

        -- Primary only, pending colors: the secondary receives the pending colors unswapped.
        setup()
        queuePending()
        ctx.drawing:runAction("swapColors", MouseButton.LEFT)
        expect("primary with pending", black, white, white, black)

        -- Primary only, no pending colors: the secondary is unchanged.
        setup()
        ctx.drawing:runAction("swapColors", MouseButton.LEFT)
        expect("primary without pending", blue, red, green, white)

        -- Secondary only, pending colors: the primary receives the pending colors unswapped.
        setup()
        queuePending()
        ctx.drawing:runAction("swapColors", "secondary")
        expect("secondary with pending", white, black, black, white)
      end)
    end
  )

  test("legacy square-cell stamp orientation is preserved on document restore", function()
    withFixture(function(ctx)
      local sprite, layer, profile = ctx.sprite, ctx.layer, ctx.profile
      local xflip = app.pixelColor.TILE_XFLIP
      local StampState = require("src.document.stamp_state")
      local U = require("src.core.util")

      local savedState = {
        primary = { glyph = "0", fg = "#ffffffff", bg = "#000000ff", flags = xflip },
        secondary = { glyph = "1", fg = "#ffffffff", bg = "#000000ff", flags = 0 },
      }
      StampState.write(sprite, layer, savedState)

      local oldIndex = profile.index
      profile.index = function(...)
        local idx = oldIndex(...)
        local legacyKey = U.key("0", "#ffffffff", "#000000ff", 0)
        local bakedKey = U.key("0", "#ffffffff", "#000000ff", xflip)
        idx.variants[bakedKey] = nil
        assert(idx.variants[legacyKey] ~= nil, "base variant must exist in mock")
        return idx
      end

      local messages = {}
      Sandbox.withPatch(_G, "print", function(message)
        messages[#messages + 1] = message
      end, function()
        ctx.drawing:invalidateStamps()
        ctx.drawing:ensureActive()
      end)

      local snap = ctx.drawing:snapshot()
      assert(not snap.missingPrimary, "legacy stamp was falsely marked as missing")
      assert(
        #messages == 0,
        "legacy stamp logged missing stamp warning: " .. table.concat(messages, "; ")
      )
      assert(app.fgTile ~= 0, "app.fgTile was reset to 0 for legacy stamp")
      assert(snap.flags == xflip, "legacy orientation flags were lost")
    end)
  end)

  test("missing rectangular-cell stamp variants are reported, not rebuilt on restore", function()
    withFixture(function(ctx)
      local sprite, layer, profile = ctx.sprite, ctx.layer, ctx.profile
      local xflip = app.pixelColor.TILE_XFLIP
      local StampState = require("src.document.stamp_state")

      StampState.write(sprite, layer, {
        primary = { glyph = "0", fg = "#ffffffff", bg = "#000000ff", flags = xflip },
        secondary = { glyph = "1", fg = "#ffffffff", bg = "#000000ff", flags = 0 },
      })

      local oldIndex, oldOrientedTile = profile.index, profile.orientedTile
      profile.index = function(...)
        local idx = oldIndex(...)
        idx.profile = { pixelSize = 8, cellWidth = 8, cellHeight = 16 }
        return idx
      end
      local rebuilt = false
      profile.orientedTile = function(s, id, glyph, fg, bg, flags)
        if glyph == "0" and flags ~= 0 then
          rebuilt = true
        end
        return oldOrientedTile(s, id, glyph, fg, bg, flags)
      end
      local messages = {}
      Sandbox.withPatch(_G, "print", function(message)
        messages[#messages + 1] = message
      end, function()
        ctx.drawing:invalidateStamps()
        ctx.drawing:ensureActive()
      end)

      local snap = ctx.drawing:snapshot()
      assert(snap.missingPrimary, "missing rectangular-cell variant was not reported")
      assert(not rebuilt, "missing rectangular-cell variant was rebuilt during restore")
      assert(
        #messages == 0,
        "missing stamp must not open the Aseprite Console via print(): "
          .. table.concat(messages, "; ")
      )
    end)
  end)

  test(
    "native-color tileset restore uses transparent default background without console logs",
    function()
      withFixture(function(ctx)
        local layer, profile = ctx.layer, ctx.profile
        local StampState = require("src.document.stamp_state")
        local U = require("src.core.util")

        StampState.replaceProfiles(layer, {})
        local oldIndex = profile.index
        profile.index = function(...)
          local idx = oldIndex(...)
          idx.profile = {
            kind = "tileset",
            colorMode = "native",
            pixelSize = 8,
            cellWidth = 8,
            cellHeight = 8,
          }
          idx.variants = {
            [U.key("0", "#ffffffff", "#00000000", 0)] = 10,
            [U.key("1", "#ffffffff", "#00000000", 0)] = 11,
          }
          return idx
        end
        local messages = {}
        Sandbox.withPatch(_G, "print", function(message)
          messages[#messages + 1] = message
        end, function()
          ctx.drawing:invalidateStamps()
          ctx.drawing:ensureActive()
        end)

        local snap = ctx.drawing:snapshot()
        assert(not snap.missingPrimary and not snap.missingSecondary)
        assert(snap.fg == "#ffffffff" and snap.bg == "#00000000")
        assert(app.fgTile == 10 and app.bgTile == 11)
        assert(#messages == 0, "native tileset restore logged unexpected messages")
      end)
    end
  )
end
