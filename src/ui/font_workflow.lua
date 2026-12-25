local U = require("src.core.util")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Loader = require("src.fonts.loader")
local Edit = require("src.document.edit")
local Validate = require("src.document.validate")
local Task = require("src.core.task")
local Settings = require("src.session.settings")
local Controls = require("src.ui.controls")
local FontPreview = require("src.ui.font_preview")
local FontBrowser = require("src.ui.font_browser")
local FontImportPreview = require("src.ui.font_import_preview")
local ManageLibraryDialog = require("src.ui.manage_library_dialog")
local ImportFontDialog = require("src.ui.import_font_dialog")
local TilesetSlicer = require("src.ui.tileset_slicer")
local M = {}

local FILTER_MAP = {
  ["All"] = "all",
  ["Fonts"] = "sfnt",
  ["Tilesets"] = "tileset",
}

local TILESET_COLOR_OPTIONS = {
  "Color-remapped (monochrome)",
  "Native tile colors (RGBA)",
}

local OPTION_LABEL_WIDTH_GRID = 50
local OPTION_LABEL_WIDTH_FULL = 66
local FONT_METRICS_LABEL_WIDTH = 36

---Choose the default library entry according to saved settings.
---@param entries table[] Catalog entries.
---@param preferred? table Previously selected entry `{ id, kind }`.
---@return table? selected Chosen entry.
local function defaultCatalogEntry(entries, preferred)
  local defaultFont = Settings.defaults()
  local fallback
  for _, entry in ipairs(entries) do
    if entry.id == defaultFont.fontId and entry.kind == defaultFont.fontKind then
      fallback = entry
    end
    if preferred and entry.id == preferred.id and entry.kind == preferred.kind then
      return entry
    end
  end
  return fallback or entries[1]
end

