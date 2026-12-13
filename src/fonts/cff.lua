-- OpenType CFF ("CFF ") outline backend. Parses the CFF INDEX/DICT
-- structures and interprets Type 2 charstrings into the same segment
-- contours the TrueType backend produces. Concepts follow Adobe TN5177
-- and the reference behavior of fontTools; every read is bounds checked
-- and execution is step, stack, depth, and call limited.
local U = require("src.core.util")
local M = {}

local MAX_STEPS = 100000
local MAX_STACK = 193
local MAX_DEPTH = 32

---Extract a byte slice from a table reader.
---@param reader table Bounded reader over the font data.
---@param offset integer 0-based offset within the reader slice.
---@param length integer Slice length in bytes.
---@return string bytes Copied slice bytes.
local function bytes(reader, offset, length)
  local at = reader:at(offset, length)
  return reader.data:sub(at, at + length - 1)
end

---Parse a CFF INDEX at an offset.
---@param reader table Bounded reader over the CFF table data.
---@param offset integer 0-based INDEX offset within the reader slice.
---@return string[] items INDEX entry byte strings.
---@return integer nextOffset 0-based offset just past the INDEX.
function M.parseIndex(reader, offset)
  local count = reader:u16(offset)
  if count == 0 then
    return {}, offset + 2
  end
  local offSize = reader:u8(offset + 2)
  U.check(offSize >= 1 and offSize <= 4, "Invalid CFF INDEX offset size")
  local offsets = {}
  local pos = offset + 3
  for i = 0, count do
    local value = 0
    for _ = 1, offSize do
      value = value * 256 + reader:u8(pos)
      pos = pos + 1
    end
    offsets[i] = value
  end
  U.check(offsets[0] >= 1, "Invalid CFF INDEX offsets")
  local items = {}
  for i = 1, count do
    U.check(offsets[i] >= offsets[i - 1], "Invalid CFF INDEX offsets")
    items[i] = bytes(reader, pos + offsets[i - 1] - 1, offsets[i] - offsets[i - 1])
  end
  return items, pos + offsets[count] - 1
end

