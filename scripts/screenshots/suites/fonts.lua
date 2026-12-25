-- Suite: Fonts & Tilesets Library, Importers & Previews
local Loader = require("src.fonts.loader")

return function(ctx)
  local harness, controller, fixtures = ctx.harness, ctx.controller, ctx.fixtures

  -- Main Fonts & Tilesets browser states before user tilesets are added.
  local fontLib = harness:open(function()
    controller.font:importFont()
  end)
  fontLib:capture("font")
  fontLib:set("filter", "Tilesets")
  fontLib:capture("font-tilesets-empty")
  fontLib:set("filter", "All")
  fontLib:close()

  -- Reactive Fonts & Tilesets on a multi-frame sprite (whole-layer and multi-cel timeline scopes).
  app.command.NewFrame({ content = "cellinked" })
  app.command.NewFrame({ content = "cellinked" })
  app.range.layers = { fixtures.layer }
  local fontMultiFrame = harness:open(function()
    controller.font:importFont()
  end)
  fontMultiFrame:capture("font-multiframe-layer")
  app.range.frames = { 1, 2 }
  harness:wait(4)
  fontMultiFrame:capture("font-cel-selection"):close()
  app.range:clear()
  fixtures.sprite:deleteFrame(3)
  fixtures.sprite:deleteFrame(2)
  app.frame = fixtures.sprite.frames[1]

  -- Fonts & Tilesets on an unmanaged RGB sprite (shows Cell dimensions inputs).
  local unmanagedSprite = Sprite(64, 64, ColorMode.RGB)
  app.sprite = unmanagedSprite
  local fontUnmanaged = harness:open(function()
    controller.font:importFont()
  end)
  fontUnmanaged:capture("font-unmanaged"):close()
  unmanagedSprite:close()
  app.sprite, app.layer = fixtures.sprite, fixtures.layer

  -- Import Font: empty state and loaded Loupe Deck state.
  local fontsForUpload = harness:open(function()
    controller.font:importFont()
  end)
  local fontUpload = fontsForUpload:clickAndOpen("uploadFont")
  fontUpload:capture("font-upload-empty")
  fontUpload:set("path", fixtures.sampleFontPath)
  fontUpload:capture("font-upload"):close()

  -- Import Tileset: empty, Playscii .char loaded, invalid grid error, Native RGBA, and duplicate alert.
  local tilesetDlg = fontsForUpload:clickAndOpen("uploadTileset")
  tilesetDlg:capture("tileset-import-empty")
  tilesetDlg:set("tsPath", fixtures.ursaTilesetImagePath)
  tilesetDlg:set("tsCharPath", fixtures.ursaTilesetCharPath)
  tilesetDlg:capture("tileset-import")
  tilesetDlg:set("tsColumns", "7")
  tilesetDlg:capture("tileset-import-error")
  tilesetDlg:set("tsPath", fixtures.rgbaTilesetImagePath)
  tilesetDlg:click("tsClearChar")
  tilesetDlg:set("tsColumns", "4"):set("tsRows", "2")
  tilesetDlg:set("tsColorMode", "Native tile colors (RGBA)")
  tilesetDlg:set("tsDisplayName", "Pixel Gems")
  tilesetDlg:canvasKey("tsPreview", "ArrowRight")
  tilesetDlg:capture("tileset-import-rgba")
  tilesetDlg:click("tsSaveLibrary")
  harness:wait(2)

  -- Re-import the same tileset to capture the duplicate user tileset alert.
  local dupTilesetDlg = fontsForUpload:clickAndOpen("uploadTileset")
  dupTilesetDlg:set("tsPath", fixtures.rgbaTilesetImagePath)
  dupTilesetDlg:set("tsColumns", "4"):set("tsRows", "2")
  dupTilesetDlg:set("tsColorMode", "Native tile colors (RGBA)")
  dupTilesetDlg:set("tsDisplayName", "Pixel Gems Copy")
  dupTilesetDlg:click("tsSaveLibrary", {
    alert = { id = "alert-duplicate-user-tileset", result = 1 },
  })

  -- Fonts & Tilesets with a user tileset selected (shows Color mode + checkerboard specimen).
  fontsForUpload:set("filter", "Tilesets")
  fontsForUpload:capture("font-tileset"):close()

  -- Empty Manage User Library before staging user assets.
  controller.library:reset()
  local fontsForManage = harness:open(function()
    controller.font:importFont()
  end)
  local manageEmpty = fontsForManage:clickAndOpen("manageUserFonts")
  manageEmpty:capture("manage-user-fonts"):close()
  fontsForManage:close()

  -- Loading: Build Glyph Masks via Add Textmode Layer.
  local addLayer = harness:open(function()
    controller.font:addLayer()
  end)
  local loadingPreview = addLayer:clickAndOpen("addLayer", {
    loading = "loading-build-glyph-masks",
  })
  loadingPreview:close()
  addLayer:close()

  -- Font Metrics Preview: clean SFNT, clipping + missing glyphs, and native tileset.
  local fitJob = Loader.bundled("atascii", {
    pixelSize = 8,
    cellWidth = 8,
    cellHeight = 8,
    fit = { characters = { "A" } },
  }):finish()
  local previewClean = harness:open(function()
    controller.font:preview(fitJob, function() end, fixtures.sprite)
  end)
  previewClean:capture("font-metrics-preview"):close()

  local previewScope = harness:open(function()
    controller.font:preview(
      fitJob,
      function() end,
      fixtures.sprite,
      nil,
      { label = "Text 1 · Frame 2", linked = true }
    )
  end)
  previewScope:capture("font-metrics-preview-scope"):close()

  local clippingCandidate = Loader.inspect(fixtures.sampleFontPath)
  local clippingJob = Loader.candidate(clippingCandidate, "Custom ATASCII", {
    pixelSize = 16,
    cellWidth = 8,
    cellHeight = 8,
  })
  Loader.ensureCharacters(clippingJob, { "\u{2603}" })
  clippingJob:finish()
  local previewClipping = harness:open(function()
    controller.font:preview(clippingJob, function() end, fixtures.sprite)
  end)
  previewClipping:capture("font-metrics-preview-clipping"):close()

  local _, tsEntry = fixtures:stageSampleTileset("Pixel Gems", "native")
  assert(tsEntry, "Expected staged sample tileset entry")
  local tilesetJob = controller.library
    :job(tsEntry, { colorMode = "native", cellWidth = 8, cellHeight = 8 })
    :finish()
  local previewTileset = harness:open(function()
    controller.font:preview(tilesetJob, function() end, fixtures.sprite)
  end)
  previewTileset:capture("font-metrics-preview-tileset"):close()

  -- Stage a custom font alongside the tileset for duplicate font alert and Manage User Library states.
  local candidate = Loader.inspect(fixtures.sampleFontPath)
  local staged = controller.library:stage(candidate, "Custom ATASCII")
  controller.library:commit(staged)

  local fontsParentFlow = harness:open(function()
    controller.font:importFont()
  end)
  local fontsUploadFlow = fontsParentFlow:clickAndOpen("uploadFont")
  fontsUploadFlow:set("path", fixtures.sampleFontPath)
  fontsUploadFlow:set("displayName", "Custom ATASCII")
  fontsUploadFlow:set("size", "16")
  fontsUploadFlow:click("saveFontToLibrary", {
    alert = { id = "alert-duplicate-user-font", result = 1 },
  })
  fontsParentFlow:close()

  local fontsPopulated = harness:open(function()
    controller.font:importFont()
  end)
  local managePopulated = fontsPopulated:clickAndOpen("manageUserFonts")
  managePopulated:capture("manage-user-fonts-populated")
  managePopulated:set("userFilter", "Tilesets")
  managePopulated:capture("manage-user-fonts-tileset")
  managePopulated:click("remove", {
    alert = { id = "alert-remove-user-item", result = 2 },
  })
  managePopulated:close()
  fontsPopulated:close()

  controller.library.error =
    "Saved font library could not be read: Invalid user font library payload"
  local fontsError = harness:open(function()
    controller.font:importFont()
  end)
  fontsError:capture("font-library-error")
  local manageCorrupt = fontsError:clickAndOpen("manageUserFonts")
  manageCorrupt:capture("manage-user-fonts-corrupt")
  manageCorrupt:click("resetUserLibrary", {
    alert = { id = "alert-reset-user-library", result = 1 },
  })
  manageCorrupt:close()
  fontsError:close()
end
