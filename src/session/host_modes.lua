local M = {}

---Safely access Aseprite's ColorBar preferences section when available.
---@return table? colorBar ColorBar preferences table, or nil when unavailable.
local function colorBarPreferences()
  local prefs = app and app.preferences
  if type(prefs) ~= "table" and type(prefs) ~= "userdata" then
    return nil
  end
  local ok, colorBar = pcall(function()
    return prefs.color_bar
  end)
  return ok and colorBar or nil
end

---Create a manager for Aseprite's host tilemap/tileset/grid-snap drawing modes.
---@param options table `{ withSuppression, isAsemodeLayer }` callbacks.
---@return table modes Encapsulated host-mode manager.
function M.new(options)
  local hostModeContext = nil
  local hostModePendingRestore = false
  local spriteSnapContext = nil
  local contextLayer = nil
  local pendingMode = nil
  local modes = {}

  ---Restore per-sprite grid snapping saved on entry to an Asemode layer.
  local function restoreSpriteSnap()
    local savedSnap = spriteSnapContext
    spriteSnapContext = nil
    if not savedSnap then
      return
    end
    if savedSnap.sprite and savedSnap.sprite.isValid then
      local preferences = app.preferences and app.preferences.document(savedSnap.sprite)
      if preferences and preferences.grid and preferences.grid.snap == false then
        preferences.grid.snap = savedSnap.snap
      end
    end
  end

  ---Check whether the active site is an Asemode layer that requires tile mode protection.
  ---@return boolean protected True when the active layer belongs to Asemode.
  function modes:isManagedLayerActive()
    return options.isAsemodeLayer(app.sprite, app.layer)
  end

  ---Check whether host modes are currently tracking an active Asemode context.
  ---@return boolean active True when an Asemode context or saved snap exists.
  function modes:hasActiveContext()
    return contextLayer ~= nil or spriteSnapContext ~= nil
  end

  ---Schedule repeated mode enforcement ticks after a stamp preparation.
  ---@param count integer Number of ticks to retry entering tile mode.
  function modes:scheduleRetry(count)
    pendingMode = count
  end

  ---Enforce Manual tileset mode and Tiles drawing mode without re-entering command guards.
  function modes:enforceTileMode()
    if not (app.isUIAvailable and app.site and app.layer and app.layer.isTilemap) then
      return
    end
    options.withSuppression(function()
      local colorBar = colorBarPreferences()
      if colorBar and colorBar.show_color_and_tiles == false then
        colorBar.show_color_and_tiles = true
      end
      if app.site.tilesetMode ~= TilesetMode.MANUAL then
        app.command.TilesetMode({ mode = "manual" })
      end
      if app.site.tilemapMode ~= TilemapMode.TILES then
        app.command.ToggleTilesMode()
      end
    end)
  end

  ---Restore saved ColorBar modes when off Asemode layers (or unconditionally on teardown).
  ---@param force? boolean Allow restoring while still on an Asemode layer.
  function modes:restore(force)
    local saved = hostModeContext
    if not (saved and hostModePendingRestore and app.isUIAvailable) then
      return
    end
    if not force and options.isAsemodeLayer(app.sprite, app.layer) then
      return
    end
    if saved.showColorAndTiles ~= nil then
      local colorBar = colorBarPreferences()
      if colorBar and colorBar.show_color_and_tiles == true then
        colorBar.show_color_and_tiles = saved.showColorAndTiles
      end
      saved.showColorAndTiles = nil
    end
    if not (app.site and app.layer and app.layer.isTilemap) then
      return
    end
    hostModeContext = nil
    hostModePendingRestore = false
    local mode = saved.tilesetMode == TilesetMode.MANUAL and "manual"
      or (saved.tilesetMode == TilesetMode.STACK and "stack" or "auto")
    options.withSuppression(function()
      if app.site.tilesetMode == TilesetMode.MANUAL and saved.tilesetMode ~= TilesetMode.MANUAL then
        app.command.TilesetMode({ mode = mode })
      end
      if saved.tilemapMode ~= TilemapMode.TILES and app.site.tilemapMode == TilemapMode.TILES then
        app.command.ToggleTilesMode()
      elseif
        saved.tilemapMode == TilemapMode.TILES and app.site.tilemapMode ~= TilemapMode.TILES
      then
        app.command.ToggleTilesMode()
      end
    end)
  end

  ---Leave the active Asemode drawing context and schedule restoration of saved host settings.
  ---@param forceGlobalRestore? boolean Restore global tile modes even on an Asemode layer (used on extension teardown).
  function modes:leave(forceGlobalRestore)
    pendingMode, contextLayer = nil, nil
    restoreSpriteSnap()
    if hostModeContext then
      hostModePendingRestore = true
      self:restore(forceGlobalRestore)
    end
  end

  ---Enter tile drawing mode for the active Asemode layer and preserve pre-Asemode host settings.
  function modes:enter()
    if not (app.isUIAvailable and app.site and options.isAsemodeLayer(app.sprite, app.layer)) then
      return
    end
    local sprite, layer = app.sprite, app.layer
    if spriteSnapContext and spriteSnapContext.sprite ~= sprite then
      restoreSpriteSnap()
    end
    if not hostModeContext then
      local colorBar = colorBarPreferences()
      local showBoth = nil
      if colorBar ~= nil then
        showBoth = colorBar.show_color_and_tiles
      end
      hostModeContext = {
        tilemapMode = app.site.tilemapMode,
        tilesetMode = app.site.tilesetMode,
        showColorAndTiles = showBoth,
      }
    elseif hostModeContext.showColorAndTiles == nil then
      local colorBar = colorBarPreferences()
      if colorBar ~= nil then
        hostModeContext.showColorAndTiles = colorBar.show_color_and_tiles
      end
    end
    hostModePendingRestore = false
    local preferences = app.preferences and app.preferences.document(sprite)
    if preferences and preferences.grid then
      if not spriteSnapContext then
        spriteSnapContext = {
          sprite = sprite,
          snap = preferences.grid.snap,
        }
      end
      preferences.grid.snap = false
    end
    self:enforceTileMode()
    contextLayer = layer
  end

  ---Synchronize host drawing modes for one timer tick.
  ---@param managed boolean Whether the active layer is an Asemode layer.
  ---@param hasPendingColors boolean Whether a color change is waiting to settle.
  function modes:syncTick(managed, hasPendingColors)
    if managed then
      if
        not contextLayer
        or contextLayer ~= app.layer
        or (spriteSnapContext and spriteSnapContext.sprite ~= app.sprite)
        or hostModePendingRestore
      then
        self:enter()
      elseif
        not hasPendingColors
        and app.isUIAvailable
        and app.site
        and (
          app.site.tilesetMode ~= TilesetMode.MANUAL
          or app.site.tilemapMode ~= TilemapMode.TILES
        )
      then
        self:enforceTileMode()
      end
    else
      if self:hasActiveContext() then
        self:leave(false)
      end
      self:restore(false)
    end
  end

  ---Retry entering tile mode when a recent stamp preparation requested retries.
  ---@param managed boolean Whether the active layer is an Asemode layer.
  function modes:retryIfPending(managed)
    if managed and pendingMode and pendingMode > 0 then
      self:enter()
      pendingMode = pendingMode - 1
      if app.site and app.site.tilemapMode == TilemapMode.TILES then
        pendingMode = nil
      end
    end
  end

  return modes
end

return M
