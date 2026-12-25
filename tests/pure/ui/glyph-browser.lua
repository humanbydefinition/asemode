local GcFake = require("tests.pure.helpers.gc_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  local Theme = require("src.ui.theme")
  local ToolRail = require("src.ui.tool_rail")

  test("glyph browser cycles grid tile sizes and handles footer pill clicks", function()
    Sandbox.withEnv({
      hostDefaults = true,
    }, function()
      local GlyphBrowser = require("src.ui.glyph_browser")
      assert(GlyphBrowser.nextGridCellSize(12, 1) == 20)
      assert(GlyphBrowser.nextGridCellSize(20, 1) == 28)
      assert(GlyphBrowser.nextGridCellSize(28, 1) == 36)
      assert(GlyphBrowser.nextGridCellSize(36, 1) == 12)
      assert(GlyphBrowser.nextGridCellSize(12, -1) == 36)

      local appliedSizes = {}
      local tips = {}
      local browser = GlyphBrowser.new({
        gridCellSize = 20,
        changed = function() end,
        select = function() end,
        onGridSizeChange = function(size)
          appliedSizes[#appliedSizes + 1] = size
        end,
        tooltip = function(msg)
          tips[#tips + 1] = msg
        end,
      })

      local gc = GcFake.new({ width = 184, height = 200, charWidth = 6 })

      browser:paint({ context = gc }, {
        glyph = "0",
        bgGlyph = "1",
        fg = "#ffffffff",
        bg = "#000000ff",
        flags = 0,
        bgFlags = 0,
      }, { x = 0, y = 0, width = 184, height = 200 })

      assert(browser.sizePillRect ~= nil)
      local pill = browser.sizePillRect
      browser:handleMouseMove({ x = pill.x + 2, y = pill.y + 2 })
      assert(browser.sizePillHot == true)
      assert(#tips == 1 and #tips[1] > 0 and tips[1]:find("20", 1, true))

      browser:handleMouseDown({ x = pill.x + 2, y = pill.y + 2, button = MouseButton.LEFT })
      assert(appliedSizes[1] == 28)

      browser:handleMouseDown({ x = pill.x + 2, y = pill.y + 2, button = MouseButton.RIGHT })
      assert(appliedSizes[2] == 12)

      assert(browser:defaultRows() > 0)
      browser:layout(browser:defaultWidth(), browser:defaultHeight())
      local defaultGeom = browser:geometry()
      assert(defaultGeom and defaultGeom.columns > 0 and defaultGeom.rows > 0)
      assert(defaultGeom.footerY >= defaultGeom.y + defaultGeom.height)

      assert(browser:clearHover())
      assert(browser.sizePillHot == false)
    end)
  end)

  test(
    "recently used view preserves MRU order, filters to active font, and stays stable while open",
    function()
      Sandbox.withEnv({
        hostDefaults = true,
      }, function()
        local GlyphBrowser = require("src.ui.glyph_browser")
        local browser = GlyphBrowser.new({
          gridCellSize = 20,
          changed = function() end,
          select = function() end,
        })
        local index = {
          profile = { name = "TestFont" },
          supportedOrder = { "A", "B", "C" },
          missingOrder = { "🦄" },
          glyphs = {
            A = { meta = {}, tile = { image = { width = 8, height = 8 } } },
            B = { meta = {}, tile = { image = { width = 8, height = 8 } } },
            C = { meta = {}, tile = { image = { width = 8, height = 8 } } },
            ["🦄"] = {
              meta = { renderFallback = "space" },
              tile = { image = { width = 8, height = 8 } },
            },
          },
        }
        browser:setProfile(index)
        local function recent(...)
          local entries = {}
          for _, glyph in ipairs({ ... }) do
            entries[#entries + 1] = { glyph = glyph, flags = 0, fg = "#ffffffff", bg = "#000000ff" }
          end
          browser:setRecent(entries)
        end
        -- Includes unsupported glyph "Ω", fallback glyph "🦄", and duplicate "A".
        recent("C", "Ω", "A", "🦄", "A", "B")
        browser:setQuery("", "All characters")
        local keys = browser:keys()
        assert(#keys == 3 and keys[1] == "C" and keys[2] == "A" and keys[3] == "B")

        -- Search filters inside Recently used by name and codepoint.
        browser:setQuery("letter b", "All characters")
        keys = browser:keys()
        assert(#keys == 1 and keys[1] == "B")
        browser:setQuery("U+0043", "All characters")
        keys = browser:keys()
        assert(#keys == 1 and keys[1] == "C")

        local function paintedText(context)
          local texts = {}
          for _, entry in ipairs(context.texts) do
            if entry.text and #entry.text > 0 then
              texts[#texts + 1] = entry.text
            end
          end
          return table.concat(texts, "\n")
        end

        -- Empty-state text is non-empty and distinguishes empty history vs unmatched search.
        local gc = GcFake.new({ charWidth = 6 })
        browser:setQuery("zzzz", "All characters")
        browser:paint({ context = gc }, {
          glyph = "A",
          bgGlyph = "B",
          fg = "#ffffffff",
          bg = "#000000ff",
          flags = 0,
          bgFlags = 0,
          missingPrimary = true,
        }, { x = 0, y = 0, width = 184, height = 200 })
        local noMatchingText = paintedText(gc)
        assert(#noMatchingText > 0)

        gc.texts = {}
        recent("Ω", "🦄")
        browser:setQuery("", "All characters")
        browser:paint({ context = gc }, {
          glyph = "A",
          bgGlyph = "B",
          fg = "#ffffffff",
          bg = "#000000ff",
          flags = 0,
          bgFlags = 0,
          missingPrimary = true,
        }, { x = 0, y = 0, width = 184, height = 200 })
        local noRecentText = paintedText(gc)
        assert(#noRecentText > 0 and noRecentText ~= noMatchingText)

        -- Disabling recent view restores normal supported order.
        browser:setRecent(nil)
        browser:setQuery("", "All characters")
        keys = browser:keys()
        assert(#keys == 3 and keys[1] == "A" and keys[2] == "B" and keys[3] == "C")

        -- Theme.fitText trims trailing spaces before appending the ellipsis.
        assert(Theme.fitText(gc, "LATIN CAPITAL LETTER C", 16 * 6) == "LATIN CAPITAL...")
        assert(Theme.fitText(gc, "LATIN CAPITAL LETTER C", 17 * 6) == "LATIN CAPITAL...")
      end)
    end
  )

  test("scrollbar drag continues smoothly and clears on release over the tool rail", function()
    Sandbox.withEnv({
      hostDefaults = true,
    }, function()
      local GlyphBrowser = require("src.ui.glyph_browser")
      local browser = GlyphBrowser.new({
        gridCellSize = 20,
        changed = function() end,
        select = function() end,
      })
      local supported = {}
      local glyphs = {}
      for cp = 32, 126 do
        local key = utf8.char(cp)
        supported[#supported + 1] = key
        glyphs[key] = { meta = {}, tile = { image = { width = 8, height = 8 } } }
      end
      browser:setProfile({
        profile = { name = "ScrollTest" },
        supportedOrder = supported,
        missingOrder = {},
        glyphs = glyphs,
      })
      browser:setQuery("", "All characters")
      browser:layout(184, 200)
      local grid = assert(browser:geometry())
      assert(browser:maxScrollRow() > 0)

      local rail = ToolRail.new({
        stampClickTarget = function()
          return "primary"
        end,
        toggleTarget = function() end,
        canRunStampAction = function()
          return true
        end,
        runStampAction = function() end,
        canRunSelectionAction = function()
          return true
        end,
        runSelectionAction = function() end,
        openSettings = function() end,
      })
      local gc = GcFake.new()
      rail:paint(
        gc,
        { x = 188, y = 0, width = 18, height = 200 },
        { x = 0, y = 0, width = 206, height = 200 }
      )

      -- Start dragging the scrollbar thumb inside the viewport.
      local thumbY = browser:scrollMetrics()
      assert(not browser:isDraggingScrollbar())
      browser:handleMouseDown({ x = grid.trackX + 2, y = thumbY + 2, button = MouseButton.LEFT })
      assert(browser:isDraggingScrollbar())

      -- Dragging downward while drifting onto a rail button keeps scrolling.
      local railBtn = rail.items[4]
      browser:handleMouseMove({ x = railBtn.x + 4, y = grid.trackY + grid.trackHeight - 10 })
      local scrolledRow = browser:scrollRow()
      assert(scrolledRow > 0)

      -- Releasing over a rail button causes rail:handleMouseUp to return true, yet browser drag
      -- must still clear so subsequent pointer motion does not continue scrolling.
      assert(
        rail:handleMouseUp({ x = railBtn.x + 4, y = railBtn.y + 4, button = MouseButton.LEFT })
      )
      browser:handleMouseUp()
      assert(not browser:isDraggingScrollbar())
      browser:handleMouseMove({ x = grid.trackX + 2, y = grid.trackY + 2 })
      assert(browser:scrollRow() == scrolledRow)
    end)
  end)

  test(
    "used glyph browser paints oriented previews without rasterized counts or U+ labels",
    function()
      Sandbox.withEnv({
        hostDefaults = true,
        globals = { Image = Host.fakeImage },
        reload = { "src.ui.glyph_browser" },
      }, function()
        local GlyphBrowser = require("src.ui.glyph_browser")
        local X, Y, D =
          app.pixelColor.TILE_XFLIP, app.pixelColor.TILE_YFLIP, app.pixelColor.TILE_DFLIP
        local clicked, tip
        local browser = GlyphBrowser.new({
          gridCellSize = 24,
          select = function(glyph, button, flags)
            clicked = { glyph = glyph, button = button, flags = flags }
          end,
          changed = function() end,
          tooltip = function(message)
            tip = message
          end,
        })
        local index = {
          profile = { name = "TestFont" },
          supportedOrder = { "A" },
          missingOrder = {},
          glyphs = {
            A = { meta = {}, tile = { image = Host.fakeImage(8, 8, ColorMode.RGB) } },
          },
        }
        local entries = {}
        for bits = 0, 7 do
          local flags = ((bits & 1 ~= 0) and X or 0)
            | ((bits & 2 ~= 0) and Y or 0)
            | ((bits & 4 ~= 0) and D or 0)
          entries[#entries + 1] = {
            glyph = "A",
            flags = flags,
            count = bits == 0 and 2 or 1,
          }
        end
        browser:setProfile(index)
        browser:setUsed({ entries = entries, invalid = 0 })
        browser:setQuery("", "All characters")

        local gc = GcFake.new({
          width = 220,
          height = 120,
          blendMode = BlendMode.SRC_OVER,
          color = Color(1, 2, 3, 255),
        })
        local drawing = {
          fg = "#ffffffff",
          bg = "#00000000",
          flags = 0,
          bgFlags = 0,
          glyph = "A",
          bgGlyph = "A",
          missingPrimary = true,
        }
        ---Count glyph preview images and rasterized count images while checking blend mode.
        ---@param context table Recorded graphics context fake.
        ---@return integer glyphs Number of preview images drawn.
        ---@return integer counts Number of rasterized count images drawn.
        local function countDrawnImages(context)
          local glyphs, counts = 0, 0
          for _, entry in ipairs(context.images) do
            if type(entry.x) == "number" then
              counts = counts + 1
            else
              assert(
                entry.blendMode == BlendMode.SRC_OVER,
                "Unexpected blend mode on glyph preview"
              )
              glyphs = glyphs + 1
            end
          end
          return glyphs, counts
        end

        browser:paint({ context = gc }, drawing)
        local glyphs, counts = countDrawnImages(gc)
        assert(glyphs == 8 and counts == 0 and gc.blendMode == BlendMode.SRC_OVER)

        entries[1].count = 36
        browser:setUsed({ entries = entries, invalid = 0 })
        browser:setQuery("", "All characters")
        for _, cellSize in ipairs({ 12, 20, 28, 36 }) do
          browser:setGridCellSize(cellSize)
          gc.images = {}
          browser:paint({ context = gc }, drawing)
          glyphs, counts = countDrawnImages(gc)
          assert(glyphs == 8 and counts == 0 and gc.blendMode == BlendMode.SRC_OVER)
        end

        entries[1].count = 2
        browser:setUsed({ entries = entries, invalid = 0 })
        browser:setQuery("", "All characters")
        browser:setGridCellSize(20)
        browser:layout(220, 120)
        local grid = assert(browser:geometry())
        local first = browser:glyphAt(grid.x + 1, grid.y + 1)
        assert(first and first.glyph == "A" and first.count == 2)
        browser:handleMouseDown({ x = grid.x + 1, y = grid.y + 1, button = MouseButton.RIGHT })
        assert(
          clicked
            and clicked.glyph == "A"
            and clicked.button == MouseButton.RIGHT
            and clicked.flags == first.flags
        )
        browser:handleMouseMove({ x = grid.x + 1, y = grid.y + 1 })
        assert(tip and tip:find("2", 1, true) and not tip:find("U+", 1, true))
        local info = browser:information({ glyph = "A", flags = 0, bgFlags = 0 })
        assert(not info:find("U+", 1, true))
        browser:setQuery("U+0041", "All characters")
        assert(#browser:keys() == 8)
        browser:setQuery("U+0042", "All characters")
        assert(#browser:keys() == 0)
      end)
    end
  )
end
