-- Suite: Portable JSON Import & Export
local Model = require("src.document.model")
local Profile = require("src.document.profile")

return function(ctx)
  local harness, controller, fixtures = ctx.harness, ctx.controller, ctx.fixtures

  local function waitImportSettled(label)
    harness:wait(15)
    harness:waitUntil(function()
      return not controller.tasks:isActive()
    end, label or "import review", 300)
    harness:wait(2)
  end

  -- Clean v4.1.0 import: Ready to import, empty Notices tab, and all three import loading stages.
  local importJson = harness:open(function()
    controller.portable:importDocument()
  end)
  importJson:capture("import-json")
  importJson:set("file", fixtures.cleanV41JsonPath)
  local importLayers = importJson:clickAndOpen("read", {
    loading = { "loading-read-json", "loading-match-fonts", "loading-check-import" },
  })
  importLayers:capture("import-layers")
  importLayers:canvasKey("importTabs", "Digit3"):capture("import-layers-notices-empty"):close()

  -- Multi-frame clean document on the Layers tab.
  local multiJson = harness:open(function()
    controller.portable:importDocument()
  end)
  multiJson:set("file", fixtures.multiFrameCleanJsonPath)
  local multiLayers = multiJson:clickAndOpen("read")
  multiLayers:canvasKey("importTabs", "Digit2"):capture("import-layers-overrides"):close()

  -- Blank 0-layer document.
  local blankJson = harness:open(function()
    controller.portable:importDocument()
  end)
  blankJson:set("file", fixtures.blankJsonPath)
  local blankLayers = blankJson:clickAndOpen("read")
  blankLayers:capture("import-layers-blank"):close()

  -- Warnings, editable cell size + blocked preflight, font recovery, Notices tab with filters,
  -- Clipped Fonts sub-dialog, and Fit to cells.
  local warnJson = harness:open(function()
    controller.portable:importDocument()
  end)
  warnJson:set("file", fixtures.warningsJsonPath)
  local warnLayers = warnJson:clickAndOpen("read")
  warnLayers:capture("import-layers-blocked")
  warnLayers:canvasKey("importTabs", "Digit2"):capture("import-layers-paginated-recovery")
  warnLayers:set("fontOverride", "ATASCII")
  warnLayers:canvasKey("importTabs", "Digit1"):set("width", "4")
  waitImportSettled("re-checking warning import")
  warnLayers:canvasKey("importTabs", "Digit3")
  warnLayers:capture("import-layers-warnings")
  local clippedFonts = warnLayers:clickAndOpen("previewClipping")
  clippedFonts:capture("import-layers-clipped-fonts")
  clippedFonts:click("fitSelected")
  waitImportSettled("fitting the selected clipped source")
  clippedFonts:capture("import-layers-clipped-fonts-fitted")
  clippedFonts:click("fitSelected")
  waitImportSettled("resetting the clipped source fit")
  clippedFonts:close()
  warnLayers:click("fitToCells")
  waitImportSettled("fitting fonts to cells")
  warnLayers:capture("import-layers-fitted"):close()

  -- Resource-limit error with Choose smaller cells... recovery action.
  local oversizedJson = harness:open(function()
    controller.portable:importDocument()
  end)
  oversizedJson:set("file", fixtures.oversizedCellsJsonPath)
  local oversizedLayers = oversizedJson:clickAndOpen("read")
  oversizedLayers:capture("import-layers-size-recovery"):close()

  -- Destination: Add layers to active sprite with all-warnings fixture on a 1x1 (4x8) sprite.
  local smallJob = controller.library
    :job({ kind = "bundled", id = "atascii" }, { pixelSize = 8, cellWidth = 4, cellHeight = 8 })
    :finish()
  local smallSprite, smallLayer = Model.create(smallJob, 1, 1, true, "white")
  app.sprite, app.layer = smallSprite, smallLayer
  local activeJson = harness:open(function()
    controller.portable:importDocument()
  end)
  activeJson:set("file", fixtures.allWarningsJsonPath)
  local activeLayers = activeJson:clickAndOpen("read")
  activeLayers:set("destination", "Add layers to active sprite")
  waitImportSettled("checking active sprite destination import")
  activeLayers:capture("import-layers-active-sprite"):close()
  smallSprite:close()
  app.sprite, app.layer = fixtures.sprite, fixtures.layer

  -- Tileset source metadata and partial layer exclusion ("1 of 2 layer snapshots included").
  local tsJson = harness:open(function()
    controller.portable:importDocument()
  end)
  tsJson:set("file", fixtures.tilesetImportJsonPath)
  local tsLayers = tsJson:clickAndOpen("read")
  tsLayers:canvasKey("importTabs", "Digit2")
  tsLayers:set("source", false)
  waitImportSettled("checking partial tileset import")
  tsLayers:capture("import-layers-tileset-recovery"):close()

  -- Schema rejection and file access error dialogs.
  local legacyJson = harness:open(function()
    controller.portable:importDocument()
  end)
  legacyJson:set("file", fixtures.legacyJsonPath)
  local needsChanges = legacyJson:clickAndOpen("read")
  needsChanges:capture("import-needs-changes"):close()
  legacyJson:close()

  local missingJson = harness:open(function()
    controller.portable:importDocument()
  end)
  missingJson:set("file", fixtures.missingJsonPath)
  local needsChangesAccess = missingJson:clickAndOpen("read")
  needsChangesAccess:capture("import-needs-changes-access"):close()
  missingJson:close()

  -- Portable export: dialog, clean review, excluded layers + outside cells, and local tile mask warning.
  local exportDlg = harness:open(function()
    controller.document:export()
  end)
  exportDlg:capture("export"):close()

  local reviewExport = harness:open(function()
    controller.portable:exportDocument(
      fixtures.sprite,
      fixtures.layer,
      app.frame,
      { target = "all", frames = "all" },
      fixtures:path("unused.json")
    )
  end, { loading = "loading-prepare-export" })
  reviewExport:capture("review-export"):close()

  local exportNativeLayer = fixtures.sprite:newLayer()
  app.layer = fixtures.layer
  fixtures.cel.position = Point(-8, 0)
  local reviewExportWarn = harness:open(function()
    controller.portable:exportDocument(
      fixtures.sprite,
      fixtures.layer,
      app.frame,
      { target = "all", frames = "all" },
      fixtures:path("unused-warnings.json")
    )
  end)
  reviewExportWarn:capture("review-export-warnings"):close()
  fixtures.cel.position = Point(0, 0)
  fixtures.sprite:deleteLayer(exportNativeLayer)
  app.layer = fixtures.layer

  local _, tsEntry = fixtures:stageSampleTileset("Pixel Gems", "remap")
  assert(tsEntry, "Expected staged remap tileset entry")
  local alphaJob =
    controller.library:job(tsEntry, { colorMode = "remap", maskMode = "alpha" }):finish()
  local maskSprite, maskLayer = Model.create(alphaJob, 4, 2, true, "transparent")
  local maskProfileId = Model.meta(maskLayer).fontProfileId
  local maskTile = Profile.orientedTile(maskSprite, maskProfileId, "!", "#ffffffff", "#000000ff", 0)
  local maskCel = maskLayer:cel(1)
    or maskSprite:newCel(maskLayer, 1, Image(4, 2, ColorMode.TILEMAP), Point(0, 0))
  maskCel.image:putPixel(0, 0, maskTile)
  app.sprite, app.layer = maskSprite, maskLayer
  local reviewExportMask = harness:open(function()
    controller.portable:exportDocument(
      maskSprite,
      maskLayer,
      app.frame,
      { target = "all", frames = "all" },
      fixtures:path("unused-mask.json")
    )
  end)
  reviewExportMask:capture("review-export-tile-mask"):close()
  maskSprite:close()
  controller.library:reset()
  app.sprite, app.layer = fixtures.sprite, fixtures.layer
end
