local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  local function withValidation(fn)
    local model = {
      celOrigin = function(cel, geometry)
        return (cel.position.x - geometry.originX) // geometry.cellWidth,
          (cel.position.y - geometry.originY) // geometry.cellHeight
      end,
    }
    local profile = {}
    function model.supportedSchema(version)
      return version == 1 or version == 2
    end

    function model.schemaVersion(sprite)
      return sprite.meta and sprite.meta.schemaVersion
    end

    function model.meta(object)
      return object.meta or {}
    end

    function model.geometry(sprite)
      return sprite.geometry
    end

    function model.coverage()
      return { firstCol = 0, firstRow = 0, columns = 1, rows = 1 }
    end

    function model.layers(sprite)
      return sprite.layers
    end

    function model.layerManaged(layer)
      return layer.isTilemap and (layer.meta.schemaVersion == 1 or layer.meta.schemaVersion == 2)
    end

    function model.celProfileId(_, layer, celOrFrame)
      local cel = type(celOrFrame) == "table" and celOrFrame.image and celOrFrame
        or layer:cel(type(celOrFrame) == "number" and celOrFrame or celOrFrame.frameNumber)
      local override = cel and cel.meta and cel.meta.fontProfileId
      return override or layer.meta.fontProfileId, override ~= nil, cel
    end

    function model.layerProfiles(sprite, layer)
      local result = { [layer.meta.fontProfileId] = true }
      for _, cel in ipairs(layer.cels) do
        local id = model.celProfileId(sprite, layer, cel)
        result[id] = true
      end
      return result
    end

    function model.sharedPaintTileset(sprite)
      return sprite.sharedPaint
    end

    function model.textLayer(_, layer)
      return model.layerManaged(layer)
    end

    function model.editable()
      return "font"
    end

    function profile.invalidate() end
    function profile.profiles(sprite)
      return sprite.profileEntries or { { id = "font", profile = sprite.index.profile } }
    end

    function profile.index(sprite, id)
      return (sprite.profileIndexes and sprite.profileIndexes[id]) or sprite.index
    end

    function profile.decode(layer, value)
      local tile = layer.tileset:tile(value)
      return tile and tile.meta, 0
    end

    return Sandbox.withEnv({
      hostDefaults = true,
      modules = {
        ["src.document.base"] = model,
        ["src.document.model"] = model,
        ["src.document.profile"] = profile,
      },
      reload = {
        "src.document.validate",
        "src.document.snapshot",
        "src.document.edit",
        "src.document.migrate",
        "src.document.remap",
        "src.document.stamp_state",
        "src.document.transforms",
      },
    }, function()
      local U = require("src.core.util")
      local Validate = require("src.document.validate")
      local Snapshot = require("src.document.snapshot")
      local Edit = require("src.document.edit")

      local function makeImage(bytes, width, height)
        local img = Host.fakeImage(width or 8, height or 8, 0)
        if bytes ~= "" then
          img:drawPixel(0, 0, 1)
        end
        img.bytes = bytes
        return img
      end

      local function fixture(cellWidth, cellHeight)
        cellWidth = cellWidth or 8
        cellHeight = cellHeight or 8
        local function tileset(role)
          local ts = Host.fakeTileset(cellWidth, cellHeight, 2)
          ts.name = role
          ts.meta = { fontProfileId = "font", role = role }
          ts:tile(0).image = makeImage("", cellWidth, cellHeight)
          local tile = ts:tile(1)
          tile.image = makeImage(role, cellWidth, cellHeight)
          tile.meta = {
            schemaVersion = 1,
            glyphKey = "A",
            imageHash = U.hash(role),
            fontProfileId = "font",
            foregroundRGBA = "#ffffffff",
            backgroundRGBA = "#00000000",
          }
          return ts, tile
        end
        local masks = tileset("masks")
        local paint, paintTile = tileset("paint")
        local tileImage = Host.fakeImage(1, 1, ColorMode.TILEMAP)
        tileImage:drawPixel(0, 0, 1)
        local cel = { frameNumber = 1, position = { x = 0, y = 0 }, image = tileImage }
        local layer = {
          name = "Text",
          isTilemap = true,
          meta = { schemaVersion = 1, fontProfileId = "font" },
          tileset = paint,
          cels = { cel },
        }
        local celsByFrame = { [1] = cel }
        function layer:cel(frame)
          local number = type(frame) == "table" and frame.frameNumber or frame
          return celsByFrame[number]
        end
        local sprite = {
          isValid = true,
          meta = { schemaVersion = 1 },
          geometry = { cellWidth = cellWidth, cellHeight = cellHeight, originX = 0, originY = 0 },
          index = {
            profile = { name = "Font", cellWidth = cellWidth, cellHeight = cellHeight },
            masks = masks,
            paint = paint,
            glyphs = { A = true },
            order = { "A" },
          },
          layers = { layer },
          frames = { true },
          tilesets = { masks, paint },
        }
        sprite.properties = function()
          return sprite.meta
        end
        layer.sprite = sprite
        sprite.celsByFrame = celsByFrame
        layer._celsByFrame = celsByFrame
        return sprite, layer, cel, paintTile
      end

      return fn(Validate, Snapshot, Edit, U, fixture, makeImage)
    end)
  end

  local function hasIssue(issues, layerName, col, row)
    for _, issue in ipairs(issues) do
      if
        issue.layer == layerName
        and issue.col == col
        and issue.row == row
        and type(issue.message) == "string"
        and issue.message ~= ""
      then
        return true
      end
    end
    return false
  end

  test("valid text data passes validation and snapshot export", function()
    withValidation(function(Validate, Snapshot, Edit, _, fixture)
      local sprite, layer = fixture()
      assert(#Validate.run(sprite, layer) == 0)
      Validate.requireValid(sprite, layer)
      assert(Edit.insert(sprite, layer, 1, "", 0, 0) == 0)
      local snapshot = Snapshot.capture(sprite, { layer }, 1)
      assert(snapshot.layers[1].rows[1][1].meta.glyphKey == "A")
    end)
  end)

  test("edited tile pixels block editing and export", function()
    withValidation(function(Validate, Snapshot, Edit, _, fixture)
      local sprite, layer, _, tile = fixture()
      tile.image.bytes = "edited"
      local issues = Validate.run(sprite, layer)
      assert(#issues == 2)
      assert(hasIssue(issues, nil, nil, nil))
      assert(hasIssue(issues, "Text", 0, 0))
      assert(not pcall(Edit.insert, sprite, layer, 1, "A", 0, 0))
      assert(not pcall(Snapshot.capture, sprite, { layer }, 1))
    end)
  end)

  test("foreign tiles and off-grid cels identify their location", function()
    withValidation(function(Validate, Snapshot, _, _, fixture)
      local sprite, layer, cel, tile = fixture()
      tile.meta.glyphKey = nil
      cel.position.x = 1
      local issues = Validate.run(sprite, layer)
      assert(#issues == 3)
      assert(hasIssue(issues, nil, nil, nil))
      assert(hasIssue(issues, "Text", 0, 0))
      assert(hasIssue(issues, "Text", nil, nil))
      assert(not pcall(Snapshot.capture, sprite, { layer }, 1))
    end)
  end)

  test("oriented tile variants pass validation on square and non-square fonts", function()
    withValidation(function(Validate, _, _, _, fixture)
      local pc = app.pixelColor
      local sprite, layer, _, tile = fixture(8, 8)
      tile.meta.schemaVersion = 2
      tile.meta.orientation = pc.TILE_XFLIP
      assert(#Validate.run(sprite, layer) == 0)
      Validate.requireValid(sprite, layer)

      local nsSprite, nsLayer, nsCel, nsTile = fixture(8, 16)
      nsTile.meta.schemaVersion = 2
      nsTile.meta.orientation = pc.TILE_XFLIP | pc.TILE_YFLIP
      assert(#Validate.run(nsSprite, nsLayer) == 0)
      nsTile.meta.orientation = pc.TILE_DFLIP
      assert(#Validate.run(nsSprite, nsLayer) == 0)

      nsCel.image:drawPixel(0, 0, pc.tile(1, pc.TILE_XFLIP | pc.TILE_YFLIP))
      assert(#Validate.run(nsSprite, nsLayer) == 0)

      nsCel.image:drawPixel(0, 0, pc.tile(1, pc.TILE_DFLIP))
      local issues = Validate.run(nsSprite, nsLayer)
      assert(#issues == 1 and hasIssue(issues, "Text", 0, 0))
    end)
  end)

  test("Schema v2 validates per-cel profiles on one shared paint tileset", function()
    withValidation(function(Validate, _, _, U, fixture, makeImage)
      local sprite, layer, cel, firstTile = fixture()
      local masks = sprite.tilesets[1]
      local paint = sprite.tilesets[2]
      sprite.meta.schemaVersion = 2
      layer.meta.schemaVersion = 2
      paint.meta = { schemaVersion = 2, role = "paint" }
      sprite.sharedPaint = paint
      firstTile.meta.fontProfileId = "font"

      local secondMasks = Host.fakeTileset(8, 8, 2)
      secondMasks.name = "masks p2"
      secondMasks.meta = { schemaVersion = 1, fontProfileId = "p2", role = "masks" }
      secondMasks._tiles[0] = masks:tile(0)
      local secondMask = secondMasks:tile(1)
      secondMask.image = makeImage("mask-p2")
      secondMask.meta = { schemaVersion = 1, glyphKey = "B", imageHash = U.hash("mask-p2") }
      local secondPaintTile = {
        image = makeImage("paint-p2"),
        meta = {
          schemaVersion = 1,
          fontProfileId = "p2",
          glyphKey = "B",
          imageHash = U.hash("paint-p2"),
          foregroundRGBA = "#ffffffff",
          backgroundRGBA = "#00000000",
        },
      }
      paint._tiles[2] = secondPaintTile
      local secondIndex = {
        profile = { name = "Font 2", cellWidth = 8, cellHeight = 8 },
        masks = secondMasks,
        paint = paint,
        glyphs = { B = { meta = {} } },
        order = { "B" },
      }
      local secondImage = Host.fakeImage(1, 1, ColorMode.TILEMAP)
      secondImage:drawPixel(0, 0, 2)
      local secondImageId = secondImage.id
      local secondCel = {
        frameNumber = 2,
        position = { x = 0, y = 0 },
        image = secondImage,
        meta = { fontProfileId = "p2", portableOpacity = 0.5 },
      }
      layer.cels[2] = secondCel
      layer.meta.fontProfileId = "font"
      sprite.celsByFrame[2] = secondCel
      sprite.profileEntries = {
        { id = "font", profile = sprite.index.profile },
        { id = "p2", profile = secondIndex.profile, masks = secondMasks },
      }
      sprite.profileIndexes = { font = sprite.index, p2 = secondIndex }
      sprite.tilesets = { masks, secondMasks, paint }

      assert(#Validate.run(sprite, layer) == 0)

      secondCel.meta.fontProfileId = "missing"
      local missingIssues = Validate.run(sprite, layer)
      assert(#missingIssues == 2)
      assert(hasIssue(missingIssues, "Text", nil, nil))
      assert(hasIssue(missingIssues, "Text", 0, 0))

      secondCel.meta.fontProfileId = "p2"
      secondCel.image.id = cel.image.id
      local linkedIssues = Validate.run(sprite, layer)
      assert(#linkedIssues == 1 and hasIssue(linkedIssues, "Text", nil, nil))

      secondCel.image.id = secondImageId
      secondCel.image:drawPixel(0, 0, 1)
      local foreignIssues = Validate.run(sprite, layer)
      assert(#foreignIssues == 1 and hasIssue(foreignIssues, "Text", 0, 0))
      secondCel.image:drawPixel(0, 0, 2)

      secondMask.image.bytes = "edited"
      assert(
        #Validate.run(sprite, layer, { frame = 1 }) == 0,
        "scoped validation inspected an unused profile"
      )
      local editedIssues = Validate.run(sprite, layer)
      assert(#editedIssues == 1 and hasIssue(editedIssues, nil, nil, nil))
    end)
  end)
end
