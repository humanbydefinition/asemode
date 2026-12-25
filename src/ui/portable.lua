local U = require("src.core.util")
local PortableImport = require("src.document.portable_import")
local PortableExport = require("src.document.portable_export")
local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Task = require("src.core.task")
local Controls = require("src.ui.controls")
local PortableImportDialog = require("src.ui.portable_import_dialog")
local PortableExportDialog = require("src.ui.portable_export_dialog")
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
      Controls.addWarningIcon(dialog):samerow():label({ text = line }):newrow()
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

  local helpers = {
    PortableImport = PortableImport,
    PortableExport = PortableExport,
    Model = Model,
    runPortableTask = runPortableTask,
    commitPortableImport = commitPortableImport,
    wrapText = wrapText,
    labels = labels,
    sanitizeLabel = sanitizeLabel,
    warningLabel = warningLabel,
    DISPLAY_NAME_MAX_CHARS = DISPLAY_NAME_MAX_CHARS,
  }

  ---Open the portable document import workflow.
  function self:importDocument()
    PortableImportDialog.open(deps, helpers)
  end

  ---Prepare and review a portable export before writing the file.
  ---@param sprite Sprite Source document.
  ---@param layer Layer? Selected source layer.
  ---@param frame Frame Source frame.
  ---@param options table Export selection and file format options.
  ---@param path string Destination path before normalization.
  function self:exportDocument(sprite, layer, frame, options, path)
    PortableExportDialog.exportDocument(deps, helpers, sprite, layer, frame, options, path)
  end

  return self
end

return M
