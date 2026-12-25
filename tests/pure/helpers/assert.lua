-- Shared pure-Lua assertion helpers with clear diagnostic messages.
local T = {}

local TYPE_ORDER = {
  number = 1,
  string = 2,
  boolean = 3,
  table = 4,
  ["function"] = 5,
  userdata = 6,
  thread = 7,
}

---Format a Lua value for failure messages.
---@param value any Value to format.
---@return string formatted Human-readable representation.
local function formatValue(value)
  if type(value) == "string" then
    return string.format("%q", value)
  end
  return tostring(value)
end

---Prepend an optional assertion message to a failure detail string.
---@param msg? string Optional caller context message.
---@param detail string Failure detail message.
---@return string combined Combined diagnostic text.
local function prefixMessage(msg, detail)
  if msg ~= nil then
    return tostring(msg) .. ": " .. detail
  end
  return detail
end

---Format a child key path appended to a root path like "$".
---@param path string Parent path.
---@param key any Table key.
---@return string childPath Formatted child path.
local function formatPath(path, key)
  if type(key) == "string" and key:match("^[A-Za-z_][A-Za-z0-9_]*$") then
    return path .. "." .. key
  end
  if type(key) == "number" or type(key) == "boolean" then
    return path .. "[" .. tostring(key) .. "]"
  end
  if type(key) == "string" then
    return path .. "[" .. string.format("%q", key) .. "]"
  end
  return path .. "[" .. tostring(key) .. "]"
end

