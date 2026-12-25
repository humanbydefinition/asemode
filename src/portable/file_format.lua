-- Textmode Document filename choices and path normalization.
local M = {}

---@class AsemodeFileFormatChoice
---@field value 'textmode'|'textmode.json'
---@field label string
---@field suffix string
---@field pretty boolean

---@type AsemodeFileFormatChoice[]
local choices = {
  {
    value = "textmode",
    label = ".textmode (compact JSON)",
    suffix = ".textmode",
    pretty = false,
  },
  {
    value = "textmode.json",
    label = ".textmode.json (formatted JSON)",
    suffix = ".textmode.json",
    pretty = true,
  },
}

---@type table<string, AsemodeFileFormatChoice>
local byValue = {}
---@type table<string, AsemodeFileFormatChoice>
local byLabel = {}
for _, choice in ipairs(choices) do
  byValue[choice.value] = choice
  byLabel[choice.label] = choice
end

M.DEFAULT = "textmode"

---List the supported export file choices in display order.
---@return AsemodeFileFormatChoice[] list File format choice descriptors.
function M.choices()
  local result = {}
  for index, choice in ipairs(choices) do
    result[index] = {
      value = choice.value,
      label = choice.label,
      suffix = choice.suffix,
      pretty = choice.pretty,
    }
  end
  return result
end

---Resolve an internal file format value.
---@param value string Internal format value.
---@return AsemodeFileFormatChoice choice Matching choice descriptor.
function M.format(value)
  local choice = byValue[value or ""]
  if not choice then
    error("Unknown Textmode Document format: " .. tostring(value), 0)
  end
  return choice
end

---Resolve a file format from its dialog label.
---@param label string Dialog label.
---@return string? value Internal format value, or nil if unknown.
function M.fromLabel(label)
  return byLabel[label or ""] and byLabel[label].value or nil
end

---List the file format dialog labels in display order.
---@return string[] labels Dialog option labels.
function M.labels()
  local result = {}
  for index, choice in ipairs(choices) do
    result[index] = choice.label
  end
  return result
end

---Return the dialog label for a file format value.
---@param value string Internal format value.
---@return string label Dialog option label.
function M.label(value)
  return M.format(value).label
end

---Return the preferred filename suffix for a file format value.
---@param value string Internal format value.
---@return string suffix Dot-prefixed filename suffix.
function M.suffix(value)
  return M.format(value).suffix
end

---Check whether a file format writes formatted JSON.
---@param value string Internal format value.
---@return boolean pretty True for formatted JSON output.
function M.pretty(value)
  return M.format(value).pretty
end

---Normalize an export destination for the chosen file format.
---@param path string Candidate destination path.
---@param value string Internal format value.
---@param options? { isDirectory?: fun(path: string): boolean } Host directory check callback.
---@return string? normalized Normalized path, or nil on invalid input.
---@return string? problem User-facing validation message.
function M.normalize(path, value, options)
  local choice = M.format(value)
  if type(path) ~= "string" or path == "" then
    return nil, "Enter a file name."
  end

  local separator = path:match("^.*()[/\\]")
  local directory, filename = "", path
  if separator then
    directory, filename = path:sub(1, separator), path:sub(separator + 1)
  end

  if filename == "" or filename:match("^%s*$") or filename == "." or filename == ".." then
    return nil, "Enter a usable file name."
  end
  if options and options.isDirectory and options.isDirectory(path) then
    return nil, "Choose a file name, not an existing folder."
  end

  local lower = filename:lower()
  local recognized = {
    { suffix = ".textmode.json", compatible = "textmode.json" },
    { suffix = ".textmode", compatible = "textmode" },
    { suffix = ".json", compatible = "textmode.json" },
  }
  local match = nil
  for _, item in ipairs(recognized) do
    if #lower >= #item.suffix and lower:sub(-#item.suffix) == item.suffix then
      match = item
      break
    end
  end

  local resultFilename
  if match then
    local stem = filename:sub(1, #filename - #match.suffix)
    if stem == "" or stem:match("^%s*$") then
      return nil, "Enter a file name before the " .. match.suffix .. " suffix."
    end
    if match.compatible == choice.value then
      resultFilename = filename
    else
      resultFilename = stem .. choice.suffix
    end
  else
    resultFilename = filename .. choice.suffix
  end

  local normalized = directory .. resultFilename
  if options and options.isDirectory and options.isDirectory(normalized) then
    return nil, "Choose a file name, not an existing folder."
  end
  return normalized
end

return M
