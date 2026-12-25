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
local alternateJob = controller.library
  :job({ kind = "bundled", id = "bescii" }, {
    pixelSize = 8,
    cellWidth = 8,
    cellHeight = 8,
    characters = "AB",
  })
  :finish()
local alternateId = Profile.install(sprite, alternateJob, true)
Edit.replaceCelFont(sprite, layer, 2, alternateId)
assert(Model.celProfileId(sprite, layer, 1) == id)
assert(Model.celProfileId(sprite, layer, 2) == alternateId)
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

-- Canonical mask validation must stay isolated when profiles share a glyph key.
local sharedGlyphSprite, sharedGlyphLayer = Model.create(job, 2, 1, true, "transparent")
app.sprite, app.layer = sharedGlyphSprite, sharedGlyphLayer
Edit.insert(sharedGlyphSprite, sharedGlyphLayer, 1, "A", 0, 0, "#ffffffff", "#00000000")
app.command.NewFrame({ content = "empty" })
local sharedGlyphProfile = Profile.install(sharedGlyphSprite, alternateJob, true)
Edit.replaceCelFont(sharedGlyphSprite, sharedGlyphLayer, 2, sharedGlyphProfile)
Edit.insert(sharedGlyphSprite, sharedGlyphLayer, 2, "A", 0, 0, "#ffffffff", "#00000000")
local sharedGlyphMask = Profile.index(sharedGlyphSprite, sharedGlyphProfile).glyphs.A.tile
local corruptMask = sharedGlyphMask.image:clone()
corruptMask:drawPixel(0, 0, pc.rgba(1, 2, 3, 255))
sharedGlyphMask.image = corruptMask
local sharedGlyphScan = Used.new(sharedGlyphSprite, sharedGlyphLayer):finish()
local damagedProfileScan = Used.new(sharedGlyphSprite, sharedGlyphLayer, 2):finish()
assert(
  sharedGlyphScan.invalid == 1 and damagedProfileScan.invalid == 1,
  "all-frame mask validation must detect damage in a second profile with the same glyph"
)
sharedGlyphSprite:close()
Profile.invalidate()
app.sprite, app.layer, app.frame = sprite, layer, sprite.frames[1]

