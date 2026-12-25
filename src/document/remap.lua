local U = require("src.core.util")
local Profile = require("src.document.profile")
local Model = require("src.document.model")
local M = {}

---Resolve the active Profile module or test mock.
---@return table profile Active profile module.
local function currentProfile()
  return package.loaded["src.document.profile"] or Profile
end

---Resolve the active Model module or test mock.
---@return table model Active model module.
local function currentModel()
  return package.loaded["src.document.model"] or Model
end

---Build a stable key for cel wrappers returned by Aseprite properties.
---@param cel Cel Target cel.
---@return string key Layer and frame identity.
local function celKey(cel)
  local layer = cel.layer
  if not layer or cel.frameNumber == nil then
    return tostring(cel)
  end
  local layerId = layer and (layer.uuid or layer.id) or tostring(layer)
  return tostring(layerId) .. "\0" .. tostring(cel.frameNumber)
end

---Visit all leaf layers in a sprite.
---@param sprite Sprite Document to inspect.
---@param visit fun(layer: Layer) Layer visitor.
local function visitLayers(sprite, visit)
  local model = currentModel()
  if type(model.layers) == "function" then
    for _, layer in ipairs(model.layers(sprite)) do
      visit(layer)
    end
    return
  end
  local function walk(layers)
    for _, layer in ipairs(layers or {}) do
      if layer.isGroup then
        walk(layer.layers)
      else
        visit(layer)
      end
    end
  end
  walk(sprite and sprite.layers)
end

---Unlink one cel before replacing a subset of its shared image.
---@param sprite Sprite Active document.
---@param cel Cel Cel to unlink.
local function unlinkCel(sprite, cel)
  U.check(app and app.command and app.command.UnlinkCel, "Aseprite cannot unlink this cel")
  app.sprite, app.layer, app.frame = sprite, cel.layer, cel.frame
  local ok, result = pcall(function()
    return app.command.UnlinkCel()
  end)
  U.check(ok and result ~= false, "Aseprite could not unlink a cel before remapping it")
end

---Collect every cel that shares the supplied image with a managed cel.
---@param sprite Sprite Document containing the cel.
---@param imageId any Shared image identifier.
---@return Cel[] peers Cels that share the image identifier.
local function peersFor(sprite, imageId)
  local peers = {}
  visitLayers(sprite, function(layer)
    for _, cel in ipairs(layer.cels or {}) do
      if cel.image.id == imageId then
        peers[#peers + 1] = cel
      end
    end
  end)
  return peers
end

---Remap tile values for selected cels while preserving safe linked groups.
---@param sprite Sprite Document containing the cels.
---@param descriptors table[] Items `{ layer, cel, sourceId, targetId }`.
---@param flagsTransform? fun(flags: integer): integer Tile orientation transform.
function M.cels(sprite, descriptors, flagsTransform)
  local profile = currentProfile()
  local groups, selected = {}, {}
  for _, item in ipairs(descriptors) do
    local cel = item.cel or item.layer:cel(item.frameNumber)
    U.check(cel and item.layer, "A cel remap target was removed")
    local sourceId = item.sourceId or item.id
    local targetId = item.targetId
    U.check(type(sourceId) == "string" and type(targetId) == "string", "Missing cel font profile")
    local key = celKey(cel)
    U.check(not selected[key], "A cel was included more than once in a remap")
    selected[key] = true
    local imageId = cel.image.id
    local group = groups[imageId]
    if not group then
      group = { imageId = imageId, items = {} }
      groups[imageId] = group
    end
    group.items[#group.items + 1] = {
      cel = cel,
      layer = item.layer,
      sourceId = sourceId,
      targetId = targetId,
    }
  end

  local previousSprite, previousLayer, previousFrame = app.sprite, app.layer, app.frame
  local ok, problem = pcall(function()
    local translations = {}
    ---Translate one tilemap image into a target profile's shared paint tileset.
    ---@param item table Cel remap item.
    ---@return Image image Translated image copy.
    local function remappedImage(item)
      local pair = item.sourceId .. "\0" .. item.targetId
      local values = translations[pair]
      if not values then
        values = {}
        translations[pair] = values
      end
      local image = item.cel.image:clone()
      for pixel in image:pixels() do
        local value = pixel()
        if value ~= 0 and not values[value] then
          local meta, flags = profile.decode(item.layer, value)
          if meta then
            U.check(
              not meta.fontProfileId or meta.fontProfileId == item.sourceId,
              "A cel contains a tile from a different font profile"
            )
            values[value] = profile.orientedTile(
              sprite,
              item.targetId,
              meta.glyphKey,
              meta.foregroundRGBA,
              meta.backgroundRGBA,
              flagsTransform and flagsTransform(flags) or flags
            )
          end
        end
        if values[value] then
          pixel(values[value])
        end
      end
      return image
    end

    for _, group in pairs(groups) do
      local peers = peersFor(sprite, group.imageId)
      if #peers == 0 then
        peers = {}
        for _, item in ipairs(group.items) do
          peers[#peers + 1] = item.cel
        end
      end
      local pair = group.items[1].sourceId .. "\0" .. group.items[1].targetId
      local samePair = true
      for _, item in ipairs(group.items) do
        samePair = samePair and item.sourceId .. "\0" .. item.targetId == pair
      end
      local allPeersSelected = #peers == #group.items
      if allPeersSelected then
        for _, cel in ipairs(peers) do
          if not selected[celKey(cel)] then
            allPeersSelected = false
            break
          end
        end
      end

      if allPeersSelected and samePair then
        local image = remappedImage(group.items[1])
        -- Replacing the image on one cel keeps Aseprite's full linked group.
        group.items[1].cel.image = image
      else
        if #peers > 1 then
          for _, item in ipairs(group.items) do
            unlinkCel(sprite, item.cel)
          end
        end
        for _, item in ipairs(group.items) do
          item.cel.image = remappedImage(item)
        end
      end
    end
  end)
  if previousSprite then
    app.sprite = previousSprite
    if previousLayer then
      app.layer = previousLayer
    end
    if previousFrame then
      app.frame = previousFrame
    end
  end
  if not ok then
    error(problem, 0)
  end
end

---Adapt layer remaps to the cel-granular operation.
---@param sprite Sprite Document containing the layers.
---@param layers table[] Items `{ layer, id, targetId }`.
---@param flagsTransform? fun(flags: integer): integer Tile orientation transform.
function M.layers(sprite, layers, flagsTransform)
  local model = currentModel()
  local descriptors = {}
  for _, item in ipairs(layers) do
    for _, cel in ipairs(item.layer.cels) do
      local sourceId = item.id
      if type(model.celProfileId) == "function" then
        sourceId = model.celProfileId(sprite, item.layer, cel)
      end
      descriptors[#descriptors + 1] = {
        layer = item.layer,
        cel = cel,
        sourceId = sourceId,
        targetId = item.targetId,
      }
    end
  end
  M.cels(sprite, descriptors, flagsTransform)
end

return M
