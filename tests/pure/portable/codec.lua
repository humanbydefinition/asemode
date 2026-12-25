local Builders = require("tests.pure.helpers.builders")
local Codec = require("src.portable.codec")
local JSON = require("src.core.json")

local function read(path)
  local f = assert(io.open(path, "rb"))
  local value = f:read("*a")
  f:close()
  return value
end

return function(test, T)
  test("duration totals retain fractional tails at the safe integer boundary", function()
    local prefix = '{"format":"textmode.document","formatVersion":"4.0.0","frames":['
    local frames = '{"durationMs":9007199254740990,"layers":[]},'
      .. '{"durationMs":0.5,"layers":[]},{"durationMs":0.5,"layers":[]}'
    assert(Codec.decode(prefix .. frames .. "]}").ok)
    local overflow = Codec.decode(prefix .. frames .. ',{"durationMs":5e-324,"layers":[]}]}')
    assert(not overflow.ok and overflow.error.code == "LIMIT_EXCEEDED")
  end)

  test("codec rejects older fixture", function()
    local result = Codec.decode(read("tests/fixtures/portable/v3-single-layer.json"))
    assert(not result.ok and result.error.code == "UNSUPPORTED_VERSION")
    local invalid = Codec.decode("[]")
    assert(not invalid.ok and invalid.error.code and invalid.error.path == "$")
    local limited =
      Codec.decode(read("tests/fixtures/portable/v3-single-layer.json"), { maxBytes = 1 })
    assert(not limited.ok and limited.error.code == "LIMIT_EXCEEDED")
  end)

  test("document migration warning has a field label and concise message", function()
    local result = Codec.decode(read("tests/fixtures/portable/v4-single-layer.json"))
    assert(result.ok and #result.warnings == 1)
    local warning = result.warnings[1]
    assert(warning.code == "DOCUMENT_VERSION_MIGRATED")
    assert(type(warning.label) == "string" and warning.label ~= "")
    assert(type(warning.message) == "string" and warning.message ~= "")
    assert(warning.message:find("4.0.0", 1, true))
    assert(warning.message:find(Codec.version, 1, true))
  end)

  test("font ID recovery is opt-in, bounded, and keeps other validation strict", function()
    local content = read("tests/test-documents/invalid-font-id.textmode.json")
    local strict = Codec.decode(content)
    assert(not strict.ok and strict.error.code == "INVALID_DOCUMENT")
    local recovered = {}
    local result = Codec.decodeWithFontRecovery(content, nil, function(id, sourceIndex, name)
      recovered[sourceIndex] = { id = id, name = name }
    end)
    assert(result.ok and recovered[1] and not result.document.frames[1].layers[1].font)
    local doc = JSON.parse(read("tests/fixtures/portable/v4-single-layer.json"))
    doc.frames[1].layers[1].font = JSON.object({ id = string.rep("x", 4097) })
    local tooLong = Codec.decodeWithFontRecovery(JSON.stringify(doc), nil, function()
      error("must not recover")
    end)
    assert(not tooLong.ok and tooLong.error.code == "LIMIT_EXCEEDED")
    doc.frames[1].layers[1].font.id = "invalid"
    doc.frames[1].layers[1].cells.rows[1][1].foreground.r = 256
    local malformed = Codec.decodeWithFontRecovery(JSON.stringify(doc), nil, function() end)
    assert(not malformed.ok and malformed.error.path:find("foreground", 1, true))
    local limited = Codec.decodeWithFontRecovery(content, { maxBytes = 1 }, function() end)
    assert(not limited.ok and limited.error.code == "LIMIT_EXCEEDED")
    T.throws(function()
      Codec.decodeWithFontRecovery(content, {
        checkpoint = function()
          error("canceled")
        end,
      }, function() end)
    end)
  end)

  test("legacy Create project JSON returns actionable format guidance", function()
    local Codec = require("src.portable.codec")
    local legacy = Codec.decode('{"format":"create.textmode.art.project","version":1}')
    assert(not legacy.ok and legacy.error.code == "UNSUPPORTED_FORMAT")
    assert(legacy.error.path == "$.format")
    assert(legacy.error.message:find("Create", 1, true))
    assert(legacy.error.message:find("Textmode Document", 1, true))
    local unsupported = Codec.decode('{"format":"textmode.layer","formatVersion":"1.0.0"}')
    assert(not unsupported.ok and unsupported.error.code == "UNSUPPORTED_FORMAT")
    assert(unsupported.error.path == "$.format")
    assert(type(unsupported.error.message) == "string" and unsupported.error.message ~= "")
    local malformed = Codec.decode("{")
    assert(not malformed.ok and malformed.error.code == "INVALID_JSON")
  end)

  test("codec migrates v4.1 tilesets and validates v4.2 layer names", function()
    local tsId = "tileset-v1-sha256:" .. string.rep("c", 64)
    local fontId = "sfnt-v1-sha256:" .. string.rep("a", 64)
    local function makeDoc(extra, version)
      local doc = Builders.portableDoc({ formatVersion = version or "4.1.0" })
      doc.metadata = nil
      local layer = doc.frames[1].layers[1]
      layer.name = nil
      layer.cells.rows[1][1].foreground = "#ffffffff"
      layer.cells.rows[1][1].background = "#00000000"
      for k, v in pairs(extra or {}) do
        layer[k] = v
      end
      return JSON.stringify(doc)
    end

    local decoded = Codec.decode(
      makeDoc({ name = "Ignored old extension", tileset = { id = tsId, name = "UrsaFont" } })
    )
    assert(decoded.ok and decoded.document.formatVersion == "4.2.0")
    assert(decoded.warnings[1].message:find("4.1.0 will be migrated to 4.2.0", 1, true))
    assert(decoded.document.frames[1].layers[1].name == nil)
    assert(decoded.document.frames[1].layers[1].tileset.id == tsId)
    assert(decoded.document.frames[1].layers[1].tileset.colorMode == "remap")

    local native = Codec.decode(makeDoc({ tileset = { id = tsId, colorMode = "native" } }))
    assert(native.ok and native.document.frames[1].layers[1].tileset.colorMode == "native")

    local both = Codec.decode(makeDoc({ font = { id = fontId }, tileset = { id = tsId } }))
    assert(
      not both.ok
        and both.error.code == "INVALID_DOCUMENT"
        and both.error.path == "$.frames[0].layers[0].tileset"
    )

    local badMode = Codec.decode(makeDoc({ tileset = { id = tsId, colorMode = "tint" } }))
    assert(not badMode.ok and badMode.error.code == "INVALID_DOCUMENT")

    local recoveredKind
    local recovered = Codec.decodeWithFontRecovery(
      makeDoc({ tileset = { id = "invalid-tileset", name = "Custom" } }),
      nil,
      function(id, idx, name, kind)
        assert(id == "invalid-tileset" and idx == 1 and name == "Custom")
        recoveredKind = kind
      end
    )
    assert(recovered.ok and recoveredKind == "tileset")

    local named = Codec.decode(makeDoc({ name = "Credits" }, "4.2.0"))
    assert(named.ok and named.document.frames[1].layers[1].name == "Credits")
    for _, invalid in ipairs({ "", string.rep("a", 4097) }) do
      local badName = Codec.decode(makeDoc({ name = invalid }, "4.2.0"))
      assert(not badName.ok and badName.error.path == "$.frames[0].layers[0].name")
    end
    local unpairedSurrogate =
      makeDoc({ name = "placeholder" }, "4.2.0"):gsub('"placeholder"', '"\\ud800"', 1)
    local badSurrogate = Codec.decode(unpairedSurrogate)
    assert(not badSurrogate.ok and badSurrogate.error.path == "$.frames[0].layers[0].name")
    local atLimit = Codec.decode(makeDoc({ name = string.rep("a", 4094) .. "😀" }, "4.2.0"))
    assert(atLimit.ok and atLimit.document.frames[1].layers[1].name:sub(-4) == "😀")
    local overLimit = Codec.decode(makeDoc({ name = string.rep("a", 4095) .. "😀" }, "4.2.0"))
    assert(
      not overLimit.ok and overLimit.error.path == "$.frames[0].layers[0].name",
      "layer names must use the shared UTF-16 unit limit"
    )
  end)
end
