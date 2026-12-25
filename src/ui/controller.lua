local U = require("src.core.util")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Library = require("src.fonts.library")
local About = require("src.ui.about")
local PortableUI = require("src.ui.portable")
local FontWorkflow = require("src.ui.font_workflow")
local DocumentWorkflow = require("src.ui.document_workflow")
local Controls = require("src.ui.controls")
local TaskRunner = require("src.ui.task_runner")
local Drawing = require("src.session.drawing")
local Projects = require("src.session.projects")
local GlyphBrowser = require("src.ui.glyph_browser")
local UsedGlyphs = require("src.document.used_glyphs")
local ToolRail = require("src.ui.tool_rail")
local Settings = require("src.core.settings")
local RecentHistory = require("src.core.recent_history")
local Theme = require("src.ui.theme")
local SettingsDialog = require("src.ui.settings_dialog")
local PanelGeometry = require("src.ui.panel_geometry")
local Guards = require("src.ui.guards")
local DialogRegistry = require("src.ui.dialog_registry")
local M = {}

local GRID_CELL_DEFAULT = Settings.GRID_CELL_DEFAULT
local DOCUMENT_HEADER_HEIGHT = 14
local RECENTLY_USED = "Recently used"
local USED_ALL_FRAMES = "Most used: all frames"
local USED_CURRENT_FRAME = "Most used: current frame"

---Check whether a group dropdown option selects a Used-glyphs view.
---@param option? string Selected option in the category dropdown.
---@return boolean isUsed True when option selects a Used-glyphs view.
local function isUsedGroup(option)
  return option == USED_ALL_FRAMES or option == USED_CURRENT_FRAME
end

---Split the unified workspace canvas into left glyph viewport and right tool rail rectangles.
---@param width number Total workspace canvas width.
---@param height number Total workspace canvas height.
---@return table viewport Left sunken glyph viewport rectangle.
---@return table rail Right vertical tool rail rectangle.
local function workspaceRects(width, height)
  local railW = ToolRail.WIDTH
  local gap = ToolRail.GAP
  local viewportWidth = math.max(1, width - railW - gap)
  local viewport = { x = 0, y = 0, width = viewportWidth, height = height }
  local rail = { x = viewportWidth + gap, y = 0, width = railW, height = height }
  return viewport, rail
end

