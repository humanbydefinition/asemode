-- Suite: Asemode Panel & Status Warnings
local U = require("src.core.util")
local Loader = require("src.fonts.loader")
local Edit = require("src.document.edit")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local StampState = require("src.document.stamp_state")
local RecentHistory = require("src.session.recent_history")

return function(ctx)
  local harness, controller, fixtures = ctx.harness, ctx.controller, ctx.fixtures
  local sprite, layer = fixtures.sprite, fixtures.layer

  local panel = harness:open(function()
    controller:open()
  end)
  controller.drawing:prepareBoth()
  controller:refresh()
  local function capturePanel(id)
    -- Avoid the search field's blinking caret and focus-dependent placeholder.
    panel.dialog:modify({ id = "group", focus = true })
    panel:capture(id)
  end
  capturePanel("asemode")

  -- Capture Recently used view with orientation and color awareness enabled.
  local pc = app.pixelColor
  RecentHistory.recordMany(controller.plugin.preferences, {
    { glyph = "A", flags = 0, fg = "#ffffffff", bg = "#000000ff" },
    { glyph = "B", flags = pc.TILE_XFLIP, fg = "#55aaffff", bg = "#102040ff" },
    { glyph = "C", flags = pc.TILE_DFLIP | pc.TILE_XFLIP, fg = "#ffd166ff", bg = "#000000ff" },
    { glyph = "#", flags = 0, fg = "#ef476fff", bg = "#1b1b2fff" },
    { glyph = "@", flags = pc.TILE_YFLIP, fg = "#06d6a0ff", bg = "#000000ff" },
  })
  controller:setGlyphViewSetting("recentOrientation", true)
  controller:setGlyphViewSetting("recentColors", true)
  panel:set("group", "Recently used")
  controller:refresh()
  capturePanel("asemode-panel-recent")
  controller:resetGlyphViewSettings()
  controller:clearRecentHistory()
  panel:set("group", "All characters")
  controller:refresh()

  local imageBeforeUsed = layer:cel(1).image:clone()
  local usedImage = imageBeforeUsed:clone()
  local flipped =
    Profile.orientedTile(sprite, fixtures.profileId, "A", "#ffffffff", "#000000ff", pc.TILE_XFLIP)
  usedImage:clear()
  for i = 0, 90 do
    local tile = i < 36 and fixtures.tileA or (i < 64 and fixtures.tileB or flipped)
    usedImage:drawPixel(i % usedImage.width, i // usedImage.width, tile)
  end
  layer:cel(1).image = usedImage
  controller.drawing:selectGlyph(MouseButton.LEFT, "A")
  controller.drawing:selectGlyph(MouseButton.RIGHT, "B")
  panel:set("group", "Most used: all frames")
  controller:tickUsed()
  controller:tickUsed()
  while controller.used and controller.used.task do
    controller:tickUsed()
  end
  controller:refresh()
  harness:wait(20)
  assert(controller.used and controller.used.result and #controller.used.result.entries > 0)
  local cached = controller.used.result
  local function total(result)
    local count = 0
    for _, item in ipairs(result.entries) do
      count = count + item.count
    end
    return count
  end
  local cachedCount = total(cached)
  local generation = controller.used.generation
  local grid = controller.browser:geometry()
  controller.browser:handleMouseDown({ x = grid.x + 1, y = grid.y + 1, button = MouseButton.LEFT })
  controller.drawing:persist()
  harness:wait(6)
  assert(
    controller.used.result == cached
      and controller.used.generation == generation
      and not controller.used.stale,
    "Selecting a used glyph restarted scanning"
  )
  local edited = layer:cel(1).image:clone()
  edited:drawPixel(0, 0, 0)
  app.transaction("Test Used Refresh", function()
    layer:cel(1).image = edited
  end)
  assert(
    controller.used.result == cached and controller.used.stale,
    "The last result should remain visible while updating"
  )
  harness:wait(4)
  assert(
    controller.used.result
      and controller.used.result ~= cached
      and not controller.used.stale
      and total(controller.used.result) == cachedCount - 1,
    "The edited artwork was not rescanned"
  )
  app.transaction("Restore Used Screenshot", function()
    layer:cel(1).image = usedImage
  end)
  harness:wait(8)
  assert(
    controller.used.result
      and not controller.used.stale
      and total(controller.used.result) == cachedCount
  )
  controller.timer:stop()
  controller:refresh()
  capturePanel("asemode-panel-used")
  controller.timer:start()
  layer:cel(1).image = imageBeforeUsed
  panel:set("group", "All characters")
  controller:refresh()

  -- Capture active Native RGBA tileset layer in the main panel.
  local _, tsEntry = fixtures:stageSampleTileset("Pixel Gems", "native")
  assert(tsEntry, "Expected staged sample tileset entry")
  local tsJob = controller.library
    :job(tsEntry, { colorMode = "native", cellWidth = 8, cellHeight = 8 })
    :finish()
  local tsLayer = Model.attach(sprite, tsJob, true, {
    geometry = Model.geometry(sprite),
    anchor = layer,
  })
  app.layer = tsLayer
  controller.drawing:selectGlyph(MouseButton.LEFT, "!")
  controller.drawing:selectGlyph(MouseButton.RIGHT, '"')
  controller.drawing:prepareBoth()
  controller:refresh()
  capturePanel("asemode-panel-tileset")
  sprite:deleteLayer(tsLayer)
  app.layer = layer
  controller.library:reset()
  Profile.invalidate()
  controller.drawing:prepareBoth()
  controller:refresh()

  -- Capture character-name search filtering.
  panel:set("search", "box")
  controller:refresh()
  capturePanel("asemode-panel-search")
  panel:set("search", "")
  controller:refresh()

  -- Capture Priority+ vertical tool rail overflow states across compact panel dimensions.
  local originalBounds = panel.dialog.bounds
  local scale = app.uiScale or 1
  local shortBounds = Rectangle(
    originalBounds.x,
    originalBounds.y,
    originalBounds.width,
    originalBounds.height - math.floor(95 * scale)
  )
  panel.dialog.bounds = shortBounds
  panel.dialog:repaint()
  harness:wait(2)
  local overflowTrigger = controller.rail.items[#controller.rail.items]
  assert(
    overflowTrigger and overflowTrigger.id == "moreTools",
    "Expected tool rail overflow trigger after shrinking panel height"
  )
  capturePanel("asemode-panel-overflow")

  controller.rail:handleMouseDown({
    x = overflowTrigger.x + 4,
    y = overflowTrigger.y + 4,
    button = MouseButton.LEFT,
  })
  controller.rail:handleMouseUp({
    x = overflowTrigger.x + 4,
    y = overflowTrigger.y + 4,
    button = MouseButton.LEFT,
  })
  panel.dialog:repaint()
  harness:wait(2)
  assert(controller.rail:isOverflowOpen(), "Expected overflow flyout to open")
  capturePanel("asemode-panel-overflow-flyout")

  panel.dialog.bounds = Rectangle(
    shortBounds.x,
    shortBounds.y,
    shortBounds.width - math.floor(45 * scale),
    shortBounds.height - math.floor(55 * scale)
  )
  panel.dialog:repaint()
  harness:wait(2)
  assert(controller.rail:isOverflowOpen(), "Expected overflow flyout to remain open when compacted")
  capturePanel("asemode-panel-overflow-compact")

  controller.rail:closeOverflow(true)
  panel.dialog.bounds = originalBounds
  panel.dialog:repaint()
  harness:wait(2)

  -- Capture regular raster layer state ("Select an Asemode layer").
  local nativeLayer = sprite:newLayer()
  app.layer = nativeLayer
  controller:refresh()
  capturePanel("asemode-panel-no-layer")
  sprite:deleteLayer(nativeLayer)
  app.layer = layer
  controller:refresh()

  layer.isEditable = false
  controller:refresh()
  capturePanel("asemode-panel-locked")
  layer.isEditable = true

  local unavailableMeta = U.copy(fixtures.savedLayerMeta)
  unavailableMeta.fontProfileId = "missing"
  Model.setMeta(layer, unavailableMeta)
  Profile.invalidate()
  controller:refresh()
  capturePanel("asemode-panel-unavailable")

  local unsupportedMeta = U.copy(fixtures.savedLayerMeta)
  unsupportedMeta.schemaVersion = 99
  Model.setMeta(layer, unsupportedMeta)
  Profile.invalidate()
  controller:refresh()
  capturePanel("asemode-panel-unsupported-version")

  Model.setMeta(layer, U.copy(fixtures.savedLayerMeta))
  Profile.invalidate()

  -- Keep the missing-stamp warning visible while the screenshot dialog yields.
  controller.timer:stop()
  StampState.write(sprite, layer, {
    primary = { glyph = "0", fg = "#123456ff", bg = "#654321ff", flags = 0 },
  })
  controller.drawing:invalidateStamps()
  controller.drawing:restore(sprite, layer)
  assert(controller.drawing:snapshot().missingPrimary, "Expected a missing primary stamp")
  controller:refresh()
  capturePanel("asemode-panel-missing-stamps")

  controller.drawing:setColors(nil, "#ffffffff", "#000000ff")
  controller.drawing:selectGlyph(MouseButton.LEFT, "A")
  controller.drawing:selectGlyph(MouseButton.RIGHT, "B")
  controller.drawing:prepareBoth()
  controller.drawing:persist()
  controller:setStampClickTarget("both")
  controller.drawing:runAction("rotateClockwise", "primary")
  controller:refresh()
  capturePanel("asemode-panel-both-target-oriented")
  controller.drawing:runAction("resetOrientation", "both")
  controller:setStampClickTarget("primary")
  controller:refresh()
  controller.timer:start()

  -- Capture an active cel that uses a different font from its layer.
  app.command.NewFrame({ content = "cellinked" })
  local celFrame = #sprite.frames
  app.frame = sprite.frames[celFrame]
  local celJob = Loader.bundled("bescii"):finish()
  local celProfileId = Profile.install(sprite, celJob, true)
  Edit.replaceCelFont(sprite, layer, celFrame, celProfileId)
  controller.drawing:restore(sprite, layer)
  controller.drawing:selectGlyph(MouseButton.LEFT, "A")
  controller:refresh()
  capturePanel("asemode-panel-cel-font")
  sprite:deleteFrame(celFrame)
  app.frame = sprite.frames[1]
  Profile.invalidate()
  controller.drawing:restore(sprite, layer)
  controller:refresh()

  local function checkUnicodeGroups(dialog)
    for _, group in ipairs({ "Basic Latin", "Box Drawing" }) do
      dialog:modify({ id = "group", option = group })
      assert(dialog.data.group == group, "Expected Unicode group in the dropdown: " .. group)
    end
  end
  checkUnicodeGroups(panel.dialog)
  panel:close()
  assert(not controller.usedTimer, "Used scan timer must stop when the panel closes")

  local reopened = harness:open(function()
    controller:open()
  end)
  checkUnicodeGroups(reopened.dialog)
  reopened:close()
end
