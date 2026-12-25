-- Shared Aseprite host fakes for isolated pure-Lua tests.
local GcFake = require("tests.pure.helpers.gc_fake")

local M = {}

local nextImageId = 1

local XFLIP = 0x10000000
local YFLIP = 0x20000000
local DFLIP = 0x40000000
local TILE_FLAGS_MASK = XFLIP | YFLIP | DFLIP

---Extract the trailing filename component from a slash- or backslash-delimited path.
---@param path string Input filesystem path.
---@return string name Base filename with extension.
local function fileName(path)
  local normalized = path:gsub("\\", "/")
  return normalized:match("([^/]+)$") or normalized
end

---Create an Aseprite-compatible pixelColor helper table.
---@return table pixelColor Pixel and tile bit-packing helpers.
function M.pixelColor()
  return {
    TILE_XFLIP = XFLIP,
    TILE_YFLIP = YFLIP,
    TILE_DFLIP = DFLIP,
    tile = function(index, flags)
      return (index & 0xffff) | ((flags or 0) & TILE_FLAGS_MASK)
    end,
    tileI = function(value)
      return value & 0xffff
    end,
    tileF = function(value)
      return value & TILE_FLAGS_MASK
    end,
    rgba = function(r, g, b, a)
      return (r & 0xff) | ((g & 0xff) << 8) | ((b & 0xff) << 16) | (((a or 255) & 0xff) << 24)
    end,
    rgbaR = function(v)
      return v & 0xff
    end,
    rgbaG = function(v)
      return (v >> 8) & 0xff
    end,
    rgbaB = function(v)
      return (v >> 16) & 0xff
    end,
    rgbaA = function(v)
      return (v >> 24) & 0xff
    end,
  }
end

local pixelColorHelpers = M.pixelColor()