---Create the Asemode UI controller and its drawing, font, and task services.
---@param plugin table Aseprite plugin with persistent preferences.
---@param options table? Optional injected services.
---@return table controller UI controller.
function M.new(plugin, options)
  options = options or {}
  local library = Library.new(plugin.preferences)
  local self = {
    plugin = plugin,
    library = library,
    openDialogs = {},
    dialogs = {},
    dirty = true,
    panelBounds = PanelGeometry.fromPreferences(plugin.preferences.panelBounds),
  }
  self.projects = Projects.new()

  self.tasks = options.tasks
    or TaskRunner.new({
      uiAvailable = function()
        return app.isUIAvailable
      end,
      dialog = function(title, options)
        return self:dialog(title, options)
      end,
      timer = function(options)
        return Timer(options)
      end,
      guard = function(fn)
        return self:guard(fn)
      end,
    })
  self.drawing = Drawing.new({
    blocksDrawing = function()
      return self.tasks:blocksDrawing()
    end,
    panelOpen = function()
      return self.panel ~= nil
    end,
    reconcileProjects = function()
      self:reconcileProjects()
    end,
    guard = function(fn)
      return self:guard(fn)
    end,
    backgroundGuard = function(fn)
      return self:backgroundGuard(fn)
    end,
    changed = function()
      self.dirty = true
    end,
    actionComplete = function()
      if self.panel then
        self:refresh()
      end
    end,
    remember = function(entries)
      local updated = RecentHistory.recordMany(self.plugin.preferences, entries)
      if self.panel and self.panel.data.group == RECENTLY_USED then
        self.recentSnapshot = updated
      elseif self.recentSnapshot ~= nil then
        self.recentSnapshot = nil
      end
      self.dirty = true
    end,
  })

  self.browser = GlyphBrowser.new({
    gridCellSize = plugin.preferences.glyphGridSize or GRID_CELL_DEFAULT,
    changed = function()
      self.dirty = true
    end,
    select = function(key, button, flags, fg, bg)
      if self.used or flags ~= nil or fg ~= nil or bg ~= nil then
        self.drawing:withUsageUnchanged(function()
          self.drawing:selectGlyph(button, key, flags, fg, bg)
        end)
      else
        self.drawing:selectGlyph(button, key)
      end
    end,
    onGridSizeChange = function(size)
      self:setGlyphGridSize(size)
    end,
    tooltip = function(message)
      app.tip(message)
    end,
  })

  -- Sprite changes do not identify cells. Keep the old result visible while a
  -- new read-only scan runs, and never publish a result from an older change.
  function self:invalidateUsed()
    local used = self.used
    if not used then
      return
    end
    used.generation = used.generation + 1
    if used.result then
      used.scroll = self.browser:scrollRow()
    end
    if used.task then
      used.task:cancel()
    end
    used.task, used.error = nil, nil
    used.stale = true
    self.dirty = true
  end

  function self:closeUsed()
    local used = self.used
    if not used then
      return
    end
    if used.task then
      used.task:cancel()
    end
    if used.sprite and used.sprite.isValid and used.listener then
      used.sprite.events:off(used.listener)
    end
    self.used = nil
  end

  function self:tickUsed()
    if not self.panel then
      return
    end
    local mode = self.panel.data.group or "All characters"
    if not isUsedGroup(mode) then
      self:closeUsed()
      return
    end
    local sprite, layer = self.drawing:active()
    local frame = mode == USED_CURRENT_FRAME and app.frame and app.frame.frameNumber or nil
    local used = self.used
    if not used or used.sprite ~= sprite or used.layer ~= layer or used.frame ~= frame then
      self:closeUsed()
      used = { sprite = sprite, layer = layer, frame = frame, generation = 0 }
      self.used = used
      if sprite then
        used.listener = sprite.events:on("change", function(ev)
          if not self.drawing:isUsageUnchanged() or (ev and ev.fromUndo) then
            self:invalidateUsed()
          end
        end)
      end
      self.dirty = true
    end
    if not sprite or not layer then
      return
    end
    if not used.task and (not used.result or used.stale) and not used.error then
      used.task = UsedGlyphs.new(sprite, layer, frame)
      used.taskGeneration = used.generation
    end
    if used.task then
      local task, generation = used.task, used.taskGeneration
      local ok, done = pcall(function()
        return task:step(6)
      end)
      if self.used ~= used or used.task ~= task or generation ~= used.generation then
        return
      end
      if not ok then
        used.task, used.result, used.error = nil, nil, U.cleanError(done)
        self.dirty = true
      elseif done then
        used.result, used.task, used.stale = task.result, nil, false
        self.pendingUsedScroll = used.scroll
        self.dirty = true
      end
    end
  end
  self.rail = ToolRail.new({
    stampClickTarget = function()
      return self:getStampClickTarget()
    end,
    toggleTarget = function()
      local nextTarget = self:getStampClickTarget() == "both" and "primary" or "both"
      self:setStampClickTarget(nextTarget)
    end,
    canRunStampAction = function(id, target)
      return self.drawing:canRunAction(id, target)
    end,
    hasOrientationFlags = function(target)
      local snapshot = self.drawing:snapshot()
      local rightBtn = MouseButton and MouseButton.RIGHT or 2
      if target == "secondary" or target == rightBtn then
        return (snapshot.bgFlags or 0) ~= 0
      end
      if target == "both" then
        return (snapshot.flags or 0) ~= 0 or (snapshot.bgFlags or 0) ~= 0
      end
      return (snapshot.flags or 0) ~= 0
    end,
    runStampAction = function(id, target)
      self:guard(function()
        self.drawing:runAction(id, target)
      end)()
    end,
    canRunSelectionAction = function(id)
      if id == "replaceSelection" then
        return self.replaceSelectionEnabled == true
      elseif id == "copySelection" then
        return self.copySelectionEnabled == true
      elseif id == "pasteSelection" then
        return self.pasteSelectionEnabled == true
      end
      return false
    end,
    runSelectionAction = function(id)
      self:guard(function()
        if id == "replaceSelection" then
          self.document:replaceSelection()
        elseif id == "copySelection" then
          self.document:copyCells()
        elseif id == "pasteSelection" then
          self.document:pasteCells()
        end
      end)()
    end,
    openSettings = function()
      self:guard(function()
        self:settings()
      end)()
    end,
    tooltip = function(message)
      app.tip(message)
    end,
    repaint = function()
      if self.panel then
        self.panel:repaint()
      end
    end,
  })

  ---Set the glyph grid size and persist it in plugin preferences.
  ---@param value number|string Requested grid cell size.
  ---@return integer size Applied grid cell size.
  function self:setGlyphGridSize(value)
    local size = self.browser:setGridCellSize(tonumber(value))
    self.plugin.preferences.glyphGridSize = size
    self.dirty = true
    if self.panel then
      self.panel:repaint()
    end
    return size
  end

  ---Get the configured stamp action click target.
  ---@return string target "primary" or "both"
  function self:getStampClickTarget()
    local target = self.plugin.preferences.stampClickTarget
    if target == "both" then
      return "both"
    end
    return Settings.STAMP_CLICK_DEFAULT
  end

  ---Set the stamp action click target and persist it in plugin preferences.
  ---@param target string "primary" or "both"
  ---@return string target Applied target
  function self:setStampClickTarget(target)
    local applied = target == "both" and "both" or Settings.STAMP_CLICK_DEFAULT
    self.plugin.preferences.stampClickTarget = applied
    self.dirty = true
    if self.panel then
      self.panel:repaint()
    end
    return applied
  end

  ---Read validated glyph view awareness settings.
  ---@return table views `{ recentOrientation, recentColors, usedOrientation, usedColors }`
  function self:getGlyphViewSettings()
    return Settings.readGlyphViews(self.plugin.preferences)
  end

  ---Update one glyph view setting and refresh the panel if open.
  ---@param field string Setting key.
  ---@param value boolean Enabled flag.
  ---@return boolean ok Whether the setting was saved.
  function self:setGlyphViewSetting(field, value)
    local ok = Settings.updateGlyphView(self.plugin.preferences, field, value)
    if ok then
      self.dirty = true
      if self.panel then
        self:refresh()
      end
    end
    return ok
  end

  ---Reset glyph view settings to factory defaults and refresh the panel if open.
  ---@return table defaults Reset glyph view settings.
  function self:resetGlyphViewSettings()
    Settings.resetGlyphViews(self.plugin.preferences)
    self.dirty = true
    if self.panel then
      self:refresh()
    end
    return Settings.readGlyphViews(self.plugin.preferences)
  end

  ---Clear persisted recently used stamp history and refresh the panel if open.
  function self:clearRecentHistory()
    RecentHistory.clear(self.plugin.preferences)
    self.recentSnapshot = nil
    self.dirty = true
    if self.panel then
      self:refresh()
    end
  end

  ---Open the Asemode settings dialog.
  function self:settings()
    return SettingsDialog.open(self)
  end

  ---Open the host keyboard shortcut settings for Asemode.
  function self:keyboardShortcuts()
    app.command.KeyboardShortcuts({ search = "Asemode" })
  end

  ---Wrap a callback with error reporting and UI invalidation.
  ---@param run function Callback to guard.
  ---@return function guarded Callback that reports errors through the host.
  function self:guard(run)
    return function(...)
      if self.errorDialogOpen then
        return
      end
      local args = { ... }
      local ok, err = xpcall(function()
        return run(table.unpack(args))
      end, debug.traceback)
      if not ok then
        local trace = tostring(err)
        if app.isUIAvailable then
          print("[Asemode error]\n" .. trace)
          local details, count = {}, 0
          for line in (trace .. "\n"):gmatch("(.-)\n") do
            if line ~= "" then
              count = count + 1
              if count <= 10 then
                details[#details + 1] = line
              end
            end
          end
          if count > 10 then
            details[#details + 1] = "Trace truncated; see the Aseprite console for the full error."
          end
          details[#details + 1] = "Your existing artwork was preserved."
          self.errorDialogOpen = true
          local shown, alertError = pcall(app.alert, { title = "Asemode", text = details })
          self.errorDialogOpen = false
          if not shown then
            print("[Asemode alert error] " .. tostring(alertError))
          end
        else
          error(err, 0)
        end
      end
      self.dirty = true
    end
  end

  Guards.install(self)

  DialogRegistry.install(self)

  ---Request default panel positioning when no saved bounds exist.
  function self:positionPanelAtLeftSidebar()
    if self.panel then
      return
    end
    if not self.panelBounds then
      self.positionPanelLeftOnOpen = true
    end
  end

  ---Validate and persist panel bounds.
  ---@param bounds Rectangle|table Candidate panel bounds.
  function self:savePanelBounds(bounds)
    local saved = PanelGeometry.fromPreferences(bounds)
    if not saved then
      return
    end
    self.panelBounds = saved
    self.plugin.preferences.panelBounds = {
      x = saved.x,
      y = saved.y,
      width = saved.width,
      height = saved.height,
    }
  end

  ---Open the Asemode About dialog.
  function self:about()
    About.open(self)
  end

  ---Paint two labels, truncating them to fit the available width.
  ---@param ev table Canvas paint event.
  ---@param left string Left-aligned label.
  ---@param right string Right-aligned label.
  function self:paintAlignedLabels(ev, left, right)
    local gc = ev.context
    local gap = left ~= "" and right ~= "" and 8 or 0
    local available = math.max(0, gc.width - gap)
    local leftWidth, rightWidth = gc:measureText(left).width, gc:measureText(right).width
    if leftWidth + rightWidth > available then
      local half = available // 2
      local leftLimit = math.min(leftWidth, math.max(half, available - rightWidth))
      left = Theme.fitText(gc, left, leftLimit)
      right = Theme.fitText(gc, right, available - gc:measureText(left).width)
    end
    local rightSize = gc:measureText(right)
    local lineSize = gc:measureText(left .. " " .. right)
    local y = math.max(0, (gc.height - lineSize.height) // 2)
    gc.color = gc.theme.color.window_face
    gc:fillRect(Rectangle(0, 0, gc.width, gc.height))
    gc.color = gc.theme.color.text
    gc:fillText(left, 0, y)
    if right ~= "" then
      gc:fillText(right, gc.width - rightSize.width, y)
    end
  end

  ---Paint the active layer and font labels.
  ---@param ev table Canvas paint event.
  function self:paintDocumentInfo(ev)
    self:paintAlignedLabels(
      ev,
      self.documentLayerName or "No active text layer",
      self.documentFontName or ""
    )
  end

  ---Paint the unified glyph browser viewport and right vertical tool rail.
  ---@param ev table Canvas paint event.
  function self:paintWorkspace(ev)
    local gc = ev.context
    local vpRect, railRect = workspaceRects(gc.width, gc.height)
    local canvasRect = { x = 0, y = 0, width = gc.width, height = gc.height }
    gc.color = gc.theme.color.window_face
    gc:fillRect(Rectangle(0, 0, gc.width, gc.height))
    self.browser:paint(ev, self.drawing:snapshot(), vpRect)
    self.rail:paint(gc, railRect, canvasRect)
  end

  ---Refresh panel controls and repaint the active drawing state.
  function self:refresh()
    if not self.panel then
      return
    end
    local sprite, layer = self.drawing:active()
    local replaceEnabled = sprite ~= nil
    self.replaceSelectionEnabled = replaceEnabled
    self.copySelectionEnabled = self.document:canCopyCells()
    self.pasteSelectionEnabled = replaceEnabled and self.document:canPasteCells() or false
    local profileId, isCelOverride
    if sprite then
      profileId, isCelOverride = Model.celProfileId(sprite, layer, app.frame)
    end
    local index = sprite and Profile.index(sprite, profileId) or nil
    self.browser:setProfile(index)
    local selected = self.panel.data.group or "All characters"
    local options = { "All characters", RECENTLY_USED, USED_ALL_FRAMES, USED_CURRENT_FRAME }
    local found = selected == "All characters" or selected == RECENTLY_USED or isUsedGroup(selected)
    for _, group in ipairs(self.browser:groups()) do
      options[#options + 1] = group
      if group == selected then
        found = true
      end
    end
    if not found then
      selected = "All characters"
    end
    local usingUsedView = isUsedGroup(selected)
    local viewSettings = self:getGlyphViewSettings()
    if selected == RECENTLY_USED then
      self.browser:setUsed(nil, nil)
      if not self.recentSnapshot or #self.recentSnapshot == 0 then
        self.recentSnapshot = RecentHistory.read(self.plugin.preferences)
      end
      local status
      if not sprite then
        status = Model.markedLayer(app.sprite, app.layer) and "Asemode layer unavailable"
          or "Select an Asemode layer"
      end
      self.browser:setRecent(self.recentSnapshot, status, {
        orientation = viewSettings.recentOrientation,
        colors = viewSettings.recentColors,
      })
      self.browser:setQuery(self.panel.data.search or "", "All characters")
    elseif not usingUsedView then
      self.browser:setUsed(nil, nil)
      self.browser:setRecent(nil, nil)
      self.browser:setQuery(self.panel.data.search or "", selected)
    else
      self.browser:setRecent(nil, nil)
      local used = self.used
      local status
      if not sprite then
        status = Model.markedLayer(app.sprite, app.layer) and "Asemode layer unavailable"
          or "Select an Asemode layer"
      elseif used and used.error then
        status = "Cannot read used glyphs"
      elseif not used or not used.result then
        status = "Scanning used glyphs..."
      elseif used.stale then
        status = "Updating used glyphs..."
      elseif used.result.invalid > 0 then
        status = tostring(used.result.invalid) .. " invalid cells skipped"
      end
      self.browser:setUsed(used and used.result or { entries = {} }, status, used and used.error, {
        orientation = viewSettings.usedOrientation,
        colors = viewSettings.usedColors,
      })
      self.browser:setQuery(self.panel.data.search or "", "All characters")
    end
    local scroll = self.pendingViewScroll or self.pendingUsedScroll
    if scroll ~= nil and (not usingUsedView or self.used and self.used.result) then
      self.pendingViewScroll, self.pendingUsedScroll = nil, nil
      self.browser:setScrollRow(scroll)
    end
    self.documentLayerName = sprite and layer.name or "Select an Asemode layer"
    if not sprite and Model.markedLayer(app.sprite, app.layer) then
      self.documentFontName = ""
      if
        Model.meta(app.sprite).schemaVersion ~= Model.schemaVersion
        or Model.meta(app.layer).schemaVersion ~= Model.schemaVersion
      then
        self.documentLayerName = "Layer unavailable: update Asemode"
      else
        self.documentLayerName = "Layer unavailable: invalid layer data"
      end
    end
    if sprite then
      local geometry = Model.geometry(sprite)
      self.documentFontName = string.format(
        "%s%s · %d×%d cells",
        self.browser:profileName(),
        isCelOverride and " (cel)" or "",
        geometry.cellWidth,
        geometry.cellHeight
      )
      if not pcall(Model.editable, sprite, layer) then
        self.documentFontName = "Unlock and show the layer"
      end
    elseif not Model.markedLayer(app.sprite, app.layer) then
      self.documentFontName = ""
    end
    local optionKey = table.concat(options, "\0")
    local optionsChanged = optionKey ~= self.groupOptionsKey
    if optionsChanged or self.panel.data.group ~= selected then
      self.groupOptionsKey = optionKey
      self.panel:modify({ id = "group", options = options, option = selected })
    end
    if not self.panelBounds and (self.fitDefaultPanelSize or optionsChanged) then
      local bounds, size = self.panel.bounds, self.panel.sizeHint
      if size and (size.width > bounds.width or size.height > bounds.height) then
        self.panel.bounds = PanelGeometry.fitMinimum(bounds, size)
      end
      self.fitDefaultPanelSize = false
    end
    self.panel:repaint()
    self.dirty = false
  end

  ---Open or close the main drawing panel.
  function self:togglePanel()
    if self.panel then
      self.panel:close()
    else
      self:open()
    end
  end

  ---Open the drawing panel or show the existing one.
  function self:open()
    if self.panel then
      self.panel:show({ wait = false })
      return
    end
    local d
    -- Label updates must retain the size chosen by the user.
    d = self:dialog("Asemode", {
      resizeable = true,
      autofit = 0,
      onclose = function()
        if not self.closing then
          self.projects:check(app.sprite, app.sprites, true)
          self.projects:dismiss(app.sprite)
        end
        self:savePanelBounds(d.bounds)
        self.drawing:panelClosed()
        self.panel = nil
        self.recentSnapshot = nil
        self:closeUsed()
        if self.usedTimer then
          self.usedTimer:stop()
          self.usedTimer = nil
        end
        if self.usedSiteListener then
          app.events:off(self.usedSiteListener)
          self.usedSiteListener = nil
        end
        self.browser:clear()
        self.rail:clear()
        if self.timer then
          self.timer:stop()
          self.timer = nil
        end
      end,
    })
    self.panel = d
    self.lastPanelSprite, self.lastPanelLayer = app.sprite, app.layer
    self.lastPanelFrame = app.frame and app.frame.frameNumber or nil
    self.groupOptionsKey = nil
    self.usedSiteListener = app.events:on("sitechange", function()
      local used = self.used
      local currentFrame = app.frame and app.frame.frameNumber or nil
      if
        app.sprite ~= self.lastPanelSprite
        or app.layer ~= self.lastPanelLayer
        or currentFrame ~= self.lastPanelFrame
      then
        self.dirty = true
        self.lastPanelSprite, self.lastPanelLayer = app.sprite, app.layer
        self.lastPanelFrame = currentFrame
      end
      if
        used
        and (
          app.sprite ~= used.sprite
          or app.layer ~= used.layer
          or (used.frame and used.frame ~= currentFrame)
        )
      then
        self:closeUsed()
      end
    end)
    self.lastGroup = "All characters"
    self.recentSnapshot = nil
    self.pendingViewScroll, self.pendingUsedScroll = nil, nil
    self.fitDefaultPanelSize = not self.panelBounds
    local sprite = self.drawing:active()
    if sprite and not self.initialPanelReady then
      self.drawing:panelOpened(true)
      self.initialPanelReady = true
    else
      self.drawing:panelOpened(false)
    end
    local workspaceMinWidth = self.browser:minimumWidth() + ToolRail.GAP + ToolRail.WIDTH
    d:canvas({
      id = "document",
      width = workspaceMinWidth,
      height = DOCUMENT_HEADER_HEIGHT,
      hexpand = true,
      vexpand = false,
      onpaint = self:guard(function(ev)
        self:paintDocumentInfo(ev)
      end),
    })
      :newrow()
      :entry({
        id = "search",
        text = "",
        placeholder = "Character name",
        onchange = function()
          self.rail:closeOverflow(true)
          self.browser:setScrollRow(0)
          self.dirty = true
        end,
      })
      :combobox({
        id = "group",
        options = { "All characters", RECENTLY_USED, USED_ALL_FRAMES, USED_CURRENT_FRAME },
        option = "All characters",
        onchange = function()
          self.rail:closeOverflow(true)
          local previous = self.lastGroup or "All characters"
          local nextGroup = d.data.group or "All characters"
          self.viewScroll = self.viewScroll or {}
          self.viewScroll[previous] = self.browser:scrollRow()
          self.lastGroup = nextGroup
          self.pendingViewScroll = self.viewScroll[nextGroup] or 0
          self.pendingUsedScroll = nil
          self:closeUsed()
          if nextGroup == RECENTLY_USED then
            self.recentSnapshot = RecentHistory.read(self.plugin.preferences)
          else
            self.recentSnapshot = nil
          end
          if isUsedGroup(nextGroup) then
            if not self.usedTimer then
              self.usedTimer = Timer({
                interval = 0.025,
                ontick = self:backgroundGuard(function()
                  if self.panel then
                    self:tickUsed()
                    if self.dirty then
                      self:refresh()
                    end
                  end
                end),
              })
            end
            self.usedTimer:start()
          else
            if self.usedTimer then
              self.usedTimer:stop()
            end
            if
              not isUsedGroup(previous)
              and previous ~= RECENTLY_USED
              and nextGroup ~= RECENTLY_USED
            then
              self.pendingViewScroll = nil
              self.browser:setScrollRow(0)
            end
          end
          self.dirty = true
        end,
      })
      :newrow()
      :canvas({
        id = "glyphs",
        width = workspaceMinWidth,
        height = self.browser:minimumHeight(),
        hexpand = true,
        vexpand = true,
        onpaint = self:guard(function(ev)
          self:paintWorkspace(ev)
        end),
        onmousedown = self:guard(function(ev)
          if not self.rail:handleMouseDown(ev) then
            self.browser:handleMouseDown(ev)
          end
          if self.dirty and self.panel then
            self:refresh()
          end
        end),
        onmousemove = function(ev)
          if self.browser:isDraggingScrollbar() then
            if self.rail:clearHover() and self.panel then
              self.panel:repaint()
            end
            self.browser:handleMouseMove(ev)
            return
          end
          if self.rail:handleMouseMove(ev) then
            if self.browser:clearHover() and self.panel then
              self.panel:repaint()
            end
          else
            if self.rail:clearHover() and self.panel then
              self.panel:repaint()
            end
            self.browser:handleMouseMove(ev)
          end
        end,
        onmouseup = function(ev)
          self.rail:handleMouseUp(ev)
          self.browser:handleMouseUp()
        end,
        onwheel = function(ev)
          if not self.rail:handleWheel(ev) then
            self.browser:handleWheel(ev)
          end
        end,
        onkeydown = self:guard(function(ev)
          if not self.rail:handleKeyDown(ev) then
            self.browser:handleKeyDown(ev)
          end
        end),
      })
      :show({
        wait = false,
        bounds = PanelGeometry.keepOnscreen(self.panelBounds),
      })
    local sizeHint = d.sizeHint
    if self.panelBounds then
      d.bounds = PanelGeometry.fitMinimum(d.bounds, sizeHint)
    else
      local scale = app.uiScale or 1
      local bounds = PanelGeometry.fitMinimum(d.bounds, sizeHint)
      local initialGrid = self.browser:geometry()
      local extraWidth = initialGrid
          and math.max(0, self.browser:defaultWidth() - initialGrid.canvasWidth) * scale
        or math.max(0, self.browser:defaultWidth() - self.browser:minimumWidth()) * scale
      local extraHeight = initialGrid
          and math.max(0, self.browser:defaultHeight() - initialGrid.canvasHeight) * scale
        or math.max(0, self.browser:defaultHeight() - self.browser:minimumHeight()) * scale
      bounds = Rectangle(
        bounds.x,
        bounds.y,
        bounds.width + math.floor(extraWidth),
        bounds.height + math.floor(extraHeight)
      )
      if self.positionPanelLeftOnOpen then
        local minHeight = math.max(sizeHint and sizeHint.height or 0, bounds.height)
        bounds = PanelGeometry.atLeftSidebar(bounds, minHeight)
        self.positionPanelLeftOnOpen = nil
      end
      d.bounds = PanelGeometry.keepOnscreen(bounds)
    end
    self.timer = Timer({
      interval = 0.15,
      ontick = function()
        if self.errorDialogOpen then
          return
        end
        local ok, err = pcall(function()
          self:tick()
        end)
        if not ok and self.panel then
          self.browser:clear()
          self.panel:repaint()
          if self.panelError ~= tostring(err) then
            print("[Asemode panel error] " .. tostring(err))
            self.panelError = tostring(err)
          end
        elseif ok then
          self.panelError = nil
        end
      end,
    })
    self.timer:start()
    self:refresh()
  end

  ---Synchronize the drawing session and refresh dirty panel state.
  function self:tick()
    self:reconcileProjects()
    if self.document and self.document.tick then
      self.document:tick()
    end
    local sprite = self.drawing:active()
    local replaceEnabled = sprite ~= nil
    local copyEnabled = self.document:canCopyCells()
    local pasteEnabled = replaceEnabled and self.document:canPasteCells() or false
    if
      replaceEnabled ~= self.replaceSelectionEnabled
      or copyEnabled ~= self.copySelectionEnabled
      or pasteEnabled ~= self.pasteSelectionEnabled
    then
      self.dirty = true
    end
    self.drawing:tick(self.panel ~= nil)
    self:tickUsed()
    if self.dirty then
      self:refresh()
    end
  end

  ---Open the panel once for an eligible project after a site change.
  function self:reconcileProjects()
    if app.isUIAvailable and not self.tasks:blocksDrawing() then
      if self.projects:check(app.sprite, app.sprites, self.panel ~= nil) then
        self:open()
      end
    end
  end

  ---Start drawing-session event handling.
  function self:start()
    self.drawing:start()
  end

  ---Cancel tasks, stop listeners and timers, and close tracked dialogs.
  function self:close()
    self.closing = true
    self.projects:close()
    self:closeUsed()
    if self.usedTimer then
      self.usedTimer:stop()
      self.usedTimer = nil
    end
    if self.usedSiteListener then
      app.events:off(self.usedSiteListener)
      self.usedSiteListener = nil
    end
    self.tasks:close()
    self.drawing:close()
    if self.themeTimer then
      self.themeTimer:stop()
      self.themeTimer = nil
    end
    if self.timer then
      self.timer:stop()
      self.timer = nil
    end
    if self.panel then
      pcall(function()
        self:savePanelBounds(self.panel.bounds)
      end)
    end
    local dialogs = self.dialogs
    self.dialogs = {}
    for _, d in ipairs(dialogs) do
      pcall(function()
        d:close()
      end)
    end
    self.panel = nil
    Profile.invalidate()
  end

  local controls = Controls.new()

  ---Forward dialog creation to controller instance.
  ---@param ... any Arguments passed to self:dialog.
  ---@return Dialog dialog Created dialog instance.
  local function dialog(...)
    return self:dialog(...)
  end

  ---Forward callback guarding to controller instance.
  ---@param fn function Callback to guard.
  ---@return function guarded Guarded callback.
  local function guard(fn)
    return self:guard(fn)
  end

  ---Mark controller state dirty to trigger UI refresh.
  local function invalidate()
    self.dirty = true
  end

  ---Open main drawing panel.
  local function openPanel()
    self:open()
  end

  ---Position panel at left sidebar if bounds are unset.
  local function positionPanel()
    self:positionPanelAtLeftSidebar()
  end

  ---Focus an existing singleton dialog.
  ---@param key string Dialog key.
  ---@return boolean focused True if dialog was found and focused.
  local function focusDialog(key)
    return self:focusDialog(key)
  end
  self.font = FontWorkflow.new({
    library = library,
    preferences = plugin.preferences,
    tasks = self.tasks,
    drawing = self.drawing,
    controls = controls,
    dialog = dialog,
    focusDialog = focusDialog,
    guard = guard,
    invalidate = invalidate,
    openPanel = openPanel,
    onDialogClose = function(d, callback)
      local callbacks = self.openDialogs[d]
      if callbacks then
        callbacks[#callbacks + 1] = callback
      end
    end,
    isDialogOpen = function(d)
      return self.openDialogs[d] ~= nil
    end,
  })
  self.portable = PortableUI.new({
    library = library,
    tasks = self.tasks,
    drawing = self.drawing,
    controls = controls,
    font = self.font,
    dialog = dialog,
    focusDialog = focusDialog,
    guard = guard,
    openPanel = openPanel,
    positionPanel = positionPanel,
  })
  self.document = DocumentWorkflow.new({
    preferences = plugin.preferences,
    library = library,
    drawing = self.drawing,
    controls = controls,
    font = self.font,
    portable = self.portable,
    dialog = dialog,
    focusDialog = focusDialog,
    timer = function(options)
      return Timer(options)
    end,
    guard = guard,
    invalidate = invalidate,
    openPanel = openPanel,
    positionPanel = positionPanel,
  })
  return self
end

return M
