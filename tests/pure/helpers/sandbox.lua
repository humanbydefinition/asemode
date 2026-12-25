-- Hermetic environment, patch, temp-file, and print-capture helpers for pure-Lua tests.
local Host = require("tests.pure.helpers.host_fakes")

local Sandbox = {}

---Sentinel value used to explicitly clear a key to nil inside opts.globals or opts.modules.
Sandbox.NIL = {}

local HOST_ENUM_NAMES = {
  "ColorMode",
  "MouseButton",
  "TilemapMode",
  "TilesetMode",
  "RangeType",
  "BlendMode",
}

---@class SandboxEnvOptions
---@field hostDefaults? boolean Install baseline Aseprite fake globals from host_fakes.
---@field app? table Overrides merged into Host.fakeApp(opts.app) when hostDefaults is true and opts.globals.app is unset.
---@field globals? table<string, any> Globals applied after hostDefaults (use Sandbox.NIL to set a global to nil).
---@field modules? table<string, any> Module stubs installed into package.loaded (use Sandbox.NIL to clear to nil).
---@field reload? string[] Module names cleared from package.loaded before calling fn.

---Capture a shallow snapshot of a table.
---@param tbl table Table to snapshot.
---@return table<any, any> snap Shallow copy of key/value pairs.
local function snapshotTable(tbl)
  local snap = {}
  for k, v in pairs(tbl) do
    snap[k] = v
  end
  return snap
end

---Restore a table so its keys and values match a previously taken snapshot.
---@param tbl table Target table to restore.
---@param saved table<any, any> Snapshot created by snapshotTable.
---@param useRaw boolean When true, mutate via rawset.
local function restoreTable(tbl, saved, useRaw)
  for k in pairs(tbl) do
    if saved[k] == nil then
      if useRaw then
        rawset(tbl, k, nil)
      else
        tbl[k] = nil
      end
    end
  end
  for k, v in pairs(saved) do
    if useRaw then
      rawset(tbl, k, v)
    else
      tbl[k] = v
    end
  end
end

---Install baseline Aseprite host globals from tests.pure.helpers.host_fakes.
---@param appOverrides? table Overrides forwarded to Host.fakeApp.
---@param skipApp boolean When true, skip installing _G.app because opts.globals.app wins.
local function installHostDefaults(appOverrides, skipApp)
  if not skipApp then
    rawset(_G, "app", Host.fakeApp(appOverrides))
  end
  local constants = Host.constants()
  for _, name in ipairs(HOST_ENUM_NAMES) do
    rawset(_G, name, constants[name])
  end
  rawset(_G, "Rectangle", Host.Rectangle)
  rawset(_G, "Point", Host.Point)
  rawset(_G, "Grid", Host.Grid)
  rawset(_G, "Color", Host.Color)
  rawset(_G, "Selection", Host.fakeSelection)
  rawset(_G, "json", Host.fakeJson())
end

---Run a callback with isolated _G and package.loaded state, restoring both unconditionally.
---If both opts.app and opts.globals.app are provided, opts.globals.app wins.
---@param opts? SandboxEnvOptions Environment setup options.
---@param fn fun(): ... Callback to execute inside the sandbox.
---@return ... results Return values produced by fn.
function Sandbox.withEnv(opts, fn)
  local options = opts or {}
  local savedG = snapshotTable(_G)
  local savedLoaded = snapshotTable(package.loaded)

  local ok, results = pcall(function()
    if options.hostDefaults then
      local skipApp = options.globals ~= nil and options.globals.app ~= nil
      installHostDefaults(options.app, skipApp)
    end
    if options.globals then
      for k, v in pairs(options.globals) do
        if v == Sandbox.NIL then
          rawset(_G, k, nil)
        else
          rawset(_G, k, v)
        end
      end
    end
    if options.modules then
      for name, value in pairs(options.modules) do
        if value == Sandbox.NIL then
          package.loaded[name] = nil
        else
          package.loaded[name] = value
        end
      end
    end
    if options.reload then
      for _, name in ipairs(options.reload) do
        package.loaded[name] = nil
      end
    end
    return table.pack(xpcall(fn, debug.traceback))
  end)

  restoreTable(_G, savedG, true)
  restoreTable(package.loaded, savedLoaded, false)

  if not ok then
    error(results, 0)
  end
  if not results[1] then
    error(results[2], 0)
  end
  return table.unpack(results, 2, results.n)
end

---Temporarily replace a single raw field on a table and restore it unconditionally.
---@param tbl table Target table to patch.
---@param key any Raw key to replace.
---@param value any Temporary value to install.
---@param fn fun(): ... Callback to execute while patched.
---@return ... results Return values produced by fn.
function Sandbox.withPatch(tbl, key, value, fn)
  local prev = rawget(tbl, key)
  rawset(tbl, key, value)
  local results = table.pack(xpcall(fn, debug.traceback))
  rawset(tbl, key, prev)
  if not results[1] then
    error(results[2], 0)
  end
  return table.unpack(results, 2, results.n)
end

---Allocate a temporary file path and remove both placeholder and suffixed files on exit.
---@param suffix? string Optional suffix appended to the os.tmpname() base path.
---@param fn fun(path: string): ... Callback receiving the temporary file path.
---@return ... results Return values produced by fn.
function Sandbox.withTempFile(suffix, fn)
  local base = os.tmpname()
  local path = base
  if suffix and suffix ~= "" then
    path = base .. suffix
    os.remove(base)
  end
  local results = table.pack(xpcall(function()
    return fn(path)
  end, debug.traceback))
  os.remove(path)
  if path ~= base then
    os.remove(base)
  end
  if not results[1] then
    error(results[2], 0)
  end
  return table.unpack(results, 2, results.n)
end

---Capture print() output produced during fn into an array of tab-joined lines.
---@param fn fun(lines: string[]) Callback to execute while print is captured.
---@return string[] lines Captured print lines.
function Sandbox.capturePrint(fn)
  local lines = {}
  Sandbox.withPatch(_G, "print", function(...)
    local count = select("#", ...)
    local parts = {}
    for i = 1, count do
      parts[i] = tostring(select(i, ...))
    end
    lines[#lines + 1] = table.concat(parts, "\t")
  end, function()
    fn(lines)
  end)
  return lines
end

return Sandbox
