local root = assert(app.params.root)
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path

local Controller = require("src.ui.controller")
local Model = require("src.document.model")
local Edit = require("src.document.edit")
local Validate = require("src.document.validate")
local NativeOperations = require("src.session.native_operations")

local controller = Controller.new({ preferences = {} })
controller:start()

local job = controller.library
  :job({ kind = "bundled", id = "atascii" }, {
    pixelSize = 8,
    cellWidth = 8,
    cellHeight = 8,
    characters = "AB",
  })
  :finish()

local sprite, layer = Model.create(job, 4, 3, true, "transparent")
app.sprite, app.layer = sprite, layer
Edit.insert(sprite, layer, 1, "AB", 0, 0, "#ffffffff", "#000000ff")
controller.drawing:prepareBoth()

-- Policy blocks pixel-mode transitions on active Asemode layers and allows regular layers.
local toggleDecision = NativeOperations.classify("ToggleTilesMode", nil, {
  sprite = sprite,
  layer = layer,
  tilemapMode = TilemapMode.TILES,
})
assert(toggleDecision.action == "block" and type(toggleDecision.tip) == "string")

local tilesetDecision = NativeOperations.classify("TilesetMode", { mode = "auto" }, {
  sprite = sprite,
  layer = layer,
  tilemapMode = TilemapMode.TILES,
})
assert(tilesetDecision.action == "block" and type(tilesetDecision.tip) == "string")

local pixelLayer = sprite:newLayer()
assert(NativeOperations.classify("ToggleTilesMode", nil, {
  sprite = sprite,
  layer = pixelLayer,
  tilemapMode = TilemapMode.TILES,
}).action == "allow")

-- Closing the panel must preserve tile-mode stamping without corrupting the document.
app.layer = layer
controller.drawing:panelClosed()
app.useTool({
  tool = "pencil",
  tile = app.fgTile,
  points = { Point(18, 2), Point(26, 2) },
  layer = layer,
  frame = 1,
  tilemapMode = TilemapMode.TILES,
  tilesetMode = TilesetMode.MANUAL,
})
local issues = Validate.run(sprite)
assert(#issues == 0, "expected zero validation issues after closed-panel tile stamping")

sprite:close()
controller:close()
print("PASS Asemode tile mode guard")
