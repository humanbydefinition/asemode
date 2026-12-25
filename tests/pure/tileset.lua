local Charmap = require("src.fonts.charmap")
local Tileset = require("src.fonts.tileset")
local Identity = require("src.fonts.identity")
local Library = require("src.fonts.library")
local Loader = require("src.fonts.loader")
local Codec = require("src.portable.codec")
local JSON = require("src.portable.json")
local U = require("src.core.util")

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

  test(
    "tileset identity orders unsigned UTF-8 bytes and validates portable character keys",
    function()
      local previous = os.setlocale(nil, "collate")
      local ok, err = pcall(function()
        local pixels = "\255\0\0\255\0\255\0\255"
        local expected =
          "tileset-v1-sha256:398dae03b86ee3ba008113cb1a1fe7d33aaf39fe55919e80d1570901498e37bf"
        for _, locale in ipairs({ "C", "en_US.UTF-8", "de_DE.UTF-8", "en-US" }) do
          if os.setlocale(locale, "collate") then
            assert(Identity.identifyTileset(1, 1, { "ä", "z" }, pixels).id == expected)
          end
        end
      end)
      os.setlocale(previous, "collate")
      assert(ok, err)
      local px = "\255\0\0\255"
      assert(not pcall(Identity.identifyTileset, 1, 1, { "\255" }, px))
      assert(not pcall(Identity.identifyTileset, 1, 1, { string.rep("a", 65) }, px))
      assert(
        Identity.identifyTileset(1, 1, { "e\u{0301}" }, px).id
          == "tileset-v1-sha256:1ab9a76dc722d244f116a3442d032ea8fc205be1024b5023a5e0a7e485341668"
      )
    end
  )

  test("tileset RLE encodes and decodes RGBA pixels losslessly", function()
    local raw = string.rep("\255\255\255\255", 10)
      .. "\1\2\3\255\4\5\6\255\7\8\9\128"
      .. string.rep("\0\0\0\0", 200)
    local rle = Tileset.encodeRle(raw)
    assert(#rle < #raw)
    assert(Tileset.decodeRle(rle, #raw) == raw)
    assert(not pcall(Tileset.decodeRle, rle, #raw + 4))
  end)

  test("tileset candidates build from decoded snapshots without file access", function()
    local previousApp, previousColorMode = app, ColorMode
    local previousLoadSheet, previousReadFile = Tileset.loadSheet, Charmap.readFile
    app = {
      pixelColor = {
        rgbaR = function(p)
          return p & 0xff
        end,
        rgbaG = function(p)
          return (p >> 8) & 0xff
        end,
        rgbaB = function(p)
          return (p >> 16) & 0xff
        end,
        rgbaA = function(p)
          return (p >> 24) & 0xff
        end,
      },
    }
    ColorMode = { RGB = 0, GRAY = 1, INDEXED = 2 }
    rawset(Tileset, "loadSheet", function()
      error("candidate construction must not read image files")
    end)
    rawset(Charmap, "readFile", function()
      error("candidate construction must not read map files")
    end)
    local ok, err = pcall(function()
      local pixels = {
        { 255, 0, 0, 255 },
        { 10, 20, 30, 0 },
      }
      local image = {
        width = 2,
        height = 1,
        colorMode = ColorMode.RGB,
        getPixel = function(_, x)
          local c = pixels[x + 1]
          return c[1] | (c[2] << 8) | (c[3] << 16) | (c[4] << 24)
        end,
      }
      local map = Charmap.parseFile("AB")
      local layout = Loader.resolveTilesetLayout(2, 1, map, { columns = 2, rows = 1 })
      local source = {
        imagePath = "/tmp/sheet.png",
        charPath = "/tmp/sheet.char",
        image = image,
        map = map,
        layout = layout,
        colorMode = "native",
        maskMode = "alpha",
      }
      local candidate = Loader.tilesetCandidate(source)
      assert(candidate.path == "/tmp/sheet.png" and candidate.charPath == "/tmp/sheet.char")
      assert(candidate.sheetWidth == 2 and candidate.sheetHeight == 1)
      assert(candidate.tileWidth == 1 and candidate.tileHeight == 1)
      assert(candidate.columns == 2 and candidate.rows == 1 and candidate.count == 2)
      assert(
        candidate.hasExplicitMap
          and candidate.characters[1] == "A"
          and candidate.characters[2] == "B"
      )
      assert(candidate.tilePixels == "\255\0\0\255\0\0\0\0")
      assert(candidate.defaultColorMode == "native" and candidate.defaultMaskMode == "alpha")
      assert(candidate.portableTileset.id:match("^tileset%-v1%-sha256:"))
      assert(candidate.sourceHash == U.hash(candidate.tilePixels))

      local invalid = U.copy(source)
      invalid.layout = { columns = 1, rows = 1, count = 1 }
      assert(not pcall(Loader.tilesetCandidate, invalid))

      local missingImage = U.copy(source)
      missingImage.image = nil
      assert(not pcall(Loader.tilesetCandidate, missingImage))

      local missingMap = U.copy(source)
      missingMap.map = nil
      local okMap, mapError = pcall(Loader.tilesetCandidate, missingMap)
      assert(not okMap and tostring(mapError):find("refresh the preview", 1, true))
    end)
    app, ColorMode = previousApp, previousColorMode
    rawset(Tileset, "loadSheet", previousLoadSheet)
    rawset(Charmap, "readFile", previousReadFile)
    assert(ok, err)
  end)

  test(
    "tileset identity normalizes order/transparency and aliases default UrsaFont remap tileset to UrsaFont.ttf",
    function()
      -- UTF-8 sort order (U+E000 before U+1F600) + transparent normalization + order invariance
      local tileA = "\255\0\128\0\10\20\30\255"
      local tileB = "\1\2\3\128\0\0\0\0"
      local id1 = Identity.identifyTileset(2, 1, { "😀", "\u{E000}" }, tileA .. tileB, "Test")
      local id2 = Identity.identifyTileset(2, 1, { "\u{E000}", "😀" }, tileB .. tileA, "Test")
      assert(id1.id == id2.id)

      -- Default textmode.js UrsaFont tileset aliases to bundled UrsaFont SFNT font in remap mode only
      local ursaTsId =
        "tileset-v1-sha256:39c1672dba08de5355855792f057e5e303f5aeee6e8fe5e3f8e58188aef92a47"
      local ursaSfntId =
        "sfnt-v1-sha256:82312690f7a5e14b7aea54a8232edf8a22bddefdbef880eae2fe653942ee9a96"
      local alias = Identity.tilesetFontAlias(ursaTsId, "remap")
      assert(alias and alias.fontId == "ursafont" and alias.sfntId == ursaSfntId)
      assert(Identity.tilesetFontAlias(ursaTsId, nil) ~= nil)
      assert(Identity.tilesetFontAlias(ursaTsId, "native") == nil)
      assert(Identity.matchesTilesetFontAlias(ursaTsId, "remap", ursaSfntId))
      assert(not Identity.matchesTilesetFontAlias(ursaTsId, "native", ursaSfntId))
      assert(
        not Identity.matchesTilesetFontAlias(
          ursaTsId,
          "remap",
          "sfnt-v1-sha256:" .. string.rep("0", 64)
        )
      )
    end
  )

  test("user library stages, persists, migrates, renames, and removes user tilesets", function()
    local previousJson = _G.json
    local function tagEmpty(v)
      if type(v) ~= "table" then
        return v
      end
      if next(v) == nil then
        return JSON.object()
      end
      local copy = {}
      for k, val in pairs(v) do
        copy[k] = tagEmpty(val)
      end
      if copy[1] ~= nil then
        return JSON.array(copy)
      end
      return copy
    end
    _G.json = {
      encode = function(v)
        return JSON.stringify(tagEmpty(v))
      end,
      decode = JSON.parse,
    }
    local ok, err = pcall(function()
      local prefs = {}
      local lib = Library.new(prefs)
      local pixels = "\255\255\255\255\0\0\0\255"
      local candidate1 = {
        assetKind = "tileset",
        path = "/tmp/sheet.png",
        tileWidth = 1,
        tileHeight = 1,
        columns = 2,
        rows = 1,
        count = 2,
        marginX = 0,
        marginY = 0,
        spacingX = 0,
        spacingY = 0,
        hasExplicitMap = false,
        characters = { " ", "!" },
        tilePixels = pixels,
        defaultColorMode = "remap",
        defaultMaskMode = "textmode",
      }
      local candidate2 = U.copy(candidate1)
      candidate2.hasExplicitMap = true
      candidate2.charPath = "/tmp/sheet.char"
      candidate2.characters = { "A", "B" }

      local stage1 = lib:stageTileset(candidate1, "Sheet Auto")
      lib:commit(stage1)
      -- Same image with a different .char map produces a distinct ID and coexists in the library
      local stage2 = lib:stageTileset(candidate2, "Sheet Char")
      assert(not stage2.duplicate and stage2.id ~= stage1.id)
      lib:commit(stage2)

      -- Reload from preferences to verify schemaVersion=2 persistence and integrity checks
      local reloaded = Library.new(prefs)
      assert(not reloaded.error, tostring(reloaded.error))
      local count = reloaded:usage()
      assert(count == 2)
      local res1 = reloaded:resource(stage1.id)
      assert(res1.tilePixels == pixels and res1.portableTileset.id == stage1.tilesetId)

      local foundUser = false
      for _, entry in ipairs(reloaded:catalog()) do
        assert(entry.id ~= "ursafont-tileset", "UrsaFont tileset should not be bundled")
        if entry.id == stage2.id then
          foundUser = true
          local ref, kind = reloaded:portableReference(entry)
          assert(kind == "tileset" and ref and ref.id == stage2.tilesetId)
        end
      end
      assert(foundUser)

      reloaded:rename(stage1.id, "Renamed Sheet")
      assert(reloaded.tilesetRecords[stage1.id].displayName == "Renamed Sheet")
      reloaded:remove(stage1.id)
      assert(reloaded:usage() == 1)

      -- A tileset saved with a locale-dependent ID keeps its local key but exports the verified ID.
      local legacy = U.copy(candidate2)
      legacy.characters = { "ä", "z" }
      legacy.tilePixels = "\255\0\0\255\0\255\0\255"
      legacy.sha256 = nil
      legacy.portableTileset = {
        id = "tileset-v1-sha256:47859d52dafd182bd157f853d61b252cf44f75ef5899a306c1eef3ca04969e41",
      }
      local staged = reloaded:stageTileset(legacy, "Earlier tileset")
      reloaded:commit(staged)
      local oldLibrary = Library.new(prefs)
      local canonical =
        "tileset-v1-sha256:398dae03b86ee3ba008113cb1a1fe7d33aaf39fe55919e80d1570901498e37bf"
      local entry = { id = staged.id, sha256 = staged.sha256, assetKind = "tileset", kind = "user" }
      local ref = oldLibrary:portableReference(entry)
      assert(ref and ref.id == canonical)
      assert(oldLibrary.cache[staged.id] == nil)
      assert(oldLibrary.tilesetRecords[staged.id].tilesetId == legacy.portableTileset.id)
      local exportedRef = Loader.reference({
        kind = "tileset",
        source = { kind = "user", id = staged.id, sha256 = staged.sha256 },
        portableTileset = legacy.portableTileset,
        colorMode = "native",
      }, function(id, digest)
        return oldLibrary:resource(id, digest)
      end)
      assert(exportedRef and exportedRef.id == canonical and exportedRef.colorMode == "native")
    end)
    _G.json = previousJson
    if not ok then
      error(err)
    end
  end)

  test("codec migrates v4.1 tilesets and validates v4.2 layer names", function()
    local tsId = "tileset-v1-sha256:" .. string.rep("c", 64)
    local fontId = "sfnt-v1-sha256:" .. string.rep("a", 64)
    local function makeDoc(extra, version)
      local layer = {
        id = "base",
        visible = true,
        opacity = 1,
        blendMode = "normal",
        offsetX = 0,
        offsetY = 0,
        rotationZ = 0,
        grid = { cols = 1, rows = 1, cellWidth = 8, cellHeight = 8 },
        cells = {
          encoding = "object-rows-v1",
          rows = JSON.array({
            JSON.array({
              {
                x = 0,
                y = 0,
                character = "A",
                foreground = "#ffffffff",
                background = "#00000000",
                transform = { invert = false, flipX = false, flipY = false, rotation = 0 },
              },
            }),
          }),
        },
      }
      for k, v in pairs(extra or {}) do
        layer[k] = v
      end
      return JSON.stringify({
        format = "textmode.document",
        formatVersion = version or "4.1.0",
        frames = JSON.array({ { durationMs = 100, layers = JSON.array({ layer }) } }),
      })
    end

    local decoded = Codec.decode(
      makeDoc({ name = "Ignored old extension", tileset = { id = tsId, name = "UrsaFont" } })
    )
    assert(decoded.ok and decoded.document.formatVersion == "4.2.0")
    assert(decoded.warnings[1].message:find("4.1.0 will be migrated to 4.2.0", 1, true))
    assert(decoded.document.frames[1].layers[1].name == nil)
    assert(decoded.document.frames[1].layers[1].tileset.id == tsId)
    assert(decoded.document.frames[1].layers[1].tileset.colorMode == "remap")

    local native = Codec.decode(makeDoc({ tileset = { id = tsId, colorMode = "native" } }))
    assert(native.ok and native.document.frames[1].layers[1].tileset.colorMode == "native")

    local both = Codec.decode(makeDoc({ font = { id = fontId }, tileset = { id = tsId } }))
    assert(
      not both.ok
        and both.error.code == "INVALID_DOCUMENT"
        and both.error.path == "$.frames[0].layers[0].tileset"
    )

    local badMode = Codec.decode(makeDoc({ tileset = { id = tsId, colorMode = "tint" } }))
    assert(not badMode.ok and badMode.error.code == "INVALID_DOCUMENT")

    local recoveredKind
    local recovered = Codec.decodeWithFontRecovery(
      makeDoc({ tileset = { id = "invalid-tileset", name = "Custom" } }),
      nil,
      function(id, idx, name, kind)
        assert(id == "invalid-tileset" and idx == 1 and name == "Custom")
        recoveredKind = kind
      end
    )
    assert(recovered.ok and recoveredKind == "tileset")

    local named = Codec.decode(makeDoc({ name = "Credits" }, "4.2.0"))
    assert(named.ok and named.document.frames[1].layers[1].name == "Credits")
    for _, invalid in ipairs({ "", string.rep("a", 4097) }) do
      local badName = Codec.decode(makeDoc({ name = invalid }, "4.2.0"))
      assert(not badName.ok and badName.error.path == "$.frames[0].layers[0].name")
    end
    local unpairedSurrogate =
      makeDoc({ name = "placeholder" }, "4.2.0"):gsub('"placeholder"', '"\\ud800"', 1)
    local badSurrogate = Codec.decode(unpairedSurrogate)
    assert(not badSurrogate.ok and badSurrogate.error.path == "$.frames[0].layers[0].name")
    local atLimit = Codec.decode(makeDoc({ name = string.rep("a", 4094) .. "😀" }, "4.2.0"))
    assert(atLimit.ok and atLimit.document.frames[1].layers[1].name:sub(-4) == "😀")
    local overLimit = Codec.decode(makeDoc({ name = string.rep("a", 4095) .. "😀" }, "4.2.0"))
    assert(
      not overLimit.ok and overLimit.error.path == "$.frames[0].layers[0].name",
      "layer names must use the shared UTF-16 unit limit"
    )
  end)
end
