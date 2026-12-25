-- Schema v1 -> v2 upgrade and Schema v2 shared paint compaction.
local U = require("src.core.util")
local Base = require("src.document.base")
local Profile = require("src.document.profile")
local StampState = require("src.document.stamp_state")
local Validate = require("src.document.validate")
local Remap = require("src.document.remap")
local M = {}
local pc = app.pixelColor

---Upgrade a validated v1 document to one shared v2 paint tileset.
---The caller must include this operation in the transaction that needs v2 data.
---@param sprite Sprite Managed Schema v1 document.
---@return Tileset paint Shared Schema v2 paint tileset.
function M.upgradeToV2(sprite)
  local version = Base.schemaVersion(sprite)
  if version == 2 then
    local paint = Base.sharedPaintTileset(sprite)
    U.check(paint, "Schema v2 document has no unique shared paint tileset")
    return paint
  end
  U.check(version == 1, "Only a Schema v1 Asemode document can be upgraded")
  local issues = Validate.run(sprite)
  U.check(#issues == 0, Validate.text(issues))

  local geometry = Base.geometry(sprite)
  local oldPaints = {}
  for _, tileset in ipairs(sprite.tilesets) do
    local metadata = Base.meta(tileset)
    if metadata.schemaVersion == 1 and metadata.role == "paint" then
      oldPaints[#oldPaints + 1] = tileset
    end
  end
  local sharedPaint = Base.createSharedPaint(sprite, geometry.cellWidth, geometry.cellHeight)
  local indexMaps, deduplicated = {}, {}
  for _, oldPaint in ipairs(oldPaints) do
    local tileMap = { [0] = 0 }
    for index = 1, #oldPaint - 1 do
      local oldTile = oldPaint:tile(index)
      local metadata = Base.meta(oldTile)
      local key = U.key(
        metadata.fontProfileId or Base.meta(oldPaint).fontProfileId,
        metadata.glyphKey,
        metadata.foregroundRGBA,
        metadata.backgroundRGBA,
        metadata.orientation or 0
      ) .. "\0" .. tostring(metadata.imageHash)
      local newIndex = deduplicated[key]
      if not newIndex then
        local countOk, bytesOk =
          Profile.checkVariantBudget(#sharedPaint - 1, geometry.cellWidth, geometry.cellHeight)
        U.check(countOk, "Shared paint tiles exceed the 65535 tile limit during upgrade")
        U.check(bytesOk, "Shared paint tiles exceed the 128 MiB limit during upgrade")
        local newTile = sprite:newTile(sharedPaint)
        newTile.image = oldTile.image:clone()
        Base.setMeta(newTile, metadata)
        newIndex = newTile.index
        deduplicated[key] = newIndex
      end
      tileMap[index] = newIndex
    end
    indexMaps[Base.meta(oldPaint).fontProfileId] = tileMap
  end

  -- Keep links when every linked cel uses the same legacy tileset. Split only
  -- groups that would need different tile-index maps after migration.
  local peerCounts = Remap.peerCounts(sprite)
  local grouped = {}
  local allLayers = Base.layers(sprite)
  for _, layer in ipairs(allLayers) do
    if Base.layerManaged(layer) and Base.meta(layer).schemaVersion == 1 then
      local profileId = Base.meta(layer.tileset).fontProfileId
      for _, cel in ipairs(layer.cels) do
        local imageGroups = grouped[cel.image.id]
        if not imageGroups then
          imageGroups = {}
          grouped[cel.image.id] = imageGroups
        end
        local group = imageGroups[profileId]
        if not group then
          group = { profileId = profileId, cels = {} }
          imageGroups[profileId] = group
        end
        group.cels[#group.cels + 1] = cel
      end
    end
  end

  Remap.withRestoredSite(function()
    for imageId, imageGroups in pairs(grouped) do
      local groupCount, managedCount = 0, 0
      for _, group in pairs(imageGroups) do
        groupCount = groupCount + 1
        managedCount = managedCount + #group.cels
      end
      if groupCount > 1 or managedCount ~= peerCounts[imageId] then
        for _, group in pairs(imageGroups) do
          for _, cel in ipairs(group.cels) do
            Remap.unlinkCel(
              sprite,
              cel,
              "Aseprite could not unlink a cel during the schema upgrade"
            )
          end
        end
      end
      for _, group in pairs(imageGroups) do
        local tileMap = indexMaps[group.profileId]
        U.check(tileMap, "Asemode layer uses an unknown legacy paint tileset")
        local image = Remap.mapTileImage(group.cels[1].image, tileMap)
        for _, cel in ipairs(group.cels) do
          cel.image = image
        end
      end
    end
  end)

  for _, layer in ipairs(allLayers) do
    if Base.layerManaged(layer) and Base.meta(layer).schemaVersion == 1 then
      layer.tileset = sharedPaint
      local metadata = Base.meta(layer)
      metadata.schemaVersion = 2
      Base.setMeta(layer, metadata)
    end
  end
  for _, oldPaint in ipairs(oldPaints) do
    sprite:deleteTileset(oldPaint)
  end
  local spriteMetadata = Base.meta(sprite)
  spriteMetadata.schemaVersion = 2
  Base.setMeta(sprite, spriteMetadata)
  Profile.invalidate()
  return sharedPaint
end

---Upgrade a Schema v1 sprite to Schema v2 when needed and invalidate caches.
---@param sprite Sprite Candidate managed sprite.
function M.ensureV2(sprite)
  if Base.schemaVersion(sprite) == 1 then
    M.upgradeToV2(sprite)
    Profile.invalidate()
  end
end

---Compact shared paint to tiles used by cels and saved stamps.
---@param sprite Sprite Managed Schema v2 document.
---@return table<integer, integer> tileMap Old shared paint index to compact index.
function M.compactSharedPaint(sprite)
  if Base.schemaVersion(sprite) ~= 2 then
    return {}
  end
  local paint, duplicate = Base.sharedPaintTileset(sprite)
  U.check(paint and not duplicate, "Document has no unique shared paint tileset")
  local layers, usedTiles, usedProfiles = Base.layers(sprite), {}, {}
  for _, layer in ipairs(layers) do
    if Base.layerManaged(layer) and Base.meta(layer).schemaVersion == 2 then
      usedProfiles[Base.meta(layer).fontProfileId] = true
      for _, cel in ipairs(layer.cels) do
        usedProfiles[Base.celProfileId(sprite, layer, cel)] = true
        if cel.image.colorMode == ColorMode.TILEMAP then
          for pixel in cel.image:pixels() do
            local index = pc.tileI(pixel())
            if index > 0 then
              usedTiles[index] = true
            end
          end
        end
      end
    end
  end

  for _, layer in ipairs(layers) do
    if Base.layerManaged(layer) then
      local byProfile = StampState.readAll(layer)
      if byProfile then
        for id, stamps in pairs(byProfile) do
          if usedProfiles[id] then
            for _, stamp in ipairs({ stamps.primary, stamps.secondary }) do
              if type(stamp) == "table" and type(stamp.glyph) == "string" then
                pcall(function()
                  local index = Profile.index(sprite, id)
                  if index.glyphs[stamp.glyph] then
                    usedTiles[Profile.variant(
                      sprite,
                      id,
                      stamp.glyph,
                      stamp.fg,
                      stamp.bg,
                      stamp.flags or 0
                    )] =
                      true
                  end
                end)
              end
            end
          end
        end
      end
    end
  end

  local tileW, tileH = paint.grid.tileSize.width, paint.grid.tileSize.height
  local newPaint = Base.createSharedPaint(sprite, tileW, tileH)
  local tileMap, oldIndices = {}, {}
  for index in pairs(usedTiles) do
    oldIndices[#oldIndices + 1] = index
  end
  table.sort(oldIndices)
  for _, oldIndex in ipairs(oldIndices) do
    local oldTile = paint:tile(oldIndex)
    U.check(oldTile, "Asemode cel references an invalid shared paint tile")
    local countOk, bytesOk = Profile.checkVariantBudget(#newPaint - 1, tileW, tileH)
    U.check(countOk, "Shared paint tiles exceed the 65535 tile limit")
    U.check(bytesOk, "Shared paint tiles exceed the 128 MiB limit")
    local newTile = sprite:newTile(newPaint)
    newTile.image = oldTile.image:clone()
    Base.setMeta(newTile, Base.meta(oldTile))
    tileMap[oldIndex] = newTile.index
  end

  local peerCounts = Remap.peerCounts(sprite)
  local groups = {}
  for _, layer in ipairs(layers) do
    if Base.layerManaged(layer) and layer.tileset == paint then
      for _, cel in ipairs(layer.cels) do
        local group = groups[cel.image.id]
        if not group then
          group = {}
          groups[cel.image.id] = group
        end
        group[#group + 1] = cel
      end
    end
  end
  Remap.withRestoredSite(function()
    for imageId, cels in pairs(groups) do
      if #cels ~= peerCounts[imageId] then
        for _, cel in ipairs(cels) do
          Remap.unlinkCel(sprite, cel, "Aseprite could not unlink a cel during paint compaction")
        end
      end
      local image = Remap.mapTileImage(
        cels[1].image,
        tileMap,
        "Shared paint compaction omitted a used cel tile"
      )
      for _, cel in ipairs(cels) do
        cel.image = image
      end
    end
  end)

  for _, layer in ipairs(layers) do
    if Base.layerManaged(layer) and layer.tileset == paint then
      layer.tileset = newPaint
    end
  end
  sprite:deleteTileset(paint)

  for _, entry in ipairs(Profile.profiles(sprite)) do
    if not usedProfiles[entry.id] then
      sprite:deleteTileset(entry.masks)
    end
  end
  Profile.invalidate()
  return tileMap
end

return M
