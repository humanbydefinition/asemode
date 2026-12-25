local root = assert(app.params.root)
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
local H = require("tests.host.helpers.bootstrap")
local Controller = require("src.ui.controller")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Edit = require("src.document.edit")
local Validate = require("src.document.validate")
local controller = Controller.new({ preferences = {} })
local function job()
  return H.bundledJob(controller, "atascii", { characters = "AB" })
end
local sprite, layer = Model.create(job(), 4, 3, true, "transparent")
app.sprite, app.layer = sprite, layer
Edit.insert(sprite, layer, 1, "AB", 0, 0, "#ffffffff", "#000000ff")
app.command.NewFrame({ content = "cellinked" })
assert(layer:cel(1).image.id == layer:cel(2).image.id, "frames must share an image")
local fitted = H.bundledJob(controller, "atascii", {
  pixelSize = 16,
  fit = { characters = Edit.characters(sprite, layer) },
})
assert(
  fitted.profile.pixelSize < 16 and fitted.fit.primaryClipped == 0,
  string.format("fit size %s, clipped %s", fitted.profile.pixelSize, fitted.fit.primaryClipped)
)
local id = Profile.install(sprite, fitted, true)
Edit.replaceFont(sprite, layer, id)
assert(Model.meta(layer).fontProfileId == id and #Validate.run(sprite) == 0)
assert(layer:cel(1).image.id == layer:cel(2).image.id, "replacement must preserve linked cels")
for _, cel in ipairs(layer.cels) do
  local meta = Profile.decode(layer, cel.image:getPixel(0, 0))
  assert(meta and meta.glyphKey == "A")
end

local secondJob = H.bundledJob(controller, "bescii", { characters = "AB" })
local secondId = Profile.install(sprite, secondJob, true)
Edit.replaceCelFont(sprite, layer, 1, secondId)
assert(Model.celProfileId(sprite, layer, 1) == secondId)
assert(Model.celProfileId(sprite, layer, 2) == Model.meta(layer).fontProfileId)
assert(layer:cel(1).image.id ~= layer:cel(2).image.id, "retargeting a linked subset must unlink it")
assert(#Validate.run(sprite) == 0)

app.frame = sprite.frames[2]
app.command.NewFrame({ content = "cellinked" })
assert(layer:cel(2).image.id == layer:cel(3).image.id)
Edit.replaceCelsFont(sprite, layer, { 2, 3 }, secondId)
assert(
  layer:cel(2).image.id == layer:cel(3).image.id,
  "retargeting the full linked group must keep it linked"
)
for frame = 2, 3 do
  assert(Model.celProfileId(sprite, layer, frame) == secondId)
end
Edit.replaceFont(sprite, layer, id)
for _, cel in ipairs(layer.cels) do
  assert(Model.celProfileId(sprite, layer, cel) == id)
  assert(Model.meta(cel).fontProfileId == nil, "layer replacement must clear cel overrides")
end
assert(#Validate.run(sprite) == 0)
assert(layer:cel(2).image.id == layer:cel(3).image.id, "layer replacement must retain full links")
sprite:close()
controller:close()
H.pass("replace-font")