---Create an event emitter compatible with Aseprite app.events and sprite.events.
---@return table events Event registry with on, off, emit, and count.
function M.events()
  local listeners, nextCode = {}, 0
  return {
    on = function(_, name, fn)
      nextCode = nextCode + 1
      listeners[nextCode] = { name = name, fn = fn }
      return nextCode
    end,
    off = function(_, code)
      listeners[code] = nil
    end,
    emit = function(_, name, ev)
      local snapshot = {}
      for code, item in pairs(listeners) do
        if item.name == name then
          snapshot[#snapshot + 1] = { code = code, fn = item.fn }
        end
      end
      table.sort(snapshot, function(a, b)
        return a.code < b.code
      end)
      for _, item in ipairs(snapshot) do
        if listeners[item.code] then
          item.fn(ev)
        end
      end
    end,
    count = function()
      local total = 0
      for _ in pairs(listeners) do
        total = total + 1
      end
      return total
    end,
  }
end

---Create an Aseprite-style properties accessor backed by a Lua table.
---@param initial? table Initial properties for the "asemode" namespace.
---@return fun(namespace: string, value?: table): table properties Namespace accessor function.
function M.properties(initial)
  local store = { asemode = initial or {} }
  return function(namespace, value)
    if value ~= nil then
      store[namespace] = value
    end
    store[namespace] = store[namespace] or {}
    return store[namespace]
  end
end

---Minimal cross-platform Aseprite app.fs fake matching tests/pure/filesystem.lua.
M.fs = {
  pathSeparator = "/",
  tempPath = "/tmp",
  filePath = function(path)
    return path:gsub("\\", "/"):match("^(.*)/") or "."
  end,
  joinPath = function(...)
    return table.concat({ ... }, "/")
  end,
  isFile = function(path)
    local file = io.open(path, "rb")
    if not file then
      return false
    end
    file:close()
    return true
  end,
  fileName = fileName,
}

---Return fresh Aseprite enum tables aligned with tools/meta/aseprite.lua and existing tests.
---@return table constants Enum bundle for ColorMode, MouseButton, TilemapMode, TilesetMode, RangeType, and BlendMode.
function M.constants()
  return {
    ColorMode = {
      RGB = 0,
      GRAY = 1,
      GRAYSCALE = 1,
      INDEXED = 2,
      TILEMAP = 4,
    },
    MouseButton = {
      NONE = 0,
      LEFT = 1,
      RIGHT = 2,
      MIDDLE = 3,
      X1 = 4,
      X2 = 5,
    },
    TilemapMode = {
      PIXELS = 0,
      TILES = 1,
    },
    TilesetMode = {
      MANUAL = 0,
      AUTO = 1,
      STACK = 2,
    },
    RangeType = {
      EMPTY = 0,
      LAYERS = 1,
      FRAMES = 2,
      CELS = 3,
    },
    BlendMode = {
      NORMAL = 0,
      ADDITION = 1,
      MULTIPLY = 2,
      SCREEN = 3,
      SUBTRACT = 4,
      DARKEN = 5,
      LIGHTEN = 6,
      OVERLAY = 7,
      SOFT_LIGHT = 8,
      HARD_LIGHT = 9,
      COLOR_DODGE = 10,
      COLOR_BURN = 11,
      DIFFERENCE = 12,
      EXCLUSION = 13,
      HSL_HUE = 14,
      HSL_SATURATION = 15,
      HSL_COLOR = 16,
      HSL_LUMINOSITY = 17,
      DIVIDE = 18,
      SRC = 19,
      SRC_OVER = 20,
    },
  }
end

---Construct an Aseprite-compatible Rectangle supporting 0, 1 (table), or 4 arguments.
---@param x? number|table X coordinate or rectangle table/array.
---@param y? number Y coordinate.
---@param w? number Width.
---@param h? number Height.
---@return table rect Rectangle object with contains and union methods.
function M.Rectangle(x, y, w, h)
  local rx, ry, rw, rh = 0, 0, 0, 0
  if type(x) == "table" then
    rx = x.x or x[1] or 0
    ry = x.y or x[2] or 0
    rw = x.width or x.w or x[3] or 0
    rh = x.height or x.h or x[4] or 0
  elseif x ~= nil then
    rx = x
    ry = y or 0
    rw = w or 0
    rh = h or 0
  end
  local rect = {
    x = rx,
    y = ry,
    width = rw,
    height = rh,
    isEmpty = rw <= 0 or rh <= 0,
  }

  ---Check whether a point or rectangle lies inside this rectangle.
  ---@param target table Point `{ x, y }` or rectangle `{ x, y, width, height }`.
  ---@return boolean inside True when contained within this rectangle.
  function rect:contains(target)
    if self.isEmpty or not target then
      return false
    end
    if target.width ~= nil and target.height ~= nil then
      if target.width <= 0 or target.height <= 0 then
        return false
      end
      return target.x >= self.x
        and target.y >= self.y
        and target.x + target.width <= self.x + self.width
        and target.y + target.height <= self.y + self.height
    end
    local px = target.x or target[1] or 0
    local py = target.y or target[2] or 0
    return px >= self.x and py >= self.y and px < self.x + self.width and py < self.y + self.height
  end

  ---Return the bounding rectangle containing both this rectangle and another.
  ---@param other table Other rectangle.
  ---@return table bounds Union rectangle.
  function rect:union(other)
    local o = M.Rectangle(other)
    if self.isEmpty then
      return M.Rectangle(o)
    end
    if o.isEmpty then
      return M.Rectangle(self)
    end
    local ux = math.min(self.x, o.x)
    local uy = math.min(self.y, o.y)
    local ux2 = math.max(self.x + self.width, o.x + o.width)
    local uy2 = math.max(self.y + self.height, o.y + o.height)
    return M.Rectangle(ux, uy, ux2 - ux, uy2 - uy)
  end

  return rect
end

---Construct an Aseprite-compatible Point supporting 0, 1 (table), or 2 arguments.
---@param x? number|table X coordinate or point table/array.
---@param y? number Y coordinate.
---@return table point Point object with x and y fields.
function M.Point(x, y)
  if type(x) == "table" then
    return { x = x.x or x[1] or 0, y = x.y or x[2] or 0 }
  end
  return { x = x or 0, y = y or 0 }
end

---Construct an Aseprite-compatible Grid supporting 0, 1 (table/array), or 4 arguments.
---@param x? number|table Origin X or grid table/array.
---@param y? number Origin Y.
---@param w? number Tile width.
---@param h? number Tile height.
---@return table grid Grid object with tileSize, origin, and array coordinates.
function M.Grid(x, y, w, h)
  local gx, gy, gw, gh = 0, 0, 8, 8
  if type(x) == "table" then
    if x.origin then
      gx = x.origin.x or 0
      gy = x.origin.y or 0
    else
      gx = x.x or x[1] or 0
      gy = x.y or x[2] or 0
    end
    if x.tileSize then
      gw = x.tileSize.width or 8
      gh = x.tileSize.height or 8
    else
      gw = x.width or x.w or x[3] or 8
      gh = x.height or x.h or x[4] or 8
    end
  elseif x ~= nil then
    gx = x
    gy = y or 0
    gw = w or 8
    gh = h or 8
  end
  return {
    tileSize = { width = gw, height = gh },
    origin = { x = gx, y = gy },
    [1] = gx,
    [2] = gy,
    [3] = gw,
    [4] = gh,
  }
end

---Construct an Aseprite-compatible Color from RGBA channels, table, or packed integer.
---@param r? integer|table Red channel, color table, or packed rgbaPixel integer.
---@param g? integer Green channel.
---@param b? integer Blue channel.
---@param a? integer Alpha channel; defaults to 255.
---@return table color Color table with red, green, blue, alpha, and rgbaPixel.
function M.Color(r, g, b, a)
  local cr, cg, cb, ca = 0, 0, 0, 255
  if type(r) == "table" then
    cr = r.red ~= nil and r.red or (r.r or 0)
    cg = r.green ~= nil and r.green or (r.g or 0)
    cb = r.blue ~= nil and r.blue or (r.b or 0)
    if r.alpha ~= nil then
      ca = r.alpha
    elseif r.a ~= nil then
      ca = r.a
    else
      ca = 255
    end
  elseif type(r) == "number" and g == nil then
    cr = pixelColorHelpers.rgbaR(r)
    cg = pixelColorHelpers.rgbaG(r)
    cb = pixelColorHelpers.rgbaB(r)
    ca = pixelColorHelpers.rgbaA(r)
  elseif r ~= nil then
    cr = r
    cg = g or 0
    cb = b or 0
    ca = a ~= nil and a or 255
  end
  return {
    red = cr,
    green = cg,
    blue = cb,
    alpha = ca,
    rgbaPixel = pixelColorHelpers.rgba(cr, cg, cb, ca),
  }
end

---Create an Aseprite-compatible Selection fake.
---@param bounds? table Optional initial selection bounds.
---@return table selection Selection object with bounds, isEmpty, contains, add, and deselect.
function M.fakeSelection(bounds)
  local initial = bounds and M.Rectangle(bounds) or M.Rectangle()
  local selection = {
    bounds = initial,
    isEmpty = initial.isEmpty,
  }

  ---Check whether coordinates or a point fall inside the selection.
  ---@param x number|table X coordinate or point table.
  ---@param y? number Y coordinate when x is numeric.
  ---@return boolean inside True when selected.
  function selection:contains(x, y)
    if self.isEmpty then
      return false
    end
    local pt = type(x) == "table" and x or { x = x, y = y or 0 }
    return self.bounds:contains(pt)
  end

  ---Expand the selection to include the given rectangle.
  ---@param rect table Rectangle to add.
  function selection:add(rect)
    self.bounds = self.bounds:union(rect)
    self.isEmpty = self.bounds.isEmpty
  end

  ---Clear the selection to empty bounds.
  function selection:deselect()
    self.bounds = M.Rectangle()
    self.isEmpty = true
  end

  return selection
end

---Create a JSON facade matching Aseprite's global json table backed by src.core.json.
---@return table facade Table with encode and decode functions.
function M.fakeJson()
  local JSON = require("src.core.json")
  return {
    encode = JSON.stringify,
    decode = JSON.parse,
  }
end

---Create a fake Timer constructor and registry of instantiated timers.
---@return fun(opts?: table): table ctor Timer constructor.
---@return table[] timers Recorded timer instances in creation order.
function M.fakeTimerFactory()
  local timers = {}

  ---Instantiate a controllable timer fake.
  ---@param opts? table Timer options `{ interval?, ontick? }`.
  ---@return table timer Timer fake with start, stop, and tick methods.
  local function TimerCtor(opts)
    local timer = {
      interval = opts and opts.interval or 0,
      ontick = opts and opts.ontick or nil,
      isRunning = false,
      started = false,
      stopped = false,
    }

    ---Mark the timer as started and running.
    function timer:start()
      self.isRunning = true
      self.started = true
    end

    ---Mark the timer as stopped and not running.
    function timer:stop()
      self.isRunning = false
      self.stopped = true
    end

    ---Invoke the configured ontick callback if present.
    function timer:tick()
      if self.ontick then
        self.ontick()
      end
    end

    timers[#timers + 1] = timer
    return timer
  end

  return TimerCtor, timers
end

---Create a default Aseprite app fake with optional shallow overrides.
---@param overrides? table Fields to override on the default app table.
---@return table fakeApp Fake Aseprite app object.
function M.fakeApp(overrides)
  local fakeApp = {
    isUIAvailable = true,
    pixelColor = M.pixelColor(),
    fs = M.fs,
    events = M.events(),
    preferences = {},
    transaction = function(a, b)
      local fn = type(a) == "function" and a or b
      return fn()
    end,
    alert = function()
      return 1
    end,
    refresh = function() end,
    theme = { color = GcFake.themeColors("dark") },
  }
  for key, value in pairs(overrides or {}) do
    fakeApp[key] = value
  end
  return fakeApp
end

---Create an Aseprite-compatible Image fake.
---@param width integer Image width in pixels.
---@param height integer Image height in pixels.
---@param colorMode? integer Color mode value; defaults to 0 (RGB).
---@param initial? table<integer, integer> Optional 1-based flat pixel array.
---@return table image Fake image object.
function M.fakeImage(width, height, colorMode, initial)
  nextImageId = nextImageId + 1
  local data = {}
  for i = 1, width * height do
    data[i] = initial and initial[i] or 0
  end

  ---Encode pixel storage as little-endian 32-bit integers.
  ---@return string bytes Packed image bytes.
  local function encodeBytes()
    local parts = {}
    for i = 1, width * height do
      parts[i] = string.pack("<I4", data[i] & 0xffffffff)
    end
    return table.concat(parts)
  end

  local image = {
    id = nextImageId,
    width = width,
    height = height,
    colorMode = colorMode or 0,
    rowStride = width * 4,
    _data = data,
  }

  ---Refresh the packed bytes field after pixel edits.
  local function syncBytes()
    image.bytes = encodeBytes()
  end

  syncBytes()

  ---Read a pixel value at image coordinates, returning 0 outside bounds.
  ---@param x integer X coordinate.
  ---@param y integer Y coordinate.
  ---@return integer pixel Packed pixel value.
  function image:getPixel(x, y)
    if x < 0 or y < 0 or x >= self.width or y >= self.height then
      return 0
    end
    return data[y * self.width + x + 1] or 0
  end

  ---Write a pixel value at image coordinates when within bounds.
  ---@param x integer X coordinate.
  ---@param y integer Y coordinate.
  ---@param value integer Packed pixel value.
  function image:drawPixel(x, y, value)
    if x < 0 or y < 0 or x >= self.width or y >= self.height then
      return
    end
    data[y * self.width + x + 1] = value
    syncBytes()
  end

  ---Copy pixels from a source image into this image at the given position.
  ---@param src table Source fake image.
  ---@param pos? table Destination offset `{ x, y }`; defaults to `{ 0, 0 }`.
  function image:drawImage(src, pos)
    local pt = M.Point(pos)
    for sy = 0, src.height - 1 do
      local dy = pt.y + sy
      if dy >= 0 and dy < self.height then
        for sx = 0, src.width - 1 do
          local dx = pt.x + sx
          if dx >= 0 and dx < self.width then
            data[dy * self.width + dx + 1] = src:getPixel(sx, sy)
          end
        end
      end
    end
    syncBytes()
  end

  ---Fill every pixel in the image with value (defaulting to 0).
  ---@param value? integer Pixel fill value.
  function image:clear(value)
    value = value or 0
    for i = 1, self.width * self.height do
      data[i] = value
    end
    syncBytes()
  end

  ---Return true when all pixels are 0.
  ---@return boolean empty Whether the image has no non-zero pixels.
  function image:isEmpty()
    for i = 1, self.width * self.height do
      if data[i] ~= 0 then
        return false
      end
    end
    return true
  end

  ---Create a deep copy of this image with a new id.
  ---@return table copy Cloned fake image.
  function image:clone()
    return M.fakeImage(self.width, self.height, self.colorMode, data)
  end

  ---Iterate over every pixel coordinate with a callable getter/setter proxy.
  ---@return fun(): table? iter Pixel iterator.
  function image:pixels()
    local x, y = -1, 0
    return function()
      x = x + 1
      if x >= self.width then
        x = 0
        y = y + 1
      end
      if y >= self.height then
        return nil
      end
      local cx, cy = x, y
      return setmetatable({ x = cx, y = cy }, {
        __call = function(_, newValue)
          if newValue ~= nil then
            self:drawPixel(cx, cy, newValue)
          end
          return self:getPixel(cx, cy)
        end,
      })
    end
  end

  return image
end

---Create an Aseprite-compatible Tileset fake.
---@param cellWidth integer Tile width in pixels.
---@param cellHeight integer Tile height in pixels.
---@param count? integer Initial tile count including tile 0 (defaults to 1).
---@param meta? table Initial "asemode" properties.
---@return table tileset Fake tileset object.
function M.fakeTileset(cellWidth, cellHeight, count, meta)
  local tiles = {}
  local total = count or 1
  for i = 0, total - 1 do
    tiles[i] = {
      index = i,
      image = M.fakeImage(cellWidth, cellHeight, 0),
      properties = M.properties({}),
    }
  end
  local ts = {
    name = "",
    grid = M.Grid(0, 0, cellWidth, cellHeight),
    properties = M.properties(meta or {}),
    _tiles = tiles,
  }

  ---Return the tile entry at the given 0-based index.
  ---@param index integer Tile index.
  ---@return table? tile Tile entry or nil.
  function ts:tile(index)
    return tiles[index]
  end

  return setmetatable(ts, {
    __len = function()
      return #tiles + 1
    end,
  })
end

---Create an Aseprite-compatible Sprite fake.
---@param opts? table Options `{ id?, width?, height?, colorMode?, frames?, meta? }`.
---@return table sprite Fake sprite object.
function M.fakeSprite(opts)
  opts = opts or {}
  local frames = {}
  local frameCount = opts.frames or 1
  for i = 1, frameCount do
    frames[i] = { frameNumber = i, duration = 0.1 }
  end
  local sprite = {
    isValid = true,
    id = opts.id or 1,
    width = opts.width or 16,
    height = opts.height or 16,
    colorMode = opts.colorMode or 0,
    layers = {},
    tilesets = {},
    frames = frames,
    events = M.events(),
    properties = M.properties(opts.meta or {}),
  }

  ---Mark the sprite as closed/invalid.
  function sprite:close()
    self.isValid = false
  end

  ---Create and append a new tileset with the given grid and initial tile count.
  ---@param grid table Grid instance, `{ tileSize = { width, height } }`, or `{ x, y, w, h }`.
  ---@param count? integer Initial tile count including tile 0 (defaults to 1).
  ---@return table tileset Created fake tileset.
  function sprite:newTileset(grid, count)
    local normalized = M.Grid(grid)
    local ts = M.fakeTileset(normalized.tileSize.width, normalized.tileSize.height, count or 1)
    self.tilesets[#self.tilesets + 1] = ts
    return ts
  end

  ---Append a new blank tile to the target tileset.
  ---@param ts table Target fake tileset.
  ---@return table tile Created tile entry.
  function sprite:newTile(ts)
    local nextIdx = #ts
    local tile = {
      index = nextIdx,
      image = M.fakeImage(ts.grid.tileSize.width, ts.grid.tileSize.height, 0),
      properties = M.properties({}),
    }
    ts._tiles[nextIdx] = tile
    return tile
  end

  ---Remove the target tileset from sprite.tilesets.
  ---@param target table Tileset instance to delete.
  function sprite:deleteTileset(target)
    for i, ts in ipairs(self.tilesets) do
      if ts == target then
        table.remove(self.tilesets, i)
        return
      end
    end
  end

  ---Create and append a new layer on this sprite.
  ---@return table layer Created fake layer.
  function sprite:newLayer()
    local index = #self.layers + 1
    local layer = {
      name = "Layer " .. index,
      uuid = "uuid-layer-" .. index,
      isTilemap = false,
      isGroup = false,
      isVisible = true,
      isEditable = true,
      sprite = self,
      parent = self,
      tileset = nil,
      cels = {},
      properties = M.properties({}),
    }

    ---Look up the cel attached to the given frame or frame number.
    ---@param frameOrNumber table|integer Frame object or 1-based frame number.
    ---@return table? cel Matching cel or nil.
    function layer:cel(frameOrNumber)
      local number = type(frameOrNumber) == "number" and frameOrNumber or frameOrNumber.frameNumber
      for _, cel in ipairs(self.cels) do
        if cel.frameNumber == number then
          return cel
        end
      end
      return nil
    end

    self.layers[index] = layer
    return layer
  end

  ---Create or replace a cel on the given layer and frame.
  ---@param layer table Target fake layer.
  ---@param frame table|integer Target frame object or 1-based frame number.
  ---@param image? table Optional cel image.
  ---@param pos? table Optional cel position `{ x, y }`.
  ---@return table cel Created fake cel.
  function sprite:newCel(layer, frame, image, pos)
    local frameNumber = type(frame) == "number" and frame or frame.frameNumber
    local frameObj = type(frame) == "table" and frame or self.frames[frameNumber]
    local position = M.Point(pos)
    local celImage = image or M.fakeImage(1, 1, self.colorMode)
    local cel = {
      sprite = self,
      layer = layer,
      frame = frameObj,
      frameNumber = frameNumber,
      image = celImage,
      position = position,
      bounds = M.Rectangle(position.x, position.y, celImage.width, celImage.height),
      opacity = 255,
      zIndex = 0,
      properties = M.properties({}),
    }
    for i, existing in ipairs(layer.cels) do
      if existing.frameNumber == frameNumber then
        layer.cels[i] = cel
        return cel
      end
    end
    layer.cels[#layer.cels + 1] = cel
    return cel
  end

  return sprite
end

return M
