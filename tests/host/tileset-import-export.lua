-- Run in Aseprite batch mode with --script-param root=<repository>.
local root = assert(app.params.root)
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
local H = require("tests.host.helpers.bootstrap")

local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Loader = require("src.fonts.loader")
local Tileset = require("src.fonts.tileset")
local Library = require("src.fonts.library")
local U = require("src.core.util")
local Identity = require("src.fonts.identity")
local Edit = require("src.document.edit")
local Import = require("src.document.portable_import")
local Export = require("src.document.portable_export")
local JSON = require("src.core.json")
local Validate = require("src.document.validate")
local Controller = require("src.ui.controller")

local fixturePng = root .. "/assets/tilesets/UrsaFont.png"
local fixtureChar = root .. "/assets/tilesets/UrsaFont.char"
local URSA_TILESET_ID =
  "tileset-v1-sha256:39c1672dba08de5355855792f057e5e303f5aeee6e8fe5e3f8e58188aef92a47"

local controller = Controller.new({ preferences = {} })
local library = controller.library

-- 0. Verify UrsaFont tileset is NOT bundled (no duplicate UrsaFont in catalog), and bundled UrsaFont SFNT exists
local ursaSfntEntry
for _, entry in ipairs(library:catalog()) do
  assert(entry.id ~= "ursafont-tileset", "UrsaFont tileset should not be bundled")
  if entry.id == "ursafont" and entry.assetKind == "sfnt" then
    ursaSfntEntry = entry
  end
end
assert(ursaSfntEntry ~= nil, "Bundled UrsaFont SFNT font missing")

-- 1. User-imported UrsaFont.png + UrsaFont.char in remap mode:
--    verify golden hash, paint, regrid 8x8 -> 16x16, export v4.2.0, and test both SFNT alias & exact tileset import!
local ursaCandidate = Loader.inspectTileset(fixturePng, fixtureChar, {
  columns = 16,
  rows = 16,
  colorMode = "remap",
})
assert(
  ursaCandidate.portableTileset.id == URSA_TILESET_ID,
  "Expected UrsaFont golden tileset ID, got " .. tostring(ursaCandidate.portableTileset.id)
)
local ursaStaged = library:stageTileset(ursaCandidate, "UrsaFont Sheet")
library:commit(ursaStaged)

local ursaUserEntry
for _, entry in ipairs(library:catalog()) do
  if entry.id == ursaStaged.id then
    ursaUserEntry = entry
    break
  end
end
assert(ursaUserEntry and ursaUserEntry.assetKind == "tileset")

