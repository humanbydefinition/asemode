local U = require("src.core.util")
local Base = require("src.document.base")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Repertoire = require("src.fonts.repertoire")
local Transforms = require("src.document.transforms")
local M = {}
local pc = app.pixelColor

---Validate a document using an optional export-scoped cache.
---@param sprite Sprite Document to validate.
---@param onlyLayer Layer? Restrict validation to this layer.
---@param options table? Validation options.
---@param context table? Export-scoped validation cache.
---@return AsemodeValidationIssue[] issues Validation issues in display order.
local function run(sprite, onlyLayer, options, context)
  options = options or {}
  local issues = {}
  ---Record an issue with optional layer and grid coordinates.
  ---@param message string Problem description.
  ---@param layer? Layer Layer containing the issue.
  ---@param col? integer Cell grid column.
  ---@param row? integer Cell grid row.
  local function issue(message, layer, col, row)
    issues[#issues + 1] = { message = message, layer = layer and layer.name, col = col, row = row }
  end

  local version = Base.schemaVersion(sprite)
  if not version then
    issue("Unsupported or missing Asemode schema version")
    return issues
  end
  local ok, geometry = pcall(Model.geometry, sprite)
  if not ok then
    issue(tostring(geometry))
    return issues
  end
  local w, h = geometry.cellWidth, geometry.cellHeight
  local covered, coverageError = pcall(Model.coverage, sprite, geometry)
  if not covered then
    issue(tostring(coverageError))
  end
  if sprite.tileManagementPlugin then
    issue("Custom tile management forces pixel mode; remove its binding")
  end
  if context then
    U.check(context.sprite == sprite, "Export validation context belongs to another sprite")
  else
    Profile.invalidate()
  end

  local entries, entriesById = Profile.profiles(sprite), {}
  for _, entry in ipairs(entries) do
    if type(entry.id) ~= "string" or entry.id == "" then
      issue("Font profile has an invalid identifier")
    elseif entriesById[entry.id] then
      issue("Duplicate font profile identifier: " .. tostring(entry.id))
    else
      entriesById[entry.id] = entry
    end
  end

  local frameNumber = options.frame and U.frameNumber(options.frame)
  local scopedResources = onlyLayer ~= nil and frameNumber ~= nil
  local selectedIds, requiredTiles, requiredGlyphs = {}, {}, {}
  if onlyLayer then
    if scopedResources then
      local id = Model.celProfileId(sprite, onlyLayer, frameNumber)
      if id then
        selectedIds[id] = true
      end
    else
      selectedIds = Model.layerProfiles(sprite, onlyLayer)
    end
  else
    for _, entry in ipairs(entries) do
      selectedIds[entry.id] = true
    end
  end
  if scopedResources then
    local cel = onlyLayer:cel(frameNumber)
    if cel and cel.image.colorMode == ColorMode.TILEMAP then
      for pixel in cel.image:pixels() do
        local tileIndex = pc.tileI(pixel())
        if tileIndex > 0 then
          requiredTiles[tileIndex] = true
          local tile = onlyLayer.tileset:tile(tileIndex)
          local tileMeta = tile and Model.meta(tile)
          if tileMeta and tileMeta.glyphKey then
            local profileId = tileMeta.fontProfileId
              or Model.meta(onlyLayer.tileset).fontProfileId
              or Model.meta(onlyLayer).fontProfileId
            requiredGlyphs[profileId] = requiredGlyphs[profileId] or {}
            requiredGlyphs[profileId][tileMeta.glyphKey] = true
          end
        end
      end
    end
  end

  local indexes = {}
  local function getIndex(profileId)
    if indexes[profileId] then
      return true, indexes[profileId]
    end
    if context and context.profiles[profileId] then
      indexes[profileId] = context.profiles[profileId]
      return true, indexes[profileId]
    end
    local good, index = pcall(Profile.index, sprite, profileId)
    if good then
      indexes[profileId] = index
      if context then
        context.profiles[profileId] = index
      end
    end
    return good, index
  end
  for profileId in pairs(selectedIds) do
    local good, index = getIndex(profileId)
    if good then
      if index.profile.cellWidth ~= w or index.profile.cellHeight ~= h then
        issue("Font profile grid differs: " .. index.profile.name)
      end
    else
      issue(tostring(index))
    end
  end

  local tileIssues = {}
  ---Validate one stored mask or paint tile.
  ---@param tileset Tileset Containing tileset.
  ---@param tileIndex integer Index of the tile to validate.
  ---@param role 'masks'|'paint' Tile role.
  ---@param profileId string Profile expected to own the tile.
  ---@param index table Profile index used to validate glyph membership.
  ---@return string? problem Validation error, if any.
  local function validateTile(tileset, tileIndex, role, profileId, index)
    local tile = tileset:tile(tileIndex)
    if not tile then
      return "Tile reference is out of range"
    end
    local meta = Model.meta(tile)
    local cacheKey = role .. "\0" .. tostring(profileId) .. "\0" .. tostring(tileIndex)
    local tileCache
    if context then
      tileCache = context.tiles[tileset]
      if not tileCache then
        tileCache = {}
        context.tiles[tileset] = tileCache
      end
      if tileCache[cacheKey] ~= nil then
        return tileCache[cacheKey] or nil
      end
    end
    local problem
    if
      (role == "masks" and meta.schemaVersion ~= 1)
      or (role == "paint" and meta.schemaVersion ~= 1 and meta.schemaVersion ~= 2)
      or not meta.glyphKey
    then
      problem = "Missing glyph metadata"
    elseif
      meta.schemaVersion == 2
      and (not Transforms.validFlags(meta.orientation) or meta.orientation == 0)
    then
      problem = "Invalid tile orientation"
    elseif not pcall(Repertoire.scalar, meta.glyphKey) then
      problem = "Invalid glyph identity"
    elseif meta.renderFallback ~= nil and (role ~= "masks" or meta.renderFallback ~= "space") then
      problem = "Invalid glyph fallback marker"
    elseif meta.renderFallback == "space" and not tile.image:isEmpty() then
      problem = "Fallback mask must be blank"
    elseif tile.image.width ~= w or tile.image.height ~= h then
      problem = "Edited tile dimensions"
    elseif meta.imageHash ~= U.hash(tile.image.bytes) then
      problem = "Glyph pixels were edited"
    elseif role == "paint" then
      local tileProfileId = version == 2 and meta.fontProfileId or profileId
      local profileOk, profileIndex = getIndex(tileProfileId)
      if not entriesById[tileProfileId] or not profileOk then
        problem = "Unknown font profile in paint tile"
      elseif meta.fontProfileId ~= tileProfileId or not profileIndex.glyphs[meta.glyphKey] then
        problem = "Unknown glyph or font binding"
      elseif not pcall(U.rgba, meta.foregroundRGBA) or not pcall(U.rgba, meta.backgroundRGBA) then
        problem = "Invalid cell colors"
      end
    end
    if tileCache then
      tileCache[cacheKey] = problem or false
    end
    return problem
  end

  for profileId in pairs(selectedIds) do
    local good, index = getIndex(profileId)
    if good then
      local masks = index.masks
      if masks.grid.tileSize.width ~= w or masks.grid.tileSize.height ~= h then
        issue("Tileset dimensions differ: " .. masks.name)
      end
      local empty = masks:tile(0)
      if empty and not empty.image:isEmpty() then
        issue("Tile zero must remain empty: " .. masks.name)
      end
      for tileIndex = 1, #masks - 1 do
        if tileIndex % 32 == 0 and options.checkpoint then
          options.checkpoint()
        end
        local meta = Model.meta(masks:tile(tileIndex))
        if
          not scopedResources
          or (requiredGlyphs[profileId] and requiredGlyphs[profileId][meta.glyphKey])
        then
          local problem = validateTile(masks, tileIndex, "masks", profileId, index)
          if problem then
            issue(problem .. " in " .. masks.name .. " tile " .. tileIndex)
          end
        end
      end
      if version == 1 then
        local paint = index.paint
        if paint.grid.tileSize.width ~= w or paint.grid.tileSize.height ~= h then
          issue("Tileset dimensions differ: " .. paint.name)
        end
        local emptyPaint = paint:tile(0)
        if emptyPaint and not emptyPaint.image:isEmpty() then
          issue("Tile zero must remain empty: " .. paint.name)
        end
        for tileIndex = 1, #paint - 1 do
          if not scopedResources or requiredTiles[tileIndex] then
            local problem = validateTile(paint, tileIndex, "paint", profileId, index)
            if problem then
              tileIssues[profileId .. ":" .. tileIndex] = problem
              issue(problem .. " in " .. paint.name .. " tile " .. tileIndex)
            end
          end
        end
      end
    end
  end

  local sharedPaint = version == 2 and Model.sharedPaintTileset(sprite) or nil
  local sharedCount = 0
  for _, tileset in ipairs(sprite.tilesets) do
    local meta = Model.meta(tileset)
    if meta.role == "paint" then
      if version == 2 and meta.schemaVersion == 2 then
        sharedCount = sharedCount + 1
      elseif version == 2 and meta.schemaVersion == 1 then
        issue("Schema v2 document contains a legacy paint tileset")
      elseif version == 1 and meta.schemaVersion == 2 then
        issue("Schema v1 document contains a shared paint tileset")
      end
    end
  end
  local managedCount = 0
  for _, layer in ipairs(Model.layers(sprite)) do
    local layerMeta = Model.meta(layer)
    local marked = layer.sprite == sprite and Base.supportedSchema(layerMeta.schemaVersion)
    if marked and not layer.isTilemap then
      issue("Managed text layer is no longer a tilemap", layer)
    elseif marked and layer.isTilemap then
      managedCount = managedCount + 1
      if layerMeta.schemaVersion ~= version then
        issue("Text layer schema differs from its document", layer)
      end
      local defaultId = layerMeta.fontProfileId
      if not defaultId or not entriesById[defaultId] then
        issue("Missing or unknown layer font profile", layer)
      end
      if version == 1 then
        local good, index = getIndex(defaultId)
        if not good or index.paint ~= layer.tileset then
          issue("Missing or foreign font tileset", layer)
        end
      elseif not sharedPaint or layer.tileset ~= sharedPaint then
        issue("Layer is not bound to the shared paint tileset", layer)
      end
    elseif layer.isTilemap then
      local binding = Model.meta(layer.tileset)
      if
        Base.supportedSchema(binding.schemaVersion)
        and (binding.role == "paint" or binding.role == "masks")
      then
        issue("Native tilemap uses Asemode font tiles", layer)
      end
    end
  end
  if version == 2 and managedCount > 0 and sharedCount ~= 1 then
    issue("Schema v2 document must have exactly one shared paint tileset")
  elseif version == 2 and sharedCount > 1 then
    issue("Schema v2 document has duplicate shared paint tilesets")
  end

  if version == 2 and sharedPaint then
    if sharedPaint.grid.tileSize.width ~= w or sharedPaint.grid.tileSize.height ~= h then
      issue("Tileset dimensions differ: " .. sharedPaint.name)
    end
    local empty = sharedPaint:tile(0)
    if empty and not empty.image:isEmpty() then
      issue("Tile zero must remain empty: " .. sharedPaint.name)
    end
    for tileIndex = 1, #sharedPaint - 1 do
      if not scopedResources or requiredTiles[tileIndex] then
        local tile = sharedPaint:tile(tileIndex)
        local tileMeta = Model.meta(tile)
        local profileId = tileMeta.fontProfileId
        local good, index = false, nil
        if profileId then
          good, index = getIndex(profileId)
        end
        local problem
        if not profileId or not entriesById[profileId] or not good then
          problem = "Unknown font profile in paint tile"
        else
          problem = validateTile(sharedPaint, tileIndex, "paint", profileId, index)
        end
        if problem then
          tileIssues[tostring(profileId) .. ":" .. tileIndex] = problem
          issue(problem .. " in " .. sharedPaint.name .. " tile " .. tileIndex)
        end
      end
    end
  end

  local seenImages = {}
  for _, layer in ipairs(Model.layers(sprite)) do
    if Model.layerManaged(layer) then
      local layerMeta = Model.meta(layer)
      for _, cel in ipairs(layer.cels) do
        local celId = Model.celProfileId(sprite, layer, cel)
        local existing = seenImages[cel.image.id]
        if existing and existing.profileId ~= celId then
          issue("Linked cels use different font profiles in frame " .. cel.frameNumber, layer)
        else
          seenImages[cel.image.id] = { profileId = celId, layer = layer }
        end
      end
    end
  end

  for _, layer in ipairs(Model.layers(sprite)) do
    if Model.layerManaged(layer) and (not onlyLayer or layer == onlyLayer) then
      local defaultId = Model.meta(layer).fontProfileId
      for _, cel in ipairs(layer.cels) do
        if not frameNumber or cel.frameNumber == frameNumber then
          local celId = Model.celProfileId(sprite, layer, cel)
          if type(Model.meta(cel).fontProfileId) == "string" and not entriesById[celId] then
            issue("Unknown cel font profile in frame " .. cel.frameNumber, layer)
          elseif
            Model.meta(cel).fontProfileId ~= nil
            and type(Model.meta(cel).fontProfileId) ~= "string"
          then
            issue("Invalid cel font profile in frame " .. cel.frameNumber, layer)
          elseif not entriesById[celId] then
            issue("Unknown font profile in frame " .. cel.frameNumber, layer)
          end
          if
            (cel.position.x - geometry.originX) % w ~= 0
            or (cel.position.y - geometry.originY) % h ~= 0
          then
            issue("Cel is not aligned in frame " .. cel.frameNumber, layer)
          end
          if cel.image.colorMode ~= ColorMode.TILEMAP then
            issue("Cel is no longer a tilemap", layer)
          else
            local baseCol, baseRow = Model.celOrigin(cel, geometry)
            for pixel in cel.image:pixels() do
              if pixel.x == 0 and options.checkpoint then
                options.checkpoint()
              end
              local value = pixel()
              local tileIndex, flags = pc.tileI(value), pc.tileF(value)
              if tileIndex > 0 then
                local tile = layer.tileset:tile(tileIndex)
                local tileMeta = tile and Model.meta(tile)
                local tileProfileId = version == 2 and tileMeta and tileMeta.fontProfileId
                  or Model.meta(layer.tileset).fontProfileId
                local col, row = baseCol + pixel.x, baseRow + pixel.y
                if not tile or not tileMeta or not tileMeta.glyphKey or tileProfileId ~= celId then
                  local label = version == 1 and "Foreign tile" or "Foreign font tile"
                  issue(label .. " in frame " .. cel.frameNumber, layer, col, row)
                elseif tileIssues[tostring(tileProfileId) .. ":" .. tileIndex] then
                  issue(
                    tileIssues[tostring(tileProfileId) .. ":" .. tileIndex]
                      .. " in frame "
                      .. cel.frameNumber,
                    layer,
                    col,
                    row
                  )
                end
                if (flags & pc.TILE_DFLIP) ~= 0 and w ~= h then
                  issue("Native diagonal transforms require square cells", layer, col, row)
                end
              end
            end
          end
        end
      end
      if not entriesById[defaultId] then
        issue("Layer default font profile is unavailable", layer)
      end
    end
  end
  return issues
end

---Validate an Asemode document or one of its layers.
---@param sprite Sprite Document to validate.
---@param onlyLayer Layer? Restrict validation to this layer.
---@param options table? Validation options.
---@return AsemodeValidationIssue[] issues Validation issues in display order.
function M.run(sprite, onlyLayer, options)
  return run(sprite, onlyLayer, options)
end

-- This closure owns its cache for one export operation.
---Create an export-scoped validation context with a fresh profile cache.
---@param sprite Sprite Document to validate.
---@return table context Context providing a layer validation method.
function M.exportContext(sprite)
  Profile.invalidate()
  local state = { sprite = sprite, profiles = {}, tiles = {} }
  return {
    run = function(_, layer, options)
      return run(sprite, layer, options, state)
    end,
  }
end

---Format validation issues as a short user-facing summary.
---@param issues AsemodeValidationIssue[] Validation issues.
---@return string text Summary with at most five issues.
function M.text(issues)
  if #issues == 0 then
    return "Textmode document is valid."
  end
  local lines = { #issues .. " issue(s) found in Asemode data." }
  for i = 1, math.min(5, #issues) do
    local entry = issues[i]
    lines[#lines + 1] = (entry.layer and entry.layer .. ": " or "")
      .. entry.message
      .. (entry.col and (" at cell " .. entry.col .. "," .. entry.row) or "")
  end
  if #issues > 5 then
    lines[#lines + 1] = (#issues - 5) .. " additional issue(s) not shown."
  end
  lines[#lines + 1] = "Try undoing recent edits or restoring an earlier .aseprite file."
  return table.concat(lines, "\n")
end

---Raise an error when a document or layer fails validation.
---@param sprite Sprite Document to validate.
---@param layer Layer? Restrict validation to one layer.
function M.requireValid(sprite, layer)
  local issues = M.run(sprite, layer)
  U.check(#issues == 0, M.text(issues))
end

return M
