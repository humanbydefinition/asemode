-- Shared pure-Lua mock helpers for isolated unit and characterization tests.
local M = {}

local nextImageId = 1

---Run a callback with temporary package.loaded overrides and module reloads.
---@param overrides table<string, any> Module stubs to install in package.loaded.
---@param reload string[] Module names to clear before calling fn and restore afterward.
---@param fn fun() Test body.
function M.withModules(overrides, reload, fn)
  local saved = {}
  local touched = {}
  for name, value in pairs(overrides or {}) do
    saved[name] = package.loaded[name]
    touched[name] = true
    package.loaded[name] = value
  end
  for _, name in ipairs(reload or {}) do
    if not touched[name] then
      saved[name] = package.loaded[name]
      touched[name] = true
    end
    package.loaded[name] = nil
  end
  local ok, err = xpcall(fn, debug.traceback)
  for name in pairs(touched) do
    package.loaded[name] = saved[name]
  end
  if not ok then
    error(err, 0)
  end
end

---Create a standard Aseprite-compatible pixelColor helper table.
---@return table pixelColor Pixel color bit helpers.
function M.pixelColor()
  local X, Y, D = 0x10000000, 0x20000000, 0x40000000
  return {
    TILE_XFLIP = X,
    TILE_YFLIP = Y,
    TILE_DFLIP = D,
    tile = function(index, flags)
      return (index & 0xffff) | ((flags or 0) & (X | Y | D))
    end,
    tileI = function(value)
      return value & 0xffff
    end,
    tileF = function(value)
      return value & (X | Y | D)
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

---Create an event emitter compatible with Aseprite app.events / sprite.events.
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
---@return fun(namespace: string, value?: table): table properties Accessor function.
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

---Create an Aseprite-compatible Image stub.
---@param width integer Image width.
---@param height integer Image height.
---@param colorMode integer Color mode value.
---@param initial? table<integer, integer> Optional 1-based flat pixel array.
---@return table image Fake image object.
function M.fakeImage(width, height, colorMode, initial)
  nextImageId = nextImageId + 1
  local data = {}
  for i = 1, width * height do
    data[i] = initial and initial[i] or 0
  end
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
    colorMode = colorMode,
    rowStride = width * 4,
    _data = data,
  }
  local function syncBytes()
    image.bytes = encodeBytes()
  end
  syncBytes()
  function image:getPixel(x, y)
    return data[y * self.width + x + 1] or 0
  end
  function image:drawPixel(x, y, value)
    data[y * self.width + x + 1] = value
    syncBytes()
  end
  function image:clear(value)
    value = value or 0
    for i = 1, self.width * self.height do
      data[i] = value
    end
    syncBytes()
  end
  function image:isEmpty()
    for i = 1, self.width * self.height do
      if data[i] ~= 0 then
        return false
      end
    end
    return true
  end
  function image:clone()
    return M.fakeImage(self.width, self.height, self.colorMode, data)
  end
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

---Create an Aseprite-compatible Tileset stub.
---@param cellWidth integer Tile width.
---@param cellHeight integer Tile height.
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
    grid = { tileSize = { width = cellWidth, height = cellHeight } },
    properties = M.properties(meta or {}),
    _tiles = tiles,
  }
  function ts:tile(index)
    return tiles[index]
  end
  return setmetatable(ts, {
    __len = function()
      return #tiles + 1
    end,
  })
end

---Create an Aseprite-compatible Sprite stub for pure document tests.
---@param opts table Options `{ width, height, frames?, meta? }`.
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
    colorMode = 0,
    layers = {},
    tilesets = {},
    frames = frames,
    events = M.events(),
    properties = M.properties(opts.meta or {}),
  }
  function sprite:newTileset(grid, count)
    local w = grid.tileSize and grid.tileSize.width or grid[3] or 8
    local h = grid.tileSize and grid.tileSize.height or grid[4] or 8
    local ts = M.fakeTileset(w, h, count or 1)
    self.tilesets[#self.tilesets + 1] = ts
    return ts
  end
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
  function sprite:deleteTileset(target)
    for i, ts in ipairs(self.tilesets) do
      if ts == target then
        table.remove(self.tilesets, i)
        return
      end
    end
  end
  return sprite
end

return M
