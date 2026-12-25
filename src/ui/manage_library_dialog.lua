local Controls = require("src.ui.controls")
local M = {}

local FILTER_MAP = {
  ["All"] = "all",
  ["Fonts"] = "sfnt",
  ["Tilesets"] = "tileset",
}

---Open the Manage User Library dialog for renaming and removing user items.
---@param deps table Host services and UI callbacks.
---@param callbacks table `{ FontBrowser, registerView, refreshLibraries, openImportFont, openImportTileset }`.
function M.open(deps, callbacks)
  if deps.focusDialog and deps.focusDialog("manageUserFonts") then
    return
  end
  local library = deps.library
  local FontBrowser = callbacks.FontBrowser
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

  callbacks.registerView(d, refresh, function()
    browser:clearCache()
  end)

  d:button({
    id = "manageImportFont",
    text = "+ Font..",
    onclick = deps.guard(function()
      callbacks.openImportFont()
    end),
  })
    :samerow()
    :button({
      id = "manageImportTileset",
      text = "+ Tileset..",
      onclick = deps.guard(function()
        callbacks.openImportTileset()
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
  FontBrowser.attachCanvas(d, "userBrowser", browser, {
    height = FontBrowser.HEIGHT + 18,
    guard = deps.guard,
  }):newrow()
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
        callbacks.refreshLibraries()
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
          callbacks.refreshLibraries()
        end
      end),
    })
  if library.error then
    d:newrow()
    Controls.addWarningIcon(d, "userLibraryErrorIcon", nil)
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
            callbacks.refreshLibraries()
            M.open(deps, callbacks)
          end
        end),
      })
  end
  refresh()
  d:show({ wait = false, autoscrollbars = true })
  d:repaint()
end

return M
