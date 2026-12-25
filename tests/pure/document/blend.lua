local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  local expected = {
    { "normal", "NORMAL" },
    { "additive", "ADDITION" },
    { "multiply", "MULTIPLY" },
    { "screen", "SCREEN" },
    { "subtract", "SUBTRACT" },
    { "darken", "DARKEN" },
    { "lighten", "LIGHTEN" },
    { "overlay", "OVERLAY" },
    { "softLight", "SOFT_LIGHT" },
    { "hardLight", "HARD_LIGHT" },
    { "colorDodge", "COLOR_DODGE" },
    { "colorBurn", "COLOR_BURN" },
    { "difference", "DIFFERENCE" },
    { "exclusion", "EXCLUSION" },
    { "hslHue", "HSL_HUE" },
    { "hslSaturation", "HSL_SATURATION" },
    { "hslColor", "HSL_COLOR" },
    { "hslLuminosity", "HSL_LUMINOSITY" },
    { "divide", "DIVIDE" },
  }

  local function makeStub()
    local stub = { SRC = 99 }
    for index, entry in ipairs(expected) do
      stub[entry[2]] = index - 1
    end
    return stub
  end

  local function withBlend(fn, extraOpts)
    local stub = makeStub()
    local opts = {
      hostDefaults = true,
      globals = { BlendMode = stub },
      modules = extraOpts and extraOpts.modules or nil,
      reload = { "src.document.blend" },
    }
    if extraOpts and extraOpts.reload then
      for _, name in ipairs(extraOpts.reload) do
        opts.reload[#opts.reload + 1] = name
      end
    end
    return Sandbox.withEnv(opts, function()
      local Blend = require("src.document.blend")
      return fn(Blend, stub)
    end)
  end

  test("all 19 portable blend modes map to Aseprite constants and back", function()
    withBlend(function(Blend, stub)
      assert(#expected == 19)
      assert(Blend.blend("normal") == 0)
      for _, entry in ipairs(expected) do
        local name, native = entry[1], entry[2]
        assert(Blend.blend(name) == stub[native], name .. " must map to " .. native)
        assert(Blend.blendName(stub[native]) == name, native .. " must map back to " .. name)
      end
    end)
  end)

  test("unknown and unmappable blend modes fail without a fallback", function()
    withBlend(function(Blend, stub)
      local ok, err = pcall(Blend.blend, "customBlend")
      assert(not ok and tostring(err):find("UNSUPPORTED_BLEND_MODE: customBlend", 1, true))
      ok, err = pcall(Blend.blendName, stub.SRC)
      assert(not ok and tostring(err):find("UNSUPPORTED_BLEND_MODE: native blend mode 99", 1, true))
      ok, err = pcall(Blend.blendName, -1)
      assert(not ok and tostring(err):find("UNSUPPORTED_BLEND_MODE", 1, true))
    end)
  end)

  test("a missing host constant breaks only its own mode", function()
    withBlend(function(Blend, stub)
      local divide = BlendMode.DIVIDE
      BlendMode.DIVIDE = nil
      local ok, err = pcall(Blend.blend, "divide")
      assert(not ok and tostring(err):find("UNSUPPORTED_BLEND_MODE: divide", 1, true))
      assert(Blend.blendName(stub.MULTIPLY) == "multiply")
      ok, err = pcall(Blend.blendName, 18)
      assert(not ok and tostring(err):find("UNSUPPORTED_BLEND_MODE: native blend mode 18", 1, true))
      BlendMode.DIVIDE = divide
      BlendMode = nil
      ok, err = pcall(Blend.blend, "normal")
      assert(not ok and tostring(err):find("UNSUPPORTED_BLEND_MODE: normal", 1, true))
      ok, err = pcall(Blend.blendName, 0)
      assert(not ok and tostring(err):find("UNSUPPORTED_BLEND_MODE: native blend mode 0", 1, true))
    end)
  end)

  test("portable import accepts all 19 blend modes and rejects unknown names", function()
    withBlend(function()
      local Import = require("src.document.portable_import")
      local JSON = require("src.core.json")
      local function readFixture(path)
        local file = assert(io.open(path, "rb"))
        local content = file:read("*a")
        file:close()
        return content
      end
      local base = readFixture("tests/fixtures/portable/v4-single-layer.json")
      for _, entry in ipairs(expected) do
        local document = JSON.parse(base)
        document.frames[1].layers[1].blendMode = entry[1]
        local result = Import.read(JSON.stringify(document))
        assert(
          result.ok,
          entry[1] .. " must import: " .. tostring(result.error and result.error.code)
        )
      end
      local fixture = Import.read(readFixture("tests/test-documents/blend-modes.textmode.json"))
      assert(fixture.ok, fixture.error and fixture.error.message)
      assert(#fixture.document.frames[1].layers == 19)
      for index, entry in ipairs(expected) do
        assert(fixture.document.frames[1].layers[index].blendMode == entry[1])
      end
      assert(fixture.document.frames[2].layers[1].id == "hslHue")
      assert(fixture.document.frames[2].layers[1].blendMode == "divide")
      local document = JSON.parse(base)
      document.frames[1].layers[1].blendMode = "customBlend"
      local rejected = Import.read(JSON.stringify(document))
      assert(not rejected.ok and rejected.error.code == "UNSUPPORTED_BLEND_MODE")
      assert(rejected.error.path == "$.frames[0].layers[0].blendMode")
    end, {
      modules = {
        ["src.document.model"] = {},
        ["src.document.profile"] = {},
        ["src.fonts.loader"] = { ensureCharacters = function() end },
        ["src.document.transforms"] = {},
      },
      reload = { "src.document.portable_import" },
    })
  end)
end
