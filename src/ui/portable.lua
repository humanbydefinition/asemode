local U = require("src.core.util")
local Codec = require("src.portable.codec")
local FileFormat = require("src.portable.file_format")
local Identity = require("src.fonts.identity")
local PortableImport = require("src.document.portable_import")
local PortableExport = require("src.document.portable_export")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Task = require("src.core.task")
local Controls = require("src.ui.controls")
local ImportCellSize = require("src.ui.import_cell_size")
local ImportLayerList = require("src.ui.import_layer_list")
local ImportTaskDeck = require("src.ui.import_task_deck")
local ImportWarningList = require("src.ui.import_warning_list")
local ImportClippedFonts = require("src.ui.import_clipped_fonts")
local Theme = require("src.ui.theme")
local WarningIcon = require("src.ui.warning_icon")
local M = {}

---Wrap text into lines of at most `maxChars` characters without splitting words unless a word is longer than a line.
---@param text string Source text.
---@param maxChars integer Maximum characters per line.
---@return string[] lines Wrapped lines.
local function wrapText(text, maxChars)
  maxChars = math.max(1, maxChars or 46)
  local lines, current = {}, ""
  local function flush()
    if current ~= "" then
      lines[#lines + 1] = current
      current = ""
    end
  end
  local function pushWord(word)
    local chars = U.characters(word)
    while #chars > maxChars do
      flush()
      lines[#lines + 1] = table.concat(chars, "", 1, maxChars)
      local rest = {}
      for index = maxChars + 1, #chars do
        rest[#rest + 1] = chars[index]
      end
      chars = rest
    end
    local chunk = table.concat(chars)
    if current == "" then
      current = chunk
    elseif #U.characters(current) + 1 + #chars <= maxChars then
      current = current .. " " .. chunk
    else
      lines[#lines + 1] = current
      current = chunk
    end
  end
  for word in tostring(text or ""):gmatch("%S+") do
    pushWord(word)
  end
  flush()
  return lines
end

---Append word-wrapped message labels to a dialog to prevent wide text overflows.
---@param dialog Dialog Destination dialog.
---@param message string Message string to format.
---@param maxChars? integer Maximum characters per line.
local function labels(dialog, message, maxChars)
  -- Native labels do not wrap. Keep the review readable on small displays.
  for _, line in ipairs(wrapText(message, maxChars)) do
    dialog:label({ text = line }):newrow()
  end
end

-- Keep layer and source names readable in native dialog labels.
local DISPLAY_NAME_MAX_CHARS = 32

---Sanitize text for display in native dialog labels and truncate if needed.
---@param text string Raw string.
---@param maxChars integer Maximum character length.
---@return string? sanitized Cleaned and clamped string, or nil if invalid UTF-8.
local function sanitizeLabel(text, maxChars)
  local clean = text:gsub("[%z\1-\31]", "?")
  if not utf8.len(clean) then
    return nil
  end
  local chars = U.characters(clean)
  if #chars <= maxChars then
    return clean
  end
  local cut = maxChars
  if chars[cut] ~= " " and chars[cut + 1] ~= " " then
    for index = cut - 1, 2, -1 do
      if chars[index] == " " then
        cut = index - 1
        break
      end
    end
  end
  while cut > 0 and chars[cut] == " " do
    cut = cut - 1
  end
  return table.concat(chars, "", 1, cut) .. "..."
end

local warningSpacerCount = 0

---Render a warning icon followed by word-wrapped native labels.
---@param dialog Dialog Destination dialog.
---@param message string Warning message text.
local function warningLabel(dialog, message)
  for index, line in ipairs(wrapText(message, 44)) do
    if index == 1 then
      WarningIcon.add(dialog):samerow():label({ text = line }):newrow()
    else
      -- An icon-width spacer keeps wrapped lines aligned after the icon.
      warningSpacerCount = warningSpacerCount + 1
      Controls.addAlignedLabel(dialog, "reviewWarningIndent" .. warningSpacerCount, "", 12)
      dialog:samerow():label({ text = line }):newrow()
    end
  end
end

---Create the portable import and export UI workflow.
---@param deps table Dialog, task, library, and drawing dependencies.
---@return table workflow Portable document workflow.
function M.new(deps)
  local self = { tasks = deps.tasks, library = deps.library, drawing = deps.drawing }
  ---Run a background task for portable import/export with progress reporting.
  ---@param title string Task display title.
  ---@param run fun(checkpoint: fun(msg: string, frac: number)): any Task execution callback.
  ---@param complete fun(result: any) Completion callback.
  ---@param onCancel? fun() Cancellation callback.
  ---@param onError? fun(err: any) Error handler callback.
  ---@param cleanup? fun() Final cleanup callback.
  ---@param showProgress? boolean Whether to show the task's progress dialog.
  ---@return (fun())? cancel Cancellation trigger closure, or nil if UI unavailable.
  local function runPortableTask(title, run, complete, onCancel, onError, cleanup, showProgress)
    self.drawing:flush()
    self.drawing:flushDeferred(app.sprite)
    local handle = self.tasks:start(Task.new(run), {
      title = title,
      showProgress = showProgress,
      blocksDrawing = true,
      complete = complete,
      cancel = onCancel,
      error = onError,
      cleanup = cleanup,
    })
    if not app.isUIAvailable then
      return nil
    end
    return function()
      handle:cancel()
    end
  end

  ---Commit a reviewed import and update the drawing panel for its destination.
  local function commitPortableImport(plan, d)
    local drawing = self.drawing:snapshot()
    ---Execute the prepared import plan within an optional suppression context.
    ---@return table result Committed import result.
    local function commit()
      return PortableImport.commitImport(plan, {
        allowClipping = true,
        stamps = {
          foregroundRGBA = drawing.fg,
          backgroundRGBA = drawing.bg,
        },
      })
    end
    local result = plan.target.mode == "new" and self.drawing:withSuppression(commit) or commit()
    if #result.layers == 0 then
      d:close()
      return
    end
    local profileId = Model.celProfileId(result.sprite, app.layer, app.frame)
    local index = Profile.index(result.sprite, profileId)
    local primary, secondary = Profile.defaultStamps(index)
    if plan.target.mode ~= "new" then
      secondary = primary
    end
    if plan.target.mode ~= "new" then
      self.drawing:setImportedStamps(primary, secondary, {
        destination = "existing",
        paintCount = #index.paint,
      })
    end
    d:close()
    deps.positionPanel()
    deps.openPanel()
    if plan.target.mode == "new" then
      self.drawing:setColors(nil, drawing.fg, drawing.bg)
      self.drawing:setImportedStamps(primary, secondary, { destination = "new" })
      self.drawing:prepareBoth()
    end
  end

  ---Build a friendly import problem from a structured decode error.
  ---@param err table Structured error `{ code, path, message }`.
  ---@return table problem Display problem `{ headline, body, code, path }`.
  local function problemFromError(err)
    err = err or {}
    local message = tostring(err.message or "The import could not be completed.")
    local headline, body
    if err.code == "UNSUPPORTED_FORMAT" and message:find("Create project", 1, true) then
      headline = "This is a Create project."
      body = "Open it in Create and export it as a Textmode Document, then try again."
    elseif err.code == "UNSUPPORTED_FORMAT" then
      headline = "This file is not a Textmode Document."
      body = "Choose a .textmode or .textmode.json export, then try again."
    elseif err.code == "UNSUPPORTED_VERSION" then
      headline = "This document version is not supported."
      body = message
    elseif err.code == "INVALID_JSON" then
      headline = "This file is not valid JSON."
      body = message
    else
      local first, rest = message:match("^([^.]*%.%s*)(.*)$")
      if first and rest and rest:gsub("^%s+", "") ~= "" then
        headline = first:gsub("%s+$", "")
        body = rest:gsub("^%s+", "")
      else
        headline = message
        body = "Choose another Textmode Document file, then try again."
      end
    end
    return { headline = headline, body = body, code = err.code, path = err.path }
  end

  ---Display an import error with a friendly headline, guidance, and a muted diagnostic footnote.
  ---@param problem table Display problem `{ headline, body?, code?, path? }`.
  local function portableImportProblem(problem)
    local d = deps.dialog("Import needs changes")
    local headlineLines = wrapText(problem.headline or "The import could not be completed.", 42)
    for index, line in ipairs(headlineLines) do
      if index == 1 then
        WarningIcon.add(d, "importProblemIcon"):samerow():label({ text = line }):newrow()
      else
        d:label({ text = line }):newrow()
      end
    end
    if problem.body and problem.body ~= "" then
      labels(d, problem.body, 46)
    end
    local diagnostic = problem.code and problem.path and (problem.code .. " · " .. problem.path)
      or problem.code
      or problem.path
    if diagnostic then
      d:canvas({
        id = "importProblemDiagnostic",
        width = 210,
        height = 16,
        hexpand = false,
        vexpand = false,
        autoscaling = true,
        onpaint = function(ev)
          local gc = ev.context
          local colors = gc.theme.color
          gc.color = colors.window_face
          gc:fillRect(Rectangle(0, 0, gc.width, gc.height))
          gc.color = Theme.blendColor(colors.window_face, colors.text, 0.34)
          for x = 0, gc.width - 2, 4 do
            gc:fillRect(Rectangle(x, 1, 2, 1))
          end
          gc.color = Theme.blendColor(colors.window_face, colors.text, 0.58)
          local text = Theme.fitText(gc, diagnostic, gc.width)
          local textH = gc:measureText("Ag").height or 8
          gc:fillText(text, 0, 1 + math.max(0, (gc.height - 1 - textH + 1) // 2))
        end,
      }):newrow()
    end
    d:button({
      text = "Back to options",
      focus = true,
      onclick = function()
        d:close()
      end,
    }):show({ wait = false, autoscrollbars = true })
  end

  ---Show the configuration dialog for selecting import target and font mappings.
  ---@param document table Decoded portable document.
  ---@param warnings table[] Document warning entries.
  ---@param invalidFonts? table<integer, boolean> Map of invalid font indices.
  ---@param fileName string Display name of the selected document.
  ---@param resolvedCatalog? table[] Pre-resolved font catalog.
  local function portableImportOptions(document, warnings, invalidFonts, fileName, resolvedCatalog)
    if not resolvedCatalog then
      runPortableTask("Match document fonts", function(checkpoint)
        local catalog = {}
        for _, entry in ipairs(self.library:catalog()) do
          if entry.available ~= false then
            catalog[#catalog + 1] = entry
          end
        end
        local total = math.max(1, #catalog)
        for index, font in ipairs(catalog) do
          local base = (index - 1) / total
          local nextFrac = index / total
          checkpoint("Matching " .. font.name .. "...", (base + nextFrac) * 0.5)
          local ok, reference, refKind = pcall(function()
            return self.library:portableReference(font, function(msg, subFrac)
              checkpoint(msg, base + (subFrac or 0.5) / total)
            end)
          end)
          if ok and reference then
            if refKind == "tileset" then
              font.portableTileset = reference
            else
              font.portableFont = reference
            end
          end
          checkpoint("Matching " .. font.name .. "...", nextFrac)
        end
        return catalog
      end, function(catalog)
        portableImportOptions(document, warnings, invalidFonts, fileName, catalog)
      end)
      return
    end
    local pending, closed, timer, revealed
    local readyPlan, version, needsConsent = nil, 0, false
    local clippedRecords, currentKeysByJob, clippedFontsPanel = {}, nil, nil
    local d = deps.dialog("Import Textmode Layers", {
      singleton = "importLayers",
      autofit = 0,
      onclose = function()
        closed = true
        version = version + 1
        if timer then
          timer:stop()
        end
        if pending then
          pending()
        end
        if clippedFontsPanel then
          local panel = clippedFontsPanel
          clippedFontsPanel = nil
          panel:close()
        end
      end,
    })
    local controlsReady, updateAction, refreshReview, syncVisibility
    local syncing = false
    local editedSize, failedSize = false, nil
    local fitFonts, fitCandidates, mayChangeCellSize = {}, {}, false
    local activeTab = "import"
    local chooseSizeVisible, blankGridVisible, sizeNoteText = false, false, nil
    local hasTarget = true
    local hasClipping, hasFitted, hasRecoverSize = false, false, false
    local currentBlocker = nil
    local currentNoticeCount = 0
    local currentHasError = false
    local controlVisible, controlEnabled = {}, {}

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

    local function reveal()
      if not revealed and not closed then
        revealed = true
        d:show({ wait = false })
        d:repaint()
      end
    end

    local catalog, labelsByFont, fontsByLabel = resolvedCatalog, {}, {}
    for _, font in ipairs(catalog) do
      labelsByFont[#labelsByFont + 1] = font.label
      fontsByLabel[font.label] = font
    end
    local layers, sourceLabels, layerNames = {}, {}, {}
    local maxCols, maxRows, mixedGrid = 1, 1, false
    for frameIndex, frame in ipairs(document.frames) do
      for layerIndex, layer in ipairs(frame.layers) do
        local grid = layer.grid
        if #layers > 0 then
          mixedGrid = mixedGrid
            or grid.cols ~= layers[1].grid.cols
            or grid.rows ~= layers[1].grid.rows
        end
        maxCols, maxRows = math.max(maxCols, grid.cols), math.max(maxRows, grid.rows)
        layers[#layers + 1] = layer
        layerNames[layer.id] = true
        sourceLabels[#sourceLabels + 1] = "Frame " .. frameIndex .. ", layer " .. layerIndex
      end
    end
    local matches = {}
    for i, layer in ipairs(layers) do
      if layer.font then
        for _, font in ipairs(catalog) do
          if font.portableFont and font.portableFont.id == layer.font.id then
            matches[i] = font.label
            break
          end
        end
      elseif layer.tileset then
        for _, font in ipairs(catalog) do
          if font.portableTileset and font.portableTileset.id == layer.tileset.id then
            matches[i] = font.label
            break
          end
        end
        if not matches[i] then
          local alias = Identity.tilesetFontAlias(layer.tileset.id, layer.tileset.colorMode)
          if alias then
            for _, font in ipairs(catalog) do
              if font.portableFont and font.portableFont.id == alias.sfntId then
                matches[i] = font.label
                break
              end
            end
          end
        end
      end
    end
    invalidFonts = invalidFonts or {}
    local layerState = {}
    for i = 1, #layers do
      layerState[i] = {
        selected = true,
        font = invalidFonts[i] and "Choose a font" or matches[i] or "Use default font",
      }
    end
    local overrides, recoveryOverrides = { "Use default font" }, { "Choose a font" }
    for _, label in ipairs(labelsByFont) do
      overrides[#overrides + 1] = label
      recoveryOverrides[#recoveryOverrides + 1] = label
    end

    local setHeader, tabs, setCellSize, preflightCard, layerList, setWarningRows

    local function countSelected()
      local included = 0
      for _, state in ipairs(layerState) do
        if state.selected then
          included = included + 1
        end
      end
      return included
    end

    local function updateTabBadges()
      if not tabs then
        return
      end
      local included = countSelected()
      local layersBadge, layersTone
      if #layers == 0 then
        layersBadge, layersTone = "0", "muted"
      elseif currentBlocker ~= nil then
        layersBadge, layersTone = "Fix", "accent"
      elseif included < #layers then
        layersBadge, layersTone = string.format("%d/%d", included, #layers), "warn"
      else
        layersBadge, layersTone = tostring(#layers), "muted"
      end

      local noticesBadge, noticesTone
      if currentHasError then
        noticesBadge, noticesTone = "!", "accent"
      elseif currentNoticeCount > 0 then
        noticesBadge = tostring(currentNoticeCount)
        noticesTone = hasClipping and "accent" or "warn"
      else
        noticesBadge, noticesTone = "0", "muted"
      end

      tabs:setTabs({
        layers = { enabled = #layers > 0, badge = layersBadge, tone = layersTone },
        notices = { enabled = true, badge = noticesBadge, tone = noticesTone },
      })
    end

    local function ensureBoundsFit(prevBounds)
      if not revealed or closed then
        return
      end
      local bounds = prevBounds or d.bounds
      local hint = d.sizeHint
      if not bounds or not hint then
        return
      end
      local width = math.max(bounds.width, hint.width)
      local height = math.max(bounds.height, hint.height)
      if width ~= bounds.width or height ~= bounds.height then
        d.bounds = Rectangle(bounds.x, bounds.y, width, height)
      end
    end

    syncVisibility = function()
      local prevBounds = revealed and d.bounds or nil
      local onImport = activeTab == "import"
      local onLayers = activeTab == "layers" and #layers > 0
      local onNotices = activeTab == "notices"

      local showCellRO = onImport and not chooseSizeVisible and hasTarget
      local showCellEdit = onImport and chooseSizeVisible
      local showBlank = #layers == 0 and onImport and blankGridVisible
      local showRemediationTab = onImport or onNotices
      local showPreview = showRemediationTab and hasClipping
      local showFit = showRemediationTab and next(fitCandidates) ~= nil
      local showResetFit = showRemediationTab and hasFitted
      local showRecover = showRemediationTab and hasRecoverSize

      local function applyImportControls()
        modifyIfChanged("destinationLabel", onImport)
        modifyIfChanged("destination", onImport)
        modifyIfChanged("fontLabel", onImport)
        modifyIfChanged("font", onImport)
        modifyIfChanged("cellSizeLabel", showCellRO)
        modifyIfChanged("cellSize", showCellRO)
        modifyIfChanged("cellSizeEditLabel", showCellEdit)
        modifyIfChanged("cellWTag", showCellEdit)
        modifyIfChanged("cellHTag", showCellEdit)
        for _, id in ipairs({
          "width",
          "widthIncrease",
          "widthDecrease",
          "height",
          "heightIncrease",
          "heightDecrease",
        }) do
          modifyIfChanged(id, showCellEdit)
        end
        modifyIfChanged("cellSizeNote", onImport and sizeNoteText ~= nil, nil, {
          text = sizeNoteText or "",
        })
        if #layers == 0 then
          modifyIfChanged("blankGridLabel", showBlank)
          modifyIfChanged("blankColsTag", showBlank)
          modifyIfChanged("blankRowsTag", showBlank)
          for _, id in ipairs({
            "blankCols",
            "blankColsIncrease",
            "blankColsDecrease",
            "blankRows",
            "blankRowsIncrease",
            "blankRowsDecrease",
          }) do
            modifyIfChanged(id, showBlank)
          end
        end
        modifyIfChanged("importPreflight", onImport)
      end

      -- Hide inactive tabs first so two tab bodies are never visible simultaneously.
      if not onImport then
        applyImportControls()
      end
      if layerList and not onLayers then
        layerList:setVisible(false)
      end
      if not onNotices then
        modifyIfChanged("warningList", false)
      end

      -- Then show the active tab body.
      if onImport then
        applyImportControls()
      end
      if layerList and onLayers then
        layerList:setVisible(true)
      end
      if onNotices then
        modifyIfChanged("warningList", true)
      end

      -- Shared horizontal remediation bar (shown on Import and Notices tabs when active)
      modifyIfChanged("previewClipping", showPreview)
      modifyIfChanged("fitToCells", showFit)
      modifyIfChanged("resetFontFit", showResetFit)
      modifyIfChanged("recoverCellSize", showRecover)

      ensureBoundsFit(prevBounds)
      d:repaint()
    end

    local function resetPortableFit()
      fitFonts = {}
      refreshReview()
    end

    local function fitAllPortableCandidates()
      if next(fitCandidates) then
        local selectedFits = U.copy(fitFonts)
        for key in pairs(fitCandidates) do
          selectedFits[key] = true
        end
        fitFonts = selectedFits
      end
      refreshReview()
    end

    local function togglePortableFit(key)
      if not key then
        return
      end
      local selectedFits = U.copy(fitFonts)
      selectedFits[key] = not selectedFits[key] or nil
      fitFonts = selectedFits
      refreshReview()
    end

    local function setTab(nextTab)
      if nextTab == "layers" and #layers == 0 then
        return
      end
      if activeTab == nextTab then
        return
      end
      activeTab = nextTab
      if tabs then
        tabs:setActive(nextTab)
      end
      syncVisibility()
    end

    local function validateChoices()
      if not controlsReady or closed or syncing then
        return false
      end
      local data, selected, valid, missingFont = d.data, {}, true, nil
      for i = 1, #layers do
        if layerState[i].selected then
          selected[#selected + 1] = i
          local chosen = layerState[i].font
          local label = chosen == "Use default font" and data.font or chosen
          if not fontsByLabel[label] or (invalidFonts[i] and chosen == "Use default font") then
            valid, missingFont = false, missingFont or i
          end
        end
      end
      if #selected == 0 and #layers > 0 then
        valid = false
      end
      local target
      if data.destination == "New sprite" then
        target = { mode = "new" }
      elseif data.destination == "Add layers to active sprite" and app.sprite then
        local ok, result = pcall(PortableImport.captureTarget, app.sprite, app.layer, app.frame)
        if ok then
          target = result
        else
          valid = false
        end
      else
        valid = false
      end
      local blank = #layers == 0
      local blankCols, blankRows = data.blankCols, data.blankRows
      local function integer(value, maximum)
        return type(value) == "number"
          and value >= 1
          and value <= maximum
          and value == math.floor(value)
      end
      if blank and (not integer(blankCols, 1024) or not integer(blankRows, 1024)) then
        valid = false
        blankCols, blankRows = 1, 1
      end
      local geometry = target and target.geometry
      local size = ImportCellSize.resolve(layers, selected, geometry, blankCols, blankRows)
      mayChangeCellSize = target ~= nil and not geometry
      local choosingSmaller = mayChangeCellSize and failedSize ~= nil
      local chooseSize = size.needsChoice or choosingSmaller
      chooseSizeVisible = chooseSize
      hasTarget = target ~= nil
      blankGridVisible = blank and not geometry

      syncing = true
      if chooseSize then
        if not editedSize then
          d:modify({ id = "width", text = tostring(size.width) })
          d:modify({ id = "height", text = tostring(size.height) })
        end
        size.width, size.height = d.data.width, d.data.height
      end
      syncing = false

      local sizeValid = integer(size.width, size.maxWidth) and integer(size.height, size.maxHeight)
      local unchangedSize = choosingSmaller
        and size.width == failedSize.width
        and size.height == failedSize.height
      local sizeNote
      if unchangedSize then
        sizeNote = "Choose smaller cells to prepare this import."
      elseif chooseSize and not sizeValid then
        sizeNote = string.format("Use up to %d × %d px per cell.", size.maxWidth, size.maxHeight)
      elseif size.mixed and chooseSize then
        sizeNote = "Mixed source cell sizes. Choose one size."
      elseif chooseSize then
        sizeNote = "Choose a cell size within Asemode's limits."
      elseif geometry and not sizeValid then
        sizeNote = "Destination cells are too large for this artwork."
      end
      sizeNoteText = sizeNote

      local sourceTag = size.source == "destination" and "from destination"
        or (size.source == "blank" and "for blank document" or "from document")
      if not chooseSize and target ~= nil then
        setCellSize(string.format("%d × %d px", size.width, size.height), sourceTag)
      else
        setCellSize("", "")
      end
      syncVisibility()
      return valid and sizeValid and not unchangedSize, missingFont, target, size
    end

    local function refreshPrepare()
      if controlsReady and not closed and not syncing then
        refreshReview()
      end
    end

    local layerCount = 0
    for _ in pairs(layerNames) do
      layerCount = layerCount + 1
    end

    -- Persistent top document header + 3-tab Task Deck strip
    setHeader = ImportTaskDeck.addHeader(d)
    setHeader(
      sanitizeLabel(fileName, 48) or "Textmode document",
      string.format(
        "%d %s · %d %s · %s%d×%d cells",
        #document.frames,
        #document.frames == 1 and "frame" or "frames",
        layerCount,
        layerCount == 1 and "layer" or "layers",
        mixedGrid and "up to " or "",
        maxCols,
        maxRows
      )
    )
    tabs = ImportTaskDeck.addTabs(d, {
      onSelect = function(nextTab)
        activeTab = nextTab
        syncVisibility()
      end,
    })

    -- Tab 1: Import configuration (aligned without opening Aseprite's global label gutter)
    local LABEL_WIDTH = 66
    Controls.addAlignedLabel(d, "destinationLabel", "Destination", LABEL_WIDTH)
    d:samerow()
      :combobox({
        id = "destination",
        options = { "New sprite", "Add layers to active sprite" },
        option = "New sprite",
        hexpand = true,
        onchange = refreshPrepare,
      })
      :newrow()

    Controls.addAlignedLabel(d, "fontLabel", "Default font", LABEL_WIDTH)
    d:samerow()
      :combobox({
        id = "font",
        options = labelsByFont,
        option = "ATASCII",
        hexpand = true,
        onchange = refreshPrepare,
      })
      :newrow()

    Controls.addAlignedLabel(d, "cellSizeLabel", "Cell size", LABEL_WIDTH)
    d:samerow()
    setCellSize = ImportTaskDeck.addCellSizeDisplay(d)

    local function changeCellSize()
      if not syncing then
        editedSize = true
        refreshPrepare()
      end
    end
    Controls.addAlignedLabel(d, "cellSizeEditLabel", "Cell size", LABEL_WIDTH, false)
    d:samerow()
    Controls.addAlignedLabel(d, "cellWTag", "W", 12, false)
    d:samerow()
    deps.controls:addNumericInput(d, "width", "Cell width", "8", {
      min = 1,
      max = 512,
      step = 1,
      noLabel = true,
      compact = true,
      onchange = changeCellSize,
    })
    d:samerow()
    Controls.addAlignedLabel(d, "cellHTag", "H", 12, false)
    d:samerow()
    deps.controls
      :addNumericInput(d, "height", "Cell height", "8", {
        min = 1,
        max = 512,
        step = 1,
        noLabel = true,
        compact = true,
        onchange = changeCellSize,
      })
      :newrow()

    d:label({ id = "cellSizeNote", text = "", visible = false }):newrow()

    if #layers == 0 then
      Controls.addAlignedLabel(d, "blankGridLabel", "Canvas grid", LABEL_WIDTH, false)
      d:samerow()
      Controls.addAlignedLabel(d, "blankColsTag", "Cols", 24, false)
      d:samerow()
      deps.controls:addNumericInput(d, "blankCols", "Canvas columns", "1", {
        min = 1,
        max = 1024,
        step = 1,
        noLabel = true,
        compact = true,
        onchange = refreshPrepare,
      })
      d:samerow()
      Controls.addAlignedLabel(d, "blankRowsTag", "Rows", 26, false)
      d:samerow()
      deps.controls
        :addNumericInput(d, "blankRows", "Canvas rows", "1", {
          min = 1,
          max = 1024,
          step = 1,
          noLabel = true,
          compact = true,
          onchange = refreshPrepare,
        })
        :newrow()
    end

    preflightCard = ImportTaskDeck.addPreflightCard(d, {
      onAction = function(targetTab)
        if targetTab == "layers" and currentBlocker and layerList then
          layerList:selectIndex(currentBlocker)
        end
        setTab(targetTab)
      end,
    })

    ---Resolve sanitized layer label and source font/tileset description for a layer index.
    ---@param index integer Layer index.
    ---@return string name Clean layer display name.
    local function layerLabel(index)
      local layer = layers[index]
      local clean = sanitizeLabel(PortableImport.rawLayerLabel(layer), DISPLAY_NAME_MAX_CHARS)
      return clean or "Unsupported source ID"
    end

    ---Resolve sanitized layer name and font description for a layer index.
    ---@param index integer Layer index.
    ---@return string name Formatted layer name.
    ---@return string? font Formatted font description.
    local function layerDetails(index)
      local layer = layers[index]
      local clean = sanitizeLabel(PortableImport.rawLayerLabel(layer), DISPLAY_NAME_MAX_CHARS)
      local name = clean and ("Layer name: " .. clean)
        or "Layer name: Source ID contains unsupported text"
      local font
      if invalidFonts[index] then
        local chosen = layerState[index].font
        local isTs = type(invalidFonts[index]) == "table" and invalidFonts[index].kind == "tileset"
        if chosen == "Choose a font" then
          font = isTs and "Source tileset ID is invalid. Choose a tileset or font."
            or "Source font ID is invalid. Choose a font."
        else
          font = isTs and "Using a replacement for the invalid tileset."
            or "Using a replacement for the invalid font."
        end
      elseif layer.font then
        local fontName = sanitizeLabel(layer.font.name or "Font", DISPLAY_NAME_MAX_CHARS)
        font = "Source font: " .. fontName .. "-" .. layer.font.id:sub(16, 27)
      elseif layer.tileset then
        local tsName = sanitizeLabel(layer.tileset.name or "Tileset", DISPLAY_NAME_MAX_CHARS)
        local modeTag = layer.tileset.colorMode == "native" and " (Native colors)" or ""
        font = "Source tileset: " .. tsName .. "-" .. layer.tileset.id:sub(19, 30) .. modeTag
      end
      return name, font
    end

    -- Tab 2: Layers workspace
    layerList = ImportLayerList.create({
      dialog = d,
      frames = document.frames,
      invalidFonts = invalidFonts,
      layerState = layerState,
      overrides = overrides,
      recoveryOverrides = recoveryOverrides,
      layerLabel = layerLabel,
      layerDetails = layerDetails,
      isSyncing = function()
        return syncing
      end,
      setSyncing = function(value)
        syncing = value
      end,
      isReady = function()
        return controlsReady
      end,
      onChange = refreshPrepare,
    })

    -- Tab 3: Notices workspace
    setWarningRows = ImportWarningList.create(d, { visible = false })

    local function openClippedFonts()
      if not readyPlan then
        return
      end
      if deps.focusDialog and deps.focusDialog("clippedFonts") then
        return
      end
      local sources = ImportClippedFonts.buildSources(
        readyPlan,
        currentKeysByJob,
        fitFonts,
        clippedRecords,
        sanitizeLabel
      )
      local geometry = readyPlan.geometry or {}
      local panel
      local panelDialog = deps.dialog("Clipped Fonts", {
        singleton = "clippedFonts",
        autofit = 0,
        onclose = function()
          if clippedFontsPanel == panel then
            clippedFontsPanel = nil
          end
        end,
      })
      panel = ImportClippedFonts.create({
        dialog = panelDialog,
        guard = deps.guard,
        fileName = sanitizeLabel(fileName, 48) or "Textmode document",
        cellWidth = geometry.cellWidth or 8,
        cellHeight = geometry.cellHeight or 8,
        sources = sources,
        onAction = function(action, key)
          if action == "reset" then
            resetPortableFit()
          elseif action == "all" then
            fitAllPortableCandidates()
          elseif action == "toggle" then
            togglePortableFit(key)
          end
        end,
      })
      clippedFontsPanel = panel
      panel:show()
    end

    -- Shared single-row horizontal remediation bar (shown on Import and Notices tabs when needed)
    local resourceLimitSize
    d:button({
      id = "previewClipping",
      text = "Preview clipped...",
      hexpand = true,
      visible = false,
      onclick = openClippedFonts,
    })
      :samerow()
      :button({
        id = "fitToCells",
        text = "Fit to cells",
        hexpand = true,
        visible = false,
        onclick = fitAllPortableCandidates,
      })
      :samerow()
      :button({
        id = "resetFontFit",
        text = "Reset font fitting",
        hexpand = true,
        visible = false,
        onclick = resetPortableFit,
      })
      :samerow()
      :button({
        id = "recoverCellSize",
        text = "Choose smaller cells...",
        hexpand = true,
        visible = false,
        onclick = function()
          failedSize = resourceLimitSize
          setTab("import")
          refreshReview()
        end,
      })
      :newrow()

    -- Single always-visible vertical spacer so the commit footer stays bottom-aligned
    -- across all tabs without triggering Aseprite's multi-vexpand grid overflow bug.
    d:canvas({
      id = "importFooterSpacer",
      width = 1,
      height = 1,
      hexpand = false,
      vexpand = true,
      autoscaling = true,
      visible = true,
      onpaint = function(ev)
        local gc = ev.context
        gc.color = gc.theme.color.window_face
        gc:fillRect(Rectangle(0, 0, gc.width, gc.height))
      end,
    }):newrow()

    -- Persistent Commit Footer (flush full-width)
    d:separator({})
    d:label({ id = "included", text = "", visible = false }):newrow()
    d:check({
      id = "acceptChanges",
      text = "Accept the listed import changes",
      visible = false,
      onclick = function()
        updateAction()
      end,
    }):newrow()
    d:button({
      id = "import",
      text = "Import",
      focus = true,
      enabled = false,
      hexpand = true,
      onclick = deps.guard(function()
        local plan = readyPlan
        if plan and (not needsConsent or d.data.acceptChanges) then
          if pcall(PortableImport.checkTarget, plan.target) then
            commitPortableImport(plan, d)
          else
            refreshReview()
          end
        end
      end),
    })
      :samerow()
      :button({
        id = "cancel",
        text = "Cancel",
        hexpand = true,
        onclick = function()
          d:close()
        end,
      })

    updateAction = function()
      local count = readyPlan and #readyPlan.frames or #document.frames
      local included = countSelected()
      if
        modifyIfChanged("included", included < #layers, nil, {
          text = string.format("%d of %d layer snapshots included", included, #layers),
        })
      then
        ensureBoundsFit()
      end
      modifyIfChanged(
        "import",
        nil,
        readyPlan ~= nil and (not needsConsent or d.data.acceptChanges == true),
        { text = string.format("Import %d %s", count, count == 1 and "frame" or "frames") }
      )
      updateTabBadges()
    end

    local function updateWarnings(plan, keysByJob)
      currentKeysByJob = keysByJob
      local rows, summarySeen, summaryTopics = {}, {}, {}
      local function addNotice(code, message)
        local cat = ImportTaskDeck.classifyNotice(code)
        rows[#rows + 1] = {
          tag = cat.tag,
          accent = cat.accent,
          message = message,
        }
        if not summarySeen[cat.summary] then
          summarySeen[cat.summary] = true
          summaryTopics[#summaryTopics + 1] = cat.summary
        end
      end

      hasClipping, hasFitted, hasRecoverSize = false, false, false
      currentBlocker, currentHasError = nil, false
      fitCandidates = {}
      for _, font in ipairs(plan.fonts) do
        local key = keysByJob[font.job]
        if key and fitFonts[key] then
          hasFitted = true
        elseif
          key
          and font.job.profile.kind == "truetype"
          and font.job.profile.clippedGlyphs > 0
        then
          fitCandidates[key] = true
        end
      end
      for _, warning in ipairs(warnings or {}) do
        addNotice(warning.code, warning.message)
      end
      local missing = plan.missingCharacters
      if missing and missing.cells > 0 then
        for _, entry in ipairs(missing.layers) do
          addNotice(
            "MISSING_GLYPHS_AS_SPACES",
            string.format(
              "Frame %d, layer %d: %d missing %s %s %s.",
              entry.frame,
              entry.layer,
              entry.cells,
              entry.cells == 1 and "glyph" or "glyphs",
              entry.cells == 1 and "becomes" or "become",
              entry.cells == 1 and "a space" or "spaces"
            )
          )
        end
      end
      for _, item in ipairs(plan.diagnostics) do
        if item.code ~= "MISSING_GLYPHS_AS_SPACES" then
          addNotice(item.code, item.message)
          if item.code == "FONT_CLIPPING" then
            hasClipping = true
          end
        end
      end

      currentNoticeCount = #rows
      needsConsent = #rows > 0
      if #rows > 0 then
        local topicList = table.concat(summaryTopics, ", ", 1, math.min(4, #summaryTopics))
        local detail = hasFitted and ("Font fitting active. Remaining: " .. topicList .. ".")
          or ("Review before importing: " .. topicList .. ".")
        preflightCard:setState({
          kind = "warn",
          title = #rows .. (#rows == 1 and " import notice" or " import notices"),
          detail = detail,
          actionLabel = "Inspect notices >",
          actionTab = "notices",
        })
      else
        preflightCard:setState({
          kind = "ready",
          title = "Ready to import",
          detail = #layers == 0 and "Blank managed sprite with chosen grid and default font."
            or "Fonts matched and cell metrics verified.",
          actionLabel = nil,
          actionTab = nil,
        })
      end

      modifyIfChanged("acceptChanges", needsConsent, true, { selected = false })
      modifyIfChanged("previewClipping", nil, true)
      modifyIfChanged("fitToCells", nil, true)
      modifyIfChanged("resetFontFit", nil, true)
      setWarningRows(rows)
      updateAction()
      syncVisibility()
      local clippedSources =
        ImportClippedFonts.buildSources(plan, keysByJob, fitFonts, clippedRecords, sanitizeLabel)
      if clippedFontsPanel then
        local geometry = plan.geometry or {}
        clippedFontsPanel:update({
          sources = clippedSources,
          cellWidth = geometry.cellWidth or 8,
          cellHeight = geometry.cellHeight or 8,
          pending = false,
          error = nil,
        })
      end
    end

    local function checkChoices(request, target, size)
      local data = d.data
      local selected, choices, substitutes = {}, {}, {}
      for i, layer in ipairs(layers) do
        selected[i] = layerState[i].selected
        local chosen = layerState[i].font
        local label = chosen == "Use default font" and data.font or chosen
        if selected[i] then
          choices[i] = U.check(fontsByLabel[label], "Choose a font")
          substitutes[i] = invalidFonts[i] ~= nil
            or ((layer.font ~= nil or layer.tileset ~= nil) and label ~= matches[i])
        else
          choices[i] = fontsByLabel[data.font]
        end
      end
      local revision, resources = self.library.revision, {}
      local width, height = size.width, size.height
      local checkedFits = fitFonts
      local keysByJob = {}
      local function keyFor(index, font)
        local tileset = layers[index] and layers[index].tileset
        return font.id .. "\0" .. (tileset and tileset.colorMode or "")
      end
      pending = runPortableTask(
        "Check Textmode Import",
        function(checkpoint)
          local jobs, byId, characters = {}, {}, {}
          if next(checkedFits) then
            for i, font in ipairs(choices) do
              local key = keyFor(i, font)
              if selected[i] and checkedFits[key] then
                local used = characters[key] or {}
                characters[key] = used
                for _, row in ipairs(layers[i].cells.rows) do
                  for _, cell in ipairs(row) do
                    used[cell.character] = true
                  end
                  checkpoint("Finding characters to fit...", 0)
                end
              end
            end
          end
          local selectedCount, currentSelected = 0, 0
          for i in ipairs(choices) do
            if selected[i] then
              selectedCount = selectedCount + 1
            end
          end
          for i, font in ipairs(choices) do
            if selected[i] then
              currentSelected = currentSelected + 1
              local layerColorMode = layers[i] and layers[i].tileset and layers[i].tileset.colorMode
                or nil
              local jobKey = keyFor(i, font)
              if not byId[jobKey] then
                local fit
                if characters[jobKey] then
                  local list = {}
                  for character in pairs(characters[jobKey]) do
                    list[#list + 1] = character
                  end
                  fit = { characters = list }
                end
                byId[jobKey] = deps.library:job(font, {
                  pixelSize = height,
                  fit = fit,
                  cellWidth = width,
                  cellHeight = height,
                  colorMode = layerColorMode,
                  maskMode = layerColorMode == "remap" and "textmode" or nil,
                  checkpoint = checkpoint,
                })
                keysByJob[byId[jobKey]] = jobKey
                resources[#resources + 1] = font
              end
              jobs[i] = byId[jobKey]
              checkpoint(
                "Reading " .. font.name .. "...",
                0.15 * (currentSelected / math.max(1, selectedCount))
              )
            end
          end
          local blankJob
          if #layers == 0 then
            local font = U.check(fontsByLabel[data.font], "Choose a font")
            blankJob = deps.library:job(font, {
              pixelSize = height,
              fit = checkedFits[keyFor(1, font)] and { characters = {} } or nil,
              cellWidth = width,
              cellHeight = height,
              checkpoint = checkpoint,
            })
            keysByJob[blankJob] = keyFor(1, font)
            resources[#resources + 1] = font
          end
          return PortableImport.prepareImport(document, {
            blankJob = blankJob,
            selected = selected,
            jobs = jobs,
            substitutes = substitutes,
            invalidFonts = invalidFonts,
            cellWidth = width,
            cellHeight = height,
            blankCols = data.blankCols,
            blankRows = data.blankRows,
            checkpoint = checkpoint,
            verifyResources = function()
              U.check(
                self.library.revision == revision,
                "STALE_IMPORT: font library changed; prepare the import again"
              )
              for _, font in ipairs(resources) do
                if font.kind == "user" then
                  self.library:resource(font.id, font.sha256)
                end
              end
            end,
          }, target)
        end,
        function(plan)
          if closed or version ~= request then
            return
          end
          pending, readyPlan = nil, plan
          updateWarnings(plan, keysByJob)
          reveal()
        end,
        nil,
        function(err)
          if closed or version ~= request then
            return
          end
          pending = nil
          local message = tostring(err):gsub("^.-:%d+: ", "")
          local sizeError = message:find("reduce cell size", 1, true)
            or message:find("staged images exceed", 1, true)
            or message:find("paint tiles exceed", 1, true)
          resourceLimitSize = sizeError and size or nil
          hasClipping, hasFitted = false, false
          fitCandidates = {}
          hasRecoverSize = mayChangeCellSize and not failedSize and resourceLimitSize ~= nil
          currentBlocker = nil
          currentHasError = true
          currentNoticeCount = 1
          needsConsent = false
          preflightCard:setState({
            kind = "error",
            title = "Import needs changes",
            detail = message,
            actionLabel = "Inspect notices >",
            actionTab = "notices",
          })
          modifyIfChanged("acceptChanges", false, false, { selected = false })
          setWarningRows({ { tag = "ERROR", accent = true, message = message } })
          updateAction()
          syncVisibility()
          if clippedFontsPanel then
            clippedFontsPanel:setError(message)
          end
          reveal()
        end,
        function(state)
          if state == "canceled" and not closed and not revealed and version == request then
            d:close()
          end
        end,
        not revealed
      )
    end

    refreshReview = function()
      version = version + 1
      local request = version
      readyPlan = nil
      if timer then
        timer:stop()
        timer = nil
      end
      if pending then
        pending()
        pending = nil
      end
      hasRecoverSize = false
      if clippedFontsPanel then
        clippedFontsPanel:setPending(true)
      end
      modifyIfChanged("acceptChanges", nil, false, { selected = false })
      modifyIfChanged("previewClipping", nil, false)
      modifyIfChanged("fitToCells", nil, false)
      modifyIfChanged("resetFontFit", nil, false)
      updateAction()
      local valid, missingFont, target, size = validateChoices()
      if not valid then
        hasClipping, hasFitted = false, false
        fitCandidates = {}
        currentBlocker = missingFont
        currentHasError = false
        currentNoticeCount = 0
        needsConsent = false
        local noLayersSelected = #layers > 0 and countSelected() == 0
        if missingFont then
          preflightCard:setState({
            kind = "blocked",
            title = "Font override required",
            detail = sourceLabels[missingFont] .. ": choose a font override.",
            actionLabel = "Fix in Layers >",
            actionTab = "layers",
          })
        elseif noLayersSelected then
          preflightCard:setState({
            kind = "blocked",
            title = "No layers selected",
            detail = "Include at least one layer snapshot in the Layers tab.",
            actionLabel = "Open Layers >",
            actionTab = "layers",
          })
        else
          preflightCard:setState({
            kind = "blocked",
            title = "Import needs changes",
            detail = "Check the destination, size, and layer selection.",
            actionLabel = nil,
            actionTab = nil,
          })
        end
        modifyIfChanged("acceptChanges", false, false, { selected = false })
        setWarningRows({})
        updateAction()
        syncVisibility()
        if clippedFontsPanel then
          clippedFontsPanel:setError("Import choices need attention in Import Textmode Layers.")
        end
        reveal()
        return
      end
      currentBlocker = nil
      if revealed and app.isUIAvailable then
        preflightCard:setState({
          kind = "checking",
          title = "Checking import choices...",
          detail = "Matching fonts and validating layer metrics.",
          actionLabel = nil,
          actionTab = nil,
        })
        local scheduled
        scheduled = Timer({
          interval = 0.15,
          ontick = deps.guard(function()
            scheduled:stop()
            if timer == scheduled and version == request and not closed then
              timer = nil
              checkChoices(request, target, size)
            end
          end),
        })
        timer = scheduled
        scheduled:start()
      else
        checkChoices(request, target, size)
      end
    end

    controlsReady = true
    layerList:update()
    syncVisibility()
    refreshReview()
  end

  ---Open the portable document import workflow.
  function self:importDocument()
    if
      deps.focusDialog and (deps.focusDialog("importLayers") or deps.focusDialog("importDocument"))
    then
      return
    end
    local pending, closed
    local d = deps.dialog("Import Textmode Document", {
      singleton = "importDocument",
      onclose = function()
        closed = true
        if pending then
          pending()
        end
      end,
    })
    ---Enable or disable file selection and submission controls.
    ---@param value boolean Enabled state.
    local function enable(value)
      local path = d.data.file
      if not closed then
        d:modify({ id = "file", enabled = value })
          :modify({ id = "read", enabled = value and type(path) == "string" and path ~= "" })
      end
    end
    d:file({
      id = "file",
      title = "Import Textmode Document",
      open = true,
      filetypes = { "textmode", "json" },
      onchange = function()
        local path = d.data.file
        if not closed then
          d:modify({ id = "read", enabled = type(path) == "string" and path ~= "" })
        end
      end,
    }):newrow({ always = true })
    d:label({ text = "Open from:" })
      :samerow()
      :canvas({
        id = "importFileTypes",
        width = 140,
        height = 10,
        hexpand = true,
        vexpand = false,
        autoscaling = true,
        onpaint = function(ev)
          local gc = ev.context
          local colors = gc.theme.color
          gc.color = colors.window_face
          gc:fillRect(Rectangle(0, 0, gc.width, gc.height))
          gc.color = Theme.blendColor(colors.window_face, colors.text, 0.58)
          local text = Theme.fitText(gc, ".textmode, .textmode.json, .json", gc.width)
          local textH = gc:measureText("Ag").height or 8
          gc:fillText(
            text,
            gc.width - gc:measureText(text).width,
            math.max(0, (gc.height - textH + 1) // 2)
          )
        end,
      })
      :newrow({ always = true })
    d:label({ text = "- extension.textmode.art" }):newrow({ always = true })
    d:label({ text = "- export.textmode.art" }):newrow({ always = true })
    d:label({ text = "- create.textmode.art" }):newrow({ always = true })
    d:label({ text = "- code.textmode.art" }):newrow({ always = true })
    d:label({ text = "- Asemode (this extension)" }):newrow({ always = true })
    d
      :button({
        id = "read",
        text = "Read document",
        focus = true,
        enabled = false,
        onclick = deps.guard(function()
          local file = d.data.file
          local path = U.check(
            type(file) == "string" and file ~= "" and file,
            "Choose a Textmode Document file first"
          )
          U.check(not self.tasks:isActive(), "Finish or cancel the current import first")
          -- The protected host read may open a modal permission window. Finish it
          -- on the main Lua thread before arming the incremental decode timer.
          local read, bytes = pcall(U.read, path, Codec.maxBytes)
          if not read then
            local reason = U.cleanError(bytes)
            if reason:lower():find("the script doesn't have access to file", 1, true) then
              reason = "The script doesn't have access to the selected file."
            elseif path and path ~= "" then
              local function escape(value)
                return (value:gsub("([%%%^%$%(%)%%.%[%]%*%+%-%?])", "%%%1"))
              end
              local variants = { path, (path:gsub("\\", "/")), (path:gsub("/", "\\")) }
              for _, value in ipairs(variants) do
                local pattern = escape(value)
                reason = reason:gsub("^" .. pattern .. ":%s*", "")
                reason = reason:gsub("['\"]" .. pattern .. "['\"]", "the selected file")
                reason = reason:gsub(pattern, "the selected file")
              end
            end
            local detail = reason:sub(-1) == "." and reason or (reason .. ".")
            portableImportProblem({
              headline = "Cannot read the selected file.",
              body = detail
                .. " Check the file and allow read access when Aseprite asks, then try again.",
            })
            return
          end
          enable(false)
          pending = runPortableTask("Read Textmode Document", function(checkpoint)
            return PortableImport.read(bytes, { checkpoint = checkpoint })
          end, function(result)
            pending = nil
            if result.ok then
              d:close()
              portableImportOptions(
                result.document,
                result.warnings,
                result.invalidFonts,
                U.basename(path)
              )
            else
              enable(true)
              portableImportProblem(problemFromError(result.error or result))
            end
          end, function()
            pending = nil
            enable(true)
          end, function(err)
            pending = nil
            if not closed then
              enable(true)
              local detail = U.cleanError(err)
              portableImportProblem({
                headline = "Cannot read the selected file.",
                body = detail:sub(-1) == "." and detail or (detail .. "."),
              })
            end
          end)
        end),
      })
      :show({ wait = false })
  end

  ---Prepare and review a portable export before writing the file.
  ---@param sprite Sprite Source document.
  ---@param layer Layer? Selected source layer.
  ---@param frame Frame Source frame.
  ---@param options table Export selection and file format options.
  ---@param path string Destination path before normalization.
  function self:exportDocument(sprite, layer, frame, options, path)
    U.check(
      sprite.isValid and app.sprite == sprite and app.frame == frame,
      "The captured export sprite or frame changed"
    )
    U.check(not self.tasks:isActive(), "Finish or cancel the current import first")
    options = options or {}
    local requestedFormat = options.format
    if requestedFormat == nil then
      requestedFormat = options.pretty == true and "textmode.json" or FileFormat.DEFAULT
    end
    local formatOk, formatEntry = pcall(FileFormat.format, requestedFormat)
    U.check(formatOk, "Unknown Textmode Document format: " .. tostring(requestedFormat))
    local format = formatEntry.value
    local formatLabel = formatEntry.label
    options.format = format
    options.pretty = formatEntry.pretty
    ---Replace control characters for native dialog display.
    ---@param value string Display text.
    ---@return string display Safe display text.
    local function displayText(value)
      return (value:gsub("[%z\1-\31]", "?"))
    end
    ---Check whether a destination path is an existing directory.
    ---@param candidate string Candidate path.
    ---@return boolean isDirectory True if the host reports an existing directory.
    local function isExistingDirectory(candidate)
      return app.fs and app.fs.isDirectory ~= nil and app.fs.isDirectory(candidate) or false
    end
    ---Check whether a destination path currently exists as a file.
    ---@param candidate string Candidate path.
    ---@return boolean exists True if the host reports an existing file.
    local function fileExists(candidate)
      return app.fs and app.fs.isFile ~= nil and app.fs.isFile(candidate) or false
    end
    local finalPath, pathProblem = FileFormat.normalize(path, format, {
      isDirectory = isExistingDirectory,
    })
    if finalPath and not finalPath:find("[/\\]") then
      finalPath, pathProblem = nil, "Choose a folder for this file."
    end
    U.check(finalPath, pathProblem or "Choose a Textmode Document filename")
    local changed = false
    local subscription = sprite.events:on("change", function()
      changed = true
    end)
    ---Verify that the captured export sprite and frame have not mutated.
    local function check()
      U.check(
        not changed and sprite.isValid and app.sprite == sprite and app.frame == frame,
        "The export source changed; open Export again"
      )
    end
    local subscribed, handedOff = true, false
    ---Unsubscribe from sprite change events and mark subscription as inactive.
    local function unsubscribe()
      if not subscribed then
        return
      end
      subscribed = false
      if sprite.isValid then
        sprite.events:off(subscription)
      end
    end
    local started, startError = pcall(function()
      runPortableTask(
        "Prepare Textmode Export",
        function(checkpoint)
          options.checkpoint = function(message, fraction)
            check()
            checkpoint(message, fraction)
          end
          options.resolveFont = function(id, digest, checkpoint)
            return self.library:resource(id, digest, checkpoint)
          end
          return PortableExport.export(sprite, layer, frame, options)
        end,
        function(result)
          local d = deps.dialog("Review Textmode Export", {
            onclose = function()
              unsubscribe()
            end,
          })
          local fileName = sanitizeLabel(U.basename(finalPath), 80) or "Textmode document"
          -- Aligned label canvases avoid Aseprite's global label gutter, following
          -- the Font Metrics Preview pattern, so notes and Save stay flush left.
          local function summaryField(id, label, text)
            Controls.addAlignedLabel(d, id, label, 54)
            d:samerow():label({ text = text }):newrow()
          end
          summaryField("reviewFileLabel", "File:", fileName)
          summaryField("reviewFormatLabel", "Format:", formatLabel)
          local frameCount = #result.document.frames
          local frameText = tostring(frameCount)
          if #sprite.frames > 1 then
            if options.frames == "all" then
              frameText = frameText .. " (all)"
            else
              local frameNumber = U.frameNumber(frame)
              frameText = frameText .. " (frame " .. frameNumber .. ")"
            end
          end
          local review = result.review
          local layerText = tostring(review.layerCount or review.maxLayers)
          if review.layerName then
            local name = sanitizeLabel(review.layerName, 20)
            if name then
              layerText = layerText .. " (" .. name .. ")"
            end
          end
          summaryField("reviewFramesLabel", "Frames:", frameText)
          summaryField("reviewLayersLabel", "Layers:", layerText)
          summaryField("reviewCoverageLabel", "Coverage:", "Current canvas")
          d:label({ text = "Partial edge cells are included whole." }):newrow()
          if #result.excluded > 0 then
            warningLabel(d, "Native layers are not exported.")
          end
          if result.outside > 0 then
            warningLabel(d, result.outside .. " occupied cell(s) outside the canvas are omitted.")
          end
          if result.usesLocalTileMasks then
            warningLabel(
              d,
              "Tileset layers that use Alpha or Luminance masks can look different in JSON. "
                .. "Portable remap uses the Textmode mask."
            )
          end
          d
            :button({
              text = "Save",
              focus = true,
              onclick = deps.guard(function()
                check()
                local savePath, saveProblem = FileFormat.normalize(finalPath, format, {
                  isDirectory = isExistingDirectory,
                })
                U.check(savePath, saveProblem or "Choose a Textmode Document filename")
                U.check(not isExistingDirectory(savePath), "Cannot save to an existing folder.")
                if fileExists(savePath) then
                  local choice = app.alert({
                    title = "Replace Textmode Document",
                    text = {
                      "A file already exists:",
                      displayText(savePath),
                      "Replace it?",
                    },
                    buttons = { "Replace", "Cancel" },
                  })
                  if choice ~= 1 then
                    return
                  end
                end
                check()
                local written, writeError = pcall(U.write, savePath, result.text)
                if not written then
                  local reason = U.cleanError(tostring(writeError)):lower()
                  local friendly = (
                    reason:find("read-only", 1, true)
                    or reason:find("permission", 1, true)
                    or reason:find("access", 1, true)
                    or reason:find("denied", 1, true)
                  )
                      and "The selected folder is not writable."
                    or "The file could not be written."
                  app.alert({
                    title = "Cannot save Textmode Document",
                    text = { friendly, "Cancel, choose a writable folder, and try again." },
                    buttons = { "OK" },
                  })
                  return
                end
                d:close()
              end),
            })
            :show({ wait = false, autoscrollbars = true })
          handedOff = true
        end,
        nil,
        nil,
        function()
          if not handedOff then
            unsubscribe()
          end
        end
      )
    end)
    if not started then
      unsubscribe()
      error(startError, 0)
    end
  end
  return self
end
return M
