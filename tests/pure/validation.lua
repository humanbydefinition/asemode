return function(test)
  local previousApp, previousColorMode = app, ColorMode
  local previousBase = package.loaded["src.document.base"]
  local previousModel = package.loaded["src.document.model"]
  local previousProfile = package.loaded["src.document.profile"]
  local previousMigrate = package.loaded["src.document.migrate"]
  local previousRemap = package.loaded["src.document.remap"]
  local previousStampState = package.loaded["src.document.stamp_state"]
  app = {
    pixelColor = {
      TILE_XFLIP = 0x10000000,
      TILE_YFLIP = 0x20000000,
      TILE_DFLIP = 0x40000000,
      tileI = function(value)
        return value & 0xffff
      end,
      tileF = function(value)
        return value & 0x70000000
      end,
    },
  }
  ColorMode = { TILEMAP = 2 }
  local U = require("src.core.util")
  local model = {
    celOrigin = function(cel, geometry)
      return (cel.position.x - geometry.originX) // geometry.cellWidth,
        (cel.position.y - geometry.originY) // geometry.cellHeight
    end,
  }
  local profile = {}
  package.loaded["src.document.base"] = model
  package.loaded["src.document.model"] = model
  package.loaded["src.document.profile"] = profile
  package.loaded["src.document.validate"] = nil
  package.loaded["src.document.snapshot"] = nil
  package.loaded["src.document.edit"] = nil
  package.loaded["src.document.migrate"] = nil
  package.loaded["src.document.remap"] = nil
  package.loaded["src.document.stamp_state"] = nil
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
  local Validate = require("src.document.validate")
  local Snapshot = require("src.document.snapshot")
  local Edit = require("src.document.edit")

  local function fixture()
    local function image(bytes)
      return {
        width = 8,
        height = 8,
        bytes = bytes,
        isEmpty = function()
          return bytes == ""
        end,
      }
    end

    local function tileset(role)
      local tile = {
        image = image(role),
        meta = {
          schemaVersion = 1,
          glyphKey = "A",
          imageHash = U.hash(role),
          fontProfileId = "font",
          foregroundRGBA = "#ffffffff",
          backgroundRGBA = "#00000000",
        },
      }
      local ts = {
        true,
        true,
        name = role,
        meta = { fontProfileId = "font", role = role },
        grid = { tileSize = { width = 8, height = 8 } },
        tiles = { [0] = { image = image("") }, [1] = tile },
      }
      function ts:tile(i)
        return self.tiles[i]
      end
      return ts, tile
    end
    local masks = tileset("masks")
    local paint, paintTile = tileset("paint")
    local tileImage = { id = 1, colorMode = ColorMode.TILEMAP, width = 1, height = 1, value = 1 }
    function tileImage:pixels()
      local done = false
      return function()
        if done then
          return nil
        end
        done = true
        return setmetatable({ x = 0, y = 0 }, {
          __call = function()
            return self.value
          end,
        })
      end
    end

    function tileImage:getPixel()
      return self.value
    end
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
      geometry = { cellWidth = 8, cellHeight = 8, originX = 0, originY = 0 },
      index = {
        profile = { name = "Font", cellWidth = 8, cellHeight = 8 },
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

  test("valid text data passes validation and snapshot export", function()
    local sprite, layer = fixture()
    assert(#Validate.run(sprite, layer) == 0)
    Validate.requireValid(sprite, layer)
    assert(Edit.insert(sprite, layer, 1, "", 0, 0) == 0)
    local snapshot = Snapshot.capture(sprite, { layer }, 1)
    assert(snapshot.layers[1].rows[1][1].meta.glyphKey == "A")
  end)

  test("edited tile pixels block editing and export", function()
    local sprite, layer, _, tile = fixture()
    tile.image.bytes = "edited"
    local issues = Validate.run(sprite, layer)
    assert(Validate.text(issues):find("Glyph pixels were edited", 1, true))
    local ok, err = pcall(Edit.insert, sprite, layer, 1, "A", 0, 0)
    assert(not ok and tostring(err):find("Glyph pixels were edited", 1, true))
    ok, err = pcall(Snapshot.capture, sprite, { layer }, 1)
    assert(not ok and tostring(err):find("Glyph pixels were edited", 1, true))
  end)

  test("foreign tiles and off-grid cels identify their location", function()
    local sprite, layer, cel, tile = fixture()
    tile.meta.glyphKey = nil
    cel.position.x = 1
    local text = Validate.text(Validate.run(sprite, layer))
    assert(text:find("Missing glyph metadata", 1, true))
    assert(text:find("Text: Foreign tile in frame 1 at cell 0,0", 1, true))
    assert(text:find("Text: Cel is not aligned in frame 1", 1, true))
    assert(not pcall(Snapshot.capture, sprite, { layer }, 1))
  end)

  test("oriented tile variants pass validation on square and non-square fonts", function()
    local sprite, layer, _, tile = fixture()
    tile.meta.schemaVersion = 2
    tile.meta.orientation = app.pixelColor.TILE_XFLIP
    assert(#Validate.run(sprite, layer) == 0)
    Validate.requireValid(sprite, layer)
  end)

  test("Schema v2 validates per-cel profiles on one shared paint tileset", function()
    local sprite, layer, cel, firstTile = fixture()
    local masks = sprite.tilesets[1]
    local paint = sprite.tilesets[2]
    sprite.meta.schemaVersion = 2
    layer.meta.schemaVersion = 2
    paint.meta = { schemaVersion = 2, role = "paint" }
    sprite.sharedPaint = paint
    firstTile.meta.fontProfileId = "font"

    local secondMask = {
      image = {
        width = 8,
        height = 8,
        bytes = "mask-p2",
        isEmpty = function()
          return false
        end,
      },
      meta = { schemaVersion = 1, glyphKey = "B", imageHash = U.hash("mask-p2") },
    }
    masks.tiles[1] = masks.tiles[1]
    local secondMasks = setmetatable({
      name = "masks p2",
      grid = { tileSize = { width = 8, height = 8 } },
      tiles = { [0] = masks:tile(0), [1] = secondMask },
      meta = { schemaVersion = 1, fontProfileId = "p2", role = "masks" },
    }, {
      __len = function(self)
        return #self.tiles + 1
      end,
    })
    function secondMasks:tile(index)
      return self.tiles[index]
    end
    local secondPaintTile = {
      image = {
        width = 8,
        height = 8,
        bytes = "paint-p2",
        isEmpty = function()
          return false
        end,
      },
      meta = {
        schemaVersion = 1,
        fontProfileId = "p2",
        glyphKey = "B",
        imageHash = U.hash("paint-p2"),
        foregroundRGBA = "#ffffffff",
        backgroundRGBA = "#00000000",
      },
    }
    paint.tiles[2] = secondPaintTile
    local secondIndex = {
      profile = { name = "Font 2", cellWidth = 8, cellHeight = 8 },
      masks = secondMasks,
      paint = paint,
      glyphs = { B = { meta = {} } },
      order = { "B" },
    }
    local secondCel = {
      frameNumber = 2,
      position = { x = 0, y = 0 },
      image = { id = 2, colorMode = ColorMode.TILEMAP, width = 1, height = 1, value = 2 },
      meta = { fontProfileId = "p2", portableOpacity = 0.5 },
    }
    function secondCel.image:pixels()
      local done = false
      return function()
        if done then
          return nil
        end
        done = true
        return setmetatable({ x = 0, y = 0 }, {
          __call = function()
            return self.value
          end,
        })
      end
    end
    layer.cels[2] = secondCel
    layer.meta.fontProfileId = "font"
    sprite.celsByFrame[2] = secondCel
    sprite.profileEntries = {
      { id = "font", profile = sprite.index.profile },
      { id = "p2", profile = secondIndex.profile, masks = secondMasks },
    }
    sprite.profileIndexes = { font = sprite.index, p2 = secondIndex }
    sprite.tilesets = { masks, secondMasks, paint }

    assert(#Validate.run(sprite, layer) == 0, Validate.text(Validate.run(sprite, layer)))
    assert(model.celProfileId(sprite, layer, 1) == "font")
    local resolved, isOverride, resolvedCel = model.celProfileId(sprite, layer, 2)
    assert(resolved == "p2" and isOverride and resolvedCel == secondCel)

    secondCel.meta.fontProfileId = "missing"
    assert(Validate.text(Validate.run(sprite, layer)):find("Unknown cel font profile", 1, true))
    secondCel.meta.fontProfileId = "p2"
    secondCel.image.id = cel.image.id
    assert(
      Validate.text(Validate.run(sprite, layer))
        :find("Linked cels use different font profiles", 1, true)
    )
    secondCel.image.id = 2
    secondCel.image.value = 1
    assert(Validate.text(Validate.run(sprite, layer)):find("Foreign font tile in frame 2", 1, true))
    secondCel.image.value = 2

    secondMask.image.bytes = "edited"
    assert(
      #Validate.run(sprite, layer, { frame = 1 }) == 0,
      "scoped validation inspected an unused profile"
    )
    assert(Validate.text(Validate.run(sprite, layer)):find("Glyph pixels were edited", 1, true))
  end)

  -- Teardown: restore document modules and host environment
  package.loaded["src.document.validate"] = nil
  package.loaded["src.document.snapshot"] = nil
  package.loaded["src.document.edit"] = nil
  package.loaded["src.document.migrate"] = previousMigrate
  package.loaded["src.document.remap"] = previousRemap
  package.loaded["src.document.stamp_state"] = previousStampState
  package.loaded["src.document.base"] = previousBase
  package.loaded["src.document.model"] = previousModel
  package.loaded["src.document.profile"] = previousProfile
  app, ColorMode = previousApp, previousColorMode
end
