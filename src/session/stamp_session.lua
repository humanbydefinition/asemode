local U = require("src.core.util")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Stamps = require("src.session.stamps")
local StampState = require("src.document.stamp_state")
local M = {}

-- Aseprite only updates its tile buttons when the preference changes. After
-- startup, the stored tile can already match while the button is still empty.
---Force update an Aseprite native tile preference.
---@param key string Preference property name ("fgTile" or "bgTile").
---@param tile integer Target tile index.
local function setNativeTile(key, tile)
  if app[key] == tile then
    app[key] = tile == 0 and 1 or 0
  end
  app[key] = tile
end

---Build a lookup key for one layer and font profile.
---@param layer Layer Target layer.
---@param profileId string Font profile identifier.
---@return string key Profile-specific layer key.
local function profileKey(layer, profileId)
  return tostring(layer.id or layer) .. "\0" .. profileId
end

---Show a non-intrusive tip when a tile belongs to another cel profile.
---@param sprite Sprite Active document.
---@param profileId string Expected cel font profile identifier.
local function tipForeignTile(sprite, profileId)
  if app.tip then
    local profile = Profile.index(sprite, profileId).profile
    app.tip(
      "That tile belongs to another font; pick glyphs for "
        .. profile.name
        .. " in the Asemode panel."
    )
  end
end

---Resolve default foreground and background stamp colors for a profile.
---@param profile table? Font or tileset profile metadata.
---@return string fg Default foreground RGBA color.
---@return string bg Default background RGBA color.
local function defaultStampColors(profile)
  if type(Profile.defaultStampColors) == "function" then
    return Profile.defaultStampColors(profile)
  end
  if profile and profile.kind == "tileset" and profile.colorMode == "native" then
    return "#ffffffff", "#00000000"
  end
  return "#ffffffff", "#000000ff"
end

---Find the baked or legacy square-cell paint tile index for a stamp.
---@param variants table<string, integer> Paint variant lookup table.
---@param square boolean Whether the font profile has square cells.
---@param stamp table Stamp `{ glyph, fg, bg, flags }`.
---@return boolean baked True when the oriented variant is baked.
---@return integer? legacyBase Untransformed base tile index for legacy square stamps.
local function lookupVariant(variants, square, stamp)
  local flags = stamp.flags or 0
  if variants[U.key(stamp.glyph, stamp.fg, stamp.bg, flags)] ~= nil then
    return true, nil
  end
  if flags ~= 0 and square then
    return false, variants[U.key(stamp.glyph, stamp.fg, stamp.bg, 0)]
  end
  return false, nil
end

