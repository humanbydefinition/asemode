local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test, _T)
  local function withFakeHost(reload, fn)
    local unlinked = {}
    return Sandbox.withEnv({
      hostDefaults = true,
      globals = {
        Image = Host.fakeImage,
      },
      app = {
        command = {
          UnlinkCel = function()
            local cel = app.layer and app.frame and app.layer:cel(app.frame.frameNumber)
            if cel then
              unlinked[#unlinked + 1] = cel
              cel.image = cel.image:clone()
            end
            return true
          end,
        },
      },
      reload = reload,
    }, function()
      return fn(unlinked)
    end)
  end

  local function makeLayer(sprite, name, tileset, meta)
    local layer = sprite:newLayer()
    layer.name = name
    layer.uuid = "uuid-" .. name
    layer.isTilemap = true
    layer.tileset = tileset
    layer.properties("asemode", meta)
    return layer
  end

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

  local function addPaintTile(sprite, paint, id, glyph, fg, bg)
    local U = require("src.core.util")
    local tile = sprite:newTile(paint)
    tile.image:drawPixel(1, 1, app.pixelColor.rgba(255, 255, 255, 255))
    tile.properties("asemode", {
      schemaVersion = 1,
      fontProfileId = id,
      glyphKey = glyph,
      foregroundRGBA = fg,
      backgroundRGBA = bg,
      imageHash = U.hash(tile.image.bytes),
    })
    return tile.index
  end

  test("existing document metadata remains readable and writable", function()
    local Base = require("src.document.base")
    local stored = { schemaVersion = 1, cellWidth = 8 }
    local object = {
      properties = function(namespace, value)
        assert(namespace == "asemode")
        if value then
          stored = value
        end
        return stored
      end,
    }
    assert(Base.meta(object).cellWidth == 8)
    Base.setMeta(object, { schemaVersion = 1, cellWidth = 16 })
    assert(Base.meta(object).cellWidth == 16)
  end)

  test("Model.upgradeToV2 merges v1 paint tilesets, preserves links, and bumps schema", function()
    withFakeHost({
      "src.document.base",
      "src.document.transforms",
      "src.document.profile",
      "src.document.stamp_state",
      "src.document.validate",
      "src.document.remap",
      "src.document.migrate",
      "src.document.model",
    }, function()
      local Model = require("src.document.model")
      local Profile = require("src.document.profile")
      local Validate = require("src.document.validate")
      local sprite = Host.fakeSprite({
        width = 16,
        height = 16,
        frames = 2,
        meta = {
          schemaVersion = 1,
          cellWidth = 8,
          cellHeight = 8,
          originX = 0,
          originY = 0,
          background = "transparent",
        },
      })
      local _, paintA = installProfileTilesets(sprite, "p1", "FontA", { "A" }, 1)
      local _, paintB = installProfileTilesets(sprite, "p2", "FontB", { "B" }, 1)
      local tileA = addPaintTile(sprite, paintA, "p1", "A", "#ffffffff", "#00000000")
      local tileB = addPaintTile(sprite, paintB, "p2", "B", "#ffffffff", "#00000000")

      local layerA =
        makeLayer(sprite, "LayerA", paintA, { schemaVersion = 1, fontProfileId = "p1" })
      local layerB =
        makeLayer(sprite, "LayerB", paintB, { schemaVersion = 1, fontProfileId = "p2" })
      local sharedImgA = Host.fakeImage(2, 1, ColorMode.TILEMAP)
      sharedImgA:drawPixel(0, 0, tileA)
      sprite:newCel(layerA, 1, sharedImgA, { x = 0, y = 0 })
      sprite:newCel(layerA, 2, sharedImgA, { x = 0, y = 0 }) -- linked cels
      local imgB = Host.fakeImage(1, 1, ColorMode.TILEMAP)
      imgB:drawPixel(0, 0, tileB)
      sprite:newCel(layerB, 1, imgB, { x = 0, y = 0 })

      local sharedPaint = Model.upgradeToV2(sprite)
      assert(Model.meta(sprite).schemaVersion == 2)
      assert(layerA.tileset == sharedPaint and layerB.tileset == sharedPaint)
      assert(Model.meta(layerA).schemaVersion == 2 and Model.meta(layerB).schemaVersion == 2)
      -- Linked cels on LayerA remain linked after upgrade
      assert(layerA.cels[1].image.id == layerA.cels[2].image.id)
      -- Both old v1 paint tilesets were removed; only 2 masks + 1 shared paint remain
      assert(#sprite.tilesets == 3)
      -- Idempotent on already-v2 sprite
      assert(Model.upgradeToV2(sprite) == sharedPaint)
      Profile.invalidate()
      local issues = Validate.run(sprite)
      assert(#issues == 0, Validate.text(issues))
    end)
  end)

  test(
    "Migrate.compactSharedPaint keeps used tiles and stamps and prunes unused profiles",
    function()
      withFakeHost({
        "src.document.base",
        "src.document.transforms",
        "src.document.profile",
        "src.document.stamp_state",
        "src.document.validate",
        "src.document.remap",
        "src.document.migrate",
        "src.document.model",
      }, function()
        local Migrate = require("src.document.migrate")
        local Profile = require("src.document.profile")
        local Validate = require("src.document.validate")
        local JSON = require("src.core.json")
        local sprite = Host.fakeSprite({
          width = 8,
          height = 8,
          frames = 1,
          meta = {
            schemaVersion = 2,
            cellWidth = 8,
            cellHeight = 8,
            originX = 0,
            originY = 0,
            background = "transparent",
          },
        })
        local sharedPaint = sprite:newTileset(Host.Grid(0, 0, 8, 8), 1)
        sharedPaint.name = "Asemode paint"
        sharedPaint.properties("asemode", { schemaVersion = 2, role = "paint" })
        installProfileTilesets(sprite, "used", "UsedFont", { "A", "B" }, 2)
        installProfileTilesets(sprite, "orphan", "OrphanFont", { "C" }, 2)

        local orphanTile =
          addPaintTile(sprite, sharedPaint, "orphan", "C", "#ffffffff", "#00000000")
        local usedTile = addPaintTile(sprite, sharedPaint, "used", "A", "#ffffffff", "#00000000")
        local stampTile = addPaintTile(sprite, sharedPaint, "used", "B", "#ff0000ff", "#00000000")
        assert(orphanTile == 1 and usedTile == 2 and stampTile == 3)

        local layer = makeLayer(sprite, "Text", sharedPaint, {
          schemaVersion = 2,
          fontProfileId = "used",
          stampStateJson = JSON.stringify({
            version = 2,
            byProfile = {
              used = {
                primary = { glyph = "B", fg = "#ff0000ff", bg = "#00000000", flags = 0 },
              },
            },
          }, { pretty = false }),
        })
        local img = Host.fakeImage(1, 1, ColorMode.TILEMAP)
        img:drawPixel(0, 0, usedTile)
        sprite:newCel(layer, 1, img, { x = 0, y = 0 })

        local tileMap = Migrate.compactSharedPaint(sprite)
        -- Orphan tile removed; usedTile & stampTile compacted to indices 1 and 2
        assert(tileMap[orphanTile] == nil)
        assert(tileMap[usedTile] ~= nil and tileMap[stampTile] ~= nil)
        assert(layer.cels[1].image:getPixel(0, 0) == tileMap[usedTile])
        -- Orphan masks tileset deleted (only 1 masks + 1 shared paint remain)
        assert(#sprite.tilesets == 2)
        assert(#Profile.profiles(sprite) == 1 and Profile.profiles(sprite)[1].id == "used")
        local issues = Validate.run(sprite)
        assert(#issues == 0, Validate.text(issues))
      end)
    end
  )
end
