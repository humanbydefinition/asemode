local DialogFake = require("tests.pure.helpers.dialog_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

local function makeCell(col, row, glyphKey, fg, bg, flags)
  return {
    col = col,
    row = row,
    glyphKey = glyphKey or "A",
    foregroundRGBA = fg or "#111111ff",
    backgroundRGBA = bg or "#222222ff",
    flags = flags or 0,
  }
end

local function makeSelection(cells, cols)
  local count = #cells
  return {
    count = count,
    minCol = 0,
    minRow = 0,
    columns = count > 0 and (cols or count) or 0,
    rows = count > 0 and 1 or 0,
    cells = cells,
  }
end

local function withReplaceDialog(opts, fn)
  local options = opts or {}
  local appOverrides = {
    frame = 1,
    refresh = options.refresh or function() end,
  }
  for k, v in pairs(options.app or {}) do
    appOverrides[k] = v
  end
  local glyphs = options.glyphs or { ["A"] = { meta = {}, tile = { image = {} } } }
  local maskMeta = {
    __eq = function(a, b)
      return a.shape == b.shape
    end,
  }
  local globals = options.globals
  if options.withSelectionCtor then
    globals = globals or {}
    globals.Selection = function()
      return setmetatable({
        add = function(self, other)
          self.shape = other.shape
        end,
      }, maskMeta)
    end
  end
  local modules = {
    ["src.document.model"] = {
      meta = function(v)
        return v.meta
      end,
      celProfileId = function(_, l)
        return l.meta.fontProfileId, false
      end,
    },
    ["src.document.profile"] = {
      index = function()
        return {
          profile = { cellWidth = 8, cellHeight = 8 },
          glyphs = glyphs,
        }
      end,
      colorize = function()
        return {}
      end,
    },
    ["src.document.edit"] = {
      selectedCells = options.selectedCells,
      recolor = options.recolor or function() end,
    },
    ["src.ui.document_workflow"] = Sandbox.NIL,
  }
  for k, v in pairs(options.modules or {}) do
    modules[k] = v
  end
  return Sandbox.withEnv({
    hostDefaults = true,
    app = appOverrides,
    globals = globals,
    modules = modules,
  }, function()
    if appOverrides.isUIAvailable == nil then
      app.isUIAvailable = nil
    end
    local TimerCtor, timers = Host.fakeTimerFactory()
    local dialogs = {}
    local sprite = options.sprite
      or {
        width = 16,
        height = 8,
        isValid = true,
        selection = setmetatable(
          { bounds = { x = 0, y = 0, width = 16, height = 8 }, shape = 1, isEmpty = false },
          maskMeta
        ),
      }
    local layer = options.layer or { meta = { fontProfileId = "p1" } }
    local getStamp = options.getStamp
      or function()
        return { fg = "#ffffffff", bg = "#000000ff", glyph = "A", flags = 0 }
      end
    local workflow = require("src.ui.document_workflow").new({
      drawing = {
        target = function()
          return sprite, layer
        end,
        snapshot = getStamp,
        withSuppression = options.withSuppression,
        recordDrawnTiles = options.recordDrawnTiles,
      },
      dialog = DialogFake.makeClass(dialogs),
      timer = options.useTimer and TimerCtor or nil,
      guard = function(callback)
        return callback
      end,
    })
    workflow:replaceSelection()
    return fn({
      workflow = workflow,
      dialog = dialogs[1],
      timer = timers[1],
      sprite = sprite,
      layer = layer,
      maskMeta = maskMeta,
    })
  end)
end

local function assertInfoCount(modified, expected)
  local text = modified.glyphPreviewInfo and modified.glyphPreviewInfo.text
  assert(
    type(text) == "string" and text:find(tostring(expected), 1, true) ~= nil,
    "expected preview info text to reflect cell count " .. tostring(expected)
  )
end

return function(test)
  test("replace selection dialog merges tabs and applies 1, 2, or 3 settings", function()
    local refreshCalls = 0
    local recolorCalls, recordedTiles = {}, {}
    local writtenTiles, editFailure
    local primaryStamp = { fg = "#ff0080ff", bg = "#001020ff", glyph = "Z", flags = 0x20000000 }
    local selection = makeSelection({
      makeCell(0, 0, "A", "#111111ff", "#222222ff"),
      makeCell(1, 0, "A", "#333333ff", "#444444ff"),
    })
    local expectedLayer
    withReplaceDialog({
      refresh = function()
        refreshCalls = refreshCalls + 1
      end,
      glyphs = {
        ["A"] = { meta = {}, tile = { image = {} } },
        ["Z"] = { meta = {}, tile = { image = {} } },
      },
      getStamp = function()
        return primaryStamp
      end,
      selectedCells = function()
        return selection
      end,
      recolor = function(_, _, _, fg, bg, glyph, flags)
        assert(not editFailure, "Edit failed")
        recolorCalls[#recolorCalls + 1] = { fg = fg, bg = bg, glyph = glyph, flags = flags }
        return writtenTiles and #writtenTiles or 0, writtenTiles
      end,
      withSuppression = function(_, fn)
        return fn()
      end,
      recordDrawnTiles = function(_, target, tiles)
        assert(target == expectedLayer)
        recordedTiles[#recordedTiles + 1] = tiles
      end,
    }, function(ctx)
      expectedLayer = ctx.layer
      local d = ctx.dialog
      local controls, modified = d.controls, d.modified
      assert(modified.applyReplace and modified.applyReplace.enabled == true)

      -- The dialog forwards the edit's exact tile batch, which can differ from the preview.
      local previousRefreshCalls = refreshCalls
      writtenTiles = { 12 }
      controls.applyReplace.onclick()
      assert(refreshCalls == previousRefreshCalls + 1, "Apply must refresh the canvas")
      assert(#recolorCalls == 1 and #recordedTiles == 1 and recordedTiles[1] == writtenTiles)
      assert(
        recolorCalls[1].fg == "#ff0080ff"
          and recolorCalls[1].bg == "#001020ff"
          and recolorCalls[1].glyph == "Z"
          and recolorCalls[1].flags == 0x20000000
      )

      writtenTiles = { 13, 14 }
      d.data.changeBg = false
      controls.changeBg.onclick()
      assert(modified.fg == nil and modified.bg == nil)
      controls.applyReplace.onclick()
      assert(#recolorCalls == 2 and #recordedTiles == 2 and recordedTiles[2] == writtenTiles)
      assert(
        recolorCalls[2].fg == "#ff0080ff"
          and recolorCalls[2].bg == nil
          and recolorCalls[2].glyph == "Z"
      )

      writtenTiles = {}
      d.data.changeFg = false
      controls.applyReplace.onclick()
      assert(
        #recolorCalls == 3 and #recordedTiles == 2,
        "An unchanged selection must stay out of history"
      )
      editFailure = true
      assert(not pcall(controls.applyReplace.onclick))
      assert(#recordedTiles == 2, "A failed edit must stay out of history")
      editFailure = nil

      writtenTiles = nil
      d.data.changeBg = true
      d.data.changeGlyph = false
      controls.changeGlyph.onclick()
      controls.applyReplace.onclick()
      assert(#recordedTiles == 2 and #recolorCalls == 4)
      assert(
        recolorCalls[4].fg == nil
          and recolorCalls[4].bg == "#001020ff"
          and recolorCalls[4].glyph == nil
          and recolorCalls[4].flags == nil
      )

      -- Attempting to uncheck the last enabled checkbox keeps it checked.
      d.data.changeFg = false
      d.data.changeBg = false
      d.data.changeGlyph = false
      controls.changeBg.onclick()
      assert(d.data.changeBg == true)
      assert(modified.changeBg and modified.changeBg.selected == true)
      assert(modified.applyReplace and modified.applyReplace.enabled == true)

      -- A changed primary stamp is used when applying again.
      d.data.changeFg = true
      d.data.changeBg = false
      d.data.changeGlyph = true
      primaryStamp = { fg = "#123456ff", bg = "#abcdef12", glyph = "A", flags = 0 }
      controls.changeGlyph.onclick()
      assert(modified.applyReplace and modified.applyReplace.enabled == true)
      controls.applyReplace.onclick()
      assert(#recolorCalls == 5)
      assert(
        recolorCalls[5].fg == "#123456ff"
          and recolorCalls[5].bg == nil
          and recolorCalls[5].glyph == "A"
          and recolorCalls[5].flags == 0
      )
      primaryStamp = { fg = "#123456ff", bg = "#abcdef12", glyph = "", primaryEmpty = true }
      controls.changeGlyph.onclick()
      assert(modified.applyReplace.enabled == false)
      assert(not d.closed, "Replace selection dialog should stay open after applying")
    end)
  end)

  test(
    "replace selection tracks empty, workflow tick, timer, stamp, and marquee updates",
    function()
      local selection = makeSelection({})
      local primaryStamp = { fg = "#ffffffff", bg = "#000000ff", glyph = "A", flags = 0 }
      local scans = 0

      local live = setmetatable(
        { bounds = { x = 0, y = 0, width = 16, height = 8 }, shape = 1, isEmpty = true },
        {
          __eq = function(a, b)
            return a.shape == b.shape
          end,
        }
      )
      local sprite = { width = 16, height = 8, isValid = true, selection = live }
      local layer = { meta = { fontProfileId = "p1" } }

      withReplaceDialog({
        app = { sprite = sprite, layer = layer, isUIAvailable = true },
        sprite = sprite,
        layer = layer,
        useTimer = true,
        withSelectionCtor = true,
        getStamp = function()
          return primaryStamp
        end,
        selectedCells = function()
          scans = scans + 1
          return selection
        end,
      }, function(ctx)
        local modified = ctx.dialog.modified
        local timer = ctx.timer
        assert(timer and type(timer.ontick) == "function", "Timer should be initialized")
        assert(scans == 0)
        assert(not modified.applyReplace or modified.applyReplace.enabled == false)

        -- Marquee selection wakes scanner, but zero occupied cells keeps Apply disabled.
        live.isEmpty = false
        timer:tick()
        assert(scans == 1)
        assert(modified.applyReplace.enabled == false)

        -- workflow.tick reflects a populated selection, and clearing disables Apply.
        selection = makeSelection({ makeCell(0, 0) })
        live.shape = live.shape + 1
        ctx.workflow.tick()
        assert(modified.applyReplace.enabled == true)
        assertInfoCount(modified, 1)

        selection = makeSelection({})
        live.shape = live.shape + 1
        ctx.workflow.tick()
        assert(modified.applyReplace.enabled == false)

        -- Timer updates preview when cells populate and when the primary stamp changes.
        selection = makeSelection({ makeCell(0, 0), makeCell(1, 0, "B") })
        live.shape = live.shape + 1
        timer:tick()
        assert(modified.applyReplace.enabled == true)
        assertInfoCount(modified, 2)

        modified.glyphPreviewInfo = nil
        primaryStamp = { fg = "#123456ff", bg = "#000000ff", glyph = "A", flags = 0 }
        timer:tick()
        assert(modified.glyphPreviewInfo, "Changing the primary stamp must refresh the preview")

        -- Deselecting suspends scanning again without calling selectedCells.
        local scansBeforeDeselect = scans
        live.isEmpty = true
        timer:tick()
        assert(scans == scansBeforeDeselect)
        assert(modified.applyReplace.enabled == false)

        ctx.dialog:close()
        assert(timer.stopped == true)
      end)
    end
  )

  test("replace preview avoids repeat scans and preserves hidden selections", function()
    local bounds = { x = 0, y = 0, width = 16, height = 8 }
    local maskMeta = {
      __eq = function(a, b)
        return a.shape == b.shape
      end,
    }
    local live = setmetatable({ bounds = bounds, shape = 1 }, maskMeta)
    local appEvents = Host.events()
    local spriteEvents = Host.events()
    local sprite = { isValid = true, selection = live, events = spriteEvents }
    local layer = { meta = { fontProfileId = "p1" } }
    local stamp = { fg = "#ffffffff", bg = "#000000ff", glyph = "A", flags = 0 }
    local scans, validations, failing, pause, resumed = 0, 0, false, false, false

    withReplaceDialog({
      app = {
        sprite = sprite,
        layer = layer,
        isUIAvailable = true,
        command = { DeselectMask = { enabled = true }, ReselectMask = { enabled = false } },
        events = appEvents,
      },
      sprite = sprite,
      layer = layer,
      useTimer = true,
      withSelectionCtor = true,
      glyphs = { A = { meta = {} } },
      getStamp = function()
        return stamp
      end,
      selectedCells = function(_, _, _, options)
        assert(options.selection and not rawequal(options.selection, live))
        scans = scans + 1
        if pause then
          coroutine.yield()
          resumed = true
        end
        if failing then
          error("invalid text layer")
        end
        if not options.validated then
          validations = validations + 1
        end
        options.validationComplete = true
        return makeSelection({ makeCell(0, 0, "A", "#ffffffff", "#000000ff") })
      end,
    }, function(ctx)
      local dialog, timer = ctx.dialog, ctx.timer
      local controls, modified = dialog.controls, dialog.modified
      assert(scans == 1 and modified.applyReplace.enabled)
      timer:tick()
      timer:tick()
      assert(scans == 1, "unchanged selection was rescanned")
      controls.changeFg.onclick()
      stamp.fg = "#123456ff"
      timer:tick()
      assert(scans == 1, "preview-only changes rescanned cells")
      live.bounds = { x = 8, y = 0, width = 16, height = 8 }
      timer:tick()
      assert(scans == 2, "moved selection was missed")
      live.shape = 2
      timer:tick()
      assert(scans == 3, "selection shape change was missed")
      assert(validations == 1, "selection changes repeated document validation")
      live.isEmpty = true
      appEvents:emit("aftercommand", { name = "DeselectMask" })
      timer:tick()
      assert(scans == 3 and not modified.applyReplace.enabled)
      live.isEmpty = false
      appEvents:emit("aftercommand", { name = "ReselectMask" })
      timer:tick()
      assert(scans == 4 and modified.applyReplace.enabled)
      spriteEvents:emit("change")
      assert(not modified.applyReplace.enabled)
      timer:tick()
      assert(scans == 5 and modified.applyReplace.enabled)
      assert(validations == 2, "document change did not invalidate validation")
      failing = true
      spriteEvents:emit("change")
      timer:tick()
      assert(scans == 6 and not modified.applyReplace.enabled)
      assert(modified.glyphPreviewInfo and modified.glyphPreviewInfo.text:match("%S"))
      timer:tick()
      assert(scans == 6, "unchanged invalid data was repeatedly rescanned")
      failing = false
      spriteEvents:emit("change")
      timer:tick()
      assert(scans == 7 and modified.applyReplace.enabled)
      pause = true
      live.shape = 3
      timer:tick()
      assert(scans == 8 and not modified.applyReplace.enabled)
      pause = false
      live.shape = 4
      timer:tick()
      assert(scans == 9 and modified.applyReplace.enabled and not resumed, "stale scan was resumed")
      pause = true
      live.shape = 5
      timer:tick()
      assert(scans == 10 and not modified.applyReplace.enabled)
      dialog:close()
      assert(timer.stopped and appEvents.count() == 0 and spriteEvents.count() == 0 and not resumed)
    end)
  end)
end
