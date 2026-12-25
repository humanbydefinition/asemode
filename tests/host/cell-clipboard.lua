local root = assert(app.params.root)
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
local Controller = require("src.ui.controller")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Edit = require("src.document.edit")
local Clipboard = require("src.document.clipboard")
local Validate = require("src.document.validate")
local Snapshot = require("src.document.snapshot")
local controller = Controller.new({ preferences = {} })
controller:start()
local function job(chars, w, h, font, pixelSize)
  return controller.library
    :job({ kind = "bundled", id = font or "atascii" }, {
      pixelSize = pixelSize or 8,
      cellWidth = w,
      cellHeight = h,
      characters = chars,
    })
    :finish()
end
for _, size in ipairs({ { 8, 8 }, { 8, 16 } }) do
  local source, layer = Model.create(job("AB", size[1], size[2]), 4, 3, true, "transparent")
  app.sprite, app.layer = source, layer
  Edit.insert(source, layer, 1, "ABA", 0, 0, "#ffffffff", "#000000ff")
  local sourceImage = layer:cel(1).image:clone()
  local sourceMeta = Profile.decode(layer, sourceImage:getPixel(0, 0))
  sourceImage:drawPixel(
    0,
    0,
    Profile.orientedTile(
      source,
      Model.meta(layer).fontProfileId,
      sourceMeta.glyphKey,
      sourceMeta.foregroundRGBA,
      sourceMeta.backgroundRGBA,
      app.pixelColor.TILE_XFLIP
    )
  )
  layer:cel(1).image = sourceImage
  local selected = Selection(Rectangle(0, 0, size[1] * 2, size[2]))
  local copied = Clipboard.copy(source, layer, 1, selected)
  assert(#copied.cells == 2)
  source.selection = selected
  controller.document:copyCells()
  local captured = Clipboard.copy(source, layer, 1, source.selection)
  assert(#captured.cells == 2 and captured.cells[2].glyph == "B", "workflow source changed")
  local shared = Model.addLayer(source, Model.meta(layer).fontProfileId, "Shared font")
  app.sprite, app.layer = source, shared
  local sameSprite = Clipboard.prepare(source, shared, 1, nil, copied)
  controller.drawing:withSuppression(function()
    Clipboard.apply(sameSprite)
  end)
  assert(Profile.decode(shared, shared:cel(1).image:getPixel(1, 0)).glyphKey == "B")
  local holes = Selection(Rectangle(0, 0, size[1] * 3, size[2]))
  holes:subtract(Rectangle(size[1], 0, size[1], size[2]))
  local sparse = Clipboard.copy(source, layer, 1, holes)
  assert(#sparse.cells == 2 and sparse.cells[2].col == 2)
  local subDisconnected = Selection(Rectangle(0, 0, 1, 1))
  subDisconnected:add(Rectangle(size[1] * 2, 0, 1, 1))
  local subSparse = Clipboard.copy(source, layer, 1, subDisconnected)
  assert(
    #subSparse.cells == 2
      and subSparse.cells[1].col == 0
      and subSparse.cells[1].glyph == "A"
      and subSparse.cells[2].col == 2
      and subSparse.cells[2].glyph == "A",
    "disconnected sub-cell copy should only capture intersecting cells"
  )
  local sparsePaste = Clipboard.prepare(source, shared, 1, nil, sparse)
  controller.drawing:withSuppression(function()
    Clipboard.apply(sparsePaste)
  end)
  assert(Profile.decode(shared, shared:cel(1).image:getPixel(1, 0)).glyphKey == "B")
  assert(Profile.decode(shared, shared:cel(1).image:getPixel(2, 0)).glyphKey == "A")
  assert(#Validate.run(source) == 0)
  local target, targetLayer =
    Model.create(job("A", size[1], size[2], "bescii"), 4, 3, true, "transparent")
  app.sprite, app.layer = target, targetLayer
  source:close()
  controller.drawing:ensureActive()
  controller.drawing:flush()
  local destination = Selection(Rectangle(size[1], size[2], size[1], size[2]))
  local prepared = Clipboard.prepare(target, targetLayer, 1, destination, copied)
  assert(prepared.missing == 0, "supported B was incorrectly marked missing")
  controller.drawing:withSuppression(function()
    Clipboard.apply(prepared)
  end)
  local cel = assert(targetLayer:cel(1))
  local a, flags = Profile.decode(targetLayer, cel.image:getPixel(1, 1))
  local b = Profile.decode(targetLayer, cel.image:getPixel(2, 1))
  assert(a.glyphKey == "A" and b.glyphKey == "B", "wrong glyphs pasted")
  assert(flags == app.pixelColor.TILE_XFLIP, "orientation was not preserved")
  assert(#Validate.run(target) == 0)
  Snapshot.capture(target, { targetLayer }, 1)
  app.undo()
  assert(app.sprite == target, "undo switched sprite")
  assert(
    not targetLayer:cel(1) or app.pixelColor.tileI(targetLayer:cel(1).image:getPixel(1, 1)) == 0
  )
  app.redo()
  assert(app.sprite == target, "redo switched sprite")
  assert(#Validate.run(target) == 0)
  assert(
    Profile.index(target, Model.meta(targetLayer).fontProfileId).glyphs.B.meta.renderFallback == nil
  )
  local edgeSelection = Selection(Rectangle(size[1] * 3, size[2], size[1], size[2]))
  local clipped = Clipboard.prepare(target, targetLayer, 1, edgeSelection, copied)
  assert(#clipped.writes == 1 and clipped.writes[1].col == 3 and clipped.writes[1].glyph == "A")
  controller.drawing:withSuppression(function()
    Clipboard.apply(clipped)
  end)
  assert(Profile.decode(targetLayer, targetLayer:cel(1).image:getPixel(3, 1)).glyphKey == "A")
  assert(#Validate.run(target) == 0)
  local missingCopy = {
    col = 0,
    row = 0,
    cells = {
      { col = 0, row = 0, glyph = "🦄", fg = "#ffffffff", bg = "#000000ff", flags = 0 },
    },
  }
  local missing = Clipboard.prepare(target, targetLayer, 1, nil, missingCopy)
  assert(missing.missing == 1 and missing.writes[1].glyph == " ")
  controller.drawing:withSuppression(function()
    Clipboard.apply(missing)
  end)
  assert(Profile.decode(targetLayer, targetLayer:cel(1).image:getPixel(0, 0)).glyphKey == " ")
  assert(#Validate.run(target) == 0)
  target.selection = Selection(Rectangle(0, size[2] * 2, size[1], size[2]))
  controller.document:pasteCells()
  assert(Profile.decode(targetLayer, targetLayer:cel(1).image:getPixel(0, 2)).glyphKey == "A")
  local actualB = Profile.decode(targetLayer, targetLayer:cel(1).image:getPixel(1, 2))
  assert(
    actualB and actualB.glyphKey == "B",
    "workflow pasted " .. tostring(actualB and actualB.glyphKey)
  )
  -- Copying and pasting empty space clears occupied destination cells without errors.
  local emptyRegion = Selection(Rectangle(size[1] * 2, size[2] * 2, size[1] * 2, size[2]))
  local emptyCopied = Clipboard.copy(target, targetLayer, 1, emptyRegion)
  assert(#emptyCopied.cells == 2 and emptyCopied.cells[1].empty and emptyCopied.cells[2].empty)
  local clearPrepared = Clipboard.prepare(
    target,
    targetLayer,
    1,
    Selection(Rectangle(0, size[2] * 2, size[1], size[2])),
    emptyCopied
  )
  controller.drawing:withSuppression(function()
    Clipboard.apply(clearPrepared)
  end)
  assert(app.pixelColor.tileI(targetLayer:cel(1).image:getPixel(0, 2)) == 0)
  assert(app.pixelColor.tileI(targetLayer:cel(1).image:getPixel(1, 2)) == 0)
  assert(#Validate.run(target) == 0)
  app.frame = target.frames[1]
  app.command.NewFrame({ content = "cellinked" })
  local secondFrameId = Profile.install(target, job("A", size[1], size[2], "bescii", 9), true)
  Edit.replaceCelFont(target, targetLayer, 2, secondFrameId)
  app.frame = target.frames[2]
  assert(Model.celProfileId(target, targetLayer, 1) ~= secondFrameId)
  assert(Model.celProfileId(target, targetLayer, 2) == secondFrameId)
  local secondFramePaste = Clipboard.prepare(
    target,
    targetLayer,
    2,
    Selection(Rectangle(size[1], size[2], size[1], size[2])),
    copied
  )
  assert(secondFramePaste.id == secondFrameId and secondFramePaste.missing == 1)
  controller.drawing:withSuppression(function()
    Clipboard.apply(secondFramePaste)
  end)
  assert(Profile.decode(targetLayer, targetLayer:cel(2).image:getPixel(1, 1)).glyphKey == "A")
  assert(Profile.decode(targetLayer, targetLayer:cel(2).image:getPixel(2, 1)).glyphKey == " ")
  local missingFramePaste = Clipboard.prepare(target, targetLayer, 2, nil, missingCopy)
  assert(missingFramePaste.id == secondFrameId and missingFramePaste.missing == 1)
  controller.drawing:withSuppression(function()
    Clipboard.apply(missingFramePaste)
  end)
  assert(Profile.decode(targetLayer, targetLayer:cel(2).image:getPixel(0, 0)).glyphKey == " ")
  assert(#Validate.run(target) == 0)
  target:close()
end
local mark = utf8.char(0x3099)
local marked, markedLayer = Model.create(job("A", 8, 8, "bescii"), 4, 3, true, "transparent")
app.sprite, app.layer = marked, markedLayer
local copiedMark = {
  col = 0,
  row = 0,
  cells = { { col = 0, row = 0, glyph = mark, fg = "#ffffffff", bg = "#000000ff", flags = 0 } },
}
local preparedMark = Clipboard.prepare(marked, markedLayer, 1, nil, copiedMark)
assert(preparedMark.missing == 0 and #preparedMark.additions == 1)
local expectedJob = job("A" .. mark, 8, 8, "bescii")
local expectedImage
for i, glyph in ipairs(expectedJob.glyphs) do
  if glyph.glyphKey == mark then
    expectedImage = expectedJob.masks[i]
  end
end
assert(expectedImage and preparedMark.additions[1].image.bytes == expectedImage.bytes)
controller.drawing:withSuppression(function()
  Clipboard.apply(preparedMark)
end)
assert(#Validate.run(marked) == 0)
marked:close()
controller:close()
local commands = {}
local plugin = {
  preferences = {},
  newMenuGroup = function() end,
  newCommand = function(_, command)
    commands[command.id] = command
  end,
}
dofile(root .. "/src/main.lua")
init(plugin)
assert(
  commands.AsemodeCopyCells and commands.AsemodePasteCells,
  "clipboard commands not registered"
)
assert(not commands.AsemodePasteCells.onenabled(), "paste enabled without a copied selection")
local gateSprite, gateLayer = Model.create(job("AB", 8, 8), 4, 3, true, "transparent")
app.sprite, app.layer = gateSprite, gateLayer
assert(not commands.AsemodeCopyCells.onenabled(), "copy enabled without selection")
gateSprite.selection = Selection(Rectangle(0, 0, 8, 8))
assert(commands.AsemodeCopyCells.onenabled(), "copy disabled with selection")
local regularLayer = gateSprite:newLayer()
app.layer = regularLayer
assert(not commands.AsemodeCopyCells.onenabled(), "copy enabled on a regular layer")
gateSprite:close()
exit(plugin)
print("PASS Asemode cell clipboard")
