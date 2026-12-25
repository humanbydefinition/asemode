local Identity = require("src.fonts.identity")
local JSON = require("src.core.json")

local function read(path)
  local f = assert(io.open(path, "rb"))
  local value = f:read("*a")
  f:close()
  return value
end

return function(test, T)
  test("font identity matches committed fixture", function()
    local golden = JSON.parse(read("tests/fixtures/font-identities.json"))
    assert(Identity.identify(read("assets/fonts/atascii.ttf")).id == golden["atascii.ttf"])
    T.throws(function()
      Identity.identify("invalid")
    end)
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
end
