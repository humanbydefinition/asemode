-- Shared bootstrap and cleanup helpers for headless Aseprite host integration scripts.
local H = {}

local tempCounter = 0

---Finish a bundled font job with default 8x8 sizing unless overridden.
---@param controller table Controller instance exposing `library`.
---@param id string Bundled font identifier (for example `"atascii"`).
---@param opts? table Optional job options overriding defaults.
---@return AsemodeFontJob job Finished font job.
function H.bundledJob(controller, id, opts)
  local merged = { pixelSize = 8, cellWidth = 8, cellHeight = 8 }
  for key, value in pairs(opts or {}) do
    merged[key] = value
  end
  return controller.library:job({ kind = "bundled", id = id }, merged):finish()
end

---Run a callback with a unique temporary file path removed unconditionally afterward.
---@param prefix string Filename prefix.
---@param ext string File extension including leading dot (for example `".aseprite"`).
---@param fn fun(path: string): any Callback receiving the temporary file path.
---@return any results Return values from fn.
function H.withTempFile(prefix, ext, fn)
  tempCounter = tempCounter + 1
  local base = app.fs.tempPath or "."
  local name = string.format("%s-%d-%d%s", prefix, os.time(), tempCounter, ext)
  local path = app.fs.joinPath(base, name)
  local results = table.pack(xpcall(function()
    return fn(path)
  end, debug.traceback))
  os.remove(path)
  if not results[1] then
    error(results[2], 0)
  end
  return table.unpack(results, 2, results.n)
end

---Run a callback while capturing global print output and restoring print unconditionally.
---@param fn fun(lines: string[]) Callback receiving the live array of printed lines.
---@return string[] lines Captured print lines.
function H.capturePrint(fn)
  local lines = {}
  local previous = rawget(_G, "print")
  rawset(_G, "print", function(...)
    local parts = {}
    local count = select("#", ...)
    for i = 1, count do
      parts[i] = tostring(select(i, ...))
    end
    lines[#lines + 1] = table.concat(parts, "\t")
  end)
  local ok, err = xpcall(function()
    fn(lines)
  end, debug.traceback)
  rawset(_G, "print", previous)
  if not ok then
    error(err, 0)
  end
  return lines
end

---Temporarily replace a field on tbl and restore it unconditionally on return or error.
---@param tbl table Table to patch.
---@param key any Field key to patch.
---@param fake any Temporary value.
---@param fn fun(): any Callback executed with the patch active.
---@return any results Return values from fn.
function H.withPatch(tbl, key, fake, fn)
  local previous = rawget(tbl, key)
  rawset(tbl, key, fake)
  local results = table.pack(xpcall(fn, debug.traceback))
  rawset(tbl, key, previous)
  if not results[1] then
    error(results[2], 0)
  end
  return table.unpack(results, 2, results.n)
end

---Render one sprite frame into a fresh RGB Image.
---@param sprite Sprite Source sprite.
---@param frame Frame|integer Frame object or 1-based frame number.
---@return Image image Rendered RGB image.
function H.renderFrame(sprite, frame)
  local image = Image(sprite.width, sprite.height, ColorMode.RGB)
  image:drawSprite(sprite, frame)
  return image
end

---Advance the used-glyph scanner until its active task finishes.
---@param controller table Controller instance exposing `tickUsed` and `used`.
---@param maxTicks? integer Safety bound on tick iterations (defaults to 2000).
function H.drainUsed(controller, maxTicks)
  local limit = maxTicks or 2000
  local ticks = 0
  while controller.used and controller.used.task do
    ticks = ticks + 1
    assert(ticks <= limit, "used-glyph task did not finish within " .. limit .. " ticks")
    controller:tickUsed()
  end
end

---Emit the standardized host integration completion sentinel.
---@param name string Host suite name (matching the filename without `.lua`).
function H.pass(name)
  print("ASEMODE_HOST_OK " .. name)
end

return H