---Create the font library and font preparation workflow.
---@param deps table Font library, tasks, drawing, and UI callbacks.
---@return table workflow Font workflow.
function M.new(deps)
  local library = deps.library
  local self = { libraryViews = {}, tasks = deps.tasks, drawing = deps.drawing }
  local documentHasLayer = Edit.hasLayer
  local selectedFramesOnLayer = Edit.selectedFrames
  local hasLinkedCelOutsideScope = Edit.hasLinkedCelOutsideScope

  ---Resolve a frame number in the host or host-free preview tests.
  ---@param frame Frame|integer? Optional frame.
  ---@return integer number 1-based frame number.
  local function resolveFrameNumber(frame)
    return frame and U.frameNumber(frame) or 1
  end

  ---Register a library view for refresh notifications and cleanup on close.
  ---@param d Dialog Dialog owning the view.
  ---@param refresh fun(selectEntry?: table) Refresh callback.
  ---@param onClose? fun() Optional cleanup callback.
  local function registerView(d, refresh, onClose)
    local view = { dialog = d, refresh = refresh }
    self.libraryViews[#self.libraryViews + 1] = view
    if deps.onDialogClose then
      deps.onDialogClose(d, function()
        if onClose then
          onClose()
        end
        for i = #self.libraryViews, 1, -1 do
          if self.libraryViews[i] == view then
            table.remove(self.libraryViews, i)
            break
          end
        end
      end)
    end
  end

  ---Add a font catalog selector and register it for library refreshes.
  ---@param d Dialog Destination dialog.
  ---@param id string Control identifier.
  ---@param metadata? fun() Callback after catalog refresh.
  ---@param initialFont table? Initial selected font.
  ---@param onchange? fun() Selection change callback.
  ---@return table state Selector state and refresh methods.
  function self:libraryControl(d, id, metadata, initialFont, onchange)
    local state = { entries = {}, byLabel = {} }
    local refreshing = false

    ---Query library catalog and assemble labels and default selection.
    ---@param old? table Previously selected font.
    ---@return string[] labels Formatted font labels.
    ---@return string? selected Label to select.
    local function choices(old)
      state.entries, state.byLabel = library:catalog(), {}
      local labels, fallback, selected = {}, nil, nil
      local defaultFont = Settings.defaults()
      for _, entry in ipairs(state.entries) do
        labels[#labels + 1] = entry.label
        state.byLabel[entry.label] = entry
        if entry.id == defaultFont.fontId and entry.kind == defaultFont.fontKind then
          fallback = entry.label
        end
        if old and entry.id == old.id and entry.kind == old.kind then
          selected = entry.label
        end
      end
      return labels, selected or fallback or labels[1]
    end

    ---Repaint and update the font selector combobox.
    local function refresh()
      local old = state.byLabel[d.data[id]] or initialFont
      local labels, selected = choices(old)
      refreshing = true
      d:modify({ id = id, options = labels, option = selected })
      refreshing = false
      if metadata then
        metadata()
      end
    end
    local labels, selected = choices(initialFont)
    d:combobox({
      id = id,
      label = "Font",
      options = labels,
      option = selected,
      onchange = function()
        if not refreshing and onchange then
          onchange()
        end
      end,
    })
    state.selected = function()
      return state.byLabel[d.data[id]]
    end
    state.refresh = refresh
    local view = { dialog = d, refresh = refresh }
    self.libraryViews[#self.libraryViews + 1] = view
    if deps.onDialogClose then
      deps.onDialogClose(d, function()
        for i = #self.libraryViews, 1, -1 do
          if self.libraryViews[i] == view then
            table.remove(self.libraryViews, i)
            break
          end
        end
      end)
    end
    return state
  end

  ---Trigger refresh across all open library font views.
  ---@param selectEntry? table Optional `{ id, kind }` to select in browser views.
  local function refreshLibraries(selectEntry)
    local views = {}
    for _, view in ipairs(self.libraryViews) do
      if deps.isDialogOpen(view.dialog) then
        view.refresh(selectEntry)
        views[#views + 1] = view
      end
    end
    self.libraryViews = views
  end

  local openImportFontDialog, openImportTilesetDialog

  ---Open dialog for renaming and removing user-imported fonts and tilesets.
  local function manageUserFonts()
    ManageLibraryDialog.open(deps, {
      FontBrowser = FontBrowser,
      registerView = registerView,
      refreshLibraries = refreshLibraries,
      openImportFont = openImportFontDialog,
      openImportTileset = openImportTilesetDialog,
    })
  end

  ---Run font preparation jobs and invoke a completion callback.
  ---@param items table[] Jobs or records containing jobs.
  ---@param complete fun(items: table[]) Completion callback.
  ---@return table? handle Task handle, or nil for an empty list.
  function self:runJobs(items, complete)
    U.check(not self.tasks:isActive(), "Finish or cancel the current import first")
    if #items == 0 then
      complete(items)
      return
    end
    local task = Task.new(function(checkpoint)
      local totalGlyphs, completedGlyphs = 0, 0
      for _, item in ipairs(items) do
        local job = item.job or item
        totalGlyphs = totalGlyphs + math.max(1, #job.glyphs)
      end
      for current, item in ipairs(items) do
        local job = item.job or item
        repeat
          local done = job:step(16)
          checkpoint(
            string.format("Font %d/%d · glyph %d/%d", current, #items, job.position, #job.glyphs),
            (completedGlyphs + job.position) / math.max(1, totalGlyphs)
          )
          if done then
            break
          end
        until false
        completedGlyphs = completedGlyphs + math.max(1, #job.glyphs)
      end
      return items
    end)
    return self.tasks:start(
      task,
      { title = "Build Glyph Masks", progress = "Preparing font...", complete = complete }
    )
  end

  ---Show a completed font job and invoke the callback after confirmation.
  ---@param job AsemodeFontJob Completed font job.
  ---@param complete function Confirmation callback.
  ---@param target Sprite? Destination sprite for canvas preview.
  ---@param buttonLabel? string Optional action button label. Defaults to `"Use font"`.
  ---@param scope? table Optional replacement scope details.
  function self:preview(job, complete, target, buttonLabel, scope)
    if deps.focusDialog and deps.focusDialog("fontMetrics") then
      return
    end
    local d, p = nil, job.profile
    local sample = FontPreview.sample(job)
    local extent = FontPreview.prepare(job, sample)
    d = deps.dialog("Font Metrics Preview", { singleton = "fontMetrics" })
    local infoRows = {}
    local function addInfo(label, text)
      infoRows[#infoRows + 1] = { label = label, text = text }
    end
    if target and target.isValid then
      local g = Model.managed(target) and U.copy(Model.geometry(target))
        or { originX = 0, originY = 0 }
      g.cellWidth, g.cellHeight = p.cellWidth, p.cellHeight
      local cov = Model.coverage(target, g)
      addInfo(
        "Canvas",
        string.format(
          "%d×%d px · %d×%d cells%s",
          target.width,
          target.height,
          cov.columns,
          cov.rows,
          cov.partial and " · partial edges" or ""
        )
      )
    end
    if scope and scope.label then
      addInfo("Scope", scope.label)
      if scope.linked then
        addInfo("Linked cel", "Selected cel will be unlinked")
      end
    end
    local missing = 0
    for _, glyph in ipairs(job.glyphs) do
      if glyph.renderFallback then
        missing = missing + 1
      end
    end
    if missing > 0 then
      addInfo("Missing", missing .. " shown as spaces; Unicode kept")
    end
    local clipping = p.clippedGlyphs > 0 and (p.clippedGlyphs .. " glyph(s) may clip")
      or (
        (p.kind == "bitmap" or p.kind == "tileset") and "Tileset cells use the full tile area"
        or "None detected"
      )
    if job.fit and job.fit.scope == "Used" and job.fit.primarySupported > 0 then
      if job.fit.primaryClipped > 0 then
        clipping = job.fit.primaryClipped
          .. " used glyph(s) may clip · "
          .. p.clippedGlyphs
          .. " total"
      elseif p.clippedGlyphs > 0 then
        clipping = clipping .. " · used glyphs fit"
      end
    end
    addInfo(
      p.kind == "tileset" and "Tileset" or "Font",
      p.name
        .. (
          p.kind == "tileset"
            and (" · " .. (p.colorMode == "native" and "Native colors" or "Color-remapped"))
          or (p.pixelSize and (" · " .. tostring(p.pixelSize) .. " px") or "")
        )
    )
    addInfo(
      "Grid",
      string.format("%d glyphs · %d×%d cells", #job.glyphs, p.cellWidth, p.cellHeight)
    )
    addInfo(
      "Natural",
      string.format(
        "%d×%d px · baseline %.2f px from top%s",
        p.naturalWidth,
        p.naturalHeight,
        p.baseline,
        (p.baseline < 0 or p.baseline > p.cellHeight) and " (outside cell)" or ""
      )
    )
    addInfo("Clipping", clipping)

    -- Use aligned label canvases instead of native label fields so Aseprite
    -- does not reserve a global label gutter to the left of the preview/button.
    for index, row in ipairs(infoRows) do
      Controls.addAlignedLabel(
        d,
        "fontMetricsInfoLabel" .. index,
        row.label,
        FONT_METRICS_LABEL_WIDTH
      )
      d:samerow():label({ text = row.text }):newrow()
    end
    d:canvas({
      width = p.clippedGlyphs > 0 and FontPreview.WIDTH or FontPreview.COMPACT_WIDTH,
      height = p.clippedGlyphs > 0 and FontPreview.HEIGHT or FontPreview.COMPACT_HEIGHT,
      onpaint = function(ev)
        FontPreview.paint(ev.context, job, sample, extent)
      end,
    }):newrow()
    d:button({
      text = buttonLabel or "Use font",
      focus = true,
      onclick = deps.guard(function()
        complete(job, true)
        d:close()
      end),
    }):show({ wait = false })
  end

  ---Replace font profile and rerender text cells on a layer or cel scope.
  ---@param sprite Sprite Target document.
  ---@param layer Layer Target text layer.
  ---@param job table Completed font preparation job.
  ---@param allowClipping boolean Whether clipping is accepted.
  ---@param committed? fun() Callback after replacement is committed.
  ---@param frames? integer[] Cel frames to replace, or nil for the entire layer.
  local function replaceLayerWithJob(sprite, layer, job, allowClipping, committed, frames)
    U.check(documentHasLayer(sprite, layer), "The document or layer was closed")
    Validate.requireValid(sprite, layer)
    local captured = job.replacementContext
    if captured then
      U.check(
        captured.sprite == sprite
          and captured.layer == layer
          and captured.signature == Edit.layerSignature(sprite, layer, captured.frames),
        "The target changed after preparation; choose the replacement font again"
      )
    else
      Loader.ensureCharacters(job, Edit.characters(sprite, layer, frames))
      job:finish()
    end
    app.sprite, app.layer = sprite, layer
    self.drawing:ensureActive()
    self.drawing:flush()
    app.transaction("Replace Textmode Font", function()
      local id = Profile.install(sprite, job, allowClipping)
      if frames then
        Edit.replaceCelsFont(sprite, layer, frames, id)
      else
        Edit.replaceFont(sprite, layer, id)
      end
    end)
    self.drawing:invalidateStamps()
    self.drawing:ensureActive()
    self.drawing:prepareBoth()
    if committed then
      committed()
    end
    deps.invalidate()
  end

  ---Add a new textmode layer or create a sprite with the prepared font.
  ---@param target Sprite? Destination sprite or nil for new sprite.
  ---@param job table Completed font preparation job.
  ---@param allowClipping boolean Whether clipping is accepted.
  ---@param context? table Target geometry and layer context.
  ---@param committed? fun() Callback after layer is attached.
  local function addFontLayer(target, job, allowClipping, context, committed)
    local foregroundGlyph, backgroundGlyph = Profile.defaultStamps(job.glyphs)
    if target then
      local first = not Model.managed(target)
      context = context
        or {
          geometry = Model.managed(target) and U.copy(Model.geometry(target)) or nil,
          unmanaged = first,
          anchor = app.sprite == target and app.layer or nil,
        }
      context.foregroundGlyph, context.backgroundGlyph = foregroundGlyph, backgroundGlyph
      local drawing = self.drawing:snapshot()
      context.fg, context.bg = drawing.fg, first and "#00000000" or drawing.bg
      Model.attach(target, job, allowClipping, context)
      self.drawing:setColors(nil, nil, context.bg)
    else
      local defaults = Settings.read(deps.preferences or {}, library)
      Model.create(job, defaults.columns, defaults.rows, allowClipping)
    end
    if committed then
      committed()
    end
    self.drawing:setImportedStamps(foregroundGlyph, backgroundGlyph)
    deps.openPanel()
    self.drawing:prepareBoth()
  end

  ---Validate target geometry and commit a prepared font or tileset job.
  ---@param target Sprite? Target sprite.
  ---@param layer Layer? Target layer.
  ---@param g table? Captured geometry at dialog open.
  ---@param context table? Captured attachment context.
  ---@param canReplace boolean Whether replace is permitted.
  ---@param action string `"add"`, `"replaceCel"`, or `"replaceLayer"`.
  ---@param job table Prepared job.
  ---@param staged? table Staged library item.
  ---@param dialogsToClose Dialog[] Dialogs to close after commit.
  ---@param selectedFrames? integer[] Captured cel selection on the target layer.
  local function runAndCommitJob(
    target,
    layer,
    g,
    context,
    canReplace,
    action,
    job,
    staged,
    dialogsToClose,
    selectedFrames
  )
    local replacing = action ~= "add"
    local replacementFrames = action == "replaceCel" and selectedFrames or nil
    if replacing then
      U.check(canReplace and documentHasLayer(target, layer), "Select an Asemode layer to replace")
      local required = Edit.characters(target, layer, replacementFrames)
      local replacementSignature = Edit.layerSignature(target, layer, replacementFrames)
      Loader.ensureCharacters(job, required)
      job.replacementContext = {
        sprite = target,
        layer = layer,
        signature = replacementSignature,
        frames = replacementFrames,
      }
    end
    self:runJobs({ job }, function()
      self:preview(job, function(_, allowClipping)
        if staged then
          library:checkStage(staged)
        end
        local function committed()
          if staged then
            library:commit(staged)
            refreshLibraries({ id = staged.id, kind = "user" })
          end
        end
        if replacing then
          replaceLayerWithJob(target, layer, job, allowClipping, committed, replacementFrames)
        else
          addFontLayer(target, job, allowClipping, context, committed)
        end
        for _, dlg in ipairs(dialogsToClose or {}) do
          if dlg and dlg.close then
            pcall(dlg.close, dlg)
          end
        end
      end, target, nil, replacing and {
        label = replacementFrames
            and (#replacementFrames == 1 and ("Frame " .. replacementFrames[1] .. " (cel)") or (tostring(
              #replacementFrames
            ) .. " selected cels"))
          or ("Entire layer (" .. tostring(target.frames and #target.frames or 1) .. " frames)"),
        linked = hasLinkedCelOutsideScope(target, layer, replacementFrames or (function()
          local all = {}
          for _, cel in ipairs(layer.cels or {}) do
            all[#all + 1] = U.frameNumber(cel.frame)
          end
          return all
        end)()),
      } or nil)
    end)
  end

  ---Validate that the target sprite and its grid have not changed since opening.
  ---@param target Sprite? Target sprite.
  ---@param g table? Captured geometry.
  local function validateTargetGrid(target, g)
    if target then
      Model.requireEligible(target)
      if g then
        local current = Model.geometry(target)
        U.check(
          current.cellWidth == g.cellWidth
            and current.cellHeight == g.cellHeight
            and current.originX == g.originX
            and current.originY == g.originY,
          "The document grid changed; open Fonts again"
        )
      end
    end
  end

  ---Open the library-only Import Font (.ttf/.otf) dialog with Canvas-First Loupe Deck preview.
  openImportFontDialog = function()
    ImportFontDialog.open(deps, {
      Loader = Loader,
      FontImportPreview = FontImportPreview,
      refreshLibraries = refreshLibraries,
    })
  end

  ---Open the library-only Import Tileset dialog with live sprite-sheet slicer preview.
  openImportTilesetDialog = function()
    TilesetSlicer.open({
      dialog = deps.dialog,
      focusDialog = deps.focusDialog,
      library = library,
      guard = deps.guard,
      onLibraryChanged = function(selectedEntry)
        refreshLibraries(selectedEntry)
      end,
    }, {
      title = "Import Tileset",
      singleton = "importTileset",
    })
  end

  -- Both entry points share one library dialog, target capture, sizing, preview, and commit.
  local libraryKey = "fonts"
  local activeLibrary

  ---Compare captured grid geometry without sharing mutable table identity.
  ---@param left? table Captured geometry.
  ---@param right? table Current geometry.
  ---@return boolean equal True when both geometries match.
  local function sameGrid(left, right)
    if left == nil or right == nil then
      return left == right
    end
    return left.cellWidth == right.cellWidth
      and left.cellHeight == right.cellHeight
      and left.originX == right.originX
      and left.originY == right.originY
  end

  ---Open the Asemode Studio Browser for fonts and tilesets.
  ---@param options table Panel options (`requireTarget`).
  local function openLibrary(options)
    local requireTarget = options.requireTarget == true
    local target = app.sprite
    if target then
      Model.requireEligible(target)
    end
    if requireTarget then
      U.check(target, "Open an RGB sprite first")
    end
    local g = target and Model.managed(target) and U.copy(Model.geometry(target)) or nil
    local sprite, layer = target, target and app.layer or nil
    local canReplace = target and Model.textLayer(target, layer) or false
    local activeFrameNumber = canReplace and resolveFrameNumber(app.frame) or nil
    local activeCelProfileId, activeCelOverride
    local selectedFrames = {}
    if canReplace then
      activeCelProfileId, activeCelOverride = Model.celProfileId(sprite, layer, activeFrameNumber)
      selectedFrames = selectedFramesOnLayer(layer)
    end
    local selectedFramesKey = table.concat(selectedFrames, ",")
    if activeLibrary and deps.isDialogOpen and not deps.isDialogOpen(activeLibrary.dialog) then
      activeLibrary = nil
    end
    if activeLibrary then
      if
        activeLibrary.target == target
        and activeLibrary.layer == layer
        and activeLibrary.canReplace == canReplace
        and activeLibrary.frameNumber == activeFrameNumber
        and activeLibrary.activeCelProfileId == activeCelProfileId
        and activeLibrary.selectedFramesKey == selectedFramesKey
        and sameGrid(activeLibrary.g, g)
      then
        if deps.focusDialog then
          deps.focusDialog(libraryKey)
        end
        return
      end
      local previous = activeLibrary
      activeLibrary = nil
      previous.dialog:close()
    elseif deps.focusDialog and deps.focusDialog(libraryKey) then
      return
    end
    local context = target and { geometry = g, unmanaged = not g, anchor = layer } or nil
    local currentProfile = canReplace and Profile.index(sprite, activeCelProfileId).profile or nil
    local d = deps.dialog("Fonts & Tilesets", { singleton = libraryKey })

    local browser
    local syncedLabel
    local dialogShown = false
    local modifyIfChanged, modifyState = Controls.createModifyCache(d)
    local controlEnabled = modifyState.enabled

    ---Resolve the currently selected library entry, honoring programmatic test overrides.
    ---@return table? entry Selected catalog entry.
    local function selectedLibraryEntry()
      local external = d.data and d.data.bundledFont
      if type(external) == "string" and external ~= "" and external ~= syncedLabel then
        browser:select(external)
        syncedLabel = external
      end
      return browser:selected()
    end

    ---Sync context-sensitive footer controls for the currently selected font or tileset.
    local function syncContextControls()
      local entry = browser:selected()
      local isTileset = entry and entry.assetKind == "tileset" or false
      syncedLabel = entry and entry.label or nil
      if type(d.data) == "table" then
        pcall(function()
          d.data.bundledFont = syncedLabel
        end)
      end

      local prevBounds = dialogShown and d.bounds or nil
      local layoutChanged = false

      -- Vector font options (hidden for tilesets)
      if g then
        layoutChanged = modifyIfChanged("fontSizingLabel", not isTileset) or layoutChanged
        layoutChanged = modifyIfChanged("fontSizing", not isTileset) or layoutChanged
      end
      local sizeEnabled = (not isTileset) and ((not g) or d.data.fontSizing == "Custom")
      layoutChanged = modifyIfChanged("sizeLabel", not isTileset) or layoutChanged
      layoutChanged = modifyIfChanged("size", not isTileset, sizeEnabled) or layoutChanged
      layoutChanged = modifyIfChanged("sizeIncrease", not isTileset, sizeEnabled) or layoutChanged
      layoutChanged = modifyIfChanged("sizeDecrease", not isTileset, sizeEnabled) or layoutChanged
      -- Tileset options (shown only for tilesets)
      if isTileset then
        local desiredColor = (entry.defaultColorMode == "native") and TILESET_COLOR_OPTIONS[2]
          or TILESET_COLOR_OPTIONS[1]
        layoutChanged = modifyIfChanged("tilesetColorModeLabel", true) or layoutChanged
        if browser._lastTilesetKey ~= (entry.kind .. ":" .. entry.id) then
          browser._lastTilesetKey = entry.kind .. ":" .. entry.id
          layoutChanged = modifyIfChanged("tilesetColorMode", true, nil, { option = desiredColor })
            or layoutChanged
          browser:setTilesetColorMode(entry.defaultColorMode or "remap")
        else
          layoutChanged = modifyIfChanged("tilesetColorMode", true) or layoutChanged
        end
        if g then
          layoutChanged = modifyIfChanged("tilesetColorModeSpacer", true) or layoutChanged
        end
      else
        layoutChanged = modifyIfChanged("tilesetColorModeLabel", false) or layoutChanged
        layoutChanged = modifyIfChanged("tilesetColorMode", false) or layoutChanged
        if g then
          layoutChanged = modifyIfChanged("tilesetColorModeSpacer", false) or layoutChanged
        end
      end

      modifyIfChanged("addLayer", nil, target ~= nil and entry ~= nil)
      local multiFrame = target ~= nil and target.frames ~= nil and #target.frames > 1
      modifyIfChanged("replaceCelFont", multiFrame, canReplace and entry ~= nil, {
        text = #selectedFrames > 1 and ("Set " .. #selectedFrames .. " cels..") or "Set cel font..",
      })
      modifyIfChanged("replaceLayerFont", true, canReplace and entry ~= nil, {
        text = multiFrame and "Replace layer.." or "Replace font..",
      })
      modifyIfChanged("resetCelFont", multiFrame, canReplace and activeCelOverride == true)
      local hasLibError = library.error ~= nil
      layoutChanged = modifyIfChanged("libraryErrorIcon", hasLibError) or layoutChanged
      layoutChanged = modifyIfChanged("libraryError", hasLibError) or layoutChanged

      if dialogShown and layoutChanged and prevBounds then
        local hint = d.sizeHint
        local width = prevBounds.width
        local height = prevBounds.height
        if hint then
          width = math.max(width, hint.width)
          height = math.max(height, hint.height)
        end
        d.bounds = Rectangle(prevBounds.x, prevBounds.y, width, height)
      end
      d:repaint()
    end

    ---Toggle numeric cell dimension inputs based on sizing mode.
    local function updateCellInputs()
      local enabled = d.data.cellSizing == "Custom"
      deps.controls:setNumericEnabled(d, { "cellWidth", "cellHeight" }, enabled)
    end

    ---Open author or source URL for the selected entry.
    ---@param linkKey string `"authorUrl"` or `"sourceUrl"`.
    local function openLibraryLink(linkKey)
      local entry = selectedLibraryEntry()
      U.check(entry and entry[linkKey], "This item has no link for that field")
      app.command.Launch({ path = entry[linkKey] })
    end

    local startImport = deps.guard(function(action)
      local data = d.data
      validateTargetGrid(target, g)
      local replacing = action ~= "add"
      if replacing then
        U.check(
          canReplace and documentHasLayer(sprite, layer),
          "Select an Asemode layer to replace"
        )
      end
      local selected = U.check(selectedLibraryEntry(), "Choose a library font or tileset")
      local geometry = replacing and Model.geometry(sprite) or g
      local replacementFrames = action == "replaceCel" and selectedFrames or nil
      local required = replacing and Edit.characters(sprite, layer, replacementFrames) or nil
      local options = {
        cellWidth = geometry and geometry.cellWidth or nil,
        cellHeight = geometry and geometry.cellHeight or nil,
        pixelSize = data.size,
      }
      if selected.assetKind == "tileset" then
        options.colorMode = data.tilesetColorMode == TILESET_COLOR_OPTIONS[2] and "native"
          or "remap"
        if not geometry then
          options.pixelSize = nil
        end
      elseif geometry and data.fontSizing == "Fit to cells" then
        options.pixelSize = replacing
            and (action == "replaceCel" and currentProfile.pixelSize or Profile.index(
              sprite,
              Model.meta(layer).fontProfileId
            ).profile.pixelSize)
          or geometry.cellHeight
        options.fit = { characters = required or {} }
      end
      if not geometry and data.cellSizing == "Custom" then
        options.cellWidth = U.integer(data.cellWidth, "Cell width", 1, 128)
        options.cellHeight = U.integer(data.cellHeight, "Cell height", 1, 128)
      end
      local job = library:job(selected, options)
      runAndCommitJob(
        sprite,
        layer,
        g,
        context,
        canReplace,
        action,
        job,
        nil,
        { d },
        selectedFrames
      )
    end)

    browser = FontBrowser.new({
      library = library,
      geometry = g,
      onSelect = function()
        syncContextControls()
      end,
      onOpenLink = deps.guard(function(linkKey)
        openLibraryLink(linkKey)
      end),
      onActivate = function()
        if target ~= nil then
          startImport("add")
        end
      end,
    })

    local function refreshBrowser(preferred)
      local entries = library:catalog()
      local pick = preferred or browser:selected() or defaultCatalogEntry(entries)
      browser:setEntries(entries, pick)
      syncContextControls()
    end

    local view = { dialog = d, refresh = refreshBrowser }
    self.libraryViews[#self.libraryViews + 1] = view
    if deps.onDialogClose then
      deps.onDialogClose(d, function()
        if activeLibrary and activeLibrary.dialog == d then
          activeLibrary = nil
        end
        browser:clearCache()
        for i = #self.libraryViews, 1, -1 do
          if self.libraryViews[i] == view then
            table.remove(self.libraryViews, i)
            break
          end
        end
      end)
    end

    -- Row 1: Unified Filter + Search + Studio Actions toolbar
    d:combobox({
      id = "filter",
      options = { "All", "Fonts", "Tilesets" },
      option = "All",
      hexpand = false,
      onchange = function()
        browser:setFilter(FILTER_MAP[d.data.filter] or "all")
        syncContextControls()
      end,
    })
      :samerow()
      :entry({
        id = "search",
        text = "",
        placeholder = "Search fonts & tilesets",
        hexpand = true,
        onchange = function()
          browser:setSearch(d.data.search)
          syncContextControls()
        end,
      })
    d:samerow()
      :button({
        id = "uploadFont",
        text = "+ Font..",
        hexpand = false,
        onclick = deps.guard(function()
          openImportFontDialog()
        end),
      })
      :samerow()
      :button({
        id = "uploadTileset",
        text = "+ Tileset..",
        hexpand = false,
        onclick = deps.guard(function()
          openImportTilesetDialog()
        end),
      })
      :samerow()
      :button({
        id = "manageUserFonts",
        text = "Manage..",
        hexpand = false,
        onclick = deps.guard(function()
          manageUserFonts()
        end),
      })

    -- Row 2: Two-Column Visual Studio Browser Canvas
    d:newrow()
    FontBrowser.attachCanvas(d, "fontBrowser", browser, { guard = deps.guard })

    -- Row 3: Context-Aware Options (Vector Font vs Tileset — flush edge-to-edge)
    local optionLabelWidth = g and OPTION_LABEL_WIDTH_GRID or OPTION_LABEL_WIDTH_FULL
    if g then
      d:newrow()
      Controls.addAlignedLabel(d, "fontSizingLabel", "Font sizing", optionLabelWidth)
      d:samerow():combobox({
        id = "fontSizing",
        options = { "Fit to cells", "Custom" },
        option = "Fit to cells",
        hexpand = true,
        onchange = function()
          local enabled = d.data.fontSizing == "Custom"
          controlEnabled.size = enabled
          controlEnabled.sizeIncrease = enabled
          controlEnabled.sizeDecrease = enabled
          deps.controls:setNumericEnabled(d, { "size" }, enabled)
        end,
      })
    end
    d:newrow()
    Controls.addAlignedLabel(d, "sizeLabel", "Font size", optionLabelWidth)
    d:samerow()
    deps.controls:addFontSizeInput(
      d,
      currentProfile and tostring(currentProfile.pixelSize) or "8",
      { enabled = not g, noLabel = true }
    )
    d:newrow()
    Controls.addAlignedLabel(d, "tilesetColorModeLabel", "Color mode", optionLabelWidth, false)
    d:samerow():combobox({
      id = "tilesetColorMode",
      options = TILESET_COLOR_OPTIONS,
      option = TILESET_COLOR_OPTIONS[1],
      hexpand = true,
      visible = false,
      onchange = function()
        local mode = d.data.tilesetColorMode == TILESET_COLOR_OPTIONS[2] and "native" or "remap"
        browser:setTilesetColorMode(mode)
        d:repaint()
      end,
    })
    if g then
      -- Reserve the font panel's second input row so switching to a tileset does not shrink the dialog.
      d:newrow():canvas({
        id = "tilesetColorModeSpacer",
        width = 1,
        height = 16,
        hexpand = false,
        vexpand = false,
        visible = false,
      })
    end
    if not g then
      d:newrow()
      Controls.addAlignedLabel(d, "cellSizingLabel", "Cell dimensions", optionLabelWidth)
      d:samerow():combobox({
        id = "cellSizing",
        options = { "Automatic", "Custom" },
        option = "Automatic",
        hexpand = true,
        onchange = updateCellInputs,
      })
      d:newrow()
      Controls.addAlignedLabel(d, "cellWidthLabel", "Cell width (px)", optionLabelWidth)
      d:samerow()
      deps.controls:addNumericInput(
        d,
        "cellWidth",
        "Cell width (pixels)",
        "8",
        { min = 1, max = 128, enabled = false, noLabel = true }
      )
      d:newrow()
      Controls.addAlignedLabel(d, "cellHeightLabel", "Cell height (px)", optionLabelWidth)
      d:samerow()
      deps.controls:addNumericInput(
        d,
        "cellHeight",
        "Cell height (pixels)",
        "8",
        { min = 1, max = 128, enabled = false, noLabel = true }
      )
    end

    -- Row 4: Action Footer
    d:newrow():button({
      id = "addLayer",
      text = "Add layer..",
      enabled = target ~= nil,
      focus = true,
      onclick = function()
        startImport("add")
      end,
    })
    d:samerow():button({
      id = "replaceCelFont",
      text = #selectedFrames > 1 and ("Set " .. #selectedFrames .. " cels..") or "Set cel font..",
      enabled = canReplace,
      visible = target ~= nil and target.frames ~= nil and #target.frames > 1,
      onclick = function()
        startImport("replaceCel")
      end,
    })
    d:samerow():button({
      id = "replaceLayerFont",
      text = target ~= nil and target.frames ~= nil and #target.frames > 1 and "Replace layer.."
        or "Replace font..",
      enabled = canReplace,
      onclick = function()
        startImport("replaceLayer")
      end,
    })
    d:samerow():button({
      id = "resetCelFont",
      text = "Reset cel",
      enabled = canReplace and activeCelOverride == true,
      visible = target ~= nil and target.frames ~= nil and #target.frames > 1,
      onclick = deps.guard(function()
        self:resetCelFont()
        d:close()
      end),
    })
    d:newrow()
    Controls.addWarningIcon(d, "libraryErrorIcon", nil, library.error ~= nil):samerow():label({
      id = "libraryError",
      text = "Saved Library unavailable. Open <Manage..> to reset it.",
      visible = library.error ~= nil,
    })

    refreshBrowser(defaultCatalogEntry(library:catalog()))
    d:show({ wait = false })
    activeLibrary = {
      dialog = d,
      target = target,
      layer = layer,
      g = g,
      canReplace = canReplace,
      frameNumber = activeFrameNumber,
      activeCelProfileId = activeCelProfileId,
      selectedFramesKey = selectedFramesKey,
    }
    dialogShown = true
    d:repaint()
  end

  ---Open the font and tileset library manager.
  function self:importFont()
    openLibrary({ requireTarget = false })
  end

  ---Open the font and tileset library workspace to add a text layer.
  function self:addLayer()
    openLibrary({ requireTarget = true })
  end

  ---Reset the active cel font to the layer default.
  function self:resetCelFont()
    local sprite, layer = app.sprite, app.layer
    U.check(Model.textLayer(sprite, layer), "Select an Asemode layer")
    local frame = U.frameNumber(app.frame)
    local _, isOverride = Model.celProfileId(sprite, layer, frame)
    U.check(isOverride, "The active cel uses the layer font")
    self.drawing:flush()
    Edit.resetCelFont(sprite, layer, frame)
    self.drawing:invalidateStamps()
    self.drawing:ensureActive()
    self.drawing:prepareBoth()
    deps.invalidate()
  end

  return self
end
return M
