local Builders = require("tests.pure.helpers.builders")
local DialogFake = require("tests.pure.helpers.dialog_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

local function newStubControls(custom)
  if custom then
    return custom
  end
  return {
    setNumericEnabled = require("src.ui.controls").new().setNumericEnabled,
    addFontSizeInput = function(_, d)
      return d
    end,
    addNumericInput = function(_, d)
      return d
    end,
  }
end

local function newNoopTasks(autoComplete)
  return {
    isActive = function()
      return false
    end,
    start = function(_, _, opts)
      if autoComplete and opts and opts.complete then
        opts.complete()
      end
    end,
  }
end

local function assertLastReplace(call, kind, frames)
  assert(
    call and call.kind == kind,
    string.format("expected replace kind %s, got %s", kind, call and tostring(call.kind) or "nil")
  )
  if frames then
    assert(call.frames and #call.frames == #frames, "unexpected replace frame count")
    for i, frame in ipairs(frames) do
      assert(call.frames[i] == frame, "unexpected replace frame at index " .. i)
    end
  end
end

local function hasLabelMatching(labels, predicate)
  for _, spec in ipairs(labels) do
    if type(spec.text) == "string" and predicate(spec.text) then
      return true
    end
  end
  return false
end

local function assertNoUnicodeEllipsis(labels)
  assert(not hasLabelMatching(labels, function(text)
    return text:find("\226\128\166", 1, true) ~= nil
  end), "scope label must use ASCII three dots instead of Unicode ellipsis")
end

return function(test)
  local withFixture = Builders.withDrawingFixture

  test("font sizing defaults to fit and preserves the custom value", function()
    withFixture(function(ctx)
      ctx.workflow:importFont(false)
      local d = ctx.libraryDialog
      d.data.size = "13"
      d.data.fontSizing = "Custom"
      d.controls.fontSizing.onchange()
      assert(d.modified.size.enabled and d.data.size == "13")
      d.data.fontSizing = "Fit to cells"
      d.controls.fontSizing.onchange()
      assert(not d.modified.size.enabled and d.data.size == "13")
      ctx.libraryDialog:click("replaceLayerFont")
      assert(ctx.lastOptions.fit and ctx.lastOptions.pixelSize == 8)
      assert(ctx.lastOptions.cellWidth == 8 and ctx.lastOptions.cellHeight == 8)
      ctx.lastDialog:close()
    end)
  end)

  test("multi-frame font workflow derives replacement scope from timeline selection", function()
    withFixture(function(ctx)
      local layer, sprite, model = ctx.layer, ctx.sprite, ctx.model
      layer.name = "base"
      layer.cel = function()
        return nil
      end
      sprite.frames = {
        { frameNumber = 1 },
        { frameNumber = 2 },
        { frameNumber = 3 },
      }
      app.frame = sprite.frames[1]
      app.range = {
        type = RangeType.CELS,
        cels = {
          { layer = layer, frame = sprite.frames[1] },
          { layer = layer, frame = sprite.frames[2] },
        },
      }
      model.celProfileId = function(_, _, frame)
        local number = type(frame) == "number" and frame or frame.frameNumber
        return number == 1 and "cel-profile" or "old", number == 1
      end

      -- Multi-cel selection in Timeline replaces those cels.
      ctx.workflow:importFont(false)
      local firstDialog = ctx.libraryDialog
      local multiText = firstDialog.controls.replaceLayerFont.text
      ctx.lastReplaceCall = nil
      firstDialog.controls.replaceLayerFont.onclick()
      ctx.lastDialog:click("Use font")
      assertLastReplace(ctx.lastReplaceCall, "cels", { 1, 2 })

      -- Single active cel updates the action text and replaces only that frame.
      app.frame = sprite.frames[3]
      app.range = { type = RangeType.EMPTY }
      ctx.workflow:importFont(false)
      local celDialog = ctx.libraryDialog
      assert(celDialog ~= firstDialog)
      assert(celDialog.controls.replaceLayerFont.text ~= multiText)
      ctx.lastReplaceCall = nil
      celDialog.controls.replaceLayerFont.onclick()
      ctx.lastDialog:click("Use font")
      assertLastReplace(ctx.lastReplaceCall, "cels", { 3 })

      -- Long layer names truncate with ASCII "..." and trim trailing spaces before "...".
      layer.name = "foreground overlay title layer"
      ctx.workflow:importFont(false)
      ctx.libraryDialog.controls.replaceLayerFont.onclick()
      assertNoUnicodeEllipsis(ctx.lastDialog.labels)
      assert(
        hasLabelMatching(ctx.lastDialog.labels, function(text)
          return text:find("...", 1, true) ~= nil
        end),
        "expected truncated layer name with ASCII '...' in scope label"
      )
      ctx.lastDialog:close()
      ctx.libraryDialog:close()

      layer.name = "foreground layer  extra"
      ctx.workflow:importFont(false)
      ctx.libraryDialog.controls.replaceLayerFont.onclick()
      assertNoUnicodeEllipsis(ctx.lastDialog.labels)
      assert(
        hasLabelMatching(ctx.lastDialog.labels, function(text)
          return text:find("foreground layer...", 1, true) ~= nil
        end),
        "expected trailing spaces before '...' to be trimmed"
      )
      ctx.lastDialog:close()
      ctx.libraryDialog:close()

      layer.name = "base"

      -- Selecting the layer in Timeline replaces the entire layer.
      app.range = { type = RangeType.LAYERS, layers = { layer } }
      ctx.workflow:importFont(false)
      ctx.lastReplaceCall = nil
      ctx.libraryDialog.controls.replaceLayerFont.onclick()
      ctx.lastDialog:click("Use font")
      assertLastReplace(ctx.lastReplaceCall, "layer")

      -- Frame subset refreshes in place; selecting all frames targets the entire layer.
      app.range = { type = RangeType.FRAMES, frames = { sprite.frames[1], sprite.frames[3] } }
      ctx.workflow:importFont(false)
      local subsetDialog = ctx.libraryDialog
      app.frame = sprite.frames[2]
      ctx.workflow:importFont(false)
      assert(
        not subsetDialog.closed and ctx.libraryDialog == subsetDialog,
        "opening the manager on another frame must refresh in place without recreating the dialog"
      )
      ctx.libraryDialog:close()

      app.range = {
        type = RangeType.FRAMES,
        frames = { sprite.frames[1], sprite.frames[2], sprite.frames[3] },
      }
      ctx.workflow:importFont(false)
      ctx.lastReplaceCall = nil
      ctx.libraryDialog.controls.replaceLayerFont.onclick()
      ctx.lastDialog:click("Use font")
      assertLastReplace(ctx.lastReplaceCall, "layer")
      ctx.libraryDialog:close()
    end)
  end)

  test("font replacement rejects a stale preview", function()
    withFixture(function(ctx)
      ctx.workflow:importFont(false)
      ctx.libraryDialog:click("replaceLayerFont")
      ctx.layerSignature = "changed"
      local ok, err = pcall(ctx.lastDialog.click, ctx.lastDialog, "Use font")
      assert(not ok and tostring(err):find("target changed", 1, true))
    end)
  end)

  test("font workflow rejects a grid changed since the dialog opened", function()
    withFixture(function(ctx)
      ctx.workflow:importFont(false)
      ctx.setGridWidth(9)
      local ok, err = pcall(ctx.libraryDialog.click, ctx.libraryDialog, "addLayer")
      assert(not ok and tostring(err):find("grid changed", 1, true))
    end)
  end)

  test("custom font sizing and selected font are used for a new layer", function()
    withFixture(function(ctx)
      ctx.workflow:importFont(false)
      local d = ctx.libraryDialog
      d.data.bundledFont = "Other font"
      d.data.fontSizing, d.data.size = "Custom", 13
      d:click("addLayer")
      assert(
        ctx.lastFont.id == "rook" and ctx.lastOptions.pixelSize == 13 and not ctx.lastOptions.fit
      )
      ctx.libraryDialog:close()
      ctx.workflow:importFont(false)
      ctx.libraryDialog:click("addLayer")
      assert(ctx.lastOptions.fit and ctx.lastOptions.pixelSize == 8)
    end)
  end)

  test(
    "Fonts & Tilesets reacts live to workspace, timeline, and eligibility changes and cleans up on close",
    function()
      withFixture(function(ctx)
        local model = ctx.model
        local appBus = Host.events()
        app.events = appBus
        local TimerCtor, timers = Host.fakeTimerFactory()

        Sandbox.withPatch(_G, "Timer", TimerCtor, function()
          local spriteA = Host.fakeSprite({ width = 8, height = 8, frames = 1 })
          spriteA.eligible, spriteA.managed = true, true
          spriteA.grid = { cellWidth = 8, cellHeight = 8, originX = 0, originY = 0 }
          local textLayerA = {
            name = "base",
            sprite = spriteA,
            meta = { fontProfileId = "old" },
            isText = true,
            cels = {},
            cel = function()
              return nil
            end,
          }
          local pixelLayerA = {
            name = "paint",
            sprite = spriteA,
            meta = {},
            isText = false,
            cels = {},
          }
          local spriteB = Host.fakeSprite({ width = 8, height = 16, frames = 2 })
          spriteB.eligible, spriteB.managed = true, true
          spriteB.grid = { cellWidth = 8, cellHeight = 16, originX = 0, originY = 0 }
          local textLayerB = {
            name = "tall",
            sprite = spriteB,
            meta = { fontProfileId = "old" },
            isText = true,
            cels = {},
          }
          local indexedSprite = Host.fakeSprite({ width = 8, height = 8, frames = 1 })
          indexedSprite.eligible, indexedSprite.managed = false, false

          model.eligible = function(s)
            return s ~= nil and s.isValid and s.eligible == true
          end
          model.managed = function(s)
            return s ~= nil and s.managed == true
          end
          model.geometry = function(s)
            return s.grid
          end
          model.textLayer = function(s, l)
            return s ~= nil and l ~= nil and l.sprite == s and l.isText == true
          end
          model.layers = function(s)
            if s == spriteA then
              return { textLayerA, pixelLayerA }
            elseif s == spriteB then
              return { textLayerB }
            end
            return {}
          end

          local closeCallbacks = {}
          local dialogCount = 0
          local reactiveDialog
          local reactiveWorkflow = require("src.ui.font_workflow").new({
            library = ctx.library,
            drawing = ctx.drawing,
            dialog = function(title, opts)
              dialogCount = dialogCount + 1
              local d = ctx.dialog(title, opts)
              if title == "Fonts & Tilesets" then
                reactiveDialog = d
              end
              return d
            end,
            guard = function(callback)
              return callback
            end,
            controls = newStubControls(),
            tasks = newNoopTasks(true),
            invalidate = function() end,
            isDialogOpen = function(d)
              return not d.closed
            end,
            onDialogClose = function(d, callback)
              closeCallbacks[d] = callback
            end,
          })

          -- 1. Open with no sprite: action buttons disabled, cell dimensions shown.
          app.sprite, app.layer, app.frame, app.range = nil, nil, nil, nil
          reactiveWorkflow:importFont()
          local d = reactiveDialog
          assert(d.modified.addLayer.enabled == false)
          assert(d.modified.replaceLayerFont.enabled == false)
          assert(d.modified.fontSizing.visible == false)
          assert(d.modified.cellSizing.visible == true)
          assert(appBus:count("sitechange") == 1)
          assert(#timers == 1 and timers[1].isRunning)

          -- 2. Open a single-frame managed Textmode sprite while panel stays open.
          app.sprite, app.layer, app.frame = spriteA, textLayerA, spriteA.frames[1]
          app.range = { type = RangeType.EMPTY }
          appBus:emit("sitechange")
          assert(d.modified.addLayer.enabled == true)
          assert(d.modified.replaceLayerFont.enabled == true)
          assert(d.modified.fontSizing.visible == true)
          assert(d.modified.cellSizing.visible == false)
          assert(spriteA.events:count("change") == 1)

          -- 3. Add a second frame while panel stays open; replacement targets only frame 2.
          spriteA.frames[2] = { frameNumber = 2 }
          app.frame = spriteA.frames[2]
          spriteA.events:emit("change")
          ctx.lastReplaceCall = nil
          d.controls.replaceLayerFont.onclick()
          ctx.lastDialog:click("Use font")
          assertLastReplace(ctx.lastReplaceCall, "cels", { 2 })
          if closeCallbacks[d] then
            closeCallbacks[d]()
          end
          assert(appBus:count("sitechange") == 0)
          assert(spriteA.events:count("change") == 0)
          assert(not timers[1].isRunning)

          spriteA.frames[3] = { frameNumber = 3 }
          reactiveWorkflow:importFont()
          d = reactiveDialog
          local activeTimer = timers[#timers]
          assert(activeTimer.isRunning)

          -- 4. Timeline range drag (no sitechange/change event) updates via timer poll.
          local singleText = d.modified.replaceLayerFont.text
          app.range = {
            type = RangeType.CELS,
            cels = {
              { layer = textLayerA, frame = spriteA.frames[1] },
              { layer = textLayerA, frame = spriteA.frames[2] },
            },
          }
          activeTimer:tick()
          local multiText = d.modified.replaceLayerFont.text
          assert(multiText ~= singleText)

          app.range = { type = RangeType.LAYERS, layers = { textLayerA } }
          activeTimer:tick()
          local layerText = d.modified.replaceLayerFont.text
          assert(layerText ~= multiText and layerText ~= singleText)

          -- 5. Click-time sync catches a Timeline change before the next timer tick.
          app.range = { type = RangeType.EMPTY }
          app.frame = spriteA.frames[1]
          ctx.lastReplaceCall = nil
          d.controls.replaceLayerFont.onclick()
          ctx.lastDialog:click("Use font")
          assertLastReplace(ctx.lastReplaceCall, "cels", { 1 })
          if closeCallbacks[d] then
            closeCallbacks[d]()
          end

          -- Reopen for layer, sprite, eligibility, and cleanup checks.
          reactiveWorkflow:importFont()
          d = reactiveDialog
          activeTimer = timers[#timers]
          assert(activeTimer.isRunning)

          -- 6. Layer switch to non-text layer disables replace while keeping addLayer enabled.
          app.layer = pixelLayerA
          appBus:emit("sitechange")
          assert(d.modified.addLayer.enabled == true)
          assert(d.modified.replaceLayerFont.enabled == false)

          -- 7. Sprite switch rebinds sprite.events cleanly from spriteA to spriteB.
          app.sprite, app.layer, app.frame = spriteB, textLayerB, spriteB.frames[1]
          appBus:emit("sitechange")
          assert(spriteA.events:count("change") == 0)
          assert(spriteB.events:count("change") == 1)
          assert(d.modified.addLayer.enabled == true)
          assert(d.modified.replaceLayerFont.enabled == true)

          -- 8. Ineligible sprite disables actions without throwing.
          app.sprite, app.layer, app.frame = indexedSprite, nil, indexedSprite.frames[1]
          appBus:emit("sitechange")
          assert(d.modified.addLayer.enabled == false)
          assert(d.modified.replaceLayerFont.enabled == false)
          assert(d.modified.fontSizing.visible == false)
          assert(d.modified.cellSizing.visible == true)

          -- 9. Close dialog and verify all listeners and timer are cleaned up.
          d:close()
          if closeCallbacks[d] then
            closeCallbacks[d]()
          end
          assert(appBus:count("sitechange") == 0, "sitechange listener leaked on close")
          assert(spriteB.events:count("change") == 0, "sprite change listener leaked on close")
          assert(
            indexedSprite.events:count("change") == 0,
            "indexed sprite listener leaked on close"
          )
          assert(not activeTimer.isRunning, "poll timer leaked on close")

          -- 10. Ineligible sprite keeps manager disabled, while addLayer checks eligibility and opens no dialog.
          reactiveWorkflow:importFont()
          d = reactiveDialog
          assert(d.modified.addLayer.enabled == false)
          assert(d.modified.replaceLayerFont.enabled == false)
          d:close()
          if closeCallbacks[d] then
            closeCallbacks[d]()
          end
          local checkedSprite
          local dialogsBefore = dialogCount
          Sandbox.withPatch(model, "requireEligible", function(s)
            checkedSprite = s
            error("ineligible")
          end, function()
            local addOk = pcall(reactiveWorkflow.addLayer, reactiveWorkflow)
            assert(not addOk)
          end)
          assert(checkedSprite == indexedSprite)
          assert(dialogCount == dialogsBefore)
        end)
      end)
    end
  )

  test(
    "font workflow studio browser switches context controls for tilesets and passes colorMode",
    function()
      local sprite = Host.fakeSprite({ width = 64, height = 64 })
      local layer = { isTilemap = true }

      Sandbox.withEnv({
        hostDefaults = true,
        app = { sprite = sprite, layer = layer },
        modules = {
          ["src.document.model"] = {
            requireEligible = function() end,
            managed = function()
              return true
            end,
            geometry = function()
              return { cellWidth = 8, cellHeight = 8, originX = 0, originY = 0 }
            end,
            textLayer = function()
              return true
            end,
            meta = function()
              return { fontProfileId = "p1" }
            end,
            celProfileId = function()
              return "p1", false
            end,
            layers = function()
              return { layer }
            end,
            coverage = function()
              return { columns = 8, rows = 8, partial = false }
            end,
          },
          ["src.document.profile"] = {
            index = function()
              return { profile = { pixelSize = 8 } }
            end,
            defaultStamps = function()
              return "A", "B"
            end,
          },
          ["src.ui.font_workflow"] = Sandbox.NIL,
        },
      }, function()
        local lastDialog, lastFont, lastOptions
        local job = Builders.fontJob({
          glyphs = { { glyphKey = "A" } },
          masks = {},
          profile = {
            name = "UrsaFont",
            kind = "tileset",
            colorMode = "native",
            cellWidth = 8,
            cellHeight = 8,
            naturalWidth = 8,
            naturalHeight = 8,
            baseline = 8,
            clippedGlyphs = 0,
          },
        })
        local library = {
          author = function(_, e)
            return e.author or "Unknown"
          end,
          catalog = function()
            return {
              {
                id = "atascii",
                kind = "bundled",
                assetKind = "sfnt",
                name = "ATASCII",
                label = "ATASCII",
                author = "Damian Vila",
              },
              {
                id = "ursafont-tileset",
                kind = "bundled",
                assetKind = "tileset",
                name = "UrsaFont",
                label = "UrsaFont (Tileset)",
                tileWidth = 8,
                tileHeight = 8,
                tileCount = 256,
                defaultColorMode = "remap",
                author = "UrsaFrank",
              },
            }
          end,
          job = function(_, selected, options)
            lastFont, lastOptions = selected, options
            return job
          end,
        }
        local workflow = require("src.ui.font_workflow").new({
          library = library,
          drawing = {},
          dialog = function(title, opts)
            lastDialog = DialogFake.new(title, opts)
            return lastDialog
          end,
          guard = function(fn)
            return fn
          end,
          controls = newStubControls(),
          tasks = newNoopTasks(true),
          invalidate = function() end,
          isDialogOpen = function()
            return true
          end,
        })

        workflow:importFont(false)
        local d = lastDialog
        -- Initially ATASCII (sfnt) is selected -> font controls visible, tileset controls hidden.
        assert(d.modified.fontSizing.visible == true)
        assert(d.modified.size.visible == true)
        assert(d.modified.tilesetColorMode.visible == false)

        -- Selecting another font must not emit visibility changes or reset user-resized bounds.
        local customBounds = { x = 40, y = 50, width = 360, height = 260 }
        d.bounds = customBounds
        d.sizeHint = { width = 340, height = 240 }
        local modifyCalls = 0
        local origModify = d.modify
        function d:modify(arg)
          if type(arg) == "table" and arg.visible ~= nil then
            modifyCalls = modifyCalls + 1
          end
          return origModify(self, arg)
        end
        d.data.search = "atascii"
        d.controls.search.onchange()
        assert(modifyCalls == 0, "redundant visible modify would reset Aseprite dialog size")
        assert(d.bounds.width == 360 and d.bounds.height == 260)

        -- Switching to Tilesets toggles context controls while preserving bounds.
        d.data.search = ""
        d.controls.search.onchange()
        d.data.filter = "Tilesets"
        d.controls.filter.onchange()
        assert(d.modified.fontSizing.visible == false)
        assert(d.modified.size.visible == false)
        assert(d.modified.tilesetColorMode.visible == true)
        assert(
          d.bounds.x == 40 and d.bounds.y == 50 and d.bounds.width == 360 and d.bounds.height == 260
        )

        -- Switch tileset color mode via combobox option index and add layer by button ID.
        d.data.tilesetColorMode = d.controls.tilesetColorMode.options[2]
        d.controls.tilesetColorMode.onchange()
        d:click("addLayer")
        assert(lastFont.id == "ursafont-tileset")
        assert(lastOptions.colorMode == "native")
        assert(lastOptions.fit == nil)

        -- Unmanaged / no-sprite layout updates in place.
        app.sprite, app.layer = nil, nil
        workflow:importFont(false)
        assert(d.modified.fontSizing.visible == false)
        assert(d.modified.cellSizing.visible == true)
        app.sprite, app.layer = sprite, layer
      end)
    end
  )

  test("import font dialog saves to the library without layer actions", function()
    local alerts = {}
    local previews = {}
    local tileOpen
    Sandbox.withEnv({
      hostDefaults = true,
      app = {
        alert = function(spec)
          alerts[#alerts + 1] = spec
        end,
      },
      modules = {
        ["src.ui.tileset_slicer"] = {
          open = function(deps, options)
            tileOpen = { deps = deps, options = options }
          end,
        },
        ["src.fonts.loader"] = {
          inspect = function(path)
            return {
              path = path,
              bytes = "fontbytes",
              name = "Uploaded",
              extractedName = "Uploaded",
            }
          end,
        },
        ["src.document.model"] = {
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
        },
        ["src.document.profile"] = {
          index = function()
            return { profile = { pixelSize = 8 } }
          end,
          defaultStamps = function()
            return "A", "B"
          end,
        },
        ["src.ui.font_import_preview"] = {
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
        },
        ["src.ui.font_browser"] = {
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
            function browser:setGeometry(g)
              self.geometry = g
            end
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
        },
        ["src.ui.font_workflow"] = Sandbox.NIL,
      },
    }, function()
      local dialogs = {}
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
      local controls = newStubControls({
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
      })
      local focused = {}
      local workflow = require("src.ui.font_workflow").new({
        library = library,
        drawing = {},
        dialog = DialogFake.makeClass(dialogs),
        focusDialog = function(key)
          focused[#focused + 1] = key
          return false
        end,
        guard = function(fn)
          return fn
        end,
        controls = controls,
        tasks = newNoopTasks(false),
        invalidate = function() end,
        isDialogOpen = function(d)
          return not d.closed
        end,
        onDialogClose = function(d, callback)
          d.onclose = callback
        end,
      })

      workflow:importFont(false)
      local manager = dialogs[1]
      assert(manager.shown and manager.controls.libraryError.visible == false)

      manager.buttonsById.uploadTileset.onclick()
      assert(tileOpen and tileOpen.options.singleton == "importTileset")
      assert(tileOpen.deps.library == library and tileOpen.deps.onLibraryChanged)

      manager.buttonsById.uploadFont.onclick()
      local imp = dialogs[#dialogs]
      assert(imp.shown and not imp.closed)
      local impButtons = imp:actionButtonIds()
      assert(
        #impButtons == 2 and imp.buttonsById.saveFontToLibrary and imp.buttonsById.cancelUpload
      )
      assert(imp.buttonsById.saveFontToLibrary.enabled == true)
      assert(imp.controls.size)
      assert(not imp.controls.cellSizing and not imp.controls.cellWidth)
      assert(not imp.controls.cellHeight)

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
      assert(#alerts == 1 and duplicate.closed)

      library.error = "Saved Library unavailable"
      manager.buttonsById.uploadFont.onclick()
      assert(dialogs[#dialogs].buttonsById.saveFontToLibrary.enabled == false)

      library.error = nil
      app.sprite, app.layer = { isValid = true }, {}
      local dialogCount = #dialogs
      local focusCount = #focused
      workflow:importFont()
      assert(#dialogs == dialogCount, "open library dialog must sync in place instead of reopening")
      assert(#focused == focusCount + 1 and focused[#focused] == "fonts")
      assert(not manager.closed and manager.buttonsById.addLayer.enabled == true)
      focusCount = #focused
      workflow:addLayer()
      assert(#dialogs == dialogCount, "same library context must reuse one dialog")
      assert(#focused == focusCount + 1 and focused[#focused] == "fonts")
      assert(manager.options.singleton == "fonts")
      for _, id in ipairs({ "uploadFont", "uploadTileset", "manageUserFonts", "replaceLayerFont" }) do
        assert(manager.buttonsById[id])
      end
      app.layer = {}
      focusCount = #focused
      workflow:addLayer()
      assert(
        #dialogs == dialogCount and not manager.closed,
        "layer switch must refresh the existing library dialog in place"
      )
      assert(#focused == focusCount + 1 and focused[#focused] == "fonts")

      app.sprite, app.layer = nil, nil
      dialogCount = #dialogs
      assert(not pcall(workflow.addLayer, workflow))
      assert(#dialogs == dialogCount)
    end)
  end)
end
