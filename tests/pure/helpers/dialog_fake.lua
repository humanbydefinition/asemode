-- Shared Aseprite Dialog fake for pure-Lua UI tests.
local M = {}

local WIDGET_BUILDERS = {
  button = true,
  canvas = true,
  label = true,
  entry = true,
  number = true,
  check = true,
  combobox = true,
  file = true,
  color = true,
  tab = true,
  endtabs = true,
  separator = true,
  newrow = true,
  samerow = true,
  shades = true,
  radio = true,
  slider = true,
}

local DATA_KEYS = { "option", "text", "selected", "color", "filename" }

---Copy the first present widget value field into dialog.data for the given id.
---@param target table Dialog data table.
---@param id string Widget identifier.
---@param spec table Widget specification or modify payload.
local function syncDataValue(target, id, spec)
  for _, key in ipairs(DATA_KEYS) do
    if spec[key] ~= nil then
      target[id] = spec[key]
      return
    end
  end
end

---Create a chainable Dialog fake recording widgets, mutations, and lifecycle events.
---@param title? string Optional dialog title.
---@param opts? table Optional init options (such as `{ onclose = fn }`).
---@return table dialog Dialog fake instance.
function M.new(title, opts)
  local options = opts or {}
  local d = {
    title = title,
    onclose = options.onclose,
    options = options,
    controls = {},
    buttons = {},
    buttonsById = {},
    buttonsByText = {},
    canvases = {},
    canvasWidget = nil,
    labels = {},
    order = {},
    data = {},
    modified = {},
    modifyCalls = 0,
    bounds = { x = 0, y = 0, width = 320, height = 240 },
    sizeHint = { width = 320, height = 240 },
    repaintCount = 0,
    closed = false,
    shown = false,
  }

  ---Merge widget attribute updates into modified/controls and refresh dialog.data.
  ---@param arg table Modify payload containing at least `id`.
  ---@return table self Dialog fake for chaining.
  function d:modify(arg)
    self.modifyCalls = self.modifyCalls + 1
    if type(arg) == "table" and arg.id then
      local id = arg.id
      local modified = self.modified[id] or {}
      local control = self.controls[id] or {}
      for key, value in pairs(arg) do
        modified[key] = value
        control[key] = value
      end
      self.modified[id] = modified
      self.controls[id] = control
      syncDataValue(self.data, id, arg)
    end
    return self
  end

  ---Mark the dialog as shown and record optional show parameters.
  ---@param showOpts? table Optional show configuration.
  ---@return table self Dialog fake for chaining.
  function d:show(showOpts)
    self.shown = true
    self.showOptions = showOpts
    return self
  end

  ---Mark the dialog as closed and fire onclose at most once.
  ---@return table self Dialog fake for chaining.
  function d:close()
    if not self.closed then
      self.closed = true
      if self.onclose then
        self.onclose()
      end
    end
    return self
  end

  ---Increment the recorded repaint counter.
  ---@return table self Dialog fake for chaining.
  function d:repaint()
    self.repaintCount = self.repaintCount + 1
    return self
  end

  ---Invoke a button's onclick callback (or close the dialog if omitted).
  ---@param id string Button id, button text, or control id.
  ---@return table self Dialog fake for chaining.
  function d:click(id)
    local button = self.buttonsById[id] or self.buttonsByText[id]
    local widget = button or self.controls[id]
    if not widget then
      error("DialogFake: unknown clickable widget " .. tostring(id), 2)
    end
    if widget.onclick then
      widget.onclick({})
    elseif button then
      self:close()
    end
    return self
  end

  ---Invoke a named event callback on a recorded widget or canvas.
  ---@param id string Widget id, canvas id, or button text.
  ---@param event string Event handler field name (e.g. "onchange", "onpaint").
  ---@param payload? any Event payload forwarded to the handler.
  ---@return any result Return value from the handler.
  function d:trigger(id, event, payload)
    local widget = self.controls[id]
      or self.canvases[id]
      or self.buttonsById[id]
      or self.buttonsByText[id]
    if not widget then
      error("DialogFake: unknown widget " .. tostring(id), 2)
    end
    local handler = widget[event]
    if type(handler) ~= "function" then
      error("DialogFake: widget " .. tostring(id) .. " has no handler " .. tostring(event), 2)
    end
    return handler(payload)
  end

  ---Return button IDs in creation order, skipping buttons without an id.
  ---@return string[] ids Ordered button identifiers.
  function d:actionButtonIds()
    local ids = {}
    for _, button in ipairs(self.buttons) do
      if button.id then
        ids[#ids + 1] = button.id
      end
    end
    return ids
  end

  setmetatable(d, {
    __index = function(_, name)
      if not WIDGET_BUILDERS[name] then
        return nil
      end
      return function(self, arg)
        if type(arg) == "table" then
          if arg.id then
            self.controls[arg.id] = arg
            self.order[#self.order + 1] = arg.id
            syncDataValue(self.data, arg.id, arg)
          end
          if name == "button" then
            self.buttons[#self.buttons + 1] = arg
            if arg.id then
              self.buttonsById[arg.id] = arg
            end
            if arg.text then
              self.buttonsByText[arg.text] = arg
            end
          elseif name == "canvas" then
            self.canvases[arg.id or "canvas"] = arg
            self.canvasWidget = arg
          elseif name == "label" then
            self.labels[#self.labels + 1] = arg
          end
        end
        return self
      end
    end,
  })

  return d
end

---Create a Dialog constructor callable with either `(title, opts?)` or `({ title, onclose, ... })`.
---@param tracker? table[] Optional array that receives every constructed dialog.
---@return fun(titleOrOpts?: string|table, opts?: table): table ctor Fake Dialog constructor.
function M.makeClass(tracker)
  return function(titleOrOpts, opts)
    local dialog
    if type(titleOrOpts) == "table" then
      dialog = M.new(titleOrOpts.title, titleOrOpts)
    else
      dialog = M.new(titleOrOpts, opts)
    end
    if tracker then
      tracker[#tracker + 1] = dialog
    end
    return dialog
  end
end

return M
