return function(test)
  local Icons = require("src.ui.icons")
  local Theme = require("src.ui.theme")
  local ToolRail = require("src.ui.tool_rail")

  ---Create a minimal rectangle constructor compatible with pure Lua tests.
  ---@param x number Left coordinate.
  ---@param y number Top coordinate.
  ---@param width number Rectangle width.
  ---@param height number Rectangle height.
  ---@return table rect Rectangle table.
  local function makeRect(x, y, width, height)
    return { x = x, y = y, width = width, height = height }
  end

  test(
    "icon library defines tight, slot-parity-matched 2-tone bitmaps for all rail icons",
    function()
      local specs = {
        { name = "targetPrimary", evenHeight = true },
        { name = "targetBoth", evenHeight = true },
        { name = "swapColors", evenHeight = false },
        { name = "flipHorizontal", evenHeight = false },
        { name = "flipVertical", evenHeight = false },
        { name = "rotateCounterclockwise", evenHeight = false },
        { name = "rotateClockwise", evenHeight = false },
        { name = "resetOrientation", evenHeight = true },
        { name = "replaceSelection", evenHeight = false },
        { name = "copySelection", evenHeight = false },
        { name = "pasteSelection", evenHeight = true },
        { name = "settings", evenHeight = true },
        { name = "moreTools", evenHeight = true },
      }
      for _, spec in ipairs(specs) do
        local rows = Icons.bitmap(spec.name)
        local w, h = Icons.size(spec.name)
        assert(rows and w and h and w > 0 and h > 0, "missing bitmap for " .. spec.name)
        local maxH = spec.evenHeight and 10 or 11
        assert(w <= 12 and h <= maxH, "icon exceeds interior margin budget: " .. spec.name)
        assert(
          (h % 2 == 0) == spec.evenHeight,
          "icon height parity mismatch for rail slot: " .. spec.name
        )
        local minX, maxX, minY, maxY = w + 1, 0, h + 1, 0
        for y, row in ipairs(rows) do
          assert(#row == w, "inconsistent row width in " .. spec.name)
          for x = 1, #row do
            if row:sub(x, x) ~= "." then
              minX, maxX = math.min(minX, x), math.max(maxX, x)
              minY, maxY = math.min(minY, y), math.max(maxY, y)
            end
          end
        end
        assert(
          minX == 1 and maxX == w and minY == 1 and maxY == h,
          "icon bitmap must have tight bounding box with no outer empty rows/cols: " .. spec.name
        )
      end
      local flipH = Icons.bitmap("flipHorizontal")
      local flipV = Icons.bitmap("flipVertical")
      assert(flipH and flipV and #flipH == #flipV[1] and #flipH[1] == #flipV)
      for y = 1, #flipH do
        for x = 1, #flipH[1] do
          assert(
            flipV[x]:sub(y, y) == flipH[y]:sub(x, x),
            "flipVertical must transpose flipHorizontal"
          )
        end
      end
      local ccw = Icons.bitmap("rotateCounterclockwise")
      local cw = Icons.bitmap("rotateClockwise")
      assert(ccw and cw and #ccw == #cw)
      for i = 1, #ccw do
        assert(cw[i] == ccw[i]:reverse(), "rotateClockwise must mirror rotateCounterclockwise")
      end
    end
  )

  test(
    "theme disabled icon color guarantees dark-theme contrast and preserves light theme",
    function()
      local dark = {
        window_face = { red = 44, green = 44, blue = 48, alpha = 255 },
        editor_face = { red = 32, green = 33, blue = 37, alpha = 255 },
        button_normal_text = { red = 212, green = 214, blue = 220, alpha = 255 },
        disabled = { red = 32, green = 33, blue = 37, alpha = 255 },
      }
      local darkDisabled = Theme.disabledIconColor(dark)
      assert(darkDisabled.red > 80 and darkDisabled.green > 80 and darkDisabled.blue > 80)

      local light = {
        window_face = { red = 212, green = 203, blue = 190, alpha = 255 },
        editor_face = { red = 101, green = 85, blue = 97, alpha = 255 },
        button_normal_text = { red = 0, green = 0, blue = 0, alpha = 255 },
        disabled = { red = 150, green = 130, blue = 117, alpha = 255 },
      }
      local lightDisabled = Theme.disabledIconColor(light)
      assert(lightDisabled == light.disabled)

      local primary, secondary = Theme.toolIconColors(dark, "normal", true)
      assert(primary == dark.button_normal_text)
      assert(secondary.red < primary.red and secondary.red > dark.window_face.red)
    end
  )

  test(
    "tool rail layout keeps fixed 18px buttons, shared stack seams, and bottom-flush settings",
    function()
      local itemsMin = ToolRail.layout({ x = 188, y = 0, width = 18, height = ToolRail.MIN_HEIGHT })
      assert(#itemsMin == 11)
      assert(
        itemsMin[1].id == "stampTarget" and itemsMin[1].width == 18 and itemsMin[1].height == 18
      )
      assert(itemsMin[#itemsMin].id == "settings")
      assert(itemsMin[#itemsMin].y + itemsMin[#itemsMin].height == ToolRail.MIN_HEIGHT)

      -- Segmented stamp stack clips non-last items to 16px so adjacent borders form a 1px seam.
      assert(itemsMin[2].id == "swapColors" and itemsMin[2].height == 16 and itemsMin[2].clipBottom)
      assert(itemsMin[3].y == itemsMin[2].y + ToolRail.STACK_STEP)
      assert(
        itemsMin[7].id == "resetOrientation"
          and itemsMin[7].height == 18
          and not itemsMin[7].clipBottom
      )

      -- No group overlap between stamp stack, selection stack, and settings gear.
      assert(
        itemsMin[8].id == "replaceSelection" and itemsMin[8].height == 16 and itemsMin[8].clipBottom
      )
      assert(itemsMin[8].y >= itemsMin[7].y + itemsMin[7].height + ToolRail.MIN_MIDDLE_GAP)
      assert(
        itemsMin[10].id == "pasteSelection"
          and itemsMin[10].height == 18
          and not itemsMin[10].clipBottom
      )
      assert(itemsMin[11].y >= itemsMin[10].y + itemsMin[10].height + ToolRail.GROUP_GAP)

      -- Taller workspace keeps top group pinned to top and selection + gear pinned to bottom.
      local tallHeight = 320
      local itemsTall = ToolRail.layout({ x = 340, y = 0, width = 18, height = tallHeight })
      assert(itemsTall[1].x == 340 and itemsTall[1].width == 18 and itemsTall[1].y == 0)
      assert(itemsTall[#itemsTall].y + itemsTall[#itemsTall].height == tallHeight)
      assert(itemsTall[8].y > itemsMin[8].y)
    end
  )

  test("tool rail routes clicks, target toggles, orientation resets, and hover cleanup", function()
    local previousMouseButton, previousRectangle = MouseButton, Rectangle
    MouseButton = { LEFT = 1, RIGHT = 2 }
    Rectangle = makeRect
    local ok, err = pcall(function()
      local targetMode = "primary"
      local flags = 0
      local bgFlags = 0
      local ran = {}
      local tips = {}
      local repaints = 0
      local rail = ToolRail.new({
        stampClickTarget = function()
          return targetMode
        end,
        toggleTarget = function()
          targetMode = targetMode == "both" and "primary" or "both"
        end,
        canRunStampAction = function()
          return true
        end,
        hasOrientationFlags = function(target)
          if target == MouseButton.RIGHT or target == "secondary" then
            return bgFlags ~= 0
          end
          if target == "both" then
            return flags ~= 0 or bgFlags ~= 0
          end
          return flags ~= 0
        end,
        runStampAction = function(id, target)
          ran[#ran + 1] = { kind = "stamp", id = id, target = target }
        end,
        canRunSelectionAction = function(id)
          return id ~= "pasteSelection"
        end,
        runSelectionAction = function(id)
          ran[#ran + 1] = { kind = "selection", id = id }
        end,
        openSettings = function()
          ran[#ran + 1] = { kind = "settings" }
        end,
        tooltip = function(msg)
          tips[#tips + 1] = msg
        end,
        repaint = function()
          repaints = repaints + 1
        end,
      })

      local drawnParts = {}
      local drawnRects = {}
      local clippedCount = 0
      local gc = {
        theme = {
          color = {
            window_face = { red = 44, green = 44, blue = 48, alpha = 255 },
            editor_face = { red = 32, green = 33, blue = 37, alpha = 255 },
            button_normal_text = { red = 212, green = 214, blue = 220, alpha = 255 },
            button_hot_text = { red = 255, green = 255, blue = 255, alpha = 255 },
            button_selected_text = { red = 255, green = 255, blue = 255, alpha = 255 },
            disabled = { red = 32, green = 33, blue = 37, alpha = 255 },
          },
        },
        save = function() end,
        beginPath = function() end,
        rect = function() end,
        clip = function()
          clippedCount = clippedCount + 1
        end,
        restore = function() end,
        drawThemeRect = function(_, part, rect)
          drawnParts[#drawnParts + 1] = part
          drawnRects[#drawnRects + 1] = rect
        end,
        fillRect = function() end,
      }

      rail:paint(gc, { x = 188, y = 0, width = 18, height = 220 })
      assert(#drawnParts == 11)
      assert(drawnParts[1] == "buttonset_item_normal")
      -- 5 non-last stamp buttons + 2 non-last selection buttons = 7 clipped items painted at 19px.
      assert(clippedCount == 7)
      assert(drawnRects[1].height == 18)
      assert(drawnRects[2].height == 19)
      assert(drawnRects[7].height == 18)

      -- Click top toggle button: primary -> both.
      local targetBtn = rail.items[1]
      assert(rail:handleMouseMove({ x = targetBtn.x + 4, y = targetBtn.y + 4 }))
      assert(#tips == 1 and tips[1]:find("Primary stamp", 1, true))
      assert(
        rail:handleMouseDown({ x = targetBtn.x + 4, y = targetBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(
        rail:handleMouseUp({ x = targetBtn.x + 4, y = targetBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(targetMode == "both")

      -- Click Swap Colors with targetMode == "both" routes "both" on left click, RIGHT on right click.
      local swapBtn = rail.items[2]
      assert(
        rail:handleMouseDown({ x = swapBtn.x + 4, y = swapBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(
        rail:handleMouseUp({ x = swapBtn.x + 4, y = swapBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(ran[#ran].id == "swapColors" and ran[#ran].target == "both")

      assert(
        rail:handleMouseDown({ x = swapBtn.x + 4, y = swapBtn.y + 4, button = MouseButton.RIGHT })
      )
      assert(
        rail:handleMouseUp({ x = swapBtn.x + 4, y = swapBtn.y + 4, button = MouseButton.RIGHT })
      )
      assert(ran[#ran].id == "swapColors" and ran[#ran].target == MouseButton.RIGHT)

      -- Reset orientation is disabled when flags == 0 and enabled when flags ~= 0.
      local resetBtn = rail.items[7]
      local countBefore = #ran
      assert(
        rail:handleMouseDown({ x = resetBtn.x + 4, y = resetBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(
        rail:handleMouseUp({ x = resetBtn.x + 4, y = resetBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(#ran == countBefore)

      flags = 1
      assert(
        rail:handleMouseDown({ x = resetBtn.x + 4, y = resetBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(
        rail:handleMouseUp({ x = resetBtn.x + 4, y = resetBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(#ran == countBefore + 1 and ran[#ran].id == "resetOrientation")

      -- Selection buttons: Copy enabled, Paste disabled.
      local copyBtn = rail.items[9]
      local pasteBtn = rail.items[10]
      assert(
        rail:handleMouseDown({ x = copyBtn.x + 4, y = copyBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(
        rail:handleMouseUp({ x = copyBtn.x + 4, y = copyBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(ran[#ran].kind == "selection" and ran[#ran].id == "copySelection")

      local beforePaste = #ran
      assert(
        rail:handleMouseDown({ x = pasteBtn.x + 4, y = pasteBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(
        rail:handleMouseUp({ x = pasteBtn.x + 4, y = pasteBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(#ran == beforePaste)

      -- Settings gear opens settings dialog.
      local gearBtn = rail.items[11]
      assert(
        rail:handleMouseDown({ x = gearBtn.x + 4, y = gearBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(
        rail:handleMouseUp({ x = gearBtn.x + 4, y = gearBtn.y + 4, button = MouseButton.LEFT })
      )
      assert(ran[#ran].kind == "settings")

      -- Moving off rail clears hover state cleanly.
      assert(rail:clearHover())
      assert(not rail:clearHover())
      assert(repaints > 0)
    end)
    MouseButton, Rectangle = previousMouseButton, previousRectangle
    if not ok then
      error(err)
    end
  end)

  test("glyph browser cycles grid tile sizes and handles footer pill clicks", function()
    local previousApp, previousMouseButton, previousRectangle = app, MouseButton, Rectangle
    app = {
      pixelColor = { TILE_XFLIP = 1, TILE_YFLIP = 2, TILE_DFLIP = 4 },
      fs = {
        filePath = require("tests.pure.filesystem").filePath,
        joinPath = require("tests.pure.filesystem").joinPath,
      },
    }
    MouseButton = { LEFT = 1, RIGHT = 2 }
    Rectangle = makeRect
    local ok, err = pcall(function()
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

      local gc = {
        width = 184,
        height = 200,
        theme = {
          color = {
            window_face = { red = 44, green = 44, blue = 48, alpha = 255 },
            editor_face = { red = 32, green = 33, blue = 37, alpha = 255 },
            text = { red = 212, green = 214, blue = 220, alpha = 255 },
            selected = { red = 232, green = 179, blue = 75, alpha = 255 },
            button_normal_text = { red = 212, green = 214, blue = 220, alpha = 255 },
            button_hot_text = { red = 255, green = 255, blue = 255, alpha = 255 },
            disabled = { red = 32, green = 33, blue = 37, alpha = 255 },
          },
        },
        drawThemeRect = function() end,
        fillRect = function() end,
        fillText = function() end,
        measureText = function(_, text)
          return { width = #text * 6, height = 8 }
        end,
      }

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
      assert(#tips == 1 and tips[1]:find("20px", 1, true))

      browser:handleMouseDown({ x = pill.x + 2, y = pill.y + 2, button = MouseButton.LEFT })
      assert(appliedSizes[1] == 28)

      browser:handleMouseDown({ x = pill.x + 2, y = pill.y + 2, button = MouseButton.RIGHT })
      assert(appliedSizes[2] == 12)

      assert(browser:defaultRows() == 9)
      browser:layout(browser:defaultWidth(), browser:defaultHeight())
      local defaultGeom = browser:geometry()
      assert(defaultGeom and defaultGeom.columns == 8 and defaultGeom.rows == 9)
      assert(defaultGeom.footerY - (defaultGeom.y + defaultGeom.height) == 2)

      assert(browser:clearHover())
      assert(browser.sizePillHot == false)
    end)
    app, MouseButton, Rectangle = previousApp, previousMouseButton, previousRectangle
    if not ok then
      error(err)
    end
  end)

  test("panel geometry preserves natural minimum height at left sidebar and onscreen", function()
    local previousApp, previousRectangle = app, Rectangle
    app = {
      uiScale = 2,
      window = { width = 1280, height = 800 },
    }
    Rectangle = makeRect
    local ok, err = pcall(function()
      local PanelGeometry = require("src.ui.panel_geometry")
      -- availableHeight = 800 - 104 - 16 = 680; 65% cap = 442.
      -- Natural minHeight = 560 must not be shrunk down to 442.
      local positioned = PanelGeometry.atLeftSidebar(makeRect(0, 0, 440, 560), 560)
      assert(positioned.x == 220 and positioned.y == 104)
      assert(positioned.width == 440 and positioned.height == 560)

      -- Excess height above minHeight still respects the 65% cap when minHeight fits below it.
      local capped = PanelGeometry.atLeftSidebar(makeRect(0, 0, 440, 620), 400)
      assert(capped.height == 442)

      -- fitMinimum expands undersized bounds to sizeHint and keeps them onscreen.
      local fitted =
        PanelGeometry.fitMinimum(makeRect(1100, 700, 300, 400), { width = 440, height = 560 })
      assert(fitted.width == 440 and fitted.height == 560)
      assert(fitted.x == 1280 - 440 and fitted.y == 800 - 560)
    end)
    app, Rectangle = previousApp, previousRectangle
    if not ok then
      error(err)
    end
  end)

  test(
    "recently used view preserves MRU order, filters to active font, and stays stable while open",
    function()
      local previousApp, previousRectangle = app, Rectangle
      app = {
        pixelColor = { TILE_XFLIP = 0x10000000, TILE_YFLIP = 0x20000000, TILE_DFLIP = 0x40000000 },
      }
      Rectangle = makeRect
      local ok, err = pcall(function()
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
        -- Includes unsupported glyph "Ω", fallback glyph "🦄", and duplicate "A".
        browser:setRecent({ "C", "Ω", "A", "🦄", "A", "B" })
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

        -- Empty-state text distinguishes empty history vs unmatched search.
        local paintedTexts = {}
        local gc = {
          theme = {
            color = {
              window_face = { red = 44, green = 44, blue = 48, alpha = 255 },
              editor_face = { red = 32, green = 33, blue = 37, alpha = 255 },
              text = { red = 220, green = 220, blue = 220, alpha = 255 },
              selected = { red = 240, green = 200, blue = 90, alpha = 255 },
              disabled = { red = 90, green = 90, blue = 90, alpha = 255 },
            },
          },
          drawThemeRect = function() end,
          fillRect = function() end,
          fillText = function(_, text)
            paintedTexts[#paintedTexts + 1] = text
          end,
          measureText = function(_, text)
            return { width = #text * 6, height = 8 }
          end,
        }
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
        local sawNoMatching = false
        for _, text in ipairs(paintedTexts) do
          if text == "No matching glyphs" then
            sawNoMatching = true
          end
        end
        assert(sawNoMatching)

        paintedTexts = {}
        browser:setRecent({ "Ω", "🦄" })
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
        local sawNoRecent = false
        for _, text in ipairs(paintedTexts) do
          if text == "No recently used glyphs" then
            sawNoRecent = true
          end
        end
        assert(sawNoRecent)

        -- Disabling recent view restores normal supported order.
        browser:setRecent(nil)
        browser:setQuery("", "All characters")
        keys = browser:keys()
        assert(#keys == 3 and keys[1] == "A" and keys[2] == "B" and keys[3] == "C")

        -- Theme.fitText trims trailing spaces before appending the ellipsis.
        local fitGc = {
          measureText = function(_, text)
            return { width = #text * 6, height = 8 }
          end,
        }
        assert(Theme.fitText(fitGc, "LATIN CAPITAL LETTER C", 16 * 6) == "LATIN CAPITAL...")
        assert(Theme.fitText(fitGc, "LATIN CAPITAL LETTER C", 17 * 6) == "LATIN CAPITAL...")
      end)
      app, Rectangle = previousApp, previousRectangle
      if not ok then
        error(err)
      end
    end
  )

  test(
    "tool rail compresses gaps smoothly and collapses via Priority+ overflow at short heights",
    function()
      local expectedOrder = {
        "stampTarget",
        "swapColors",
        "flipHorizontal",
        "flipVertical",
        "rotateCounterclockwise",
        "rotateClockwise",
        "resetOrientation",
        "replaceSelection",
        "copySelection",
        "pasteSelection",
        "settings",
      }

      -- Smooth monotonic gap compression between COMPACT_HEIGHT (190) and MIN_HEIGHT (198).
      local prevTopGap, prevMidGap, prevBotGap = 0, 0, 0
      for h = ToolRail.COMPACT_HEIGHT, ToolRail.MIN_HEIGHT do
        local items, overflow = ToolRail.layout({ x = 188, y = 0, width = 18, height = h })
        assert(#items == 11 and #overflow == 0, "all 11 items must fit at height " .. h)
        assert(items[1].y == 0)
        assert(items[11].y + items[11].height == h)
        local topGap = items[2].y - (items[1].y + items[1].height)
        local midGap = items[8].y - (items[7].y + items[7].height)
        local botGap = items[11].y - (items[10].y + items[10].height)
        assert(topGap >= prevTopGap and midGap >= prevMidGap and botGap >= prevBotGap)
        prevTopGap, prevMidGap, prevBotGap = topGap, midGap, botGap
      end

      -- Below COMPACT_HEIGHT, Priority+ overflow preserves exact order, never clips, and never
      -- creates a redundant 1-item overflow menu.
      for _, h in ipairs({ 189, 170, 140, 120, 100, 70, 38, 24, 18, 12 }) do
        local items, overflow = ToolRail.layout({ x = 188, y = 0, width = 18, height = h })
        local trigger = items[#items]
        assert(trigger and trigger.id == "moreTools" and trigger.kind == "overflow")
        assert(#overflow >= 2, "overflow must contain at least 2 items at height " .. h)
        if h >= ToolRail.BUTTON_SIZE then
          assert(trigger.y + trigger.height == h)
          for _, item in ipairs(items) do
            assert(item.y >= 0 and item.y + item.height <= h, "clipped item at height " .. h)
          end
        end
        -- Union of visible non-overflow items + overflow equals all 11 items in exact priority order.
        local combined = {}
        for i = 1, #items - 1 do
          combined[#combined + 1] = items[i].id
        end
        for _, def in ipairs(overflow) do
          combined[#combined + 1] = def.id
        end
        assert(#combined == #expectedOrder)
        for i = 1, #expectedOrder do
          assert(combined[i] == expectedOrder[i])
        end
        -- Last visible item before trigger is never bottom-clipped.
        if #items >= 2 then
          local lastVisible = items[#items - 1]
          assert(not lastVisible.clipBottom and lastVisible.height == ToolRail.BUTTON_SIZE)
          assert(lastVisible.y + lastVisible.height + ToolRail.COMPACT_GAP <= trigger.y)
        end
      end

      -- At height 100, the stamp stack truncates mid-stack cleanly with a full bottom cap.
      local items100, overflow100 = ToolRail.layout({ x = 188, y = 0, width = 18, height = 100 })
      assert(items100[#items100 - 1].id == "flipVertical")
      assert(not items100[#items100 - 1].clipBottom)
      assert(overflow100[1].id == "rotateCounterclockwise")
      assert(overflow100[#overflow100].id == "settings")

      -- Flyout places single-row strip with group gaps, and wraps cleanly in narrow canvases.
      local items140, overflow140 = ToolRail.layout({ x = 188, y = 0, width = 18, height = 140 })
      local flyRect140, flyItems140 = ToolRail.layoutFlyout(
        overflow140,
        items140[#items140],
        { x = 0, y = 0, width = 206, height = 140 }
      )
      assert(flyRect140 and #flyItems140 == 4)
      assert(flyRect140.x + flyRect140.width == 188 - ToolRail.FLYOUT_RAIL_GAP)
      assert(flyRect140.y >= 0 and flyRect140.y + flyRect140.height <= 140)
      -- 3 selection buttons sit flush, followed by FLYOUT_GROUP_GAP before settings.
      assert(flyItems140[2].x == flyItems140[1].x + ToolRail.BUTTON_SIZE)
      assert(flyItems140[3].x == flyItems140[2].x + ToolRail.BUTTON_SIZE)
      assert(
        flyItems140[4].x == flyItems140[3].x + ToolRail.BUTTON_SIZE + ToolRail.FLYOUT_GROUP_GAP
      )

      -- Narrow canvas with all 11 overflowing items wraps onto multiple rows inside canvas bounds.
      local items24, overflow24 = ToolRail.layout({ x = 100, y = 0, width = 18, height = 24 })
      local flyRectNarrow, flyItemsNarrow = ToolRail.layoutFlyout(
        overflow24,
        items24[#items24],
        { x = 0, y = 0, width = 118, height = 80 }
      )
      assert(flyRectNarrow and #flyItemsNarrow == 11)
      assert(flyRectNarrow.x >= 0 and flyRectNarrow.x + flyRectNarrow.width <= 100)
      assert(flyItemsNarrow[#flyItemsNarrow].y > flyItemsNarrow[1].y)

      -- Group-cohesive wrapping keeps the 3-item selection stack together on row 2 instead of
      -- stranding Replace at the end of row 1.
      local items38, overflow38 = ToolRail.layout({ x = 148, y = 0, width = 18, height = 38 })
      local _, flyItemsCohesive = ToolRail.layoutFlyout(
        overflow38,
        items38[#items38],
        { x = 0, y = 0, width = 166, height = 60 }
      )
      assert(#flyItemsCohesive == 10)
      -- Items 1..6 are stamps (row 1); items 7..9 are selection (all same y on row 2).
      assert(flyItemsCohesive[1].y == flyItemsCohesive[6].y)
      assert(flyItemsCohesive[7].id == "replaceSelection")
      assert(flyItemsCohesive[7].y > flyItemsCohesive[6].y)
      assert(
        flyItemsCohesive[7].y == flyItemsCohesive[8].y
          and flyItemsCohesive[8].y == flyItemsCohesive[9].y
      )
      assert(
        flyItemsCohesive[10].id == "settings" and flyItemsCohesive[10].y == flyItemsCohesive[9].y
      )
    end
  )

  test(
    "tool rail overflow flyout handles clicks, right-clicks, dismissal, escape, wheel, and resize",
    function()
      local previousMouseButton, previousRectangle = MouseButton, Rectangle
      MouseButton = { LEFT = 1, RIGHT = 2 }
      Rectangle = makeRect
      local ok, err = pcall(function()
        local targetMode = "both"
        local ran = {}
        local tips = {}
        local repaints = 0
        local rail = ToolRail.new({
          stampClickTarget = function()
            return targetMode
          end,
          toggleTarget = function()
            targetMode = targetMode == "both" and "primary" or "both"
          end,
          canRunStampAction = function()
            return true
          end,
          hasOrientationFlags = function()
            return true
          end,
          runStampAction = function(id, target)
            ran[#ran + 1] = { kind = "stamp", id = id, target = target }
          end,
          canRunSelectionAction = function()
            return true
          end,
          runSelectionAction = function(id)
            ran[#ran + 1] = { kind = "selection", id = id }
          end,
          openSettings = function()
            ran[#ran + 1] = { kind = "settings" }
          end,
          tooltip = function(msg)
            tips[#tips + 1] = msg
          end,
          repaint = function()
            repaints = repaints + 1
          end,
        })

        local drawnParts = {}
        local gc = {
          theme = {
            color = {
              window_face = { red = 44, green = 44, blue = 48, alpha = 255 },
              editor_face = { red = 32, green = 33, blue = 37, alpha = 255 },
              button_normal_text = { red = 212, green = 214, blue = 220, alpha = 255 },
              button_hot_text = { red = 255, green = 255, blue = 255, alpha = 255 },
              button_selected_text = { red = 255, green = 255, blue = 255, alpha = 255 },
              disabled = { red = 32, green = 33, blue = 37, alpha = 255 },
            },
          },
          save = function() end,
          beginPath = function() end,
          rect = function() end,
          clip = function() end,
          restore = function() end,
          drawThemeRect = function(_, part)
            drawnParts[#drawnParts + 1] = part
          end,
          fillRect = function() end,
        }

        local railRect = { x = 188, y = 0, width = 18, height = 100 }
        local canvasRect = { x = 0, y = 0, width = 206, height = 100 }
        rail:paint(gc, railRect, canvasRect)
        assert(not rail:isOverflowOpen())

        -- Click the bottom `...` button to open the flyout.
        local moreBtn = rail.items[#rail.items]
        assert(moreBtn.id == "moreTools")
        assert(rail:handleMouseMove({ x = moreBtn.x + 4, y = moreBtn.y + 4 }))
        assert(tips[#tips] == "More Tools")
        assert(
          rail:handleMouseDown({ x = moreBtn.x + 4, y = moreBtn.y + 4, button = MouseButton.LEFT })
        )
        assert(
          rail:handleMouseUp({ x = moreBtn.x + 4, y = moreBtn.y + 4, button = MouseButton.LEFT })
        )
        assert(rail:isOverflowOpen())
        assert(rail.flyoutRect ~= nil and #rail.flyoutItems == 7)

        -- Repaint renders `menu` popup surface and active state on `moreTools`.
        drawnParts = {}
        rail:paint(gc, railRect, canvasRect)
        local sawMenu, sawActive = false, false
        for _, part in ipairs(drawnParts) do
          if part == "menu" then
            sawMenu = true
          elseif part == "buttonset_item_active" then
            sawActive = true
          end
        end
        assert(sawMenu and sawActive)

        -- Hovering inside flyout padding consumes mousemove without leaking to glyph viewport.
        assert(rail:handleMouseMove({ x = rail.flyoutRect.x + 1, y = rail.flyoutRect.y + 1 }))

        -- Clicking a repeatable stamp transform inside the flyout keeps the flyout open
        -- and preserves both left-click ("both") and right-click (RIGHT) targets.
        local rotateBtn = rail.flyoutItems[1]
        assert(rotateBtn.id == "rotateCounterclockwise")
        assert(rail:handleMouseDown({
          x = rotateBtn.x + 4,
          y = rotateBtn.y + 4,
          button = MouseButton.LEFT,
        }))
        assert(rail:handleMouseUp({
          x = rotateBtn.x + 4,
          y = rotateBtn.y + 4,
          button = MouseButton.LEFT,
        }))
        assert(ran[#ran].id == "rotateCounterclockwise" and ran[#ran].target == "both")
        assert(rail:isOverflowOpen())

        assert(rail:handleMouseDown({
          x = rotateBtn.x + 4,
          y = rotateBtn.y + 4,
          button = MouseButton.RIGHT,
        }))
        assert(rail:handleMouseUp({
          x = rotateBtn.x + 4,
          y = rotateBtn.y + 4,
          button = MouseButton.RIGHT,
        }))
        assert(ran[#ran].id == "rotateCounterclockwise" and ran[#ran].target == MouseButton.RIGHT)
        assert(rail:isOverflowOpen())

        -- Wheel over flyout is consumed; wheel outside closes flyout and lets grid scroll.
        assert(rail:handleWheel({ x = rail.flyoutRect.x + 4, y = rail.flyoutRect.y + 4 }))
        assert(rail:isOverflowOpen())
        assert(not rail:handleWheel({ x = 10, y = 10 }))
        assert(not rail:isOverflowOpen())

        -- Re-open and click Settings inside flyout: executes and auto-closes flyout.
        assert(
          rail:handleMouseDown({ x = moreBtn.x + 4, y = moreBtn.y + 4, button = MouseButton.LEFT })
        )
        assert(
          rail:handleMouseUp({ x = moreBtn.x + 4, y = moreBtn.y + 4, button = MouseButton.LEFT })
        )
        assert(rail:isOverflowOpen())
        local settingsBtn = rail.flyoutItems[#rail.flyoutItems]
        assert(settingsBtn.id == "settings")
        assert(rail:handleMouseDown({
          x = settingsBtn.x + 4,
          y = settingsBtn.y + 4,
          button = MouseButton.LEFT,
        }))
        assert(rail:handleMouseUp({
          x = settingsBtn.x + 4,
          y = settingsBtn.y + 4,
          button = MouseButton.LEFT,
        }))
        assert(ran[#ran].kind == "settings")
        assert(not rail:isOverflowOpen())

        -- Re-open and click outside flyout: dismisses and consumes click.
        assert(
          rail:handleMouseDown({ x = moreBtn.x + 4, y = moreBtn.y + 4, button = MouseButton.LEFT })
        )
        assert(
          rail:handleMouseUp({ x = moreBtn.x + 4, y = moreBtn.y + 4, button = MouseButton.LEFT })
        )
        assert(rail:isOverflowOpen())
        assert(rail:handleMouseDown({ x = 10, y = 10, button = MouseButton.LEFT }))
        assert(not rail:isOverflowOpen())
        -- Subsequent outside click is NOT consumed.
        assert(not rail:handleMouseDown({ x = 10, y = 10, button = MouseButton.LEFT }))

        -- Re-open and press Escape: closes flyout and stops propagation.
        assert(
          rail:handleMouseDown({ x = moreBtn.x + 4, y = moreBtn.y + 4, button = MouseButton.LEFT })
        )
        assert(
          rail:handleMouseUp({ x = moreBtn.x + 4, y = moreBtn.y + 4, button = MouseButton.LEFT })
        )
        local stopped = false
        assert(rail:handleKeyDown({
          code = "Escape",
          stopPropagation = function()
            stopped = true
          end,
        }))
        assert(stopped and not rail:isOverflowOpen())

        -- Re-open and click a visible main-rail button: closes flyout AND runs the button.
        assert(
          rail:handleMouseDown({ x = moreBtn.x + 4, y = moreBtn.y + 4, button = MouseButton.LEFT })
        )
        assert(
          rail:handleMouseUp({ x = moreBtn.x + 4, y = moreBtn.y + 4, button = MouseButton.LEFT })
        )
        local targetBtn = rail.items[1]
        assert(rail:handleMouseDown({
          x = targetBtn.x + 4,
          y = targetBtn.y + 4,
          button = MouseButton.LEFT,
        }))
        assert(not rail:isOverflowOpen())
        assert(rail:handleMouseUp({
          x = targetBtn.x + 4,
          y = targetBtn.y + 4,
          button = MouseButton.LEFT,
        }))
        assert(targetMode == "primary")

        -- Resizing taller than COMPACT_HEIGHT automatically closes an open flyout.
        assert(
          rail:handleMouseDown({ x = moreBtn.x + 4, y = moreBtn.y + 4, button = MouseButton.LEFT })
        )
        assert(
          rail:handleMouseUp({ x = moreBtn.x + 4, y = moreBtn.y + 4, button = MouseButton.LEFT })
        )
        assert(rail:isOverflowOpen())
        rail:paint(
          gc,
          { x = 188, y = 0, width = 18, height = 220 },
          { x = 0, y = 0, width = 206, height = 220 }
        )
        assert(not rail:isOverflowOpen())
        assert(#rail.overflowDefs == 0)
        assert(repaints > 0)
      end)
      MouseButton, Rectangle = previousMouseButton, previousRectangle
      if not ok then
        error(err)
      end
    end
  )

  test("scrollbar drag continues smoothly and clears on release over the tool rail", function()
    local previousApp, previousMouseButton, previousRectangle = app, MouseButton, Rectangle
    app = {
      pixelColor = { TILE_XFLIP = 1, TILE_YFLIP = 2, TILE_DFLIP = 4 },
      fs = {
        filePath = require("tests.pure.filesystem").filePath,
        joinPath = require("tests.pure.filesystem").joinPath,
      },
    }
    MouseButton = { LEFT = 1, RIGHT = 2 }
    Rectangle = makeRect
    local ok, err = pcall(function()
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
      local gc = {
        theme = {
          color = {
            window_face = { red = 44, green = 44, blue = 48, alpha = 255 },
            editor_face = { red = 32, green = 33, blue = 37, alpha = 255 },
            button_normal_text = { red = 212, green = 214, blue = 220, alpha = 255 },
            button_hot_text = { red = 255, green = 255, blue = 255, alpha = 255 },
            button_selected_text = { red = 255, green = 255, blue = 255, alpha = 255 },
            disabled = { red = 32, green = 33, blue = 37, alpha = 255 },
          },
        },
        save = function() end,
        beginPath = function() end,
        rect = function() end,
        clip = function() end,
        restore = function() end,
        drawThemeRect = function() end,
        fillRect = function() end,
      }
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
    app, MouseButton, Rectangle = previousApp, previousMouseButton, previousRectangle
    if not ok then
      error(err)
    end
  end)

  test(
    "recent history migrates legacy lists, deduplicates drawn stamps, and projects all 4 modes",
    function()
      local previousApp = app
      local X, Y, D = 0x10000000, 0x20000000, 0x40000000
      app = {
        pixelColor = { TILE_XFLIP = X, TILE_YFLIP = Y, TILE_DFLIP = D },
      }
      local ok, err = pcall(function()
        local Transforms = require("src.document.transforms")
        local RecentHistory = require("src.core.recent_history")
        for bits = 0, 7 do
          assert(Transforms.toBits(Transforms.fromBits(bits)) == bits)
        end

        -- Legacy string[] preferences migrate cleanly.
        local legacyPrefs = { recent = { "B", "A", "B", "" } }
        local migrated = RecentHistory.read(legacyPrefs)
        assert(#migrated == 2 and migrated[1].glyph == "B" and migrated[2].glyph == "A")
        assert(migrated[1].flags == 0 and migrated[1].fg == nil and migrated[1].bg == nil)

        -- Recording drawn stamps keeps MRU order and deduplicates equivalent transparent colors.
        local prefs = {}
        local r180 = { glyph = "A", flags = X | Y, fg = "#ffffffff", bg = "#00000000" }
        local r0 = { glyph = "A", flags = 0, fg = "#ffffffff", bg = "#00000000" }
        local redA = { glyph = "A", flags = 0, fg = "#ff0000ff", bg = "#ffffff00" }
        local redADup = { glyph = "A", flags = 0, fg = "#ff0000ff", bg = "#00000000" }
        RecentHistory.record(prefs, r180)
        RecentHistory.record(prefs, r0)
        RecentHistory.record(prefs, redA)
        RecentHistory.record(prefs, redADup)
        local raw = RecentHistory.read(prefs)
        assert(#raw == 3)

        -- Project across all 4 modes.
        local charOnly = RecentHistory.project(raw, { orientation = false, colors = false })
        assert(#charOnly == 1 and charOnly[1].glyph == "A" and charOnly[1].flags == nil)

        local orientOnly = RecentHistory.project(raw, { orientation = true, colors = false })
        assert(#orientOnly == 2 and orientOnly[1].flags == 0 and orientOnly[2].flags == (X | Y))
        assert(orientOnly[1].fg == nil and orientOnly[1].bg == nil)

        local colorOnly = RecentHistory.project(raw, { orientation = false, colors = true })
        assert(
          #colorOnly == 2 and colorOnly[1].fg == "#ff0000ff" and colorOnly[2].fg == "#ffffffff"
        )
        assert(colorOnly[1].flags == nil)

        local full = RecentHistory.project(raw, { orientation = true, colors = true })
        assert(#full == 3)
        assert(full[1].fg == "#ff0000ff" and full[1].bg == "#00000000" and full[1].flags == 0)
        assert(full[2].fg == "#ffffffff" and full[2].flags == 0)
        assert(full[3].fg == "#ffffffff" and full[3].flags == (X | Y))

        -- Clear wipes both rich JSON and legacy array.
        RecentHistory.clear(prefs)
        assert(#RecentHistory.read(prefs) == 0 and #prefs.recent == 0)
      end)
      app = previousApp
      if not ok then
        error(err)
      end
    end
  )

  test(
    "used glyph projection and glyph browser support all 4 awareness modes and hover badges",
    function()
      local previousApp, previousMouseButton, previousRectangle = app, MouseButton, Rectangle
      local X, Y, D = 0x10000000, 0x20000000, 0x40000000
      app = {
        pixelColor = { TILE_XFLIP = X, TILE_YFLIP = Y, TILE_DFLIP = D },
      }
      MouseButton = { LEFT = 1, RIGHT = 2 }
      Rectangle = makeRect
      local ok, err = pcall(function()
        local UsedGlyphs = require("src.document.used_glyphs")
        local GlyphBrowser = require("src.ui.glyph_browser")
        local Profile = require("src.document.profile")
        local Transforms = require("src.document.transforms")
        local origColorize, origRenderMask = Profile.colorize, Transforms.renderMask
        local colorizedCalls = {}
        rawset(Profile, "colorize", function(mask, fg, bg)
          colorizedCalls[#colorizedCalls + 1] = { fg = fg, bg = bg }
          return { width = mask.width, height = mask.height, fg = fg, bg = bg }
        end)
        rawset(Transforms, "renderMask", function(mask)
          return mask
        end)

        local okInner, errInner = pcall(function()
          local scan = {
            invalid = 0,
            entries = {
              {
                glyph = "A",
                flags = 0,
                count = 5,
                colors = {
                  c1 = { foregroundRGBA = "#ffffffff", backgroundRGBA = "#ffffff00", count = 2 },
                  c2 = { foregroundRGBA = "#ffffffff", backgroundRGBA = "#00000000", count = 1 },
                  c3 = { foregroundRGBA = "#ff0000ff", backgroundRGBA = "#000000ff", count = 2 },
                },
              },
              {
                glyph = "A",
                flags = D | X,
                count = 4,
                colors = {
                  c1 = { foregroundRGBA = "#ffffffff", backgroundRGBA = "#00000000", count = 4 },
                },
              },
            },
          }

          local charOnly = UsedGlyphs.project(scan, { orientation = false, colors = false })
          assert(#charOnly.entries == 1 and charOnly.entries[1].count == 9)
          assert(charOnly.entries[1].flags == nil and charOnly.entries[1].fg == nil)

          local orientOnly = UsedGlyphs.project(scan, { orientation = true, colors = false })
          assert(#orientOnly.entries == 2 and orientOnly.entries[1].count == 5)
          assert(orientOnly.entries[2].flags == (D | X) and orientOnly.entries[2].count == 4)

          local colorOnly = UsedGlyphs.project(scan, { orientation = false, colors = true })
          assert(#colorOnly.entries == 2)
          -- White on transparent (#ffffff00 + #00000000 across both orientations) = 2 + 1 + 4 = 7.
          assert(
            colorOnly.entries[1].fg == "#ffffffff"
              and colorOnly.entries[1].bg == "#00000000"
              and colorOnly.entries[1].count == 7
              and colorOnly.entries[1].flags == nil
          )
          assert(
            colorOnly.entries[2].fg == "#ff0000ff"
              and colorOnly.entries[2].bg == "#000000ff"
              and colorOnly.entries[2].count == 2
          )

          local full = UsedGlyphs.project(scan, { orientation = true, colors = true })
          assert(#full.entries == 3)
          assert(full.entries[1].flags == (D | X) and full.entries[1].count == 4)
          assert(
            full.entries[2].flags == 0
              and full.entries[2].fg == "#ffffffff"
              and full.entries[2].bg == "#00000000"
              and full.entries[2].count == 3
          )
          assert(
            full.entries[3].flags == 0
              and full.entries[3].fg == "#ff0000ff"
              and full.entries[3].count == 2
          )

          -- GlyphBrowser renders per-item colors, routes full click metadata, and formats hover badges.
          local selected, tips = {}, {}
          local browser = GlyphBrowser.new({
            gridCellSize = 20,
            changed = function() end,
            select = function(glyph, button, flags, fg, bg)
              selected[#selected + 1] =
                { glyph = glyph, button = button, flags = flags, fg = fg, bg = bg }
            end,
            tooltip = function(msg)
              tips[#tips + 1] = msg
            end,
          })
          browser:setProfile({
            profile = { name = "TestFont" },
            supportedOrder = { "A" },
            missingOrder = {},
            glyphs = {
              A = { meta = {}, tile = { image = { width = 8, height = 8 } } },
            },
          })
          browser:setUsed(scan, nil, nil, { orientation = true, colors = true })
          browser:setQuery("", "All characters")
          local paintedTexts, selections = {}, {}
          local origSel = Theme.glyphSelection
          rawset(Theme, "glyphSelection", function(_, x, _, _, primary, secondary)
            selections[#selections + 1] = { x = x, primary = primary, secondary = secondary }
          end)
          local gc = {
            theme = {
              color = {
                window_face = { red = 44, green = 44, blue = 48, alpha = 255 },
                editor_face = { red = 32, green = 33, blue = 37, alpha = 255 },
                text = { red = 220, green = 220, blue = 220, alpha = 255 },
                selected = { red = 240, green = 200, blue = 90, alpha = 255 },
                disabled = { red = 90, green = 90, blue = 90, alpha = 255 },
              },
            },
            drawThemeRect = function() end,
            fillRect = function() end,
            drawImage = function() end,
            fillText = function(_, text)
              paintedTexts[#paintedTexts + 1] = text
            end,
            measureText = function(_, text)
              return { width = #text * 4, height = 8 }
            end,
          }
          browser:paint({ context = gc }, {
            glyph = "A",
            bgGlyph = "A",
            fg = "#ffffffff",
            bg = "#ffffff00",
            secondaryFg = "#ff0000ff",
            secondaryBg = "#000000ff",
            flags = 0,
            bgFlags = 0,
          }, { x = 0, y = 0, width = 184, height = 200 })
          rawset(Theme, "glyphSelection", origSel)

          -- Only cell 2 matches primary (white/transparent @ 0 deg); only cell 3 matches secondary (red/black @ 0 deg).
          assert(#selections == 3)
          assert(selections[1].primary == false and selections[1].secondary == false)
          assert(selections[2].primary == true and selections[2].secondary == false)
          assert(selections[3].primary == false and selections[3].secondary == true)

          -- Hovering cell 1 (90 deg, 4 cells) includes the orientation badge in tooltip and footer info.
          local grid = browser:geometry()
          browser:handleMouseMove({ x = grid.x + 2, y = grid.y + 2 })
          assert(tips[#tips]:find("90°", 1, true) and tips[#tips]:find("4 cells", 1, true))
          local footerInfo = browser:information({ glyph = "A", flags = 0, bgFlags = 0 })
          assert(footerInfo:find("90°", 1, true) and footerInfo:find("4 cells", 1, true))

          -- Clicking cell 3 routes exact glyph, flags, fg, and bg.
          browser:handleMouseDown({ x = grid.x + 42, y = grid.y + 2, button = MouseButton.RIGHT })
          assert(
            selected[#selected].glyph == "A"
              and selected[#selected].button == MouseButton.RIGHT
              and selected[#selected].flags == 0
              and selected[#selected].fg == "#ff0000ff"
              and selected[#selected].bg == "#000000ff"
          )

          -- Color-aware previews remain cached when active drawing colors change.
          local countBefore = #colorizedCalls
          browser:paint({ context = gc }, {
            glyph = "A",
            bgGlyph = "A",
            fg = "#00ff00ff",
            bg = "#0000ffff",
            flags = 0,
            bgFlags = 0,
          }, { x = 0, y = 0, width = 184, height = 200 })
          -- Only the 2 footer swatches should recolor; the 3 grid cell previews stay cached.
          assert(#colorizedCalls - countBefore <= 2)

          -- Hovering an oriented Recently used entry also reports its orientation badge via information().
          browser:setUsed(nil, nil)
          browser:setRecent(
            { { glyph = "A", flags = D | X, fg = "#ffffffff", bg = "#00000000" } },
            nil,
            { orientation = true, colors = false }
          )
          browser:setQuery("", "All characters")
          browser:layout(184, 200)
          local recentGrid = browser:geometry()
          browser:handleMouseMove({ x = recentGrid.x + 2, y = recentGrid.y + 2 })
          local recentInfo = browser:information({ glyph = "A", flags = 0, bgFlags = 0 })
          assert(recentInfo:find("90°", 1, true))
        end)
        rawset(Profile, "colorize", origColorize)
        rawset(Transforms, "renderMask", origRenderMask)
        if not okInner then
          error(errInner)
        end
      end)
      app, MouseButton, Rectangle = previousApp, previousMouseButton, previousRectangle
      if not ok then
        error(err)
      end
    end
  )

  test(
    "drawing canvas change records active ellipse stamp and ignores unrelated tiles at release position",
    function()
      local previousApp, previousMouseButton, previousColorMode = app, MouseButton, ColorMode
      local X, Y, D = 0x10000000, 0x20000000, 0x40000000
      MouseButton = { LEFT = 1, RIGHT = 2 }
      ColorMode = { TILEMAP = 4 }
      app = {
        pixelColor = {
          TILE_XFLIP = X,
          TILE_YFLIP = Y,
          TILE_DFLIP = D,
          tileI = function(v)
            return v
          end,
        },
      }
      local ok, err = pcall(function()
        local Drawing = require("src.session.drawing")
        local Model = require("src.document.model")
        local Profile = require("src.document.profile")
        local origTextLayer, origGeometry, origDecode, origInvalidate =
          Model.textLayer, Model.geometry, Profile.decode, Profile.invalidate

        local okInner, errInner = pcall(function()
          local pixelAtOrigin = 0
          local changeHandler
          local sprite = {
            isValid = true,
            events = {
              on = function(_, name, fn)
                if name == "change" then
                  changeHandler = fn
                end
                return name
              end,
              off = function() end,
            },
          }
          local layer = {
            id = 1,
            sprite = sprite,
            cel = function()
              return {
                position = { x = 0, y = 0 },
                image = {
                  colorMode = ColorMode.TILEMAP,
                  width = 4,
                  height = 4,
                  getPixel = function(_, x, y)
                    return (x == 0 and y == 0) and pixelAtOrigin or 0
                  end,
                },
              }
            end,
          }
          local tileMeta = {
            [1] = { glyphKey = "A", foregroundRGBA = "#ffffffff", backgroundRGBA = "#000000ff" },
            [2] = { glyphKey = "B", foregroundRGBA = "#00ff00ff", backgroundRGBA = "#001122ff" },
            [3] = { glyphKey = "C", foregroundRGBA = "#ff0000ff", backgroundRGBA = "#330000ff" },
          }
          rawset(Model, "textLayer", function(s, l)
            return s == sprite and l == layer
          end)
          rawset(Model, "geometry", function()
            return { cellWidth = 8, cellHeight = 8, originX = 0, originY = 0 }
          end)
          rawset(Profile, "decode", function(_, value)
            return tileMeta[value], 0
          end)
          rawset(Profile, "invalidate", function() end)

          app = {
            sprite = sprite,
            layer = layer,
            frame = 1,
            fgTile = 1,
            bgTile = 2,
            tool = { id = "ellipse" },
            editor = { sprite = sprite, spritePos = { x = 2, y = 2 } },
            pixelColor = {
              TILE_XFLIP = X,
              TILE_YFLIP = Y,
              TILE_DFLIP = D,
              tileI = function(v)
                return v
              end,
            },
          }

          local remembered = {}
          local session = Drawing.new({
            blocksDrawing = function()
              return false
            end,
            panelOpen = function()
              return true
            end,
            guard = function(fn)
              return fn
            end,
            changed = function() end,
            remember = function(entry)
              remembered[#remembered + 1] = entry
            end,
          })
          session:setImportedStamps("A", "B", { destination = "new" })
          session:bindSprite(sprite)
          assert(changeHandler ~= nil)

          -- 1. Ellipse release corner sits over existing unrelated glyph C -> records drawn A, not C.
          pixelAtOrigin = 3
          app.tool = { id = "ellipse" }
          changeHandler({})
          assert(#remembered == 1 and remembered[1].glyph == "A")

          -- 2. Filled ellipse release corner sits over existing glyph B (even matching bgTile) -> records A.
          remembered = {}
          pixelAtOrigin = 2
          app.tool = { id = "filled_ellipse" }
          changeHandler({})
          assert(#remembered == 1 and remembered[1].glyph == "A")

          -- 3. Pencil stroke ending on secondary bgTile (2) -> records exact secondary stamp B.
          remembered = {}
          pixelAtOrigin = 2
          app.tool = { id = "pencil" }
          changeHandler({})
          assert(
            #remembered == 1 and remembered[1].glyph == "B" and remembered[1].fg == "#00ff00ff"
          )

          -- 4. Pencil release over an unrelated tile (3, neither fgTile nor bgTile) -> records A, not C.
          remembered = {}
          pixelAtOrigin = 3
          app.tool = { id = "pencil" }
          changeHandler({})
          assert(#remembered == 1 and remembered[1].glyph == "A")

          -- 5. Pencil erase (empty tile 0 at release position) -> records nothing.
          remembered = {}
          pixelAtOrigin = 0
          app.tool = { id = "pencil" }
          changeHandler({})
          assert(#remembered == 0)
        end)

        rawset(Model, "textLayer", origTextLayer)
        rawset(Model, "geometry", origGeometry)
        rawset(Profile, "decode", origDecode)
        rawset(Profile, "invalidate", origInvalidate)
        if not okInner then
          error(errInner)
        end
      end)
      app, MouseButton, ColorMode = previousApp, previousMouseButton, previousColorMode
      if not ok then
        error(err)
      end
    end
  )
end
