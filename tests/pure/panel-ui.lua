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
end
