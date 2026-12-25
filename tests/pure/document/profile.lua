local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

local function installProfileTilesets(sprite, id, name, glyphs, version)
  local U = require("src.core.util")
  local masks = sprite:newTileset(Host.Grid(0, 0, 8, 8), 1)
  masks.name = "Asemode masks: " .. name
  masks.properties("asemode", {
    schemaVersion = 1,
    role = "masks",
    fontProfileId = id,
    profileJson = json.encode({
      id = id,
      name = name,
      kind = "truetype",
      cellWidth = 8,
      cellHeight = 8,
      pixelSize = 8,
      originX = 0,
      baseline = 7,
      scale = 1,
      advance = 8,
      source = { kind = "bundled", id = name:lower(), sha256 = string.rep("a", 64) },
    }),
  })
  for _, key in ipairs(glyphs) do
    local tile = sprite:newTile(masks)
    tile.image:drawPixel(0, 0, app.pixelColor.rgba(255, 255, 255, 255))
    tile.properties("asemode", {
      schemaVersion = 1,
      glyphKey = key,
      imageHash = U.hash(tile.image.bytes),
    })
  end
  local paint
  if version == 1 then
    paint = sprite:newTileset(Host.Grid(0, 0, 8, 8), 1)
    paint.name = "Asemode paint: " .. name
    paint.properties("asemode", { schemaVersion = 1, role = "paint", fontProfileId = id })
  end
  return masks, paint
end

