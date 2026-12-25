-- Shared Aseprite GraphicsContext fake for pure-Lua canvas paint tests.
local M = {}

---Create an RGBA color table compatible with Aseprite theme color entries.
---@param r integer Red channel (0-255).
---@param g integer Green channel (0-255).
---@param b integer Blue channel (0-255).
---@param a? integer Alpha channel (0-255); defaults to 255.
---@return table color Color table with red, green, blue, and alpha.
local function rgba(r, g, b, a)
  return { red = r, green = g, blue = b, alpha = a or 255 }
end

---Build a theme.color table for dark (default) or light Aseprite theme polarity.
---@param mode? string Theme mode ("dark" or "light"); defaults to "dark".
---@return table colors Theme color map.
function M.themeColors(mode)
  if mode == "light" then
    return {
      editor_face = rgba(196, 196, 196),
      window_face = rgba(225, 225, 225),
      face = rgba(210, 201, 188),
      text = rgba(20, 18, 16),
      disabled = rgba(132, 132, 132),
      selected = rgba(70, 120, 190),
      selected_text = rgba(255, 255, 255),
      button_normal = rgba(236, 236, 236),
      button_normal_text = rgba(20, 18, 16),
      button_hot_text = rgba(12, 12, 12),
      button_selected_text = rgba(255, 255, 255),
      textbox_text = rgba(20, 18, 16),
      textbox_face = rgba(255, 255, 255),
      slider_empty_text = rgba(60, 60, 60),
      slider_full_text = rgba(255, 255, 255),
      tab_normal_text = rgba(72, 72, 72),
      timeline_normal_text = rgba(72, 72, 72),
      popup_window_border = rgba(96, 96, 96),
    }
  end
  return {
    editor_face = rgba(32, 33, 37),
    window_face = rgba(64, 65, 70),
    face = rgba(52, 53, 58),
    text = rgba(240, 240, 242),
    disabled = rgba(110, 112, 118),
    selected = rgba(91, 114, 165),
    selected_text = rgba(255, 255, 255),
    button_normal = rgba(80, 82, 88),
    button_normal_text = rgba(232, 232, 236),
    button_hot_text = rgba(255, 255, 255),
    button_selected_text = rgba(255, 255, 255),
    textbox_text = rgba(240, 240, 242),
    textbox_face = rgba(38, 39, 44),
    slider_empty_text = rgba(200, 200, 206),
    slider_full_text = rgba(255, 255, 255),
    tab_normal_text = rgba(180, 182, 188),
    timeline_normal_text = rgba(180, 182, 188),
    popup_window_border = rgba(128, 130, 136),
  }
end

