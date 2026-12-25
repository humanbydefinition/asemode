local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  local function withFonts(fn, envOpts)
    return Sandbox.withEnv(envOpts or {}, function()
      local Parser = require("src.fonts.parser")
      local Identity = require("src.fonts.identity")
      local Loader = require("src.fonts.loader")
      local Render = require("src.fonts.render")
      return fn(Parser, Identity, Loader, Render)
    end)
  end

  local function u16(n)
    return string.pack(">I2", n)
  end
  local function i16(n)
    return string.pack(">i2", n)
  end
  local function u32(n)
    return string.pack(">I4", n)
  end
  local function tableBytes(size, writes)
    local arr = {}
    for i = 1, size do
      arr[i] = 0
    end
    for _, write in ipairs(writes) do
      for j = 1, #write[2] do
        arr[write[1] + j] = write[2]:byte(j)
      end
    end
    return string.char(table.unpack(arr))
  end
  local function num(n)
    if n >= -107 and n <= 107 then
      return string.char(n + 139)
    elseif n >= 108 and n <= 1131 then
      local v = n - 108
      return string.char(247 + v // 256, v % 256)
    elseif n <= -108 and n >= -1131 then
      local v = -n - 108
      return string.char(251 + v // 256, v % 256)
    end
    return string.char(28) .. i16(n)
  end
  local function indexOf(items)
    if #items == 0 then
      return "\0\0"
    end
    local offsets = { 1 }
    for i, item in ipairs(items) do
      offsets[i + 1] = offsets[i] + #item
    end
    local maxOffset = offsets[#offsets]
    local offSize = maxOffset <= 255 and 1 or 2
    local parts = { u16(#items), string.char(offSize) }
    for _, offset in ipairs(offsets) do
      if offSize == 1 then
        parts[#parts + 1] = string.char(offset)
      else
        parts[#parts + 1] = u16(offset)
      end
    end
    parts[#parts + 1] = table.concat(items)
    return table.concat(parts)
  end
  local function sfnt(flavor, tables)
    local header = u32(flavor) .. u16(#tables) .. string.rep("\0", 6)
    local dataStart = 12 + 16 * #tables
    local directory, body, offset = {}, {}, dataStart
    for _, entry in ipairs(tables) do
      directory[#directory + 1] = entry.tag .. u32(0) .. u32(offset) .. u32(#entry.bytes)
      body[#body + 1] = entry.bytes
      offset = offset + #entry.bytes
    end
    return header .. table.concat(directory) .. table.concat(body)
  end

  local glyphCount = 5
  local advances = { 500, 600, 500, 250, 500 }

  local function defaultCharStrings()
    local subr = num(10) .. num(20) .. string.char(21) .. num(30) .. num(0) .. string.char(5, 11)
    return {
      num(0)
        .. num(0)
        .. string.char(21)
        .. num(100)
        .. num(0)
        .. num(0)
        .. num(100)
        .. num(-100)
        .. num(0)
        .. string.char(5, 14),
      num(0)
        .. num(100)
        .. string.char(1, 19, 128)
        .. num(-107)
        .. string.char(10)
        .. num(0)
        .. num(40)
        .. string.char(5, 14),
      num(0)
        .. num(0)
        .. string.char(21)
        .. num(10)
        .. num(20)
        .. num(30)
        .. num(20)
        .. num(40)
        .. num(0)
        .. string.char(8)
        .. num(-107)
        .. string.char(29)
        .. string.char(14),
      num(40) .. string.char(14),
      num(0)
        .. num(0)
        .. string.char(21)
        .. num(10)
        .. num(20)
        .. num(30)
        .. num(40)
        .. num(5)
        .. string.char(27)
        .. num(15)
        .. num(25)
        .. num(35)
        .. num(45)
        .. string.char(26)
        .. num(10)
        .. num(20)
        .. num(30)
        .. num(40)
        .. string.char(31)
        .. num(5)
        .. num(5)
        .. num(5)
        .. num(5)
        .. num(50)
        .. string.char(30, 14),
    },
      subr
  end

  local function wrapSfnt(cff, extraTables)
    local head = tableBytes(54, {
      { 0, u32(0x00010000) },
      { 18, u16(1000) },
      { 50, i16(0) },
    })
    local maxp = tableBytes(32, { { 4, u16(glyphCount) } })
    local hhea = tableBytes(36, {
      { 4, i16(800) },
      { 6, i16(-200) },
      { 10, u16(600) },
      { 34, u16(glyphCount) },
    })
    local hmtxParts = {}
    for _, advance in ipairs(advances) do
      hmtxParts[#hmtxParts + 1] = u16(advance) .. i16(0)
    end
    local segments = {
      { finish = 32, start = 32, delta = 3 - 32 },
      { finish = 66, start = 65, delta = 1 - 65 },
      { finish = 67, start = 67, delta = 4 - 67 },
      { finish = 0xffff, start = 0xffff, delta = 1 },
    }
    local segCount = #segments
    local cmapBody = u16(4) .. u16(48) .. u16(0) .. u16(segCount * 2) .. u16(0) .. u16(0) .. u16(0)
    for _, segment in ipairs(segments) do
      cmapBody = cmapBody .. u16(segment.finish)
    end
    cmapBody = cmapBody .. u16(0)
    for _, segment in ipairs(segments) do
      cmapBody = cmapBody .. u16(segment.start)
    end
    for _, segment in ipairs(segments) do
      cmapBody = cmapBody .. i16(segment.delta)
    end
    for _ in ipairs(segments) do
      cmapBody = cmapBody .. u16(0)
    end
    local cmap = u16(0) .. u16(1) .. u16(3) .. u16(1) .. u32(12) .. cmapBody
    local tables = {
      { tag = "head", bytes = head },
      { tag = "maxp", bytes = maxp },
      { tag = "hhea", bytes = hhea },
      { tag = "hmtx", bytes = table.concat(hmtxParts) },
      { tag = "cmap", bytes = cmap },
      { tag = "name", bytes = u16(0) .. u16(0) .. u16(6) },
      { tag = "CFF ", bytes = cff },
    }
    for _, extra in ipairs(extraTables or {}) do
      tables[#tables + 1] = extra
    end
    return sfnt(0x4f54544f, tables)
  end

  local function buildCff(options)
    options = options or {}
    local charStrings, localSubr = defaultCharStrings()
    if options.charStrings then
      charStrings = options.charStrings
    end
    if options.localSubrs then
      localSubr = options.localSubrs
    end
    local globalSubr = num(-10) .. num(0) .. string.char(5, 11)
    if options.globalSubrs then
      globalSubr = options.globalSubrs
    end
    -- Private DICT: Subrs(19) offset is relative to the Private DICT start.
    -- Encode twice so the operand length is stable for the final offset.
    local privateDict = num(7)
      .. string.char(19)
      .. num(500)
      .. string.char(20)
      .. num(10)
      .. string.char(21)
    local privateOffsetInCff
    -- Layout: header, Name INDEX, Top INDEX, String INDEX, Global INDEX,
    -- Private DICT, local Subrs INDEX, CharStrings INDEX.
    local header = string.char(1, 0, 4, 1)
    local nameIndex = indexOf({})
    local stringIndex = indexOf({})
    local globalIndex = indexOf({ globalSubr })
    local localIndex = indexOf({ localSubr })
    local charStringsIndex = indexOf(charStrings)
    local probeTop = num(0) .. string.char(17) .. num(0) .. num(0) .. string.char(18)
    local topDict
    for _ = 1, 3 do
      local base = #header + #nameIndex + #indexOf({ probeTop }) + #stringIndex + #globalIndex
      privateOffsetInCff = base
      local charStringsOffset = base + #privateDict + #localIndex
      topDict = num(charStringsOffset)
        .. string.char(17)
        .. num(#privateDict)
        .. num(privateOffsetInCff)
        .. string.char(18)
      probeTop = topDict
    end
    local cff = header
      .. nameIndex
      .. indexOf({ topDict })
      .. stringIndex
      .. globalIndex
      .. privateDict
      .. localIndex
      .. charStringsIndex
    return wrapSfnt(cff, options.extraTables)
  end

  local function buildCidCff()
    local charStrings =
      {
        num(0) .. num(0) .. string.char(21) .. num(100) .. num(0) .. num(0) .. num(100) .. num(
          -100
        ) .. num(0) .. string.char(5, 14),
        num(0) .. num(0) .. string.char(21) .. num(50) .. num(0) .. string.char(5, 14),
        num(0) .. num(0) .. string.char(21) .. num(60) .. num(10) .. string.char(5, 14),
        num(5) .. string.char(14),
        num(-107) .. string.char(10, 14),
      }
    local fd1Subr = num(5) .. num(5) .. string.char(21) .. num(10) .. num(0) .. string.char(5, 11)
    local private0 = num(500) .. string.char(20) .. num(0) .. string.char(21)
    local private1 = num(7)
      .. string.char(19)
      .. num(700)
      .. string.char(20)
      .. num(20)
      .. string.char(21)
    local header = string.char(1, 0, 4, 1)
    local nameIndex = indexOf({})
    local stringIndex = indexOf({})
    local globalIndex = indexOf({})
    local subrs1Index = indexOf({ fd1Subr })
    local fdSelect = string.char(3)
      .. u16(2)
      .. u16(0)
      .. string.char(0)
      .. u16(3)
      .. string.char(1)
      .. u16(5)
    local charStringsIndex = indexOf(charStrings)
    local topDict = num(0) .. string.char(17)
    for _ = 1, 4 do
      local base = #header + #nameIndex + #indexOf({ topDict }) + #stringIndex + #globalIndex
      local private0Offset = base
      local private1Offset = private0Offset + #private0
      local fdArrayOffset = private1Offset + #private1 + #subrs1Index
      local fd0 = num(#private0) .. num(private0Offset) .. string.char(18)
      local fd1 = num(#private1) .. num(private1Offset) .. string.char(18)
      local fdArrayIndex = indexOf({ fd0, fd1 })
      local fdSelectOffset = fdArrayOffset + #fdArrayIndex
      local charStringsOffset = fdSelectOffset + #fdSelect
      topDict = num(0)
        .. num(0)
        .. num(0)
        .. string.char(12, 30)
        .. num(fdArrayOffset)
        .. string.char(12, 36)
        .. num(fdSelectOffset)
        .. string.char(12, 37)
        .. num(charStringsOffset)
        .. string.char(17)
    end
    local base = #header + #nameIndex + #indexOf({ topDict }) + #stringIndex + #globalIndex
    local private0Offset = base
    local private1Offset = private0Offset + #private0
    local fdArrayOffset = private1Offset + #private1 + #subrs1Index
    local fd0 = num(#private0) .. num(private0Offset) .. string.char(18)
    local fd1 = num(#private1) .. num(private1Offset) .. string.char(18)
    local fdArrayIndex = indexOf({ fd0, fd1 })
    local cff = header
      .. nameIndex
      .. indexOf({ topDict })
      .. stringIndex
      .. globalIndex
      .. private0
      .. private1
      .. subrs1Index
      .. fdArrayIndex
      .. fdSelect
      .. charStringsIndex
    return wrapSfnt(cff)
  end

  local function segmentsOf(glyph)
    local result = {}
    for _, contour in ipairs(glyph.contours) do
      local parts = {}
      for _, segment in ipairs(contour) do
        if segment.op == "M" or segment.op == "L" then
          parts[#parts + 1] = segment.op .. "(" .. segment.x .. "," .. segment.y .. ")"
        elseif segment.op == "Q" then
          parts[#parts + 1] = "Q("
            .. segment.x1
            .. ","
            .. segment.y1
            .. ";"
            .. segment.x
            .. ","
            .. segment.y
            .. ")"
        else
          parts[#parts + 1] = "C("
            .. segment.x1
            .. ","
            .. segment.y1
            .. ";"
            .. segment.x2
            .. ","
            .. segment.y2
            .. ";"
            .. segment.x
            .. ","
            .. segment.y
            .. ")"
        end
      end
      result[#result + 1] = table.concat(parts, " ")
    end
    return table.concat(result, " | ")
  end

  local function fails(fn)
    assert(not pcall(fn))
  end

  test("OTTO CFF font parses through the SFNT dispatcher", function()
    withFonts(function(Parser, Identity)
      local font = Parser.parse(buildCff())
      assert(font.outlineKind == "cff")
      assert(font.glyphCount == glyphCount)
      assert(font.unitsPerEm == 1000)
      assert(font.mapping[32] == 3 and font.mapping[65] == 1)
      assert(font.mapping[66] == 2 and font.mapping[67] == 4)
      assert(Identity.identify(buildCff()).id:match("^sfnt%-v1%-sha256:[0-9a-f]+$"))
    end)
  end)

  test("CFF charstrings honor subrs, hint masks, and width operands", function()
    withFonts(function(Parser)
      local font = Parser.parse(buildCff())
      local a = font:outline(1)
      assert(a.advance == 600)
      assert(a.xMin == 10 and a.yMin == 20 and a.xMax == 40 and a.yMax == 60)
      assert(segmentsOf(a) == "M(10,20) L(40,20) L(40,60)", segmentsOf(a))
      local space = font:outline(3)
      assert(space.advance == 250 and space.charstringWidth == 50)
      assert(#space.contours == 0 and space.xMin == 0 and space.xMax == 0)
    end)
  end)

  test("CFF curves honor global subrs and curve-variant operators", function()
    withFonts(function(Parser)
      local font = Parser.parse(buildCff())
      local b = font:outline(2)
      assert(segmentsOf(b) == "M(0,0) C(10,20;40,40;80,40) L(70,40)", segmentsOf(b))
      local c = font:outline(4)
      assert(
        segmentsOf(c)
          == "M(0,0) C(20,10;50,50;55,50) C(55,65;80,100;80,145)"
            .. " C(90,145;110,175;110,215) C(110,220;115,225;120,275)",
        segmentsOf(c)
      )
      local notdef = font:outline(0)
      assert(segmentsOf(notdef) == "M(0,0) L(100,0) L(100,100) L(0,100)", segmentsOf(notdef))
    end)
  end)

  test("CID-keyed CFF selects per-glyph private dicts through FDSelect", function()
    withFonts(function(Parser)
      local font = Parser.parse(buildCidCff())
      assert(font.outlineKind == "cff")
      local a = font:outline(1)
      assert(segmentsOf(a) == "M(0,0) L(50,0)", segmentsOf(a))
      local space = font:outline(3)
      assert(space.charstringWidth == 25, space.charstringWidth)
      assert(#space.contours == 0)
      local c = font:outline(4)
      assert(segmentsOf(c) == "M(5,5) L(15,5)", segmentsOf(c))
    end)
  end)

  test("SFNT dispatcher rejects unsupported containers and tables", function()
    withFonts(function(Parser)
      local bytes = buildCff()
      fails(function()
        Parser.parse("ttcf" .. bytes:sub(5))
      end)
      fails(function()
        Parser.parse("wOF2" .. bytes:sub(5))
      end)
      fails(function()
        Parser.parse(buildCff({ extraTables = { { tag = "fvar", bytes = "\0\0" } } }))
      end)
      fails(function()
        Parser.parse(buildCff({
          extraTables = {
            { tag = "glyf", bytes = "\0\0" },
            { tag = "loca", bytes = "\0\0\0\0" },
          },
        }))
      end)
    end)
  end)

  test("malformed CFF charstrings fail instead of hanging", function()
    withFonts(function(Parser)
      local cyclic = defaultCharStrings()
      local font = Parser.parse(buildCff({
        charStrings = cyclic,
        localSubrs = num(-107) .. string.char(10, 11),
      }))
      fails(function()
        font:outline(1)
      end)
      local underflow = defaultCharStrings()
      underflow[2] = string.char(5, 14)
      local font2 = Parser.parse(buildCff({ charStrings = underflow }))
      fails(function()
        font2:outline(1)
      end)
    end)
  end)

  test("glyf-flavored OTF data loads through the dispatcher unchanged", function()
    withFonts(function(Parser)
      local file = assert(io.open("assets/fonts/atascii.ttf", "rb"))
      local bytes = file:read("*a")
      file:close()
      local font = Parser.parse(bytes)
      assert(font.outlineKind == "glyf")
      local glyph = font:outline(font.mapping[65])
      assert(glyph.pointContours[1][1].x == 100 and glyph.pointContours[1][1].y == 400)
      assert(segmentsOf(glyph):sub(1, 11) == "M(100,400) ", segmentsOf(glyph))
    end)
  end)

  test("loader inspects and profiles an uploaded OTF font", function()
    withFonts(function(_, _, Loader)
      local U = require("src.core.util")
      Sandbox.withTempFile(".otf", function(path)
        U.write(path, buildCff())
        local candidate = Loader.inspect(path)
        assert(candidate.outlineKind == "cff")
        assert(candidate.font.outlineKind == "cff")
        local job = Loader.candidate(candidate, "Synthetic CFF", { pixelSize = 100 })
        assert(job.profile.kind == "truetype")
        assert(job.profile.outlineKind == "cff")
        assert(#job.glyphs == 4)
      end)
    end)
  end)

  test("segment renderer converts quadratic and cubic segments in order", function()
    local calls = {}
    local gc = { antialias = true }
    local function record(name)
      return function(_, ...)
        calls[#calls + 1] = { name = name, args = { ... } }
      end
    end
    gc.beginPath = record("beginPath")
    gc.moveTo = record("moveTo")
    gc.lineTo = record("lineTo")
    gc.cubicTo = record("cubicTo")
    gc.closePath = record("closePath")
    gc.fill = record("fill")

    withFonts(function(_, _, _, Render)
      local glyph = {
        contours = {
          {
            { op = "M", x = 10, y = 20 },
            { op = "C", x1 = 20, y1 = 30, x2 = 30, y2 = 40, x = 40, y = 50 },
            { op = "L", x = 40, y = 60 },
          },
          {
            { op = "M", x = 0, y = 0 },
            { op = "Q", x1 = 30, y1 = 30, x = 60, y = 0 },
          },
        },
      }
      local profile = {
        cellWidth = 100,
        cellHeight = 100,
        originX = 0,
        baseline = 50,
        scale = 1,
        antialias = true,
      }
      Render.mask(glyph, profile)
    end, {
      hostDefaults = true,
      globals = {
        Image = function(width, height)
          return { width = width, height = height, context = gc }
        end,
      },
    })

    local function eq(call, name, ...)
      assert(call.name == name)
      local expected = { ... }
      assert(#call.args == #expected)
      for i = 1, #expected do
        assert(call.args[i] == expected[i], name .. " arg " .. i)
      end
    end
    assert(#calls == 9)
    eq(calls[1], "beginPath")
    eq(calls[2], "moveTo", 10, 30)
    eq(calls[3], "cubicTo", 20, 20, 30, 10, 40, 0)
    eq(calls[4], "lineTo", 40, -10)
    eq(calls[5], "closePath")
    eq(calls[6], "moveTo", 0, 50)
    eq(calls[7], "cubicTo", 20, 30, 40, 30, 60, 50)
    assert(calls[8].name == "closePath")
    assert(calls[9].name == "fill")
    -- Legacy profiles can still carry the old antialias setting.
    assert(gc.antialias == false)
  end)

  test("SFNT parser exposes embedded designer metadata", function()
    Sandbox.withEnv({}, function()
      local Resources = require("src.fonts.resources")
      local Parser = require("src.fonts.parser")
      local bytes = Resources.atascii.bytes
      local count = string.unpack(">I2", bytes, 5)
      local offset, length
      for i = 0, count - 1 do
        local tag, _, start, size = string.unpack(">c4I4I4I4", bytes, 13 + i * 16)
        if tag == "name" then
          offset, length = start, size
          break
        end
      end
      local text = "\0A\0r\0t\0i\0s\0t"
      local tableBytes = string.pack(">I2I2I2", 0, 1, 18)
        .. string.pack(">I2I2I2I2I2I2", 3, 1, 0x409, 9, #text, 0)
        .. text
      assert(offset and #tableBytes <= length)
      local changed = bytes:sub(1, offset) .. tableBytes .. bytes:sub(offset + #tableBytes + 1)
      assert(Parser.parse(changed).designer == "Artist")
    end)
  end)
end