---Decode one CFF number from a byte string.
---@param data string Bytes to decode from.
---@param pos integer 1-based position of the number's first byte.
---@return number value Decoded number.
---@return integer nextPos 1-based position just past the number.
local function dictNumber(data, pos)
  local b = data:byte(pos)
  U.check(b ~= nil, "Truncated CFF DICT")
  if b >= 32 and b <= 246 then
    return b - 139, pos + 1
  elseif b >= 247 and b <= 250 then
    local b2 = data:byte(pos + 1)
    U.check(b2 ~= nil, "Truncated CFF DICT number")
    return (b - 247) * 256 + b2 + 108, pos + 2
  elseif b >= 251 and b <= 254 then
    local b2 = data:byte(pos + 1)
    U.check(b2 ~= nil, "Truncated CFF DICT number")
    return -(b - 251) * 256 - b2 - 108, pos + 2
  elseif b == 28 then
    U.check(pos + 2 <= #data, "Truncated CFF DICT number")
    return string.unpack(">i2", data, pos + 1), pos + 3
  elseif b == 29 then
    U.check(pos + 4 <= #data, "Truncated CFF DICT number")
    return string.unpack(">i4", data, pos + 1), pos + 5
  elseif b == 30 then
    local parts = {}
    pos = pos + 1
    while true do
      local byte = data:byte(pos)
      U.check(byte ~= nil, "Truncated CFF DICT number")
      pos = pos + 1
      for _, nibble in ipairs({ byte // 16, byte % 16 }) do
        if nibble == 15 then
          local value = tonumber(table.concat(parts))
          U.check(value ~= nil, "Invalid CFF DICT real number")
          return value, pos
        elseif nibble <= 9 then
          parts[#parts + 1] = tostring(nibble)
        elseif nibble == 10 then
          parts[#parts + 1] = "."
        elseif nibble == 11 then
          parts[#parts + 1] = "E"
        elseif nibble == 12 then
          parts[#parts + 1] = "E-"
        elseif nibble == 14 then
          parts[#parts + 1] = "-"
        else
          error("Invalid CFF DICT real number", 2)
        end
      end
    end
  elseif b == 255 then
    U.check(pos + 4 <= #data, "Truncated CFF DICT number")
    return string.unpack(">i4", data, pos + 1) / 65536, pos + 5
  end
  error("Invalid CFF DICT operand byte " .. tostring(b), 2)
end

---Parse a CFF DICT byte string into operator operands.
---@param data string DICT bytes.
---@return table dict Operands keyed by operator (integer, or "12:n" for escapes).
function M.parseDict(data)
  local dict, stack, pos = {}, {}, 1
  while pos <= #data do
    local b = data:byte(pos)
    if b == 12 then
      local esc = data:byte(pos + 1)
      U.check(esc ~= nil, "Truncated CFF DICT operator")
      dict["12:" .. esc] = stack
      stack = {}
      pos = pos + 2
    elseif b < 22 then
      dict[b] = stack
      stack = {}
      pos = pos + 1
    elseif b >= 28 then
      local value
      value, pos = dictNumber(data, pos)
      stack[#stack + 1] = value
    else
      error("Invalid CFF DICT operator byte " .. tostring(b), 2)
    end
  end
  return dict
end

---Read the first operand of a DICT operator.
---@param dict table Parsed DICT.
---@param key integer|string Operator key.
---@param fallback? number Value when the operator is absent.
---@return number? value First operand, or nil.
local function operand(dict, key, fallback)
  local values = dict[key]
  if not values then
    return fallback
  end
  return values[1]
end

---Select the subr bias for an INDEX of the given size.
---@param count integer Number of subrs.
---@return integer bias Operand bias added to encoded subr numbers.
local function bias(count)
  if count < 1240 then
    return 107
  elseif count < 33900 then
    return 1131
  end
  return 32768
end

---Parse one Private DICT and its local subrs.
---@param reader table Bounded reader over the CFF table data.
---@param size integer Private DICT size in bytes.
---@param offset integer Private DICT offset within the CFF table.
---@return table private Parsed private dict with subrs and widths.
local function parsePrivate(reader, size, offset)
  U.check(size > 0 and offset >= 0, "Invalid CFF Private DICT")
  local dict = M.parseDict(bytes(reader, offset, size))
  local subrs = {}
  local subrsOffset = operand(dict, 19)
  if subrsOffset ~= nil then
    U.check(subrsOffset == math.floor(subrsOffset) and subrsOffset >= 0, "Invalid CFF Subrs offset")
    subrs = M.parseIndex(reader, offset + subrsOffset)
  end
  return {
    subrs = subrs,
    defaultWidthX = operand(dict, 20, 0),
    nominalWidthX = operand(dict, 21, 0),
  }
end

---Parse an FDSelect table into a glyph-to-Font-DICT index array.
---@param reader table Bounded reader over the CFF table data.
---@param offset integer FDSelect offset within the CFF table.
---@param glyphCount integer Number of glyphs.
---@return integer[] select Font DICT index per glyph (0-based glyph keys).
local function parseFdSelect(reader, offset, glyphCount)
  local format = reader:u8(offset)
  local select = {}
  if format == 0 then
    for gid = 0, glyphCount - 1 do
      select[gid] = reader:u8(offset + 1 + gid)
    end
  elseif format == 3 then
    local ranges = reader:u16(offset + 1)
    local first = reader:u16(offset + 3)
    U.check(first == 0, "Invalid CFF FDSelect range")
    for i = 0, ranges - 1 do
      local pos = offset + 3 + i * 3
      local finish = reader:u16(pos + 3)
      local fd = reader:u8(pos + 2)
      U.check(finish >= first and finish <= glyphCount, "Invalid CFF FDSelect range")
      for gid = first, finish - 1 do
        select[gid] = fd
      end
      first = finish
    end
    U.check(first == glyphCount, "Invalid CFF FDSelect range")
  else
    error("Unsupported CFF FDSelect format " .. tostring(format), 2)
  end
  return select
end

---Attach the CFF outline reader to a font record.
---@param font table Font record with advances and glyphCount set.
---@param tables table Table readers keyed by tag.
function M.attach(font, tables)
  local reader = tables["CFF "]
  U.check(reader:u8(0) == 1, "Unsupported CFF major version; use a CFF (not CFF2) font")
  local headerSize = reader:u8(2)
  U.check(headerSize >= 4 and headerSize <= reader.length, "Invalid CFF header")
  local pos = headerSize
  local _, afterName = M.parseIndex(reader, pos)
  local topDicts
  topDicts, pos = M.parseIndex(reader, afterName)
  U.check(#topDicts == 1, "Invalid CFF Top DICT INDEX")
  local _, afterString = M.parseIndex(reader, pos)
  local globalSubrs = M.parseIndex(reader, afterString)
  local top = M.parseDict(topDicts[1])
  local charstringType = operand(top, "12:6", 2)
  U.check(charstringType == 2, "Unsupported CFF CharstringType; use Type 2 charstrings")
  local charStringsOffset = operand(top, 17)
  U.check(
    charStringsOffset ~= nil and charStringsOffset == math.floor(charStringsOffset),
    "Missing CFF CharStrings"
  )
  local charStrings = M.parseIndex(reader, charStringsOffset)
  U.check(#charStrings == font.glyphCount, "CFF CharStrings count does not match glyph count")
  local charsetOffset = operand(top, 15, 0)
  if charsetOffset ~= nil and charsetOffset > 2 then
    reader:at(charsetOffset, 1)
  end

  local fds, fdSelect = {}, nil
  if operand(top, "12:36") ~= nil then
    local fdArray = M.parseIndex(reader, operand(top, "12:36"))
    U.check(#fdArray > 0, "Invalid CFF FDArray")
    for i, fdDictBytes in ipairs(fdArray) do
      local fdDict = M.parseDict(fdDictBytes)
      local private = fdDict[18]
      U.check(private and #private >= 2, "Missing CFF Font DICT Private")
      fds[i] = { private = parsePrivate(reader, private[1], private[2]) }
    end
    local fdSelectOffset = operand(top, "12:37")
    U.check(fdSelectOffset ~= nil, "Missing CFF FDSelect")
    fdSelect = parseFdSelect(reader, fdSelectOffset, font.glyphCount)
  else
    local private = top[18]
    U.check(private and #private >= 2, "Missing CFF Private DICT")
    fds[1] = { private = parsePrivate(reader, private[1], private[2]) }
  end

  ---Decode one Type 2 charstring number.
  ---@param data string Charstring bytes.
  ---@param pos integer 1-based position of the first byte.
  ---@return number value Decoded number.
  ---@return integer nextPos Position just past the number.
  local function charstringNumber(data, pos)
    local b = data:byte(pos)
    if b >= 32 and b <= 246 then
      return b - 139, pos + 1
    elseif b >= 247 and b <= 250 then
      U.check(pos + 1 <= #data, "Truncated charstring")
      return (b - 247) * 256 + data:byte(pos + 1) + 108, pos + 2
    elseif b >= 251 and b <= 254 then
      U.check(pos + 1 <= #data, "Truncated charstring")
      return -(b - 251) * 256 - data:byte(pos + 1) - 108, pos + 2
    elseif b == 28 then
      U.check(pos + 2 <= #data, "Truncated charstring")
      return string.unpack(">i2", data, pos + 1), pos + 3
    elseif b == 29 then
      U.check(pos + 4 <= #data, "Truncated charstring")
      return string.unpack(">i4", data, pos + 1), pos + 5
    elseif b == 30 then
      local parts = {}
      pos = pos + 1
      while true do
        U.check(pos <= #data, "Truncated charstring")
        local byte = data:byte(pos)
        pos = pos + 1
        for _, nibble in ipairs({ byte // 16, byte % 16 }) do
          if nibble == 15 then
            local value = tonumber(table.concat(parts))
            U.check(value ~= nil, "Invalid charstring real number")
            return value, pos
          elseif nibble <= 9 then
            parts[#parts + 1] = tostring(nibble)
          elseif nibble == 10 then
            parts[#parts + 1] = "."
          elseif nibble == 11 then
            parts[#parts + 1] = "E"
          elseif nibble == 12 then
            parts[#parts + 1] = "E-"
          elseif nibble == 14 then
            parts[#parts + 1] = "-"
          else
            error("Invalid charstring real number", 2)
          end
        end
      end
    elseif b == 255 then
      U.check(pos + 4 <= #data, "Truncated charstring")
      return string.unpack(">i4", data, pos + 1) / 65536, pos + 5
    end
    error("Invalid charstring byte " .. tostring(b), 2)
  end

  ---Execute one glyph charstring into segment contours.
  ---@param gid integer Glyph ID to execute.
  ---@return table glyph Segment outline with bounds and charstring width.
  local function executeGlyph(gid)
    local fdIndex = fdSelect and fdSelect[gid] or 0
    local fd = fds[fdIndex + 1]
    U.check(fd ~= nil, "Invalid CFF FDSelect glyph reference")
    local private = fd.private
    local state = {
      stack = {},
      transient = {},
      contours = {},
      contour = nil,
      cx = 0,
      cy = 0,
      sawMove = false,
      hintCount = 0,
      hintMaskBytes = nil,
      widthChecked = false,
      width = nil,
      steps = 0,
      ended = false,
      active = {},
    }
    local xMin, xMax, yMin, yMax = math.huge, -math.huge, math.huge, -math.huge
    local hasBounds = false

    ---Track a point or control point for glyph bounds.
    ---@param x number X coordinate.
    ---@param y number Y coordinate.
    local function track(x, y)
      hasBounds = true
      xMin, xMax = math.min(xMin, x), math.max(xMax, x)
      yMin, yMax = math.min(yMin, y), math.max(yMax, y)
    end

    ---Push a value onto the operand stack.
    ---@param value number Operand value.
    local function push(value)
      U.check(#state.stack < MAX_STACK, "Charstring operand stack overflow")
      state.stack[#state.stack + 1] = value
    end

    ---Pop one operand from the stack.
    ---@return number value Popped operand.
    local function pop()
      local value = state.stack[#state.stack]
      U.check(value ~= nil, "Charstring stack underflow")
      state.stack[#state.stack] = nil
      return value
    end

    ---Pop and return all operands, clearing the stack.
    ---@return number[] args Remaining operands.
    local function popAll()
      local args = state.stack
      state.stack = {}
      return args
    end

    ---Pop all operands, consuming the optional leading width operand once.
    ---@param evenOdd integer 0, or 1 for single-operand moveto operators.
    ---@return number[] args Operands without the width value.
    local function popAllWidth(evenOdd)
      local args = popAll()
      if not state.widthChecked then
        state.widthChecked = true
        if (#args % 2) ~= evenOdd then
          U.check(#args >= 1, "Invalid charstring width operand")
          state.width = private.nominalWidthX + args[1]
          table.remove(args, 1)
        else
          state.width = private.defaultWidthX
        end
      end
      return args
    end

    ---Begin a new contour at an absolute point.
    ---@param x number Absolute x coordinate.
    ---@param y number Absolute y coordinate.
    local function moveTo(x, y)
      state.contour = { { op = "M", x = x, y = y } }
      state.contours[#state.contours + 1] = state.contour
      state.cx, state.cy = x, y
      state.sawMove = true
      track(x, y)
    end

    ---Ensure a contour exists, starting at the current point when needed.
    local function ensureContour()
      if not state.contour then
        moveTo(state.cx, state.cy)
      end
    end

    ---Append a relative line segment.
    ---@param dx number Relative x delta.
    ---@param dy number Relative y delta.
    local function lineRel(dx, dy)
      ensureContour()
      state.cx, state.cy = state.cx + dx, state.cy + dy
      state.contour[#state.contour + 1] = { op = "L", x = state.cx, y = state.cy }
      track(state.cx, state.cy)
    end

    ---Append a relative cubic segment from six deltas.
    ---@param dx1 number First control x delta.
    ---@param dy1 number First control y delta.
    ---@param dx2 number Second control x delta.
    ---@param dy2 number Second control y delta.
    ---@param dx3 number Endpoint x delta.
    ---@param dy3 number Endpoint y delta.
    local function curveRel(dx1, dy1, dx2, dy2, dx3, dy3)
      ensureContour()
      local x1, y1 = state.cx + dx1, state.cy + dy1
      local x2, y2 = x1 + dx2, y1 + dy2
      local x3, y3 = x2 + dx3, y2 + dy3
      state.contour[#state.contour + 1] =
        { op = "C", x1 = x1, y1 = y1, x2 = x2, y2 = y2, x = x3, y = y3 }
      track(x1, y1)
      track(x2, y2)
      track(x3, y3)
      state.cx, state.cy = x3, y3
    end

    ---Check an operand count range for a path operator.
    ---@param args number[] Operands.
    ---@param name string Operator name for errors.
    ---@param min integer Minimum operand count.
    local function checkOperands(args, name, min)
      U.check(#args >= min, "Invalid operands for " .. name .. " charstring operator")
    end

    local execute

    ---Execute a subr call by index into a subr INDEX.
    ---@param subrs string[] Subroutine byte strings.
    ---@param indexValue number Encoded subr number operand.
    ---@param depth integer Current call depth.
    ---@param label string "local" or "global" for cycle tracking.
    local function callSubr(subrs, indexValue, depth, label)
      U.check(indexValue == math.floor(indexValue), "Invalid charstring subr index")
      local index = indexValue + bias(#subrs)
      U.check(index >= 0 and index < #subrs, "Charstring subr index out of range")
      local key = label .. ":" .. index
      U.check(not state.active[key], "Cyclic charstring subr call")
      U.check(depth < MAX_DEPTH, "Charstring subr nesting too deep")
      state.active[key] = true
      execute(subrs[index + 1], depth + 1)
      state.active[key] = nil
    end

    ---Execute one charstring byte stream.
    ---@param data string Charstring bytes.
    ---@param depth integer Current call depth (0 at top level).
    execute = function(data, depth)
      local pos = 1
      while pos <= #data and not state.ended do
        state.steps = state.steps + 1
        U.check(state.steps <= MAX_STEPS, "Charstring execution step limit exceeded")
        local b = data:byte(pos)
        pos = pos + 1
        if b == 28 or b >= 32 then
          local value
          value, pos = charstringNumber(data, pos - 1)
          push(value)
        elseif b == 12 then
          local esc = data:byte(pos)
          U.check(esc ~= nil, "Truncated charstring operator")
          pos = pos + 1
          if esc == 0 then
            -- dotsection: deprecated, ignore.
          elseif esc == 3 then
            local second, first = pop(), pop()
            push(first ~= 0 and second ~= 0 and 1 or 0)
          elseif esc == 4 then
            local second, first = pop(), pop()
            push((first ~= 0 or second ~= 0) and 1 or 0)
          elseif esc == 5 then
            push(pop() ~= 0 and 0 or 1)
          elseif esc == 8 or esc == 20 then
            local index, value = pop(), pop()
            state.transient[index] = value
          elseif esc == 9 then
            push(math.abs(pop()))
          elseif esc == 10 then
            local second, first = pop(), pop()
            push(first + second)
          elseif esc == 11 then
            local second, first = pop(), pop()
            push(first - second)
          elseif esc == 12 then
            local divisor, dividend = pop(), pop()
            U.check(divisor ~= 0, "Charstring division by zero")
            push(dividend / divisor)
          elseif esc == 13 or esc == 21 then
            push(state.transient[pop()] or 0)
          elseif esc == 14 then
            push(-pop())
          elseif esc == 15 then
            local second, first = pop(), pop()
            push(first == second and 1 or 0)
          elseif esc == 18 then
            pop()
          elseif esc == 22 then
            local chooser, second, first = pop(), pop(), pop()
            push(chooser ~= 0 and second or first)
          elseif esc == 23 then
            error("Random charstring operator is not supported", 2)
          elseif esc == 24 then
            local second, first = pop(), pop()
            push(first * second)
          elseif esc == 26 then
            local value = pop()
            U.check(value >= 0, "Charstring sqrt of a negative number")
            push(math.sqrt(value))
          elseif esc == 27 then
            local value = pop()
            push(value)
            push(value)
          elseif esc == 28 then
            local second, first = pop(), pop()
            push(second)
            push(first)
          elseif esc == 29 then
            local n = pop()
            U.check(n == math.floor(n) and n >= 1 and n <= #state.stack, "Invalid charstring index")
            push(state.stack[#state.stack - n + 1])
          elseif esc == 30 then
            local n, shift = pop(), pop()
            U.check(
              n == math.floor(n) and shift == math.floor(shift) and n >= 1 and n <= #state.stack,
              "Invalid charstring roll"
            )
            local top = {}
            for i = 1, n do
              top[i] = state.stack[#state.stack - n + i]
            end
            for i = 1, n do
              state.stack[#state.stack - n + i] = top[((i - 1 - shift) % n) + 1]
            end
          elseif esc == 34 then
            local args = popAll()
            U.check(#args == 7, "Invalid operands for hflex charstring operator")
            curveRel(args[1], 0, args[2], args[3], args[4], 0)
            curveRel(args[5], 0, args[6], -args[3], args[7], 0)
          elseif esc == 35 then
            local args = popAll()
            U.check(#args == 13, "Invalid operands for flex charstring operator")
            curveRel(args[1], args[2], args[3], args[4], args[5], args[6])
            curveRel(args[7], args[8], args[9], args[10], args[11], args[12])
          elseif esc == 36 then
            local args = popAll()
            U.check(#args == 9, "Invalid operands for hflex1 charstring operator")
            curveRel(args[1], args[2], args[3], args[4], args[5], 0)
            curveRel(args[6], 0, args[7], args[8], args[9], -(args[2] + args[4] + args[8]))
          elseif esc == 37 then
            local args = popAll()
            U.check(#args == 11, "Invalid operands for flex1 charstring operator")
            local dx = args[1] + args[3] + args[5] + args[7] + args[9]
            local dy = args[2] + args[4] + args[6] + args[8] + args[10]
            local dx6, dy6
            if math.abs(dx) > math.abs(dy) then
              dx6, dy6 = args[11], -dy
            else
              dx6, dy6 = -dx, args[11]
            end
            curveRel(args[1], args[2], args[3], args[4], args[5], args[6])
            curveRel(args[7], args[8], args[9], args[10], dx6, dy6)
          else
            error("Unsupported charstring operator 12 " .. tostring(esc), 2)
          end
        elseif b == 1 or b == 3 or b == 18 or b == 23 then
          local args = popAllWidth(0)
          U.check(#args % 2 == 0, "Invalid charstring stem operands")
          state.hintCount = state.hintCount + #args // 2
        elseif b == 19 or b == 20 then
          if state.hintMaskBytes == nil then
            local args = popAllWidth(0)
            U.check(#args % 2 == 0, "Invalid charstring stem operands")
            state.hintCount = state.hintCount + #args // 2
            state.hintMaskBytes = math.ceil(state.hintCount / 8)
          else
            popAll()
          end
          pos = pos + state.hintMaskBytes
          U.check(pos - 1 <= #data, "Truncated charstring hint mask")
        elseif b == 4 or b == 22 then
          local args = popAllWidth(1)
          U.check(#args == 1, "Invalid operands for moveto charstring operator")
          state.contour = nil
          if b == 4 then
            moveTo(state.cx, state.cy + args[1])
          else
            moveTo(state.cx + args[1], state.cy)
          end
        elseif b == 21 then
          local args = popAllWidth(0)
          U.check(#args == 2, "Invalid operands for rmoveto charstring operator")
          state.contour = nil
          moveTo(state.cx + args[1], state.cy + args[2])
        elseif b == 5 then
          local args = popAll()
          U.check(#args >= 2 and #args % 2 == 0, "Invalid operands for rlineto charstring operator")
          for i = 1, #args, 2 do
            lineRel(args[i], args[i + 1])
          end
        elseif b == 6 or b == 7 then
          local args = popAll()
          checkOperands(args, b == 6 and "hlineto" or "vlineto", 1)
          for i, value in ipairs(args) do
            local horizontalFirst = (i % 2 == 1) == (b == 6)
            lineRel(horizontalFirst and value or 0, horizontalFirst and 0 or value)
          end
        elseif b == 8 then
          local args = popAll()
          U.check(
            #args >= 6 and #args % 6 == 0,
            "Invalid operands for rrcurveto charstring operator"
          )
          for i = 1, #args, 6 do
            curveRel(args[i], args[i + 1], args[i + 2], args[i + 3], args[i + 4], args[i + 5])
          end
        elseif b == 24 then
          local args = popAll()
          U.check(
            #args >= 8 and #args % 6 == 2,
            "Invalid operands for rcurveline charstring operator"
          )
          for i = 1, #args - 2, 6 do
            curveRel(args[i], args[i + 1], args[i + 2], args[i + 3], args[i + 4], args[i + 5])
          end
          lineRel(args[#args - 1], args[#args])
        elseif b == 25 then
          local args = popAll()
          U.check(
            #args >= 8 and #args % 2 == 0,
            "Invalid operands for rlinecurve charstring operator"
          )
          for i = 1, #args - 6, 2 do
            lineRel(args[i], args[i + 1])
          end
          local o = #args - 5
          curveRel(args[o], args[o + 1], args[o + 2], args[o + 3], args[o + 4], args[o + 5])
        elseif b == 26 or b == 27 then
          local args = popAll()
          local name = b == 26 and "vvcurveto" or "hhcurveto"
          U.check(
            #args >= 4 and #args % 4 <= 1,
            "Invalid operands for " .. name .. " charstring operator"
          )
          local extra = 0
          local first = 1
          if #args % 2 == 1 then
            extra = args[1]
            first = 2
          end
          for i = first, #args, 4 do
            if b == 26 then
              curveRel(extra, args[i], args[i + 1], args[i + 2], 0, args[i + 3])
            else
              curveRel(args[i], extra, args[i + 1], args[i + 2], args[i + 3], 0)
            end
            extra = 0
          end
        elseif b == 30 or b == 31 then
          local args = popAll()
          local name = b == 30 and "vhcurveto" or "hvcurveto"
          U.check(
            #args >= 4 and (#args % 8 == 0 or #args % 8 == 1 or #args % 8 == 4 or #args % 8 == 5),
            "Invalid operands for " .. name .. " charstring operator"
          )
          local last, lastStraight
          if #args % 2 == 1 then
            lastStraight = #args % 8 == 5
            last = #args - 4
          end
          local limit = (last or #args + 1) - 1
          local groupIndex = 0
          for i = 1, limit, 4 do
            groupIndex = groupIndex + 1
            local horizontalFirst = (groupIndex % 2 == 1) == (b == 31)
            if horizontalFirst then
              curveRel(args[i], 0, args[i + 1], args[i + 2], 0, args[i + 3])
            else
              curveRel(0, args[i], args[i + 1], args[i + 2], args[i + 3], 0)
            end
          end
          if last then
            local a0, a1, a2, a3, a4 =
              args[last], args[last + 1], args[last + 2], args[last + 3], args[last + 4]
            if b == 31 then
              if lastStraight then
                curveRel(a0, 0, a1, a2, a4, a3)
              else
                curveRel(0, a0, a1, a2, a3, a4)
              end
            else
              if lastStraight then
                curveRel(0, a0, a1, a2, a3, a4)
              else
                curveRel(a0, 0, a1, a2, a4, a3)
              end
            end
          end
        elseif b == 10 then
          callSubr(private.subrs, pop(), depth, "local")
        elseif b == 29 then
          callSubr(globalSubrs, pop(), depth, "global")
        elseif b == 11 then
          return
        elseif b == 14 then
          local args = popAllWidth(0)
          if #args == 4 then
            error("seac accent glyphs in charstrings are not supported", 2)
          end
          U.check(#args == 0, "Invalid operands for endchar charstring operator")
          state.ended = true
          return
        elseif b == 15 or b == 16 then
          error("CFF2 charstring operators are not supported in CFF fonts", 2)
        else
          error("Unsupported charstring operator " .. tostring(b), 2)
        end
      end
    end

    execute(charStrings[gid + 1], 0)
    if not hasBounds then
      xMin, xMax, yMin, yMax = 0, 0, 0, 0
    end
    return {
      glyphIndex = gid,
      contours = state.contours,
      points = {},
      xMin = xMin,
      xMax = xMax,
      yMin = yMin,
      yMax = yMax,
      charstringWidth = state.width,
    }
  end

  ---Extract and cache the segment outline for a glyph ID.
  ---@param gid integer Glyph ID to extract.
  ---@return table outline Glyph metrics, bounding box, and segment contours.
  function font:outline(gid)
    U.check(gid >= 0 and gid < self.glyphCount, "Invalid glyph reference")
    if self.glyphCache[gid] then
      return self.glyphCache[gid]
    end
    local glyph = executeGlyph(gid)
    glyph.advance = self.advances[gid]
    self.glyphCache[gid] = glyph
    return glyph
  end
end

return M
