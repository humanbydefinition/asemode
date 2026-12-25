local GcFake = require("tests.pure.helpers.gc_fake")
local Sandbox = require("tests.pure.helpers.sandbox")

local function findItem(items, id)
  for _, item in ipairs(items) do
    if item.id == id then
      return item
    end
  end
  return nil
end

local function groupBounds(items, group)
  local first, last
  for _, item in ipairs(items) do
    if item.group == group then
      first = first or item
      last = item
    end
  end
  return first, last
end

local function groupRuns(defs)
  local runs = {}
  for _, def in ipairs(defs) do
    local lastRun = runs[#runs]
    if lastRun and lastRun.group == def.group then
      lastRun.count = lastRun.count + 1
    else
      runs[#runs + 1] = { group = def.group, count = 1 }
    end
  end
  return runs
end

return function(test)
  local Icons = require("src.ui.icons")
  local ToolRail = require("src.ui.tool_rail")

  test("icon library defines tight bitmaps fitting inside rail buttons", function()
    local names = {
      "targetPrimary",
      "targetBoth",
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
      "moreTools",
    }
    for _, name in ipairs(names) do
      local rows = Icons.bitmap(name)
      local w, h = Icons.size(name)
      assert(rows and w and h and w > 0 and h > 0, "missing bitmap for " .. name)
      assert(
        w <= ToolRail.BUTTON_SIZE and h <= ToolRail.BUTTON_SIZE,
        "icon exceeds button: " .. name
      )
      local minX, maxX, minY, maxY = w + 1, 0, h + 1, 0
      for y, row in ipairs(rows) do
        assert(#row == w, "inconsistent row width in " .. name)
        for x = 1, #row do
          if row:sub(x, x) ~= "." then
            minX, maxX = math.min(minX, x), math.max(maxX, x)
            minY, maxY = math.min(minY, y), math.max(maxY, y)
          end
        end
      end
      assert(
        minX == 1 and maxX == w and minY == 1 and maxY == h,
        "icon bitmap must have tight bounding box: " .. name
      )
    end
  end)

  test("tool rail routes clicks, target toggles, orientation resets, and hover cleanup", function()
    Sandbox.withEnv({
      hostDefaults = true,
    }, function()
      local targetMode = "primary"
      local flags = 0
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
            return false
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

      local function click(btn, button)
        assert(
          rail:handleMouseDown({ x = btn.x + 4, y = btn.y + 4, button = button or MouseButton.LEFT })
        )
        assert(
          rail:handleMouseUp({ x = btn.x + 4, y = btn.y + 4, button = button or MouseButton.LEFT })
        )
      end

      rail:paint(GcFake.new(), { x = 188, y = 0, width = 18, height = 220 })

      local targetBtn = assert(findItem(rail.items, "stampTarget"))
      assert(rail:handleMouseMove({ x = targetBtn.x + 4, y = targetBtn.y + 4 }))
      assert(#tips == 1 and #tips[1] > 0)
      click(targetBtn)
      assert(targetMode == "both")

      local swapBtn = assert(findItem(rail.items, "swapColors"))
      click(swapBtn, MouseButton.LEFT)
      assert(ran[#ran].id == "swapColors" and ran[#ran].target == "both")
      click(swapBtn, MouseButton.RIGHT)
      assert(ran[#ran].id == "swapColors" and ran[#ran].target == MouseButton.RIGHT)

      local resetBtn = assert(findItem(rail.items, "resetOrientation"))
      local countBefore = #ran
      click(resetBtn)
      assert(#ran == countBefore)

      flags = 1
      click(resetBtn)
      assert(#ran == countBefore + 1 and ran[#ran].id == "resetOrientation")

      click(assert(findItem(rail.items, "copySelection")))
      assert(ran[#ran].kind == "selection" and ran[#ran].id == "copySelection")

      local beforePaste = #ran
      click(assert(findItem(rail.items, "pasteSelection")))
      assert(#ran == beforePaste)

      click(assert(findItem(rail.items, "settings")))
      assert(ran[#ran].kind == "settings")

      assert(rail:clearHover())
      assert(not rail:clearHover())
      assert(repaints > 0)
    end)
  end)

  test(
    "tool rail preserves group spacing, compresses gaps, and collapses via Priority+ overflow",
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

      -- Full layout invariants at MIN_HEIGHT and taller workspaces.
      local itemsMin, overflowMin =
        ToolRail.layout({ x = 188, y = 0, width = 18, height = ToolRail.MIN_HEIGHT })
      assert(#itemsMin == #expectedOrder and #overflowMin == 0)
      assert(itemsMin[1].y == 0)
      assert(itemsMin[#itemsMin].id == "settings")
      assert(itemsMin[#itemsMin].y + itemsMin[#itemsMin].height == ToolRail.MIN_HEIGHT)
      for i, item in ipairs(itemsMin) do
        assert(item.width == ToolRail.BUTTON_SIZE)
        local nextItem = itemsMin[i + 1]
        if nextItem and nextItem.group == item.group then
          assert(item.clipBottom and nextItem.y == item.y + ToolRail.STACK_STEP)
        else
          assert(not item.clipBottom and item.height == ToolRail.BUTTON_SIZE)
        end
      end
      local _, stampEnd = groupBounds(itemsMin, "stamp")
      local selStart, selEnd = groupBounds(itemsMin, "selection")
      local settingsMin = assert(findItem(itemsMin, "settings"))
      assert(selStart.y >= stampEnd.y + stampEnd.height + ToolRail.MIN_MIDDLE_GAP)
      assert(settingsMin.y >= selEnd.y + selEnd.height + ToolRail.GROUP_GAP)

      local tallHeight = ToolRail.MIN_HEIGHT + 120
      local itemsTall = ToolRail.layout({ x = 340, y = 0, width = 18, height = tallHeight })
      assert(itemsTall[1].x == 340 and itemsTall[1].y == 0)
      assert(itemsTall[#itemsTall].y + itemsTall[#itemsTall].height == tallHeight)
      local selTall = groupBounds(itemsTall, "selection")
      assert(selTall.y > selStart.y)

      -- Smooth monotonic gap compression between COMPACT_HEIGHT and MIN_HEIGHT.
      local prevTopGap, prevMidGap, prevBotGap = 0, 0, 0
      for h = ToolRail.COMPACT_HEIGHT, ToolRail.MIN_HEIGHT do
        local items, overflow = ToolRail.layout({ x = 188, y = 0, width = 18, height = h })
        assert(#items == #expectedOrder and #overflow == 0, "all items must fit at height " .. h)
        assert(items[1].y == 0 and items[#items].y + items[#items].height == h)
        local tEnd = select(2, groupBounds(items, "target"))
        local stStart, stEnd = groupBounds(items, "stamp")
        local slStart, slEnd = groupBounds(items, "selection")
        local setStart = groupBounds(items, "settings")
        local topGap = stStart.y - (tEnd.y + tEnd.height)
        local midGap = slStart.y - (stEnd.y + stEnd.height)
        local botGap = setStart.y - (slEnd.y + slEnd.height)
        assert(topGap >= prevTopGap and midGap >= prevMidGap and botGap >= prevBotGap)
        prevTopGap, prevMidGap, prevBotGap = topGap, midGap, botGap
      end

      -- Below COMPACT_HEIGHT, Priority+ overflow preserves exact order and never clips.
      for _, h in ipairs({ ToolRail.COMPACT_HEIGHT - 1, 170, 140, 120, 100, 70, 38, 24, 18, 12 }) do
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
        if #items >= 2 then
          local lastVisible = items[#items - 1]
          assert(not lastVisible.clipBottom and lastVisible.height == ToolRail.BUTTON_SIZE)
          assert(lastVisible.y + lastVisible.height + ToolRail.COMPACT_GAP <= trigger.y)
        end
      end

      -- Flyout keeps single-row group spacing when wide, wraps in narrow canvases, and keeps
      -- whole groups together whenever a group fits on one row.
      local wideItems, wideOverflow =
        ToolRail.layout({ x = 300, y = 0, width = 18, height = ToolRail.COMPACT_HEIGHT - 40 })
      local wideRect, wideFlyout = ToolRail.layoutFlyout(
        wideOverflow,
        wideItems[#wideItems],
        { x = 0, y = 0, width = 318, height = ToolRail.COMPACT_HEIGHT - 40 }
      )
      assert(wideRect and #wideFlyout == #wideOverflow)
      assert(wideRect.x + wideRect.width == 300 - ToolRail.FLYOUT_RAIL_GAP)
      assert(wideRect.y >= 0 and wideRect.y + wideRect.height <= ToolRail.COMPACT_HEIGHT - 40)
      for i = 2, #wideFlyout do
        local prev, curr = wideFlyout[i - 1], wideFlyout[i]
        assert(curr.y == prev.y)
        local expectedGap = prev.group == curr.group and 0 or ToolRail.FLYOUT_GROUP_GAP
        assert(curr.x == prev.x + ToolRail.BUTTON_SIZE + expectedGap)
      end

      for _, width in ipairs({ 100, 148, 180 }) do
        local h = ToolRail.BUTTON_SIZE * 2
        local items, overflow = ToolRail.layout({ x = width, y = 0, width = 18, height = h })
        local canvasWidth = width + ToolRail.WIDTH
        local flyRect, flyItems = ToolRail.layoutFlyout(
          overflow,
          items[#items],
          { x = 0, y = 0, width = canvasWidth, height = 80 }
        )
        assert(flyRect and #flyItems == #overflow)
        assert(flyRect.x >= 0 and flyRect.x + flyRect.width <= width)
        local maxRowWidth = math.max(
          ToolRail.BUTTON_SIZE,
          width - ToolRail.FLYOUT_RAIL_GAP - 2 * ToolRail.FLYOUT_PAD_X
        )
        local runs = groupRuns(overflow)
        local cursor = 1
        for _, run in ipairs(runs) do
          local runWidth = run.count * ToolRail.BUTTON_SIZE
          if runWidth <= maxRowWidth then
            local rowY = flyItems[cursor].y
            for j = cursor, cursor + run.count - 1 do
              assert(flyItems[j].y == rowY, "group " .. run.group .. " split across rows")
            end
          end
          cursor = cursor + run.count
        end
        if maxRowWidth < #overflow * ToolRail.BUTTON_SIZE then
          assert(flyItems[#flyItems].y > flyItems[1].y)
        end
      end
    end
  )

  test(
    "tool rail overflow flyout handles clicks, right-clicks, dismissal, escape, wheel, and resize",
    function()
      Sandbox.withEnv({
        hostDefaults = true,
        reload = { "src.ui.glyph_browser" },
      }, function()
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

        local function click(btn, button)
          assert(rail:handleMouseDown({
            x = btn.x + 4,
            y = btn.y + 4,
            button = button or MouseButton.LEFT,
          }))
          assert(rail:handleMouseUp({
            x = btn.x + 4,
            y = btn.y + 4,
            button = button or MouseButton.LEFT,
          }))
        end

        local gc = GcFake.new()
        local railRect = { x = 188, y = 0, width = 18, height = 100 }
        local canvasRect = { x = 0, y = 0, width = 206, height = 100 }
        rail:paint(gc, railRect, canvasRect)
        assert(not rail:isOverflowOpen())

        local moreBtn = assert(findItem(rail.items, "moreTools"))
        assert(rail:handleMouseMove({ x = moreBtn.x + 4, y = moreBtn.y + 4 }))
        assert(#tips > 0 and #tips[#tips] > 0)
        click(moreBtn)
        assert(rail:isOverflowOpen())
        assert(rail.flyoutRect ~= nil and #rail.flyoutItems == #rail.overflowDefs)

        rail:paint(gc, railRect, canvasRect)
        assert(rail:handleMouseMove({ x = rail.flyoutRect.x + 1, y = rail.flyoutRect.y + 1 }))

        -- Clicking a repeatable stamp transform inside the flyout keeps it open and preserves
        -- left-click ("both") and right-click (RIGHT) targets.
        local stampBtn = assert(rail.flyoutItems[1])
        assert(stampBtn.kind == "stamp")
        click(stampBtn, MouseButton.LEFT)
        assert(ran[#ran].id == stampBtn.id and ran[#ran].target == "both")
        assert(rail:isOverflowOpen())

        click(stampBtn, MouseButton.RIGHT)
        assert(ran[#ran].id == stampBtn.id and ran[#ran].target == MouseButton.RIGHT)
        assert(rail:isOverflowOpen())

        -- Wheel over flyout is consumed; wheel outside closes flyout and lets grid scroll.
        assert(rail:handleWheel({ x = rail.flyoutRect.x + 4, y = rail.flyoutRect.y + 4 }))
        assert(rail:isOverflowOpen())
        assert(not rail:handleWheel({ x = 10, y = 10 }))
        assert(not rail:isOverflowOpen())

        -- Re-open and click Settings inside flyout: executes and auto-closes flyout.
        click(moreBtn)
        assert(rail:isOverflowOpen())
        click(assert(findItem(rail.flyoutItems, "settings")))
        assert(ran[#ran].kind == "settings")
        assert(not rail:isOverflowOpen())

        -- Re-open and click outside flyout: dismisses and consumes click.
        click(moreBtn)
        assert(rail:isOverflowOpen())
        assert(rail:handleMouseDown({ x = 10, y = 10, button = MouseButton.LEFT }))
        assert(not rail:isOverflowOpen())
        assert(not rail:handleMouseDown({ x = 10, y = 10, button = MouseButton.LEFT }))

        -- Re-open and press Escape: closes flyout and stops propagation.
        click(moreBtn)
        local stopped = false
        assert(rail:handleKeyDown({
          code = "Escape",
          stopPropagation = function()
            stopped = true
          end,
        }))
        assert(stopped and not rail:isOverflowOpen())

        -- Re-open and click a visible main-rail button: closes flyout AND runs the button.
        click(moreBtn)
        local targetBtn = assert(findItem(rail.items, "stampTarget"))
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
        click(moreBtn)
        assert(rail:isOverflowOpen())
        rail:paint(
          gc,
          { x = 188, y = 0, width = 18, height = ToolRail.MIN_HEIGHT + 20 },
          { x = 0, y = 0, width = 206, height = ToolRail.MIN_HEIGHT + 20 }
        )
        assert(not rail:isOverflowOpen())
        assert(#rail.overflowDefs == 0)
        assert(repaints > 0)
      end)
    end
  )
end
