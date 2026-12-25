return function(test)
  local function makeDialog(title)
    local d = {
      title = title,
      data = {},
      controls = {},
      buttonsById = {},
      buttonsByText = {},
      modified = {},
      order = {},
      closed = false,
      shown = false,
    }
    setmetatable(d, {
      __index = function(_, name)
        return function(self, arg)
          if name == "modify" and type(arg) == "table" then
            if arg.id then
              self.modified[arg.id] = arg
              if arg.option ~= nil then
                self.data[arg.id] = arg.option
              elseif arg.text ~= nil then
                self.data[arg.id] = arg.text
              end
              if arg.enabled ~= nil and self.controls[arg.id] then
                self.controls[arg.id].enabled = arg.enabled
              end
            end
          elseif name == "button" and type(arg) == "table" then
            if arg.id then
              self.buttonsById[arg.id] = arg
              self.controls[arg.id] = arg
            end
            if arg.text then
              self.buttonsByText[arg.text] = arg
            end
          elseif name == "show" then
            self.shown = true
          elseif name == "close" then
            if not self.closed then
              self.closed = true
              if self.onClose then
                self.onClose()
              end
            end
          elseif type(arg) == "table" and arg.id then
            self.controls[arg.id] = arg
            self.order[#self.order + 1] = arg.id
            if arg.option ~= nil then
              self.data[arg.id] = arg.option
            elseif arg.text ~= nil then
              self.data[arg.id] = arg.text
            elseif arg.selected ~= nil then
              self.data[arg.id] = arg.selected
            end
          end
          return self
        end
      end,
    })
    return d
  end

  test("import font dialog saves to the library without layer actions", function()
    local oldApp = app
    local alerts = {}
    app = {
      sprite = nil,
      layer = nil,
      alert = function(spec)
        alerts[#alerts + 1] = spec
      end,
    }
    local savedWorkflow = package.loaded["src.ui.font_workflow"]
    local savedLoader = package.loaded["src.fonts.loader"]
    local savedPreview = package.loaded["src.ui.font_import_preview"]
    local savedBrowser = package.loaded["src.ui.font_browser"]
    local savedModel = package.loaded["src.document.model"]
    local savedProfile = package.loaded["src.document.profile"]
    local savedTilesetSlicer = package.loaded["src.ui.tileset_slicer"]
    local ok, err = pcall(function()
      local previews = {}
      local tileOpen
      package.loaded["src.ui.tileset_slicer"] = {
        open = function(deps, options)
          tileOpen = { deps = deps, options = options }
        end,
      }
      package.loaded["src.fonts.loader"] = {
        inspect = function(path)
          return { path = path, bytes = "fontbytes", name = "Uploaded", extractedName = "Uploaded" }
        end,
      }
      package.loaded["src.document.model"] = {
        requireEligible = function() end,
        managed = function()
          return false
        end,
        geometry = function()
          return { cellWidth = 8, cellHeight = 8, originX = 0, originY = 0 }
        end,
        textLayer = function()
          return false
        end,
        layers = function()
          return {}
        end,
        meta = function()
          return {}
        end,
        coverage = function()
          return { columns = 1, rows = 1 }
        end,
      }
      package.loaded["src.document.profile"] = {
        index = function()
          return { profile = { pixelSize = 8 } }
        end,
        defaultStamps = function()
          return "A", "B"
        end,
      }
      package.loaded["src.ui.font_import_preview"] = {
        CANVAS_WIDTH = 264,
        CANVAS_HEIGHT = 206,
        new = function()
          local preview = {}
          function preview:clearCache()
            self.cleared = true
          end
          function preview:setCandidate(candidate)
            self.candidate = candidate
          end
          function preview:setOptions(options)
            self.options = options
          end
          previews[#previews + 1] = preview
          return preview
        end,
      }
      package.loaded["src.ui.font_browser"] = {
        WIDTH = 320,
        HEIGHT = 300,
        attachCanvas = function(d, id)
          return d:canvas({ id = id })
        end,
        new = function(_, options)
          local browser = { entries = {}, current = nil, options = options }
          function browser:setEntries(entries, pick)
            self.entries = entries
            self.current = pick or entries[1]
          end
          function browser:selected()
            return self.current
          end
          function browser:select(value)
            for _, entry in ipairs(self.entries) do
              if entry.id == value or entry.label == value then
                self.current = entry
                if self.options.onSelect then
                  self.options.onSelect()
                end
                return true
              end
            end
          end
          function browser:setFilter() end
          function browser:setSearch() end
          function browser:setTilesetColorMode() end
          function browser:clearCache() end
          function browser:paint() end
          function browser:handleMouseDown()
            return false
          end
          function browser:handleMouseMove()
            return false
          end
          function browser:handleMouseUp()
            return false
          end
          function browser:handleWheel()
            return false
          end
          function browser:handleKeyDown()
            return false
          end
          return browser
        end,
      }
      package.loaded["src.ui.font_workflow"] = nil

      local dialogs = {}
      local function dialog(title, options)
        local d = makeDialog(title)
        d.singleton = options and options.singleton
        dialogs[#dialogs + 1] = d
        return d
      end
      local staged, committed = {}, {}
      local library
      library = {
        error = nil,
        duplicate = false,
        catalog = function()
          return {
            {
              id = "atascii",
              kind = "bundled",
              assetKind = "sfnt",
              name = "ATASCII",
              label = "ATASCII",
              author = "Author",
            },
          }
        end,
        author = function(_, entry)
          return entry.author or "Unknown"
        end,
        stage = function(_, candidate, name)
          staged[#staged + 1] = { candidate = candidate, name = name }
          return { id = "user-font", sha256 = "abc", name = name, duplicate = library.duplicate }
        end,
        commit = function(_, item)
          committed[#committed + 1] = item
        end,
      }
      local controls = {
        setNumericEnabled = function(_, d, ids, enabled)
          for _, id in ipairs(ids) do
            if d.controls[id] then
              d.controls[id].enabled = enabled
            end
          end
        end,
        addFontSizeInput = function(_, d, text, options)
          d:number({
            id = "size",
            text = text or "8",
            onchange = options and options.onchange,
          })
          return d
        end,
        addNumericInput = function(_, d, id, _, text, options)
          d:number({ id = id, text = text, onchange = options and options.onchange })
          return d
        end,
      }
      local focused = {}
      local workflow = require("src.ui.font_workflow").new({
        library = library,
        drawing = {},
        dialog = dialog,
        focusDialog = function(key)
          focused[#focused + 1] = key
          return false
        end,
        guard = function(fn)
          return fn
        end,
        controls = controls,
        tasks = {
          isActive = function()
            return false
          end,
          start = function() end,
        },
        invalidate = function() end,
        isDialogOpen = function(d)
          return not d.closed
        end,
        onDialogClose = function(d, callback)
          d.onClose = callback
        end,
      })

      workflow:importFont(false)
      local manager = dialogs[1]
      assert(manager.title == "Fonts & Tilesets" and manager.shown)
      assert(
        manager.controls.libraryError
          and manager.controls.libraryError.text
            == "Saved Library unavailable. Open <Manage..> to reset it."
      )
      assert(manager.controls.libraryErrorDetail == nil)
      assert(
        manager.controls.libraryErrorIcon
          and manager.controls.libraryErrorIcon.width == 12
          and manager.controls.libraryErrorIcon.height == 12
          and manager.controls.libraryErrorIcon.label == nil
          and manager.controls.libraryErrorIcon.visible == false
      )
      manager.buttonsById.uploadTileset.onclick()
      assert(tileOpen and tileOpen.options.title == "Import Tileset")
      assert(tileOpen.options.singleton == "importTileset")
      assert(tileOpen.options.allowApply == nil and tileOpen.options.onApply == nil)
      assert(tileOpen.options.canAdd == nil and tileOpen.options.canReplace == nil)
      assert(tileOpen.deps.library == library and tileOpen.deps.onLibraryChanged)
      manager.buttonsById.uploadFont.onclick()
      local imp = dialogs[#dialogs]
      assert(imp.title == "Import Font" and imp.shown and not imp.closed)

      assert(imp.buttonsById.saveFontToLibrary and imp.buttonsById.cancelUpload)
      assert(imp.buttonsById.addLayer == nil)
      assert(imp.buttonsById.replaceLayerFont == nil)
      assert(imp.buttonsById.saveFontOnly == nil)
      assert(not imp.controls.saveToLibrary and not imp.controls.fontSizing)
      assert(imp.buttonsByText["Add layer.."] == nil)
      assert(imp.buttonsByText["Replace layer font.."] == nil)
      assert(imp.buttonsByText["Save only"] == nil)
      assert(imp.controls.size)
      assert(not imp.controls.cellSizing)
      assert(not imp.controls.cellWidth and not imp.controls.cellHeight)

      imp.data.size = "14"
      imp.controls.size.onchange()
      assert(previews[1].options.pixelSize == 14)
      assert(previews[1].options.cellWidth == nil and previews[1].options.cellHeight == nil)

      imp.data.path = "/tmp/demo.ttf"
      imp.controls.path.onchange()
      assert(imp.data.displayName == "Uploaded")
      assert(previews[1].candidate.path == "/tmp/demo.ttf")
      imp.data.displayName = "My Font"
      imp.buttonsById.saveFontToLibrary.onclick()
      assert(#staged == 1 and staged[1].candidate.path == "/tmp/demo.ttf")
      assert(staged[1].name == "My Font" and #committed == 1 and imp.closed)

      library.duplicate = true
      manager.buttonsById.uploadFont.onclick()
      local duplicate = dialogs[#dialogs]
      duplicate.data.path = "/tmp/demo.ttf"
      duplicate.controls.path.onchange()
      duplicate.data.displayName = "Duplicate"
      duplicate.buttonsById.saveFontToLibrary.onclick()
      assert(#alerts == 1 and alerts[1].text[1]:find("already in your Library", 1, true))
      assert(duplicate.closed)

      library.error = "Saved Library unavailable"
      manager.buttonsById.uploadFont.onclick()
      assert(dialogs[#dialogs].buttonsById.saveFontToLibrary.enabled == false)

      library.error = nil
      app.sprite, app.layer = { isValid = true }, {}
      workflow:importFont()
      local managerWithTarget = dialogs[#dialogs]
      local dialogCount = #dialogs
      local focusCount = #focused
      workflow:addLayer()
      assert(#dialogs == dialogCount, "same library context must reuse one dialog")
      assert(#focused == focusCount + 1 and focused[#focused] == "fonts")
      assert(managerWithTarget.title == "Fonts & Tilesets")
      assert(managerWithTarget.singleton == "fonts")
      for _, id in ipairs({ "uploadFont", "uploadTileset", "manageUserFonts", "replaceLayerFont" }) do
        assert(managerWithTarget.buttonsById[id])
      end
      local function signature(d)
        local parts = {}
        for id, control in pairs(d.controls) do
          parts[#parts + 1] = table.concat({
            id,
            tostring(control.text),
            tostring(control.label),
            tostring(control.enabled),
            tostring(control.visible),
            control.options and table.concat(control.options, "|") or "",
          }, "\0")
        end
        table.sort(parts)
        return table.concat(parts, "\n")
      end
      local firstSignature = signature(managerWithTarget)
      app.layer = {}
      workflow:addLayer()
      local reopened = dialogs[#dialogs]
      assert(reopened ~= managerWithTarget and managerWithTarget.closed)
      assert(reopened.title == "Fonts & Tilesets" and reopened.singleton == "fonts")
      assert(
        signature(reopened) == firstSignature,
        "reopened library panels must keep the same controls"
      )

      app.sprite, app.layer = nil, nil
      dialogCount = #dialogs
      assert(not pcall(workflow.addLayer, workflow))
      assert(#dialogs == dialogCount)
    end)
    app = oldApp
    package.loaded["src.ui.font_workflow"] = savedWorkflow
    package.loaded["src.fonts.loader"] = savedLoader
    package.loaded["src.ui.font_import_preview"] = savedPreview
    package.loaded["src.ui.font_browser"] = savedBrowser
    package.loaded["src.document.model"] = savedModel
    package.loaded["src.document.profile"] = savedProfile
    package.loaded["src.ui.tileset_slicer"] = savedTilesetSlicer
    if not ok then
      error(err, 0)
    end
  end)

  test("import tileset dialog saves to the library", function()
    local oldApp = app
    local alerts = {}
    app = {
      alert = function(spec)
        alerts[#alerts + 1] = spec
      end,
    }
    local TilesetSlicer = require("src.ui.tileset_slicer")
    local Loader = require("src.fonts.loader")
    local originalNewPreview = TilesetSlicer.newPreview
    local originalInspectTileset = Loader.inspectTileset
    local originalTilesetCandidate = Loader.tilesetCandidate
    local ok, err = pcall(function()
      local imageLoads, mapLoads = {}, {}
      local preview = {
        imagePath = nil,
        sheetImage = nil,
        sheetPalette = nil,
        sheetWidth = 256,
        sheetHeight = 256,
        setImage = function(self, path, _, reload)
          if self.imagePath == path and self.sheetImage and not reload then
            return true
          end
          imageLoads[#imageLoads + 1] = { path = path, reload = reload }
          self.imagePath = path
          self.sheetImage = { path = path, width = 256, height = 256 }
          self.sheetPalette = { path = path }
          return true
        end,
        setCharPath = function(self, path, reload)
          if self.charPath == path and not reload then
            return
          end
          mapLoads[#mapLoads + 1] = { path = path, reload = reload }
          self.charPath = path
          self.charMap = path and { format = "playscii", columns = 32, rows = 32, count = 1024 }
        end,
        setLayout = function(self, params)
          self.colorMode = params.colorMode
          self.layout = {
            columns = tonumber(params.columns),
            rows = tonumber(params.rows),
            count = tonumber(params.count),
            marginX = tonumber(params.margin),
            marginY = tonumber(params.margin),
            spacingX = tonumber(params.spacing),
            spacingY = tonumber(params.spacing),
          }
          self.characters = (not self.charMap or self.layout.columns == self.charMap.columns)
              and { "A" }
            or nil
        end,
      }
      rawset(TilesetSlicer, "newPreview", function()
        return preview
      end)
      local lastCandidateSource
      local inspectCalls = 0
      rawset(Loader, "inspectTileset", function()
        inspectCalls = inspectCalls + 1
        error("Save must not reread tileset files")
      end)
      rawset(Loader, "tilesetCandidate", function(source)
        lastCandidateSource = source
        return {
          path = source.imagePath,
          charPath = source.charPath,
          tileWidth = 8,
          tileHeight = 8,
          columns = source.layout.columns,
          rows = source.layout.rows,
          count = 256,
          marginX = source.layout.marginX,
          marginY = source.layout.marginY,
          spacingX = source.layout.spacingX,
          spacingY = source.layout.spacingY,
          characters = { " ", "A" },
          hasExplicitMap = source.map ~= nil,
          tilePixels = "pixels",
          sha256 = "sha",
          defaultColorMode = source.colorMode,
          defaultMaskMode = source.maskMode,
          portableTileset = { id = "tileset-v1-sha256:" .. string.rep("a", 64), name = "" },
        }
      end)

      local dialogs = {}
      local function dialog(title, options)
        local d = makeDialog(title)
        d.singleton = options and options.singleton
        dialogs[#dialogs + 1] = d
        return d
      end
      local staged, committed, changed = {}, {}, {}
      local library
      library = {
        error = nil,
        duplicate = false,
        stageTileset = function(_, candidate, name)
          staged[#staged + 1] = { candidate = candidate, name = name }
          return {
            id = "user-ts-test",
            kind = "user",
            name = name,
            duplicate = library.duplicate,
          }
        end,
        commit = function(_, item)
          committed[#committed + 1] = item
        end,
      }
      local baseDeps = {
        dialog = dialog,
        library = library,
        guard = function(fn)
          return fn
        end,
        onLibraryChanged = function(entry)
          changed[#changed + 1] = entry
        end,
      }

      TilesetSlicer.open(baseDeps, { title = "Import Tileset", singleton = "importTileset" })
      local d = dialogs[#dialogs]
      assert(d.title == "Import Tileset" and d.shown)
      assert(d.buttonsById.tsSaveLibrary and d.buttonsById.tsCancel)
      assert(d.buttonsById.tsSaveLibrary.text == "Save to Library")
      assert(d.controls.tsColorMode and not d.controls.tsMaskMode)
      assert(d.buttonsById.tsSaveLibrary.enabled == false)
      assert(d.buttonsById.tsAddLayer == nil and d.buttonsById.tsReplaceLayer == nil)
      assert(d.buttonsById.tsSaveLibraryOnly == nil and not d.controls.tsSaveToLibrary)
      assert(d.buttonsByText["Add layer.."] == nil)
      assert(d.buttonsByText["Replace layer font.."] == nil)
      assert(d.buttonsByText["Save only"] == nil)

      d.data.tsPath = "/tmp/sheet.png"
      d.controls.tsPath.onchange()
      assert(d.data.tsDisplayName == "sheet")
      assert(d.buttonsById.tsSaveLibrary.enabled)
      assert(#imageLoads == 1 and imageLoads[1].reload == true and #mapLoads == 0)
      local loadsBeforeSave = #imageLoads + #mapLoads
      d.data.tsDisplayName = "My Tileset"
      d.data.tsMargin, d.data.tsSpacing = "2", "3"
      d.controls.tsSpacing.onchange()
      d.buttonsById.tsSaveLibrary.onclick()
      assert(#imageLoads + #mapLoads == loadsBeforeSave and inspectCalls == 0)
      assert(
        lastCandidateSource.imagePath == "/tmp/sheet.png" and lastCandidateSource.charPath == nil
      )
      assert(lastCandidateSource.layout.marginX == 2 and lastCandidateSource.layout.spacingX == 3)
      assert(lastCandidateSource.image == preview.sheetImage and lastCandidateSource.map == nil)
      assert(
        lastCandidateSource.colorMode == "remap" and lastCandidateSource.maskMode == "textmode"
      )
      assert(#staged == 1 and staged[1].name == "My Tileset")
      assert(#committed == 1 and changed[1].id == "user-ts-test" and changed[1].kind == "user")
      assert(d.closed)

      TilesetSlicer.open(baseDeps, {
        title = "Import Tileset with Map",
        singleton = "importTilesetMap",
      })
      local mapped = dialogs[#dialogs]
      assert(mapped.buttonsById.tsSaveLibrary.text == "Save to Library")
      mapped.data.tsPath = "/tmp/sheet.png"
      mapped.controls.tsPath.onchange()
      mapped.data.tsCharPath = "/tmp/sheet.char"
      mapped.controls.tsCharPath.onchange()
      assert(mapped.data.tsColumns == "32" and mapped.data.tsRows == "32")
      assert(mapped.data.tsCount == "1024" and mapped.buttonsById.tsSaveLibrary.enabled)
      mapped.data.tsColumns = "16"
      mapped.controls.tsColumns.onchange()
      assert(not mapped.buttonsById.tsSaveLibrary.enabled)
      mapped.data.tsColumns = "32"
      mapped.controls.tsColumns.onchange()
      mapped.data.tsColorMode = "Native tile colors (RGBA)"
      mapped.controls.tsColorMode.onchange()
      mapped.data.tsDisplayName = "Mapped Tileset"
      library.duplicate = true
      loadsBeforeSave = #imageLoads + #mapLoads
      mapped.buttonsById.tsSaveLibrary.onclick()
      assert(#imageLoads + #mapLoads == loadsBeforeSave and inspectCalls == 0)
      assert(
        lastCandidateSource.map.format == "playscii" and lastCandidateSource.layout.count == 1024
      )
      assert(
        lastCandidateSource.map == preview.charMap
          and lastCandidateSource.image == preview.sheetImage
      )
      assert(
        lastCandidateSource.colorMode == "native" and lastCandidateSource.maskMode == "textmode"
      )
      assert(#alerts == 1)
      assert(alerts[1].text[1]:find("already in your Library", 1, true))
      assert(mapped.closed)

      library.error = "Saved Library unavailable"
      TilesetSlicer.open(baseDeps, { title = "Import Tileset", singleton = "importTilesetError" })
      assert(dialogs[#dialogs].buttonsById.tsSaveLibrary.enabled == false)
    end)
    rawset(TilesetSlicer, "newPreview", originalNewPreview)
    rawset(Loader, "inspectTileset", originalInspectTileset)
    rawset(Loader, "tilesetCandidate", originalTilesetCandidate)
    app = oldApp
    if not ok then
      error(err, 0)
    end
  end)
end
