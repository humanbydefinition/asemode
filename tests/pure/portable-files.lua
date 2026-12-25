return function(test)
  local FileFormat = require("src.portable.file_format")

  local function makeDialog(title, options)
    local d = {
      title = title,
      options = options or {},
      data = {},
      widgets = {},
      labels = {},
      buttons = {},
      modified = {},
      closed = false,
      shown = false,
    }
    function d:_applySpec(spec)
      if spec.id then
        if spec.option ~= nil then
          self.data[spec.id] = spec.option
        elseif spec.text ~= nil then
          self.data[spec.id] = spec.text
        elseif spec.selected ~= nil then
          self.data[spec.id] = spec.selected
        end
      end
    end
    function d:file(spec)
      self.widgets[spec.id] = spec
      if spec.filename ~= nil then
        self.data[spec.id] = spec.filename
      end
      return self
    end
    function d:combobox(spec)
      self.widgets[spec.id] = spec
      self:_applySpec(spec)
      return self
    end
    function d:label(spec)
      if spec.id then
        self.widgets[spec.id] = spec
      end
      self.labels[#self.labels + 1] = spec
      self:_applySpec(spec)
      return self
    end
    function d:button(spec)
      self.widgets[spec.id or spec.text] = spec
      self.buttons[#self.buttons + 1] = spec
      return self
    end
    function d:check(spec)
      self.widgets[spec.id or spec.text] = spec
      self:_applySpec(spec)
      return self
    end
    function d:canvas(spec)
      if spec.id or spec.text then
        self.widgets[spec.id or spec.text] = spec
      end
      return self
    end
    function d:separator(spec)
      self.labels[#self.labels + 1] = spec
      return self
    end
    function d:number(spec)
      self.widgets[spec.id or spec.text] = spec
      self:_applySpec(spec)
      return self
    end
    function d:samerow()
      return self
    end
    function d:newrow()
      return self
    end
    function d:repaint() end
    function d:show(spec)
      self.shown = spec or true
      return self
    end
    function d:close()
      if not self.closed then
        self.closed = true
        if self.options.onclose then
          self.options.onclose()
        end
      end
    end
    function d:modify(spec)
      self.modified[spec.id] = spec
      local widget = self.widgets[spec.id]
      if spec.filename ~= nil then
        if widget then
          widget.filename = spec.filename
        end
        self.data[spec.id] = spec.filename
        if widget and widget.onchange then
          widget.onchange()
        end
      end
      if spec.text ~= nil then
        if widget then
          widget.text = spec.text
        end
        if spec.id == "file" or spec.id == "documentFile" then
          self.data[spec.id] = spec.text
        end
      end
      if spec.option ~= nil then
        if widget then
          widget.option = spec.option
        end
        self.data[spec.id] = spec.option
      end
      if spec.enabled ~= nil and widget then
        widget.enabled = spec.enabled
      end
      if spec.visible ~= nil and widget then
        widget.visible = spec.visible
      end
      return self
    end
    return d
  end

  test("portable file formats map suffixes, labels, and pretty output", function()
    assert(FileFormat.DEFAULT == "textmode")
    local choices = FileFormat.choices()
    assert(#choices == 2)
    assert(choices[1].value == "textmode" and choices[1].suffix == ".textmode")
    assert(choices[1].label == ".textmode (compact JSON)" and choices[1].pretty == false)
    assert(choices[2].value == "textmode.json" and choices[2].suffix == ".textmode.json")
    assert(choices[2].label == ".textmode.json (formatted JSON)" and choices[2].pretty == true)
    assert(FileFormat.label("textmode") == choices[1].label)
    assert(FileFormat.label("textmode.json") == choices[2].label)
    assert(FileFormat.fromLabel(choices[1].label) == "textmode")
    assert(FileFormat.fromLabel(choices[2].label) == "textmode.json")
    assert(FileFormat.fromLabel("unknown") == nil)
    assert(FileFormat.pretty("textmode") == false and FileFormat.pretty("textmode.json") == true)
    assert(not pcall(FileFormat.format, "unknown"))
  end)

  test("portable filename normalization covers suffixes, paths, and directories", function()
    local cases = {
      { "poster", "poster.textmode", "poster.textmode.json" },
      { "poster.TEXTMODE", "poster.TEXTMODE", "poster.textmode.json" },
      { "poster.textmode.json", "poster.textmode", "poster.textmode.json" },
      { "poster.JSON", "poster.textmode", "poster.JSON" },
      { "poster.v2", "poster.v2.textmode", "poster.v2.textmode.json" },
      { "poster.TEXTMODE.JSON", "poster.textmode", "poster.TEXTMODE.JSON" },
      { "poster.foo.JSON", "poster.foo.textmode", "poster.foo.JSON" },
      { "poster.textmode", "poster.textmode", "poster.textmode.json" },
      {
        "/tmp/art/poster.textmode.json",
        "/tmp/art/poster.textmode",
        "/tmp/art/poster.textmode.json",
      },
      {
        "C:\\art\\poster.textmode.json",
        "C:\\art\\poster.textmode",
        "C:\\art\\poster.textmode.json",
      },
      { "C:/art\\poster", "C:/art\\poster.textmode", "C:/art\\poster.textmode.json" },
      { "/tmp/v1.2/poster", "/tmp/v1.2/poster.textmode", "/tmp/v1.2/poster.textmode.json" },
      {
        "资料/海报 postér",
        "资料/海报 postér.textmode",
        "资料/海报 postér.textmode.json",
      },
      {
        "/tmp/art/poster.v2.TEXTMODE.JSON",
        "/tmp/art/poster.v2.textmode",
        "/tmp/art/poster.v2.TEXTMODE.JSON",
      },
    }
    for _, item in ipairs(cases) do
      local compact, compactProblem = FileFormat.normalize(item[1], "textmode")
      local formatted, formattedProblem = FileFormat.normalize(item[1], "textmode.json")
      assert(
        compact == item[2],
        item[1] .. " compact -> " .. tostring(compact) .. " " .. tostring(compactProblem)
      )
      assert(
        formatted == item[3],
        item[1] .. " formatted -> " .. tostring(formatted) .. " " .. tostring(formattedProblem)
      )
    end

    for _, invalid in ipairs({
      "",
      "   ",
      "dir/",
      "dir\\",
      "/",
      ".",
      "..",
      ".json",
      ".textmode",
      ".textmode.json",
      ".TEXTMODE",
      "/tmp/.json",
      "C:\\.textmode.json",
      " .json",
    }) do
      local compact, compactProblem = FileFormat.normalize(invalid, "textmode")
      local formatted, formattedProblem = FileFormat.normalize(invalid, "textmode.json")
      assert(
        compact == nil and type(compactProblem) == "string",
        "expected failure for " .. invalid
      )
      assert(
        formatted == nil and type(formattedProblem) == "string",
        "expected failure for " .. invalid
      )
    end

    local switched = assert(FileFormat.normalize("poster.textmode", "textmode.json"))
    assert(switched == "poster.textmode.json")
    assert(FileFormat.normalize(switched, "textmode") == "poster.textmode")
    assert(FileFormat.normalize(switched, "textmode.json") == "poster.textmode.json")
    local switchedCase = assert(FileFormat.normalize("dir/poster.TEXTMODE", "textmode"))
    assert(switchedCase == "dir/poster.TEXTMODE")
    local changed = assert(FileFormat.normalize(switchedCase, "textmode.json"))
    assert(changed == "dir/poster.textmode.json")
    assert(FileFormat.normalize(changed, "textmode") == "dir/poster.textmode")

    local directories = {
      ["/tmp/existing"] = true,
      ["/tmp/poster.textmode"] = true,
      ["C:\\pictures\\poster.textmode.json"] = true,
    }
    local options = {
      isDirectory = function(path)
        return directories[path] == true
      end,
    }
    assert(FileFormat.normalize("/tmp/existing", "textmode", options) == nil)
    assert(FileFormat.normalize("/tmp/poster.textmode", "textmode", options) == nil)
    assert(FileFormat.normalize("C:\\pictures\\poster", "textmode.json", options) == nil)
    assert(
      FileFormat.normalize("/tmp/new-poster", "textmode", options) == "/tmp/new-poster.textmode"
    )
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
    assert(unsupported.error.message == "Expected textmode.document artwork (not an atlas)")
    local malformed = Codec.decode("{")
    assert(not malformed.ok and malformed.error.code == "INVALID_JSON")
  end)

  test("import dialog uses Textmode Document picker options and hides read paths", function()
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
    local oldApp, oldRead = app, require("src.core.util").read
    local ok, err = pcall(function()
      app = { isUIAvailable = false }
      package.loaded["src.document.portable_import"] = {}
      package.loaded["src.document.portable_export"] = {}
      package.loaded["src.document.model"] = {}
      package.loaded["src.document.profile"] = {}
      package.loaded["src.ui.portable"] = nil
      local dialogs, taskCallbacks = {}, nil
      local deps = {
        dialog = function(title, options)
          local d = makeDialog(title, options)
          dialogs[#dialogs + 1] = d
          return d
        end,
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
      local workflow = require("src.ui.portable").new(deps)
      workflow:importDocument()
      local d = dialogs[1]
      assert(d.title == "Import Textmode Document")
      local file = d.widgets.file
      assert(file.label == nil, "Import picker must not reserve a side label gutter")
      assert(file.title == "Import Textmode Document")
      assert(file.open == true)
      assert(table.concat(file.filetypes, ",") == "textmode,json")
      local guidance = {}
      for _, label in ipairs(d.labels) do
        if type(label) == "table" and label.text then
          guidance[#guidance + 1] = label.text
        end
      end
      local text = table.concat(guidance, "\n")
      assert(text:find("Open from:", 1, true))
      assert(text:find("- Asemode (this extension)", 1, true))
      assert(text:find("create.textmode.art", 1, true))
      assert(not text:find("Open .textmode", 1, true))

      local fileTypes = assert(d.widgets.importFileTypes)
      local painted, paintedColor, paintedX
      local oldRectangle = Rectangle
      Rectangle = function(x, y, width, height)
        return { x = x, y = y, width = width, height = height }
      end
      local paintedOk, paintedErr = pcall(function()
        local colors = {
          window_face = { red = 210, green = 201, blue = 188, alpha = 255 },
          text = { red = 20, green = 18, blue = 16, alpha = 255 },
        }
        local gc = {
          width = fileTypes.width,
          height = fileTypes.height,
          theme = { color = colors },
        }
        function gc:measureText(value)
          return { width = #value * 4, height = 8 }
        end
        function gc:fillRect() end
        function gc:fillText(value, x)
          painted = value
          paintedColor = self.color
          paintedX = x
        end
        fileTypes.onpaint({ context = gc })
        assert(painted == ".textmode, .textmode.json, .json", painted)
        assert(
          paintedX + #painted * 4 == fileTypes.width,
          "file types must align to the right edge"
        )
        local expected = require("src.ui.theme").blendColor(colors.window_face, colors.text, 0.58)
        if type(paintedColor) == "table" and type(expected) == "table" then
          assert(
            paintedColor.red == expected.red
              and paintedColor.green == expected.green
              and paintedColor.blue == expected.blue
              and paintedColor.alpha == expected.alpha
          )
        else
          assert(paintedColor == expected)
        end
        assert(paintedColor ~= colors.text)
      end)
      Rectangle = oldRectangle
      assert(paintedOk, paintedErr)

      d.data.file = "/secret/folder/poster.textmode"
      local U = require("src.core.util")
      rawset(U, "read", function()
        error("cannot open /secret/folder/poster.textmode: Permission denied", 0)
      end)
      d.widgets.read.onclick()
      local problem = dialogs[2]
      assert(problem.title == "Import needs changes")
      local lines = {}
      for _, label in ipairs(problem.labels) do
        if type(label) == "table" and label.text then
          lines[#lines + 1] = label.text
        end
      end
      local message = table.concat(lines, "\n")
      assert(message:find("Cannot read the selected file.", 1, true))
      assert(message:find("Permission", 1, true))
      assert(message:find("Aseprite asks", 1, true))
      assert(not message:find("/secret", 1, true), message)
      assert(not message:find("poster.textmode", 1, true), message)
      assert(problem.widgets.importProblemIcon ~= nil)
      assert(problem.widgets.importProblemDiagnostic == nil)

      -- Decode failures use a friendly headline/body with a muted diagnostic footnote.
      local function labelText(dialog)
        local texts = {}
        for _, label in ipairs(dialog.labels) do
          if type(label) == "table" and label.text then
            texts[#texts + 1] = label.text
          end
        end
        return table.concat(texts, "\n")
      end
      local function failRead(error)
        d.widgets.read.onclick()
        assert(taskCallbacks and taskCallbacks.complete)
        taskCallbacks.complete({ ok = false, error = error })
        return dialogs[#dialogs]
      end
      rawset(U, "read", function()
        return "{}"
      end)
      local atlasProblem = failRead({
        code = "UNSUPPORTED_FORMAT",
        path = "$.format",
        message = "Expected textmode.document artwork (not an atlas)",
      })
      local atlasText = labelText(atlasProblem)
      assert(atlasText:find("This file is not a Textmode Document.", 1, true), atlasText)
      assert(atlasText:find("Choose a .textmode or .textmode.json", 1, true), atlasText)
      assert(not atlasText:find("(not an atlas)", 1, true), atlasText)
      local diagnostic = assert(atlasProblem.widgets.importProblemDiagnostic)
      local painted, paintedColor
      local oldRectangle2 = Rectangle
      Rectangle = function(x, y, width, height)
        return { x = x, y = y, width = width, height = height }
      end
      local diagnosticOk, diagnosticErr = pcall(function()
        local colors = {
          window_face = { red = 210, green = 201, blue = 188, alpha = 255 },
          text = { red = 20, green = 18, blue = 16, alpha = 255 },
        }
        local gc = {
          width = diagnostic.width,
          height = diagnostic.height,
          theme = { color = colors },
        }
        function gc:measureText(value)
          return { width = #value * 4, height = 8 }
        end
        function gc:fillRect() end
        function gc:fillText(value)
          painted = value
          paintedColor = self.color
        end
        diagnostic.onpaint({ context = gc })
        assert(painted == "UNSUPPORTED_FORMAT · $.format", painted)
        assert(paintedColor ~= colors.text)
      end)
      Rectangle = oldRectangle2
      assert(diagnosticOk, diagnosticErr)

      local createProblem = failRead({
        code = "UNSUPPORTED_FORMAT",
        path = "$.format",
        message = "This is a Create project. Open it in Create and export it as a Textmode Document.",
      })
      local createText = labelText(createProblem)
      assert(createText:find("This is a Create project.", 1, true), createText)
      assert(createText:find("export it as a", 1, true), createText)
    end)
    rawset(require("src.core.util"), "read", oldRead)
    app = oldApp
    for _, name in ipairs(names) do
      package.loaded[name] = saved[name]
    end
    assert(ok, err)
  end)

  test("export dialog defaults to compact, switches suffixes, and forwards scope", function()
    local names = {
      "src.ui.document_workflow",
      "src.document.model",
      "src.document.profile",
      "src.document.edit",
      "src.document.clipboard",
      "src.unicode.names",
      "src.fonts.repertoire",
      "src.core.settings",
      "src.ui.replace_preview",
      "src.core.task",
    }
    local saved = {}
    for _, name in ipairs(names) do
      saved[name] = package.loaded[name]
    end
    local oldApp = app
    local ok, err = pcall(function()
      for _, name in ipairs(names) do
        if name ~= "src.ui.document_workflow" then
          package.loaded[name] = {}
        end
      end
      package.loaded["src.ui.document_workflow"] = nil
      app = {
        frame = { frameNumber = 1 },
        fs = {
          filePathAndTitle = function(path)
            return path:gsub("%.[^./\\]+$", "")
          end,
          isDirectory = function(path)
            return path == "/tmp/existing" or path == "/tmp/existing.textmode"
          end,
          isFile = function()
            return false
          end,
        },
      }
      local sprite = { filename = "/tmp/art/poster.aseprite", isValid = true }
      local layer = {}
      local dialogs, exported, preferences = {}, {}, {}
      local DocumentWorkflow = require("src.ui.document_workflow")
      local workflow = DocumentWorkflow.new({
        preferences = preferences,
        drawing = {
          active = function()
            return sprite, layer
          end,
        },
        dialog = function(title, options)
          local d = makeDialog(title, options)
          dialogs[#dialogs + 1] = d
          return d
        end,
        focusDialog = function()
          return false
        end,
        guard = function(fn)
          return fn
        end,
        portable = {
          exportDocument = function(_, target, selectedLayer, frame, options, path)
            exported[#exported + 1] = {
              sprite = target,
              layer = selectedLayer,
              frame = frame,
              options = options,
              path = path,
            }
          end,
        },
      })

      workflow:export()
      local d = dialogs[1]
      assert(d.title == "Export Textmode Document")
      assert(d.widgets.documentFile.label == "Textmode Document")
      assert(table.concat(d.widgets.documentFile.filetypes, ",") == "textmode,json")
      assert(d.data.documentFile == "/tmp/art/poster.textmode")
      assert(d.data.documentFormat == ".textmode (compact JSON)")
      assert(
        table.concat(d.widgets.documentFormat.options, "|")
          == table.concat(FileFormat.labels(), "|")
      )
      assert(
        d.data.documentFrames == "All frames" and d.data.documentTarget == "All Asemode layers"
      )
      assert(d.modified.documentDestination.text == "")
      assert(d.modified.documentDestination.visible == false)
      assert(d.widgets.documentDestination.visible == false)
      assert(d.widgets.export.enabled == true)

      d.data.documentFormat = ".textmode.json (formatted JSON)"
      d.widgets.documentFormat.onchange()
      assert(d.data.documentFile == "/tmp/art/poster.textmode.json")
      assert(d.widgets.documentFile.filename == "/tmp/art/poster.textmode.json")
      assert(d.modified.documentDestination.text == "")
      assert(d.modified.documentDestination.visible == false)
      d.data.documentFrames, d.data.documentTarget = "Active frame", "Active Asemode layer"
      d.data.documentFormat = ".textmode (compact JSON)"
      d.widgets.documentFormat.onchange()
      assert(d.data.documentFile == "/tmp/art/poster.textmode")
      assert(
        d.data.documentFrames == "Active frame" and d.data.documentTarget == "Active Asemode layer"
      )
      d.widgets.export.onclick()
      assert(d.closed)
      assert(#exported == 1)
      assert(
        exported[1].sprite == sprite
          and exported[1].layer == layer
          and exported[1].frame == app.frame
      )
      assert(exported[1].options.target == "selected" and exported[1].options.frames == "selected")
      assert(exported[1].options.format == "textmode" and exported[1].options.pretty == false)
      assert(exported[1].path == "/tmp/art/poster.textmode")
      assert(preferences.lastExportFolder == "/tmp/art")

      -- An unsaved sprite seeds the remembered export folder with a bare stem.
      sprite.filename = ""
      workflow:export()
      local unsaved = dialogs[2]
      assert(unsaved.data.documentFile == "/tmp/art/Asemode.textmode")
      unsaved.data.documentFormat = ".textmode.json (formatted JSON)"
      unsaved.widgets.documentFormat.onchange()
      assert(unsaved.data.documentFile == "/tmp/art/Asemode.textmode.json")
      unsaved:close()

      -- Picker-returned uppercase suffixes and format changes normalize consistently.
      sprite.filename = "/tmp/art/poster.aseprite"
      workflow:export()
      local picker = dialogs[3]
      picker.data.documentFile = "/tmp/art/poster.JSON"
      picker.widgets.documentFile.onchange()
      picker.data.documentFormat = ".textmode.json (formatted JSON)"
      picker.widgets.documentFormat.onchange()
      assert(picker.data.documentFile == "/tmp/art/poster.JSON")
      assert(picker.modified.documentDestination.text == "")
      assert(picker.modified.documentDestination.visible == false)
      picker.data.documentFormat = ".textmode (compact JSON)"
      picker.widgets.documentFormat.onchange()
      assert(picker.data.documentFile == "/tmp/art/poster.textmode")
      picker.widgets.export.onclick()
      assert(exported[2].path == "/tmp/art/poster.textmode")
      assert(exported[2].options.format == "textmode" and exported[2].options.pretty == false)

      workflow:export()
      local invalid = dialogs[4]
      invalid.data.documentFile = "/tmp/.json"
      invalid.widgets.documentFile.onchange()
      assert(invalid.widgets.export.enabled == false)
      assert(
        invalid.modified.documentDestination.text:find(
          "Enter a file name before the .json suffix.",
          1,
          true
        )
      )
      assert(invalid.modified.documentDestination.visible == true)
      assert(invalid.widgets.documentDestination.visible == true)
      invalid.data.documentFile = "/tmp/existing.textmode"
      invalid.widgets.documentFile.onchange()
      assert(invalid.widgets.export.enabled == false)
      assert(invalid.modified.documentDestination.text:find("folder", 1, true))
      assert(invalid.modified.documentDestination.visible == true)
      invalid.data.documentFile = "/tmp/poster.textmode"
      invalid.widgets.documentFile.onchange()
      assert(invalid.widgets.export.enabled == true)
      assert(invalid.modified.documentDestination.text == "")
      assert(invalid.modified.documentDestination.visible == false)
      assert(invalid.widgets.documentDestination.visible == false)
      invalid.data.documentFile = "poster.textmode"
      invalid.widgets.documentFile.onchange()
      assert(invalid.widgets.export.enabled == false)
      assert(invalid.modified.documentDestination.text == "Choose a folder for this file.")
      assert(invalid.modified.documentDestination.visible == true)
      assert(invalid.widgets.documentDestination.visible == true)
      invalid:close()
    end)
    app = oldApp
    for _, name in ipairs(names) do
      package.loaded[name] = saved[name]
    end
    assert(ok, err)
  end)

  test("export review writes reviewed bytes after overwrite checks and retries", function()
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
    local U = require("src.core.util")
    local oldWrite, oldApp = U.write, app
    local ok, err = pcall(function()
      local exportedOptions, localTileMasks = {}, false
      package.loaded["src.document.portable_import"] = {}
      package.loaded["src.document.portable_export"] = {
        export = function(sprite, layer, frame, options)
          exportedOptions[#exportedOptions + 1] = options
          return {
            document = { frames = { {} } },
            text = '{"format":"textmode.document"}',
            outside = 0,
            excluded = {},
            usesLocalTileMasks = localTileMasks,
            review = { minLayers = 1, maxLayers = 1, layerCount = 2 },
          }
        end,
      }
      package.loaded["src.document.model"] = {}
      package.loaded["src.document.profile"] = {}
      package.loaded["src.ui.portable"] = nil

      local alerts, checkedFiles, written, guardedErrors, subscriptions, offs =
        {}, {}, {}, {}, {}, {}
      local alertReturn, writeFailure = 1, nil
      local fileExists = {}
      app = {
        sprite = nil,
        frame = 1,
        fs = {
          isDirectory = function()
            return false
          end,
          isFile = function(path)
            checkedFiles[#checkedFiles + 1] = path
            return fileExists[path] == true
          end,
        },
        alert = function(spec)
          alerts[#alerts + 1] = spec
          return alertReturn
        end,
      }
      rawset(U, "write", function(path, data)
        if writeFailure then
          error(writeFailure, 0)
        end
        written[#written + 1] = { path = path, data = data }
      end)
      local dialogs = {}
      local deps = {
        library = {
          resource = function()
            return nil
          end,
        },
        drawing = {
          flush = function() end,
          flushDeferred = function() end,
          snapshot = function()
            return {}
          end,
        },
        tasks = {
          isActive = function()
            return false
          end,
          start = function(_, task, callbacks)
            local result = task:finish()
            callbacks.complete(result)
            if callbacks.cleanup then
              callbacks.cleanup("completed")
            end
            return { cancel = function() end }
          end,
        },
        dialog = function(title, options)
          local d = makeDialog(title, options)
          dialogs[#dialogs + 1] = d
          return d
        end,
        guard = function(fn)
          return function(...)
            local okCall, callError = pcall(fn, ...)
            if not okCall then
              guardedErrors[#guardedErrors + 1] = tostring(callError)
            end
          end
        end,
      }
      local workflow = require("src.ui.portable").new(deps)
      local function newSprite()
        local sprite = {
          isValid = true,
          frames = { true },
          events = {
            on = function(_, _, callback)
              subscriptions[#subscriptions + 1] = callback
              return "sub-" .. #subscriptions
            end,
            off = function(_, id)
              offs[#offs + 1] = id
            end,
          },
        }
        app.sprite = sprite
        return sprite
      end

      local sprite = newSprite()
      workflow:exportDocument(
        sprite,
        {},
        1,
        { target = "all", frames = "all", format = "textmode" },
        "/tmp/out/poster.json"
      )
      assert(exportedOptions[1].pretty == false and exportedOptions[1].format == "textmode")
      local review = dialogs[1]
      assert(review.title == "Review Textmode Export")
      local summaryTexts, saveButton = {}, nil
      for _, label in ipairs(review.labels) do
        if type(label) == "table" and label.text then
          summaryTexts[#summaryTexts + 1] = label.text
        end
      end
      for _, button in ipairs(review.buttons) do
        if button.text == "Save" then
          saveButton = button
        end
      end
      assert(summaryTexts[1] == "poster.textmode")
      assert(summaryTexts[2] == ".textmode (compact JSON)")
      assert(summaryTexts[4] == "2")
      assert(saveButton and saveButton.onclick)
      assert(review.widgets.exportReviewNotes == nil, "a clean review must not show a notes canvas")

      fileExists["/tmp/out/poster.textmode"] = true
      alertReturn = 2
      saveButton.onclick()
      assert(#written == 0 and not review.closed)
      assert(alerts[1].title == "Replace Textmode Document")
      assert(table.concat(alerts[1].text, "\n"):find("/tmp/out/poster.textmode", 1, true))
      alertReturn = 1
      saveButton.onclick()
      assert(#written == 1 and written[1].path == "/tmp/out/poster.textmode")
      assert(written[1].data == '{"format":"textmode.document"}')
      assert(review.closed and #offs == 1)
      for _, checked in ipairs(checkedFiles) do
        assert(checked ~= "/tmp/out/poster.json", "existence must use the normalized path")
      end

      -- A local-mask warning renders as wrapped native labels above Save.
      localTileMasks = true
      local maskSprite = newSprite()
      workflow:exportDocument(
        maskSprite,
        {},
        1,
        { target = "all", frames = "all", format = "textmode" },
        "/tmp/out/mask.json"
      )
      local maskReview = dialogs[#dialogs]
      assert(
        maskReview.widgets.exportReviewNotes == nil,
        "warnings must not use a custom notes canvas"
      )
      local maskTexts = {}
      for _, label in ipairs(maskReview.labels) do
        if type(label) == "table" and label.text then
          maskTexts[#maskTexts + 1] = label.text
        end
      end
      local maskText = table.concat(maskTexts, " ")
      assert(
        maskText:find(
          "Tileset layers that use Alpha or Luminance masks can look different in JSON. Portable remap uses the Textmode mask.",
          1,
          true
        ),
        maskText
      )
      maskReview:close()
      localTileMasks = false

      -- Formatted direct calls, I/O failure retry, and overwrite confirmation on retry.
      local formattedSprite = newSprite()
      dialogs = {}
      checkedFiles, alerts, written = {}, {}, {}
      fileExists = { ["/tmp/out/poster.textmode.json"] = true }
      alertReturn = 1
      workflow:exportDocument(
        formattedSprite,
        {},
        1,
        { target = "all", frames = "all", format = "textmode.json" },
        "/tmp/out/poster"
      )
      assert(exportedOptions[3].pretty == true and exportedOptions[3].format == "textmode.json")
      local formattedReview = dialogs[1]
      local formattedSave
      for _, button in ipairs(formattedReview.buttons) do
        if button.text == "Save" then
          formattedSave = button
        end
      end
      fileExists = {}
      writeFailure = "disk full"
      formattedSave.onclick()
      assert(#written == 0 and not formattedReview.closed)
      assert(#alerts == 1 and alerts[1].title == "Cannot save Textmode Document")
      assert(alerts[1].text[1] == "The file could not be written.")
      -- A retry checks the path again and confirms an existing final file.
      fileExists["/tmp/out/poster.textmode.json"] = true
      writeFailure = nil
      alertReturn = 2
      formattedSave.onclick()
      assert(#written == 0 and not formattedReview.closed and #alerts == 2)
      assert(alerts[2].text[2] == "/tmp/out/poster.textmode.json")
      alertReturn = 1
      formattedSave.onclick()
      assert(#written == 1 and written[1].path == "/tmp/out/poster.textmode.json")
      assert(formattedReview.closed)

      -- Closing a review cancels without writing and releases the subscription.
      local cancelSprite = newSprite()
      dialogs, written, offs = {}, {}, {}
      local beforeOffs = #offs
      workflow:exportDocument(
        cancelSprite,
        {},
        1,
        { target = "all", frames = "all" },
        "/tmp/out/cancel.json"
      )
      local cancelReview = dialogs[1]
      assert(exportedOptions[4].format == "textmode" and exportedOptions[4].pretty == false)
      cancelReview:close()
      assert(#written == 0 and #offs == beforeOffs + 1)

      -- Source changes block Save until the export is reopened.
      local changedSprite = newSprite()
      dialogs, written, offs = {}, {}, {}
      guardedErrors = {}
      workflow:exportDocument(
        changedSprite,
        {},
        1,
        { target = "all", frames = "all" },
        "/tmp/out/changed.textmode.json"
      )
      local changedReview = dialogs[1]
      subscriptions[#subscriptions]({})
      local changedSave
      for _, button in ipairs(changedReview.buttons) do
        if button.text == "Save" then
          changedSave = button
        end
      end
      changedSave.onclick()
      assert(#written == 0 and not changedReview.closed)
      assert(guardedErrors[1]:find("export source changed", 1, true))
      changedReview:close()
      assert(#offs == 1)
    end)
    rawset(U, "write", oldWrite)
    app = oldApp
    for _, name in ipairs(names) do
      package.loaded[name] = saved[name]
    end
    assert(ok, err)
  end)
end
