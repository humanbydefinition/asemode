local U = require("src.core.util")
local Settings = require("src.session.settings")
local Controls = require("src.ui.controls")
local M = {}

---Open the Asemode settings dialog using the controller services.
function M.open(self)
  if self.focusDialog and self:focusDialog("settings") then
    return
  end
  local defaults = Settings.read(self.plugin.preferences, self.library)
  local controls = Controls.new()
  local catalog, ready = nil, false
  local errors, errorOrder = {}, {}
  local d
  d = self:dialog("Asemode Settings", {
    singleton = "settings",
    onclose = function()
      if not ready then
        return
      end
      local current = Settings.read(self.plugin.preferences, self.library)
      local fallback = Settings.defaults()

      local finalCols =
        controls:clampInt(d.data.defaultColumns, 1, 1024, current.columns or fallback.columns)
      local finalRows =
        controls:clampInt(d.data.defaultRows, 1, 1024, current.rows or fallback.rows)
      local finalSize = controls:clampInt(d.data.size, 8, 128, current.size or fallback.size)

      if finalCols * finalRows > 4 * 1024 * 1024 then
        finalCols, finalRows = current.columns, current.rows
      end

      Settings.update(self.plugin.preferences, self.library, "columns", finalCols)
      Settings.update(self.plugin.preferences, self.library, "rows", finalRows)
      Settings.update(self.plugin.preferences, self.library, "size", finalSize)
      if self.singletons and self.singletons.confirmClearRecent then
        self.singletons.confirmClearRecent:close()
      end
    end,
  })
  local saveDefault = self:guard(function(field, value)
    if not ready then
      return
    end
    local ok, message = Settings.update(self.plugin.preferences, self.library, field, value)
    local values = {
      columns = d.data.defaultColumns,
      rows = d.data.defaultRows,
      size = d.data.size,
      font = catalog and catalog.selected(),
      backgroundColor = d.data.defaultBackgroundColor and U.colorHex(d.data.defaultBackgroundColor)
        or defaults.backgroundColor,
    }
    for _, key in ipairs({ "columns", "rows", "size", "font", "backgroundColor" }) do
      local valid, reason = ok, message
      if key ~= field then
        valid, reason = Settings.validate(self.plugin.preferences, self.library, key, values[key])
      end
      if key == "columns" or key == "rows" or key == "size" then
        if reason == "Document dimensions exceed the supported limits" then
          errors[key] = reason
          for i = #errorOrder, 1, -1 do
            if errorOrder[i] == key then
              table.remove(errorOrder, i)
            end
          end
          errorOrder[#errorOrder + 1] = key
        else
          errors[key] = nil
        end
      elseif valid then
        errors[key] = nil
      elseif not errors[key] or key == field then
        errors[key] = reason
        for i = #errorOrder, 1, -1 do
          if errorOrder[i] == key then
            table.remove(errorOrder, i)
          end
        end
        errorOrder[#errorOrder + 1] = key
      else
        errors[key] = reason
      end
    end
    local displayed
    for i = #errorOrder, 1, -1 do
      if errors[errorOrder[i]] then
        displayed = errors[errorOrder[i]]
        break
      end
      table.remove(errorOrder, i)
    end
    d:modify({ id = "settingsError", text = displayed or "", visible = displayed ~= nil })
  end)
  d:separator({ text = "New Textmode Sprite defaults" })
  controls:addNumericInput(d, "defaultColumns", "Columns", tostring(defaults.columns), {
    min = 1,
    max = 1024,
    onchange = function()
      saveDefault("columns", d.data.defaultColumns)
    end,
  })
  controls:addNumericInput(d, "defaultRows", "Rows", tostring(defaults.rows), {
    min = 1,
    max = 1024,
    onchange = function()
      saveDefault("rows", d.data.defaultRows)
    end,
  })
  catalog = self.font:libraryControl(
    d,
    "defaultFont",
    nil,
    { id = defaults.fontId, kind = defaults.fontKind },
    function()
      if catalog then
        saveDefault("font", catalog.selected())
      end
    end
  )
  controls:addFontSizeInput(d, tostring(defaults.size), {
    min = 8,
    max = 128,
    onchange = function()
      saveDefault("size", d.data.size)
    end,
  })
  controls:addBackgroundInput(d, defaults.backgroundColor, {
    id = "defaultBackgroundColor",
    onchange = function(ev)
      local bg = (ev and ev.color) or d.data.defaultBackgroundColor
      saveDefault("backgroundColor", bg and U.colorHex(bg) or nil)
    end,
  })
  local glyphViews = self.getGlyphViewSettings and self:getGlyphViewSettings()
    or Settings.readGlyphViews(self.plugin.preferences)
  d:separator({ text = "Glyph views" })
  d:check({
    id = "recentOrientation",
    label = "Recently used",
    text = "Orientation",
    selected = glyphViews.recentOrientation,
    onclick = self:guard(function()
      if ready and self.setGlyphViewSetting then
        self:setGlyphViewSetting("recentOrientation", d.data.recentOrientation == true)
      end
    end),
  })
  d:check({
    id = "recentColors",
    text = "Colors",
    selected = glyphViews.recentColors,
    onclick = self:guard(function()
      if ready and self.setGlyphViewSetting then
        self:setGlyphViewSetting("recentColors", d.data.recentColors == true)
      end
    end),
  })
  d:newrow()
  d:check({
    id = "usedOrientation",
    label = "Most used",
    text = "Orientation",
    selected = glyphViews.usedOrientation,
    onclick = self:guard(function()
      if ready and self.setGlyphViewSetting then
        self:setGlyphViewSetting("usedOrientation", d.data.usedOrientation == true)
      end
    end),
  })
  d:check({
    id = "usedColors",
    text = "Colors",
    selected = glyphViews.usedColors,
    onclick = self:guard(function()
      if ready and self.setGlyphViewSetting then
        self:setGlyphViewSetting("usedColors", d.data.usedColors == true)
      end
    end),
  })
  d:newrow()
  ---Open a confirmation dialog before clearing recently used history without closing Settings.
  local function confirmClearRecentHistory()
    local views = self.getGlyphViewSettings and self:getGlyphViewSettings()
      or Settings.readGlyphViews(self.plugin.preferences)
    if views.confirmClearRecent == false then
      if self.clearRecentHistory then
        self:clearRecentHistory()
      end
      return
    end
    if self.focusDialog and self:focusDialog("confirmClearRecent") then
      return
    end
    local confirm = self:dialog("Clear recent history", { singleton = "confirmClearRecent" })
    confirm
      :label({ text = "Clear all stamps from Recently used across projects?" })
      :newrow()
      :label({ text = "Your artwork and Most used glyphs will not be affected." })
      :newrow()
      :check({
        id = "dontAskAgain",
        text = "Don't ask again",
        selected = false,
        hexpand = false,
      })
      :newrow()
      :button({
        id = "confirmClear",
        text = "Clear",
        onclick = self:guard(function()
          if confirm.data.dontAskAgain == true then
            if self.setGlyphViewSetting then
              self:setGlyphViewSetting("confirmClearRecent", false)
            else
              Settings.updateGlyphView(self.plugin.preferences, "confirmClearRecent", false)
            end
          end
          if self.clearRecentHistory then
            self:clearRecentHistory()
          end
          confirm:close()
        end),
      })
      :button({
        id = "cancelClear",
        text = "Cancel",
        focus = true,
        onclick = self:guard(function()
          confirm:close()
        end),
      })
      :show({ wait = false })
  end

  d:button({
    id = "clearRecent",
    label = "",
    text = "Clear recent history",
    onclick = self:guard(function()
      confirmClearRecentHistory()
    end),
  })
  ready = true
  d:label({ id = "settingsError", text = "", visible = false })
  d:separator()
  d:newrow()
  d:button({
    text = "Reset defaults",
    onclick = self:guard(function()
      ready = false
      local reset = Settings.defaults()
      Settings.reset(self.plugin.preferences)
      local resetViews = self.resetGlyphViewSettings and self:resetGlyphViewSettings()
        or (
          Settings.resetGlyphViews(self.plugin.preferences)
          or Settings.readGlyphViews(self.plugin.preferences)
        )
      errors, errorOrder = {}, {}
      d:modify({ id = "settingsError", text = "", visible = false })
      d:modify({ id = "defaultColumns", text = tostring(reset.columns) })
      d:modify({ id = "defaultRows", text = tostring(reset.rows) })
      d:modify({ id = "size", text = tostring(reset.size) })
      d:modify({ id = "defaultFont", option = "ATASCII" })
      d:modify({ id = "defaultBackgroundColor", color = U.color(reset.backgroundColor) })
      d:modify({ id = "recentOrientation", selected = resetViews.recentOrientation })
      d:modify({ id = "recentColors", selected = resetViews.recentColors })
      d:modify({ id = "usedOrientation", selected = resetViews.usedOrientation })
      d:modify({ id = "usedColors", selected = resetViews.usedColors })
      ready = true
    end),
  })
  d:newrow()
  d:button({
    text = "Keyboard Shortcuts...",
    onclick = self:guard(function()
      self:keyboardShortcuts()
    end),
  }):show({ wait = false })
end

return M
