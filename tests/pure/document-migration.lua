-- Characterization tests for Schema v1 -> v2 upgrade, shared paint compaction,
-- profile reuse matching, grid resizing, and portable import target checks.
local Mock = require("tests.pure.helpers.mock")

return function(test)
  local function withFakeHost(fn)
    local oldApp, oldColorMode, oldImage, oldGrid, oldPoint, oldJson =
      app, ColorMode, Image, Grid, Point, json
    local JSON = require("src.core.json")
    ColorMode = { RGB = 0, GRAY = 1, INDEXED = 2, TILEMAP = 4 }
    Image = function(w, h, mode)
      return Mock.fakeImage(w, h, mode)
    end
    Grid = function(spec)
      return {
        tileSize = { width = spec[3] or 8, height = spec[4] or 8 },
        [1] = spec[1],
        [2] = spec[2],
        [3] = spec[3],
        [4] = spec[4],
      }
    end
    Point = function(x, y)
      return { x = x, y = y }
    end
    json = {
      encode = function(v)
        return JSON.stringify(v, { pretty = false })
      end,
      decode = function(s)
        return JSON.parse(s)
      end,
    }
    local unlinked = {}
    app = {
      pixelColor = Mock.pixelColor(),
      transaction = function(_, cb)
        cb()
      end,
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
    }
    local ok, err = xpcall(function()
      fn(unlinked)
    end, debug.traceback)
    app, ColorMode, Image, Grid, Point, json =
      oldApp, oldColorMode, oldImage, oldGrid, oldPoint, oldJson
    if not ok then
      error(err, 0)
    end
  end

  local function makeLayer(sprite, name, tileset, meta)
    local layer = {
      name = name,
      uuid = "uuid-" .. name,
      isTilemap = true,
      isGroup = false,
      isVisible = true,
      isEditable = true,
      sprite = sprite,
      parent = sprite,
      tileset = tileset,
      cels = {},
      properties = Mock.properties(meta),
    }
    function layer:cel(frameOrNumber)
      local n = type(frameOrNumber) == "number" and frameOrNumber or frameOrNumber.frameNumber
      for _, c in ipairs(self.cels) do
        if c.frameNumber == n then
          return c
        end
      end
      return nil
    end
    sprite.layers[#sprite.layers + 1] = layer
    return layer
  end

  local function addCel(sprite, layer, frameNumber, image, celMeta)
    local cel = {
      layer = layer,
      frame = sprite.frames[frameNumber],
      frameNumber = frameNumber,
      image = image,
      position = { x = 0, y = 0 },
      properties = Mock.properties(celMeta or {}),
    }
    layer.cels[#layer.cels + 1] = cel
    return cel
  end

  local function installProfileTilesets(sprite, id, name, glyphs, version)
    local U = require("src.core.util")
    local masks = sprite:newTileset(Grid({ 0, 0, 8, 8 }), 1)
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
      paint = sprite:newTileset(Grid({ 0, 0, 8, 8 }), 1)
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

  test("Model.upgradeToV2 merges v1 paint tilesets, preserves links, and bumps schema", function()
    withFakeHost(function()
      Mock.withModules({}, {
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
        local sprite = Mock.fakeSprite({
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
        local sharedImgA = Mock.fakeImage(2, 1, ColorMode.TILEMAP)
        sharedImgA:drawPixel(0, 0, tileA)
        addCel(sprite, layerA, 1, sharedImgA)
        addCel(sprite, layerA, 2, sharedImgA) -- linked cels
        local imgB = Mock.fakeImage(1, 1, ColorMode.TILEMAP)
        imgB:drawPixel(0, 0, tileB)
        addCel(sprite, layerB, 1, imgB)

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
  end)

  test(
    "Migrate.compactSharedPaint keeps used tiles and stamps and prunes unused profiles",
    function()
      withFakeHost(function()
        Mock.withModules({}, {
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
          local sprite = Mock.fakeSprite({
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
          local sharedPaint = sprite:newTileset(Grid({ 0, 0, 8, 8 }), 1)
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
          local img = Mock.fakeImage(1, 1, ColorMode.TILEMAP)
          img:drawPixel(0, 0, usedTile)
          addCel(sprite, layer, 1, img)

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
      end)
    end
  )

  test("Profile.findMatching reuses identical profiles and rejects differing metrics", function()
    withFakeHost(function()
      Mock.withModules({}, {
        "src.document.base",
        "src.document.transforms",
        "src.document.profile",
      }, function()
        local Profile = require("src.document.profile")
        local sprite = Mock.fakeSprite({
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
  end)

  test(
    "Edit.previewGridSize and Edit.resizeGrid compute canvas bounds and update sprite",
    function()
      withFakeHost(function()
        Mock.withModules({}, {
          "src.document.base",
          "src.document.transforms",
          "src.document.profile",
          "src.document.model",
          "src.document.validate",
          "src.document.edit",
        }, function()
          local Edit = require("src.document.edit")
          local sprite = Mock.fakeSprite({
            width = 32,
            height = 24,
            meta = {
              schemaVersion = 2,
              cellWidth = 8,
              cellHeight = 8,
              originX = 0,
              originY = 0,
              background = "transparent",
            },
          })
          local grow = Edit.previewGridSize(sprite, 6, 4)
          assert(
            grow.width == 48 and grow.height == 32 and grow.expandsRight and grow.expandsBottom
          )
          local shrink = Edit.previewGridSize(sprite, 2, 2)
          assert(
            shrink.width == 16 and shrink.height == 16 and shrink.hidesRight and shrink.hidesBottom
          )
          local cols, rows = Edit.resizeGrid(sprite, 6, 4)
          assert(cols == 6 and rows == 4 and sprite.width == 48 and sprite.height == 32)
        end)
      end)
    end
  )

  test("PortableImport.captureTarget and checkTarget reject stale sprite changes", function()
    withFakeHost(function()
      Mock.withModules({}, {
        "src.document.base",
        "src.document.transforms",
        "src.document.profile",
        "src.document.model",
        "src.document.portable_import",
      }, function()
        local PortableImport = require("src.document.portable_import")
        local newTarget = PortableImport.captureTarget()
        assert(newTarget.mode == "new")
        PortableImport.checkTarget(newTarget)

        local sprite = Mock.fakeSprite({
          width = 16,
          height = 16,
          frames = 1,
          meta = { schemaVersion = 2, cellWidth = 8, cellHeight = 8, originX = 0, originY = 0 },
        })
        local sharedPaint = sprite:newTileset(Grid({ 0, 0, 8, 8 }), 1)
        sharedPaint.properties("asemode", { schemaVersion = 2, role = "paint" })
        local layer =
          makeLayer(sprite, "Text", sharedPaint, { schemaVersion = 2, fontProfileId = "p1" })
        layer.stackIndex = 1
        app.sprite, app.frame = sprite, sprite.frames[1]

        local target = PortableImport.captureTarget(sprite, layer, sprite.frames[1])
        assert(target.mode == "add" and target.managed)
        PortableImport.checkTarget(target)

        sprite.width = 24
        local ok, err = pcall(PortableImport.checkTarget, target)
        assert(not ok and tostring(err):find("STALE_IMPORT", 1, true))
      end)
    end)
  end)
end
