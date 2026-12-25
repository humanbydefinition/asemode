-- Run in Aseprite batch mode with --script-param root=<repository>.
local root = assert(app.params.root)
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
local U = require("src.core.util")
local Import = require("src.document.portable_import")
local Model = require("src.document.model")
local Export = require("src.document.portable_export")
local Edit = require("src.document.edit")
local Validate = require("src.document.validate")
local JSON = require("src.portable.json")
local Controller = require("src.ui.controller")
local controller = Controller.new({ preferences = {} })
assert(Import.rawLayerLabel({ id = "source-layer-id" }) == "Untitled")
assert(Import.rawLayerLabel({ id = "source-layer-id", name = "Background" }) == "Background")
for _, fixture in ipairs({
  "/tests/fixtures/portable/v4-single-layer.json",
  "/tests/test-documents/layer-variants.textmode.json",
}) do
  local result = Import.read(U.read(root .. fixture))
  assert(result.ok, result.error and result.error.message)
  local job = controller.library:job(
    { kind = "bundled", id = "atascii" },
    { pixelSize = 8, cellWidth = 8, cellHeight = 8 }
  )
  local jobs, substitutes = {}, {}
  for _, frame in ipairs(result.document.frames) do
    for _ in ipairs(frame.layers) do
      jobs[#jobs + 1], substitutes[#substitutes + 1] = job, true
    end
  end
  local plan = Import.prepareImport(
    result.document,
    { jobs = jobs, substitutes = substitutes },
    { mode = "new" }
  )
  if #result.document.frames > 1 then
    assert(plan.layerVariantsSplit and #plan.layerVariants == 2)
  end
  local output = Import.commitImport(plan, { allowClipping = true })
  assert(#output.layers > 0 and #Validate.run(output.sprite) == 0)
  if result.document.frames[1].layers[1].name == nil then
    assert(output.layers[1].name == "Untitled", "unnamed layers must use the Untitled fallback")
  end
  local exported =
    Export.export(output.sprite, output.layers[1], 1, { target = "all", frames = "all" })
  assert(#exported.document.frames == #result.document.frames)
  for i, frame in ipairs(result.document.frames) do
    assert(#exported.document.frames[i].layers == #frame.layers)
    assert(exported.document.frames[i].layers[1].blendMode == frame.layers[1].blendMode)
  end
  output.sprite:close()
end
-- The font-variants fixture changes the font of one layer across frames, so
-- import must split it into one native layer per font.
local fontVariants =
  Import.read(U.read(root .. "/tests/test-documents/font-variants.textmode.json"))
assert(fontVariants.ok, fontVariants.error and fontVariants.error.message)
local function bundledJob(id)
  return controller.library:job(
    { kind = "bundled", id = id },
    { pixelSize = 8, cellWidth = 8, cellHeight = 8 }
  )
end
local fontVariantPlan = Import.prepareImport(
  fontVariants.document,
  { jobs = { bundledJob("atascii"), bundledJob("bescii") } },
  { mode = "new" }
)
assert(fontVariantPlan.layerVariantsSplit and #fontVariantPlan.layerVariants == 2)
local variantCodes = {}
for _, diagnostic in ipairs(fontVariantPlan.diagnostics) do
  variantCodes[diagnostic.code] = true
end
assert(variantCodes["LAYER_VARIANTS"], "font change across frames must report LAYER_VARIANTS")
local fontVariantOutput = Import.commitImport(fontVariantPlan, { allowClipping = true })
assert(
  #fontVariantOutput.layers == 2,
  "font change across frames must split into two native layers"
)
assert(
  Model.meta(fontVariantOutput.layers[1]).fontProfileId
    ~= Model.meta(fontVariantOutput.layers[2]).fontProfileId,
  "split layers must use different font profiles"
)
for index, layer in ipairs(fontVariantOutput.layers) do
  assert(layer:cel(index), "split layer " .. index .. " must have a cel in its matching frame")
  assert(
    not layer:cel(3 - index),
    "split layer " .. index .. " must not have a cel in the other frame"
  )
end
assert(#Validate.run(fontVariantOutput.sprite) == 0)
-- Exporting the split variants gives each one a distinct portable ID.
fontVariantOutput.layers[1].name = "Variant A"
fontVariantOutput.layers[2].name = "Variant B"
local disjointExport = Export.export(fontVariantOutput.sprite, fontVariantOutput.layers[1], 1, {
  target = "all",
  frames = "all",
})
assert(
  disjointExport.review.layerCount == 2 and disjointExport.review.maxLayers == 1,
  "split variants must count as two exported layers"
)
assert(
  #disjointExport.document.frames[1].layers == 1
    and #disjointExport.document.frames[2].layers == 1
    and disjointExport.document.frames[1].layers[1].id
      ~= disjointExport.document.frames[2].layers[1].id,
  "disjoint variants must export with distinct IDs"
)
fontVariantOutput.sprite:newCel(
  fontVariantOutput.layers[2],
  1,
  Image(64, 24, ColorMode.TILEMAP),
  Point(0, 0)
)
local variantExport = Export.export(fontVariantOutput.sprite, fontVariantOutput.layers[1], 1, {
  target = "all",
  frames = "all",
})
local frame1Layers, frame2Layers =
  variantExport.document.frames[1].layers, variantExport.document.frames[2].layers
assert(#frame1Layers == 2, "both variants in one frame must export without a conflict")
assert(frame1Layers[1].id ~= frame1Layers[2].id, "split variants must export with distinct IDs")
assert(frame1Layers[1].name == "Variant A" and frame1Layers[2].name == "Variant B")
assert(
  #frame2Layers == 1 and frame2Layers[1].id == frame1Layers[2].id,
  "the second variant must keep its distinct ID in its own frame"
)
fontVariantOutput.sprite:close()
-- Variant suffixes must fit the codec ID limit for maximum-length source IDs.
for _, longId in ipairs({ string.rep("a", 1024), string.rep("😀", 512) }) do
  for _, frame in ipairs(fontVariants.document.frames) do
    for _, layer in ipairs(frame.layers) do
      layer.id = longId
    end
  end
  local longPlan = Import.prepareImport(
    fontVariants.document,
    { jobs = { bundledJob("atascii"), bundledJob("bescii") } },
    { mode = "new" }
  )
  local longOutput = Import.commitImport(longPlan, { allowClipping = true })
  local longExport = Export.export(longOutput.sprite, longOutput.layers[1], 1, {
    target = "all",
    frames = "all",
  })
  local firstId = longExport.document.frames[1].layers[1].id
  local secondId = longExport.document.frames[2].layers[1].id
  assert(firstId ~= secondId, "maximum-length variant IDs must stay distinct")
  local function idUnits(value)
    local units = 0
    for _, codepoint in utf8.codes(value) do
      units = units + (codepoint > 0xFFFF and 2 or 1)
    end
    return units
  end
  assert(idUnits(firstId) <= 1024 and idUnits(secondId) <= 1024)
  longOutput.sprite:close()
end
-- The all-warnings fixture reports every import warning for a 1x1, 4x8 destination.
local allWarnings = Import.read(U.read(root .. "/tests/test-documents/all-warnings.textmode.json"))
assert(allWarnings.ok, allWarnings.error and allWarnings.error.message)
assert(allWarnings.warnings[1].code == "DOCUMENT_VERSION_MIGRATED")
local warningJob = controller.library
  :job({ kind = "bundled", id = "atascii" }, { pixelSize = 8, cellWidth = 4, cellHeight = 8 })
  :finish()
local targetSprite, targetLayer = Model.create(warningJob, 1, 1, true, "black")
app.activeSprite, app.layer = targetSprite, targetLayer
local warningJobs = {}
for _, frame in ipairs(allWarnings.document.frames) do
  for _ in ipairs(frame.layers) do
    warningJobs[#warningJobs + 1] = warningJob
  end
end
local warningPlan = Import.prepareImport(
  allWarnings.document,
  { jobs = warningJobs },
  Import.captureTarget(targetSprite, targetLayer, app.frame)
)
local warningCodes = {}
for _, item in ipairs(warningPlan.diagnostics) do
  warningCodes[item.code] = true
end
for _, code in ipairs({
  "FONT_CLIPPING",
  "CELL_METRICS_CHANGED",
  "LAYER_PRESENTATION_DISCARDED",
  "OPACITY_QUANTIZED",
  "LAYER_LABEL_CHANGED",
  "HIDDEN_IMPORTED_CELLS",
  "MISSING_GLYPHS_AS_SPACES",
  "CELL_ROTATION_ROUNDED",
  "LAYER_VARIANTS",
}) do
  assert(warningCodes[code], "all-warnings fixture did not report " .. code)
end
assert(warningPlan.missingCharacters.cells > 0 and warningPlan.layerVariantsSplit)
local warningImport = Import.commitImport(warningPlan, {
  allowClipping = true,
  stamps = { foregroundRGBA = "#ffffffff", backgroundRGBA = "#000000ff" },
})
assert(#warningImport.layers >= 2, "all-warnings should produce split variant layers")
local StampState = require("src.document.stamp_state")
local previousPrint, messages = print, {}
print = function(message)
  messages[#messages + 1] = tostring(message)
end
for _, importedLayer in ipairs(warningImport.layers) do
  local state = assert(StampState.read(importedLayer), "imported layer is missing default stamps")
  assert(state.primary and state.primary.glyph, "imported layer has no primary stamp")
  app.layer = importedLayer
  controller.drawing:invalidateStamps()
  controller.drawing:ensureActive()
  local snapshot = controller.drawing:snapshot()
  assert(
    not snapshot.missingPrimary and not snapshot.missingSecondary,
    "imported layer reported missing stamps: " .. table.concat(messages, "; ")
  )
end
print = previousPrint
assert(#messages == 0, "imported layer emitted stamp warnings: " .. table.concat(messages, "; "))
local oversized = Import.read(U.read(root .. "/tests/test-documents/oversized-cells.textmode.json"))
assert(oversized.ok, oversized.error and oversized.error.message)
local oversizedOk, oversizedError = pcall(function()
  return controller.library:job(
    { kind = "bundled", id = "atascii" },
    { pixelSize = 512, cellWidth = 512, cellHeight = 512 }
  )
end)
assert(
  not oversizedOk and tostring(oversizedError):find("Font masks exceed 128 MiB", 1, true),
  "oversized-cells test document must trigger the font mask resource limit"
)
targetSprite:close()

-- Compact and formatted export files round-trip through the production read and staging paths.
local roundTripJob = controller.library
  :job({ kind = "bundled", id = "atascii" }, { pixelSize = 8, cellWidth = 8, cellHeight = 8 })
  :finish()
local animSprite, animLayer, animProfileId = Model.create(roundTripJob, 2, 2, true, "transparent")
local animLayer2 = Model.addLayer(animSprite, animProfileId, "Overlay")
animLayer.name, animLayer2.name = "Text 1", "Credits"
app.sprite, app.layer = animSprite, animLayer
Edit.insert(animSprite, animLayer, 1, "AB", 0, 0, "#ff0000ff", "#000000ff")
Edit.insert(animSprite, animLayer2, 1, "CD", 0, 1, "#00ff00ff", "#000000ff")
animSprite.frames[1].duration = 0.111
animSprite:newEmptyFrame()
animSprite.frames[2].duration = 0.237
animSprite:newEmptyFrame()
animSprite.frames[3].duration = 0.083
Edit.insert(animSprite, animLayer, 3, "BA", 0, 0, "#0000ffff", "#000000ff")
assert(#Validate.run(animSprite) == 0, "round-trip fixture sprite failed validation")

local createdAt, generatorVersion = "2026-12-24T00:00:00Z", "1.3.0"
local compactExport = Export.export(animSprite, animLayer, 1, {
  target = "all",
  frames = "all",
  pretty = false,
  createdAt = createdAt,
  generatorVersion = generatorVersion,
})
local formattedExport = Export.export(animSprite, animLayer, 1, {
  target = "all",
  frames = "all",
  pretty = true,
  createdAt = createdAt,
  generatorVersion = generatorVersion,
})
local defaultExport = Export.export(animSprite, animLayer, 1, {
  target = "all",
  frames = "all",
  createdAt = createdAt,
  generatorVersion = generatorVersion,
})
assert(
  defaultExport.text == formattedExport.text,
  "omitted pretty must default to formatted output"
)
assert(compactExport.text ~= formattedExport.text)
assert(compactExport.text:sub(1, 1) == "{" and not compactExport.text:find("\n", 1, true))
assert(formattedExport.text:sub(-1) == "\n")
assert(formattedExport.text:find('\n  "format": "textmode.document"', 1, true))
assert(#compactExport.text < #formattedExport.text)
assert(#compactExport.document.frames == 3)
assert(compactExport.document.frames[1].durationMs == 111)
assert(compactExport.document.frames[2].durationMs == 237)
assert(compactExport.document.frames[3].durationMs == 83)
assert(#compactExport.document.frames[1].layers == 2)
assert(#compactExport.document.frames[2].layers == 0)
assert(#compactExport.document.frames[3].layers == 1)
local firstLayers = compactExport.document.frames[1].layers
assert(firstLayers[1].name == "Text 1" and firstLayers[2].name == "Credits")
assert(firstLayers[1].font and firstLayers[1].font.id:match("^sfnt%-v1%-sha256:"))
assert(firstLayers[2].font and firstLayers[2].font.id == firstLayers[1].font.id)

local function assertSameSupported(left, right, label)
  assert(#left.frames == #right.frames, label .. ": frame count")
  for frameIndex, leftFrame in ipairs(left.frames) do
    local rightFrame = right.frames[frameIndex]
    assert(leftFrame.durationMs == rightFrame.durationMs, label .. ": frame duration")
    assert(#leftFrame.layers == #rightFrame.layers, label .. ": frame layer count")
    for layerIndex, leftLayer in ipairs(leftFrame.layers) do
      local rightLayer = rightFrame.layers[layerIndex]
      assert(leftLayer.id == rightLayer.id, label .. ": layer id")
      assert(leftLayer.name == rightLayer.name, label .. ": layer name")
      assert(leftLayer.visible == rightLayer.visible and leftLayer.opacity == rightLayer.opacity)
      assert(leftLayer.blendMode == rightLayer.blendMode, label .. ": blend mode")
      assert(
        leftLayer.grid.cols == rightLayer.grid.cols and leftLayer.grid.rows == rightLayer.grid.rows
      )
      assert((leftLayer.font == nil) == (rightLayer.font == nil), label .. ": font reference")
      if leftLayer.font then
        assert(leftLayer.font.id == rightLayer.font.id, label .. ": font id")
      end
      assert(
        (leftLayer.tileset == nil) == (rightLayer.tileset == nil),
        label .. ": tileset reference"
      )
      if leftLayer.tileset then
        assert(
          leftLayer.tileset.id == rightLayer.tileset.id
            and leftLayer.tileset.colorMode == rightLayer.tileset.colorMode
        )
      end
      for y, leftRow in ipairs(leftLayer.cells.rows) do
        local rightRow = rightLayer.cells.rows[y]
        for x, leftCell in ipairs(leftRow) do
          local rightCell = rightRow[x]
          assert(leftCell.character == rightCell.character, label .. ": character")
          assert(leftCell.foreground == rightCell.foreground, label .. ": foreground")
          assert(leftCell.background == rightCell.background, label .. ": background")
          for _, key in ipairs({ "invert", "flipX", "flipY", "rotation" }) do
            assert(leftCell.transform[key] == rightCell.transform[key], label .. ": transform")
          end
        end
      end
    end
  end
end

local tempPrefix = app.fs.joinPath(app.fs.tempPath, "asemode-portable-" .. tostring(Uuid()))
local compactPath = tempPrefix .. ".textmode"
local formattedPath = tempPrefix .. ".textmode.json"
U.write(compactPath, compactExport.text)
U.write(formattedPath, formattedExport.text)
assert(U.read(compactPath) == compactExport.text)
assert(U.read(formattedPath) == formattedExport.text)

local function importFile(path, substitutes)
  local parsed = Import.read(U.read(path))
  assert(parsed.ok, parsed.error and parsed.error.message)
  local jobs, flags = {}, {}
  for _, frame in ipairs(parsed.document.frames) do
    for _ in ipairs(frame.layers) do
      jobs[#jobs + 1] = roundTripJob
      flags[#flags + 1] = substitutes
    end
  end
  local plan = Import.prepareImport(
    parsed.document,
    { jobs = jobs, substitutes = flags },
    { mode = "new" }
  )
  local imported = Import.commitImport(plan, { allowClipping = true })
  assert(#Validate.run(imported.sprite) == 0, "reimported sprite failed validation")
  local reexported = Export.export(imported.sprite, imported.layers[1], 1, {
    target = "all",
    frames = "all",
    pretty = false,
    createdAt = createdAt,
    generatorVersion = generatorVersion,
  })
  return imported, parsed, reexported
end

for _, path in ipairs({ compactPath, formattedPath }) do
  local imported, parsed, reexported = importFile(path, false)
  assert(#parsed.warnings == 0, "4.2 export must not warn about migration")
  assertSameSupported(
    compactExport.document,
    reexported.document,
    "reimport " .. path:match("%.[^/]+$")
  )
  imported.sprite:close()
end

-- Different snapshot names collapse to the first explicit name on one native layer.
local namedLayer = JSON.parse(JSON.stringify(firstLayers[1]))
local renamedLayer = JSON.parse(JSON.stringify(firstLayers[1]))
namedLayer.name, renamedLayer.name = "Text 1", "Credits"
local changingNames = {
  format = "textmode.document",
  formatVersion = "4.2.0",
  frames = JSON.array({
    { durationMs = 100, layers = JSON.array({ namedLayer }) },
    { durationMs = 200, layers = JSON.array({ renamedLayer }) },
  }),
}
local namedPlan = Import.prepareImport(
  changingNames,
  { jobs = { roundTripJob, roundTripJob } },
  { mode = "new" }
)
local collapsed = false
for _, item in ipairs(namedPlan.diagnostics) do
  if item.code == "LAYER_NAMES_COLLAPSED" then
    collapsed = true
  end
end
assert(collapsed, "different frame names must report LAYER_NAMES_COLLAPSED")
local namedImport = Import.commitImport(namedPlan, { allowClipping = true })
assert(#namedImport.layers == 1 and namedImport.layers[1].name == "Text 1")
local collapsedExport = Export.export(namedImport.sprite, namedImport.layers[1], 1, {
  target = "all",
  frames = "all",
})
assert(
  collapsedExport.document.frames[1].layers[1].name == "Text 1"
    and collapsedExport.document.frames[2].layers[1].name == "Text 1",
  "re-export must use the imported native name on every cel"
)
namedImport.sprite:close()

-- Selected frame and layer scope must export only the requested snapshot.
local selectedExport = Export.export(animSprite, animLayer, 3, {
  target = "selected",
  frames = "selected",
  pretty = false,
  createdAt = createdAt,
  generatorVersion = generatorVersion,
})
assert(#selectedExport.document.frames == 1)
assert(selectedExport.document.frames[1].durationMs == 83)
assert(#selectedExport.document.frames[1].layers == 1)
assert(selectedExport.document.frames[1].layers[1].cells.rows[1][1].character == "B")
local selectedFrame1 = Export.export(animSprite, animLayer2, 1, {
  target = "selected",
  frames = "selected",
  pretty = false,
  createdAt = createdAt,
  generatorVersion = generatorVersion,
})
assert(#selectedFrame1.document.frames == 1 and #selectedFrame1.document.frames[1].layers == 1)
assert(selectedFrame1.document.frames[1].layers[1].cells.rows[2][1].character == "C")

-- Importing into an existing sprite commits in one transaction that undo can revert.
local existingSprite, existingLayer = Model.create(roundTripJob, 2, 2, true, "transparent")
app.sprite, app.layer = existingSprite, existingLayer
local singleParsed = Import.read(U.read(root .. "/tests/fixtures/portable/v4-single-layer.json"))
assert(singleParsed.ok)
local layerCountBefore, frameCountBefore = #existingSprite.layers, #existingSprite.frames
local existingTarget = Import.captureTarget(existingSprite, existingLayer, existingSprite.frames[1])
local existingPlan =
  Import.prepareImport(singleParsed.document, { jobs = { roundTripJob } }, existingTarget)
local existingImport = Import.commitImport(existingPlan, { allowClipping = true })
assert(#existingSprite.layers == layerCountBefore + 1, "existing sprite did not gain a layer")
app.sprite = existingSprite
app.undo()
assert(#existingSprite.layers == layerCountBefore, "undo did not remove the imported layer")
assert(#existingSprite.frames == frameCountBefore, "undo changed the frame count")
assert(#Validate.run(existingSprite, existingLayer) == 0, "undo left the destination invalid")
existingSprite:close()

-- All 19 Create-compatible blend modes survive import and export. Frame 2
-- changes hslHue to divide for the same source layer, so import must split
-- that layer into native variants.
local blendModes = {
  { "normal", BlendMode.NORMAL },
  { "additive", BlendMode.ADDITION },
  { "multiply", BlendMode.MULTIPLY },
  { "screen", BlendMode.SCREEN },
  { "subtract", BlendMode.SUBTRACT },
  { "darken", BlendMode.DARKEN },
  { "lighten", BlendMode.LIGHTEN },
  { "overlay", BlendMode.OVERLAY },
  { "softLight", BlendMode.SOFT_LIGHT },
  { "hardLight", BlendMode.HARD_LIGHT },
  { "colorDodge", BlendMode.COLOR_DODGE },
  { "colorBurn", BlendMode.COLOR_BURN },
  { "difference", BlendMode.DIFFERENCE },
  { "exclusion", BlendMode.EXCLUSION },
  { "hslHue", BlendMode.HSL_HUE },
  { "hslSaturation", BlendMode.HSL_SATURATION },
  { "hslColor", BlendMode.HSL_COLOR },
  { "hslLuminosity", BlendMode.HSL_LUMINOSITY },
  { "divide", BlendMode.DIVIDE },
}
for _, entry in ipairs(blendModes) do
  assert(entry[2] ~= nil, "Aseprite host lacks a blend-mode constant for " .. entry[1])
end
local blendResult = Import.read(U.read(root .. "/tests/test-documents/blend-modes.textmode.json"))
assert(blendResult.ok, blendResult.error and blendResult.error.message)
local blendJobs, blendSubstitutes = {}, {}
for _, frame in ipairs(blendResult.document.frames) do
  for _ in ipairs(frame.layers) do
    blendJobs[#blendJobs + 1], blendSubstitutes[#blendSubstitutes + 1] = roundTripJob, true
  end
end
local blendPlan = Import.prepareImport(
  blendResult.document,
  { jobs = blendJobs, substitutes = blendSubstitutes },
  { mode = "new" }
)
assert(blendPlan.layerVariantsSplit, "the blend-mode change must split the hslHue layer")
assert(
  #blendPlan.layerVariants == 20,
  "expected 20 native layer variants, got " .. #blendPlan.layerVariants
)
local blendImport = Import.commitImport(blendPlan, { allowClipping = true })
assert(#Validate.run(blendImport.sprite) == 0, "blend-mode sprite failed validation")
assert(#blendImport.layers == 20, "expected 20 imported layers, got " .. #blendImport.layers)
local nativeCounts = {}
for _, layer in ipairs(blendImport.layers) do
  nativeCounts[layer.blendMode] = (nativeCounts[layer.blendMode] or 0) + 1
end
for _, entry in ipairs(blendModes) do
  local expectedCount = entry[1] == "divide" and 2 or 1
  assert(
    nativeCounts[entry[2]] == expectedCount,
    "native blend mode for " .. entry[1] .. " must appear " .. expectedCount .. " time(s)"
  )
end
local blendExport =
  Export.export(blendImport.sprite, blendImport.layers[1], 1, { target = "all", frames = "all" })
assert(#blendExport.document.frames == 2)
assert(#blendExport.document.frames[1].layers == 19)
local exportedById = {}
for _, layer in ipairs(blendExport.document.frames[1].layers) do
  exportedById[layer.id] = layer.blendMode
end
for _, entry in ipairs(blendModes) do
  assert(exportedById[entry[1]] == entry[1], "export must preserve blend mode " .. entry[1])
end
assert(#blendExport.document.frames[2].layers == 1)
assert(blendExport.document.frames[2].layers[1].id == "hslHue")
assert(blendExport.document.frames[2].layers[1].blendMode == "divide")
blendImport.sprite:close()
local blendDocument = JSON.parse(U.read(root .. "/tests/test-documents/blend-modes.textmode.json"))
blendDocument.frames[1].layers[1].blendMode = "customBlend"
local blendRejected = Import.read(JSON.stringify(blendDocument))
assert(not blendRejected.ok and blendRejected.error.code == "UNSUPPORTED_BLEND_MODE")
assert(blendRejected.error.path == "$.frames[0].layers[0].blendMode")
app.sprite, app.layer = animSprite, animLayer

-- Invalid inputs and native validation failures leave the active document untouched.
app.sprite, app.layer = animSprite, animLayer
local activeBefore = app.sprite
local malformed = Import.read("{not json")
assert(not malformed.ok and malformed.error.code == "INVALID_JSON")
assert(app.sprite == activeBefore)
local v3 = Import.read(U.read(root .. "/tests/fixtures/portable/v3-single-layer.json"))
assert(not v3.ok and v3.error.code == "UNSUPPORTED_VERSION")
local legacyProject = Import.read('{"format":"create.textmode.art.project","version":1}')
assert(not legacyProject.ok and legacyProject.error.code == "UNSUPPORTED_FORMAT")
assert(legacyProject.error.message:find("Create", 1, true))
assert(legacyProject.error.message:find("Textmode Document", 1, true))
local compressedProject = Import.read("TMP2not-a-real-project")
assert(not compressedProject.ok and compressedProject.error.code == "UNSUPPORTED_FORMAT")
assert(compressedProject.error.message:find("Create", 1, true))
assert(compressedProject.error.message:find("Textmode Document", 1, true))
local tooSmall = Import.read(compactExport.text, { maxBytes = 1 })
assert(not tooSmall.ok and tooSmall.error.code == "LIMIT_EXCEEDED")
local badDocument = JSON.parse(compactExport.text)
badDocument.frames[1].layers[1].cells.rows[1][1].transform.invert = true
local badPath = tempPrefix .. ".invalid.textmode"
U.write(badPath, JSON.stringify(badDocument))
local badNative = Import.read(U.read(badPath))
assert(not badNative.ok and badNative.error.code == "UNSUPPORTED_CELL_TRANSFORM")
assert(badNative.error.path:match("%.transform%.invert$"))
assert(app.sprite == activeBefore, "rejected import changed the active sprite")

os.remove(compactPath)
os.remove(formattedPath)
os.remove(badPath)
animSprite:close()
controller:close()
print("PASS portable import preparation, commit, export, and compact .textmode round trips")