local secondFrame = Used.new(sprite, layer, 2):finish()
assert(secondFrame.invalid == 0 and #secondFrame.entries == 3)
local one = Used.new(sprite, layer, 1):finish()
assert(#one.entries == 3 and one.entries[1].count == 1)
layer:cel(2).position = Point(-8, 0)
local shifted = Used.new(sprite, layer):finish()
assert(
  shifted.entries[1].glyph == "A"
    and shifted.entries[1].flags == pc.TILE_XFLIP
    and shifted.entries[1].count == 2
)
layer:cel(1).position = Point(-8, 0)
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
controller.panel = { data = { group = "Most used: current frame" } }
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
  Profile.paintVariants(Profile.index(sprite, id))[require("src.core.util").key(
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
print("PASS used glyph counts and multi-font frames")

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
controller.panel = { data = { group = "Most used: all frames" } }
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
    self.counts = self.counts + 1
  else
    assert(self.blendMode == BlendMode.SRC_OVER, "Unexpected blend mode on glyph preview")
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
assert(context.glyphs == 8 and context.counts == 0 and context.blendMode == BlendMode.SRC_OVER)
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
  assert(context.glyphs == 8 and context.counts == 0 and context.blendMode == BlendMode.SRC_OVER)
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
controller.panel.data.group = "All characters"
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

-- Configurable orientation & color awareness for Most used and Recently used.
local viewCtrl = Controller.new({ preferences = {} })
local viewJob = viewCtrl.library
  :job({ kind = "bundled", id = "atascii" }, {
    pixelSize = 8,
    cellWidth = 8,
    cellHeight = 8,
    characters = "AB",
  })
  :finish()
local viewSprite, viewLayer = Model.create(viewJob, 4, 2, true, "transparent")
app.sprite, app.layer = viewSprite, viewLayer
local viewProfileId = Model.meta(viewLayer).fontProfileId
local celImg = Image(4, 2, ColorMode.TILEMAP)
celImg:drawPixel(
  0,
  0,
  Profile.orientedTile(viewSprite, viewProfileId, "A", "#ffffffff", "#00000000", 0)
)
celImg:drawPixel(
  1,
  0,
  Profile.orientedTile(viewSprite, viewProfileId, "A", "#ff0000ff", "#001122ff", pc.TILE_XFLIP)
)
celImg:drawPixel(
  2,
  0,
  Profile.orientedTile(viewSprite, viewProfileId, "A", "#00ff00ff", "#334455ff", 0)
)
viewSprite:newCel(viewLayer, 1, celImg, Point(0, 0))

viewCtrl.panel = {
  data = { group = "Most used: all frames", search = "" },
  modify = function() end,
  repaint = function() end,
}
viewCtrl.drawing:panelOpened(false)
viewCtrl:tickUsed()
while viewCtrl.used.task do
  viewCtrl:tickUsed()
end
local initialGen = viewCtrl.used.generation
local initialRes = viewCtrl.used.result

-- Character-only mode collapses all 3 cells of "A" into 1 entry without rescanning.
viewCtrl:setGlyphViewSetting("usedOrientation", false)
viewCtrl:setGlyphViewSetting("usedColors", false)
assert(viewCtrl.used.generation == initialGen and viewCtrl.used.result == initialRes)
assert(#viewCtrl.browser:keys() == 1 and viewCtrl.browser:keys()[1].count == 3)

-- Full stamp mode separates all 3 oriented+colored variants without rescanning.
viewCtrl:setGlyphViewSetting("usedOrientation", true)
viewCtrl:setGlyphViewSetting("usedColors", true)
assert(viewCtrl.used.generation == initialGen and viewCtrl.used.result == initialRes)
local fullEntries = viewCtrl.browser:keys()
assert(#fullEntries == 3)

-- Find the green/0 and red/XFLIP entries and verify independent left vs. right color restoration.
viewCtrl.browser:layout(220, 120)
local vGrid = viewCtrl.browser:geometry()
local redIdx, greenIdx
for i, entry in ipairs(fullEntries) do
  if entry.fg == "#ff0000ff" then
    redIdx = i
  elseif entry.fg == "#00ff00ff" then
    greenIdx = i
  end
end
assert(redIdx and greenIdx)
local function clickEntry(idx, button)
  local col = (idx - 1) % vGrid.columns
  local row = (idx - 1) // vGrid.columns
  viewCtrl.browser:handleMouseDown({
    x = vGrid.x + col * 20 + 2,
    y = vGrid.y + row * 20 + 2,
    button = button,
  })
end

clickEntry(greenIdx, MouseButton.LEFT)
local snapAfterLeft = viewCtrl.drawing:snapshot()
assert(
  snapAfterLeft.glyph == "A"
    and snapAfterLeft.flags == 0
    and snapAfterLeft.fg == "#00ff00ff"
    and snapAfterLeft.bg == "#334455ff"
)
assert(viewCtrl.used.generation == initialGen and not viewCtrl.used.stale)

clickEntry(redIdx, MouseButton.RIGHT)
local snapAfterRight = viewCtrl.drawing:snapshot()
-- Secondary adopts red/XFLIP while primary stays green/0!
assert(
  snapAfterRight.bgGlyph == "A"
    and snapAfterRight.bgFlags == pc.TILE_XFLIP
    and snapAfterRight.secondaryFg == "#ff0000ff"
    and snapAfterRight.secondaryBg == "#001122ff"
)
assert(
  snapAfterRight.glyph == "A"
    and snapAfterRight.flags == 0
    and snapAfterRight.fg == "#00ff00ff"
    and snapAfterRight.bg == "#334455ff"
)
assert(viewCtrl.used.generation == initialGen and not viewCtrl.used.stale)

-- Recently used records ONLY stamps actually drawn to the canvas (never mere selections,
-- rotations, color changes, or non-drawing commands), and works reliably after clearing.
local RecentHistory = require("src.session.recent_history")
viewCtrl:clearRecentHistory()
assert(#RecentHistory.read(viewCtrl.plugin.preferences) == 0)

-- Selecting a glyph and rotating it before painting must NOT add anything to Recently used,
-- and must NOT invalidate the active Most used scan.
viewCtrl.drawing:selectGlyph(MouseButton.LEFT, "B", 0, "#aabbccff", "#112233ff")
viewCtrl.drawing:runAction("rotateClockwise", MouseButton.LEFT)
viewCtrl.drawing:runAction("rotateClockwise", MouseButton.LEFT)
assert(#RecentHistory.read(viewCtrl.plugin.preferences) == 0)
assert(viewCtrl.used.generation == initialGen and not viewCtrl.used.stale)

-- Painting the rotated B stamp to the canvas records it into Recently used.
app.transaction("Paint cell", function()
  local painted = viewLayer:cel(1).image:clone()
  painted:drawPixel(3, 0, app.fgTile)
  viewLayer:cel(1).image = painted
end)
local afterFirstDraw = RecentHistory.read(viewCtrl.plugin.preferences)
assert(
  #afterFirstDraw == 1
    and afterFirstDraw[1].glyph == "B"
    and afterFirstDraw[1].flags == (pc.TILE_XFLIP | pc.TILE_YFLIP)
    and afterFirstDraw[1].fg == "#aabbccff"
    and afterFirstDraw[1].bg == "#112233ff"
)

-- Rotating again without painting does NOT add the new orientation to Recently used yet.
viewCtrl.drawing:runAction("rotateClockwise", MouseButton.LEFT)
assert(#RecentHistory.read(viewCtrl.plugin.preferences) == 1)

-- Painting the new orientation adds it while preserving the previously drawn orientation.
app.transaction("Paint second orientation", function()
  local painted = viewLayer:cel(1).image:clone()
  painted:drawPixel(3, 1, app.fgTile)
  viewLayer:cel(1).image = painted
end)
local preserved = RecentHistory.read(viewCtrl.plugin.preferences)
assert(
  #preserved == 2
    and preserved[1].flags == (pc.TILE_DFLIP | pc.TILE_YFLIP)
    and preserved[2].flags == (pc.TILE_XFLIP | pc.TILE_YFLIP)
)

-- Clearing recent history while viewing Recently used empties the view and allows subsequent
-- canvas draws to immediately land in Recently used.
viewCtrl.panel.data.group = "Recently used"
viewCtrl:setGlyphViewSetting("recentOrientation", true)
viewCtrl:setGlyphViewSetting("recentColors", true)
viewCtrl:refresh()
assert(#viewCtrl.browser:keys() == 2)

viewCtrl:clearRecentHistory()
assert(#RecentHistory.read(viewCtrl.plugin.preferences) == 0 and #viewCtrl.browser:keys() == 0)

-- Selecting a glyph after clearing still does NOT populate Recently used.
viewCtrl.drawing:selectGlyph(MouseButton.LEFT, "A", 0, "#ff0000ff", "#000000ff")
viewCtrl:refresh()
assert(#RecentHistory.read(viewCtrl.plugin.preferences) == 0 and #viewCtrl.browser:keys() == 0)

-- Drawing the active stamp onto the canvas immediately lands in Recently used.
app.transaction("Paint after clear", function()
  local painted = viewLayer:cel(1).image:clone()
  painted:drawPixel(0, 1, app.fgTile)
  viewLayer:cel(1).image = painted
end)
viewCtrl:refresh()
local afterClearDraw = viewCtrl.browser:keys()
assert(
  #afterClearDraw == 1
    and afterClearDraw[1].glyph == "A"
    and afterClearDraw[1].flags == 0
    and afterClearDraw[1].fg == "#ff0000ff"
    and afterClearDraw[1].bg == "#000000ff"
)

-- Rotate and paint a second orientation, then verify clicking inside Recently used keeps order fixed.
viewCtrl.drawing:runAction("rotateClockwise", MouseButton.LEFT)
app.transaction("Paint rotated A", function()
  local painted = viewLayer:cel(1).image:clone()
  painted:drawPixel(1, 1, app.fgTile)
  viewLayer:cel(1).image = painted
end)
viewCtrl:refresh()
local twoDrawn = viewCtrl.browser:keys()
assert(
  #twoDrawn == 2 and twoDrawn[1].flags == (pc.TILE_DFLIP | pc.TILE_XFLIP) and twoDrawn[2].flags == 0
)

viewCtrl.browser:layout(220, 120)
local recentGrid = viewCtrl.browser:geometry()
viewCtrl.browser:handleMouseDown({
  x = recentGrid.x + 22,
  y = recentGrid.y + 2,
  button = MouseButton.LEFT,
})
viewCtrl:refresh()
local afterClick = viewCtrl.browser:keys()
assert(
  #afterClick == 2
    and afterClick[1].flags == (pc.TILE_DFLIP | pc.TILE_XFLIP)
    and afterClick[2].flags == 0
)
assert(viewCtrl.drawing:snapshot().flags == 0)

viewCtrl:closeUsed()
viewCtrl.panel = nil
viewSprite:close()
viewCtrl:close()
print("PASS glyph view orientation and color awareness")

-- Use Aseprite's tool loop with distinct primary and secondary stamps.
local strokeCtrl = Controller.new({ preferences = {} })
local strokeSprite, strokeLayer = Model.create(viewJob, 12, 10, true, "transparent")
app.sprite, app.layer, app.tool = strokeSprite, strokeLayer, "pencil"
strokeCtrl:start()
strokeCtrl.panel = {
  data = { group = "Recently used", search = "" },
  modify = function() end,
  repaint = function() end,
}
strokeCtrl.drawing:panelOpened(false)
strokeCtrl:setGlyphViewSetting("recentOrientation", true)
strokeCtrl:setGlyphViewSetting("recentColors", true)
strokeCtrl:setGlyphViewSetting("usedOrientation", true)
strokeCtrl:setGlyphViewSetting("usedColors", true)
strokeCtrl.drawing:selectGlyph(MouseButton.LEFT, "A", 0, "#ffffffff", "#000000ff")
strokeCtrl.drawing:selectGlyph(MouseButton.RIGHT, "B", pc.TILE_XFLIP, "#22ee55ff", "#001122ff")
local function stroke(tool, button, points)
  app.tool = tool
  app.useTool({
    tool = tool,
    button = button,
    points = points,
    tilemapMode = TilemapMode.TILES,
    tilesetMode = TilesetMode.MANUAL,
  })
end
local function assertSecondary(entry)
  assert(
    entry.glyph == "B"
      and entry.flags == pc.TILE_XFLIP
      and entry.fg == "#22ee55ff"
      and entry.bg == "#001122ff"
  )
end
local function assertRecentSecondary()
  strokeCtrl:refresh()
  local entries = strokeCtrl.browser:keys()
  assert(#entries == 1, "Expected one recently used stamp")
  assertSecondary(entries[1])
end
assert(#RecentHistory.read(strokeCtrl.plugin.preferences) == 0)

-- The first secondary stroke creates an offset cel. The next expands it up and left.
stroke("pencil", MouseButton.RIGHT, { Point(26, 26), Point(42, 26) })
assert(strokeLayer:cel(1).position == Point(24, 24))
assertRecentSecondary()
strokeCtrl:clearRecentHistory()
local previousIndex, previousPaintVariants = Profile.index, Profile.paintVariants
local glyphLookups, paintLookups = 0, 0
rawset(Profile, "index", function(...)
  glyphLookups = glyphLookups + 1
  return previousIndex(...)
end)
rawset(Profile, "paintVariants", function(...)
  paintLookups = paintLookups + 1
  return previousPaintVariants(...)
end)
stroke("pencil", MouseButton.RIGHT, { Point(10, 10) })
strokeCtrl.drawing:tick(false)
assert(
  glyphLookups == 0,
  "A steady-state stroke and background tick should only check the font binding"
)
assert(strokeLayer:cel(1).position == Point(8, 8))
assertRecentSecondary()
assert(paintLookups == 0, "A stroke and panel refresh should skip the paint-variant lookup")
rawset(Profile, "index", previousIndex)
rawset(Profile, "paintVariants", previousPaintVariants)

-- Both Most used groups count the secondary cells and restore their drawn metadata.
local function assertUsage(group, count)
  strokeCtrl.panel.data.group = group
  strokeCtrl:tickUsed()
  while strokeCtrl.used.task do
    strokeCtrl:tickUsed()
  end
  strokeCtrl:refresh()
  local entries = strokeCtrl.browser:keys()
  assert(#entries == 1 and entries[1].count == count, group)
  assertSecondary(entries[1])
end
assertUsage("Most used: current frame", 4)
assertUsage("Most used: all frames", 4)
app.frame = strokeSprite:newEmptyFrame()
stroke("pencil", MouseButton.RIGHT, { Point(10, 10) })
assertUsage("Most used: current frame", 1)
assertUsage("Most used: all frames", 5)

-- A stationary primary tile at the release corner must not outrank a drawn secondary ellipse.
strokeCtrl.panel.data.group = "Recently used"
for _, tool in ipairs({ "ellipse", "filled_ellipse" }) do
  app.frame = strokeSprite:newEmptyFrame()
  stroke("pencil", MouseButton.LEFT, { Point(66, 50) })
  strokeCtrl:clearRecentHistory()
  stroke(tool, MouseButton.RIGHT, { Point(18, 18), Point(66, 50) })
  local cel = strokeLayer:cel(app.frame)
  local x, y = (66 - cel.position.x) // 8, (50 - cel.position.y) // 8
  assert(cel.image:getPixel(x, y) == app.fgTile, "Expected an untouched primary corner")
  assertRecentSecondary()
end

-- Erasing and undoing a stroke remain outside recent history, even after it is cleared.
strokeCtrl.drawing:persist()
strokeCtrl:clearRecentHistory()
local function cornerTile()
  local cel = strokeLayer:cel(app.frame)
  return cel.image:getPixel((66 - cel.position.x) // 8, (50 - cel.position.y) // 8)
end
local primaryTile = app.fgTile
stroke("eraser", MouseButton.LEFT, { Point(66, 50) })
assert(pc.tileI(cornerTile()) == 0)
app.tool = "pencil"
app.command.Undo()
assert(cornerTile() == primaryTile)
app.command.Redo()
assert(pc.tileI(cornerTile()) == 0)
assert(#RecentHistory.read(strokeCtrl.plugin.preferences) == 0)

-- A glyph-only replacement records the changed blue cells once and skips the red A.
app.frame = strokeSprite:newEmptyFrame()
local profileId = Model.meta(strokeLayer).fontProfileId
local redA = Profile.orientedTile(strokeSprite, profileId, "A", "#ee2222ff", "#000000ff", 0)
local blueB = Profile.orientedTile(strokeSprite, profileId, "B", "#4499eeff", "#000000ff", 0)
local beforeReplace = Image(3, 1, ColorMode.TILEMAP)
beforeReplace:drawPixel(0, 0, redA)
beforeReplace:drawPixel(1, 0, blueB)
beforeReplace:drawPixel(2, 0, blueB)
strokeSprite:newCel(strokeLayer, app.frame, beforeReplace, Point(0, 0))
strokeSprite.selection:select(Rectangle(0, 0, 24, 8))
strokeCtrl:clearRecentHistory()
local changedCount, changedTiles
strokeCtrl.drawing:withSuppression(function()
  changedCount, changedTiles = Edit.recolor(strokeSprite, strokeLayer, app.frame, nil, nil, "A", 0)
end)
local replaced = strokeLayer:cel(app.frame).image
assert(changedCount == 2 and #changedTiles == 1)
assert(replaced:getPixel(0, 0) == redA and replaced:getPixel(1, 0) == changedTiles[1])
strokeCtrl.drawing:recordDrawnTiles(strokeLayer, changedTiles)
local recent = RecentHistory.read(strokeCtrl.plugin.preferences)
assert(#recent == 1 and recent[1].glyph == "A" and recent[1].fg == "#4499eeff")
local count, tiles = Edit.recolor(strokeSprite, strokeLayer, app.frame, nil, nil, "A", 0)
assert(count == 0 and #tiles == 0, "Replacing an already-matching selection changes no tiles")
local colorCount, colorTiles =
  Edit.recolor(strokeSprite, strokeLayer, app.frame, "#00ff88ff", nil, nil, nil)
assert(colorCount == 3 and colorTiles == nil, "Color-only replacement must not collect tiles")
strokeCtrl:close()
strokeSprite:close()
print("PASS secondary strokes in Recently used and both Most used scopes")
