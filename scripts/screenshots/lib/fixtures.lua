-- Shared fixture files and deterministic sprite/layer state helpers for screenshot suites.
local U = require("src.core.util")
local Loader = require("src.fonts.loader")
local Tileset = require("src.fonts.tileset")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Settings = require("src.session.settings")
local RecentHistory = require("src.session.recent_history")

local M = {}

local ATASCII_PORTABLE_ID =
  "sfnt-v1-sha256:5dc3724aa3be1efcc9663bcaa87b0275b993f58ccbf17352c47f81737a2e20cb"

local function writeSampleRgbaTileset(path)
  local img = Image(32, 16, ColorMode.RGB)
  local pc = app.pixelColor
  local clear = pc.rgba(0, 0, 0, 0)
  img:clear(clear)
  local palettes = {
    { pc.rgba(255, 92, 92, 255), pc.rgba(255, 210, 110, 255) },
    { pc.rgba(86, 204, 242, 255), pc.rgba(220, 245, 255, 255) },
    { pc.rgba(111, 207, 151, 255), pc.rgba(232, 255, 198, 255) },
    { pc.rgba(187, 107, 217, 255), pc.rgba(255, 184, 232, 255) },
    { pc.rgba(242, 153, 74, 255), pc.rgba(255, 235, 153, 255) },
    { pc.rgba(45, 156, 219, 255), pc.rgba(160, 232, 255, 255) },
    { pc.rgba(235, 87, 87, 255), pc.rgba(255, 255, 255, 255) },
    { pc.rgba(39, 174, 96, 255), pc.rgba(180, 255, 210, 255) },
  }
  for idx = 0, 7 do
    local tx = (idx % 4) * 8
    local ty = (idx // 4) * 8
    local primary, accent = palettes[idx + 1][1], palettes[idx + 1][2]
    for y = 1, 6 do
      for x = 1, 6 do
        local border = x == 1 or x == 6 or y == 1 or y == 6
        local diag = (x + y) % 2 == (idx % 2)
        if border then
          img:drawPixel(tx + x, ty + y, primary)
        elseif diag then
          img:drawPixel(tx + x, ty + y, accent)
        end
      end
    end
  end
  img:saveAs(path)
end

function M.setup(controller, root, output)
  local sampleFontPath = output .. "/sample-user-font.ttf"
  local rgbaTilesetImagePath = output .. "/sample-rgba-tileset.png"
  local blankJsonPath = output .. "/blank.textmode.json"
  local cleanV41JsonPath = output .. "/clean-v4.1.textmode.json"
  local multiFrameCleanJsonPath = output .. "/multiframe-clean.textmode.json"
  local warningsJsonPath = output .. "/warnings.textmode.json"
  local tilesetImportJsonPath = output .. "/tileset-import.textmode.json"

  U.write(sampleFontPath, Loader.resource("atascii").bytes)
  writeSampleRgbaTileset(rgbaTilesetImagePath)

  U.write(
    blankJsonPath,
    '{"format":"textmode.document","formatVersion":"4.1.0","frames":[{"durationMs":100,"layers":[]}]}'
  )

  local cleanRows = {}
  local sampleGlyphs = { "A", "B", "C", "D", "#", "@", "*", "+" }
  for row = 0, 9 do
    local cells = {}
    for col = 0, 19 do
      local ch = sampleGlyphs[((row * 20 + col) % #sampleGlyphs) + 1]
      local fg = ((row + col) % 2 == 0) and "#ffffffff" or "#55aaffff"
      cells[#cells + 1] = string.format(
        '{"x":%d,"y":%d,"character":"%s","foreground":"%s","background":"#000000ff","transform":{"invert":false,"flipX":false,"flipY":false,"rotation":0}}',
        col,
        row,
        ch,
        fg
      )
    end
    cleanRows[#cleanRows + 1] = "[" .. table.concat(cells, ",") .. "]"
  end
  local cleanDoc = table.concat({
    '{"format":"textmode.document","formatVersion":"4.1.0","frames":[',
    '{"durationMs":100,"layers":[',
    '{"id":"Title","visible":true,"opacity":1,"blendMode":"normal","offsetX":0,"offsetY":0,"rotationZ":0,',
    '"font":{"id":"' .. ATASCII_PORTABLE_ID .. '","name":"ATASCII"},',
    '"grid":{"cols":20,"rows":10,"cellWidth":8,"cellHeight":8},',
    '"cells":{"encoding":"object-rows-v1","rows":[' .. table.concat(cleanRows, ",") .. "]}}",
    "]}]}",
  })
  U.write(cleanV41JsonPath, cleanDoc)

  local function makeGridRows(cols, rows, char, fg, bg)
    local out = {}
    for row = 0, rows - 1 do
      local cells = {}
      for col = 0, cols - 1 do
        cells[#cells + 1] = string.format(
          '{"x":%d,"y":%d,"character":"%s","foreground":"%s","background":"%s","transform":{"invert":false,"flipX":false,"flipY":false,"rotation":0}}',
          col,
          row,
          char,
          fg,
          bg
        )
      end
      out[#out + 1] = "[" .. table.concat(cells, ",") .. "]"
    end
    return "[" .. table.concat(out, ",") .. "]"
  end

  local multiFrameDoc = table.concat({
    '{"format":"textmode.document","formatVersion":"4.1.0","frames":[',
    '{"durationMs":100,"layers":[',
    '{"id":"Foreground","visible":true,"opacity":1,"blendMode":"normal","offsetX":0,"offsetY":0,"rotationZ":0,',
    '"font":{"id":"' .. ATASCII_PORTABLE_ID .. '","name":"ATASCII"},',
    '"grid":{"cols":4,"rows":2,"cellWidth":8,"cellHeight":8},',
    '"cells":{"encoding":"object-rows-v1","rows":'
      .. makeGridRows(4, 2, "A", "#ffffffff", "#000000ff")
      .. "}},",
    '{"id":"Backdrop","visible":true,"opacity":1,"blendMode":"normal","offsetX":0,"offsetY":0,"rotationZ":0,',
    '"font":{"id":"' .. ATASCII_PORTABLE_ID .. '","name":"ATASCII"},',
    '"grid":{"cols":4,"rows":2,"cellWidth":8,"cellHeight":8},',
    '"cells":{"encoding":"object-rows-v1","rows":'
      .. makeGridRows(4, 2, "B", "#55aaffff", "#000000ff")
      .. "}}",
    "]},",
    '{"durationMs":100,"layers":[',
    '{"id":"Foreground","visible":true,"opacity":1,"blendMode":"normal","offsetX":0,"offsetY":0,"rotationZ":0,',
    '"font":{"id":"' .. ATASCII_PORTABLE_ID .. '","name":"ATASCII"},',
    '"grid":{"cols":4,"rows":2,"cellWidth":8,"cellHeight":8},',
    '"cells":{"encoding":"object-rows-v1","rows":'
      .. makeGridRows(4, 2, "C", "#ffffffff", "#000000ff")
      .. "}}",
    "]}]}",
  })
  U.write(multiFrameCleanJsonPath, multiFrameDoc)

  local warningCell =
    '{"x":0,"y":0,"character":"\\u2603","foreground":"#ffffffff","background":"#000000ff","transform":{"invert":false,"flipX":false,"flipY":false,"rotation":30}}'
  local warningDoc = table.concat({
    '{"format":"textmode.document","formatVersion":"4.0.0","frames":[',
    '{"durationMs":100,"layers":[',
    '{"id":"Bad\\u0001Name","visible":true,"opacity":0.5,"blendMode":"normal","offsetX":4,"offsetY":0,"rotationZ":0,',
    '"font":{"id":"invalid-font-id","name":"BadFont"},',
    '"grid":{"cols":1,"rows":1,"cellWidth":8,"cellHeight":8},',
    '"cells":{"encoding":"object-rows-v1","rows":[[' .. warningCell .. "]]}},",
    '{"id":"Layer 2","visible":true,"opacity":1,"blendMode":"normal","offsetX":0,"offsetY":0,"rotationZ":0,',
    '"grid":{"cols":1,"rows":1,"cellWidth":8,"cellHeight":8},',
    '"cells":{"encoding":"object-rows-v1","rows":[[' .. warningCell .. "]]}}",
    "]},",
    '{"durationMs":100,"layers":[',
    '{"id":"Bad\\u0001Name","visible":true,"opacity":1,"blendMode":"normal","offsetX":0,"offsetY":0,"rotationZ":0,',
    '"grid":{"cols":2,"rows":1,"cellWidth":4,"cellHeight":8},',
    '"cells":{"encoding":"object-rows-v1","rows":[[',
    warningCell,
    ',{"x":1,"y":0,"character":"A","foreground":"#ffffffff","background":"#000000ff","transform":{"invert":false,"flipX":false,"flipY":false,"rotation":0}}]]}}',
    "]}]}",
  })
  U.write(warningsJsonPath, warningDoc)

  local tilesetDoc = table.concat({
    '{"format":"textmode.document","formatVersion":"4.1.0","frames":[',
    '{"durationMs":100,"layers":[',
    '{"id":"Sprites","visible":true,"opacity":1,"blendMode":"normal","offsetX":0,"offsetY":0,"rotationZ":0,',
    '"tileset":{"id":"tileset-v1-sha256:0000000000000000000000000000000000000000000000000000000000000001","name":"Pixel Tiles","colorMode":"native"},',
    '"grid":{"cols":4,"rows":2,"cellWidth":8,"cellHeight":8},',
    '"cells":{"encoding":"object-rows-v1","rows":'
      .. makeGridRows(4, 2, "!", "#ffffffff", "#00000000")
      .. "}},",
    '{"id":"Overlay","visible":true,"opacity":1,"blendMode":"normal","offsetX":0,"offsetY":0,"rotationZ":0,',
    '"font":{"id":"' .. ATASCII_PORTABLE_ID .. '","name":"ATASCII"},',
    '"grid":{"cols":4,"rows":2,"cellWidth":8,"cellHeight":8},',
    '"cells":{"encoding":"object-rows-v1","rows":'
      .. makeGridRows(4, 2, "A", "#ffffffff", "#000000ff")
      .. "}}",
    "]}]}",
  })
  U.write(tilesetImportJsonPath, tilesetDoc)

  local job = controller.library
    :job({ kind = "bundled", id = "atascii" }, { pixelSize = 8 })
    :finish()
  local sprite, layer = Model.create(job, 24, 16, false, "white")
  app.sprite, app.layer = sprite, layer
  sprite.selection:select(Rectangle(0, 0, 32, 32))

  local cel = layer:cel(app.frame)
    or sprite:newCel(layer, app.frame, Image(24, 16, ColorMode.TILEMAP), Point(0, 0))
  local savedLayerMeta = U.copy(Model.meta(layer))

  local fixtures = {
    root = root,
    output = output,
    job = job,
    sprite = sprite,
    layer = layer,
    cel = cel,
    savedLayerMeta = savedLayerMeta,
    sampleFontPath = sampleFontPath,
    ursaTilesetImagePath = root .. "/assets/tilesets/UrsaFont.png",
    ursaTilesetCharPath = root .. "/assets/tilesets/UrsaFont.char",
    rgbaTilesetImagePath = rgbaTilesetImagePath,
    blankJsonPath = blankJsonPath,
    cleanV41JsonPath = cleanV41JsonPath,
    multiFrameCleanJsonPath = multiFrameCleanJsonPath,
    warningsJsonPath = warningsJsonPath,
    tilesetImportJsonPath = tilesetImportJsonPath,
    oversizedCellsJsonPath = root .. "/tests/test-documents/oversized-cells.textmode.json",
    allWarningsJsonPath = root .. "/tests/test-documents/all-warnings.textmode.json",
    exportJsonPath = root .. "/tests/fixtures/browser/export.textmode.json",
    legacyJsonPath = root .. "/tests/fixtures/portable/legacy-all-v1.1.json",
    missingJsonPath = output .. "/missing-artwork.textmode.json",
  }

  function fixtures:path(filename)
    return self.output .. "/" .. filename
  end

  function fixtures:stageSampleTileset(name, colorMode)
    local loaded = Tileset.loadSheet(self.rgbaTilesetImagePath)
    local layout = Loader.resolveTilesetLayout(loaded.image.width, loaded.image.height, nil, {
      columns = 4,
      rows = 2,
    })
    local candidate = Loader.tilesetCandidate({
      imagePath = self.rgbaTilesetImagePath,
      image = loaded.image,
      palette = loaded.palette,
      layout = layout,
      colorMode = colorMode or "native",
      maskMode = "textmode",
    })
    local displayName = name or "Pixel Gems"
    candidate.portableName = displayName
    candidate.portableTileset.name = displayName
    local staged = controller.library:stageTileset(candidate, displayName)
    controller.library:commit(staged)
    for _, entry in ipairs(controller.library:catalog()) do
      if entry.id == staged.id then
        return staged, entry
      end
    end
    return staged, nil
  end

  function fixtures:refreshTiles()
    self.cel = self.layer:cel(app.frame)
      or self.sprite:newCel(self.layer, app.frame, Image(24, 16, ColorMode.TILEMAP), Point(0, 0))
    self.savedLayerMeta = U.copy(Model.meta(self.layer))
    local profileId = self.savedLayerMeta.fontProfileId
    Profile.ensureCharacters(self.sprite, profileId, { "\u{2603}" })
    self.profileId = profileId
    self.tileA = Profile.orientedTile(self.sprite, profileId, "A", "#ffffffff", "#000000ff", 0)
    self.tileB = Profile.orientedTile(self.sprite, profileId, "B", "#55aaffff", "#000000ff", 0)
    self.tileMissing =
      Profile.orientedTile(self.sprite, profileId, "\u{2603}", "#ffffffff", "#000000ff", 0)
  end

  function fixtures:clearCells()
    self:refreshTiles()
    self.cel.image:clear()
    self.cel.position = Point(0, 0)
  end

  function fixtures:populateSampleCells()
    self:clearCells()
    self.cel.image:putPixel(0, 0, self.tileA)
    self.cel.image:putPixel(1, 0, self.tileB)
    self.cel.image:putPixel(0, 1, self.tileB)
    self.cel.image:putPixel(1, 1, self.tileA)
  end

  function fixtures:reset()
    for i = #app.sprites, 1, -1 do
      local candidate = app.sprites[i]
      if candidate ~= self.sprite then
        candidate:close()
      end
    end
    app.sprite, app.layer = self.sprite, self.layer
    self.layer.isEditable = true
    Model.setMeta(self.layer, U.copy(self.savedLayerMeta))
    Profile.invalidate()
    self.sprite.selection:select(Rectangle(0, 0, 32, 32))
    controller.plugin.preferences.newSpriteDefaults = nil
    controller.plugin.preferences.stampClickTarget = nil
    controller.plugin.preferences.glyphGridSize = nil
    controller.plugin.preferences.lastExportFolder = self.output
    RecentHistory.clear(controller.plugin.preferences)
    Settings.resetGlyphViews(controller.plugin.preferences)
    controller.library:reset()
    controller.library.error = nil
    controller.tasks.active = nil
    controller.drawing:setColors(nil, "#ffffffff", "#000000ff")
    self:populateSampleCells()
  end

  fixtures:populateSampleCells()
  return fixtures
end

return M