local job = library:job(ursaUserEntry, { cellWidth = 8, cellHeight = 8 }):finish()
local sprite, layer = Model.create(job, 4, 2, true, "black")
local profileId = Model.meta(layer).fontProfileId
local tileA = Profile.orientedTile(sprite, profileId, "A", "#ff0000ff", "#0000ffff", 0)
local tilePua = Profile.orientedTile(
  sprite,
  profileId,
  "\u{E000}",
  "#00ff00ff",
  "#00000000",
  app.pixelColor.TILE_XFLIP
)
app.transaction("Draw tileset cells", function()
  local img = Image(4, 2, ColorMode.TILEMAP)
  img:drawPixel(0, 0, tileA)
  img:drawPixel(1, 0, tilePua)
  sprite:newCel(layer, 1, img, Point(0, 0))
end)
assert(#Validate.run(sprite) == 0, "Remap tileset sprite failed validation")

-- Regrid 8x8 -> 16x16 from saved user tileset source
local regridJobs = Edit.prepareRegrid(sprite, 16, 16, function(id, digest)
  return library:resource(id, digest)
end)
for _, item in ipairs(regridJobs) do
  item.job:finish()
end
Edit.regrid(sprite, regridJobs, 16, 16, true, true)
assert(Model.geometry(sprite).cellWidth == 16 and Model.geometry(sprite).cellHeight == 16)
assert(#Validate.run(sprite) == 0, "Regridded tileset sprite failed validation")

-- Export v4.2.0 and assert tileset reference matches golden ID
local exported = Export.export(sprite, layer, 1, { target = "all", frames = "all" })
assert(exported.document.formatVersion == "4.2.0")
local exportedLayer = exported.document.frames[1].layers[1]
assert(exportedLayer.font == nil and exportedLayer.tileset ~= nil)
assert(exportedLayer.tileset.id == URSA_TILESET_ID)
assert(exportedLayer.tileset.colorMode == "remap")
assert(exportedLayer.cells.rows[1][1].character == "A")
assert(exportedLayer.cells.rows[1][2].character == "\u{E000}")
local tilesetCompact = Export.export(sprite, layer, 1, {
  target = "all",
  frames = "all",
  pretty = false,
  createdAt = "2026-12-24T00:00:00Z",
  generatorVersion = "1.3.0",
})
local tilesetFormatted = Export.export(sprite, layer, 1, {
  target = "all",
  frames = "all",
  pretty = true,
  createdAt = "2026-12-24T00:00:00Z",
  generatorVersion = "1.3.0",
})
assert(not tilesetCompact.text:find("\n", 1, true))
assert(tilesetFormatted.text:sub(-1) == "\n")
local tilesetCompactParsed = Import.read(tilesetCompact.text)
local tilesetFormattedParsed = Import.read(tilesetFormatted.text)
assert(tilesetCompactParsed.ok and tilesetFormattedParsed.ok)
assert(tilesetCompactParsed.document.frames[1].layers[1].tileset.id == URSA_TILESET_ID)
assert(tilesetCompactParsed.document.frames[1].layers[1].tileset.colorMode == "remap")
assert(tilesetCompactParsed.document.frames[1].layers[1].cells.rows[1][1].character == "A")
assert(tilesetCompactParsed.document.frames[1].layers[1].cells.rows[1][2].character == "\u{E000}")
assert(
  JSON.stringify(tilesetCompactParsed.document) == JSON.stringify(tilesetFormattedParsed.document),
  "compact and formatted tileset documents must decode equally"
)
sprite:close()

-- 1a. Re-import with bundled UrsaFont SFNT alias (remap mode): substitutes[1] = false must succeed!
local parsed = Import.read(exported.text)
assert(parsed.ok, parsed.error and parsed.error.message)
local alias = Identity.tilesetFontAlias(URSA_TILESET_ID, "remap")
assert(alias and alias.fontId == "ursafont")
local sfntJob = library:job(ursaSfntEntry, { cellWidth = 16, cellHeight = 16, pixelSize = 16 })
local aliasPlan = Import.prepareImport(
  parsed.document,
  { jobs = { sfntJob }, substitutes = { false } },
  { mode = "new" }
)
local aliasImported = Import.commitImport(aliasPlan, { allowClipping = true })
assert(#Validate.run(aliasImported.sprite) == 0)
aliasImported.sprite:close()

-- 1b. Re-import with exact user tileset match: substitutes[1] = false must also succeed!
local matchedJob =
  library:job(ursaUserEntry, { cellWidth = 16, cellHeight = 16, colorMode = "remap" })
local plan = Import.prepareImport(
  parsed.document,
  { jobs = { matchedJob }, substitutes = { false } },
  { mode = "new" }
)
local reimported = Import.commitImport(plan, { allowClipping = true })
assert(#Validate.run(reimported.sprite) == 0)
reimported.sprite:close()

-- 1c. Re-import the compact .textmode export with the exact user tileset match.
local compactMatchedJob =
  library:job(ursaUserEntry, { cellWidth = 16, cellHeight = 16, colorMode = "remap" })
local compactPlan = Import.prepareImport(
  tilesetCompactParsed.document,
  { jobs = { compactMatchedJob }, substitutes = { false } },
  { mode = "new" }
)
local compactReimported = Import.commitImport(compactPlan, { allowClipping = true })
assert(#Validate.run(compactReimported.sprite) == 0)
local compactReexport = Export.export(
  compactReimported.sprite,
  compactReimported.layers[1],
  1,
  { target = "all", frames = "all", pretty = false }
)
assert(compactReexport.document.frames[1].layers[1].tileset.id == URSA_TILESET_ID)
assert(compactReexport.document.frames[1].layers[1].tileset.colorMode == "remap")
compactReimported.sprite:close()

-- 2. Custom uploaded PNG without .char (auto-assigned) in NATIVE RGBA color mode
local candidate = Loader.inspectTileset(fixturePng, nil, {
  columns = 16,
  rows = 16,
  colorMode = "native",
})
assert(candidate.tileWidth == 8 and candidate.tileHeight == 8 and candidate.count == 256)
assert(candidate.characters[1] == " " and candidate.characters[96] == "\u{00A0}")
local staged = library:stageTileset(candidate, "Ursa Native Auto")
library:commit(staged)

local nativeEntry
for _, entry in ipairs(library:catalog()) do
  if entry.id == staged.id then
    nativeEntry = entry
    break
  end
end
assert(nativeEntry ~= nil)

local nativeJob =
  library:job(nativeEntry, { cellWidth = 8, cellHeight = 8, colorMode = "native" }):finish()
local nSprite, nLayer = Model.create(nativeJob, 3, 1, true, "transparent")
local nProfileId = Model.meta(nLayer).fontProfileId
-- Draw auto-assigned tile 0 (' ') at (0,0) and leave (1,0) empty (tile 0 in Aseprite)!
local nativeTile0 = Profile.orientedTile(nSprite, nProfileId, " ", "#123456ff", "#abcdef99", 0)
app.transaction("Draw native tile 0", function()
  local img = Image(3, 1, ColorMode.TILEMAP)
  img:drawPixel(0, 0, nativeTile0)
  nSprite:newCel(nLayer, 1, img, Point(0, 0))
end)
assert(#Validate.run(nSprite) == 0)
local nativeExport = Export.export(nSprite, nLayer, 1, { target = "all", frames = "all" })
local nExportLayer = nativeExport.document.frames[1].layers[1]
assert(nExportLayer.tileset.id == staged.tilesetId and nExportLayer.tileset.colorMode == "native")
-- Cell (0,0) = drawn tile 0 (' ') with opaque fg; Cell (1,0) = empty cell with transparent fg & bg
assert(
  nExportLayer.cells.rows[1][1].character == " "
    and nExportLayer.cells.rows[1][1].foreground == "#ffffffff"
)
assert(
  nExportLayer.cells.rows[1][2].character == " "
    and nExportLayer.cells.rows[1][2].foreground == "#00000000"
)
nSprite:close()

-- The native import must preserve occupancy even when only the background alpha is set.
local occupied = nExportLayer.cells.rows[1][1]
occupied.foreground, occupied.background = "#00000000", "#0000ffff"
local nParsed = Import.read(JSON.stringify(nativeExport.document))
assert(nParsed.ok)
local nJob2 = library:job(nativeEntry, { cellWidth = 8, cellHeight = 8, colorMode = "native" })
local nPlan = Import.prepareImport(
  nParsed.document,
  { jobs = { nJob2 }, substitutes = { false } },
  { mode = "new" }
)
local nImported = Import.commitImport(nPlan, { allowClipping = true })
assert(#Validate.run(nImported.sprite) == 0)
local importedImg = nImported.layers[1]:cel(1).image
assert(
  app.pixelColor.tileI(importedImg:getPixel(0, 0)) ~= 0,
  "Tile 0 (' ') in native mode must stay occupied"
)
assert(
  app.pixelColor.tileI(importedImg:getPixel(1, 0)) == 0,
  "Cleared cell in native mode must stay empty"
)
local reexported = Export.export(nImported.sprite, nImported.layers[1], 1, {
  target = "all",
  frames = "all",
})
local reexportedRow = reexported.document.frames[1].layers[1].cells.rows[1]
assert(reexportedRow[1].character == " " and reexportedRow[1].foreground == "#ffffffff")
assert(reexportedRow[2].foreground == "#00000000" and reexportedRow[2].background == "#00000000")
nImported.sprite:close()

-- Different font and tileset profiles on one layer round-trip per cel.
local mixedFontJob = library
  :job(ursaSfntEntry, {
    pixelSize = 8,
    cellWidth = 8,
    cellHeight = 8,
    characters = "AB",
  })
  :finish()
local mixedSprite, mixedLayer = Model.create(mixedFontJob, 3, 1, true, "transparent")
app.sprite, app.layer = mixedSprite, mixedLayer
Edit.insert(mixedSprite, mixedLayer, 1, "A", 0, 0, "#ffffffff", "#00000000")
app.command.NewFrame({ content = "empty" })
app.command.NewFrame({ content = "empty" })
local remapJob =
  library:job(ursaUserEntry, { cellWidth = 8, cellHeight = 8, colorMode = "remap" }):finish()
local remapId = Profile.install(mixedSprite, remapJob, true)
Edit.replaceCelFont(mixedSprite, mixedLayer, 2, remapId)
Edit.insert(mixedSprite, mixedLayer, 2, "A", 1, 0, "#ff0000ff", "#00000000")
local mixedNativeId = Profile.install(mixedSprite, nativeJob, true)
Edit.replaceCelFont(mixedSprite, mixedLayer, 3, mixedNativeId)
Edit.insert(mixedSprite, mixedLayer, 3, "A", 2, 0, "#00ff00ff", "#00000000")
assert(#Validate.run(mixedSprite) == 0)
local mixedExport = Export.export(mixedSprite, mixedLayer, 1, {
  target = "all",
  frames = "all",
})
for frame = 1, 3 do
  assert(#mixedExport.document.frames[frame].layers == 1)
  assert(
    mixedExport.document.frames[frame].layers[1].id == mixedExport.document.frames[1].layers[1].id
  )
end
assert(mixedExport.document.frames[1].layers[1].font.id == mixedFontJob.profile.portableFont.id)
assert(mixedExport.document.frames[2].layers[1].tileset.colorMode == "remap")
assert(mixedExport.document.frames[3].layers[1].tileset.colorMode == "native")
local mixedParsed = Import.read(mixedExport.text)
assert(mixedParsed.ok, mixedParsed.error and mixedParsed.error.message)
local mixedImport = Import.commitImport(
  Import.prepareImport(mixedParsed.document, {
    jobs = {
      library
        :job(ursaSfntEntry, {
          pixelSize = 8,
          cellWidth = 8,
          cellHeight = 8,
          characters = "AB",
        })
        :finish(),
      library:job(ursaUserEntry, { cellWidth = 8, cellHeight = 8, colorMode = "remap" }):finish(),
      library:job(nativeEntry, { cellWidth = 8, cellHeight = 8, colorMode = "native" }):finish(),
    },
    substitutes = { false, false, false },
  }, { mode = "new" }),
  { allowClipping = true }
)
assert(#mixedImport.layers == 1)
local mixedReexport = Export.export(mixedImport.sprite, mixedImport.layers[1], 1, {
  target = "all",
  frames = "all",
})
assert(mixedReexport.document.frames[1].layers[1].font.id == mixedFontJob.profile.portableFont.id)
assert(mixedReexport.document.frames[2].layers[1].tileset.colorMode == "remap")
assert(mixedReexport.document.frames[3].layers[1].tileset.colorMode == "native")
assert(#Validate.run(mixedImport.sprite) == 0)
mixedImport.sprite:close()
mixedSprite:close()

-- A real PNG plus an unsupported grapheme must fail before producing any tileset ID.
local mapOk, mapError = H.withTempFile("asemode-grapheme", ".char", function(charPath)
  local charFile = assert(io.open(charPath, "wb"))
  assert(charFile:write("e\u{0301}\n"))
  assert(charFile:close())
  return pcall(Loader.inspectTileset, fixturePng, charPath, { columns = 2, rows = 1 })
end)
assert(not mapOk and tostring(mapError):find("multi-codepoint grapheme cluster", 1, true))

-- A local alpha mask can make a red tile opaque even though portable remap masks it out.
local darkTile = {
  tileWidth = 1,
  tileHeight = 1,
  columns = 1,
  rows = 1,
  count = 1,
  characters = { "A" },
  tilePixels = "\255\0\0\255",
  defaultMaskMode = "alpha",
}
local darkStage = library:stageTileset(darkTile, "Red test tile")
library:commit(darkStage)
local darkEntry
for _, entry in ipairs(library:catalog()) do
  if entry.id == darkStage.id then
    darkEntry = entry
    break
  end
end
assert(darkEntry)
local darkJob = library:job(darkEntry, { cellWidth = 8, cellHeight = 8 }):finish()
local reloadedLegacyLibrary = require("src.fonts.library").new(library.preferences)
local legacyResource = reloadedLegacyLibrary:resource(darkStage.id)
assert(legacyResource.defaultMaskMode == "alpha")
local recreatedJob = Loader.fromProfile(darkJob.profile, {
  cellWidth = 16,
  cellHeight = 16,
}, function(id, digest)
  return reloadedLegacyLibrary:resource(id, digest)
end):finish()
assert(recreatedJob.profile.maskMode == "alpha")
assert(app.pixelColor.rgbaA(recreatedJob.masks[1]:getPixel(0, 0)) == 255)
local grayTile = {
  tileWidth = 1,
  tileHeight = 1,
  columns = 1,
  rows = 1,
  count = 1,
  characters = { "B" },
  tilePixels = "\128\128\128\255",
  defaultMaskMode = "luminance",
}
local grayStage = library:stageTileset(grayTile, "Gray test tile")
library:commit(grayStage)
local grayLibrary = Library.new(library.preferences)
local grayEntry
for _, entry in ipairs(grayLibrary:catalog()) do
  if entry.id == grayStage.id then
    grayEntry = entry
    break
  end
end
assert(grayEntry and grayLibrary:resource(grayStage.id).defaultMaskMode == "luminance")
local grayJob = grayLibrary:job(grayEntry, { cellWidth = 8, cellHeight = 8 }):finish()
local grayResized = Loader.fromProfile(grayJob.profile, {
  cellWidth = 16,
  cellHeight = 16,
}, function(id, digest)
  return grayLibrary:resource(id, digest)
end):finish()
assert(grayResized.profile.maskMode == "luminance")
assert(app.pixelColor.rgbaA(grayResized.masks[1]:getPixel(0, 0)) == 128)
local darkSprite, darkLayer = Model.create(darkJob, 1, 1, true, "transparent")
local darkIndex = Profile.orientedTile(
  darkSprite,
  Model.meta(darkLayer).fontProfileId,
  "A",
  "#ffffffff",
  "#00000000"
)
local darkImage = Image(1, 1, ColorMode.TILEMAP)
darkImage:drawPixel(0, 0, darkIndex)
darkSprite:newCel(darkLayer, 1, darkImage, Point(0, 0))
local pc = app.pixelColor
assert(pc.rgbaA(darkLayer.tileset:tile(pc.tileI(darkIndex)).image:getPixel(0, 0)) == 255)
local darkExport = Export.export(darkSprite, darkLayer, 1, { target = "all", frames = "all" })
assert(darkExport.usesLocalTileMasks)
darkSprite:close()

local darkParsed = Import.read(darkExport.text)
assert(darkParsed.ok)
local maskOk, maskError = pcall(Import.prepareImport, darkParsed.document, { jobs = { darkJob } })
assert(not maskOk and tostring(maskError):find("standard remap mask", 1, true))
local standardizedJob = library:job(darkEntry, {
  cellWidth = 8,
  cellHeight = 8,
  colorMode = "remap",
  maskMode = "textmode",
})
local darkPlan = Import.prepareImport(darkParsed.document, { jobs = { standardizedJob } })
local darkImported = Import.commitImport(darkPlan, { allowClipping = true })
local darkResultLayer = darkImported.layers[1]
local pixel = darkResultLayer:cel(1).image:getPixel(0, 0)
assert(pc.rgbaA(darkResultLayer.tileset:tile(pc.tileI(pixel)).image:getPixel(0, 0)) == 0)
local darkReexport = Export.export(darkImported.sprite, darkResultLayer, 1, { target = "all" })
assert(not darkReexport.usesLocalTileMasks)
assert(darkReexport.document.frames[1].layers[1].tileset.id == darkStage.tilesetId)
darkImported.sprite:close()

-- 3. Verify Studio Browser specimen rendering and live TilesetSlicer sheet loading in real Aseprite
local FontBrowser = require("src.ui.font_browser")
local TilesetSlicer = require("src.ui.tileset_slicer")
local atasciiRes = Loader.resource("atascii")
local sfntSpecimen, sfntCount = FontBrowser.renderSfntSpecimen(atasciiRes.bytes, 255, 255, 255)
assert(sfntSpecimen and sfntSpecimen.width > 0 and sfntSpecimen.height > 0)
assert(sfntCount and sfntCount > 32)

local ursaUserRes = library:resource(ursaStaged.id)
local tsRemapSpecimen = FontBrowser.renderTilesetSpecimen(ursaUserRes, "remap", 255, 255, 255)
local tsNativeSpecimen = FontBrowser.renderTilesetSpecimen(ursaUserRes, "native", 255, 255, 255)
assert(tsRemapSpecimen and tsRemapSpecimen.width > 0 and tsRemapSpecimen.height > 0)
assert(tsNativeSpecimen and tsNativeSpecimen.width > 0 and tsNativeSpecimen.height > 0)

-- Indexed sheets load their image and palette without a second file read or a leaked document.
local previousActive = app.activeSprite
H.withTempFile("asemode-indexed", ".png", function(indexedPath)
  local indexedSource = Sprite(4, 2, ColorMode.INDEXED)
  indexedSource.palettes[1]:resize(3)
  indexedSource.palettes[1]:setColor(0, Color({ r = 0, g = 0, b = 0, a = 0 }))
  indexedSource.palettes[1]:setColor(1, Color({ r = 255, g = 0, b = 0, a = 255 }))
  indexedSource.palettes[1]:setColor(2, Color({ r = 0, g = 255, b = 255, a = 128 }))
  local indexedImage = indexedSource.cels[1].image
  indexedImage:drawPixel(0, 0, 1)
  indexedImage:drawPixel(1, 0, 2)
  indexedImage:drawPixel(0, 1, 2)
  indexedImage:drawPixel(1, 1, 0)
  indexedSource:saveAs(indexedPath)
  indexedSource:close()
  if previousActive then
    app.activeSprite = previousActive
  end
  local indexedImageBaseline = Image({ fromFile = indexedPath })
  local indexedPaletteBaseline = Palette({ fromFile = indexedPath })
  local indexedExpected = Tileset.imageToRgba(indexedImageBaseline, indexedPaletteBaseline)
  local spriteCountBeforeLoad = #app.sprites
  local indexedSheet = Tileset.loadSheet(indexedPath)
  assert(#app.sprites == spriteCountBeforeLoad, "indexed tileset load leaked a document")
  assert(app.activeSprite == previousActive, "indexed tileset load changed the active document")
  assert(indexedSheet.image.width == 4 and indexedSheet.image.height == 2)
  assert(Tileset.imageToRgba(indexedSheet.image, indexedSheet.palette) == indexedExpected)
end)

local slicerPreview = TilesetSlicer.newPreview()
assert(slicerPreview:setImage(fixturePng))
slicerPreview:setCharPath(fixtureChar)
assert(slicerPreview:setLayout({ columns = 16, rows = 16, margin = 0, spacing = 0 }))
assert(slicerPreview.layout.tileWidth == 8 and slicerPreview.layout.tileHeight == 8)
assert(slicerPreview.layout.count == 256 and slicerPreview.characters[66] == "A")

-- A Playscii header drives the preview and loader, with unique keys for every tile.
local generated = utf8.char(0xf0002)
local candidate = H.withTempFile("asemode-playscii", ".char", function(playsciiPath)
  local playsciiText = "// sample\r\nRename allowed.png\r\n16, 16\r\n !!\r\n// end\r\n"
  U.write(playsciiPath, playsciiText)
  slicerPreview:setCharPath(playsciiPath)
  assert(not slicerPreview:setLayout({ columns = 8, rows = 16 }))
  assert(slicerPreview.layoutError:find("declares", 1, true))
  assert(slicerPreview:setLayout({}))
  local function candidateFromPreview(preview, colorMode)
    return Loader.tilesetCandidate({
      imagePath = preview.imagePath,
      charPath = preview.charPath,
      image = preview.sheetImage,
      palette = preview.sheetPalette,
      map = preview.charMap,
      layout = preview.layout,
      colorMode = colorMode or "remap",
      maskMode = "textmode",
    })
  end
  local built = candidateFromPreview(slicerPreview, "native")
  assert(built.columns == 16 and built.rows == 16 and built.count == 256)
  assert(built.characters[2] == "!" and built.characters[3] == generated)
  assert(slicerPreview.characters[3] == generated)
  local adapter = slicerPreview.deck.adapter
  local view = slicerPreview.deck:viewState()
  local firstSubtitle = adapter:hudSummary(adapter:itemByIndex(1), view).subtitle
  assert(firstSubtitle:find("EXCLAMATION MARK", 1, true), firstSubtitle)
  local variantSubtitle = adapter:hudSummary(adapter:itemByIndex(2), view).subtitle
  assert(
    variantSubtitle:find("#2", 1, true)
      and variantSubtitle:find("Variant", 1, true)
      and variantSubtitle:find("U+0021", 1, true),
    variantSubtitle
  )
  local thirdSubtitle = adapter:hudSummary(adapter:itemByIndex(3), view).subtitle
  assert(thirdSubtitle:find("#3", 1, true), thirdSubtitle)
  assert(built.tilePixels:sub(257, 512) ~= built.tilePixels:sub(513, 768))

  -- Saving uses the selected preview even after the source map changes on disk.
  U.write(playsciiPath, playsciiText .. "// changed after preview\n")
  local snapshotCandidate = candidateFromPreview(slicerPreview, "native")
  assert(snapshotCandidate.portableTileset.id == built.portableTileset.id)
  assert(snapshotCandidate.tilePixels == built.tilePixels)

  -- Selecting the map again refreshes the preview and changes its characters.
  U.write(playsciiPath, playsciiText:gsub(" !!", " ?~"))
  slicerPreview:setCharPath(playsciiPath, true)
  assert(slicerPreview.characters[2] == "?" and slicerPreview.characters[3] == "~")
  local refreshedCandidate = candidateFromPreview(slicerPreview, "native")
  assert(refreshedCandidate.portableTileset.id ~= built.portableTileset.id)
  assert(refreshedCandidate.tilePixels == built.tilePixels)
  assert(
    Loader.inspectTileset(fixturePng, playsciiPath).portableTileset.id
      == refreshedCandidate.portableTileset.id
  )
  return built
end)

local playsciiStage = library:stageTileset(candidate, "Playscii test")
library:commit(playsciiStage)
local reloaded = Library.new(library.preferences)
assert(not reloaded.error, reloaded.error)
assert(reloaded:resource(ursaStaged.id).portableTileset.id == URSA_TILESET_ID)
local saved = reloaded:resource(playsciiStage.id)
assert(saved.portableTileset.id == candidate.portableTileset.id)
assert(saved.characters[3] == generated and saved.tilePixels == candidate.tilePixels)

-- 4. Verify live FontImportPreview glyph grid, rasterization, and clipping in real Aseprite
local FontImportPreview = require("src.ui.font_import_preview")
local fontCandidate = Loader.inspect(root .. "/assets/fonts/atascii.ttf")
local fontPreview = FontImportPreview.new()
fontPreview:setCandidate(fontCandidate)
fontPreview:setOptions({ pixelSize = 8 })
assert(fontPreview.profile and fontPreview.profile.cellWidth == 8 and #fontPreview.allGlyphs > 32)
local deck = fontPreview.deck
local moduleName = "src.unicode.names"
local previousPath, previousModule = package.path, package.loaded[moduleName]
-- The dialog can paint after the extension's module search path has been restored.
package.path, package.loaded[moduleName] = "", nil
local ok, summary =
  pcall(deck.adapter.hudSummary, deck.adapter, deck:inspectedItem(), deck:viewState())
package.path, package.loaded[moduleName] = previousPath, previousModule
assert(ok, summary)
assert(summary.subtitle:find("LATIN CAPITAL LETTER A", 1, true), summary.subtitle)
fontPreview:setOptions({ pixelSize = 14, cellWidth = 8, cellHeight = 8 })
assert(fontPreview.profile.clippedGlyphs > 0)
fontPreview:clearCache()

controller:close()
H.pass("tileset-import-export")
