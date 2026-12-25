return function(test)
  -- Setup: mock app and model meta operations
  local oldApp = app
  local savedBase = package.loaded["src.document.base"]
  local savedModel = package.loaded["src.document.model"]
  local savedState = package.loaded["src.document.stamp_state"]
  local savedProfile = package.loaded["src.document.profile"]
  local layer = { meta = { schemaVersion = 1, fontProfileId = "font", unrelated = "kept" } }
  local sprite = { profiles = { { id = "font" }, { id = "font-2" } } }
  layer.sprite = sprite
  local transactions = 0
  app = {
    sprite = sprite,
    layer = layer,
    pixelColor = { TILE_XFLIP = 0x10000000, TILE_YFLIP = 0x20000000, TILE_DFLIP = 0x40000000 },
    transaction = function(_, fn)
      transactions = transactions + 1
      fn()
    end,
  }
  local mockBase = {
    meta = function(value)
      local copy = {}
      for key, entry in pairs(value.meta) do
        copy[key] = entry
      end
      return copy
    end,
    setMeta = function(value, meta)
      value.meta = meta
    end,
  }
  package.loaded["src.document.base"] = mockBase
  package.loaded["src.document.model"] = mockBase
  package.loaded["src.document.profile"] = {
    profiles = function(value)
      return value.profiles
    end,
  }
  package.loaded["src.document.stamp_state"] = nil
  local State = require("src.document.stamp_state")
  local JSON = require("src.core.json")
  local value = {
    primary = { glyph = "A", fg = "#123456ff", bg = "#789abc80", flags = 0x10000000 },
    secondary = { glyph = "Ω", fg = "#abcdef12", bg = "#012345ff", flags = 0x60000000 },
  }

  test("stamp state preserves semantic values and other layer metadata", function()
    assert(State.write(sprite, layer, value))
    assert(not State.write(sprite, layer, value))
    assert(transactions == 1 and layer.meta.unrelated == "kept")
    local restored = assert(State.read(layer))
    assert(restored.primary.glyph == "A" and restored.primary.flags == 0x10000000)
    assert(restored.secondary.glyph == "Ω" and restored.secondary.fg == "#abcdef12")
    local withoutSecondary = { primary = value.primary }
    assert(State.write(sprite, layer, withoutSecondary))
    assert(State.read(layer).secondary == nil)
  end)

  test("stamp state rejects malformed data and never writes to an inactive layer", function()
    local invalid = {
      '{"version":2,"primary":{}}',
      '{"version":1,"primary":{"glyph":"AB","fg":"#123456ff","bg":"#123456ff","flags":0},"secondary":null}',
      '{"version":1,"primary":{"glyph":"A","fg":"bad","bg":"#123456ff","flags":0},"secondary":null}',
      '{"version":1,"primary":{"glyph":"A","fg":"#123456ff","bg":"#123456ff","flags":8},"secondary":null}',
      "not json",
    }
    for _, raw in ipairs(invalid) do
      layer.meta.stampStateJson = raw
      local result, problem = State.read(layer)
      assert(result == nil and problem)
    end
    app.sprite = {}
    assert(not pcall(State.write, sprite, layer, value))
    app.sprite = sprite
  end)

  test("stamp state isolates profiles, migrates v1, and prunes removed profiles", function()
    layer.meta.stampStateJson = JSON.stringify({
      version = 1,
      primary = value.primary,
      secondary = value.secondary,
    })
    assert(State.read(layer, "font").primary.glyph == "A")
    assert(State.read(layer, "font-2") == nil)

    local other = {
      primary = { glyph = "B", fg = "#ffffffff", bg = "#00000000", flags = 0 },
    }
    assert(State.write(sprite, layer, other, "font-2"))
    assert(State.read(layer, "font").primary.glyph == "A")
    assert(State.read(layer, "font-2").primary.glyph == "B")
    local stored = JSON.parse(layer.meta.stampStateJson)
    assert(stored.version == 2 and stored.byProfile.font and stored.byProfile["font-2"])
    assert(not State.replaceProfiles(layer, {
      font = assert(State.read(layer, "font")),
      ["font-2"] = assert(State.read(layer, "font-2")),
    }), "Replacing a normalized stamp map should be idempotent")

    sprite.profiles = { { id = "font" } }
    assert(State.write(sprite, layer, value, "font"))
    stored = JSON.parse(layer.meta.stampStateJson)
    assert(stored.byProfile.font and stored.byProfile["font-2"] == nil)
  end)

  -- Teardown: restore app and model modules
  package.loaded["src.document.base"] = savedBase
  package.loaded["src.document.model"] = savedModel
  package.loaded["src.document.profile"] = savedProfile
  package.loaded["src.document.stamp_state"] = savedState
  app = oldApp
end
