local U = require("src.core.util")
local Base = require("src.document.base")
local Profile = require("src.document.profile")
local M = {}
local pc = app.pixelColor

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

---Run a callback while guaranteeing restoration of app.sprite, app.layer, and app.frame.
---@param fn fun(): any Callback to execute.
---@return any result Callback return value.
function M.withRestoredSite(fn)
  local previousSprite, previousLayer, previousFrame = app.sprite, app.layer, app.frame
  local ok, result = pcall(fn)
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
    error(result, 0)
  end
  return result
end

---Separate one cel from its linked peers using Aseprite's native UnlinkCel command.
---@param sprite Sprite Active document.
---@param cel Cel Cel to unlink.
---@param message? string Error message on failure.
function M.unlinkCel(sprite, cel, message)
  U.check(app and app.command and app.command.UnlinkCel, "Aseprite cannot unlink this cel")
  app.sprite, app.layer, app.frame = sprite, cel.layer, cel.frame
  local ok, result = pcall(function()
    return app.command.UnlinkCel()
  end)
  U.check(ok and result ~= false, message or "Aseprite could not unlink a cel before remapping it")
end

---Count how many cels across all leaf layers share each cel.image.id.
---@param sprite Sprite Document to scan.
---@return table<any, integer> counts Peer counts keyed by image id.
---@return table<any, Cel[]> peersByImage Lists of cels keyed by image id.
function M.peerCounts(sprite)
  local counts, peersByImage = {}, {}
  for _, layer in ipairs(Base.layers(sprite)) do
    for _, cel in ipairs(layer.cels or {}) do
      local id = cel.image.id
      counts[id] = (counts[id] or 0) + 1
      local list = peersByImage[id]
      if not list then
        list = {}
        peersByImage[id] = list
      end
      list[#list + 1] = cel
    end
  end
  return counts, peersByImage
end

---Build a remapped tilemap image from a source image and an index table.
---@param source Image Source tilemap image.
---@param tileMap table<integer, integer> Old-to-new tile index lookup.
---@param missingMessage? string Error message when a used index is absent from tileMap.
---@return Image image Remapped tilemap image.
function M.mapTileImage(source, tileMap, missingMessage)
  local image = Image(source.width, source.height, ColorMode.TILEMAP)
  for pixel in source:pixels() do
    local value = pixel()
    local index, flags = pc.tileI(value), pc.tileF(value)
    if index > 0 then
      local replacement = tileMap[index]
      U.check(replacement, missingMessage or "An Asemode cel references a missing paint tile")
      value = pc.tile(replacement, flags)
    end
    image:drawPixel(pixel.x, pixel.y, value)
  end
  return image
end

---Remap tile values for selected cels while preserving safe linked groups.
---@param sprite Sprite Document containing the cels.
---@param descriptors table[] Items `{ layer, cel, sourceId, targetId }`.
---@param flagsTransform? fun(flags: integer): integer Tile orientation transform.
function M.cels(sprite, descriptors, flagsTransform)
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

  local _, peersByImage = M.peerCounts(sprite)

  M.withRestoredSite(function()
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
          local meta, flags = Profile.decode(item.layer, value)
          if meta then
            U.check(
              not meta.fontProfileId or meta.fontProfileId == item.sourceId,
              "A cel contains a tile from a different font profile"
            )
            values[value] = Profile.orientedTile(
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
      local peers = peersByImage[group.imageId] or {}
      if #peers == 0 then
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
            M.unlinkCel(sprite, item.cel)
          end
        end
        for _, item in ipairs(group.items) do
          item.cel.image = remappedImage(item)
        end
      end
    end
  end)
end

---Adapt layer remaps to the cel-granular operation.
---@param sprite Sprite Document containing the layers.
---@param layers table[] Items `{ layer, id, targetId }`.
---@param flagsTransform? fun(flags: integer): integer Tile orientation transform.
function M.layers(sprite, layers, flagsTransform)
  local descriptors = {}
  for _, item in ipairs(layers) do
    for _, cel in ipairs(item.layer.cels) do
      descriptors[#descriptors + 1] = {
        layer = item.layer,
        cel = cel,
        sourceId = Base.celProfileId(sprite, item.layer, cel),
        targetId = item.targetId,
      }
    end
  end
  M.cels(sprite, descriptors, flagsTransform)
end

---Restore saved cel profiles after a native canvas transform and remap tile orientations.
---@param sprite Sprite Active sprite.
---@param layers table[] Layer snapshots `{ layer, id, cels = { [frameNumber] = { profileId } } }`.
---@param flagsTransform fun(flags: integer): integer Tile orientation transform.
---@param remapFn? fun(sprite: Sprite, descriptors: table[], flagsTransform: fun(flags: integer): integer) Optional remap implementation.
function M.restoreAndRemapCels(sprite, layers, flagsTransform, remapFn)
  local remaps = {}
  for _, item in ipairs(layers) do
    for _, cel in ipairs(item.layer.cels) do
      local before = item.cels[cel.frameNumber]
      if before then
        Profile.bindCel(cel, before.profileId, item.id)
        remaps[#remaps + 1] = {
          layer = item.layer,
          cel = cel,
          sourceId = before.profileId,
          targetId = before.profileId,
        }
      end
    end
  end
  (remapFn or M.cels)(sprite, remaps, flagsTransform)
end

return M