---Create a stamp selection, color sync, and persistence collaborator.
---@param deps table Host callbacks from the drawing session.
---@return table stamps Stamp session collaborator.
function M.new(deps)
  local state = {
    glyph = "0",
    bgGlyph = "1",
    fg = "#ffffffff",
    bg = "#000000ff",
    flags = 0,
    bgFlags = 0,
    secondaryFg = "#ffffffff",
    secondaryBg = "#000000ff",
    deferred = {},
  }
  local stamps = {}

  ---Check whether the owner tracks the given sprite, layer, and profile.
  ---@param sprite Sprite? Active sprite.
  ---@param layer Layer? Active layer.
  ---@param profileId string? Active cel font profile.
  ---@return boolean matches
  local function sameProfile(sprite, layer, profileId)
    return sprite ~= nil
      and state.ownerSprite == sprite
      and state.lastLayer == layer
      and state.lastProfileId == profileId
  end

  ---Check whether the owner tracks the given target including frame.
  ---@param sprite Sprite? Active sprite.
  ---@param layer Layer? Active layer.
  ---@param frame Frame? Active frame.
  ---@param profileId string? Active cel font profile.
  ---@param requireFrame? boolean Require `frame` to be non-nil.
  ---@return boolean matches
  local function sameTarget(sprite, layer, frame, profileId, requireFrame)
    if not sameProfile(sprite, layer, profileId) then
      return false
    end
    if requireFrame then
      return frame ~= nil and state.lastFrame == frame.frameNumber
    end
    return not frame or frame.frameNumber == state.lastFrame
  end

  ---Check whether a pending color commit matches the given target.
  ---@param pending table? Pending color entry.
  ---@param sprite Sprite? Target sprite.
  ---@param layer Layer? Target layer.
  ---@param frameNumber integer Target frame number.
  ---@param profileId string? Target profile identifier.
  ---@return boolean matches
  local function samePending(pending, sprite, layer, frameNumber, profileId)
    return pending ~= nil
      and pending.sprite == sprite
      and pending.layer == layer
      and pending.profileId == profileId
      and pending.frame == frameNumber
  end

  ---Capture a serializable snapshot of the active primary and secondary stamps.
  ---@return table snapshot Stamp state snapshot.
  local function stampSnapshot()
    return {
      primary = {
        glyph = state.glyph,
        fg = state.fg,
        bg = state.bg,
        flags = state.flags,
        empty = state.primaryEmpty and true or nil,
      },
      secondary = state.bgGlyph and {
        glyph = state.bgGlyph,
        fg = state.secondaryFg,
        bg = state.secondaryBg,
        flags = state.bgFlags,
      } or nil,
    }
  end

  ---Queue stamp state persistence until site changes settle.
  ---@param key string Profile-specific layer key.
  ---@param sprite Sprite Target sprite.
  ---@param layer Layer Target layer.
  ---@param profileId string Profile that owns the snapshot.
  ---@param snapshot table Serialized stamp snapshot.
  local function queueDeferred(key, sprite, layer, profileId, snapshot)
    state.deferred[key] = {
      sprite = sprite,
      layer = layer,
      profileId = profileId,
      snapshot = snapshot,
      replaceInvalid = not state.invalidSaved,
    }
  end

  ---Return a copy of the current drawing selection and pending colors.
  ---@return table snapshot Drawing session state.
  function stamps:snapshot()
    local pending = state.pendingColors
    return {
      glyph = state.primaryEmpty and "" or state.glyph,
      primaryEmpty = state.primaryEmpty or false,
      bgGlyph = state.bgGlyph,
      fg = state.fg,
      bg = state.bg,
      flags = state.flags,
      bgFlags = state.bgFlags,
      secondaryFg = state.secondaryFg,
      secondaryBg = state.secondaryBg,
      missingPrimary = state.primaryError or false,
      missingSecondary = state.secondaryError or false,
      invalidSaved = state.invalidSaved or false,
      pendingColors = pending and {
        sprite = pending.sprite,
        layer = pending.layer,
        profileId = pending.profileId,
        frame = pending.frame,
        source = pending.source,
        quietTicks = pending.quietTicks,
      } or nil,
    }
  end

  ---Check whether pending color changes are queued.
  ---@return boolean hasPending
  function stamps:hasPendingColors()
    return state.pendingColors ~= nil
  end

  ---Clear pending color state.
  function stamps:clearPendingColors()
    state.pendingColors = nil
  end

  ---Clear cached native tile selections (called when switching observed sprites).
  function stamps:clearNativeTiles()
    state.lastTile, state.lastBgTile = nil, nil
  end

  ---Clear tracked owner when no text layer is active.
  function stamps:clearOwner()
    state.ownerSprite, state.lastLayer, state.lastFrame, state.lastProfileId = nil, nil, nil, nil
  end

  ---Discard cached stamp ownership and native tile selections.
  function stamps:invalidate()
    self:clearOwner()
    self:clearNativeTiles()
    state.historyRestore = nil
  end

  ---Clear deferred state on session shutdown.
  function stamps:clearDeferred()
    state.deferred = {}
  end

  ---Queue color synchronization for the active drawing target.
  ---@param source string Change origin.
  ---@param channel? string Changed native color channel.
  function stamps:queueColorCommit(source, channel)
    local sprite, layer, frame, profileId = deps.active()
    if not (sprite and layer) then
      state.pendingColors = nil
      return
    end
    if source == "external" and not sameTarget(sprite, layer, frame, profileId, false) then
      return
    end
    local frameNumber = frame and frame.frameNumber or 1
    local previous = state.pendingColors
    local fg, bg
    if source == "external" then
      if samePending(previous, sprite, layer, frameNumber, profileId) then
        fg = previous.source == "dialog" and state.fg or previous.fg
        bg = previous.source == "dialog" and state.bg or previous.bg
      else
        fg, bg = U.colorHex(app.fgColor), U.colorHex(app.bgColor)
      end
      if channel == nil or channel == "fgcolorchange" then
        fg = U.colorHex(app.fgColor)
      end
      if channel == nil or channel == "bgcolorchange" then
        bg = U.colorHex(app.bgColor)
      end
    end
    state.pendingColors = {
      sprite = sprite,
      layer = layer,
      profileId = profileId,
      frame = frameNumber,
      source = source,
      quietTicks = 0,
      fg = fg,
      bg = bg,
    }
  end

  ---Update session colors and optionally queue a host color commit.
  ---@param source string? Change origin; nil skips the host commit.
  ---@param foreground string? Foreground RGBA color.
  ---@param background string? Background RGBA color.
  function stamps:setColors(source, foreground, background)
    if deps.isBusy() then
      return
    end
    if source then
      self:ensureActive()
      state.invalidSaved = nil
      local pending = state.pendingColors
      if pending and pending.source == "external" then
        state.fg, state.bg = pending.fg, pending.bg
      end
    end
    if foreground then
      state.fg = foreground
    end
    if background then
      state.bg = background
    end
    state.secondaryFg, state.secondaryBg = state.fg, state.bg
    deps.changed()
    if source then
      self:queueColorCommit(source)
    end
  end

  ---Update the selected glyphs after a portable import.
  ---@param foreground string Primary glyph key.
  ---@param background string? Secondary glyph key.
  ---@param importOptions table? Destination and imported paint count.
  function stamps:setImportedStamps(foreground, background, importOptions)
    if importOptions and importOptions.destination == "new" then
      state.pendingColors = nil
    end
    if importOptions and importOptions.destination == "existing" then
      local stamp = importOptions.paintCount > 1 and 1 or 0
      setNativeTile("fgTile", stamp)
      setNativeTile("bgTile", stamp)
      background = foreground
    end
    state.glyph, state.bgGlyph, state.flags, state.bgFlags = foreground, background, 0, 0
    state.primaryEmpty = importOptions
        and importOptions.destination == "existing"
        and importOptions.paintCount <= 1
      or false
    state.primaryError, state.secondaryError = nil, nil
    state.invalidSaved = nil
    state.secondaryFg, state.secondaryBg = state.fg, state.bg
    local sprite, layer, frame, profileId = deps.active()
    if sprite then
      state.ownerSprite, state.lastLayer, state.lastFrame, state.lastProfileId =
        sprite, layer, frame and frame.frameNumber, profileId
      state.lastPersisted = nil
      state.deferred[profileKey(layer, profileId)] = nil
    end
    self:clearNativeTiles()
  end

  ---Record tile values written to the canvas in a successful edit.
  ---@param layer Layer Edited text layer.
  ---@param tiles integer[] Distinct destination tiles in write order.
  function stamps:recordDrawnTiles(layer, tiles)
    if not deps.remember or #tiles == 0 then
      return
    end
    local entries = {}
    local profileId = layer == state.lastLayer and state.lastProfileId
      or Model.celProfileId(state.ownerSprite, layer, app.frame)
    local foreign = false
    for _, value in ipairs(tiles) do
      local ok, meta, flags = pcall(Profile.decode, layer, value)
      if ok and meta and meta.fontProfileId == profileId then
        entries[#entries + 1] = {
          glyph = meta.glyphKey,
          flags = flags,
          fg = meta.foregroundRGBA,
          bg = meta.backgroundRGBA,
        }
      elseif ok and meta then
        foreign = true
      end
    end
    if foreign then
      tipForeignTile(app.sprite, profileId)
    end
    if #entries > 0 then
      deps.remember(entries)
    end
  end

  ---Prepare and select a native stamp for a glyph and colors.
  ---@param button? integer Native mouse button; defaults to primary.
  ---@param glyph? string Glyph key; defaults to the current primary glyph.
  ---@param flags? integer Orientation flags; defaults to current flags.
  ---@param fg? string Explicit foreground #rrggbbaa color; defaults to current foreground.
  ---@param bg? string Explicit background #rrggbbaa color; defaults to current background.
  function stamps:prepare(button, glyph, flags, fg, bg)
    if deps.isBusy() then
      return
    end
    local sprite, layer, frame, profileId = deps.target()
    self:ensureActive()
    state.invalidSaved = nil
    button = button or MouseButton.LEFT
    local explicitColors = fg ~= nil or bg ~= nil
    local pending = state.pendingColors
    if
      not explicitColors
      and samePending(pending, sprite, layer, frame and frame.frameNumber or 1, profileId)
      and pending.source ~= "dialog"
    then
      state.pendingColors = nil
      state.fg, state.bg = pending.fg, pending.bg
    end
    glyph, flags = glyph or state.glyph, flags == nil and state.flags or flags
    local appliedFg = fg or state.fg
    local appliedBg = bg or state.bg
    local ok, err = pcall(function()
      deps.withSuppression(function()
        deps.withUsageUnchanged(function()
          deps.onEnter()
          local tile = Profile.orientedTile(sprite, profileId, glyph, appliedFg, appliedBg, flags)
          if button == MouseButton.RIGHT then
            setNativeTile("bgTile", tile)
            state.bgGlyph, state.bgFlags, state.lastBgTile = glyph, flags, app.bgTile
            state.secondaryFg, state.secondaryBg = appliedFg, appliedBg
            state.secondaryError = nil
            if not explicitColors then
              app.fgColor, app.bgColor = U.color(state.fg), U.color(state.bg)
            end
          else
            if explicitColors then
              state.pendingColors = nil
              state.fg, state.bg = appliedFg, appliedBg
            end
            setNativeTile("fgTile", tile)
            state.glyph, state.flags, state.lastTile = glyph, flags, app.fgTile
            state.primaryEmpty = false
            state.primaryError = nil
            app.fgColor, app.bgColor = U.color(state.fg), U.color(state.bg)
          end
          deps.onScheduleModeRetry(4)
        end)
      end)
    end)
    deps.changed()
    if not ok then
      error(err, 0)
    end
  end

  ---Prepare both selected stamps and apply pending colors.
  function stamps:prepareBoth()
    local pending = state.pendingColors
    if pending and pending.source == "external" then
      state.fg, state.bg = pending.fg, pending.bg
      state.secondaryFg, state.secondaryBg = state.fg, state.bg
    end
    local bgGlyph, bgFlags = state.bgGlyph, state.bgFlags
    if not state.primaryEmpty then
      self:prepare(MouseButton.LEFT, state.glyph, state.flags)
    end
    if bgGlyph then
      self:prepare(MouseButton.RIGHT, bgGlyph, bgFlags)
    elseif state.primaryEmpty then
      deps.withSuppression(function()
        app.fgColor, app.bgColor = U.color(state.fg), U.color(state.bg)
      end)
    end
    if state.pendingColors == pending then
      state.pendingColors = nil
    end
  end

  ---Select and prepare a glyph for the requested mouse button.
  ---@param button integer Native mouse button.
  ---@param key string Glyph key.
  ---@param orientation? integer Explicit orientation, or nil for the current grid orientation.
  ---@param fg? string Explicit foreground #rrggbbaa color, or nil for current foreground.
  ---@param bg? string Explicit background #rrggbbaa color, or nil for current background.
  function stamps:selectGlyph(button, key, orientation, fg, bg)
    if deps.isBusy() then
      return
    end
    self:ensureActive()
    local flags = orientation == nil and (state.flags or 0) or orientation
    if button == MouseButton.RIGHT then
      self:prepare(MouseButton.RIGHT, key, flags, fg, bg)
    else
      state.glyph = key
      deps.changed()
      self:prepare(MouseButton.LEFT, key, flags, fg, bg)
    end
  end

  ---Check whether a stamp action applies to the current target.
  ---@param id string Stamp action identifier.
  ---@param target? integer|string Optional target.
  ---@return boolean allowed Whether the action can run.
  function stamps:canRunAction(id, target)
    local sprite, layer, frame, profileId = deps.active()
    if not sameTarget(sprite, layer, frame, profileId, false) then
      return false
    end
    return Stamps.canExecute(id, deps.isBusy(), target)
  end

  ---Apply a stamp action to the current drawing target.
  ---@param id string Stamp action identifier.
  ---@param target? integer|string Optional mouse button or string target.
  function stamps:runAction(id, target)
    U.check(not deps.isBusy(), "Finish the current Asemode operation first")
    self:ensureActive()
    local captured = Stamps.read(id, deps.isBusy(), target)
    local pending = state.pendingColors
    local matchesPending =
      samePending(pending, captured.sprite, captured.layer, captured.frame, captured.profileId)
    local fg = captured.primary and captured.primary.meta.foregroundRGBA or state.fg
    local bg = captured.primary and captured.primary.meta.backgroundRGBA or state.bg
    if matchesPending then
      if pending.source == "dialog" then
        fg, bg = state.fg, state.bg
      else
        fg, bg = U.colorHex(app.fgColor), U.colorHex(app.bgColor)
      end
    end
    local colors = matchesPending and { foregroundRGBA = fg, backgroundRGBA = bg } or nil
    local result = deps.withSuppression(function()
      return deps.withUsageUnchanged(function()
        return Stamps.apply(captured, colors, target)
      end)
    end)
    deps.onBindSprite(result.sprite)
    state.lastLayer, state.lastFrame, state.lastProfileId =
      result.layer, result.frame, result.profileId
    if result.primary then
      state.glyph, state.flags, state.lastTile =
        result.primary.meta.glyphKey, result.primary.flags, result.fgTile
      state.primaryEmpty = false
    else
      state.lastTile = result.fgTile
    end
    state.bgGlyph = result.secondary and result.secondary.meta.glyphKey or nil
    state.bgFlags, state.lastBgTile =
      result.secondary and result.secondary.flags or 0, result.bgTile
    if result.secondary then
      state.secondaryFg = result.secondary.meta.foregroundRGBA
      state.secondaryBg = result.secondary.meta.backgroundRGBA
    end
    local secondaryOnly = target == "secondary" or (MouseButton and target == MouseButton.RIGHT)
    if id == "swapColors" then
      -- Stamps.apply resolves pending colors for both stamps during a swap.
      if not secondaryOnly then
        if result.primary then
          state.fg, state.bg =
            result.primary.meta.foregroundRGBA, result.primary.meta.backgroundRGBA
        end
        state.pendingColors = nil
      elseif matchesPending then
        state.fg, state.bg = fg, bg
        state.pendingColors = nil
      end
    else
      if not secondaryOnly then
        state.fg, state.bg = fg, bg
        if not matchesPending then
          state.pendingColors = nil
        end
      end
    end
    deps.changed()
    if deps.actionComplete then
      deps.actionComplete()
    end
  end

  ---Save the current valid stamp selection on the active layer.
  function stamps:persist()
    local sprite, layer, frame, profileId = deps.active()
    if
      not sameTarget(sprite, layer, frame, profileId, true)
      or deps.isBusy()
      or state.primaryError
      or state.secondaryError
      or state.invalidSaved
    then
      return
    end
    local snapshot = stampSnapshot()
    local encoded = StampState.encode(snapshot)
    local key = profileKey(layer, profileId)
    if encoded == state.lastPersisted then
      state.deferred[key] = nil
      return
    end
    deps.withSuppression(function()
      deps.withUsageUnchanged(function()
        StampState.write(sprite, layer, snapshot, profileId)
      end)
    end)
    state.lastPersisted = encoded
    state.deferred[key] = nil
  end

  ---Restore saved or default stamp selection for a text layer.
  ---@param sprite Sprite Active document.
  ---@param layer Layer Active text layer.
  ---@param frame? Frame Active frame.
  ---@param profileId? string Effective cel font profile.
  function stamps:restore(sprite, layer, frame, profileId)
    frame = frame or app.frame
    profileId = profileId or Model.celProfileId(sprite, layer, frame)
    local frameNumber = frame and frame.frameNumber
    local key = profileKey(layer, profileId)
    local saved, problem = StampState.read(layer, profileId)
    local deferred = state.deferred[key]
    if deferred then
      saved = deferred.snapshot
    elseif not saved then
      local index = Profile.index(sprite, profileId)
      local variants = Profile.paintVariants(index)
      local square = index.profile ~= nil and index.profile.cellWidth == index.profile.cellHeight
      local defaultFg, defaultBg = defaultStampColors(index.profile)
      local function carried(glyph, fg, bg, flags)
        if not glyph or not index.glyphs[glyph] then
          return nil
        end
        local stamp = { glyph = glyph, fg = fg, bg = bg, flags = flags or 0 }
        local baked, legacy = lookupVariant(variants, square, stamp)
        if baked or legacy ~= nil then
          return stamp
        end
      end
      local primary, secondary = Profile.defaultStamps(index, true)
      primary, secondary = primary or "0", secondary or primary or "0"
      local carriedPrimary
      if state.lastProfileId ~= profileId then
        carriedPrimary = carried(state.glyph, state.fg, state.bg, state.flags)
      end
      saved = {
        primary = carriedPrimary or { glyph = primary, fg = defaultFg, bg = defaultBg, flags = 0 },
        secondary = carried(state.bgGlyph, state.secondaryFg, state.secondaryBg, state.bgFlags)
          or { glyph = secondary, fg = defaultFg, bg = defaultBg, flags = 0 },
      }
    end
    local primary, secondary = saved.primary, saved.secondary
    local fgTile, bgTile, missingPrimary, missingSecondary
    deps.withSuppression(function()
      local index = Profile.index(sprite, profileId)
      local variants = Profile.paintVariants(index)
      local square = index.profile ~= nil and index.profile.cellWidth == index.profile.cellHeight
      local function exists(stamp)
        local baked, legacy = lookupVariant(variants, square, stamp)
        return baked or legacy ~= nil
      end
      local function resolveTile(stamp)
        if not stamp or stamp.empty then
          return 0
        end
        local flags = stamp.flags or 0
        local baked, legacy = lookupVariant(variants, square, stamp)
        if not baked and legacy then
          return app.pixelColor.tile(legacy, flags)
        end
        return Profile.orientedTile(sprite, profileId, stamp.glyph, stamp.fg, stamp.bg, flags)
      end
      local ready = (primary.empty or exists(primary)) and (not secondary or exists(secondary))
      if ready then
        fgTile = resolveTile(primary)
        bgTile = resolveTile(secondary)
      else
        missingPrimary = not primary.empty and not exists(primary)
        missingSecondary = secondary and not exists(secondary) or false
        fgTile = not primary.empty and not missingPrimary and resolveTile(primary) or 0
        bgTile = secondary and not missingSecondary and resolveTile(secondary) or 0
      end
      setNativeTile("fgTile", fgTile)
      setNativeTile("bgTile", bgTile)
      app.fgColor, app.bgColor = U.color(primary.fg), U.color(primary.bg)
    end)
    state.glyph, state.fg, state.bg, state.flags =
      primary.glyph, primary.fg, primary.bg, primary.flags
    state.primaryEmpty = primary.empty or false
    state.bgGlyph, state.bgFlags =
      secondary and secondary.glyph or nil, secondary and secondary.flags or 0
    state.secondaryFg = secondary and secondary.fg or primary.fg
    state.secondaryBg = secondary and secondary.bg or primary.bg
    state.ownerSprite, state.lastLayer, state.lastFrame, state.lastProfileId =
      sprite, layer, frameNumber, profileId
    state.lastTile, state.lastBgTile = fgTile, bgTile
    state.primaryError, state.secondaryError = missingPrimary, missingSecondary
    state.invalidSaved = problem ~= nil and not (deferred and deferred.replaceInvalid)
    state.historyRestore = nil
    state.lastPersisted = not deferred and StampState.encode(saved) or nil
    state.deferred[key] = nil
    state.pendingColors = nil
    deps.changed()
  end

  ---Restore the drawing session when the active target has changed.
  function stamps:ensureActive()
    local sprite, layer, frame, profileId = deps.target()
    if sameProfile(sprite, layer, profileId) and frame and state.lastFrame ~= frame.frameNumber then
      state.lastFrame = frame.frameNumber
      deps.onTrackCanvas(sprite, false)
    elseif not sameProfile(sprite, layer, profileId) then
      self:restore(sprite, layer, frame, profileId)
    end
  end

  ---Read native stamp selections into the active session.
  function stamps:syncNative()
    local sprite, layer, frame, profileId = deps.active()
    if not sameTarget(sprite, layer, frame, profileId, false) or deps.isBusy() then
      return
    end

    local function rejectForeign(property, previous)
      local value = app[property]
      if value == 0 then
        return false
      end
      local ok, meta = pcall(Profile.decode, layer, value)
      if ok and meta and meta.fontProfileId ~= profileId then
        local fallback = 0
        if previous and previous ~= 0 then
          local previousOk, previousMeta = pcall(Profile.decode, layer, previous)
          if previousOk and previousMeta and previousMeta.fontProfileId == profileId then
            fallback = previous
          end
        end
        deps.withSuppression(function()
          setNativeTile(property, fallback)
        end)
        tipForeignTile(sprite, profileId)
        return true
      end
      return false
    end

    if rejectForeign("fgTile", state.lastTile) then
      state.lastTile = app.fgTile
    end
    if rejectForeign("bgTile", state.lastBgTile) then
      state.lastBgTile = app.bgTile
    end
    local tile = app.fgTile
    if tile ~= state.lastTile then
      local ok, meta, flags = pcall(Profile.decode, layer, tile)
      if ok and meta then
        state.primaryError = nil
        state.invalidSaved = nil
        state.primaryEmpty = false
        state.glyph, state.flags = meta.glyphKey, flags
        if not state.pendingColors then
          state.fg, state.bg = meta.foregroundRGBA, meta.backgroundRGBA
          deps.withSuppression(function()
            app.fgColor, app.bgColor = U.color(state.fg), U.color(state.bg)
          end)
        end
      elseif not ok then
        state.primaryError = true
        if app.isUIAvailable then
          if app.tip then
            app.tip("Select a valid glyph in the Asemode panel.")
          end
        else
          print("[Asemode primary tile error] " .. tostring(meta))
        end
      else
        state.primaryError = nil
        state.invalidSaved = nil
        state.primaryEmpty = true
        state.flags = 0
      end
      state.lastTile = tile
      deps.changed()
    end
    local bgTile = app.bgTile
    if bgTile ~= state.lastBgTile then
      local ok, meta, flags = pcall(Profile.decode, layer, bgTile)
      if not ok then
        state.secondaryError = true
        if app.isUIAvailable then
          if app.tip then
            app.tip("Select a valid glyph in the Asemode panel.")
          end
        else
          print("[Asemode secondary tile error] " .. tostring(meta))
        end
      else
        state.secondaryError = nil
        state.invalidSaved = nil
        state.bgGlyph = meta and meta.glyphKey or nil
        state.bgFlags = flags or 0
        if meta then
          state.secondaryFg, state.secondaryBg = meta.foregroundRGBA, meta.backgroundRGBA
        end
      end
      state.lastBgTile = bgTile
      deps.changed()
    end
  end

  ---Apply pending color changes and persist the active selection.
  function stamps:flush()
    local sprite, layer, frame, profileId = deps.active()
    if not sameTarget(sprite, layer, frame, profileId, true) or deps.isBusy() then
      return
    end
    self:syncNative()
    if state.pendingColors then
      U.check(
        not state.primaryError and not state.secondaryError,
        "Select valid Asemode stamps before applying pending colors"
      )
      self:prepareBoth()
      state.pendingColors = nil
    end
    self:syncNative()
    self:persist()
  end

  ---Persist eligible deferred selections for the active sprite.
  ---@param sprite Sprite? Sprite whose deferred changes are flushed.
  function stamps:flushDeferred(sprite)
    if not sprite or app.sprite ~= sprite or deps.isBusy() then
      return
    end
    for key, deferred in pairs(state.deferred) do
      if deferred.sprite == sprite then
        local ok, owner = pcall(function()
          return deferred.layer.sprite
        end)
        if not ok or owner ~= sprite or not deferred.replaceInvalid then
          state.deferred[key] = nil
        else
          deps.withSuppression(function()
            deps.withUsageUnchanged(function()
              StampState.write(sprite, deferred.layer, deferred.snapshot, deferred.profileId)
            end)
          end)
          state.deferred[key] = nil
        end
      end
    end
  end

  ---Advance pending color debounce ticks and commit when settled.
  ---@param sprite Sprite? Active sprite.
  ---@param layer Layer? Active layer.
  function stamps:tickPendingColors(sprite, layer)
    local pending = state.pendingColors
    if not pending then
      return
    end
    if samePending(pending, sprite, layer, state.lastFrame, state.lastProfileId) then
      pending.quietTicks = pending.quietTicks + 1
      if pending.quietTicks >= 2 and not (state.primaryError or state.secondaryError) then
        if pending.source == "dialog" then
          state.pendingColors = nil
        end
        self:prepareBoth()
      end
    else
      state.pendingColors = nil
    end
  end

  ---Defer or flush active stamp state before a site change.
  ---@param ev table? Host event.
  function stamps:onBeforeSiteChange(ev)
    if ev and ev.fromUndo then
      return
    end
    if deps.isBusy() then
      local sprite, layer, _, profileId = deps.active()
      if sameProfile(sprite, layer, profileId) then
        if
          state.pendingColors
          and state.pendingColors.profileId == profileId
          and state.pendingColors.source == "external"
        then
          state.fg, state.bg = state.pendingColors.fg, state.pendingColors.bg
          state.secondaryFg, state.secondaryBg = state.fg, state.bg
        end
        queueDeferred(profileKey(layer, profileId), sprite, layer, profileId, stampSnapshot())
      end
    else
      self:flush()
      self:flushDeferred(app.sprite)
    end
  end

  ---Defer unsaved outgoing stamps when switching away from a profile.
  ---@param sprite Sprite? Incoming active sprite.
  ---@param layer Layer? Incoming active layer.
  ---@param profileId string? Incoming active profile.
  function stamps:onOutgoingSiteChange(sprite, layer, profileId)
    if
      state.ownerSprite
      and (
        state.ownerSprite ~= sprite
        or state.lastLayer ~= layer
        or state.lastProfileId ~= profileId
      )
    then
      local ok, key = pcall(profileKey, state.lastLayer, state.lastProfileId)
      if ok and key then
        local pending = state.pendingColors
        local outgoingPending = samePending(
          pending,
          state.ownerSprite,
          state.lastLayer,
          state.lastFrame,
          state.lastProfileId
        )
        if outgoingPending and pending.source == "external" then
          state.fg, state.bg = state.pendingColors.fg, state.pendingColors.bg
          state.secondaryFg, state.secondaryBg = state.fg, state.bg
        end
        local snapshot = stampSnapshot()
        if outgoingPending or StampState.encode(snapshot) ~= state.lastPersisted then
          queueDeferred(key, state.ownerSprite, state.lastLayer, state.lastProfileId, snapshot)
        end
      end
    end
  end

  ---Check whether Redo should skip pre-command persistence to preserve history.
  ---@param commandName string Native command name.
  ---@return boolean skip
  function stamps:shouldSkipHistoryFlush(commandName)
    return commandName == "Redo"
      and state.historyRestore ~= nil
      and state.historyRestore.sprite == app.sprite
  end

  ---Check whether the document has any deferred stamps queued.
  ---@param document Sprite? Target sprite.
  ---@return boolean hasDeferred
  function stamps:hasDeferredFor(document)
    for _, deferred in pairs(state.deferred) do
      if deferred.sprite == document then
        return true
      end
    end
    return false
  end

  ---Ensure stamps are restored and flushed before Save, Close, Undo, or Redo.
  ---@param document Sprite Active document.
  ---@param sprite Sprite? Active managed sprite.
  ---@param layer Layer? Active managed layer.
  ---@param frame Frame? Active frame.
  ---@param profileId string? Active cel font profile.
  function stamps:flushBeforeCommand(document, sprite, layer, frame, profileId)
    local frameNumber = frame and frame.frameNumber
    if
      sprite
      and (
        state.ownerSprite ~= sprite
        or state.lastLayer ~= layer
        or state.lastFrame ~= frameNumber
        or state.lastProfileId ~= profileId
      )
    then
      self:restore(sprite, layer, frame, profileId)
    end
    self:flush()
    self:flushDeferred(document)
  end

  ---Reset cached owner after an Undo or Redo command completes.
  ---@param sprite Sprite? Active managed sprite.
  ---@param layer Layer? Active managed layer.
  ---@param frame Frame? Active frame.
  ---@param profileId string? Active cel font profile.
  function stamps:onAfterHistory(sprite, layer, frame, profileId)
    if layer and profileId then
      state.deferred[profileKey(layer, profileId)] = nil
    end
    self:clearOwner()
    state.historyRestore = sprite
        and { sprite = sprite, layer = layer, frame = frame, profileId = profileId }
      or nil
    state.pendingColors = nil
  end

  return stamps
end

return M
