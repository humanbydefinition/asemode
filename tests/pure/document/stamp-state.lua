local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  local function withStampState(fn)
    local layer = { meta = { schemaVersion = 1, fontProfileId = "font", unrelated = "kept" } }
    local sprite = { profiles = { { id = "font" }, { id = "font-2" } } }
    layer.sprite = sprite
    local transactions = 0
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
    local value = {
      primary = { glyph = "A", fg = "#123456ff", bg = "#789abc80", flags = 0x10000000 },
      secondary = { glyph = "Ω", fg = "#abcdef12", bg = "#012345ff", flags = 0x60000000 },
    }

    return Sandbox.withEnv({
      hostDefaults = true,
      app = {
        sprite = sprite,
        layer = layer,
        transaction = function(_, cb)
          transactions = transactions + 1
          cb()
        end,
      },
      modules = {
        ["src.document.base"] = mockBase,
        ["src.document.model"] = mockBase,
        ["src.document.profile"] = {
          profiles = function(target)
            return target.profiles
          end,
        },
      },
      reload = { "src.document.stamp_state" },
    }, function()
      local State = require("src.document.stamp_state")
      local JSON = require("src.core.json")
      return fn({
        State = State,
        JSON = JSON,
        sprite = sprite,
        layer = layer,
        value = value,
        getTransactions = function()
          return transactions
        end,
      })
    end)
  end

  test("stamp state preserves semantic values and other layer metadata", function()
    withStampState(function(fx)
      assert(fx.State.write(fx.sprite, fx.layer, fx.value))
      assert(not fx.State.write(fx.sprite, fx.layer, fx.value))
      assert(fx.getTransactions() == 1 and fx.layer.meta.unrelated == "kept")
      local restored = assert(fx.State.read(fx.layer))
      assert(restored.primary.glyph == "A" and restored.primary.flags == 0x10000000)
      assert(restored.secondary.glyph == "Ω" and restored.secondary.fg == "#abcdef12")
      local withoutSecondary = { primary = fx.value.primary }
      assert(fx.State.write(fx.sprite, fx.layer, withoutSecondary))
      assert(fx.State.read(fx.layer).secondary == nil)
    end)
  end)

  test("stamp state rejects malformed data and never writes to an inactive layer", function()
    withStampState(function(fx)
      local invalid = {
        '{"version":2,"primary":{}}',
        '{"version":1,"primary":{"glyph":"AB","fg":"#123456ff","bg":"#123456ff","flags":0},"secondary":null}',
        '{"version":1,"primary":{"glyph":"A","fg":"bad","bg":"#123456ff","flags":0},"secondary":null}',
        '{"version":1,"primary":{"glyph":"A","fg":"#123456ff","bg":"#123456ff","flags":8},"secondary":null}',
        "not json",
      }
      for _, raw in ipairs(invalid) do
        fx.layer.meta.stampStateJson = raw
        local result, problem = fx.State.read(fx.layer)
        assert(result == nil and problem)
      end
      app.sprite = {}
      assert(not pcall(fx.State.write, fx.sprite, fx.layer, fx.value))
      app.sprite = fx.sprite
    end)
  end)

  test("stamp state isolates profiles, migrates v1, and prunes removed profiles", function()
    withStampState(function(fx)
      fx.layer.meta.stampStateJson = fx.JSON.stringify({
        version = 1,
        primary = fx.value.primary,
        secondary = fx.value.secondary,
      })
      assert(fx.State.read(fx.layer, "font").primary.glyph == "A")
      assert(fx.State.read(fx.layer, "font-2") == nil)

      local other = {
        primary = { glyph = "B", fg = "#ffffffff", bg = "#00000000", flags = 0 },
      }
      assert(fx.State.write(fx.sprite, fx.layer, other, "font-2"))
      assert(fx.State.read(fx.layer, "font").primary.glyph == "A")
      assert(fx.State.read(fx.layer, "font-2").primary.glyph == "B")
      local stored = fx.JSON.parse(fx.layer.meta.stampStateJson)
      assert(stored.version == 2 and stored.byProfile.font and stored.byProfile["font-2"])
      assert(not fx.State.replaceProfiles(fx.layer, {
        font = assert(fx.State.read(fx.layer, "font")),
        ["font-2"] = assert(fx.State.read(fx.layer, "font-2")),
      }), "Replacing a normalized stamp map should be idempotent")

      fx.sprite.profiles = { { id = "font" } }
      assert(fx.State.write(fx.sprite, fx.layer, fx.value, "font"))
      stored = fx.JSON.parse(fx.layer.meta.stampStateJson)
      assert(stored.byProfile.font and stored.byProfile["font-2"] == nil)
    end)
  end)
end
