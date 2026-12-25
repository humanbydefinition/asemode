local ranges = require("src.unicode.grapheme-break-ranges")
local M = {}

---Get the Unicode 17.0 Grapheme_Cluster_Break category of a scalar.
---@param cp integer Unicode scalar value.
---@return string category Grapheme break category.
local function category(cp)
  if cp >= 0xac00 and cp <= 0xd7a3 then
    return (cp - 0xac00) % 28 == 0 and "LV" or "LVT"
  end
  local low, high = 1, #ranges
  while low <= high do
    local middle = (low + high) // 2
    local range = ranges[middle]
    if cp < range[1] then
      high = middle - 1
    elseif cp > range[2] then
      low = middle + 1
    else
      return range[3]
    end
  end
  return "Other"
end

---Check whether UAX #29 joins the current pair before any previous join.
---@param left string Previous scalar's grapheme break category.
---@param right string Current scalar's grapheme break category.
---@return boolean joined True if the pair belongs to one cluster.
local function joins(left, right)
  if left == "CR" and right == "LF" then
    return true
  end
  if
    left == "Control"
    or left == "CR"
    or left == "LF"
    or right == "Control"
    or right == "CR"
    or right == "LF"
  then
    return false
  end
  -- GB9c and GB11 require a prior Extend or ZWJ join. The first RI pair satisfies GB12/13.
  return (left == "L" and (right == "L" or right == "V" or right == "LV" or right == "LVT"))
    or ((left == "LV" or left == "V") and (right == "V" or right == "T"))
    or ((left == "LVT" or left == "T") and right == "T")
    or right == "Extend"
    or right == "ZWJ"
    or right == "SpacingMark"
    or left == "Prepend"
    or (left == "Regional_Indicator" and right == "Regional_Indicator")
end

---Find the first scalar that joins a previous scalar into one grapheme cluster.
---@param text string Well-formed UTF-8.
---@return integer? offset Byte offset of the joining scalar, when present.
function M.firstJoin(text)
  local previous
  for offset, cp in utf8.codes(text) do
    local current = category(cp)
    if previous and joins(previous, current) then
      return offset
    end
    previous = current
  end
end

return M
