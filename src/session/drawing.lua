local U = require("src.core.util")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Rotate = require("src.document.rotate")
local Flip = require("src.document.flip")
local NativeOperations = require("src.session.native_operations")
local HostModes = require("src.session.host_modes")
local StampSession = require("src.session.stamp_session")
local CanvasStamps = require("src.session.canvas_stamps")
local M = {}

local DRAWING_TOOLS = {
  pencil = true,
  spray = true,
  paint_bucket = true,
  line = true,
  curve = true,
  rectangle = true,
  filled_rectangle = true,
  ellipse = true,
  filled_ellipse = true,
  contour = true,
  polygon = true,
  jumble = true,
}

---Create a drawing session using the supplied host callbacks.
---@param options table Drawing callbacks and host integration.
---@return table session Drawing session.
function M.new(options)
  local state = {
    suppressionDepth = 0,
    usageUnchangedDepth = 0,
    commandDepth = 0,
    subscriptions = {},
    spriteListeners = {},
  }
  local session = {}
  local trackCanvas

  ---Notify host listener that session state has changed.
  local function changed()
    options.changed()
  end

  ---Display or log an alert warning for blocked native operations.
  ---@param message string|string[] Alert message text or array of lines.
  local function showNativeWarning(message)
    if state.warningOpen then
      return
    end
    state.warningOpen = true
    if app.isUIAvailable then
      local shown, problem = pcall(app.alert, { title = "Asemode", text = message })
      if not shown then
        print("[Asemode] Could not show warning: " .. tostring(problem))
      end
    else
      print("[Asemode] " .. (type(message) == "table" and table.concat(message, " ") or message))
    end
    state.warningOpen = false
  end

  ---Log a command failure and format user-facing alert message parts.
  ---@param prefix string Action failure context prefix.
  ---@param err any Error value.
  ---@return string[] message Formatted warning message lines.
  local function commandFailure(prefix, err)
    local detail = U.cleanError(err)
    if not detail:match("[%p]$") then
      detail = detail .. "."
    end
    local message = { prefix, detail }
    print("[Asemode] " .. table.concat(message, " "))
    return message
  end

  ---Check whether drawing actions are blocked or suppressed.
  ---@return boolean busy Whether the session is busy.
  function session:isBusy()
    return state.suppressionDepth > 0 or options.blocksDrawing()
  end

  ---Run a callback while suppressing drawing synchronization.
  ---@param fn fun(): any Callback to run.
  ---@return any result Callback result.
  function session:withSuppression(fn)
    state.suppressionDepth = state.suppressionDepth + 1
    local ok, result = pcall(fn)
    state.suppressionDepth = state.suppressionDepth - 1
    if not ok then
      error(result, 0)
    end
    return result
  end

  ---Run a known stamp-only operation without invalidating cell usage.
  ---@param fn fun(): any Stamp-only callback.
  ---@return any result Callback result.
  function session:withUsageUnchanged(fn)
    state.usageUnchangedDepth = state.usageUnchangedDepth + 1
    local ok, result = pcall(fn)
    state.usageUnchangedDepth = state.usageUnchangedDepth - 1
    if not ok then
      error(result, 0)
    end
    return result
  end

  ---Check whether the current synchronous change only prepares or saves stamps.
  ---@return boolean unchanged Whether cell usage is unaffected.
  function session:isUsageUnchanged()
    return state.usageUnchangedDepth > 0
  end

  ---Find the active valid text layer and its sprite.
  ---@return Sprite? sprite Active sprite, if eligible.
  ---@return Layer? layer Active text layer, if eligible.
  ---@return Frame? frame Active frame, if eligible.
  ---@return string? profileId Effective cel font profile.
  function session:active()
    local sprite, layer = app.sprite, app.layer
    if layer and Model.textLayer(sprite, layer) then
      local frame = app.frame
      local profileId = Model.celProfileId(sprite, layer, frame)
      if profileId then
        return sprite, layer, frame, profileId
      end
    end
  end

  ---Require an active editable text layer.
  ---@return Sprite sprite Active document.
  ---@return Layer layer Active editable text layer.
  ---@return Frame frame Active frame.
  ---@return string profileId Effective cel font profile.
  function session:target()
    local sprite, layer, frame, profileId = self:active()
    U.check(sprite and layer, "Select an Asemode layer or create a new textmode sprite")
    profileId = Model.editable(sprite, layer, frame) or profileId
    return sprite, layer, frame, profileId
  end

  local hostModes = HostModes.new({
    withSuppression = function(fn)
      return session:withSuppression(fn)
    end,
    isAsemodeLayer = function(sprite, layer)
      return Model.textLayer(sprite, layer)
        or (Model.markedLayer and Model.markedLayer(sprite, layer) or false)
    end,
  })

  local stamps = StampSession.new({
    active = function()
      return session:active()
    end,
    target = function()
      return session:target()
    end,
    isBusy = function()
      return session:isBusy()
    end,
    withSuppression = function(fn)
      return session:withSuppression(fn)
    end,
    withUsageUnchanged = function(fn)
      return session:withUsageUnchanged(fn)
    end,
    onEnter = function()
      hostModes:enter()
    end,
    onScheduleModeRetry = function(count)
      hostModes:scheduleRetry(count)
    end,
    onBindSprite = function(sprite)
      session:bindSprite(sprite)
    end,
    onTrackCanvas = function(sprite, update)
      return trackCanvas(sprite, update)
    end,
    changed = changed,
    actionComplete = options.actionComplete,
    remember = options.remember,
  })

  -- Public stamp & host-mode delegation preserving the Drawing session API.
  function session:snapshot()
    return stamps:snapshot()
  end
  function session:queueColorCommit(source, channel)
    stamps:queueColorCommit(source, channel)
  end
  function session:setColors(source, foreground, background)
    stamps:setColors(source, foreground, background)
  end
  function session:setImportedStamps(foreground, background, importOptions)
    stamps:setImportedStamps(foreground, background, importOptions)
  end
  function session:invalidateStamps()
    stamps:invalidate()
  end
  function session:recordDrawnTiles(layer, tiles)
    stamps:recordDrawnTiles(layer, tiles)
  end
  function session:isManagedLayerActive()
    return hostModes:isManagedLayerActive()
  end
  function session:enforceTileMode()
    hostModes:enforceTileMode()
  end
  function session:leaveDrawingContext(forceGlobalRestore)
    hostModes:leave(forceGlobalRestore)
  end
  function session:restoreHostModes(force)
    hostModes:restore(force)
  end
  function session:enter()
    hostModes:enter()
  end
  function session:prepare(button, glyph, flags, fg, bg)
    stamps:prepare(button, glyph, flags, fg, bg)
  end
  function session:prepareBoth()
    stamps:prepareBoth()
  end
  function session:selectGlyph(button, key, orientation, fg, bg)
    stamps:selectGlyph(button, key, orientation, fg, bg)
  end
  function session:canRunAction(id, target)
    return stamps:canRunAction(id, target)
  end
  function session:runAction(id, target)
    stamps:runAction(id, target)
  end
  function session:persist()
    stamps:persist()
  end
  function session:restore(sprite, layer, frame, profileId)
    stamps:restore(sprite, layer, frame, profileId)
  end
  function session:ensureActive()
    stamps:ensureActive()
  end
  function session:syncNative()
    stamps:syncNative()
  end
  function session:flush()
    stamps:flush()
  end
  function session:flushDeferred(sprite)
    stamps:flushDeferred(sprite)
  end

  ---Keep a baseline of the active cel, including when a site has no cel yet.
  ---@param sprite Sprite? Observed document.
  ---@param update boolean Capture changes on the same site as well.
  ---@return table? previous Previous snapshot, if the site matches.
  ---@return table? current Current snapshot.
  trackCanvas = function(sprite, update)
    if not options.remember or not sprite then
      state.canvas = nil
      return
    end
    local activeSprite, layer = session:active()
    local frame = app.frame
    if activeSprite ~= sprite or not layer or not frame then
      state.canvas = nil
      return
    end
    local previous = state.canvas
    local frameNumber = frame.frameNumber
    local sameSite = previous and previous.layer == layer and previous.frame == frameNumber
    if sameSite and not update then
      return
    end
    local current = {
      layer = layer,
      frame = frameNumber,
      cel = CanvasStamps.snapshot(layer:cel(frame)),
    }
    state.canvas = current
    return sameSite and previous or nil, current
  end

  ---Move change and save listeners to the requested sprite.
  ---@param sprite Sprite? Sprite to observe, or nil to detach.
  function session:bindSprite(sprite)
    if state.observedSprite == sprite then
      return
    end
    if state.observedSprite and state.observedSprite.isValid then
      for _, listener in ipairs(state.spriteListeners) do
        state.observedSprite.events:off(listener)
      end
    end
    state.spriteListeners, state.observedSprite = {}, sprite
    state.canvas = nil
    trackCanvas(sprite, false)
    if sprite then
      state.spriteListeners[#state.spriteListeners + 1] = sprite.events:on("change", function(ev)
        if not self:isUsageUnchanged() or (ev and ev.fromUndo) then
          Profile.invalidate()
          local previous, current = trackCanvas(sprite, true)
          local tool = app.tool
          if
            previous
            and current
            and state.suppressionDepth == 0
            and state.commandDepth == 0
            and not (ev and ev.fromUndo)
            and (not tool or DRAWING_TOOLS[tool.id])
          then
            -- The cursor may finish outside the stroke. Read the cells that changed.
            local tiles =
              CanvasStamps.changedTiles(sprite, previous.cel, current.cel, app.fgTile, app.bgTile)
            stamps:recordDrawnTiles(current.layer, tiles)
          end
        end
        changed()
      end)
      state.spriteListeners[#state.spriteListeners + 1] = sprite.events:on("beforesave", function()
        stamps:flush()
        stamps:flushDeferred(sprite)
      end)
    end
    stamps:clearNativeTiles()
    changed()
  end

  ---Synchronize the session when the drawing panel opens.
  ---@param _first boolean First-open indicator supplied by the caller.
  function session:panelOpened(_first)
    local sprite = self:active()
    if sprite then
      self:bindSprite(sprite)
      stamps:ensureActive()
    end
  end

  ---Flush eligible changes when the drawing panel closes while preserving layer tile mode.
  function session:panelClosed()
    if not self:isBusy() then
      stamps:flush()
      stamps:clearPendingColors()
    end
  end

  ---Synchronize host state and pending selections for one timer tick.
  ---@param _panelOpen boolean Whether the drawing panel is open.
  function session:tick(_panelOpen)
    state.commandDepth = 0
    if self:isBusy() then
      return
    end
    local managed = hostModes:isManagedLayerActive()
    local sprite, layer = self:active()
    local editable = sprite ~= nil and pcall(Model.editable, sprite, layer, app.frame)
    hostModes:syncTick(managed, stamps:hasPendingColors())
    self:bindSprite(sprite)
    if editable then
      if self:isBusy() then
        return
      end
      stamps:ensureActive()
      stamps:syncNative()
      stamps:tickPendingColors(sprite, layer)
    end
    hostModes:retryIfPending(managed)
    if editable then
      stamps:syncNative()
      if not stamps:hasPendingColors() then
        stamps:persist()
        stamps:flushDeferred(sprite)
      end
    elseif not sprite then
      stamps:clearOwner()
    end
  end

  ---Start host event subscriptions and background synchronization.
  function session:start()
    if state.started then
      return
    end
    state.started = true
    if app.isUIAvailable then
      state.backgroundTimer = Timer({
        interval = 0.15,
        ontick = (options.backgroundGuard or options.guard)(function()
          if options.reconcileProjects then
            options.reconcileProjects()
          end
          if not options.panelOpen() then
            self:tick(false)
          end
        end),
      })
      state.backgroundTimer:start()
    end
    state.subscriptions[#state.subscriptions + 1] = app.events:on("beforesitechange", function(ev)
      if state.suppressionDepth > 0 then
        return
      end
      stamps:onBeforeSiteChange(ev)
    end)
    state.subscriptions[#state.subscriptions + 1] = app.events:on("sitechange", function()
      local sprite, layer, _, profileId = self:active()
      if sprite == state.observedSprite then
        trackCanvas(sprite, false)
      else
        self:bindSprite(sprite)
      end
      if state.suppressionDepth == 0 then
        stamps:onOutgoingSiteChange(sprite, layer, profileId)
      end
      if state.suppressionDepth == 0 and not self:isBusy() then
        if hostModes:isManagedLayerActive() then
          hostModes:enter()
          if sprite and pcall(Model.editable, sprite, layer, app.frame) then
            stamps:ensureActive()
          end
        elseif hostModes:hasActiveContext() then
          hostModes:leave(false)
        else
          hostModes:restore(false)
        end
      end
      Profile.invalidate()
      changed()
    end)
    state.subscriptions[#state.subscriptions + 1] = app.events:on("beforecommand", function(ev)
      if not ev or state.suppressionDepth > 0 then
        return
      end
      local ok, decision = pcall(NativeOperations.classify, ev.name, ev.params, {
        sprite = app.sprite,
        layer = app.layer,
        range = (ev.name == "FlattenLayers" or ev.name == "LinkCels") and app.range or nil,
        tilemapMode = app.site and app.site.tilemapMode or nil,
      })
      if not ok then
        print("[Asemode] Could not check native operation: " .. tostring(decision))
        decision = {
          action = "block",
          message = { "Asemode could not check this operation.", "Try again or reopen the sprite." },
        }
      end
      if decision.action ~= "allow" then
        ev.stopPropagation()
        if decision.action == "replace" then
          local flipping = decision.operation == "flip"
          local label = flipping and "Flip Asemode Canvas" or "Rotate Asemode Canvas"
          local success, err = pcall(function()
            U.check(not self:isBusy(), "Finish the current Asemode operation first")
            app.transaction(label, function()
              stamps:flush()
              self:withSuppression(function()
                if flipping then
                  Flip.apply(app.sprite, decision.orientation)
                else
                  Rotate.apply(app.sprite, decision.angle)
                end
              end)
            end)
            stamps:invalidate()
            changed()
          end)
          if not success then
            Profile.invalidate()
            stamps:invalidate()
            changed()
            local message = commandFailure(
              flipping and "Could not flip the Asemode canvas."
                or "Could not rotate the Asemode canvas.",
              err
            )
            if app.isUIAvailable then
              showNativeWarning(message)
            end
          end
        elseif decision.tip then
          if app.isUIAvailable and app.tip then
            app.tip(decision.tip)
          else
            print("[Asemode] " .. decision.tip)
          end
        else
          showNativeWarning(decision.message)
        end
        -- Nested commands can reset Aseprite's cancellation flag.
        ev.stopPropagation()
        return
      end
      -- Aseprite also wraps app.useTool in an anonymous inline command.
      if ev.name ~= "" then
        state.commandDepth = state.commandDepth + 1
      end
      local save = ev.name == "SaveFile" or ev.name == "SaveFileAs" or ev.name == "SaveFileCopyAs"
      local history = ev.name == "Undo" or ev.name == "Redo"
      if save or history or ev.name == "CloseFile" then
        -- Immediately after Undo, restoring and persisting a stamp can create
        -- a new history entry and discard the pending Redo operation.
        if stamps:shouldSkipHistoryFlush(ev.name) then
          return
        end
        local sprite, layer, frame, profileId = self:active()
        local document = app.sprite
        if not document or (not sprite and not stamps:hasDeferredFor(document)) then
          return
        end
        local flushed, problem = pcall(function()
          U.check(not self:isBusy(), "Finish the current Asemode operation first")
          stamps:flushBeforeCommand(document, sprite, layer, frame, profileId)
        end)
        if not flushed then
          state.commandDepth = math.max(0, state.commandDepth - 1)
          if history then
            state.canceledHistory = ev.name
          end
          ev.stopPropagation()
          local message = commandFailure("Could not preserve Asemode stamp state.", problem)
          if app.isUIAvailable then
            app.alert({ title = "Asemode", text = message })
          end
        end
      end
    end)
    state.subscriptions[#state.subscriptions + 1] = app.events:on("aftercommand", function(ev)
      if ev and ev.name ~= "" and state.suppressionDepth == 0 then
        state.commandDepth = math.max(0, state.commandDepth - 1)
      end
      if ev and (ev.name == "Undo" or ev.name == "Redo") then
        if state.canceledHistory == ev.name then
          state.canceledHistory = nil
          return
        end
        local sprite, layer, frame, profileId = self:active()
        stamps:onAfterHistory(sprite, layer, frame, profileId)
        changed()
      end
    end)
    for _, name in ipairs({ "fgcolorchange", "bgcolorchange" }) do
      state.subscriptions[#state.subscriptions + 1] = app.events:on(
        name,
        options.guard(function()
          if state.suppressionDepth > 0 then
            return
          end
          local sprite = self:active()
          if sprite then
            stamps:queueColorCommit("external", name)
          end
        end)
      )
    end
  end

  ---Flush state, restore host modes, and remove timers and event subscriptions.
  function session:close()
    self:panelClosed()
    hostModes:leave(true)
    if state.backgroundTimer then
      state.backgroundTimer:stop()
      state.backgroundTimer = nil
    end
    for _, code in ipairs(state.subscriptions) do
      app.events:off(code)
    end
    state.subscriptions = {}
    stamps:clearDeferred()
    state.commandDepth = 0
    state.started = false
    self:bindSprite(nil)
  end

  return session
end

return M
