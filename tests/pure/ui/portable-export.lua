local DialogFake = require("tests.pure.helpers.dialog_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

local function mergeFs(overrides)
  local fs = {}
  for k, v in pairs(Host.fs) do
    fs[k] = v
  end
  for k, v in pairs(overrides or {}) do
    fs[k] = v
  end
  return fs
end

local function labelTexts(dialog)
  local texts = {}
  for _, label in ipairs(dialog.labels) do
    if type(label) == "table" and label.text then
      texts[#texts + 1] = label.text
    end
  end
  return texts
end

return function(test)
  local FileFormat = require("src.portable.file_format")

  test("export dialog defaults to compact, switches suffixes, and forwards scope", function()
    Sandbox.withEnv({
      hostDefaults = true,
      modules = {
        ["src.document.model"] = {},
        ["src.document.profile"] = {},
        ["src.document.edit"] = {},
        ["src.document.clipboard"] = {},
        ["src.unicode.names"] = {},
        ["src.fonts.repertoire"] = {},
        ["src.session.settings"] = {},
        ["src.ui.replace_preview"] = {},
        ["src.core.task"] = {},
      },
      reload = { "src.ui.document_workflow" },
      app = {
        frame = { frameNumber = 1 },
        fs = mergeFs({
          filePathAndTitle = function(path)
            return path:gsub("%.[^./\\]+$", "")
          end,
          isDirectory = function(path)
            return path == "/tmp/existing" or path == "/tmp/existing.textmode"
          end,
          isFile = function()
            return false
          end,
        }),
      },
    }, function()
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
        dialog = DialogFake.makeClass(dialogs),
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
      assert(d.controls.documentFile.label == "Textmode Document")
      assert(table.concat(d.controls.documentFile.filetypes, ",") == "textmode,json")
      assert(d.data.documentFile == "/tmp/art/poster.textmode")
      assert(d.data.documentFormat == ".textmode (compact JSON)")
      assert(
        table.concat(d.controls.documentFormat.options, "|")
          == table.concat(FileFormat.labels(), "|")
      )
      assert(
        d.data.documentFrames == "All frames" and d.data.documentTarget == "All Asemode layers"
      )
      assert(d.modified.documentDestination.text == "")
      assert(d.modified.documentDestination.visible == false)
      assert(d.controls.documentDestination.visible == false)
      assert(d.controls.export.enabled == true)

      d.data.documentFormat = ".textmode.json (formatted JSON)"
      d.controls.documentFormat.onchange()
      assert(d.data.documentFile == "/tmp/art/poster.textmode.json")
      assert(d.controls.documentFile.filename == "/tmp/art/poster.textmode.json")
      assert(d.modified.documentDestination.text == "")
      assert(d.modified.documentDestination.visible == false)
      d.data.documentFrames, d.data.documentTarget = "Active frame", "Active Asemode layer"
      d.data.documentFormat = ".textmode (compact JSON)"
      d.controls.documentFormat.onchange()
      assert(d.data.documentFile == "/tmp/art/poster.textmode")
      assert(
        d.data.documentFrames == "Active frame" and d.data.documentTarget == "Active Asemode layer"
      )
      d.controls.export.onclick()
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
      unsaved.controls.documentFormat.onchange()
      assert(unsaved.data.documentFile == "/tmp/art/Asemode.textmode.json")
      unsaved:close()

      -- Picker-returned uppercase suffixes and format changes normalize consistently.
      sprite.filename = "/tmp/art/poster.aseprite"
      workflow:export()
      local picker = dialogs[3]
      picker.data.documentFile = "/tmp/art/poster.JSON"
      picker.controls.documentFile.onchange()
      picker.data.documentFormat = ".textmode.json (formatted JSON)"
      picker.controls.documentFormat.onchange()
      assert(picker.data.documentFile == "/tmp/art/poster.JSON")
      assert(picker.modified.documentDestination.text == "")
      assert(picker.modified.documentDestination.visible == false)
      picker.data.documentFormat = ".textmode (compact JSON)"
      picker.controls.documentFormat.onchange()
      assert(picker.data.documentFile == "/tmp/art/poster.textmode")
      picker.controls.export.onclick()
      assert(exported[2].path == "/tmp/art/poster.textmode")
      assert(exported[2].options.format == "textmode" and exported[2].options.pretty == false)

      workflow:export()
      local invalid = dialogs[4]
      invalid.data.documentFile = "/tmp/.json"
      invalid.controls.documentFile.onchange()
      assert(invalid.controls.export.enabled == false)
      assert(invalid.modified.documentDestination.visible == true)
      assert(#invalid.modified.documentDestination.text > 0)
      assert(invalid.controls.documentDestination.visible == true)
      invalid.data.documentFile = "/tmp/existing.textmode"
      invalid.controls.documentFile.onchange()
      assert(invalid.controls.export.enabled == false)
      assert(invalid.modified.documentDestination.visible == true)
      assert(#invalid.modified.documentDestination.text > 0)
      invalid.data.documentFile = "/tmp/poster.textmode"
      invalid.controls.documentFile.onchange()
      assert(invalid.controls.export.enabled == true)
      assert(invalid.modified.documentDestination.text == "")
      assert(invalid.modified.documentDestination.visible == false)
      assert(invalid.controls.documentDestination.visible == false)
      invalid.data.documentFile = "poster.textmode"
      invalid.controls.documentFile.onchange()
      assert(invalid.controls.export.enabled == false)
      assert(invalid.modified.documentDestination.visible == true)
      assert(#invalid.modified.documentDestination.text > 0)
      assert(invalid.controls.documentDestination.visible == true)
      invalid:close()
    end)
  end)

  test("export review writes reviewed bytes after overwrite checks and retries", function()
    local U = require("src.core.util")
    local exportedOptions, localTileMasks = {}, false
    local alerts, checkedFiles, written, guardedErrors = {}, {}, {}, {}
    local alertReturn, writeFailure = 1, nil
    local fileExists = {}
    Sandbox.withEnv({
      hostDefaults = true,
      modules = {
        ["src.document.portable_import"] = {},
        ["src.document.portable_export"] = {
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
        },
        ["src.document.model"] = {},
        ["src.document.profile"] = {},
      },
      reload = { "src.ui.portable" },
      app = {
        sprite = nil,
        frame = 1,
        fs = mergeFs({
          isDirectory = function()
            return false
          end,
          isFile = function(path)
            checkedFiles[#checkedFiles + 1] = path
            return fileExists[path] == true
          end,
        }),
        alert = function(spec)
          alerts[#alerts + 1] = spec
          return alertReturn
        end,
      },
    }, function()
      Sandbox.withPatch(U, "write", function(path, data)
        if writeFailure then
          error(writeFailure, 0)
        end
        written[#written + 1] = { path = path, data = data }
      end, function()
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
          dialog = DialogFake.makeClass(dialogs),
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
          local sprite = Host.fakeSprite({ frames = 1 })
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
        local cleanLabels = labelTexts(review)
        local cleanText = table.concat(cleanLabels, "\n")
        local saveButton = review.buttonsByText.Save
        assert(cleanText:find("poster.textmode", 1, true))
        assert(cleanText:find("2", 1, true))
        assert(not cleanText:find("Luminance", 1, true))
        assert(saveButton and saveButton.onclick)

        fileExists["/tmp/out/poster.textmode"] = true
        alertReturn = 2
        saveButton.onclick()
        assert(#written == 0 and not review.closed)
        assert(table.concat(alerts[1].text, "\n"):find("/tmp/out/poster.textmode", 1, true))
        alertReturn = 1
        saveButton.onclick()
        assert(#written == 1 and written[1].path == "/tmp/out/poster.textmode")
        assert(written[1].data == '{"format":"textmode.document"}')
        assert(review.closed and sprite.events.count() == 0)
        for _, checked in ipairs(checkedFiles) do
          assert(checked ~= "/tmp/out/poster.json", "existence must use the normalized path")
        end

        -- A local-mask warning renders only when usesLocalTileMasks is set.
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
        local maskLabels = labelTexts(maskReview)
        local maskText = table.concat(maskLabels, " ")
        assert(#maskLabels > #cleanLabels and maskText:find("Luminance", 1, true), maskText)
        maskReview:close()
        localTileMasks = false

        -- Formatted direct calls, I/O failure retry, and overwrite confirmation on retry.
        local formattedSprite = newSprite()
        local beforeFormatted = #dialogs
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
        local formattedReview = dialogs[beforeFormatted + 1]
        local formattedSave = formattedReview.buttonsByText.Save
        fileExists = {}
        writeFailure = "disk full"
        formattedSave.onclick()
        assert(#written == 0 and not formattedReview.closed and #alerts == 1)
        -- A retry checks the path again and confirms an existing final file.
        fileExists["/tmp/out/poster.textmode.json"] = true
        writeFailure = nil
        alertReturn = 2
        formattedSave.onclick()
        assert(#written == 0 and not formattedReview.closed and #alerts == 2)
        assert(table.concat(alerts[2].text, "\n"):find("/tmp/out/poster.textmode.json", 1, true))
        alertReturn = 1
        formattedSave.onclick()
        assert(#written == 1 and written[1].path == "/tmp/out/poster.textmode.json")
        assert(formattedReview.closed)

        -- Closing a review cancels without writing and releases the subscription.
        local cancelSprite = newSprite()
        local beforeCancel = #dialogs
        written = {}
        workflow:exportDocument(
          cancelSprite,
          {},
          1,
          { target = "all", frames = "all" },
          "/tmp/out/cancel.json"
        )
        local cancelReview = dialogs[beforeCancel + 1]
        assert(exportedOptions[4].format == "textmode" and exportedOptions[4].pretty == false)
        assert(cancelSprite.events.count() == 1)
        cancelReview:close()
        assert(#written == 0 and cancelSprite.events.count() == 0)

        -- Source changes block Save until the export is reopened.
        local changedSprite = newSprite()
        local beforeChanged = #dialogs
        written, guardedErrors = {}, {}
        workflow:exportDocument(
          changedSprite,
          {},
          1,
          { target = "all", frames = "all" },
          "/tmp/out/changed.textmode.json"
        )
        local changedReview = dialogs[beforeChanged + 1]
        changedSprite.events:emit("change", {})
        changedReview.buttonsByText.Save.onclick()
        assert(#written == 0 and not changedReview.closed)
        assert(guardedErrors[1]:find("export source changed", 1, true))
        changedReview:close()
        assert(changedSprite.events.count() == 0)
      end)
    end)
  end)
end
