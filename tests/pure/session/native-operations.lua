local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  local function withPolicy(fn)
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
    local context = { sprite = sprite, layer = regular, range = { isEmpty = true, layers = {} } }

    return Sandbox.withEnv({
      hostDefaults = true,
      modules = {
        ["src.document.model"] = {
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
        },
      },
      reload = { "src.document.flatten", "src.session.native_operations" },
    }, function()
      local policy = require("src.session.native_operations")
      local function action(name, params)
        return policy.classify(name, params, context).action
      end
      return fn({
        policy = policy,
        action = action,
        context = context,
        sprite = sprite,
        group = group,
        textLayer = textLayer,
        regular = regular,
        tilemap = tilemap,
      })
    end)
  end

  local function withFlatten(fn)
    local sprite = {}
    local group = { parent = sprite, isVisible = true }
    local nested = { parent = group, isVisible = false, marked = true }
    local hidden = { parent = sprite, isVisible = false, marked = true }
    local normal = { parent = sprite, isVisible = true, isImage = true }
    sprite.leaves = { nested, hidden, normal }

    return Sandbox.withEnv({
      hostDefaults = true,
      modules = {
        ["src.document.model"] = {
          layers = function(target)
            return target.leaves
          end,
          markedLayer = function(_, layer)
            return layer.marked
          end,
        },
      },
      reload = { "src.document.flatten" },
    }, function()
      local Flatten = require("src.document.flatten")
      return fn(Flatten, sprite, group, nested, hidden, normal)
    end)
  end

  test("native operation policy protects all pixel filters in mixed sprites", function()
    withPolicy(function(fx)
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
        local result = fx.policy.classify(name, nil, fx.context)
        assert(
          result.action == "block"
            and type(result.message) == "table"
            and #result.message > 0
            and result.message[1] ~= ""
            and not result.tip
        )
        fx.context.sprite = { layers = { fx.regular } }
        assert(fx.action(name) == "allow", name .. " blocked a regular sprite")
        fx.context.sprite = nil
        assert(fx.action(name) == "allow", name .. " blocked without a sprite")
        fx.context.sprite = fx.sprite
      end
      assert(fx.action("Fill") == "allow" and fx.action("Undo") == "allow")
    end)
  end)

  test("insert text protects only the active Asemode layer", function()
    withPolicy(function(fx)
      assert(fx.action("PasteText") == "allow", "regular layer in a mixed sprite was blocked")
      fx.context.layer = fx.tilemap
      assert(fx.action("PasteText") == "allow", "regular tilemap in a mixed sprite was blocked")
      fx.context.layer = fx.textLayer
      local result = fx.policy.classify("PasteText", nil, fx.context)
      assert(
        result.action == "block"
          and type(result.message) == "table"
          and #result.message > 0
          and result.message[1] ~= ""
          and not result.tip
      )
    end)
  end)

  test("native paste protects only the active Asemode layer", function()
    withPolicy(function(fx)
      assert(fx.action("Paste") == "allow", "regular pixel layer was blocked")
      fx.context.layer = fx.tilemap
      assert(fx.action("Paste") == "allow", "regular tilemap was blocked")
      fx.context.layer = fx.textLayer
      local result = fx.policy.classify("Paste", nil, fx.context)
      assert(
        result.action == "block"
          and type(result.message) == "table"
          and #result.message > 0
          and result.message[1] ~= ""
          and not result.tip
      )
      assert(fx.action("Copy") == "allow" and fx.action("CopyMerged") == "allow")
    end)
  end)

  test("native operations allow sprites with ordinary pixel and tilemap layers", function()
    withPolicy(function(fx)
      fx.context.sprite = { layers = { fx.regular, fx.tilemap } }
      fx.context.range = { isEmpty = true, layers = {} }
      for _, layer in ipairs({ fx.regular, fx.tilemap }) do
        fx.context.layer = layer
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
          assert(fx.action(command) == "allow", command .. " blocked an ordinary layer")
        end
        assert(fx.action("Rotate", { target = "sprite", angle = "90" }) == "allow")
        assert(fx.action("Flip", { target = "canvas", orientation = "vertical" }) == "allow")
      end
    end)
  end)

  test("native operation policy preserves existing protection scopes", function()
    withPolicy(function(fx)
      assert(fx.action("SpriteSize") == "block" and fx.action("CanvasSize") == "block")
      assert(fx.action("ChangePixelFormat", { format = "rgb" }) == "allow")
      assert(fx.action("ChangePixelFormat", { format = "rgb", ui = "true" }) == "block")
      assert(fx.action("ChangePixelFormat") == "block")
      assert(fx.action("ConvertLayer", { to = "layer" }) == "allow")
      fx.context.layer = fx.textLayer
      assert(fx.action("ConvertLayer", { to = "layer" }) == "block")
      assert(fx.action("ConvertLayer", { to = "tilemap" }) == "allow")
      fx.context.layer = fx.regular
      assert(fx.action("FlattenLayers") == "block")
      assert(fx.action("FlattenLayers", { visibleOnly = "true" }) == "block")
      fx.group.isVisible = false
      assert(fx.action("FlattenLayers", { visibleOnly = "true" }) == "allow")
      fx.group.isVisible = true
      local rotation =
        fx.policy.classify("Rotate", { target = "sprite", angle = "-90" }, fx.context)
      assert(
        rotation.action == "replace" and rotation.operation == "rotate" and rotation.angle == -90
      )
      assert(fx.action("Rotate", { target = "mask", angle = "90" }) == "allow")
      assert(fx.action("Rotate", { target = "sprite", angle = "45" }) == "allow")
      local flip =
        fx.policy.classify("Flip", { target = "canvas", orientation = "vertical" }, fx.context)
      assert(
        flip.action == "replace" and flip.operation == "flip" and flip.orientation == "vertical"
      )
      assert(fx.policy.classify("Flip", {}, fx.context).orientation == "horizontal")
      assert(fx.action("Flip", { target = "mask", orientation = "horizontal" }) == "allow")
    end)
  end)

  test("LinkCels blocks only selections with conflicting cel profiles", function()
    withPolicy(function(fx)
      local first = { layer = fx.textLayer, frameNumber = 1, profileId = "font-a" }
      local second = { layer = fx.textLayer, frameNumber = 2, profileId = "font-a" }
      fx.context.range = { cels = { first, second } }
      assert(fx.action("LinkCels") == "allow")
      second.profileId = "font-b"
      local result = fx.policy.classify("LinkCels", nil, fx.context)
      assert(
        result.action == "block"
          and type(result.message) == "table"
          and #result.message > 0
          and result.message[1] ~= ""
          and not result.tip
      )
      fx.context.range = { cels = { first, { layer = fx.regular, profileId = "font-b" } } }
      assert(fx.action("LinkCels") == "allow", "ordinary cels do not need a font check")
      fx.context.range = { cels = {} }
    end)
  end)

  test("tile drawing mode commands are guarded only on active Asemode layers", function()
    withPolicy(function(fx)
      -- Regular pixel and regular tilemap layers allow all mode switches.
      for _, candidate in ipairs({ fx.regular, fx.tilemap }) do
        fx.context.layer = candidate
        fx.context.tilemapMode = TilemapMode.TILES
        assert(fx.action("ToggleTilesMode") == "allow")
        assert(fx.action("TilesetMode", { mode = "auto" }) == "allow")
        assert(fx.action("TilesetMode", { mode = "stack" }) == "allow")
        assert(fx.action("TilesetMode", { mode = "manual" }) == "allow")
      end

      -- Active Asemode layer blocks leaving Tiles mode and blocks non-Manual tileset modes.
      fx.context.layer = fx.textLayer
      fx.context.tilemapMode = TilemapMode.TILES
      local toggleOut = fx.policy.classify("ToggleTilesMode", nil, fx.context)
      assert(
        toggleOut.action == "block" and type(toggleOut.tip) == "string" and not toggleOut.message
      )

      -- Toggling INTO Tiles mode from Pixels mode is always allowed.
      fx.context.tilemapMode = TilemapMode.PIXELS
      assert(fx.action("ToggleTilesMode") == "allow")

      -- Manual tileset mode is allowed; Auto, Stack, and omitted (defaults to Auto) are blocked.
      assert(fx.action("TilesetMode", { mode = "manual" }) == "allow")
      for _, params in ipairs({ { mode = "auto" }, { mode = "stack" }, {} }) do
        local result = fx.policy.classify("TilesetMode", params, fx.context)
        assert(result.action == "block" and type(result.tip) == "string" and not result.message)
      end
    end)
  end)

  test("flatten protects selected groups, all-layers default, and visible-only scope", function()
    withFlatten(function(Flatten, sprite, group, _, hidden, normal)
      assert(Flatten.affectsTextLayers(sprite, { isEmpty = true, layers = {} }, false))
      assert(Flatten.affectsTextLayers(sprite, { isEmpty = false, layers = { normal } }, false))
      assert(Flatten.affectsTextLayers(sprite, { isEmpty = false, layers = { group } }, false))
      assert(
        not Flatten.affectsTextLayers(sprite, { isEmpty = false, layers = { normal, {} } }, false)
      )
      assert(Flatten.affectsTextLayers(sprite, {}, true))
      group.isVisible = false
      assert(not Flatten.affectsTextLayers(sprite, {}, true))
      hidden.isVisible = true
      assert(Flatten.affectsTextLayers(sprite, {}, true))
    end)
  end)
end
