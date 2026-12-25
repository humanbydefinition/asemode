local Theme = require("src.ui.theme")
local M = {}

---Create an encapsulated dialog lifecycle, singleton, and theme-change manager.
---@param options? table Optional `{ onThemeTimerChange?: fun(timer: any) }`.
---@return table manager Dialog manager instance.
function M.new(options)
  options = options or {}
  local manager = {
    openDialogs = {},
    dialogs = {},
    singletons = {},
    themeTimer = nil,
    themeSignature = nil,
  }

  local function setThemeTimer(timer)
    manager.themeTimer = timer
    if options.onThemeTimerChange then
      options.onThemeTimerChange(timer)
    end
  end

  ---Focus and bring an open singleton dialog to front if already active.
  ---@param key string Singleton dialog identifier.
  ---@return boolean focused Whether an existing dialog was found and focused.
  function manager:focus(key)
    local d = self.singletons[key]
    if d and self.openDialogs[d] then
      if d.show then
        d:show({ wait = false })
      end
      return true
    end
    return false
  end

  ---Create and track a dialog, including close and theme callbacks.
  ---@param title string Dialog title.
  ---@param dialogOptions table? Host dialog options; updated with title and close handler.
  ---@return Dialog dialog Tracked host dialog.
  function manager:open(title, dialogOptions)
    dialogOptions = dialogOptions or {}
    dialogOptions.title = title
    local singletonKey = dialogOptions.singleton
    local d
    local previousClose = dialogOptions.onclose
    dialogOptions.onclose = function()
      if singletonKey and self.singletons[singletonKey] == d then
        self.singletons[singletonKey] = nil
      end
      local callbacks = self.openDialogs[d] or {}
      self.openDialogs[d] = nil
      for _, callback in ipairs(callbacks) do
        callback()
      end
      for i = #self.dialogs, 1, -1 do
        if self.dialogs[i] == d then
          table.remove(self.dialogs, i)
          break
        end
      end
      if previousClose then
        previousClose()
      end
      if not next(self.openDialogs) and self.themeTimer then
        self.themeTimer:stop()
        setThemeTimer(nil)
        self.themeSignature = nil
      end
    end
    d = Dialog(dialogOptions)
    self.openDialogs[d] = {}
    self.dialogs[#self.dialogs + 1] = d
    if singletonKey then
      self.singletons[singletonKey] = d
    end
    if not self.themeTimer and app.isUIAvailable then
      self.themeSignature = Theme.signature(app.theme)
      local timer = Timer({
        interval = 0.15,
        ontick = function()
          self:refreshTheme()
        end,
      })
      setThemeTimer(timer)
      timer:start()
    end
    return d
  end

  ---Repaint open dialogs when the host theme changes.
  function manager:refreshTheme()
    local signature = Theme.signature(app.theme)
    if signature == self.themeSignature then
      return
    end
    self.themeSignature = signature
    for d in pairs(self.openDialogs) do
      d:repaint()
    end
  end

  ---Stop the theme watcher and close every tracked dialog.
  function manager:closeAll()
    if self.themeTimer then
      self.themeTimer:stop()
      setThemeTimer(nil)
      self.themeSignature = nil
    end
    local snapshot = {}
    for i, d in ipairs(self.dialogs) do
      snapshot[i] = d
    end
    for i = #self.dialogs, 1, -1 do
      self.dialogs[i] = nil
    end
    for _, d in ipairs(snapshot) do
      pcall(function()
        d:close()
      end)
    end
  end

  return manager
end

return M
