local U = require("src.core.util")
local FontNames = require("src.fonts.names")
local Controls = require("src.ui.controls")
local ImportPreviewDeck = require("src.ui.import_preview_deck")
local M = {}

---Open the library-only Import Font (.ttf/.otf) dialog with Canvas-First Loupe Deck preview.
---@param deps table Host services and UI callbacks.
---@param callbacks table `{ Loader, FontImportPreview, refreshLibraries }`.
function M.open(deps, callbacks)
  if deps.focusDialog and deps.focusDialog("importFontFile") then
    return
  end
  local library = deps.library
  local Loader = callbacks.Loader
  local FontImportPreview = callbacks.FontImportPreview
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
    callbacks.refreshLibraries({ id = staged.id, kind = "user" })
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

return M
