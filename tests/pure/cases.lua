local JSON = require("src.portable.json")
local Codec = require("src.portable.codec")

local function decodeResult(text, limits)
  local result = Codec.decode(text, limits)
  if result.ok then
    result.warnings = JSON.array(result.warnings)
  end
  return result
end

local input = JSON.parse(io.read("*a"))

if JSON.isArray(input) then
  local results = JSON.array()
  for i, item in ipairs(input) do
    results[i] = decodeResult(item.text, item.limits)
  end
  print(JSON.stringify(results))
  return
end

local output = JSON.object()
local results = JSON.array()
for i, item in ipairs(input.decode or {}) do
  results[i] = decodeResult(item.text, item.limits)
end
output.decode = results

local encoded = JSON.array()
for i, item in ipairs(input.encode or {}) do
  local document = item.document
  local compact = Codec.encode(document, { pretty = false })
  local formatted = Codec.encode(document, { pretty = true })
  local entry = {
    name = item.name,
    compact = compact,
    formatted = formatted,
  }
  if compact.ok and formatted.ok then
    entry.compactDecoded = decodeResult(compact.text)
    entry.formattedDecoded = decodeResult(formatted.text)
    local limit = #compact.text
    entry.budgets = {
      limit = limit,
      compact = Codec.encode(document, { pretty = false, maxBytes = limit }),
      formatted = Codec.encode(document, { pretty = true, maxBytes = limit }),
      both = Codec.encode(document, { pretty = false, maxBytes = limit - 1 }),
    }
  end
  encoded[i] = entry
end
output.encode = encoded
print(JSON.stringify(output))
