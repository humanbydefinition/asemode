-- Run in Aseprite batch mode with --script-param root=<repository>.
local root = assert(app.params.root)
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local Controller = require("src.ui.controller")
local Base = require("src.document.base")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Edit = require("src.document.edit")
local StampState = require("src.document.stamp_state")
local Validate = require("src.document.validate")
local Loader = require("src.fonts.loader")
local Import = require("src.document.portable_import")
local Export = require("src.document.portable_export")
local controller = Controller.new({ preferences = {} })
local library = controller.library

local function font(id)
  return library
    :job({ kind = "bundled", id = id }, {
      pixelSize = 8,
      cellWidth = 8,
      cellHeight = 8,
      characters = "AB",
    })
    :finish()
end

local baseJob = font("atascii")
local sprite, layer = Model.create(baseJob, 4, 2, true, "transparent")
app.sprite, app.layer = sprite, layer
Edit.insert(sprite, layer, 1, "A", 0, 0, "#ffffffff", "#00000000")
app.command.NewFrame({ content = "empty" })
assert(#sprite.frames == 2 and not layer:cel(2))

local secondJob = font("bescii")
local secondId = Profile.install(sprite, secondJob, true)
Edit.replaceCelFont(sprite, layer, 2, secondId)
assert(layer:cel(2) and layer:cel(2).image.width == 1 and layer:cel(2).image.height == 1)
app.sprite, app.layer, app.frame = sprite, layer, sprite.frames[2]
local emptyTile = Profile.variant(sprite, secondId, "B", "#ffffffff", "#00000000")
app.fgTile = emptyTile
app.useTool({
  tool = "pencil",
  tile = emptyTile,
  points = { Point(18, 2) },
  layer = layer,
  frame = sprite.frames[2],
  tilemapMode = TilemapMode.TILES,
  tilesetMode = TilesetMode.MANUAL,
})
assert(
  Model.celProfileId(sprite, layer, 2) == secondId,
  "drawing into an empty cel lost its font profile"
)
assert(
  layer:cel(2).position.x == 16,
  "drawing into the empty cel should align it to the target cell"
)
Edit.insert(sprite, layer, 2, "B", 2, 1, "#ffffffff", "#00000000")
assert(Model.celProfileId(sprite, layer, 2) == secondId)
app.frame = sprite.frames[2]
app.command.NewFrame({ content = "cellinked" })
assert(#sprite.frames == 3 and layer:cel(2).image.id == layer:cel(3).image.id)
assert(Model.celProfileId(sprite, layer, 3) == secondId, "NewFrame lost the cel profile property")
app.command.NewFrame({ content = "empty" })
assert(#sprite.frames == 4 and not layer:cel(4))

local tilesetCandidate = Loader.inspectTileset(root .. "/assets/tilesets/UrsaFont.png", nil, {
  columns = 16,
  rows = 16,
  colorMode = "native",
})
local staged = library:stageTileset(tilesetCandidate, "Cel native colors")
library:commit(staged)
local nativeEntry
for _, entry in ipairs(library:catalog()) do
  if entry.id == staged.id then
    nativeEntry = entry
    break
  end
end
assert(nativeEntry and nativeEntry.assetKind == "tileset")
local nativeJob =
  library:job(nativeEntry, { cellWidth = 8, cellHeight = 8, colorMode = "native" }):finish()
local nativeId = Profile.install(sprite, nativeJob, true)
Edit.replaceCelFont(sprite, layer, 4, nativeId)
assert(layer:cel(4) and layer:cel(4).image.width == 1 and layer:cel(4).image.height == 1)
Edit.insert(sprite, layer, 4, "A", 3, 1, "#ff0000ff", "#00000000")
assert(Model.celProfileId(sprite, layer, 4) == nativeId)
assert(Profile.index(sprite, nativeId).profile.colorMode == "native")
assert(#Validate.run(sprite) == 0)

-- Reinstalling the same prepared profile reuses its stable profile identity.
assert(Profile.install(sprite, secondJob, true) == secondId)

local exported = Export.export(sprite, layer, 1, { target = "all", frames = "all" })
local first, second, linked, third = table.unpack(exported.document.frames)
assert(#first.layers == 1 and #second.layers == 1 and #linked.layers == 1 and #third.layers == 1)
assert(
  first.layers[1].id == second.layers[1].id
    and second.layers[1].id == linked.layers[1].id
    and linked.layers[1].id == third.layers[1].id
)
assert(first.layers[1].font.id == baseJob.profile.portableFont.id)
assert(second.layers[1].font.id == secondJob.profile.portableFont.id)
assert(linked.layers[1].font.id == secondJob.profile.portableFont.id)
assert(third.layers[1].tileset.id == staged.tilesetId)
assert(third.layers[1].tileset.colorMode == "native")

local parsed = Import.read(exported.text)
assert(parsed.ok, parsed.error and parsed.error.message)
local roundTrip = Import.commitImport(
  Import.prepareImport(parsed.document, {
    jobs = {
      font("atascii"),
      font("bescii"),
      font("bescii"),
      library:job(nativeEntry, { cellWidth = 8, cellHeight = 8, colorMode = "native" }):finish(),
    },
    substitutes = { false, false, false, false },
  }, { mode = "new" }),
  { allowClipping = true }
)
assert(#roundTrip.layers == 1)
assert(
  Model.celProfileId(roundTrip.sprite, roundTrip.layers[1], 1)
    ~= Model.celProfileId(roundTrip.sprite, roundTrip.layers[1], 2)
)
local roundTripExport = Export.export(roundTrip.sprite, roundTrip.layers[1], 1, {
  target = "all",
  frames = "all",
})
assert(#Validate.run(roundTrip.sprite) == 0)
assert(
  roundTripExport.document.frames[1].layers[1].id == roundTripExport.document.frames[4].layers[1].id
)
assert(roundTripExport.document.frames[4].layers[1].tileset.colorMode == "native")
roundTrip.sprite:close()

-- Resetting a cel removes its override and compacts tiles for profiles no longer in use.
app.sprite, app.layer, app.frame = sprite, layer, sprite.frames[2]
Edit.resetCelFont(sprite, layer, 2)
assert(Model.celProfileId(sprite, layer, 2) == Model.meta(layer).fontProfileId)
assert(Model.celProfileId(sprite, layer, 3) == secondId)
assert(
  pcall(Profile.binding, sprite, secondId),
  "profile still used by a linked cel must stay installed"
)
Edit.resetCelFont(sprite, layer, 3)
assert(not pcall(Profile.binding, sprite, secondId), "unused profile masks should be compacted")
assert(#Validate.run(sprite) == 0)
app.sprite, app.layer, app.frame = sprite, layer, sprite.frames[4]
app.command.DuplicateLayer()
local duplicate = app.layer
assert(duplicate ~= layer and duplicate.tileset == layer.tileset)
assert(
  Model.celProfileId(sprite, duplicate, 4) == nativeId,
  "DuplicateLayer lost the native tileset profile"
)
app.layer = layer
local replacementId = Profile.install(sprite, secondJob, true)
Edit.replaceFont(sprite, layer, replacementId, {
  glyph = "A",
  bgGlyph = "B",
  fg = "#00ff00ff",
  bg = "#112233ff",
  secondaryFg = "#00ff00ff",
  secondaryBg = "#112233ff",
  flags = 0,
  bgFlags = 0,
})
for _, cel in ipairs(layer.cels) do
  assert(Model.celProfileId(sprite, layer, cel) == replacementId)
  assert(Model.meta(cel).fontProfileId == nil, "layer replacement must clear cel overrides")
end
local replacedMessages = {}
local savedPrint = print
print = function(message)
  replacedMessages[#replacedMessages + 1] = message
end
app.sprite, app.layer, app.frame = sprite, layer, sprite.frames[1]
controller.drawing:invalidateStamps()
controller.drawing:ensureActive()
print = savedPrint
local replacedSnap = controller.drawing:snapshot()
assert(
  not replacedSnap.missingPrimary and not replacedSnap.missingSecondary,
  "replaced font stamps must survive compaction and restore cleanly"
)
assert(replacedSnap.glyph == "A" and replacedSnap.bgGlyph == "B")
assert(replacedSnap.fg == "#00ff00ff" and replacedSnap.bg == "#112233ff")
assert(#replacedMessages == 0, "font replacement restore must not print to Console")
assert(#Validate.run(sprite) == 0)
sprite:close()

-- Frame changes restore profile-specific stamps without writing undoable data.
local sessionProbe, sessionLayer = Model.create(font("atascii"), 2, 1, true, "transparent")
app.sprite, app.layer = sessionProbe, sessionLayer
local sessionDefaultId = Model.meta(sessionLayer).fontProfileId
Edit.insert(sessionProbe, sessionLayer, 1, "A", 0, 0, "#ffffffff", "#00000000")
app.command.NewFrame({ content = "cellinked" })
local sessionCelId = Profile.install(sessionProbe, font("bescii"), true)
Edit.replaceCelFont(sessionProbe, sessionLayer, 2, sessionCelId)
Edit.insert(sessionProbe, sessionLayer, 2, "B", 1, 0, "#ffffffff", "#00000000")
local sessionDefaultTile =
  Profile.variant(sessionProbe, sessionDefaultId, "A", "#ffffffff", "#00000000")
local sessionForeignTile =
  Profile.variant(sessionProbe, sessionCelId, "B", "#ffffffff", "#00000000")
StampState.write(sessionProbe, sessionLayer, {
  primary = { glyph = "A", fg = "#ffffffff", bg = "#00000000", flags = 0 },
  secondary = { glyph = "A", fg = "#ffffffff", bg = "#00000000", flags = 0 },
}, sessionDefaultId)
StampState.write(sessionProbe, sessionLayer, {
  primary = { glyph = "B", fg = "#ffffffff", bg = "#00000000", flags = 0 },
  secondary = { glyph = "B", fg = "#ffffffff", bg = "#00000000", flags = 0 },
}, sessionCelId)
local sessionPath =
  app.fs.joinPath(app.fs.tempPath, "asemode-cel-session-" .. tostring(Uuid()) .. ".aseprite")
sessionProbe:saveAs(sessionPath)
sessionProbe:close()
sessionProbe = assert(app.open(sessionPath))
sessionLayer = Model.layers(sessionProbe)[1]
app.sprite, app.layer, app.frame = sessionProbe, sessionLayer, sessionProbe.frames[1]
Profile.invalidate()
controller.drawing:invalidateStamps()
controller.drawing:ensureActive()
assert(Profile.decode(sessionLayer, app.fgTile).fontProfileId == sessionDefaultId)
app.frame = sessionProbe.frames[2]
controller.drawing:ensureActive()
assert(Profile.decode(sessionLayer, app.fgTile).fontProfileId == sessionCelId)
app.frame = sessionProbe.frames[1]
controller.drawing:ensureActive()
assert(Profile.decode(sessionLayer, app.fgTile).fontProfileId == sessionDefaultId)
if sessionProbe.isModified ~= nil then
  assert(not sessionProbe.isModified, "Frame switching must not create an undoable edit")
end
app.fgTile = sessionForeignTile
controller.drawing:syncNative()
assert(
  app.fgTile == sessionDefaultTile,
  "A foreign ColorBar tile must restore the active font stamp"
)
if sessionProbe.isModified ~= nil then
  assert(not sessionProbe.isModified, "ColorBar recovery must not edit the document")
end
sessionProbe:close()
os.remove(sessionPath)

-- A saved schema v1 document stays v1 until a single edit upgrades it.
local legacy, legacyLayer = Model.create(font("atascii"), 2, 1, true, "transparent")
app.sprite, app.layer = legacy, legacyLayer
Edit.insert(legacy, legacyLayer, 1, "A", 0, 0, "#ffffffff", "#00000000")
local legacyId = Model.meta(legacyLayer).fontProfileId
local legacyPaint = legacyLayer.tileset
local spriteMeta = Model.meta(legacy)
spriteMeta.schemaVersion = 1
spriteMeta.sharedPaintTileset = nil
Model.setMeta(legacy, spriteMeta)
local layerMeta = Model.meta(legacyLayer)
layerMeta.schemaVersion = 1
Model.setMeta(legacyLayer, layerMeta)
local paintMeta = Model.meta(legacyPaint)
paintMeta.schemaVersion = 1
paintMeta.fontProfileId = legacyId
Model.setMeta(legacyPaint, paintMeta)
Profile.invalidate()
assert(#Validate.run(legacy) == 0)

local legacyPath =
  app.fs.joinPath(app.fs.tempPath, "asemode-cel-fonts-v1-" .. tostring(Uuid()) .. ".aseprite")
legacy:saveAs(legacyPath)
legacy:close()
legacy = assert(app.open(legacyPath))
legacyLayer = Model.layers(legacy)[1]
app.sprite, app.layer = legacy, legacyLayer
assert(Model.meta(legacy).schemaVersion == 1 and #Validate.run(legacy) == 0)
if legacy.isModified ~= nil then
  assert(not legacy.isModified, "opening a v1 document must not mark it modified")
end

local upgradeJob = font("bescii")
local upgradeId = Profile.install(legacy, upgradeJob, true)
Edit.replaceCelFont(legacy, legacyLayer, 1, upgradeId)
assert(Model.meta(legacy).schemaVersion == 2)
assert(Model.celProfileId(legacy, legacyLayer, 1) == upgradeId)
assert(#Validate.run(legacy) == 0)
app.undo()
Profile.invalidate()
assert(Model.meta(legacy).schemaVersion == 1, "one Undo must restore schema v1")
assert(#Validate.run(legacy) == 0)
app.redo()
Profile.invalidate()
assert(Model.meta(legacy).schemaVersion == 2, "one Redo must restore schema v2")
assert(Model.celProfileId(legacy, legacyLayer, 1) == upgradeId)
assert(#Validate.run(legacy) == 0)
legacy:close()
os.remove(legacyPath)

-- Replacement signatures include pixel and position changes across fresh Cel wrappers.
local signatureSprite, signatureLayer = Model.create(font("atascii"), 2, 1, true, "transparent")
app.sprite, app.layer = signatureSprite, signatureLayer
local signatureProfile = Model.meta(signatureLayer).fontProfileId
Edit.insert(signatureSprite, signatureLayer, 1, "A", 0, 0, "#ffffffff", "#00000000")
local celSignature = Edit.layerSignature(signatureSprite, signatureLayer, 1)
local changedCel = signatureLayer:cel(1).image:clone()
changedCel:drawPixel(
  0,
  0,
  Profile.variant(signatureSprite, signatureProfile, "B", "#ffffffff", "#00000000")
)
signatureLayer:cel(1).image = changedCel
local pixelSignature = Edit.layerSignature(signatureSprite, signatureLayer, 1)
assert(pixelSignature ~= celSignature, "replacement signature ignored changed cel pixels")
signatureLayer:cel(1).position = Point(8, 0)
assert(
  Edit.layerSignature(signatureSprite, signatureLayer, 1) ~= pixelSignature,
  "replacement signature ignored a moved cel"
)
signatureSprite:close()
Profile.invalidate()

-- Reused profiles refresh existing paint variants when a fallback mask gains real glyph pixels.
local fallbackSprite, fallbackLayer = Model.create(font("bescii"), 2, 1, true, "transparent")
app.sprite, app.layer = fallbackSprite, fallbackLayer
local fallbackJob, completeJob = font("atascii"), font("atascii")
local fallbackIndex
for i, glyph in ipairs(fallbackJob.glyphs) do
  if glyph.glyphKey == "A" then
    fallbackIndex = i
    break
  end
end
assert(fallbackIndex, "expected the prepared font to contain A")
fallbackJob.glyphs[fallbackIndex].renderFallback = "space"
fallbackJob.masks[fallbackIndex] = Image(8, 8, ColorMode.RGB)
local fallbackProfileId = Profile.install(fallbackSprite, fallbackJob, true)
local fallbackVariant =
  Profile.variant(fallbackSprite, fallbackProfileId, "A", "#ffffffff", "#00000000")
assert(
  Profile.index(fallbackSprite, fallbackProfileId).paint:tile(fallbackVariant).image:isEmpty(),
  "the initial fallback paint variant should be blank"
)
local upgradedProfileId = Profile.install(fallbackSprite, completeJob, true, {
  {
    glyphKey = "A",
    foregroundRGBA = "#ffffffff",
    backgroundRGBA = "#00000000",
    orientation = 0,
  },
})
local upgradedIndex = Profile.index(fallbackSprite, upgradedProfileId)
assert(upgradedProfileId == fallbackProfileId, "the matching profile should be reused")
assert(not upgradedIndex.glyphs.A.tile.image:isEmpty(), "the canonical glyph mask was not upgraded")
assert(
  not upgradedIndex.paint:tile(fallbackVariant).image:isEmpty(),
  "the existing paint variant stayed blank after the mask upgrade"
)
fallbackSprite:close()
Profile.invalidate()

-- Appending variants does not rescan the shared paint tileset for every tile.
local cacheSprite, cacheLayer = Model.create(font("atascii"), 2, 1, true, "transparent")
app.sprite, app.layer = cacheSprite, cacheLayer
local cacheProfileId = Model.meta(cacheLayer).fontProfileId
local function cacheColor(index)
  return string.format("#%02x0000ff", index * 10)
end
for i = 1, 16 do
  Profile.variant(cacheSprite, cacheProfileId, "A", cacheColor(i), "#00000000")
end
local cacheListener = cacheSprite.events:on("change", function()
  Profile.invalidate()
end)
Profile.invalidate()
Profile.paintVariants(Profile.index(cacheSprite, cacheProfileId))
local originalMeta, metadataReads = Base.meta, 0
rawset(Base, "meta", function(...)
  metadataReads = metadataReads + 1
  return originalMeta(...)
end)
for i = 17, 24 do
  Profile.variant(cacheSprite, cacheProfileId, "A", cacheColor(i), "#00000000")
end
rawset(Base, "meta", originalMeta)
cacheSprite.events:off(cacheListener)
assert(
  metadataReads <= 32,
  "variant creation repeatedly scanned the shared tileset (metadata reads: "
    .. tostring(metadataReads)
    .. ")"
)
cacheSprite:close()
Profile.invalidate()

controller:close()
print("PASS per-cel fonts, native tilesets, reset, round-trip, and v1 upgrade undo/redo")
