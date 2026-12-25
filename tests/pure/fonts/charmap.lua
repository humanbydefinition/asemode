local Charmap = require("src.fonts.charmap")

return function(test)
  test("charmap parses .char files with BOM, CRLF/LF/CR, spaces, and partial final rows", function()
    local chars = Charmap.parse("\239\187\191 A\r\nB\n", 2, 3)
    assert(#chars == 3 and chars[1] == " " and chars[2] == "A" and chars[3] == "B")

    assert(not pcall(Charmap.parse, "AB\nCD\n\n", 2, 4))
    assert(not pcall(Charmap.parse, "ABC\nD", 2, 4))
    assert(not pcall(Charmap.parse, "AA", 2, 2))
    assert(not pcall(Charmap.parse, "👨‍👩‍👧‍👦A", 2, 2))
  end)

  test("charmap autoAssign matches @textmode/document/tileset exactly", function()
    local chars = Charmap.autoAssign(256)
    assert(#chars == 256)
    assert(chars[1] == " " and chars[95] == "~" and chars[96] == "\u{00A0}")
    assert(chars[256] == utf8.char(0x0140))
    for _, ch in ipairs(chars) do
      local cp = utf8.codepoint(ch)
      assert(cp >= 0x20 and not (cp >= 0x7f and cp <= 0x9f))
    end
    local max = Charmap.autoAssign(65534)
    assert(max[55231] == "\u{D7FF}" and max[55232] == "\u{E000}")
    assert(not pcall(Charmap.autoAssign, 0))
    assert(not pcall(Charmap.autoAssign, 65535))
  end)

  test("Playscii headers preserve tile slots and reserve authored private-use keys", function()
    local reserved = utf8.char(0xf0002)
    local fallback = utf8.char(0x100000)
    local text = "\239\187\191// description\r\nSheet name.PNG\r// grid follows\r3, 2\n  \n !"
      .. reserved
      .. "\n// end\n"
    local map = Charmap.parseFile(text)
    assert(map.format == "playscii" and map.filename == "Sheet name.PNG")
    assert(map.columns == 3 and map.rows == 2 and map.count == 6 and map.generated == 3)
    local keys = Charmap.resolve(map, 3, 6)
    assert(keys[1] == " " and keys[2] == utf8.char(0xf0001) and keys[3] == fallback)
    assert(keys[4] == "!" and keys[5] == reserved and keys[6] == utf8.char(0xf0005))
    assert(not pcall(Charmap.resolve, map, 2, 6))
    local empty = Charmap.parseFile("// empty mapping\n\n65534,1\n")
    assert(empty.filename == "" and #empty.authored == 0)
    assert(empty.characters[1] == utf8.char(0xf0000))
    assert(empty.characters[65534] == utf8.char(0xffffd))
    assert(Charmap.parse("a.png", 5, 5)[1] == "a")
  end)

  test("Playscii selector compatibility has precise shape and encoding checks", function()
    local map = Charmap.parseFile("sheet.png\n2,2\nA⁉️\n\nBC")
    assert(map.selectors == 1 and map.labels[2] == "⁉️" and map.characters[2] == "⁉")
    local invalid = {
      { "// metadata\nsheet.png\n2,x", "declare columns and rows" },
      { "sheet.png\n0,2", "Playscii columns" },
      { "sheet.png\n65534,2", "Playscii tile count" },
      { "sheet.png\n2,2\nAB\n// comments\nCDX", "line 5 exceeds" },
      { "sheet.png\n2,2\nAB\n\255", "line 4 contains invalid UTF-8" },
      { "sheet.png\n2,2\ne\u{301}", "multi-codepoint grapheme" },
      { "sheet.png\n2,2\nA⁉️", "complete mapping row" },
      { "sheet.png\n2,1\n️A", "without a base character" },
    }
    for _, fixture in ipairs(invalid) do
      local ok, err = pcall(Charmap.parseFile, fixture[1])
      assert(not ok and tostring(err):find(fixture[2], 1, true), tostring(err))
    end
  end)

  test("charmap rejects an entire multi-scalar grapheme before checking tile width", function()
    for _, text in ipairs({
      "e\u{0301}",
      "🇩🇪",
      "♥\u{FE0E}",
      "👨‍👩‍👧‍👦",
      "👍🏽",
      "क्षि",
      "\u{1100}\u{1161}\u{11a8}",
    }) do
      for _, count in ipairs({ 1, utf8.len(text) }) do
        local ok, err = pcall(Charmap.parse, text, count, count)
        assert(not ok and tostring(err):find("multi-codepoint grapheme cluster", 1, true))
      end
    end
    local keys = Charmap.parse("é🇩", 2, 2)
    assert(keys[1] == "é" and keys[2] == "🇩")
    keys = Charmap.parse("\t\u{0301}", 2, 2)
    assert(keys[1] == "\t" and keys[2] == "\u{0301}")
    assert(not pcall(Charmap.parse, "\255", 1, 1))
  end)
end
