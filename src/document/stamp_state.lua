local U = require("src.core.util")
local Repertoire = require("src.fonts.repertoire")
local Json = require("src.portable.json")
local Model = require("src.document.model")
local Profile = require("src.document.profile")

local M = {}
local FIELD = "stampStateJson"
local MAX_BYTES = 32768

---Resolve the active Model implementation or loaded test override.
---@return table model Active model module.
local function currentModel()
  return package.loaded["src.document.model"] or Model
end

---Resolve the active Profile implementation or loaded test override.
---@return table profile Active profile module.
local function currentProfile()
  return package.loaded["src.document.profile"] or Profile
end

---Check whether a table contains valid stamp properties.
---@param stamp any Candidate stamp table.
---@return boolean valid True if stamp has valid glyph, colors, and transform flags.
local function validStamp(stamp)
  local pc = app.pixelColor
  return type(stamp) == "table"
    and pcall(Repertoire.scalar, stamp.glyph)
    and U.isHexColor(stamp.fg)
    and U.isHexColor(stamp.bg)
    and math.type(stamp.flags) == "integer"
    and stamp.flags >= 0
    and stamp.flags & ~(pc.TILE_XFLIP | pc.TILE_YFLIP | pc.TILE_DFLIP) == 0
    and (stamp.empty == nil or type(stamp.empty) == "boolean")
end

---Validate and serialize primary and optional secondary stamp state.
---@param value table Stamp state to encode.
---@return string json Compact JSON representation.
function M.encode(value)
  assert(validStamp(value.primary), "Invalid primary stamp state")
  assert(
    value.secondary == nil or (validStamp(value.secondary) and not value.secondary.empty),
    "Invalid secondary stamp state"
  )
  return Json.stringify({
    version = 1,
    primary = value.primary,
    secondary = value.secondary or Json.null,
  }, { pretty = false })
end

---Validate and normalize one profile's saved stamp state.
---@param value any Candidate stamp state.
---@return table? state Valid normalized value, or nil when invalid.
local function normalize(value)
  if
    type(value) ~= "table"
    or (value.version ~= nil and value.version ~= 1)
    or not validStamp(value.primary)
    or (
      value.secondary ~= nil
      and value.secondary ~= Json.null
      and (not validStamp(value.secondary) or value.secondary.empty)
    )
  then
    return nil
  end
  return {
    primary = value.primary,
    secondary = value.secondary ~= Json.null and value.secondary or nil,
  }
end

---Decode the saved per-layer profile map.
---@param layer Layer Layer containing the state.
---@return table? byProfile Parsed profile map, or nil when absent or invalid.
---@return string? error Error for invalid saved data.
local function readMap(layer)
  local raw = currentModel().meta(layer)[FIELD]
  if raw == nil then
    return {}
  end
  if type(raw) ~= "string" or #raw > MAX_BYTES then
    return nil, "Invalid saved Asemode stamp state"
  end
  local ok, value = pcall(Json.parse, raw)
  if not ok or type(value) ~= "table" then
    return nil, "Invalid saved Asemode stamp state"
  end
  local byProfile = {}
  if value.version == 1 then
    local legacy = normalize(value)
    if not legacy then
      return nil, "Invalid saved Asemode stamp state"
    end
    local defaultId = currentModel().meta(layer).fontProfileId
    if defaultId then
      byProfile[defaultId] = legacy
    end
  elseif value.version == 2 and type(value.byProfile) == "table" then
    for profileId, state in pairs(value.byProfile) do
      if type(profileId) ~= "string" or profileId == "" or not normalize(state) then
        return nil, "Invalid saved Asemode stamp state"
      end
      byProfile[profileId] = normalize(state)
    end
  else
    return nil, "Invalid saved Asemode stamp state"
  end
  return byProfile
end