---Create a recording GraphicsContext fake with state stacking and clip tracking.
---@param opts? table Optional `{ width?, height?, color?, blendMode?, antialias?, opacity?, strokeWidth?, theme?, themeMode?, charWidth?, charHeight? }`.
---@return table gc GraphicsContext fake.
function M.new(opts)
  opts = opts or {}
  local charWidth = opts.charWidth or 4
  local charHeight = opts.charHeight or 8
  local activePath = nil
  local activePathRect = nil

  local gc = {
    width = opts.width or 200,
    height = opts.height or 200,
    color = opts.color,
    blendMode = opts.blendMode,
    antialias = opts.antialias or false,
    opacity = opts.opacity or 255,
    strokeWidth = opts.strokeWidth or 1,
    theme = opts.theme or { color = M.themeColors(opts.themeMode) },
    rects = {},
    filledRects = {},
    strokedRects = {},
    texts = {},
    themeRects = {},
    images = {},
    paths = {},
    clipRects = {},
    clipRect = nil,
    saveStack = {},
  }

  ---Ensure a path array exists for subsequent path commands.
  ---@return table path Active path command list.
  local function ensurePath()
    if not activePath then
      activePath = {}
      gc.paths[#gc.paths + 1] = activePath
    end
    return activePath
  end

  ---Push current drawing state onto saveStack.
  function gc:save()
    self.saveStack[#self.saveStack + 1] = {
      color = self.color,
      blendMode = self.blendMode,
      antialias = self.antialias,
      opacity = self.opacity,
      strokeWidth = self.strokeWidth,
      clipRect = self.clipRect,
    }
  end

  ---Pop and restore the most recently saved drawing state.
  function gc:restore()
    local saved = table.remove(self.saveStack)
    if saved then
      self.color = saved.color
      self.blendMode = saved.blendMode
      self.antialias = saved.antialias
      self.opacity = saved.opacity
      self.strokeWidth = saved.strokeWidth
      self.clipRect = saved.clipRect
    end
  end

  ---Start a new path and append it to gc.paths.
  function gc:beginPath()
    activePath = {}
    activePathRect = nil
    self.paths[#self.paths + 1] = activePath
  end

  ---Append a rectangle segment to the active path.
  ---@param rect table Rectangle bounds.
  function gc:rect(rect)
    local path = ensurePath()
    path[#path + 1] = { op = "rect", rect = rect }
    activePathRect = rect
  end

  ---Move the active path cursor to `(x, y)`.
  ---@param x number X coordinate.
  ---@param y number Y coordinate.
  function gc:moveTo(x, y)
    local path = ensurePath()
    path[#path + 1] = { op = "moveTo", x = x, y = y }
  end

  ---Add a line segment to `(x, y)` on the active path.
  ---@param x number X coordinate.
  ---@param y number Y coordinate.
  function gc:lineTo(x, y)
    local path = ensurePath()
    path[#path + 1] = { op = "lineTo", x = x, y = y }
  end

  ---Close the active path.
  function gc:closePath()
    local path = ensurePath()
    path[#path + 1] = { op = "closePath" }
  end

  ---Record a fill operation against the active path.
  function gc:fill()
    local path = ensurePath()
    path[#path + 1] = { op = "fill", color = self.color }
  end

  ---Record a stroke operation against the active path.
  function gc:stroke()
    local path = ensurePath()
    path[#path + 1] = { op = "stroke", color = self.color, strokeWidth = self.strokeWidth }
  end

  ---Set clipRect to the last rectangle added to the active path and log it.
  function gc:clip()
    self.clipRect = activePathRect
    self.clipRects[#self.clipRects + 1] = activePathRect
  end

  ---Record a filled rectangle draw call.
  ---@param rect table Rectangle bounds.
  function gc:fillRect(rect)
    local entry = {
      kind = "fill",
      rect = rect,
      color = self.color,
      clipRect = self.clipRect,
      opacity = self.opacity,
      blendMode = self.blendMode,
    }
    self.filledRects[#self.filledRects + 1] = entry
    self.rects[#self.rects + 1] = entry
  end

  ---Record a stroked rectangle draw call.
  ---@param rect table Rectangle bounds.
  function gc:strokeRect(rect)
    local entry = {
      kind = "stroke",
      rect = rect,
      color = self.color,
      clipRect = self.clipRect,
      opacity = self.opacity,
      blendMode = self.blendMode,
      strokeWidth = self.strokeWidth,
    }
    self.strokedRects[#self.strokedRects + 1] = entry
    self.rects[#self.rects + 1] = entry
  end

  ---Record a text draw call.
  ---@param text string Text to render.
  ---@param x number X coordinate.
  ---@param y number Y coordinate.
  function gc:fillText(text, x, y)
    self.texts[#self.texts + 1] = {
      text = text,
      x = x,
      y = y,
      color = self.color,
      clipRect = self.clipRect,
      opacity = self.opacity,
      blendMode = self.blendMode,
    }
  end

  ---Record a drawThemeRect call accepting either a rect table or `(x, y, w, h)`.
  ---@param partId string Theme part identifier.
  ---@param rectOrX table|number Bounding rectangle or X coordinate.
  ---@param y? number Y coordinate when rectOrX is numeric.
  ---@param w? number Width when rectOrX is numeric.
  ---@param h? number Height when rectOrX is numeric.
  function gc:drawThemeRect(partId, rectOrX, y, w, h)
    local rect = rectOrX
    if type(rectOrX) == "number" then
      rect = { x = rectOrX, y = y or 0, width = w or 0, height = h or 0 }
    end
    self.themeRects[#self.themeRects + 1] = {
      partId = partId,
      rect = rect,
      clipRect = self.clipRect,
    }
  end

  ---Record a drawImage call across Aseprite's 3 overloads.
  ---@param image table Source image object.
  ---@param a number|table Destination X or source rectangle.
  ---@param b? number|table Destination Y or destination rectangle.
  ---@param c? number Source width.
  ---@param d? number Source height.
  ---@param e? number Destination X.
  ---@param f? number Destination Y.
  ---@param g? number Destination width.
  ---@param h? number Destination height.
  function gc:drawImage(image, a, b, c, d, e, f, g, h)
    local entry = {
      image = image,
      opacity = self.opacity,
      blendMode = self.blendMode,
      clipRect = self.clipRect,
    }
    if type(a) == "table" then
      entry.srcRect = a
      entry.dstRect = b
    elseif h ~= nil then
      entry.srcRect = { x = a, y = b, width = c, height = d }
      entry.dstRect = { x = e, y = f, width = g, height = h }
    else
      entry.x = a
      entry.y = b
    end
    self.images[#self.images + 1] = entry
  end

  ---Measure text using a deterministic per-character approximation.
  ---@param text? string Text to measure.
  ---@return table size Measured `{ width, height }`.
  function gc:measureText(text)
    return { width = #(text or "") * charWidth, height = charHeight }
  end

  return gc
end

---Create a GraphicsContext fake, invoke widget.onpaint, and return the context.
---@param widget table Canvas widget table defining `onpaint`.
---@param width? integer Canvas width; defaults to opts.width or 200.
---@param height? integer Canvas height; defaults to opts.height or 200.
---@param opts? table Additional GcFake.new options.
---@return table gc Recorded GraphicsContext fake.
function M.paintCanvas(widget, width, height, opts)
  local merged = {}
  for key, value in pairs(opts or {}) do
    merged[key] = value
  end
  merged.width = width or merged.width or 200
  merged.height = height or merged.height or 200
  local gc = M.new(merged)
  widget.onpaint({ context = gc })
  return gc
end

return M
