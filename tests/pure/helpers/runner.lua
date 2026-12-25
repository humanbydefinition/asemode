-- Pure-Lua suite runner with filtering, order reversal, and global/module leak checks.
local T = require("tests.pure.helpers.assert")

local Runner = {}

---@class RunnerSuiteSpec
---@field name string Display/filter name for the suite.
---@field fn fun(test: fun(name: string, fn: fun()), T: table) Suite registration callback.

---@class RunnerOptions
---@field filter? string Plain substring filter for test names.
---@field suite? string Plain substring filter for suite names.
---@field reverse boolean Whether to reverse suite order and per-suite test order.
---@field checkLeaks boolean Whether to verify _G and package.loaded integrity.

---Parse CLI arguments passed to Runner.run.
---@param args? string[] Argument array (typically Lua's global arg).
---@return RunnerOptions opts Parsed runner options.
local function parseArgs(args)
  local opts = {
    filter = nil,
    suite = nil,
    reverse = false,
    checkLeaks = false,
  }
  local list = args or {}
  local i = 1
  while i <= #list do
    local flag = list[i]
    if flag == "--filter" then
      local value = list[i + 1]
      if value == nil then
        error("Missing value for --filter", 0)
      end
      opts.filter = value
      i = i + 2
    elseif flag == "--suite" then
      local value = list[i + 1]
      if value == nil then
        error("Missing value for --suite", 0)
      end
      opts.suite = value
      i = i + 2
    elseif flag == "--reverse" then
      opts.reverse = true
      i = i + 1
    elseif flag == "--check-leaks" then
      opts.checkLeaks = true
      i = i + 1
    else
      error("Unknown flag: " .. tostring(flag), 0)
    end
  end
  return opts
end

---Convert a suite file path into a Lua module name.
---@param path string File path such as "tests/pure/core/test-harness.lua".
---@return string moduleName Dot-delimited module name.
local function pathToModule(path)
  local mod = path:gsub("%.lua$", "")
  mod = mod:gsub("\\", "/")
  mod = mod:gsub("/", ".")
  return mod
end

---Compare two values treating NaN as equal to NaN for leak checks.
---@param a any First value.
---@param b any Second value.
---@return boolean same True when values are identical.
local function sameValue(a, b)
  if a == b then
    return true
  end
  return a ~= a and b ~= b
end

---Capture a shallow key-to-value snapshot of a table using pairs.
---@param tbl table Table to snapshot.
---@return table<any, any> snap Shallow snapshot.
local function snapshotTable(tbl)
  local snap = {}
  for k, v in pairs(tbl) do
    snap[k] = v
  end
  return snap
end

---Format a leak key deterministically for error output.
---@param key any Table key.
---@return string label Key label.
local function formatKey(key)
  if type(key) == "string" then
    return key
  end
  return tostring(key)
end

---Detect leaks in _G and pre-existing entries of package.loaded.
---@param beforeG table<any, any> Snapshot of _G before the step.
---@param beforeLoaded table<any, any> Snapshot of package.loaded before the step.
---@return string? message Formatted leak diagnostic, or nil when clean.
local function findLeaks(beforeG, beforeLoaded)
  local globalAdded = {}
  local globalChanged = {}
  local globalRemoved = {}
  local loadedChanged = {}
  local loadedRemoved = {}

  for k in pairs(_G) do
    if beforeG[k] == nil then
      globalAdded[#globalAdded + 1] = formatKey(k)
    end
  end
  for k, beforeVal in pairs(beforeG) do
    local currentVal = rawget(_G, k)
    if currentVal == nil then
      globalRemoved[#globalRemoved + 1] = formatKey(k)
    elseif not sameValue(currentVal, beforeVal) then
      globalChanged[#globalChanged + 1] = formatKey(k)
    end
  end
  for k, beforeVal in pairs(beforeLoaded) do
    local currentVal = rawget(package.loaded, k)
    if currentVal == nil then
      loadedRemoved[#loadedRemoved + 1] = formatKey(k)
    elseif not sameValue(currentVal, beforeVal) then
      loadedChanged[#loadedChanged + 1] = formatKey(k)
    end
  end

  local parts = {}
  local function appendGroup(label, keys)
    if #keys > 0 then
      table.sort(keys)
      parts[#parts + 1] = label .. ": " .. table.concat(keys, ", ")
    end
  end
  appendGroup("_G added", globalAdded)
  appendGroup("_G removed", globalRemoved)
  appendGroup("_G mutated", globalChanged)
  appendGroup("package.loaded removed", loadedRemoved)
  appendGroup("package.loaded mutated", loadedChanged)
  if #parts == 0 then
    return nil
  end
  return table.concat(parts, "; ")
end

---Return a shallow reversed copy of an array table.
---@generic V
---@param list V[] Input array.
---@return V[] reversed Reversed copy.
local function reverseList(list)
  local reversed = {}
  for i = #list, 1, -1 do
    reversed[#reversed + 1] = list[i]
  end
  return reversed
end

---Run pure-Lua suites and return the count of executed tests.
---@param suites (string|RunnerSuiteSpec)[] Ordered list of suite paths or specs.
---@param args? string[] CLI arguments (typically global arg).
---@return integer count Number of passing tests executed.
function Runner.run(suites, args)
  local opts = parseArgs(args)
  local orderedSuites = opts.reverse and reverseList(suites) or suites
  local matchedSuites = 0
  local selectedTests = {}

  local count = 0
  local runTest
  runTest = function(testEntry)
    local beforeG = opts.checkLeaks and snapshotTable(_G) or nil
    local beforeLoaded = opts.checkLeaks and snapshotTable(package.loaded) or nil
    local ok, err = xpcall(testEntry.fn, debug.traceback)
    if not ok then
      error("FAIL " .. testEntry.name .. ": " .. tostring(err), 0)
    end
    if opts.checkLeaks then
      local leak = findLeaks(beforeG, beforeLoaded)
      if leak then
        error("LEAK in test " .. testEntry.name .. ": " .. leak, 0)
      end
    end
    count = count + 1
    print("PASS " .. testEntry.name)
  end

  for _, entry in ipairs(orderedSuites) do
    local suiteName
    local suiteFn
    local isPath = type(entry) == "string"
    if isPath then
      suiteName = entry
    elseif
      type(entry) == "table"
      and type(entry.name) == "string"
      and type(entry.fn) == "function"
    then
      suiteName = entry.name
      suiteFn = entry.fn
    else
      error("Invalid suite entry: expected path string or { name, fn } table", 0)
    end

    if not opts.suite or suiteName:find(opts.suite, 1, true) then
      matchedSuites = matchedSuites + 1
      local beforeG = opts.checkLeaks and snapshotTable(_G) or nil
      local beforeLoaded = opts.checkLeaks and snapshotTable(package.loaded) or nil

      if isPath then
        local loaded = require(pathToModule(entry))
        if type(loaded) ~= "function" then
          error("Suite " .. suiteName .. " must return function(test, T)", 0)
        end
        suiteFn = loaded
      end

      local suiteTests = {}
      local function registerTest(name, testFn)
        if type(name) ~= "string" then
          error("Suite " .. suiteName .. " registered test with non-string name", 0)
        end
        if type(testFn) ~= "function" then
          error(
            "Suite " .. suiteName .. " registered test '" .. name .. "' with non-function body",
            0
          )
        end
        suiteTests[#suiteTests + 1] = { name = name, fn = testFn }
      end

      suiteFn(registerTest, T)

      if opts.checkLeaks then
        local leak = findLeaks(beforeG, beforeLoaded)
        if leak then
          error("LEAK in suite " .. suiteName .. ": " .. leak, 0)
        end
      end

      if opts.reverse then
        suiteTests = reverseList(suiteTests)
      end
      for _, testEntry in ipairs(suiteTests) do
        if not opts.filter or testEntry.name:find(opts.filter, 1, true) then
          selectedTests[#selectedTests + 1] = testEntry
        end
      end
    end
  end

  if opts.suite and matchedSuites == 0 then
    error("No suites matched --suite " .. string.format("%q", opts.suite), 0)
  end
  if opts.filter and #selectedTests == 0 then
    error("No tests matched --filter " .. string.format("%q", opts.filter), 0)
  end

  for _, testEntry in ipairs(selectedTests) do
    runTest(testEntry)
  end

  print("ASEMODE_PURE_OK " .. count)
  return count
end

return Runner
