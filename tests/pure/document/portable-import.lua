local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  test("PortableImport.captureTarget and checkTarget reject stale sprite changes", function()
    Sandbox.withEnv({
      hostDefaults = true,
      globals = {
        Image = Host.fakeImage,
      },
      reload = {
        "src.document.base",
        "src.document.transforms",
        "src.document.profile",
        "src.document.stamp_state",
        "src.document.remap",
        "src.document.migrate",
        "src.document.model",
        "src.document.portable_import",
      },
    }, function()
      local PortableImport = require("src.document.portable_import")
      local newTarget = PortableImport.captureTarget()
      assert(newTarget.mode == "new")
      PortableImport.checkTarget(newTarget)

      local sprite = Host.fakeSprite({
        width = 16,
        height = 16,
        frames = 1,
        meta = { schemaVersion = 2, cellWidth = 8, cellHeight = 8, originX = 0, originY = 0 },
      })
      local sharedPaint = sprite:newTileset(Host.Grid(0, 0, 8, 8), 1)
      sharedPaint.properties("asemode", { schemaVersion = 2, role = "paint" })
      local layer = sprite:newLayer()
      layer.name = "Text"
      layer.uuid = "uuid-Text"
      layer.isTilemap = true
      layer.tileset = sharedPaint
      layer.properties("asemode", { schemaVersion = 2, fontProfileId = "p1" })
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

  test("portable import reports native limits during read and direct preparation", function()
    Sandbox.withEnv({
      hostDefaults = true,
      modules = {
        ["src.document.model"] = {},
        ["src.document.profile"] = {},
        ["src.fonts.loader"] = { ensureCharacters = function() end },
        ["src.document.transforms"] = {},
        ["src.document.blend"] = {
          blend = function(mode)
            if mode == "multiply" then
              error("unsupported")
            end
            return 0
          end,
        },
      },
      reload = { "src.document.portable_import" },
    }, function()
      local Import = require("src.document.portable_import")
      local JSON = require("src.core.json")
      local file = assert(io.open("tests/fixtures/portable/v4-single-layer.json", "rb"))
      local document = JSON.parse(file:read("*a"))
      file:close()
      document.frames[1].durationMs = 0.5
      local result = Import.read(JSON.stringify(document))
      assert(not result.ok and result.error.code == "INVALID_DURATION")
      local legacyBytes = Import.read("TMP2compressed-project")
      assert(not legacyBytes.ok and legacyBytes.error.code == "UNSUPPORTED_FORMAT")
      assert(legacyBytes.error.path == "$")
      assert(type(legacyBytes.error.message) == "string" and legacyBytes.error.message ~= "")
      local legacyJson = Import.read('{"format":"create.textmode.art.project","version":1}')
      assert(not legacyJson.ok and legacyJson.error.code == "UNSUPPORTED_FORMAT")
      assert(legacyJson.error.path == "$.format")
      assert(type(legacyJson.error.message) == "string" and legacyJson.error.message ~= "")
      document.frames[1].durationMs = 100
      local validated = Import.read(JSON.stringify(document))
      assert(validated.ok)
      validated.document.frames[1].layers[1].cells.rows[1][1].transform.invert = true
      local prepared, changedError = pcall(
        Import.prepareImport,
        validated.document,
        { jobs = { {} } },
        { mode = "new" }
      )
      assert(not prepared and tostring(changedError):find("UNSUPPORTED_CELL_TRANSFORM", 1, true))
      document.frames[1].layers[1].cells.rows[1][1].transform.invert = true
      result = Import.read(JSON.stringify(document))
      assert(not result.ok and result.error.code == "UNSUPPORTED_CELL_TRANSFORM")
      assert(result.error.path:match("%.transform%.invert$"))
      local ok, err = pcall(Import.prepareImport, document, { jobs = { {} } }, { mode = "new" })
      assert(not ok and tostring(err):find("UNSUPPORTED_CELL_TRANSFORM", 1, true))
      document.frames[1].layers[1].cells.rows[1][1].transform.invert = false
      document.frames[1].layers[1].blendMode = "multiply"
      result = Import.read(JSON.stringify(document))
      assert(not result.ok and result.error.code == "UNSUPPORTED_BLEND_MODE")
      ok, err = pcall(
        Import.prepareImport,
        document,
        { jobs = { { profile = { cellWidth = 8, cellHeight = 8 } } } },
        { mode = "new" }
      )
      assert(not ok and tostring(err):find("UNSUPPORTED_BLEND_MODE", 1, true))
    end)
  end)

  test("import warns only when the selected font lacks a requested glyph", function()
    local Loader = require("src.fonts.loader")
    local U = require("src.core.util")
    local JSON = require("src.core.json")
    Sandbox.withEnv({
      hostDefaults = true,
      globals = {
        Image = Host.fakeImage,
      },
      modules = {
        ["src.document.model"] = {},
        ["src.document.profile"] = {
          checkVariantBudget = function()
            return true, true
          end,
          colorize = function()
            return {}
          end,
        },
        ["src.document.transforms"] = {
          portableToNative = function()
            return 0
          end,
          quantizeRotation = function(rotation)
            return rotation
          end,
        },
        ["src.document.blend"] = {
          blend = function()
            return 0
          end,
        },
      },
      reload = { "src.document.portable_import" },
    }, function()
      local Import = require("src.document.portable_import")
      local function prepare(fontId, character)
        local document = JSON.parse(U.read("tests/fixtures/portable/v4-single-layer.json"))
        local layer = document.frames[1].layers[1]
        local raw = Loader.bundled(fontId, { pixelSize = 8, cellWidth = 8, cellHeight = 8 })
        layer.font = { id = raw.profile.portableFont.id }
        for _, row in ipairs(layer.cells.rows) do
          for _, cell in ipairs(row) do
            cell.character = character
          end
        end
        local job = {
          profile = raw.profile,
          glyphs = raw.glyphs,
          resolveCharacters = raw.resolveCharacters,
          masks = {},
          position = 0,
        }
        function job:step()
          for i = self.position + 1, #self.glyphs do
            self.masks[i] = {}
          end
          self.position = #self.glyphs
        end
        local plan = Import.prepareImport(document, { jobs = { job } }, { mode = "new" })
        for _, diagnostic in ipairs(plan.diagnostics) do
          if diagnostic.code == "MISSING_GLYPHS_AS_SPACES" then
            return true
          end
        end
        return false
      end
      assert(not prepare("rook", "\r"))
      assert(not prepare("unscii-8", utf8.char(0x80)))
      assert(prepare("rook", utf8.char(0x10ffff)))
    end)
  end)

  test("import cell size follows the selected source or destination geometry", function()
    Sandbox.withEnv({ hostDefaults = true }, function()
      local PortableImport = require("src.document.portable_import")
      local layers = {
        { grid = { cols = 8, rows = 4, cellWidth = 9, cellHeight = 16 } },
        { grid = { cols = 8, rows = 260, cellWidth = 16, cellHeight = 256 } },
      }
      local normal = PortableImport.resolveCellSize(layers, { 1 })
      assert(normal.source == "document" and normal.width == 9 and normal.height == 16)
      assert(not normal.needsChoice)
      local mixed = PortableImport.resolveCellSize(layers, { 1, 2 })
      assert(mixed.mixed and mixed.needsChoice and mixed.width == 9)
      local limited = PortableImport.resolveCellSize(layers, { 2 })
      assert(limited.unsupported and limited.needsChoice and limited.height == 252)
      local destination = PortableImport.resolveCellSize(
        layers,
        { 1, 2 },
        { cellWidth = 12, cellHeight = 12 }
      )
      assert(
        destination.source == "destination"
          and destination.width == 12
          and not destination.needsChoice
      )
      local supported = PortableImport.resolveCellSize(layers, { 2 }, nil)
      assert(supported.width == 16)
      layers[2].grid.rows = 4
      supported = PortableImport.resolveCellSize(layers, { 2 })
      assert(not supported.needsChoice and supported.height == 256)
      local blank = PortableImport.resolveCellSize({}, {}, nil, 32, 24)
      assert(blank.source == "blank" and blank.width == 8 and blank.height == 8)
    end)
  end)

  test("buildSplitLayerGroups promotes a later explicit name over an unnamed frame", function()
    local diagnostics = {}
    local stages = require("src.document.portable_stages").new({
      diagnostic = function(plan, code, message)
        plan.diagnostics[#plan.diagnostics + 1] = { code = code, message = message }
        diagnostics[#diagnostics + 1] = code
      end,
    })
    local plan = {
      layers = {
        { source = { id = "L1" }, name = "Untitled", font = {}, blendMode = "normal" },
        {
          source = { id = "L1", name = "Foreground" },
          name = "Foreground",
          font = {},
          blendMode = "normal",
        },
      },
      layerVariants = {},
      diagnostics = {},
      maxCols = 1,
      maxRows = 1,
    }
    stages:buildSplitLayerGroups(plan, { mode = "new" })
    assert(#plan.layerVariants == 1)
    assert(plan.layerVariants[1].name == "Foreground")
    assert(not plan.layerNamesCollapsed and #diagnostics == 0)
  end)

  test("buildSplitLayerGroups records LAYER_NAMES_COLLAPSED when explicit names differ", function()
    local diagnostics = {}
    local stages = require("src.document.portable_stages").new({
      diagnostic = function(plan, code, message)
        plan.diagnostics[#plan.diagnostics + 1] = { code = code, message = message }
        diagnostics[#diagnostics + 1] = code
      end,
    })
    local plan = {
      layers = {
        { source = { id = "L1", name = "A" }, name = "A", font = {}, blendMode = "normal" },
        { source = { id = "L1", name = "B" }, name = "B", font = {}, blendMode = "normal" },
      },
      layerVariants = {},
      diagnostics = {},
      maxCols = 1,
      maxRows = 1,
    }
    stages:buildSplitLayerGroups(plan, { mode = "new" })
    assert(#plan.layerVariants == 1 and plan.layerVariants[1].name == "A")
    assert(plan.layerNamesCollapsed == true)
    assert(
      #diagnostics == 1
        and diagnostics[1] == "LAYER_NAMES_COLLAPSED"
        and plan.diagnostics[1].code == "LAYER_NAMES_COLLAPSED"
    )
  end)
end