return function(test)
  test("Profile.findMatching reuses identical profiles and rejects differing metrics", function()
    Sandbox.withEnv({
      hostDefaults = true,
      globals = {
        Image = Host.fakeImage,
      },
      reload = {
        "src.document.base",
        "src.document.transforms",
        "src.document.profile",
        "src.document.stamp_state",
        "src.document.remap",
        "src.document.migrate",
      },
    }, function()
      local Profile = require("src.document.profile")
      local sprite = Host.fakeSprite({
        width = 8,
        height = 8,
        meta = { schemaVersion = 2, cellWidth = 8, cellHeight = 8, originX = 0, originY = 0 },
      })
      installProfileTilesets(sprite, "p1", "FontA", { "A" }, 2)
      local matching = {
        kind = "truetype",
        cellWidth = 8,
        cellHeight = 8,
        pixelSize = 8,
        originX = 0,
        baseline = 7,
        scale = 1,
        advance = 8,
        source = { kind = "bundled", id = "fonta", sha256 = string.rep("a", 64) },
      }
      assert(Profile.findMatching(sprite, matching) == "p1")
      local differentSize = {
        kind = "truetype",
        cellWidth = 8,
        cellHeight = 8,
        pixelSize = 12,
        originX = 0,
        baseline = 7,
        scale = 1,
        advance = 8,
        source = matching.source,
      }
      assert(Profile.findMatching(sprite, differentSize) == nil)
    end)
  end)

  test("default stamps prefer supported glyphs and preserve fallback order", function()
    Sandbox.withEnv({
      hostDefaults = true,
      reload = { "src.document.profile", "src.document.transforms" },
    }, function()
      local Profile = require("src.document.profile")
      local glyphs = {
        { glyphKey = "0", renderFallback = "space" },
        { glyphKey = "A" },
        { glyphKey = "B" },
      }
      local first, second = Profile.defaultStamps(glyphs)
      assert(first == "A" and second == "B")
      first, second = Profile.defaultStamps({
        glyphs = { ["0"] = { meta = { renderFallback = "space" } } },
        order = { "0", "Z" },
        supportedOrder = {},
      }, true)
      assert(first == "0" and second == "Z")
      local countOk, bytesOk = Profile.checkVariantBudget(65535, 1, 1)
      assert(not countOk and bytesOk)
      countOk, bytesOk = Profile.checkVariantBudget(511, 256, 256)
      assert(countOk and not bytesOk)
      local Transforms = require("src.document.transforms")
      local pc = app.pixelColor
      assert(
        Transforms.validFlags(pc.TILE_XFLIP | pc.TILE_YFLIP | pc.TILE_DFLIP)
          and not Transforms.validFlags(8)
      )
      assert(not Transforms.validFlags(-1) and not Transforms.validFlags(1.5))
    end)
  end)

  test("orientedTile bakes transformed variants for square and non-square profiles", function()
    Sandbox.withEnv({
      hostDefaults = true,
      globals = {
        Image = Host.fakeImage,
      },
      reload = { "src.document.base", "src.document.profile", "src.document.transforms" },
    }, function()
      local U = require("src.core.util")
      local Profile = require("src.document.profile")
      local Base = require("src.document.base")
      local sprite = Host.fakeSprite({
        width = 8,
        height = 8,
        meta = { schemaVersion = 1 },
      })

      local masksTileset = sprite:newTileset(Host.Grid(0, 0, 8, 8), 1)
      masksTileset.name = "masks"
      masksTileset.properties("asemode", {
        schemaVersion = 1,
        fontProfileId = "p1",
        role = "masks",
        profileJson = '{"cellWidth":8,"cellHeight":8,"name":"Test"}',
      })
      local maskTile = sprite:newTile(masksTileset)
      maskTile.properties("asemode", {
        schemaVersion = 1,
        glyphKey = "E",
        imageHash = U.hash(maskTile.image.bytes),
        fontProfileId = "p1",
      })

      local paintTileset = sprite:newTileset(Host.Grid(0, 0, 8, 8), 1)
      paintTileset.name = "paint"
      paintTileset.properties("asemode", {
        schemaVersion = 1,
        fontProfileId = "p1",
        role = "paint",
      })

      local flags = app.pixelColor.TILE_XFLIP
      local tileVal = Profile.orientedTile(sprite, "p1", "E", "#ffffffff", "#000000ff", flags)
      assert(tileVal == 1, "expected first variant at index 1 with 0 native flags")
      local createdTile = paintTileset:tile(1)
      local createdMeta = Base.meta(createdTile)
      assert(createdMeta and createdMeta.schemaVersion == 2, "tile must have schemaVersion 2")
      assert(createdMeta.orientation == flags, "tile must have orientation recorded in metadata")

      local otherTile = sprite:newTile(paintTileset)
      otherTile.properties("asemode", {
        schemaVersion = 1,
        fontProfileId = "p2",
        glyphKey = "E",
        foregroundRGBA = "#ffffffff",
        backgroundRGBA = "#00000000",
        orientation = 0,
        imageHash = U.hash(otherTile.image.bytes),
      })
      Profile.invalidate()
      local p1Variants = Profile.paintVariants(Profile.index(sprite, "p1"))
      local p2Variants = Profile.paintVariants({ sprite = sprite, id = "p2", paint = paintTileset })
      local variantKey = U.key("E", "#ffffffff", "#000000ff", flags)
      assert(p1Variants[variantKey] == 1, "profile p1 variant must remain indexed")
      assert(
        p2Variants[U.key("E", "#ffffffff", "#00000000", 0)] == 2,
        "shared paint variants must be partitioned by profile"
      )

      local layer = sprite:newLayer()
      layer.tileset = paintTileset
      local decodedMeta, decodedFlags = Profile.decode(layer, tileVal)
      assert(decodedMeta and decodedMeta.glyphKey == "E")
      assert(decodedFlags == flags, "decoded orientation flags must match baked orientation")

      local nsSprite = Host.fakeSprite({
        width = 8,
        height = 16,
        meta = { schemaVersion = 1 },
      })
      local nsMasks = nsSprite:newTileset(Host.Grid(0, 0, 8, 16), 1)
      nsMasks.name = "masks"
      nsMasks.properties("asemode", {
        schemaVersion = 1,
        fontProfileId = "ns",
        role = "masks",
        profileJson = '{"cellWidth":8,"cellHeight":16,"name":"Tall"}',
      })
      local nsMaskTile = nsSprite:newTile(nsMasks)
      nsMaskTile.properties("asemode", {
        schemaVersion = 1,
        glyphKey = "E",
        imageHash = U.hash(nsMaskTile.image.bytes),
        fontProfileId = "ns",
      })
      local nsPaint = nsSprite:newTileset(Host.Grid(0, 0, 8, 16), 1)
      nsPaint.name = "paint"
      nsPaint.properties("asemode", {
        schemaVersion = 1,
        fontProfileId = "ns",
        role = "paint",
      })
      local nsFlags = app.pixelColor.TILE_XFLIP | app.pixelColor.TILE_DFLIP
      local nsTileVal = Profile.orientedTile(nsSprite, "ns", "E", "#ffffffff", "#000000ff", nsFlags)
      assert(nsTileVal == 1, "expected first non-square variant at index 1 with 0 native flags")
      local nsCreated = nsPaint:tile(1)
      assert(nsCreated.image.width == 8 and nsCreated.image.height == 16)
      local nsMeta = Base.meta(nsCreated)
      assert(nsMeta and nsMeta.schemaVersion == 2 and nsMeta.orientation == nsFlags)
      local nsLayer = nsSprite:newLayer()
      nsLayer.tileset = nsPaint
      local nsDecodedMeta, nsDecodedFlags = Profile.decode(nsLayer, nsTileVal)
      assert(nsDecodedMeta and nsDecodedMeta.glyphKey == "E")
      assert(nsDecodedFlags == nsFlags, "decoded non-square orientation flags must match")
    end)
  end)
end
