-- Run in Aseprite batch mode with --script-param root=<repository>.
local root = assert(app.params.root)
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
local U = require("src.core.util")
local Import = require("src.document.portable_import")
local Model = require("src.document.model")
local Export = require("src.document.portable_export")
local Validate = require("src.document.validate")
local Controller = require("src.ui.controller")
local controller = Controller.new({ preferences = {} })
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
  local exported =
    Export.export(output.sprite, output.layers[1], 1, { target = "all", frames = "all" })
  assert(#exported.document.frames == #result.document.frames)
  for i, frame in ipairs(result.document.frames) do
    assert(#exported.document.frames[i].layers == #frame.layers)
    assert(exported.document.frames[i].layers[1].blendMode == frame.layers[1].blendMode)
  end
  output.sprite:close()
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
controller:close()
print("PASS portable import preparation, commit, and export")
