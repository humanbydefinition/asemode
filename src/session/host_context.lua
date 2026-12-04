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

---Install layer-invariant host drawing-mode methods on a session.
---@param session table Target drawing session object.
---@param state table Internal session state table.
---@param isAsemodeLayer fun(sprite: Sprite?, layer: Layer?): boolean Predicate for Asemode layers.
function M.install(session, state, isAsemodeLayer)
  ---Restore per-sprite grid snapping saved on entry to an Asemode layer.
  local function restoreSpriteSnap()
    local savedSnap = state.spriteSnapContext
    state.spriteSnapContext = nil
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
  function session:isManagedLayerActive()
    return isAsemodeLayer(app.sprite, app.layer)
  end

  ---Enforce Manual tileset mode and Tiles drawing mode without re-entering command guards.
  function session:enforceTileMode()
    if not (app.isUIAvailable and app.site and app.layer and app.layer.isTilemap) then
      return
    end
    self:withSuppression(function()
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

  ---Leave the active Asemode drawing context and schedule restoration of saved host settings.
  ---@param forceGlobalRestore? boolean Restore global tile modes even on an Asemode layer (used on extension teardown).
  function session:leaveDrawingContext(forceGlobalRestore)
    state.pendingMode, state.contextLayer = nil, nil
    restoreSpriteSnap()
    if state.hostModeContext then
      state.hostModePendingRestore = true
      self:restoreHostModes(forceGlobalRestore)
    end
  end

  ---Restore saved ColorBar modes when off Asemode layers (or unconditionally on teardown).
  ---@param force? boolean Allow restoring while still on an Asemode layer.
  function session:restoreHostModes(force)
    local saved = state.hostModeContext
    if not (saved and state.hostModePendingRestore and app.isUIAvailable) then
      return
    end
    if not force and isAsemodeLayer(app.sprite, app.layer) then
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
    state.hostModeContext = nil
    state.hostModePendingRestore = false
    local mode = saved.tilesetMode == TilesetMode.MANUAL and "manual"
      or (saved.tilesetMode == TilesetMode.STACK and "stack" or "auto")
    self:withSuppression(function()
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

  ---Enter tile drawing mode for the active Asemode layer and preserve pre-Asemode host settings.
  function session:enter()
    if not (app.isUIAvailable and app.site and isAsemodeLayer(app.sprite, app.layer)) then
      return
    end
    local sprite, layer = app.sprite, app.layer
    if state.spriteSnapContext and state.spriteSnapContext.sprite ~= sprite then
      restoreSpriteSnap()
    end
    if not state.hostModeContext then
      local colorBar = colorBarPreferences()
      local showBoth = nil
      if colorBar ~= nil then
        showBoth = colorBar.show_color_and_tiles
      end
      state.hostModeContext = {
        tilemapMode = app.site.tilemapMode,
        tilesetMode = app.site.tilesetMode,
        showColorAndTiles = showBoth,
      }
    elseif state.hostModeContext.showColorAndTiles == nil then
      local colorBar = colorBarPreferences()
      if colorBar ~= nil then
        state.hostModeContext.showColorAndTiles = colorBar.show_color_and_tiles
      end
    end
    state.hostModePendingRestore = false
    local preferences = app.preferences and app.preferences.document(sprite)
    if preferences and preferences.grid then
      if not state.spriteSnapContext then
        state.spriteSnapContext = {
          sprite = sprite,
          snap = preferences.grid.snap,
        }
      end
      preferences.grid.snap = false
    end
    self:enforceTileMode()
    state.contextLayer = layer
  end
end

return M
