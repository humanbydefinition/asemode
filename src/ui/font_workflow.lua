local U = require("src.core.util")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Loader = require("src.fonts.loader")
local Edit = require("src.document.edit")
local Validate = require("src.document.validate")
local FontNames = require("src.fonts.names")
local Task = require("src.core.task")
local Settings = require("src.core.settings")
local Controls = require("src.ui.controls")
local FontPreview = require("src.ui.font_preview")
local FontBrowser = require("src.ui.font_browser")
local FontImportPreview = require("src.ui.font_import_preview")
local WarningIcon = require("src.ui.warning_icon")
local ImportPreviewDeck = require("src.ui.import_preview_deck")
local TilesetSlicer = require("src.ui.tileset_slicer")
local Theme = require("src.ui.theme")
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

---Check whether a given layer exists within a target sprite.
---@param sprite Sprite? Target sprite.
---@param layer Layer? Candidate layer.
---@return boolean exists True if candidate is among sprite layers.
local function documentHasLayer(sprite, layer)
  if not (sprite and sprite.isValid and layer) then
    return false
  end
  for _, candidate in ipairs(Model.layers(sprite)) do
    if candidate == layer then
      return true
    end
  end
  return false
end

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

  ---Resolve a frame number in the host or host-free preview tests.
  ---@param frame Frame|integer? Optional frame.
  ---@return integer number 1-based frame number.
  local function frameNumber(frame)
    return frame and U.frameNumber(frame) or 1
  end

  ---Return the active frame or selected frames on the active layer.
  ---@param layer Layer Target layer.
  ---@return integer[] frames Sorted frame numbers.
  local function selectedFramesOnLayer(layer)
    local frames, seen = {}, {}
    local rangeType = rawget(_G, "RangeType")
    local range = app.range
    if range and rangeType and range.type == rangeType.CELS then
      for _, cel in ipairs(range.cels or {}) do
        local sameLayer = cel.layer == layer
        if not sameLayer and cel.layer and layer.uuid then
          sameLayer = cel.layer.uuid == layer.uuid
        end
        if sameLayer then
          local number = U.frameNumber(cel.frame)
          if not seen[number] then
            seen[number] = true
            frames[#frames + 1] = number
          end
        end
      end
    end
    if #frames == 0 then
      frames[1] = frameNumber(app.frame)
    end
    table.sort(frames)
    return frames
  end

  ---Check whether the selected cels link to cels outside the target scope.
  ---@param sprite Sprite Target document.
  ---@param layer Layer Target layer.
  ---@param frames integer[] Target frames.
  ---@return boolean linked True when at least one linked peer is outside scope.
  local function hasLinkedCelOutsideScope(sprite, layer, frames)
    local selected, imageIds = {}, {}
    for _, frame in ipairs(frames) do
      selected[tostring(layer.uuid) .. "\0" .. tostring(frame)] = true
      local cel = layer.cel and layer:cel(frame) or nil
      if cel then
        imageIds[cel.image.id] = true
      end
    end
    if next(imageIds) == nil then
      return false
    end
    for _, candidateLayer in ipairs(Model.layers(sprite)) do
      for _, cel in ipairs(candidateLayer.cels or {}) do
        if imageIds[cel.image.id] then
          local key = tostring(candidateLayer.uuid) .. "\0" .. tostring(U.frameNumber(cel.frame))
          if not selected[key] then
            return true
          end
        end
      end
    end
    return false
  end

  ---Choose primary and secondary glyphs from a font repertoire.
  ---@param glyphs table[] Prepared glyphs.
  ---@return string primary Primary glyph key.
  ---@return string secondary Secondary glyph key.
  function self:defaultBrushes(glyphs)
    return Profile.defaultStamps(glyphs)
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
    if deps.focusDialog and deps.focusDialog("manageUserFonts") then
      return
    end
    local d = deps.dialog("Manage User Library", { singleton = "manageUserFonts" })
    local browser

    local function syncSelection()
      local entry = browser:selected()
      local enabled = entry ~= nil and not library.error
      d:modify({ id = "name", text = entry and entry.name or "", enabled = enabled })
      d:modify({ id = "rename", enabled = enabled })
      d:modify({ id = "remove", enabled = enabled })
      d:repaint()
    end

    browser = FontBrowser.new({
      library = library,
      libraryEmptyState = true,
      libraryError = function()
        return library.error ~= nil
      end,
      onSelect = syncSelection,
    })

    local function refresh()
      local entries = {}
      for _, entry in ipairs(library:catalog()) do
        if entry.kind == "user" then
          entries[#entries + 1] = entry
        end
      end
      browser:clearCache()
      browser:setEntries(entries, browser:selected())
      syncSelection()
      local count, bytes = library:usage()
      d:modify({
        id = "usage",
        text = string.format("%d / 64 items · %.2f / 32 MiB", count, bytes / 1024 / 1024),
      })
    end

    local view = { dialog = d, refresh = refresh }
    self.libraryViews[#self.libraryViews + 1] = view
    if deps.onDialogClose then
      deps.onDialogClose(d, function()
        browser:clearCache()
        for i = #self.libraryViews, 1, -1 do
          if self.libraryViews[i] == view then
            table.remove(self.libraryViews, i)
            break
          end
        end
      end)
    end

    d:button({
      id = "manageImportFont",
      text = "+ Font..",
      onclick = deps.guard(function()
        openImportFontDialog()
      end),
    })
      :samerow()
      :button({
        id = "manageImportTileset",
        text = "+ Tileset..",
        onclick = deps.guard(function()
          openImportTilesetDialog()
        end),
      })
      :newrow()
    d:combobox({
      id = "userFilter",
      options = { "All", "Fonts", "Tilesets" },
      option = "All",
      hexpand = false,
      onchange = function()
        browser:setFilter(FILTER_MAP[d.data.userFilter] or "all")
        syncSelection()
      end,
    })
      :samerow()
      :entry({
        id = "userSearch",
        text = "",
        placeholder = "Search fonts & tilesets",
        hexpand = true,
        onchange = function()
          browser:setSearch(d.data.userSearch)
          syncSelection()
        end,
      })
      :newrow()
      :canvas({
        id = "userBrowser",
        width = FontBrowser.WIDTH,
        height = FontBrowser.HEIGHT + 18,
        hexpand = true,
        vexpand = true,
        onpaint = deps.guard(function(ev)
          browser:paint(ev.context)
        end),
        onmousedown = function(ev)
          if browser:handleMouseDown(ev) then
            d:repaint()
          end
        end,
        onmousemove = function(ev)
          if browser:handleMouseMove(ev) then
            d:repaint()
          end
        end,
        onmouseup = function(ev)
          if browser:handleMouseUp(ev) then
            d:repaint()
          end
        end,
        onwheel = function(ev)
          if browser:handleWheel(ev) then
            d:repaint()
          end
        end,
        onkeydown = function(ev)
          if browser:handleKeyDown(ev) then
            d:repaint()
          end
        end,
      })
      :newrow()
    Controls.addAlignedLabel(d, "manageNameLabel", "Display name")
      :samerow()
      :entry({ id = "name", text = "" })
      :samerow()
      :button({
        id = "rename",
        text = "Rename",
        onclick = deps.guard(function()
          local entry = browser:selected()
          if not entry then
            return
          end
          library:rename(entry.id, d.data.name)
          refreshLibraries()
        end),
      })
      :newrow()
      :label({ id = "usage", text = "" })
      :samerow()
      :button({
        id = "remove",
        text = "Remove..",
        onclick = deps.guard(function()
          local entry = browser:selected()
          if not entry then
            return
          end
          if
            app.alert({
              title = "Remove User Item",
              text = {
                "Remove this item from the local Library?",
                "Existing artwork and source files are preserved.",
              },
              buttons = { "Remove", "Cancel" },
            }) == 1
          then
            library:remove(entry.id)
            refreshLibraries()
          end
        end),
      })
    if library.error then
      d:newrow()
      WarningIcon.add(d, "userLibraryErrorIcon", nil)
        :samerow()
        :label({
          id = "userLibraryError",
          text = "The saved Library is unreadable. Its original data has been preserved.",
        })
        :newrow()
        :button({
          id = "resetUserLibrary",
          text = "Reset User Library",
          onclick = deps.guard(function()
            if
              app.alert({
                title = "Reset User Library",
                text = "Discard the unreadable saved font library?",
                buttons = { "Reset", "Cancel" },
              }) == 1
            then
              library:reset()
              d:close()
              refreshLibraries()
              manageUserFonts()
            end
          end),
        })
    end
    refresh()
    d:show({ wait = false, autoscrollbars = true })
    d:repaint()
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
    if deps.focusDialog and deps.focusDialog("importFontFile") then
      return
    end
    local d = deps.dialog("Import Font", {
      singleton = "importFontFile",
      resizeable = true,
    })
    local candidate
    local fontPreview = FontImportPreview.new()

    if deps.onDialogClose then
      deps.onDialogClose(d, function()
        fontPreview:clearCache()
      end)
    end

    ---Sync live preview metrics and glyph rasterization with the selected font size.
    local function syncPreview()
      fontPreview:setOptions({
        pixelSize = tonumber(d.data.size) or 8,
      })
      d:repaint()
    end

    ---Inspect the selected font file and load it into the live glyph grid preview.
    ---@return table inspected Inspected SFNT candidate.
    local function inspectUpload()
      local path = d.data.path
      if not candidate or candidate.path ~= path then
        candidate = nil
        fontPreview:setCandidate(nil)
      end
      U.check(
        type(path) == "string"
          and path ~= ""
          and (path:lower():match("%.ttf$") ~= nil or path:lower():match("%.otf$") ~= nil),
        "Choose a .ttf or .otf font file"
      )
      if not candidate or candidate.path ~= path then
        candidate = Loader.inspect(path)
        d:modify({ id = "displayName", text = candidate.name })
        fontPreview:setCandidate(candidate)
        syncPreview()
      end
      return candidate
    end

    local saveUpload = deps.guard(function()
      U.check(not library.error, "Saved Library unavailable")
      local uploaded = inspectUpload()
      local data = d.data
      local name = U.check(
        FontNames.clean(data.displayName),
        "Enter a display name of 1–128 characters without control characters"
      )
      local staged = library:stage(uploaded, name)
      library:commit(staged)
      if staged.duplicate then
        app.alert({
          text = {
            "This font is already in your Library.",
            "Its existing name will be used.",
          },
        })
      end
      refreshLibraries({ id = staged.id, kind = "user" })
      d:close()
    end)

    -- Zone 1: Source font file
    d:label({ text = "Font file", hexpand = false })
      :samerow()
      :file({
        id = "path",
        title = "Choose a TrueType/OpenType font",
        open = true,
        filetypes = { "ttf", "otf" },
        onchange = deps.guard(inspectUpload),
      })
      :newrow()

    -- Zone 2: Full-Width Canvas-First Loupe Deck
    ImportPreviewDeck.attachCanvas(d, "uploadSpecimen", fontPreview, {
      width = FontImportPreview.CANVAS_WIDTH,
      height = FontImportPreview.CANVAS_HEIGHT,
      vexpand = true,
    })

    -- Zone 3: Font size preview control
    d:separator({})
    Controls.addAlignedLabel(d, "sizeLabel", "Font size"):samerow()
    deps.controls:addFontSizeInput(d, "8", {
      compact = true,
      noLabel = true,
      onchange = syncPreview,
    })
    d:newrow()

    -- Zone 4: Library identity & save action
    d:separator({})
    Controls.addAlignedLabel(d, "displayNameLabel", "Display name")
      :samerow()
      :entry({ id = "displayName", text = "" })
      :newrow()
      :button({
        id = "cancelUpload",
        text = "Cancel",
        onclick = function()
          d:close()
        end,
      })
      :samerow()
      :button({
        id = "saveFontToLibrary",
        text = "Save to Library",
        enabled = not library.error,
        focus = true,
        onclick = saveUpload,
      })
    d:show({ wait = false })
    d:repaint()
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
    local frameNumber = canReplace and frameNumber(app.frame) or nil
    local activeCelProfileId, activeCelOverride
    local selectedFrames = {}
    if canReplace then
      if Model.celProfileId then
        activeCelProfileId, activeCelOverride = Model.celProfileId(sprite, layer, frameNumber)
      else
        activeCelProfileId = Model.meta(layer).fontProfileId
        activeCelOverride = false
      end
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
        and activeLibrary.frameNumber == frameNumber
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
    local state = {
      target = target,
      layer = layer,
      g = g,
      canReplace = canReplace,
      context = context,
      currentProfile = currentProfile,
      frameNumber = frameNumber,
      activeCelProfileId = activeCelProfileId,
      activeCelOverride = activeCelOverride,
      selectedFrames = selectedFrames,
    }

    local browser
    local syncedLabel
    local dialogShown = false
    local controlVisible = {}
    local controlEnabled = {}

    ---Apply visibility/enabled updates only when state actually changes so Aseprite does not reset dialog bounds.
    ---@param id string Widget ID.
    ---@param visible? boolean Desired visibility.
    ---@param enabled? boolean Desired enabled state.
    ---@param extra? table Optional additional modify properties (e.g. `option`).
    ---@return boolean layoutChanged True when `visible` changed.
    local function modifyIfChanged(id, visible, enabled, extra)
      local patch = {}
      local changed = false
      local layoutChanged = false
      if visible ~= nil and controlVisible[id] ~= visible then
        controlVisible[id] = visible
        patch.visible = visible
        changed = true
        layoutChanged = true
      end
      if enabled ~= nil and controlEnabled[id] ~= enabled then
        controlEnabled[id] = enabled
        patch.enabled = enabled
        changed = true
      end
      if extra then
        for k, v in pairs(extra) do
          patch[k] = v
          changed = true
        end
      end
      if changed then
        patch.id = id
        d:modify(patch)
      end
      return layoutChanged
    end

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
    d:newrow():canvas({
      id = "fontBrowser",
      width = FontBrowser.WIDTH,
      height = FontBrowser.HEIGHT,
      hexpand = true,
      vexpand = true,
      onpaint = deps.guard(function(ev)
        browser:paint(ev.context)
      end),
      onmousedown = function(ev)
        if browser:handleMouseDown(ev) then
          d:repaint()
        end
      end,
      onmousemove = function(ev)
        if browser:handleMouseMove(ev) then
          d:repaint()
        end
      end,
      onmouseup = function(ev)
        if browser:handleMouseUp(ev) then
          d:repaint()
        end
      end,
      onwheel = function(ev)
        if browser:handleWheel(ev) then
          d:repaint()
        end
      end,
      onkeydown = function(ev)
        if browser:handleKeyDown(ev) then
          d:repaint()
        end
      end,
    })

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
    WarningIcon.add(d, "libraryErrorIcon", nil, library.error ~= nil):samerow():label({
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
      frameNumber = frameNumber,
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
