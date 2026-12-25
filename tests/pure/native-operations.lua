return function(test)
  local names = { "src.document.model", "src.document.flatten", "src.session.native_operations" }
  local saved = {}
  for _, name in ipairs(names) do
    saved[name] = package.loaded[name]
  end
  local sprite = {}
  local group = { parent = sprite, isVisible = true }
  local textLayer = {
    parent = group,
    marked = true,
    managed = true,
    isVisible = false,
    isTilemap = true,
  }
  local regular = { parent = sprite, isImage = true }
  local tilemap = { parent = sprite, isTilemap = true }
  sprite.layers = { regular, textLayer }
  package.loaded["src.document.model"] = {
    hasMarkedLayers = function(value)
      if not value then
        return false
      end
      for _, item in ipairs(value.layers) do
        if item.marked then
          return true
        end
      end
      return false
    end,
    layers = function(value)
      return value.layers
    end,
    markedLayer = function(_, layer)
      return layer and layer.marked or false
    end,
    layerManaged = function(layer)
      return layer and layer.managed or false
    end,
    celProfileId = function(_, _, cel)
      return cel.profileId
    end,
  }
  package.loaded["src.document.flatten"] = nil
  package.loaded["src.session.native_operations"] = nil
  local policy = require("src.session.native_operations")
  local context = { sprite = sprite, layer = regular, range = { isEmpty = true, layers = {} } }
  local function action(name, params)
    return policy.classify(name, params, context).action
  end

  test("native operation policy protects all pixel filters in mixed sprites", function()
    for _, name in ipairs({
      "ReplaceColor",
      "InvertColor",
      "BrightnessContrast",
      "HueSaturation",
      "ColorCurve",
      "Outline",
      "ConvolutionMatrix",
      "Despeckle",
    }) do
      local result = policy.classify(name, nil, context)
      assert(result.action == "block" and result.message[1]:find("tile pixels", 1, true))
      assert(result.message[2]:find("separate pixel-art sprite", 1, true))
      context.sprite = { layers = { regular } }
      assert(action(name) == "allow", name .. " blocked a regular sprite")
      context.sprite = nil
      assert(action(name) == "allow", name .. " blocked without a sprite")
      context.sprite = sprite
    end
    assert(action("Fill") == "allow" and action("Undo") == "allow")
  end)

  test("insert text protects only the active Asemode layer", function()
    assert(action("PasteText") == "allow", "regular layer in a mixed sprite was blocked")
    context.layer = tilemap
    assert(action("PasteText") == "allow", "regular tilemap in a mixed sprite was blocked")
    context.layer = textLayer
    local result = policy.classify("PasteText", nil, context)
    assert(result.action == "block" and result.message[1]:find("Insert Text", 1, true))
    context.layer = regular
  end)

  test("native paste protects only the active Asemode layer", function()
    assert(action("Paste") == "allow", "regular pixel layer was blocked")
    context.layer = tilemap
    assert(action("Paste") == "allow", "regular tilemap was blocked")
    context.layer = textLayer
    local result = policy.classify("Paste", nil, context)
    assert(result.action == "block" and #result.message == 2)
    assert(result.message[1]:find("Native Paste", 1, true))
    assert(result.message[2]:find("Selection > Copy and Paste", 1, true))
    assert(action("Copy") == "allow" and action("CopyMerged") == "allow")
    context.layer = regular
  end)

  test("native operations allow sprites with ordinary pixel and tilemap layers", function()
    local originalSprite, originalLayer = context.sprite, context.layer
    context.sprite = { layers = { regular, tilemap } }
    context.range = { isEmpty = true, layers = {} }
    for _, layer in ipairs({ regular, tilemap }) do
      context.layer = layer
      for _, command in ipairs({
        "SpriteSize",
        "CanvasSize",
        "ChangePixelFormat",
        "FlattenLayers",
        "ConvertLayer",
        "PasteText",
        "Paste",
        "ReplaceColor",
        "InvertColor",
        "BrightnessContrast",
        "HueSaturation",
        "ColorCurve",
        "Outline",
        "ConvolutionMatrix",
        "Despeckle",
      }) do
        assert(action(command) == "allow", command .. " blocked an ordinary layer")
      end
      assert(action("Rotate", { target = "sprite", angle = "90" }) == "allow")
      assert(action("Flip", { target = "canvas", orientation = "vertical" }) == "allow")
    end
    context.sprite, context.layer = originalSprite, originalLayer
  end)

  test("native operation policy preserves existing protection scopes", function()
    assert(action("SpriteSize") == "block" and action("CanvasSize") == "block")
    assert(action("ChangePixelFormat", { format = "rgb" }) == "allow")
    assert(action("ChangePixelFormat", { format = "rgb", ui = "true" }) == "block")
    assert(action("ChangePixelFormat") == "block")
    assert(action("ConvertLayer", { to = "layer" }) == "allow")
    context.layer = textLayer
    assert(action("ConvertLayer", { to = "layer" }) == "block")
    assert(action("ConvertLayer", { to = "tilemap" }) == "allow")
    context.layer = regular
    assert(action("FlattenLayers") == "block")
    assert(action("FlattenLayers", { visibleOnly = "true" }) == "block")
    group.isVisible = false
    assert(action("FlattenLayers", { visibleOnly = "true" }) == "allow")
    group.isVisible = true
    local rotation = policy.classify("Rotate", { target = "sprite", angle = "-90" }, context)
    assert(
      rotation.action == "replace" and rotation.operation == "rotate" and rotation.angle == -90
    )
    assert(action("Rotate", { target = "mask", angle = "90" }) == "allow")
    assert(action("Rotate", { target = "sprite", angle = "45" }) == "allow")
    local flip = policy.classify("Flip", { target = "canvas", orientation = "vertical" }, context)
    assert(flip.action == "replace" and flip.operation == "flip" and flip.orientation == "vertical")
    assert(policy.classify("Flip", {}, context).orientation == "horizontal")
    assert(action("Flip", { target = "mask", orientation = "horizontal" }) == "allow")
  end)

  test("LinkCels blocks only selections with conflicting cel profiles", function()
    local first = { layer = textLayer, frameNumber = 1, profileId = "font-a" }
    local second = { layer = textLayer, frameNumber = 2, profileId = "font-a" }
    context.range = { cels = { first, second } }
    assert(action("LinkCels") == "allow")
    second.profileId = "font-b"
    local result = policy.classify("LinkCels", nil, context)
    assert(result.action == "block" and result.message[1]:find("different Asemode fonts", 1, true))
    assert(result.message[2]:find("same font", 1, true))
    context.range = { cels = { first, { layer = regular, profileId = "font-b" } } }
    assert(action("LinkCels") == "allow", "ordinary cels do not need a font check")
    context.range = { cels = {} }
  end)

  test("tile drawing mode commands are guarded only on active Asemode layers", function()
    local previousTilemapMode = TilemapMode
    TilemapMode = { PIXELS = 0, TILES = 1 }
    local originalLayer = context.layer

    -- Regular pixel and regular tilemap layers allow all mode switches.
    for _, candidate in ipairs({ regular, tilemap }) do
      context.layer = candidate
      context.tilemapMode = TilemapMode.TILES
      assert(action("ToggleTilesMode") == "allow")
      assert(action("TilesetMode", { mode = "auto" }) == "allow")
      assert(action("TilesetMode", { mode = "stack" }) == "allow")
      assert(action("TilesetMode", { mode = "manual" }) == "allow")
    end

    -- Active Asemode layer blocks leaving Tiles mode and blocks non-Manual tileset modes.
    context.layer = textLayer
    context.tilemapMode = TilemapMode.TILES
    local toggleOut = policy.classify("ToggleTilesMode", nil, context)
    assert(
      toggleOut.action == "block" and type(toggleOut.tip) == "string" and not toggleOut.message
    )

    -- Toggling INTO Tiles mode from Pixels mode is always allowed.
    context.tilemapMode = TilemapMode.PIXELS
    assert(action("ToggleTilesMode") == "allow")

    -- Manual tileset mode is allowed; Auto, Stack, and omitted (defaults to Auto) are blocked.
    assert(action("TilesetMode", { mode = "manual" }) == "allow")
    for _, params in ipairs({ { mode = "auto" }, { mode = "stack" }, {} }) do
      local result = policy.classify("TilesetMode", params, context)
      assert(result.action == "block" and type(result.tip) == "string" and not result.message)
    end

    context.layer = originalLayer
    context.tilemapMode = nil
    TilemapMode = previousTilemapMode
  end)

  for _, name in ipairs(names) do
    package.loaded[name] = saved[name]
  end
end
