-- Bounded TrueType ("glyf") outline backend. Font concepts follow OpenType
-- and textmode.js; this implementation adds composite expansion and
-- table-local bounds checks. Outlines are exposed as segment contours
-- (move/line/quadratic) shared with the CFF backend; the expanded point
-- contours are kept on the glyph for composite point attachment.
local U = require("src.core.util")
local Sfnt = require("src.fonts.sfnt")
local M = {}

---Check whether a bit flag is set.
---@param n integer Bit field.
---@param mask integer Bit mask.
---@return boolean set True if any bit in mask is set.
local function bit(n, mask)
  return (n & mask) ~= 0
end

---Convert point contours to move/line/quadratic segment contours.
---@param pointContours table[] Contours of { x, y, on } points.
---@return table[] contours Segment contours.
function M.pointContoursToSegments(pointContours)
  local contours = {}
  for _, contour in ipairs(pointContours) do
    if #contour > 0 then
      local expanded = {}
      for i, p in ipairs(contour) do
        expanded[#expanded + 1] = p
        local nextP = contour[i % #contour + 1]
        if not p.on and not nextP.on then
          expanded[#expanded + 1] = { x = (p.x + nextP.x) / 2, y = (p.y + nextP.y) / 2, on = true }
        end
      end
      local start = 1
      while start <= #expanded and not expanded[start].on do
        start = start + 1
      end
      if start <= #expanded then
        local ordered = {}
        for j = 0, #expanded - 1 do
          ordered[#ordered + 1] = expanded[(start + j - 1) % #expanded + 1]
        end
        ordered[#ordered + 1] = ordered[1]
        local segments = { { op = "M", x = ordered[1].x, y = ordered[1].y } }
        local current = ordered[1]
        local i = 2
        while i <= #ordered do
          local p = ordered[i]
          if p.on then
            segments[#segments + 1] = { op = "L", x = p.x, y = p.y }
            current = p
            i = i + 1
          else
            local finish = ordered[i + 1]
            segments[#segments + 1] = { op = "Q", x1 = p.x, y1 = p.y, x = finish.x, y = finish.y }
            current = finish
            i = i + 2
          end
        end
        contours[#contours + 1] = segments
      end
    end
  end
  return contours
end

---Attach the glyf outline reader to a font record.
---@param font table Font record with advances and glyphCount set.
---@param tables table Table readers keyed by tag.
function M.attach(font, tables)
  local head = tables.head
  local locaFormat = head:i16(50)
  U.check(locaFormat == 0 or locaFormat == 1, "Invalid loca format")
  local offsets = {}
  for i = 0, font.glyphCount do
    offsets[i] = locaFormat == 0 and tables.loca:u16(i * 2) * 2 or tables.loca:u32(i * 4)
    U.check(
      offsets[i] <= tables.glyf.length and (i == 0 or offsets[i] >= offsets[i - 1]),
      "Invalid glyph offsets"
    )
  end
  local advances = font.advances
  local active = {}
  local pointCache = {}

  ---Extract and cache the point outline for a glyph ID.
  ---@param gid integer Glyph ID to extract.
  ---@param depth integer Composite recursion depth.
  ---@return table outline Point-based glyph outline.
  local function pointsOutline(gid, depth)
    U.check(gid >= 0 and gid < font.glyphCount, "Invalid component glyph reference")
    U.check(depth <= 32 and not active[gid], "Cyclic or deeply nested composite glyph")
    if pointCache[gid] then
      return pointCache[gid]
    end
    active[gid] = true
    local g = {
      glyphIndex = gid,
      advance = advances[gid],
      contours = {},
      points = {},
      xMin = 0,
      xMax = 0,
      yMin = 0,
      yMax = 0,
    }
    if offsets[gid] ~= offsets[gid + 1] then
      local t = tables.glyf:sub(offsets[gid], offsets[gid + 1] - offsets[gid])
      local n = t:i16(0)
      g.xMin, g.yMin, g.xMax, g.yMax = t:i16(2), t:i16(4), t:i16(6), t:i16(8)
      if n >= 0 then
        U.check(n <= 4096, "Too many glyph contours")
        if n > 0 then
          local ends = {}
          for i = 0, n - 1 do
            ends[i + 1] = t:u16(10 + 2 * i)
            U.check(i == 0 or ends[i + 1] > ends[i], "Invalid contour endpoints")
          end
          local pointCount = ends[n] + 1
          local p = 10 + n * 2
          local instructions = t:u16(p)
          p = p + 2
          t:at(p, instructions)
          p = p + instructions
          local flags = {}
          while #flags < pointCount do
            local flag = t:u8(p)
            p = p + 1
            local repeats = 0
            if bit(flag, 8) then
              repeats = t:u8(p)
              p = p + 1
            end
            U.check(#flags + repeats + 1 <= pointCount, "Invalid repeated glyph flags")
            for _ = 0, repeats do
              flags[#flags + 1] = flag
            end
          end
          local xs, ys, value = {}, {}, 0
          for i, flag in ipairs(flags) do
            local d = 0
            if bit(flag, 2) then
              d = t:u8(p) * (bit(flag, 16) and 1 or -1)
              p = p + 1
            elseif not bit(flag, 16) then
              d = t:i16(p)
              p = p + 2
            end
            value = value + d
            xs[i] = value
          end
          value = 0
          for i, flag in ipairs(flags) do
            local d = 0
            if bit(flag, 4) then
              d = t:u8(p) * (bit(flag, 32) and 1 or -1)
              p = p + 1
            elseif not bit(flag, 32) then
              d = t:i16(p)
              p = p + 2
            end
            value = value + d
            ys[i] = value
          end
          local first = 1
          for _, finish in ipairs(ends) do
            local contour = {}
            for i = first, finish + 1 do
              local pt = { x = xs[i], y = ys[i], on = bit(flags[i], 1) }
              contour[#contour + 1] = pt
              g.points[#g.points + 1] = pt
            end
            g.contours[#g.contours + 1] = contour
            first = finish + 2
          end
        end
      else
        local p, components, flags = 10, 0, 0
        repeat
          components = components + 1
          U.check(components <= 4096, "Too many composite components")
          flags = t:u16(p)
          local childId = t:u16(p + 2)
          p = p + 4
          local words, xy = bit(flags, 1), bit(flags, 2)
          local a, b
          if words then
            a = xy and t:i16(p) or t:u16(p)
            b = xy and t:i16(p + 2) or t:u16(p + 2)
            p = p + 4
          else
            a = xy and t:i8(p) or t:u8(p)
            b = xy and t:i8(p + 1) or t:u8(p + 1)
            p = p + 2
          end
          local xx, xyM, yx, yy = 1, 0, 0, 1
          if bit(flags, 8) then
            xx = t:i16(p) / 16384
            yy = xx
            p = p + 2
          elseif bit(flags, 64) then
            xx = t:i16(p) / 16384
            yy = t:i16(p + 2) / 16384
            p = p + 4
          elseif bit(flags, 128) then
            xx, yx, xyM, yy =
              t:i16(p) / 16384, t:i16(p + 2) / 16384, t:i16(p + 4) / 16384, t:i16(p + 6) / 16384
            p = p + 8
          end
          U.check(
            not (bit(flags, 0x800) and bit(flags, 0x1000)),
            "Conflicting composite offset flags"
          )
          local child = pointsOutline(childId, depth + 1)
          local dx, dy = a, b
          if xy then
            if bit(flags, 0x800) then
              dx, dy = xx * a + xyM * b, yx * a + yy * b
            end
            if bit(flags, 4) then
              dx, dy = math.floor(dx + 0.5), math.floor(dy + 0.5)
            end
          else
            local parentPoint, childPoint = g.points[a + 1], child.points[b + 1]
            U.check(parentPoint and childPoint, "Invalid composite point attachment")
            dx = parentPoint.x - (xx * childPoint.x + xyM * childPoint.y)
            dy = parentPoint.y - (yx * childPoint.x + yy * childPoint.y)
          end
          for _, contour in ipairs(child.contours) do
            local transformed = {}
            for _, pt in ipairs(contour) do
              local point =
                { x = xx * pt.x + xyM * pt.y + dx, y = yx * pt.x + yy * pt.y + dy, on = pt.on }
              transformed[#transformed + 1] = point
              g.points[#g.points + 1] = point
            end
            g.contours[#g.contours + 1] = transformed
          end
          U.check(#g.points <= 100000, "Composite outline exceeds the point limit")
          if bit(flags, 0x200) then
            g.advance = child.advance
          end
        until not bit(flags, 32)
        if bit(flags, 256) then
          local length = t:u16(p)
          t:at(p + 2, length)
        end
      end
      -- Use expanded points for composites; control-point bounds safely contain curves.
      if #g.points > 0 then
        g.xMin, g.xMax, g.yMin, g.yMax = math.huge, -math.huge, math.huge, -math.huge
        for _, pt in ipairs(g.points) do
          g.xMin, g.xMax = math.min(g.xMin, pt.x), math.max(g.xMax, pt.x)
          g.yMin, g.yMax = math.min(g.yMin, pt.y), math.max(g.yMax, pt.y)
        end
      end
    end
    active[gid] = nil
    pointCache[gid] = g
    return g
  end

  ---Extract and cache the segment outline for a glyph ID.
  ---@param gid integer Glyph ID to extract.
  ---@return table outline Glyph metrics, bounding box, and segment contours.
  function font:outline(gid)
    U.check(gid >= 0 and gid < self.glyphCount, "Invalid glyph reference")
    if self.glyphCache[gid] then
      return self.glyphCache[gid]
    end
    local points = pointsOutline(gid, 0)
    local glyph = {
      glyphIndex = gid,
      advance = points.advance,
      contours = M.pointContoursToSegments(points.contours),
      pointContours = points.contours,
      points = points.points,
      xMin = points.xMin,
      xMax = points.xMax,
      yMin = points.yMin,
      yMax = points.yMax,
    }
    self.glyphCache[gid] = glyph
    return glyph
  end
end

---Parse and validate a TrueType ("glyf") font from binary data.
---CFF-flavored OpenType fonts are handled by src.fonts.parser.
---@param data string Font file bytes.
---@return table font Parsed font metrics and glyph accessors.
function M.parse(data)
  U.check(type(data) == "string" and #data <= 16 * 1024 * 1024, "Font exceeds the 16 MiB limit")
  local signature = data:sub(1, 4)
  U.check(
    signature == "\0\1\0\0" or signature == "true",
    "Use a static TrueType (.ttf) font. CFF OpenType fonts are loaded through the SFNT parser."
  )
  local tables = Sfnt.directory(data)
  for _, tag in ipairs({ "fvar", "CFF2", "COLR", "CBDT", "sbix", "SVG " }) do
    U.check(
      not tables[tag],
      "Unsupported font table: " .. tag .. "; use a static monochrome TrueType font"
    )
  end
  for _, tag in ipairs({ "head", "maxp", "hhea", "hmtx", "loca", "glyf", "cmap" }) do
    U.check(tables[tag], "Missing font table: " .. tag)
  end
  U.check(not tables["CFF "], "CFF outline fonts are loaded through the SFNT parser")
  local font = { glyphCache = {} }
  Sfnt.metrics(font, tables)
  Sfnt.cmap(font, tables)
  M.attach(font, tables)
  font.outlineKind = "glyf"
  Sfnt.attachCharacters(font)
  return font
end

return M