---Collect and deterministically sort all raw keys from a table.
---@param tbl table Source table.
---@return any[] keys Sorted list of keys.
local function sortedKeys(tbl)
  local keys = {}
  for k in next, tbl do
    keys[#keys + 1] = k
  end
  table.sort(keys, function(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then
      return (TYPE_ORDER[ta] or 99) < (TYPE_ORDER[tb] or 99)
    end
    if ta == "number" or ta == "string" then
      return a < b
    end
    if ta == "boolean" then
      return not a and b
    end
    return tostring(a) < tostring(b)
  end)
  return keys
end

---Recursively compare two values and return the first key-path mismatch.
---@param actual any Actual value.
---@param expected any Expected value.
---@param path string Current key path.
---@param seen table<table, table<table, boolean>> Visited table pair map for cycle safety.
---@return string? diff First mismatch description, or nil when equal.
local function findDiff(actual, expected, path, seen)
  local ta, te = type(actual), type(expected)
  if ta ~= te then
    return string.format(
      "%s: expected %s (%s), got %s (%s)",
      path,
      formatValue(expected),
      te,
      formatValue(actual),
      ta
    )
  end
  if ta ~= "table" then
    if actual ~= expected then
      return string.format(
        "%s: expected %s, got %s",
        path,
        formatValue(expected),
        formatValue(actual)
      )
    end
    return nil
  end
  if actual == expected then
    return nil
  end
  local bucket = seen[actual]
  if bucket and bucket[expected] then
    return nil
  end
  if not bucket then
    bucket = {}
    seen[actual] = bucket
  end
  bucket[expected] = true

  for _, key in ipairs(sortedKeys(expected)) do
    local diff = findDiff(rawget(actual, key), rawget(expected, key), formatPath(path, key), seen)
    if diff then
      return diff
    end
  end
  for _, key in ipairs(sortedKeys(actual)) do
    if rawget(expected, key) == nil then
      return string.format(
        "%s: expected nil, got %s",
        formatPath(path, key),
        formatValue(rawget(actual, key))
      )
    end
  end
  return nil
end

---Assert that actual equals expected using ==.
---@param actual any Actual value.
---@param expected any Expected value.
---@param msg? string Optional context message.
function T.eq(actual, expected, msg)
  if actual ~= expected then
    error(
      prefixMessage(
        msg,
        string.format("expected %s, got %s", formatValue(expected), formatValue(actual))
      ),
      2
    )
  end
end

---Assert that actual does not equal unexpected using ~=.
---@param actual any Actual value.
---@param unexpected any Value that actual must not equal.
---@param msg? string Optional context message.
function T.neq(actual, unexpected, msg)
  if actual == unexpected then
    error(
      prefixMessage(
        msg,
        string.format("expected value ~= %s, got %s", formatValue(unexpected), formatValue(actual))
      ),
      2
    )
  end
end

---Assert that value is truthy and return it.
---@generic V
---@param value V Value to check.
---@param msg? string Optional context message.
---@return V value The verified truthy value.
function T.truthy(value, msg)
  if not value then
    error(prefixMessage(msg, "expected truthy value, got " .. formatValue(value)), 2)
  end
  return value
end

---Assert that value is falsy (nil or false).
---@param value any Value to check.
---@param msg? string Optional context message.
function T.falsy(value, msg)
  if value then
    error(prefixMessage(msg, "expected falsy value, got " .. formatValue(value)), 2)
  end
end

---Assert structural equality between two values or tables with cycle safety.
---@param actual any Actual value or table.
---@param expected any Expected value or table.
---@param msg? string Optional context message.
function T.deepEq(actual, expected, msg)
  local diff = findDiff(actual, expected, "$", {})
  if diff then
    error(prefixMessage(msg, diff), 2)
  end
end

---Assert that a string contains a plain substring.
---@param haystack string String to search.
---@param needle string Plain substring to find.
---@param msg? string Optional context message.
function T.contains(haystack, needle, msg)
  if type(haystack) ~= "string" then
    error(prefixMessage(msg, "expected string haystack, got " .. type(haystack)), 2)
  end
  if type(needle) ~= "string" then
    error(prefixMessage(msg, "expected string needle, got " .. type(needle)), 2)
  end
  if not haystack:find(needle, 1, true) then
    error(
      prefixMessage(
        msg,
        string.format("expected %s to contain %s", formatValue(haystack), formatValue(needle))
      ),
      2
    )
  end
end

---Assert that a string matches a Lua pattern.
---@param str string String to test.
---@param pattern string Lua pattern.
---@param msg? string Optional context message.
function T.matches(str, pattern, msg)
  if type(str) ~= "string" then
    error(prefixMessage(msg, "expected string value, got " .. type(str)), 2)
  end
  if type(pattern) ~= "string" then
    error(prefixMessage(msg, "expected string pattern, got " .. type(pattern)), 2)
  end
  if not str:match(pattern) then
    error(
      prefixMessage(
        msg,
        string.format("expected %s to match pattern %s", formatValue(str), formatValue(pattern))
      ),
      2
    )
  end
end

---Assert that a function raises an error and optionally contains a plain substring.
---@param fn fun() Function expected to throw.
---@param pattern? string Optional plain substring expected in the error text.
---@param msg? string Optional context message.
---@return string errText Stringified error raised by fn.
function T.throws(fn, pattern, msg)
  if type(fn) ~= "function" then
    error(prefixMessage(msg, "expected function, got " .. type(fn)), 2)
  end
  local ok, err = pcall(fn)
  if ok then
    error(prefixMessage(msg, "expected function to throw an error"), 2)
  end
  local text = tostring(err)
  if pattern ~= nil then
    if type(pattern) ~= "string" then
      error(prefixMessage(msg, "expected string pattern, got " .. type(pattern)), 2)
    end
    if not text:find(pattern, 1, true) then
      error(
        prefixMessage(
          msg,
          string.format("expected error %s to contain %s", formatValue(text), formatValue(pattern))
        ),
        2
      )
    end
  end
  return text
end

---Assert that two numbers are within eps (default 1e-6) of each other.
---@param actual number Actual number.
---@param expected number Expected number.
---@param eps? number Maximum allowed absolute difference.
---@param msg? string Optional context message.
function T.near(actual, expected, eps, msg)
  if type(actual) ~= "number" then
    error(prefixMessage(msg, "expected number actual, got " .. type(actual)), 2)
  end
  if type(expected) ~= "number" then
    error(prefixMessage(msg, "expected number expected, got " .. type(expected)), 2)
  end
  local tol = eps or 1e-6
  if type(tol) ~= "number" or tol < 0 then
    error(prefixMessage(msg, "expected non-negative number tolerance, got " .. formatValue(tol)), 2)
  end
  local diff = math.abs(actual - expected)
  if not (diff <= tol) then
    error(
      prefixMessage(
        msg,
        string.format(
          "expected %s +/- %s, got %s (diff %s)",
          formatValue(expected),
          formatValue(tol),
          formatValue(actual),
          formatValue(diff)
        )
      ),
      2
    )
  end
end

return T
