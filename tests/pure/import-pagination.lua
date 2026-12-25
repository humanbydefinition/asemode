return function(test)
  test("import cell size follows the selected source or destination geometry", function()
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

  test("import reviews the current choices before committing", function()
    local names = {
      "src.ui.portable",
      "src.document.portable_import",
      "src.document.portable_export",
      "src.document.model",
      "src.document.profile",
    }
    local saved = {}
    for _, name in ipairs(names) do
      saved[name] = package.loaded[name]
    end
    local oldApp, oldRect = app, Rectangle
    app = { isUIAvailable = false, sprite = nil }
    Rectangle = function(x, y, width, height)
      return { x = x, y = y, width = width, height = height }
    end

    local chosen, committed, clipping, targetGeometry
    local invalidFonts = { [3] = { id = "bad" } }
    local layers = {}
    for i = 1, 5 do
      layers[i] = {
        id = "Layer " .. i,
        grid = { cols = 1, rows = 1, cellWidth = 8, cellHeight = 8 },
        cells = { rows = { { { character = "A" } } } },
      }
    end
    local document = { frames = { { layers = layers } } }
    local import = {
      rawLayerLabel = function(layer)
        return layer.name or layer.id
      end,
      read = function()
        return {
          ok = true,
          document = document,
          warnings = {},
          invalidFonts = invalidFonts,
        }
      end,
      checkTarget = function() end,
      captureTarget = function()
        return { mode = targetGeometry and "add" or "new", geometry = targetGeometry }
      end,
      prepareImport = function(_, options, target)
        chosen = options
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
        committed = plan
        return { layers = {} }
      end,
    }
    local realPortableImport = require("src.document.portable_import")
    import.resolveCellSize = realPortableImport.resolveCellSize
    package.loaded["src.document.portable_import"] = import
    package.loaded["src.document.portable_export"] = {}
    package.loaded["src.document.model"] = {}
    package.loaded["src.document.profile"] = {}
    package.loaded["src.ui.portable"] = nil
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
    local function contains(list, value)
      for _, item in ipairs(list) do
        if item == value then
          return true
        end
      end
      return false
    end
    local function indexOf(list, value)
      for index, item in ipairs(list) do
        if item == value then
          return index
        end
      end
    end
    local function paintCanvas(widget, width, height)
      local texts = {}
      local gc = {
        width = width or widget.width or 296,
        height = height or widget.height or 64,
        theme = {
          color = {
            window_face = { red = 210, green = 201, blue = 188, alpha = 255 },
            editor_face = { red = 91, green = 78, blue = 90, alpha = 255 },
            text = { red = 20, green = 18, blue = 16, alpha = 255 },
            selected = { red = 217, green = 93, blue = 83, alpha = 255 },
            selected_text = { red = 255, green = 255, blue = 255, alpha = 255 },
            button_normal_text = { red = 20, green = 18, blue = 16, alpha = 255 },
            disabled = { red = 140, green = 132, blue = 120, alpha = 255 },
          },
        },
      }
      function gc:measureText(text)
        return { width = #text * 5, height = 8 }
      end
      function gc:drawThemeRect() end
      function gc:fillRect() end
      function gc:fillText(text)
        texts[#texts + 1] = text
      end
      widget.onpaint({ context = gc })
      return table.concat(texts, " | ")
    end

    local dialogs = {}
    local function dialog(title, options)
      local d = {
        title = title,
        options = options or {},
        data = {},
        widgets = {},
        order = {},
        shown = {},
      }
      local function add(self, spec)
        if spec.id then
          self.widgets[spec.id] = spec
          self.order[#self.order + 1] = spec.id
          if spec.option ~= nil then
            self.data[spec.id] = spec.option
          end
          if spec.selected ~= nil then
            self.data[spec.id] = spec.selected
          end
          if spec.text ~= nil and (spec.id == "file") then
            self.data[spec.id] = spec.text
          end
        end
        return self
      end

      function d:file(spec)
        return add(self, spec)
      end

      function d:number(spec)
        local result = add(self, spec)
        self.data[spec.id] = tonumber(spec.text)
        return result
      end

      function d:label(spec)
        return add(self, spec)
      end

      function d:canvas(spec)
        return add(self, spec)
      end

      function d:repaint() end

      function d:separator(spec)
        return add(self, spec)
      end

      function d:button(spec)
        return add(self, spec)
      end

      function d:check(spec)
        return add(self, spec)
      end

      function d:combobox(spec)
        return add(self, spec)
      end

      function d:samerow()
        return self
      end

      function d:newrow()
        return self
      end

      function d:show(spec)
        self.shown = spec
        return self
      end

      function d:close()
        self.closed = true
      end

      function d:modify(spec)
        local widget = assert(self.widgets[spec.id], "Unknown widget " .. tostring(spec.id))
        for key, value in pairs(spec) do
          widget[key] = value
        end
        if spec.selected ~= nil then
          self.data[spec.id] = spec.selected
        end
        if spec.option ~= nil then
          self.data[spec.id] = spec.option
        end
        if
          spec.text ~= nil
          and (
            spec.id == "width"
            or spec.id == "height"
            or spec.id == "blankCols"
            or spec.id == "blankRows"
          )
        then
          self.data[spec.id] = tonumber(spec.text)
        end
        return self
      end
      dialogs[#dialogs + 1] = d
      return d
    end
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
            clippedGlyphs = clipping and not options.fit and 1 or 0,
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
      dialog = dialog,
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
    local ok, err = xpcall(function()
      require("src.ui.portable").new(deps):importDocument()
      local open = dialogs[1]
      open.data.file = "tests/test-documents/many-frames-and-layers.textmode.json"
      open.widgets.read.onclick()
      local d = dialogs[2]

      -- Flush Tabbed Task Deck layout: no native global label gutter on any widget.
      for _, widget in pairs(d.widgets) do
        assert(widget.label == nil, "Tabbed Task Deck widgets must not open a global label gutter")
      end
      assert(paintCanvas(d.widgets.importHeader):find("many-frames-and-layers", 1, true))
      assert(contains(d.widgets.font.options, "ATASCII"))
      assert(contains(d.widgets.font.options, "Bundled Tileset"))
      assert(contains(d.widgets.font.options, "Custom Font (User)"))
      assert(contains(d.widgets.font.options, "Custom Tileset (User tileset)"))
      assert(not contains(d.widgets.font.options, "Missing Optional"))
      assert(not d.widgets.width.visible and not d.widgets.height.visible)
      assert(paintCanvas(d.widgets.cellSize):find("8 × 8 px", 1, true))
      assert(paintCanvas(d.widgets.cellSize):find("from document", 1, true))
      assert(indexOf(d.order, "fontOverride") < indexOf(d.order, "acceptChanges"))
      assert(indexOf(d.order, "acceptChanges") < indexOf(d.order, "import"))
      assert(d.options.autofit == 0, "Import dialog must disable autofit to preserve position")
      assert(
        d.widgets.importFooterSpacer.visible
          and d.widgets.importFooterSpacer.vexpand
          and d.widgets.importFooterSpacer.height == 1
      )
      assert(not d.widgets.importLayerList.vexpand and not d.widgets.warningList.vexpand)
      assert(not d.widgets.import.enabled, "An unresolved font must block import")
      assert(
        paintCanvas(d.widgets.importPreflight):find(
          "Frame 1, layer 3: choose a font override.",
          1,
          true
        )
      )

      -- Switch to Layers tab via keyboard shortcut.
      assert(not d.widgets.importLayerList.visible)
      d.widgets.importTabs.onkeydown({ code = "Digit2" })
      assert(d.widgets.importLayerList.visible and d.widgets.fontOverride.visible)
      assert(not d.widgets.destination.visible and not d.widgets.warningList.visible)
      assert(contains(d.widgets.fontOverride.options, "Use default font"))
      assert(contains(d.widgets.fontOverride.options, "Bundled Tileset"))
      assert(contains(d.widgets.fontOverride.options, "Custom Font (User)"))
      assert(contains(d.widgets.fontOverride.options, "Custom Tileset (User tileset)"))
      assert(not contains(d.widgets.fontOverride.options, "Missing Optional"))

      -- Edit layer 1, exclude layer 2, resolve invalid font on layer 3.
      d.data.fontOverride = "BESCII"
      d.widgets.fontOverride.onchange()
      d.widgets.importLayerList.onkeydown({ code = "ArrowDown" })
      d.data.source = false
      d.widgets.source.onclick()
      d.widgets.importLayerList.onkeydown({ code = "ArrowDown" })
      assert(d.data.fontOverride == "Choose a font")
      d.data.fontOverride = "ATASCII"
      d.widgets.fontOverride.onchange()

      assert(not d.widgets.warningList.visible and d.widgets.acceptChanges.visible)
      assert(not d.widgets.import.enabled, "A listed warning needs confirmation")
      assert(paintCanvas(d.widgets.importPreflight):find("5 import notices", 1, true))

      -- Switch to Notices tab via keyboard shortcut.
      d.widgets.importTabs.onkeydown({ code = "Digit3" })
      assert(d.widgets.warningList.visible and not d.widgets.importLayerList.visible)
      assert(
        chosen.selected[1] and not chosen.selected[2] and chosen.selected[3] and chosen.selected[5]
      )
      assert(
        chosen.jobs[1].font.id == "b" and chosen.jobs[3].font.id == "a" and chosen.substitutes[3]
      )

      -- Switch back to Layers and confirm layer 1 preserved BESCII.
      d.widgets.importTabs.onkeydown({ code = "Digit2" })
      d.widgets.importLayerList.onkeydown({ code = "Home" })
      assert(d.data.fontOverride == "BESCII")

      d.data.acceptChanges = true
      d.widgets.acceptChanges.onclick()
      assert(d.widgets.import.enabled)

      -- Changing default font resets consent and disables Import.
      d.widgets.importTabs.onkeydown({ code = "Digit1" })
      d.data.font = "BESCII"
      d.widgets.font.onchange()
      assert(not d.data.acceptChanges and not d.widgets.import.enabled)
      d.data.acceptChanges = true
      d.widgets.acceptChanges.onclick()
      d.widgets.import.onclick()
      assert(
        committed and d.closed and #dialogs == 2,
        "Import must commit the current reviewed plan directly"
      )

      -- Single notice state.
      document = { frames = { { layers = { layers[1] } } } }
      require("src.ui.portable").new(deps):importDocument()
      dialogs[3].data.file = "tests/test-documents/many-frames-and-layers.textmode.json"
      dialogs[3].widgets.read.onclick()
      local single = dialogs[4]
      assert(not single.widgets.import.enabled and single.widgets.acceptChanges.visible)
      assert(paintCanvas(single.widgets.importPreflight):find("1 import notice", 1, true))
      assert(not single.widgets.warningList.visible)
      single.widgets.importTabs.onkeydown({ code = "Digit3" })
      assert(single.widgets.warningList.visible)
      single.data.acceptChanges = true
      single.widgets.acceptChanges.onclick()
      assert(single.widgets.import.enabled)

      -- Clipping, Fit to cells, Reset font fitting, and active sprite destination.
      clipping = true
      layers[1].grid.cellWidth, layers[1].grid.cellHeight = 9, 16
      require("src.ui.portable").new(deps):importDocument()
      dialogs[5].data.file = "tests/test-documents/many-frames-and-layers.textmode.json"
      dialogs[5].widgets.read.onclick()
      local fit = dialogs[6]
      assert(fit.widgets.fitToCells.visible and fit.widgets.previewClipping.visible)
      assert(not fit.widgets.width.visible)
      assert(paintCanvas(fit.widgets.cellSize):find("9 × 16 px", 1, true))
      assert(chosen.jobs[1].options.pixelSize == 16)
      assert(not fit.widgets.import.enabled and fit.widgets.acceptChanges.visible)
      fit.widgets.fitToCells.onclick()
      assert(chosen.jobs[1].options.fit.characters[1] == "A")
      assert(not fit.widgets.import.enabled and fit.widgets.acceptChanges.visible)
      fit.data.acceptChanges = true
      fit.widgets.acceptChanges.onclick()
      assert(fit.widgets.import.enabled and not fit.widgets.fitToCells.visible)
      assert(fit.widgets.resetFontFit.visible)
      fit.widgets.resetFontFit.onclick()
      assert(not chosen.jobs[1].options.fit and not fit.widgets.import.enabled)

      targetGeometry, app.sprite = { cellWidth = 12, cellHeight = 10 }, {}
      fit.data.destination = "Add layers to active sprite"
      fit.widgets.destination.onchange()
      assert(paintCanvas(fit.widgets.cellSize):find("12 × 10 px", 1, true))
      assert(paintCanvas(fit.widgets.cellSize):find("from destination", 1, true))
      assert(chosen.cellWidth == 12 and chosen.cellHeight == 10)
      assert(not fit.widgets.width.visible and not fit.widgets.height.visible)

      -- Mixed source cell sizes expose compact W x H inputs.
      clipping, app.sprite = false, nil
      document.frames[1].layers[2] = layers[2]
      require("src.ui.portable").new(deps):importDocument()
      dialogs[7].data.file = "tests/test-documents/many-frames-and-layers.textmode.json"
      dialogs[7].widgets.read.onclick()
      local mixed = dialogs[8]
      assert(mixed.widgets.width.visible and mixed.widgets.height.visible)
      assert(not mixed.widgets.cellSize.visible)
      assert(mixed.widgets.cellSizeNote.text:find("Mixed source cell sizes", 1, true))
      mixed.data.width = 7
      mixed.widgets.width.onchange()
      assert(chosen.cellWidth == 7 and chosen.cellHeight == 16)

      -- Long font/tileset source metadata & overrides.
      invalidFonts = {}
      local longName = "Extremely Long Missing Display Font Name for Import Review"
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
      }
      require("src.ui.portable").new(deps):importDocument()
      local longFileDialog = dialogs[9]
      longFileDialog.data.file = "tests/test-documents/many-frames-and-layers.textmode.json"
      longFileDialog.widgets.read.onclick()
      local longDialog = dialogs[10]
      assert(longDialog.widgets.importMissingTileset == nil)
      longDialog.widgets.importTabs.onkeydown({ code = "Digit2" })
      assert(
        paintCanvas(longDialog.widgets.importLayerMeta, 800, 16):find(
          "Source font: Extremely Long Missing Display...-c48e23c9fbc3",
          1,
          true
        )
      )
      longDialog.data.fontOverride = "Custom Tileset (User tileset)"
      longDialog.widgets.fontOverride.onchange()
      assert(chosen.jobs[1].font.id == "user-ts" and chosen.jobs[1].options.colorMode == nil)
      longDialog.widgets.importLayerList.onkeydown({ code = "ArrowDown" })
      assert(
        paintCanvas(longDialog.widgets.importLayerMeta, 1200, 16):find(
          "Source tileset: " .. string.rep("夜", 32) .. "...-1ab9a76dc722 (Native colors)",
          1,
          true
        )
      )
      longDialog.data.fontOverride = "Custom Tileset (User tileset)"
      longDialog.widgets.fontOverride.onchange()
      assert(chosen.jobs[2].font.id == "user-ts" and chosen.jobs[2].options.colorMode == "native")
      longDialog.data.fontOverride = "Custom Font (User)"
      longDialog.widgets.fontOverride.onchange()
      assert(chosen.jobs[2].font.id == "user-font")

      -- Blank 0-layer document disables Layers tab and exposes Canvas grid inputs.
      document = { frames = { { layers = {} } } }
      require("src.ui.portable").new(deps):importDocument()
      dialogs[11].data.file = "tests/test-documents/many-frames-and-layers.textmode.json"
      dialogs[11].widgets.read.onclick()
      local blankDlg = dialogs[12]
      assert(blankDlg.widgets.blankCols.visible and blankDlg.widgets.blankRows.visible)
      blankDlg.widgets.importTabs.onkeydown({ code = "Digit2" })
      assert(blankDlg.widgets.destination.visible, "Blank documents must keep Layers tab disabled")

      -- Preview clipped opens the comprehensive panel and fits in place.
      clipping = true
      app.sprite = nil
      document = { frames = { { layers = { layers[1] } } } }
      layers[1].grid.cellWidth, layers[1].grid.cellHeight = 8, 8
      require("src.ui.portable").new(deps):importDocument()
      local clippedFile = dialogs[#dialogs]
      clippedFile.data.file = "tests/test-documents/many-frames-and-layers.textmode.json"
      clippedFile.widgets.read.onclick()
      local clippedImport = dialogs[#dialogs]
      assert(clippedImport.widgets.previewClipping.visible)
      clippedImport.widgets.previewClipping.onclick()
      local clipped = dialogs[#dialogs]
      assert(clipped.title == "Clipped Fonts" and clipped.shown)
      assert(clipped.widgets.clippedFontsBody and clipped.widgets.fitSelected)
      assert(
        clipped.widgets.fitSelected.text == "Fit ATASCII" and clipped.widgets.fitSelected.enabled
      )
      assert(not clipped.widgets.resetFit.visible and not clipped.widgets.fitAll.visible)
      clipped.widgets.fitSelected.onclick()
      assert(clipped.widgets.fitSelected.text == "Undo fit")
      assert(not clipped.widgets.resetFit.visible and not clipped.widgets.fitAll.visible)
      clipped.widgets.fitSelected.onclick()
      assert(clipped.widgets.fitSelected.text == "Fit ATASCII")
      assert(not clipped.widgets.resetFit.visible)
      clipped.widgets.close.onclick()
      assert(clipped.closed)
    end, debug.traceback)
    for _, name in ipairs(names) do
      package.loaded[name] = saved[name]
    end
    app, Rectangle = oldApp, oldRect
    assert(ok, err)
  end)

  test("import layer list selects, scrolls, and formats layer snapshots", function()
    local LayerList = require("src.ui.import_layer_list")
    local oldRect = Rectangle
    Rectangle = function(x, y, width, height)
      return { x = x, y = y, width = width, height = height }
    end
    local ok, err = pcall(function()
      local widgets, data = {}, {}
      local d = { data = data }
      local function register(spec)
        if spec.id then
          widgets[spec.id] = spec
          if spec.option ~= nil then
            data[spec.id] = spec.option
          end
          if spec.selected ~= nil then
            data[spec.id] = spec.selected
          end
        end
        return d
      end
      function d:canvas(spec)
        return register(spec)
      end
      function d:check(spec)
        return register(spec)
      end
      function d:combobox(spec)
        return register(spec)
      end
      function d:newrow()
        return d
      end
      function d:samerow()
        return d
      end
      function d:repaint() end
      function d:modify(spec)
        local widget = assert(widgets[spec.id], "Unknown widget " .. tostring(spec.id))
        for key, value in pairs(spec) do
          widget[key] = value
        end
        if spec.selected ~= nil then
          data[spec.id] = spec.selected
        end
        if spec.option ~= nil then
          data[spec.id] = spec.option
        end
        return d
      end

      local frames = {
        { layers = { { id = "One" }, { id = "Two" } } },
        { layers = { { id = "Three" }, { id = "Four" }, { id = "Five" }, { id = "Six" } } },
      }
      local layerState = {}
      for i = 1, 6 do
        layerState[i] = { selected = true, font = i == 3 and "Choose a font" or "Use default font" }
      end
      local list = LayerList.create({
        dialog = d,
        frames = frames,
        invalidFonts = { [3] = { id = "bad" } },
        layerState = layerState,
        overrides = { "Use default font", "ATASCII" },
        recoveryOverrides = { "Choose a font", "ATASCII" },
        layerLabel = function(i)
          return "Layer " .. i
        end,
        layerDetails = function(i)
          return "Layer name: Layer " .. i, "Source font: ATASCII"
        end,
        isSyncing = function()
          return false
        end,
        setSyncing = function() end,
        isReady = function()
          return true
        end,
        onChange = function() end,
      })

      list:setVisible(true)
      assert(widgets.importLayerList.visible and widgets.source.visible)
      assert(list:selectedIndex() == 1)

      local texts, themeRects = {}, {}
      local gc = {
        width = 296,
        height = 96,
        theme = {
          color = {
            window_face = { red = 210, green = 201, blue = 188, alpha = 255 },
            text = { red = 20, green = 18, blue = 16, alpha = 255 },
            selected = { red = 217, green = 93, blue = 83, alpha = 255 },
            disabled = { red = 140, green = 132, blue = 120, alpha = 255 },
          },
        },
      }
      function gc:measureText(text)
        return { width = #text * 5, height = 8 }
      end
      function gc:drawThemeRect(name, rect)
        themeRects[#themeRects + 1] = { name = name, rect = rect }
      end
      function gc:fillRect() end
      function gc:fillText(text)
        texts[#texts + 1] = text
      end
      widgets.importLayerList.onpaint({ context = gc })
      local rendered = table.concat(texts, "|")
      assert(rendered:find("F1·L1", 1, true) and rendered:find("FIX!", 1, true))
      local hasScroll = false
      for _, entry in ipairs(themeRects) do
        if entry.name == "mini_scrollbar_thumb" then
          hasScroll = true
        end
      end
      assert(hasScroll, "6 layer snapshots must render a native mini scrollbar")

      list:selectIndex(3)
      assert(list:selectedIndex() == 3 and data.fontOverride == "Choose a font")
      widgets.importLayerList.onkeydown({ code = "End" })
      assert(list:selectedIndex() == 6)
      widgets.importLayerList.onkeydown({ code = "Home" })
      assert(list:selectedIndex() == 1)
    end)
    Rectangle = oldRect
    assert(ok, err)
  end)

  test(
    "import warning list supports category filters and native draggable mini scrollbar",
    function()
      local WarningList = require("src.ui.import_warning_list")
      local oldRect = Rectangle
      Rectangle = function(x, y, width, height)
        return { x = x, y = y, width = width, height = height }
      end
      local ok, err = pcall(function()
        local canvas, repaints, themeRects, texts = nil, 0, {}, {}
        local d = { data = {} }
        function d:canvas(spec)
          canvas = spec
          return self
        end
        function d:newrow()
          return self
        end
        function d:repaint()
          repaints = repaints + 1
        end
        local gc = {
          width = 296,
          height = 132,
          theme = {
            color = {
              window_face = { red = 210, green = 201, blue = 188, alpha = 255 },
              text = { red = 20, green = 18, blue = 16, alpha = 255 },
              selected = { red = 217, green = 93, blue = 83, alpha = 255 },
              disabled = { red = 140, green = 132, blue = 120, alpha = 255 },
            },
          },
        }
        function gc:measureText(text)
          return { width = #text * 6, height = 8 }
        end
        function gc:drawThemeRect(name, rect)
          themeRects[#themeRects + 1] = { name = name, rect = rect }
        end
        function gc:fillRect() end
        function gc:fillText(text)
          texts[#texts + 1] = text
        end
        local setRows = WarningList.create(d)
        local messages = {}
        for i = 1, 10 do
          messages[i] = {
            tag = i == 1 and "CLIP" or "GLYPH",
            accent = i == 1,
            message = string.rep("Warning " .. i .. " remains readable while scrolling. ", 3),
          }
        end
        local function paint()
          themeRects, texts = {}, {}
          canvas.onpaint({ context = gc })
          local bg, thumb
          for _, entry in ipairs(themeRects) do
            if entry.name == "mini_scrollbar_bg" or entry.name == "mini_scrollbar_bg_hot" then
              bg = entry
            elseif
              entry.name == "mini_scrollbar_thumb" or entry.name == "mini_scrollbar_thumb_hot"
            then
              thumb = entry
            end
          end
          return bg, thumb
        end

        setRows(messages)
        local bg, thumb = paint()
        assert(bg and bg.name == "mini_scrollbar_bg" and bg.rect.width == 9)
        assert(thumb and thumb.name == "mini_scrollbar_thumb" and thumb.rect.height >= 18)
        assert(repaints > 0)
        local initialTexts = table.concat(texts, "|")
        assert(initialTexts:find("All (10)", 1, true) and initialTexts:find("CLIP (1)", 1, true))
        local track, initialY = bg.rect, thumb.rect.y

        local beforeHover = repaints
        canvas.onmousemove({ x = track.x + 1, y = track.y + 1 })
        assert(repaints > beforeHover)
        bg = paint()
        assert(bg.name == "mini_scrollbar_bg_hot")

        canvas.onmousedown({ x = thumb.rect.x + 1, y = thumb.rect.y + 2 })
        canvas.onmousemove({ x = track.x + 1, y = track.y + track.height - 1 })
        canvas.onmouseup({})
        _, thumb = paint()
        assert(thumb.rect.y > initialY and table.concat(texts, "|") ~= initialTexts)

        local movedY = thumb.rect.y
        canvas.onwheel({ deltaY = -2 })
        _, thumb = paint()
        assert(thumb.rect.y < movedY, "wheel scrolling must move toward the start")
        canvas.onkeydown({ code = "End" })
        _, thumb = paint()
        assert(thumb.rect.y == track.y + track.height - 1 - thumb.rect.height)

        -- Click the CLIP filter chip (second chip in top filter bar) to filter down to 1 notice.
        local allWidth = gc:measureText("All (10)").width + 8
        canvas.onmousedown({ x = allWidth + 10, y = 8 })
        bg = paint()
        assert(bg == nil, "filtered single notice must not need a scrollbar")
        assert(table.concat(texts, "|"):find("Warning 1", 1, true))

        -- Empty state renders calm ready copy.
        setRows({})
        bg = paint()
        assert(bg == nil and table.concat(texts, "|"):find("No import notices", 1, true))
      end)
      Rectangle = oldRect
      assert(ok, err)
    end
  )

  test("import task deck classifies diagnostics and routes tab jumps", function()
    local Deck = require("src.ui.import_task_deck")
    assert(Deck.classifyNotice("FONT_CLIPPING").tag == "CLIP")
    assert(Deck.classifyNotice("FONT_CLIPPING").accent == true)
    assert(Deck.classifyNotice("DOCUMENT_VERSION_MIGRATED").tag == "MIGRATE")
    assert(Deck.classifyNotice("MISSING_GLYPHS_AS_SPACES").tag == "GLYPH")
    assert(Deck.classifyNotice("CELL_METRICS_CHANGED").tag == "GRID")
    assert(Deck.classifyNotice("UNKNOWN_CODE").tag == "INFO")

    local oldRect = Rectangle
    Rectangle = function(x, y, width, height)
      return { x = x, y = y, width = width, height = height }
    end
    local ok, err = pcall(function()
      local widgets, selectedTabs, jumpedTabs = {}, {}, {}
      local d = { data = {} }
      function d:canvas(spec)
        widgets[spec.id] = spec
        return self
      end
      function d:newrow()
        return self
      end
      function d:repaint() end

      local tabs = Deck.addTabs(d, {
        onSelect = function(id)
          selectedTabs[#selectedTabs + 1] = id
        end,
      })
      local card = Deck.addPreflightCard(d, {
        onAction = function(id)
          jumpedTabs[#jumpedTabs + 1] = id
        end,
      })
      tabs:setTabs({
        layers = { enabled = false, badge = "0", tone = "muted" },
        notices = { enabled = true, badge = "3", tone = "warn" },
      })
      -- Stepping right skips disabled Layers tab and lands on Notices.
      widgets.importTabs.onkeydown({ code = "ArrowRight" })
      assert(tabs:active() == "notices" and selectedTabs[1] == "notices")

      card:setState({
        kind = "warn",
        title = "3 import notices",
        detail = "Review before importing.",
        actionLabel = "Inspect notices >",
        actionTab = "notices",
      })
      local gc = {
        width = 296,
        height = 64,
        theme = {
          color = {
            window_face = { red = 210, green = 201, blue = 188, alpha = 255 },
            text = { red = 20, green = 18, blue = 16, alpha = 255 },
            selected = { red = 217, green = 93, blue = 83, alpha = 255 },
            button_normal_text = { red = 20, green = 18, blue = 16, alpha = 255 },
            disabled = { red = 140, green = 132, blue = 120, alpha = 255 },
          },
        },
      }
      function gc:measureText(text)
        return { width = #text * 5, height = 8 }
      end
      function gc:drawThemeRect() end
      function gc:fillRect() end
      function gc:fillText() end
      widgets.importPreflight.onpaint({ context = gc })
      local rect = assert(card:actionRect())
      widgets.importPreflight.onmousedown({ x = rect.x + 2, y = rect.y + 2 })
      widgets.importPreflight.onmouseup({ x = rect.x + 2, y = rect.y + 2 })
      assert(jumpedTabs[1] == "notices")
    end)
    Rectangle = oldRect
    assert(ok, err)
  end)
end
