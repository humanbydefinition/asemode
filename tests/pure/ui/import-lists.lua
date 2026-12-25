local DialogFake = require("tests.pure.helpers.dialog_fake")
local GcFake = require("tests.pure.helpers.gc_fake")
local Sandbox = require("tests.pure.helpers.sandbox")

local function joinedTexts(gc)
  local texts = {}
  for _, entry in ipairs(gc.texts) do
    texts[#texts + 1] = entry.text
  end
  return table.concat(texts, "|")
end

return function(test)
  test("import layer list selects rows and syncs font overrides", function()
    local LayerList = require("src.ui.import_layer_list")
    Sandbox.withEnv({ hostDefaults = true }, function()
      local d = DialogFake.new()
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
      assert(d.controls.importLayerList.visible and d.controls.source.visible)
      assert(list:selectedIndex() == 1)

      local gc = GcFake.paintCanvas(d.controls.importLayerList, 296, 96, {
        themeMode = "light",
        charWidth = 5,
      })
      local rendered = joinedTexts(gc)
      assert(rendered:find("F1·L1", 1, true))

      list:selectIndex(3)
      assert(list:selectedIndex() == 3 and d.data.fontOverride == "Choose a font")
    end)
  end)

  test("import warning list supports category filters and empty state", function()
    local WarningList = require("src.ui.import_warning_list")
    Sandbox.withEnv({ hostDefaults = true }, function()
      local d = DialogFake.new()
      local setRows = WarningList.create(d)
      local canvas = assert(d.canvasWidget)
      local messages = {}
      for i = 1, 10 do
        messages[i] = {
          tag = i == 1 and "CLIP" or "GLYPH",
          accent = i == 1,
          message = string.rep("Warning " .. i .. " remains readable while scrolling. ", 3),
        }
      end
      local function paint()
        return GcFake.paintCanvas(canvas, 296, 132, {
          themeMode = "light",
          charWidth = 6,
        })
      end

      setRows(messages)
      local gc = paint()
      assert(d.repaintCount > 0)
      local initialTexts = joinedTexts(gc)
      assert(initialTexts:find("All (10)", 1, true) and initialTexts:find("CLIP (1)", 1, true))

      -- Click the CLIP filter chip (second chip in top filter bar) to filter down to 1 notice.
      local allWidth = gc:measureText("All (10)").width + 8
      canvas.onmousedown({ x = allWidth + 10, y = 8 })
      local filteredTexts = joinedTexts(paint())
      assert(filteredTexts:find("Warning 1", 1, true))
      assert(not filteredTexts:find("Warning 2", 1, true))

      -- Empty state renders non-empty text without stale notices.
      setRows({})
      local emptyTexts = joinedTexts(paint())
      assert(#emptyTexts > 0 and not emptyTexts:find("Warning 1", 1, true))
    end)
  end)

  test("import task deck classifies diagnostics and routes tab jumps", function()
    local Deck = require("src.ui.import_task_deck")
    assert(Deck.classifyNotice("FONT_CLIPPING").tag == "CLIP")
    assert(Deck.classifyNotice("FONT_CLIPPING").accent == true)
    assert(Deck.classifyNotice("DOCUMENT_VERSION_MIGRATED").tag == "MIGRATE")
    assert(Deck.classifyNotice("MISSING_GLYPHS_AS_SPACES").tag == "GLYPH")
    assert(Deck.classifyNotice("CELL_METRICS_CHANGED").tag == "GRID")
    assert(Deck.classifyNotice("UNKNOWN_CODE").tag == "INFO")

    Sandbox.withEnv({ hostDefaults = true }, function()
      local d = DialogFake.new()
      local selectedTabs, jumpedTabs = {}, {}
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
      d.controls.importTabs.onkeydown({ code = "ArrowRight" })
      assert(tabs:active() == "notices" and selectedTabs[1] == "notices")

      card:setState({
        kind = "warn",
        title = "3 import notices",
        detail = "Review before importing.",
        actionLabel = "Inspect notices >",
        actionTab = "notices",
      })
      GcFake.paintCanvas(d.controls.importPreflight, 296, 64, {
        themeMode = "light",
        charWidth = 5,
      })
      local rect = assert(card:actionRect())
      d.controls.importPreflight.onmousedown({ x = rect.x + 2, y = rect.y + 2 })
      d.controls.importPreflight.onmouseup({ x = rect.x + 2, y = rect.y + 2 })
      assert(jumpedTabs[1] == "notices")
    end)
  end)
end
