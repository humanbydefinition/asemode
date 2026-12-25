local DialogFake = require("tests.pure.helpers.dialog_fake")
local GcFake = require("tests.pure.helpers.gc_fake")
local Sandbox = require("tests.pure.helpers.sandbox")

local NUMERIC_IDS = { width = true, height = true, blankCols = true, blankRows = true }

local function labelText(dialog)
  local texts = {}
  for _, label in ipairs(dialog.labels) do
    if type(label) == "table" and label.text then
      texts[#texts + 1] = label.text
    end
  end
  return table.concat(texts, "\n")
end

local function makeNumericDialog(title, options)
  local d = DialogFake.new(title, options)
  local origNumber = d.number
  function d:number(spec)
    origNumber(self, spec)
    if spec.id then
      self.data[spec.id] = tonumber(spec.text)
    end
    return self
  end
  local origModify = d.modify
  function d:modify(spec)
    origModify(self, spec)
    if type(spec) == "table" and spec.text ~= nil and NUMERIC_IDS[spec.id] then
      self.data[spec.id] = tonumber(spec.text)
    end
    return self
  end
  return d
end

local function paintText(widget, width, height)
  local gc = GcFake.paintCanvas(
    widget,
    width or widget.width or 296,
    height or widget.height or 64,
    { themeMode = "light", charWidth = 5 }
  )
  local texts = {}
  for _, entry in ipairs(gc.texts) do
    texts[#texts + 1] = entry.text
  end
  return table.concat(texts, " | ")
end

local function contains(list, value)
  for _, item in ipairs(list) do
    if item == value then
      return true
    end
  end
  return false
end

local function makeLayers(count)
  local layers = {}
  for i = 1, count do
    layers[i] = {
      id = "Layer " .. i,
      grid = { cols = 1, rows = 1, cellWidth = 8, cellHeight = 8 },
      cells = { rows = { { { character = "A" } } } },
    }
  end
  return layers
end

local function withReviewHarness(config, fn)
  local state = {
    document = config.document,
    invalidFonts = config.invalidFonts or {},
    clipping = config.clipping == true,
    targetGeometry = nil,
    chosen = nil,
    committed = nil,
    dialogs = {},
  }
  local import = {
    rawLayerLabel = function(layer)
      return layer.name or layer.id
    end,
    read = function()
      return {
        ok = true,
        document = state.document,
        warnings = {},
        invalidFonts = state.invalidFonts,
      }
    end,
    checkTarget = function() end,
    captureTarget = function()
      return { mode = state.targetGeometry and "add" or "new", geometry = state.targetGeometry }
    end,
    prepareImport = function(_, options, target)
      state.chosen = options
      local missing = { cells = 0, frames = 0, layers = {} }
      for i, selected in ipairs(options.selected) do
        if selected then
          missing.cells = missing.cells + 1
          missing.frames = 1
          missing.layers[#missing.layers + 1] = { frame = 1, layer = i, cells = 1 }
        end
      end
      local firstJob = options.jobs[1]
      local diagnostics = {}
      if firstJob and firstJob.font.id == "b" then
        diagnostics[#diagnostics + 1] = {
          code = "LAYER_PRESENTATION_DISCARDED",
          message = "Offsets will be discarded.",
        }
      end
      if firstJob and firstJob.profile.clippedGlyphs > 0 then
        diagnostics[#diagnostics + 1] = { code = "FONT_CLIPPING", message = "Glyphs clip." }
      end
      return {
        target = target,
        layers = {},
        layerVariants = {},
        fonts = firstJob and { { job = firstJob } } or {},
        frames = { 100 },
        maxCols = 1,
        maxRows = 1,
        geometry = { cellWidth = 8, cellHeight = 8 },
        missingCharacters = missing,
        diagnostics = diagnostics,
      }
    end,
    commitImport = function(plan)
      state.committed = plan
      return { layers = {} }
    end,
  }
  Sandbox.withEnv({
    hostDefaults = true,
    app = { isUIAvailable = false },
    modules = {
      ["src.document.portable_export"] = {},
      ["src.document.model"] = {},
      ["src.document.profile"] = {},
      ["src.ui.portable"] = Sandbox.NIL,
    },
  }, function()
    local realPortableImport = require("src.document.portable_import")
    import.resolveCellSize = realPortableImport.resolveCellSize
    package.loaded["src.document.portable_import"] = import
    local fonts = {
      { id = "a", kind = "bundled", name = "ATASCII", label = "ATASCII", available = true },
      { id = "b", kind = "bundled", name = "BESCII", label = "BESCII", available = true },
      {
        id = "c",
        kind = "bundled",
        name = "Missing Optional",
        label = "Missing Optional",
        available = false,
      },
      {
        id = "ts-bundled",
        kind = "bundled",
        assetKind = "tileset",
        name = "Bundled Tileset",
        label = "Bundled Tileset",
        available = true,
      },
      {
        id = "user-font",
        kind = "user",
        assetKind = "sfnt",
        name = "Custom Font",
        label = "Custom Font (User)",
        sha256 = string.rep("1", 64),
      },
      {
        id = "user-ts",
        kind = "user",
        assetKind = "tileset",
        name = "Custom Tileset",
        label = "Custom Tileset (User tileset)",
        sha256 = string.rep("2", 64),
        tilesetId = "tileset-v1-sha256:" .. string.rep("3", 64),
      },
    }
    local library = {
      revision = 1,
      catalog = function()
        return fonts
      end,
      portableReference = function()
        return nil
      end,
      job = function(_, font, options)
        return {
          font = font,
          options = options,
          profile = {
            name = font.name,
            kind = "truetype",
            pixelSize = options.pixelSize or 8,
            naturalWidth = 8,
            naturalHeight = 8,
            cellWidth = options.cellWidth or 8,
            cellHeight = options.cellHeight or 8,
            clippedGlyphs = state.clipping and not options.fit and 1 or 0,
          },
          glyphs = {},
          masks = {},
          fit = options.fit and { primaryClipped = 0, scope = "Used" } or nil,
        }
      end,
    }
    local controls = {
      addNumericInput = function(_, d, id, _, value, options)
        d:number({ id = id, text = value, onchange = options.onchange })
        d:button({ id = id .. "Increase" })
        d:button({ id = id .. "Decrease" })
        return d
      end,
    }
    local deps = {
      dialog = function(title, options)
        local d = makeNumericDialog(title, options)
        state.dialogs[#state.dialogs + 1] = d
        return d
      end,
      library = library,
      controls = controls,
      guard = function(fn)
        return fn
      end,
      drawing = {
        flush = function() end,
        flushDeferred = function() end,
        snapshot = function()
          return {}
        end,
        withSuppression = function(_, commit)
          return commit()
        end,
      },
      tasks = {
        isActive = function()
          return false
        end,
        start = function(_, task, callbacks)
          callbacks.complete(task:finish())
          return { cancel = function() end }
        end,
      },
    }
    local function openReview()
      require("src.ui.portable").new(deps):importDocument()
      local fileDlg = state.dialogs[#state.dialogs]
      fileDlg.data.file = "tests/test-documents/many-frames-and-layers.textmode.json"
      fileDlg.controls.read.onclick()
      return state.dialogs[#state.dialogs]
    end
    fn(openReview, state)
  end)
end

return function(test)
  test("import dialog uses Textmode Document picker options and hides read paths", function()
    local U = require("src.core.util")
    Sandbox.withEnv({
      hostDefaults = true,
      app = { isUIAvailable = false },
      modules = {
        ["src.document.portable_import"] = {},
        ["src.document.portable_export"] = {},
        ["src.document.model"] = {},
        ["src.document.profile"] = {},
      },
      reload = { "src.ui.portable" },
    }, function()
      local dialogs, taskCallbacks = {}, nil
      local deps = {
        dialog = DialogFake.makeClass(dialogs),
        focusDialog = function()
          return false
        end,
        guard = function(fn)
          return fn
        end,
        tasks = {
          isActive = function()
            return false
          end,
          start = function(_, _, callbacks)
            taskCallbacks = callbacks
            return { cancel = function() end }
          end,
        },
        drawing = {
          flush = function() end,
          flushDeferred = function() end,
        },
        library = {},
        controls = {},
      }
      require("src.ui.portable").new(deps):importDocument()
      local d = dialogs[1]
      local file = d.controls.file
      assert(file.label == nil, "Import picker must not reserve a side label gutter")
      assert(file.open == true)
      assert(table.concat(file.filetypes, ",") == "textmode,json")

      d.data.file = "/secret/folder/poster.textmode"
      Sandbox.withPatch(U, "read", function()
        error("cannot open /secret/folder/poster.textmode: Permission denied", 0)
      end, function()
        d.controls.read.onclick()
      end)
      local problem = dialogs[2]
      local message = labelText(problem)
      assert(#message > 0)
      assert(not message:find("/secret", 1, true), message)
      assert(not message:find("poster.textmode", 1, true), message)
      assert(problem.controls.importProblemDiagnostic == nil)

      local function failRead(err)
        d.controls.read.onclick()
        assert(taskCallbacks and taskCallbacks.complete)
        taskCallbacks.complete({ ok = false, error = err })
        return dialogs[#dialogs]
      end
      Sandbox.withPatch(U, "read", function()
        return "{}"
      end, function()
        local atlasProblem = failRead({
          code = "UNSUPPORTED_FORMAT",
          path = "$.format",
          message = "Expected textmode.document artwork (not an atlas)",
        })
        local atlasText = labelText(atlasProblem)
        assert(#atlasText > 0 and not atlasText:find("(not an atlas)", 1, true), atlasText)
        local diagnostic = assert(atlasProblem.controls.importProblemDiagnostic)
        local diagGc = GcFake.paintCanvas(diagnostic, diagnostic.width, diagnostic.height, {
          themeMode = "light",
        })
        local diagText = diagGc.texts[1]
        assert(
          diagText
            and diagText.text:find("UNSUPPORTED_FORMAT", 1, true)
            and diagText.text:find("$.format", 1, true),
          diagText and diagText.text
        )
        assert(diagText.color ~= diagGc.theme.color.text)

        local createProblem = failRead({
          code = "UNSUPPORTED_FORMAT",
          path = "$.format",
          message = "This is a Create project. Open it in Create and export it as a Textmode Document.",
        })
        local createText = labelText(createProblem)
        assert(#createText > 0 and createText ~= atlasText and createText:find("Create", 1, true))
      end)
    end)
  end)

  test("import review manages tabs, font overrides, notice consent, and commit", function()
    local layers = makeLayers(5)
    withReviewHarness({
      document = { frames = { { layers = layers } } },
      invalidFonts = { [3] = { id = "bad" } },
    }, function(openReview, state)
      local d = openReview()
      for _, widget in pairs(d.controls) do
        assert(widget.label == nil, "Tabbed Task Deck widgets must not open a global label gutter")
      end
      assert(paintText(d.controls.importHeader):find("many-frames-and-layers", 1, true))
      assert(contains(d.controls.font.options, "ATASCII"))
      assert(contains(d.controls.font.options, "Bundled Tileset"))
      assert(contains(d.controls.font.options, "Custom Font (User)"))
      assert(contains(d.controls.font.options, "Custom Tileset (User tileset)"))
      assert(not contains(d.controls.font.options, "Missing Optional"))
      assert(not d.controls.width.visible and not d.controls.height.visible)
      assert(d.controls.cellSize.visible)
      assert(d.options.autofit == 0, "Import dialog must disable autofit to preserve position")
      assert(not d.controls.import.enabled, "An unresolved font must block import")
      assert(#paintText(d.controls.importPreflight) > 0)

      assert(not d.controls.importLayerList.visible)
      d.controls.importTabs.onkeydown({ code = "Digit2" })
      assert(d.controls.importLayerList.visible and d.controls.fontOverride.visible)
      assert(not d.controls.destination.visible and not d.controls.warningList.visible)
      assert(contains(d.controls.fontOverride.options, "Use default font"))
      assert(contains(d.controls.fontOverride.options, "Bundled Tileset"))
      assert(contains(d.controls.fontOverride.options, "Custom Font (User)"))
      assert(contains(d.controls.fontOverride.options, "Custom Tileset (User tileset)"))
      assert(not contains(d.controls.fontOverride.options, "Missing Optional"))

      d.data.fontOverride = "BESCII"
      d.controls.fontOverride.onchange()
      d.controls.importLayerList.onkeydown({ code = "ArrowDown" })
      d.data.source = false
      d.controls.source.onclick()
      d.controls.importLayerList.onkeydown({ code = "ArrowDown" })
      assert(d.data.fontOverride == "Choose a font")
      d.data.fontOverride = "ATASCII"
      d.controls.fontOverride.onchange()

      assert(not d.controls.warningList.visible and d.controls.acceptChanges.visible)
      assert(not d.controls.import.enabled, "A listed warning needs confirmation")
      assert(paintText(d.controls.importPreflight):find("5", 1, true))

      d.controls.importTabs.onkeydown({ code = "Digit3" })
      assert(d.controls.warningList.visible and not d.controls.importLayerList.visible)
      local chosen = state.chosen
      assert(chosen.cellWidth == 8 and chosen.cellHeight == 8)
      assert(
        chosen.selected[1] and not chosen.selected[2] and chosen.selected[3] and chosen.selected[5]
      )
      assert(
        chosen.jobs[1].font.id == "b" and chosen.jobs[3].font.id == "a" and chosen.substitutes[3]
      )

      d.controls.importTabs.onkeydown({ code = "Digit2" })
      d.controls.importLayerList.onkeydown({ code = "Home" })
      assert(d.data.fontOverride == "BESCII")

      d.data.acceptChanges = true
      d.controls.acceptChanges.onclick()
      assert(d.controls.import.enabled)

      d.controls.importTabs.onkeydown({ code = "Digit1" })
      d.data.font = "BESCII"
      d.controls.font.onchange()
      assert(not d.data.acceptChanges and not d.controls.import.enabled)
      d.data.acceptChanges = true
      d.controls.acceptChanges.onclick()
      d.controls.import.onclick()
      assert(
        state.committed and d.closed and #state.dialogs == 2,
        "Import must commit the current reviewed plan directly"
      )

      state.document = { frames = { { layers = { layers[1] } } } }
      local single = openReview()
      assert(not single.controls.import.enabled and single.controls.acceptChanges.visible)
      assert(paintText(single.controls.importPreflight):find("1", 1, true))
      assert(not single.controls.warningList.visible)
      single.controls.importTabs.onkeydown({ code = "Digit3" })
      assert(single.controls.warningList.visible)
      single.data.acceptChanges = true
      single.controls.acceptChanges.onclick()
      assert(single.controls.import.enabled)
    end)
  end)

  test(
    "import review handles cell sizing, clipping fit toggle, and destination override",
    function()
      local layers = makeLayers(2)
      layers[1].grid.cellWidth, layers[1].grid.cellHeight = 9, 16
      withReviewHarness({
        document = { frames = { { layers = { layers[1] } } } },
        clipping = true,
      }, function(openReview, state)
        local fit = openReview()
        assert(fit.controls.fitToCells.visible and fit.controls.previewClipping.visible)
        assert(not fit.controls.width.visible)
        assert(state.chosen.cellWidth == 9 and state.chosen.cellHeight == 16)
        assert(state.chosen.jobs[1].options.pixelSize == 16)
        assert(not fit.controls.import.enabled and fit.controls.acceptChanges.visible)

        fit.controls.fitToCells.onclick()
        assert(state.chosen.jobs[1].options.fit.characters[1] == "A")
        assert(not fit.controls.import.enabled and fit.controls.acceptChanges.visible)
        fit.data.acceptChanges = true
        fit.controls.acceptChanges.onclick()
        assert(fit.controls.import.enabled and not fit.controls.fitToCells.visible)
        assert(fit.controls.resetFontFit.visible)
        fit.controls.resetFontFit.onclick()
        assert(not state.chosen.jobs[1].options.fit and not fit.controls.import.enabled)

        state.targetGeometry, app.sprite = { cellWidth = 12, cellHeight = 10 }, {}
        fit.data.destination = "Add layers to active sprite"
        fit.controls.destination.onchange()
        assert(state.chosen.cellWidth == 12 and state.chosen.cellHeight == 10)
        assert(not fit.controls.width.visible and not fit.controls.height.visible)

        state.clipping, app.sprite = false, nil
        state.document.frames[1].layers[2] = layers[2]
        local mixed = openReview()
        assert(mixed.controls.width.visible and mixed.controls.height.visible)
        assert(not mixed.controls.cellSize.visible)
        assert(#mixed.controls.cellSizeNote.text > 0)
        mixed.data.width = 7
        mixed.controls.width.onchange()
        assert(state.chosen.cellWidth == 7 and state.chosen.cellHeight == 16)
      end)
    end
  )

  test(
    "import review truncates source metadata, applies user overrides, and guards blank docs",
    function()
      local longName = "Extremely Long Missing Display Font Name for Import Review"
      withReviewHarness({
        document = {
          frames = {
            {
              layers = {
                {
                  id = "Extremely Long Layer Name for Import Review",
                  grid = { cols = 1, rows = 1, cellWidth = 8, cellHeight = 8 },
                  cells = { rows = { { { character = "A" } } } },
                  font = {
                    name = longName,
                    id = "sfnt-v1-sha256:c48e23c9fbc3" .. string.rep("0", 52),
                  },
                },
                {
                  id = "Long tileset layer",
                  grid = { cols = 1, rows = 1, cellWidth = 8, cellHeight = 8 },
                  cells = { rows = { { { character = "A" } } } },
                  tileset = {
                    name = string.rep("夜", 40),
                    id = "tileset-v1-sha256:1ab9a76dc722" .. string.rep("0", 52),
                    colorMode = "native",
                  },
                },
              },
            },
          },
        },
      }, function(openReview, state)
        local longDialog = openReview()
        longDialog.controls.importTabs.onkeydown({ code = "Digit2" })
        local fontMeta = paintText(longDialog.controls.importLayerMeta, 800, 16)
        assert(fontMeta:find("Extremely Long Missing Display...", 1, true), fontMeta)
        assert(fontMeta:find("-c48e23c9fbc3", 1, true), fontMeta)
        longDialog.data.fontOverride = "Custom Tileset (User tileset)"
        longDialog.controls.fontOverride.onchange()
        assert(
          state.chosen.jobs[1].font.id == "user-ts"
            and state.chosen.jobs[1].options.colorMode == nil
        )

        longDialog.controls.importLayerList.onkeydown({ code = "ArrowDown" })
        local tilesetMeta = paintText(longDialog.controls.importLayerMeta, 1200, 16)
        assert(tilesetMeta:find(string.rep("夜", 32) .. "...", 1, true), tilesetMeta)
        assert(tilesetMeta:find("-1ab9a76dc722", 1, true), tilesetMeta)
        longDialog.data.fontOverride = "Custom Tileset (User tileset)"
        longDialog.controls.fontOverride.onchange()
        assert(
          state.chosen.jobs[2].font.id == "user-ts"
            and state.chosen.jobs[2].options.colorMode == "native"
        )
        longDialog.data.fontOverride = "Custom Font (User)"
        longDialog.controls.fontOverride.onchange()
        assert(state.chosen.jobs[2].font.id == "user-font")

        state.document = { frames = { { layers = {} } } }
        local blankDlg = openReview()
        assert(blankDlg.controls.blankCols.visible and blankDlg.controls.blankRows.visible)
        blankDlg.controls.importTabs.onkeydown({ code = "Digit2" })
        assert(
          blankDlg.controls.destination.visible,
          "Blank documents must keep Layers tab disabled"
        )
      end)
    end
  )

  test("import review opens clipped fonts modal and toggles fit in place", function()
    local layers = makeLayers(1)
    withReviewHarness({
      document = { frames = { { layers = layers } } },
      clipping = true,
    }, function(openReview, state)
      local clippedImport = openReview()
      assert(clippedImport.controls.previewClipping.visible)
      clippedImport.controls.previewClipping.onclick()
      local clipped = state.dialogs[#state.dialogs]
      assert(clipped.shown and clipped.controls.clippedFontsBody and clipped.controls.fitSelected)
      assert(clipped.controls.fitSelected.enabled and not state.chosen.jobs[1].options.fit)
      clipped.controls.fitSelected.onclick()
      assert(state.chosen.jobs[1].options.fit)
      clipped.controls.fitSelected.onclick()
      assert(not state.chosen.jobs[1].options.fit)
      clipped.controls.close.onclick()
      assert(clipped.closed)
    end)
  end)
end
