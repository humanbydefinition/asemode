local Model = require("src.document.model")
local Profile = require("src.document.profile")
local Edit = require("src.document.edit")
local CellClipboard = require("src.document.clipboard")
local NewSpriteDialog = require("src.ui.new_sprite_dialog")
local ReplaceDialog = require("src.ui.replace_dialog")
local ExportDialog = require("src.ui.export_dialog")
local RegridDialog = require("src.ui.regrid_dialog")
local M = {}

---Create the document creation and editing workflow.
---@param deps table Host services and UI callbacks.
---@return table workflow Document workflow.
function M.new(deps)
  local library = deps.library

  ---Resolve custom user font resource bytes from library.
  ---@param id string Font identifier.
  ---@param digest string Font SHA-256 hash.
  ---@return table resource Font resource record.
  local function resolveUser(id, digest)
    return library:resource(id, digest)
  end
  local self = { drawing = deps.drawing }
  local copiedCells

  ---Find the active marquee selection on the sprite if non-empty.
  ---@param sprite Sprite? Target sprite.
  ---@return Selection? selection Active non-empty selection or nil.
  local function visibleSelection(sprite)
    if not sprite or not sprite.selection then
      return nil
    end
    local selection = sprite.selection
    if selection.isEmpty then
      return nil
    end
    return selection
  end

  ---Check whether cell copy action is currently possible.
  ---@return boolean can True if editable text layer with selection is active.
  function self:canCopyCells()
    local sprite = app.sprite
    if not Model.textLayer(sprite, app.layer) then
      return false
    end
    local selection = visibleSelection(sprite)
    return selection ~= nil and not selection.isEmpty
  end

  ---Commit any uncommitted Aseprite floating pixel move (MovingPixelsState)
  ---so sprite transactions can lock the document without clearing the selection mask.
  local function commitFloatingSelection()
    if app and app.command and app.command.Cancel then
      pcall(app.command.Cancel, { type = "noop" })
    end
  end

  ---Copy selected textmode cells into the clipboard buffer.
  function self:copyCells()
    commitFloatingSelection()
    local sprite, layer = self.drawing:target()
    self.drawing:ensureActive()
    self.drawing:flush()
    copiedCells = CellClipboard.copy(sprite, layer, app.frame, visibleSelection(sprite))
    deps.invalidate()
    if app.isUIAvailable then
      local count = #copiedCells.cells
      app.tip("Copied " .. count .. (count == 1 and " Asemode cell" or " Asemode cells"))
    end
  end

  ---Paste cells from clipboard into the active document selection.
  function self:pasteCells()
    commitFloatingSelection()
    local sprite, layer = self.drawing:target()
    self.drawing:ensureActive()
    self.drawing:flush()
    local prepared = CellClipboard.prepare(
      sprite,
      layer,
      app.frame,
      visibleSelection(sprite),
      copiedCells,
      resolveUser
    )
    if prepared.missing > 0 and app.isUIAvailable then
      if
        app.alert({
          title = "Paste Asemode Cells",
          text = {
            prepared.missing
              .. (prepared.missing == 1 and " cell uses" or " cells use")
              .. " characters unavailable in this font.",
            "Replace those characters with spaces?",
          },
          buttons = { "Paste", "Cancel" },
        }) ~= 1
      then
        return
      end
    end
    self.drawing:withSuppression(function()
      CellClipboard.apply(prepared)
    end)
    app.refresh()
    deps.invalidate()
  end

  ---Open the new textmode sprite dialog.
  function self:newDocument()
    NewSpriteDialog.open(deps, { Model = Model, Profile = Profile, drawing = self.drawing })
  end

  ---Open the replacement dialog for the active text selection.
  function self:replaceSelection()
    ReplaceDialog.open(deps, {
      workflow = self,
      Model = Model,
      Profile = Profile,
      Edit = Edit,
      visibleSelection = visibleSelection,
      commitFloatingSelection = commitFloatingSelection,
    })
  end

  ---Open the export options for the active document.
  function self:export()
    ExportDialog.open(deps, self.drawing)
  end

  ---Open the grid and cell size workflow for the active document.
  function self:regrid()
    RegridDialog.open(deps, {
      Model = Model,
      Edit = Edit,
      drawing = self.drawing,
      resolveUser = resolveUser,
    })
  end

  ---Refresh active replacement previews on a timer tick.
  function self.tick()
    if self.activeReplaceTick then
      self.activeReplaceTick()
    end
  end

  ---Check whether cell paste action is currently possible.
  ---@return boolean can True if copied cell data is available in clipboard.
  function self:canPasteCells()
    return copiedCells ~= nil
  end

  return self
end

return M
