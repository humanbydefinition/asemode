local U = require("src.core.util")
local FileFormat = require("src.portable.file_format")
local M = {}

---Join a folder and file name with the host separator when available.
---@param folder string Folder path.
---@param name string File name.
---@return string path Joined path.
local function joinPath(folder, name)
  if app.fs and app.fs.joinPath then
    return app.fs.joinPath(folder, name)
  end
  return folder:gsub("[/\\]$", "") .. "/" .. name
end

---Resolve the folder seeded into the export picker for unsaved sprites.
---@param preferences table? Plugin preferences table.
---@return string? folder Absolute folder, or nil when none is known.
local function seedFolder(preferences)
  local saved = preferences and preferences.lastExportFolder
  if type(saved) == "string" and saved ~= "" and saved:find("[/\\]") then
    return saved
  end
  local home = os.getenv("HOME") or os.getenv("USERPROFILE")
  if type(home) == "string" and home ~= "" then
    return home
  end
  return nil
end

---Check whether a destination path is an existing directory.
---@param path string Candidate path.
---@return boolean isDirectory True if the host reports an existing directory.
local function isExistingDirectory(path)
  return app.fs and app.fs.isDirectory ~= nil and app.fs.isDirectory(path) or false
end

---Open the Export Textmode Document dialog for the active document.
---@param deps table Host services and UI callbacks.
---@param drawing table Active drawing session.
function M.open(deps, drawing)
  if deps.focusDialog and deps.focusDialog("export") then
    return
  end
  local preferences = deps.preferences
  local sprite, layer = drawing:active()
  U.check(sprite and layer, "Select an Asemode layer for export")
  local frame = app.frame
  local basePath
  if sprite.filename:find("[/\\]") then
    basePath = app.fs.filePathAndTitle(sprite.filename)
  else
    local stem = sprite.filename ~= "" and app.fs.filePathAndTitle(sprite.filename) or "Asemode"
    local folder = seedFolder(preferences)
    basePath = folder and joinPath(folder, stem) or stem
  end
  local suggestedPath = FileFormat.normalize(basePath, FileFormat.DEFAULT)
    or (basePath .. FileFormat.suffix(FileFormat.DEFAULT))
  local d = deps.dialog("Export Textmode Document", { singleton = "export" })
  local ready, syncing = false, false

  ---Resolve the current dialog format choice.
  ---@return string format Internal format value.
  local function currentFormat()
    return FileFormat.fromLabel(d.data.documentFormat) or FileFormat.DEFAULT
  end

  ---Update destination validation feedback and Export button state.
  ---@param updatePicker boolean Whether to replace the picker filename with the normalized path.
  local function updateDestination(updatePicker)
    if not ready or syncing then
      return
    end
    local format = currentFormat()
    local path, problem = FileFormat.normalize(d.data.documentFile, format, {
      isDirectory = isExistingDirectory,
    })
    if path and not path:find("[/\\]") then
      path, problem = nil, "Choose a folder for this file."
    end
    if path and updatePicker and d.data.documentFile ~= path then
      syncing = true
      d:modify({ id = "documentFile", filename = path })
      syncing = false
    end
    local message = path and "" or (problem or "Choose a file name.")
    d:modify({
      id = "documentDestination",
      text = message,
      visible = message ~= "",
    })
    d:modify({ id = "export", enabled = path ~= nil })
  end

  d:file({
    id = "documentFile",
    label = "Textmode Document",
    title = "Export Textmode Document",
    filename = suggestedPath,
    save = true,
    filetypes = { "textmode", "json" },
    onchange = function()
      updateDestination(false)
    end,
  })
    :combobox({
      id = "documentFormat",
      label = "File format",
      options = FileFormat.labels(),
      option = FileFormat.label(FileFormat.DEFAULT),
      onchange = function()
        updateDestination(true)
      end,
    })
    :combobox({
      id = "documentFrames",
      label = "Frames",
      options = { "All frames", "Active frame" },
      option = "All frames",
    })
    :combobox({
      id = "documentTarget",
      label = "Layers",
      options = { "All Asemode layers", "Active Asemode layer" },
      option = "All Asemode layers",
    })
    :label({ id = "documentDestination", text = "", visible = false })
    :button({
      id = "export",
      text = "Export",
      enabled = false,
      focus = true,
      onclick = deps.guard(function()
        U.check(sprite.isValid, "The document was closed")
        local format = currentFormat()
        local path, problem = FileFormat.normalize(d.data.documentFile, format, {
          isDirectory = isExistingDirectory,
        })
        U.check(path, problem or "Choose a Textmode Document filename first")
        U.check(path:find("[/\\]"), "Choose a folder for this file.")
        if preferences then
          preferences.lastExportFolder = path:match("^(.*)[/\\]")
        end
        deps.portable:exportDocument(sprite, layer, frame, {
          target = d.data.documentTarget == "All Asemode layers" and "all" or "selected",
          frames = d.data.documentFrames == "All frames" and "all" or "selected",
          format = format,
          pretty = FileFormat.pretty(format),
        }, path)
        d:close()
      end),
    })
    :show({ wait = false, autoscrollbars = true })
  ready = true
  updateDestination(false)
end

return M
