local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  test("remapping decodes linked images once before replacing them", function()
    local decoded = 0
    local mockBase = {
      meta = function()
        return { fontProfileId = "source" }
      end,
      celProfileId = function()
        return "source", false
      end,
      layerManaged = function()
        return true
      end,
      layers = function(s)
        return s.layers or {}
      end,
    }
    Sandbox.withEnv({
      hostDefaults = true,
      modules = {
        ["src.document.base"] = mockBase,
        ["src.document.model"] = mockBase,
        ["src.document.profile"] = {
          decode = function(_, value)
            if value == 0 then
              return nil, 0
            end
            decoded = decoded + 1
            return { glyphKey = "A", foregroundRGBA = "fg", backgroundRGBA = "bg" }, value
          end,
          orientedTile = function(_, id, glyph, fg, bg, flags)
            assert(id == "target" and glyph == "A" and fg == "fg" and bg == "bg")
            return flags + 100
          end,
        },
      },
      reload = { "src.document.remap" },
    }, function()
      local Remap = require("src.document.remap")
      local shared = Host.fakeImage(3, 1, ColorMode.TILEMAP, { 3, 3, 0 })
      local first, linked = { image = shared }, { image = shared }
      local other = { image = Host.fakeImage(2, 1, ColorMode.TILEMAP, { 3, 4 }) }
      local layer = { cels = { first, linked, other } }
      Remap.layers({}, { { layer = layer, id = "source", targetId = "target" } }, function(flags)
        return flags + 10
      end)
      assert(first.image:getPixel(0, 0) == 113 and first.image:getPixel(1, 0) == 113)
      assert(
        other.image:getPixel(0, 0) == 113 and other.image:getPixel(1, 0) == 114 and decoded == 2
      )
      assert(linked.image == shared, "only one linked cel should be assigned")
    end)
  end)

  test("cel remapping isolates source and target pairs and unlinks only subsets", function()
    local unlinked, decoded = 0, 0
    local mockBase = {
      layerManaged = function(candidate)
        return candidate.isTilemap
      end,
      layers = function(s)
        return s.layers or {}
      end,
    }
    Sandbox.withEnv({
      hostDefaults = true,
      app = {
        command = {
          UnlinkCel = function()
            unlinked = unlinked + 1
            local frameNumber = app.frame.frameNumber
            for _, cel in ipairs(app.layer.cels) do
              if cel.frameNumber == frameNumber then
                cel.image = cel.image:clone()
              end
            end
          end,
        },
      },
      modules = {
        ["src.document.base"] = mockBase,
        ["src.document.model"] = mockBase,
        ["src.document.profile"] = {
          decode = function(_, value)
            decoded = decoded + 1
            return { glyphKey = "A", foregroundRGBA = "fg", backgroundRGBA = "bg" }, 0
          end,
          orientedTile = function(_, targetId, _, _, _, flags)
            return (targetId == "target-a" and 1000 or 2000) + flags
          end,
        },
      },
      reload = { "src.document.remap" },
    }, function()
      local Remap = require("src.document.remap")
      local layer = { uuid = "layer", isTilemap = true, cels = {} }
      local shared = Host.fakeImage(2, 1, ColorMode.TILEMAP, { 3, 0 })
      for frameNumber = 1, 2 do
        layer.cels[frameNumber] = {
          layer = layer,
          frameNumber = frameNumber,
          frame = { frameNumber = frameNumber },
          image = shared,
        }
      end
      local regularLayer = { uuid = "regular", isTilemap = false, cels = {} }
      local crossLayerImage = Host.fakeImage(2, 1, ColorMode.TILEMAP, { 3, 0 })
      layer.cels[3] = {
        layer = layer,
        frameNumber = 3,
        frame = { frameNumber = 3 },
        image = crossLayerImage,
      }
      regularLayer.cels[1] = {
        layer = regularLayer,
        frameNumber = 4,
        frame = { frameNumber = 4 },
        image = crossLayerImage,
      }
      local sprite = { layers = { layer, regularLayer } }
      Remap.cels(sprite, {
        { layer = layer, cel = layer.cels[1], sourceId = "source", targetId = "target-a" },
        { layer = layer, cel = layer.cels[2], sourceId = "source", targetId = "target-b" },
      })
      assert(unlinked == 2, "different target profiles must unlink both selected linked cels")
      assert(layer.cels[1].image:getPixel(0, 0) == 1000)
      assert(layer.cels[2].image:getPixel(0, 0) == 2000, "source-target caches must stay isolated")
      assert(decoded == 2, "each source-target pair must decode its tile independently")
      Remap.cels(sprite, {
        { layer = layer, cel = layer.cels[3], sourceId = "source", targetId = "target-a" },
      })
      assert(unlinked == 3, "a linked regular-layer peer must force the Asemode cel to unlink")
      assert(regularLayer.cels[1].image == crossLayerImage, "remap must preserve the regular peer")
    end)
  end)
end