---Encode a version 2 map of profile IDs to stamp states.
---@param byProfile table<string, table> Stamp values keyed by profile ID.
---@return string json Compact JSON representation.
local function encodeMap(byProfile)
  local encodedProfiles = {}
  for profileId, state in pairs(byProfile) do
    assert(type(profileId) == "string" and profileId ~= "", "Invalid font profile identifier")
    assert(validStamp(state.primary), "Invalid primary stamp state")
    assert(
      state.secondary == nil or (validStamp(state.secondary) and not state.secondary.empty),
      "Invalid secondary stamp state"
    )
    encodedProfiles[profileId] = {
      primary = state.primary,
      secondary = state.secondary or Json.null,
    }
  end
  local encoded = Json.stringify({ version = 2, byProfile = encodedProfiles }, { pretty = false })
  assert(#encoded <= MAX_BYTES, "Saved Asemode stamp state is too large")
  return encoded
end

---Replace all profile stamp states inside a caller-owned transaction.
---@param layer Layer Destination text layer.
---@param byProfile table<string, table> Stamp values keyed by profile ID.
---@return boolean changed Whether metadata was updated.
function M.replaceProfiles(layer, byProfile)
  local normalized = {}
  for profileId, state in pairs(byProfile) do
    local value = normalize(state)
    assert(type(profileId) == "string" and profileId ~= "", "Invalid font profile identifier")
    assert(value, "Invalid stamp state")
    normalized[profileId] = value
  end
  local encoded = encodeMap(normalized)
  local ModelImpl = currentModel()
  local meta = ModelImpl.meta(layer)
  if meta[FIELD] == encoded then
    return false
  end
  meta[FIELD] = encoded
  ModelImpl.setMeta(layer, meta)
  return true
end

---Read saved stamp state from a layer.
---@param layer Layer Layer containing saved metadata.
---@param profileId? string Profile whose stamps should be returned.
---@return table? state Valid state, or nil when absent or invalid.
---@return string? error Error message when saved data is invalid.
function M.read(layer, profileId)
  profileId = profileId or currentModel().meta(layer).fontProfileId
  local byProfile, problem = readMap(layer)
  if not byProfile then
    return nil, problem
  end
  return byProfile[profileId]
end

---Save stamp state on the active document when it has changed.
---@param sprite Sprite Active document.
---@param layer Layer Destination layer in the active document.
---@param value table Stamp state to save.
---@param profileId? string Profile that owns the state; defaults to the layer profile.
---@return boolean changed Whether metadata was written.
function M.write(sprite, layer, value, profileId)
  assert(
    app.sprite == sprite and layer.sprite == sprite,
    "Stamp state document is no longer active"
  )
  profileId = profileId or currentModel().meta(layer).fontProfileId
  assert(type(profileId) == "string" and profileId ~= "", "Missing stamp profile identifier")
  local byProfile = readMap(layer) or {}
  local activeProfiles = {}
  local canPrune = true
  local ProfileImpl = currentProfile()
  if type(ProfileImpl.profiles) == "function" then
    local ok, profiles = pcall(ProfileImpl.profiles, sprite)
    if ok then
      for _, profile in ipairs(profiles) do
        activeProfiles[profile.id] = true
      end
    else
      canPrune = false
    end
  end
  if canPrune then
    for id in pairs(byProfile) do
      if not activeProfiles[id] then
        byProfile[id] = nil
      end
    end
  end
  byProfile[profileId] = normalize({
    version = 1,
    primary = value.primary,
    secondary = value.secondary or Json.null,
  })
  assert(byProfile[profileId], "Invalid stamp state")
  local encoded = encodeMap(byProfile)
  local ModelImpl = currentModel()
  local meta = ModelImpl.meta(layer)
  if meta[FIELD] == encoded then
    return false
  end
  app.transaction("Remember Asemode Stamps", function()
    meta[FIELD] = encoded
    ModelImpl.setMeta(layer, meta)
  end)
  return true
end

---Ensure saved stamps remain available after a profile change.
---@param sprite Sprite Document containing the layer.
---@param layer Layer Text layer with saved stamp metadata.
---@param profileId string Font profile identifier.
function M.reconcileLayer(sprite, layer, profileId)
  local saved, problem = M.read(layer, profileId)
  if problem then
    print("[Asemode] " .. problem .. "; select a stamp to replace it.")
    return
  end
  if not saved then
    return
  end
  local ProfileImpl = currentProfile()
  for _, stamp in ipairs({ saved.primary, saved.secondary }) do
    if not stamp.empty then
      ProfileImpl.orientedTile(sprite, profileId, stamp.glyph, stamp.fg, stamp.bg, stamp.flags)
    end
  end
end

return M
