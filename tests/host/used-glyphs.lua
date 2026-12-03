-- Run in Aseprite batch mode with --script-param root=<repository>.
local root = assert(app.params.root)
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
local Controller = require("src.ui.controller")
local Model = require("src.document.model")
local Edit = require("src.document.edit")
local Profile = require("src.document.profile")
local Used = require("src.document.used_glyphs")
local pc = app.pixelColor
local controller = Controller.new({ preferences = {} })
local job = controller.library
  :job({ kind = "bundled", id = "atascii" }, {
    pixelSize = 8,
    cellWidth = 8,
    cellHeight = 8,
    characters = "AB",
  })
  :finish()
local sprite, layer = Model.create(job, 4, 2, true, "transparent")
app.sprite, app.layer = sprite, layer
Edit.insert(sprite, layer, 1, "AAB", 0, 0, "#ffffffff", "#00000000")
local id = Model.meta(layer).fontProfileId
local image = layer:cel(1).image:clone()
local flipped = Profile.orientedTile(sprite, id, "A", "#ff0000ff", "#00000000", pc.TILE_XFLIP)
image:drawPixel(1, 0, flipped)
layer:cel(1).image = image
app.command.NewFrame({ content = "cellinked" })
assert(layer:cel(1).image.id == layer:cel(2).image.id)
local before = #layer.tileset
local result = Used.new(sprite, layer):finish()
assert(result.invalid == 0 and #result.entries == 3)
assert(
  result.entries[1].count == 2 and result.entries[1].glyph == "A" and result.entries[1].flags == 0
)
assert(
  result.entries[2].glyph == "A"
    and result.entries[2].flags == pc.TILE_XFLIP
    and result.entries[2].count == 2
)
assert(result.entries[3].glyph == "B" and result.entries[3].count == 2)
assert(#layer.tileset == before)
local one = Used.new(sprite, layer, 1):finish()
assert(#one.entries == 3 and one.entries[1].count == 1)
layer:cel(2).position = Point(-8, 0)
local shifted = Used.new(sprite, layer):finish()
assert(
  shifted.entries[1].glyph == "A"
    and shifted.entries[1].flags == pc.TILE_XFLIP
    and shifted.entries[1].count == 2
)
sprite.width = 9
layer.isVisible, layer.isEditable = false, false
local cropped = Used.new(sprite, layer, 1):finish()
assert(
  #cropped.entries == 2
    and cropped.entries[1].glyph == "A"
    and cropped.entries[1].flags == pc.TILE_XFLIP
    and cropped.entries[2].glyph == "B"
)
layer.isVisible, layer.isEditable = true, true
controller.panel = { data = { glyphView = "Used: current frame" } }
app.frame = sprite.frames[1]
controller.drawing:panelOpened(false)
controller:tickUsed()
controller:tickUsed()
while controller.used.task do
  controller:tickUsed()
end
assert(controller.used.frame == 1 and controller.used.result)
local selectionResult = controller.used.result
local selectionGeneration = controller.used.generation
local tilesBeforeSelection = #layer.tileset
controller.browser:setProfile(Profile.index(sprite, id))
controller.browser:setUsed(selectionResult)
controller.browser:setQuery("", "All characters")
controller.browser:layout(220, 120)
local selectionGrid = controller.browser:geometry()
controller.browser:handleMouseDown({
  x = selectionGrid.x + 1,
  y = selectionGrid.y + 1,
  button = MouseButton.LEFT,
})
controller.drawing:persist()
assert(
  #layer.tileset > tilesBeforeSelection,
  "Selection should prepare a previously unused color variant"
)
assert(
  controller.used.result == selectionResult
    and not controller.used.stale
    and controller.used.generation == selectionGeneration,
  "Selecting a used glyph must not restart the scan"
)
local selected = controller.drawing:snapshot()
assert(
  Profile.index(sprite, id).variants[require("src.core.util").key(
    selected.glyph,
    selected.fg,
    selected.bg,
    selected.flags
  )],
  "Prepared stamp must remain indexed"
)
controller.browser:handleMouseDown({
  x = selectionGrid.x + 1,
  y = selectionGrid.y + 1,
  button = MouseButton.RIGHT,
})
controller.drawing:persist()
assert(
  controller.used.result == selectionResult and not controller.used.stale,
  "Secondary selection must not restart the scan"
)
app.frame = sprite.frames[2]
controller:tickUsed()
assert(controller.used.frame == 2 and controller.used.result ~= selectionResult)
controller:closeUsed()
controller.panel = nil
sprite:close()
controller:close()
print("PASS used glyph counts and linked frames")

-- Rectangular cells keep baked diagonal orientations distinct, aggregate colors,
-- and report corrupt references without preparing tiles.
local rectangularJob = controller.library
  :job({ kind = "bundled", id = "atascii" }, {
    pixelSize = 8,
    cellWidth = 8,
    cellHeight = 16,
    characters = "A",
  })
  :finish()
local rect, text = Model.create(rectangularJob, 12, 1, true, "transparent")
app.sprite, app.layer = rect, text
local profile = Model.meta(text).fontProfileId
local cells = Image(12, 1, ColorMode.TILEMAP)
for bits = 0, 7 do
  local flags = (bits & 1 ~= 0 and pc.TILE_XFLIP or 0)
    | (bits & 2 ~= 0 and pc.TILE_YFLIP or 0)
    | (bits & 4 ~= 0 and pc.TILE_DFLIP or 0)
  cells:drawPixel(
    bits,
    0,
    Profile.orientedTile(rect, profile, "A", "#ffffffff", "#00000000", flags)
  )
end
cells:drawPixel(8, 0, Profile.orientedTile(rect, profile, "A", "#ff0000ff", "#00000000", 0))
-- Index zero stays empty even when it has transform flags.
cells:drawPixel(9, 0, pc.tile(0, pc.TILE_XFLIP))
rect:newCel(text, 1, cells, Point(0, 0))
local unused = Profile.orientedTile(rect, profile, "A", "#00ff00ff", "#00000000", 0)
local tileCount = #text.tileset
local all = Used.new(rect, text):finish()
assert(#all.entries == 8 and all.invalid == 0 and all.entries[1].count == 2)
local colors = 0
for _, color in pairs(all.entries[1].colors) do
  colors = colors + 1
  assert(color.count == 1)
end
assert(colors == 2 and #text.tileset == tileCount)
local Transforms = require("src.document.transforms")
local render = Image(rect.width, rect.height, ColorMode.RGB)
render:drawSprite(rect, 1)
local mask = Profile.index(rect, profile).glyphs.A.tile.image
for bits = 0, 7 do
  local flags = (bits & 1 ~= 0 and pc.TILE_XFLIP or 0)
    | (bits & 2 ~= 0 and pc.TILE_YFLIP or 0)
    | (bits & 4 ~= 0 and pc.TILE_DFLIP or 0)
  local preview = Profile.colorize(Transforms.renderMask(mask, flags), "#ffffffff", "#00000000")
  for y = 0, 15 do
    for x = 0, 7 do
      assert(
        render:getPixel(bits * 8 + x, y) == preview:getPixel(x, y),
        "Rectangular preview differs from artwork"
      )
    end
  end
end
for i, entry in ipairs(all.entries) do
  if i > 1 then
    assert(entry.count == 1)
  end
end
-- Missing characters retain their identity even when their fallback mask is blank.
local missingGlyph = utf8.char(0x1f984)
Profile.ensureCharacters(rect, profile, { missingGlyph })
cells:drawPixel(
  11,
  0,
  Profile.orientedTile(rect, profile, missingGlyph, "#ffffffff", "#00000000", 0)
)
text:cel(1).image = cells
local withFallback = Used.new(rect, text):finish()
local foundFallback = false
for _, entry in ipairs(withFallback.entries) do
  if entry.glyph == missingGlyph then
    foundFallback = true
  end
end
assert(foundFallback and withFallback.invalid == 0)
cells:drawPixel(11, 0, 0)
text:cel(1).image = cells
-- A native flip composes with baked orientation and joins the same group.
local diagonal = Profile.orientedTile(rect, profile, "A", "#ffffffff", "#00000000", pc.TILE_DFLIP)
cells:drawPixel(10, 0, pc.tile(pc.tileI(diagonal), pc.TILE_XFLIP))
text:cel(1).image = cells
local composed = Used.new(rect, text):finish()
local foundComposed = false
for _, entry in ipairs(composed.entries) do
  if entry.flags == (pc.TILE_DFLIP ~ pc.TILE_XFLIP) then
    assert(entry.count == 2)
    foundComposed = true
  end
end
assert(foundComposed and composed.invalid == 0)
-- Corrupt metadata makes referenced cells incomplete, without affecting other entries.
local tile = text.tileset:tile(pc.tileI(diagonal))
local savedMetadata = Model.meta(tile)
local brokenMetadata = Model.meta(tile)
brokenMetadata.imageHash = "invalid"
Model.setMeta(tile, brokenMetadata)
assert(Used.new(rect, text):finish().invalid == 2)
Model.setMeta(tile, savedMetadata)
-- A foreign tile reference is an incomplete result, not a new glyph.
cells:drawPixel(10, 0, pc.tile(#text.tileset + 20, 0))
text:cel(1).image = cells
local incomplete = Used.new(rect, text):finish()
assert(incomplete.invalid == 1 and #incomplete.entries == 8)
-- Native diagonal transforms on rectangular cells are unsupported.
cells:drawPixel(10, 0, pc.tile(pc.tileI(unused), pc.TILE_DFLIP))
text:cel(1).image = cells
assert(Used.new(rect, text):finish().invalid == 1)
-- Other text fonts and raster layers do not contribute to this layer's counts.
local otherJob = controller.library
  :job({ kind = "bundled", id = "cpc464" }, {
    pixelSize = 8,
    cellWidth = 8,
    cellHeight = 16,
    characters = "B",
  })
  :finish()
local otherId = Profile.install(rect, otherJob, true)
local otherLayer = Model.addLayer(rect, otherId, "Other font")
Edit.insert(rect, otherLayer, 1, "BBB", 0, 0, "#ffffffff", "#00000000")
local raster = rect:newLayer()
rect:newCel(raster, 1, Image(8, 16, ColorMode.RGB), Point(0, 0))
local scoped = Used.new(rect, text):finish()
assert(#scoped.entries == 8 and scoped.invalid == 1)
rect:deleteLayer(otherLayer)
rect:deleteLayer(raster)
app.layer = text
-- The panel scan invalidates on edits and cancels stale work on site changes.
controller.panel = { data = { glyphView = "Used: all frames" } }
controller:tickUsed()
controller:tickUsed()
while controller.used.task do
  controller:tickUsed()
end
assert(controller.used.result and controller.used.result.invalid == 1)
local oldGeneration = controller.used.generation
local previousResult = controller.used.result
controller.drawing:withSuppression(function()
  app.transaction("Test used glyph refresh", function()
    local changed = text:cel(1).image:clone()
    changed:drawPixel(10, 0, 0)
    text:cel(1).image = changed
  end)
end)
assert(
  controller.used.generation > oldGeneration
    and controller.used.result == previousResult
    and controller.used.stale
)
controller:tickUsed()
controller:tickUsed()
while controller.used.task do
  controller:tickUsed()
end
assert(controller.used.result and controller.used.result.invalid == 0)
app.undo()
controller:tickUsed()
controller:tickUsed()
while controller.used.task do
  controller:tickUsed()
end
assert(controller.used.result and controller.used.result.invalid == 1)
app.redo()
controller:tickUsed()
controller:tickUsed()
while controller.used.task do
  controller:tickUsed()
end
assert(controller.used.result and controller.used.result.invalid == 0)
local Browser = require("src.ui.glyph_browser")
local clicked, tip
local browser = Browser.new({
  gridCellSize = 24,
  select = function(glyph, button, flags)
    clicked = { glyph = glyph, button = button, flags = flags }
  end,
  changed = function() end,
  tooltip = function(message)
    tip = message
  end,
})
browser:setProfile(Profile.index(rect, profile))
browser:setUsed(controller.used.result)
browser:setQuery("", "All characters")
local context = {
  width = 220,
  height = 120,
  blendMode = BlendMode.SRC_OVER,
  color = Color({ r = 1, g = 2, b = 3, a = 255 }),
  theme = {
    color = {
      editor_face = Color({ r = 0, g = 0, b = 0, a = 255 }),
      window_face = Color({ r = 0, g = 0, b = 0, a = 255 }),
      disabled = Color({ r = 120, g = 120, b = 120, a = 255 }),
      text = Color({ r = 255, g = 255, b = 255, a = 255 }),
      selected = Color({ r = 255, g = 255, b = 255, a = 255 }),
    },
  },
  glyphs = 0,
  counts = 0,
}
function context:measureText(value)
  return { width = #value * 4, height = 8 }
end
function context:fillText() end
function context:drawThemeRect() end
function context:fillRect() end
function context:strokeRect() end
function context:save()
  self.savedBlend, self.savedColor = self.blendMode, self.color
end
function context:restore()
  self.blendMode, self.color = self.savedBlend, self.savedColor
end
function context:drawImage(image, x, y)
  if type(x) == "number" then
    assert(self.blendMode == BlendMode.DIFFERENCE)
    local preview = assert(self.lastPreview)
    assert(
      x > preview.x
        and y > preview.y
        and x + image.width < preview.x + preview.width
        and y + image.height < preview.y + preview.height,
      "Count overlay must fit inside the glyph preview"
    )
    local transparent, opaque = false, false
    for y = 0, image.height - 1 do
      for col = 0, image.width - 1 do
        if pc.rgbaA(image:getPixel(col, y)) == 0 then
          transparent = true
        else
          opaque = true
        end
      end
    end
    assert(transparent and opaque, "Count overlay must have a transparent background")
    self.counts = self.counts + 1
  else
    assert(self.blendMode == BlendMode.SRC_OVER, "Count blend leaked into a glyph preview")
    self.lastPreview = y
    self.glyphs = self.glyphs + 1
  end
end
browser:paint({ context = context }, {
  fg = "#ffffffff",
  bg = "#00000000",
  flags = 0,
  bgFlags = 0,
  glyph = "A",
  bgGlyph = "A",
  missingPrimary = true,
})
assert(context.glyphs == 8 and context.counts == 8 and context.blendMode == BlendMode.SRC_OVER)
local firstEntry = controller.used.result.entries[1]
firstEntry.count = 36
for _, cellSize in ipairs({ 12, 20, 28, 36 }) do
  browser:setGridCellSize(cellSize)
  context.glyphs, context.counts = 0, 0
  browser:paint({ context = context }, {
    fg = "#ffffffff",
    bg = "#00000000",
    flags = 0,
    bgFlags = 0,
    glyph = "A",
    bgGlyph = "A",
    missingPrimary = true,
  })
  assert(context.glyphs == 8 and context.blendMode == BlendMode.SRC_OVER)
end
firstEntry.count = 2
browser:setGridCellSize(20)
browser:layout(220, 120)
local grid = browser:geometry()
local first = browser:glyphAt(grid.x + 1, grid.y + 1)
assert(first and first.glyph == "A" and first.count == 2)
browser:handleMouseDown({ x = grid.x + 1, y = grid.y + 1, button = MouseButton.RIGHT })
assert(
  clicked.glyph == "A" and clicked.button == MouseButton.RIGHT and clicked.flags == first.flags
)
browser:handleMouseMove({ x = grid.x + 1, y = grid.y + 1 })
assert(tip and tip:find("2", 1, true) and not tip:find("U+", 1, true))
local info = browser:information({ glyph = "A", flags = 0, bgFlags = 0 })
assert(not info:find("U+", 1, true))
browser:setQuery("U+0041", "All characters")
assert(#browser:keys() == 8)
browser:setQuery("U+0042", "All characters")
assert(#browser:keys() == 0)
-- A result completed by an invalidated task must never be published.
local lastCompleteResult = controller.used.result
local discarded = false
controller.used.taskGeneration = controller.used.generation
controller.used.task = {
  result = { entries = { { glyph = "stale" } }, invalid = 0 },
  step = function()
    controller:invalidateUsed()
    return true
  end,
  cancel = function()
    discarded = true
  end,
}
controller:tickUsed()
assert(discarded and controller.used.stale and controller.used.result == lastCompleteResult)
local canceled = false
controller.used.task = {
  cancel = function()
    canceled = true
  end,
}
controller.panel.data.glyphView = "All characters"
controller:tickUsed()
assert(canceled and not controller.used)
controller.panel = nil
local path = app.fs.joinPath(app.fs.tempPath, "asemode-used-" .. tostring(Uuid()) .. ".aseprite")
rect:saveAs(path)
rect:close()
local reopened = assert(app.open(path))
local reopenedLayer
for _, candidate in ipairs(Model.layers(reopened)) do
  if Model.layerManaged(candidate) then
    reopenedLayer = candidate
  end
end
assert(reopenedLayer)
local restored = Used.new(reopened, reopenedLayer):finish()
assert(restored.invalid == 0 and #restored.entries == 8 and restored.entries[1].count == 2)
reopened.width, reopened.height = 1024, 2048
local large = Image(128, 128, ColorMode.TILEMAP)
large:clear(reopenedLayer:cel(1).image:getPixel(0, 0))
reopenedLayer:cel(1).image = large
reopenedLayer:cel(1).position = Point(0, 0)
local canceledTask = Used.new(reopened, reopenedLayer)
assert(not canceledTask:step(0))
canceledTask:cancel()
assert(canceledTask.canceled and not canceledTask.result)
local start = os.clock()
local largeResult = Used.new(reopened, reopenedLayer):finish()
assert(#largeResult.entries == 1 and largeResult.entries[1].count == 128 * 128)
print(string.format("PASS scanned 16384 cells in %.3f seconds", os.clock() - start))
reopened:close()
os.remove(path)
print("PASS rectangular transforms, color aggregation, invalid cells, and refresh")
