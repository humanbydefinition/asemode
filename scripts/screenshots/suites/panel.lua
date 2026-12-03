-- Suite: Asemode Panel & Status Warnings
local U = require("src.core.util")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local StampState = require("src.document.stamp_state")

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

  local imageBeforeUsed = layer:cel(1).image:clone()
  local usedImage = imageBeforeUsed:clone()
  local flipped = Profile.orientedTile(
    sprite,
    fixtures.profileId,
    "A",
    "#ffffffff",
    "#000000ff",
    app.pixelColor.TILE_XFLIP
  )
  usedImage:clear()
  for i = 0, 90 do
    local tile = i < 36 and fixtures.tileA or (i < 64 and fixtures.tileB or flipped)
    usedImage:drawPixel(i % usedImage.width, i // usedImage.width, tile)
  end
  layer:cel(1).image = usedImage
  controller.drawing:selectGlyph(MouseButton.LEFT, "A")
  controller.drawing:selectGlyph(MouseButton.RIGHT, "B")
  panel:set("glyphView", "Used: all frames")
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
  panel:set("glyphView", "All characters")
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

  controller.drawing:prepareBoth()
  controller:refresh()
  controller.timer:start()
  panel:close()
  assert(not controller.usedTimer, "Used scan timer must stop when the panel closes")
end
