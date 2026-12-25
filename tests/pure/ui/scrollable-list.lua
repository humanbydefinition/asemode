return function(test)
  local ScrollableList = require("src.ui.scrollable_list")

  test("ScrollableList computes scrollbar geometry and handles drag, wheel, and keys", function()
    local list = ScrollableList.new({ rowHeight = 18, wheelStep = 2, defaultPage = 5 })
    local rect = { x = 0, y = 0, width = 160, height = 100 }
    -- innerH = 90 -> 5 visible rows out of 20 items -> maxScroll = 15
    local layout = list:computeLayout(rect, 20)
    assert(layout.visibleRows == 5 and layout.maxScroll == 15)
    assert(layout.track ~= nil and layout.thumb ~= nil and layout.travel > 0)

    -- Wheel scrolls down by wheelStep and clamps at bounds
    assert(list:handleWheel({ deltaY = 1 }, 20))
    assert(list.scroll == 2)
    assert(list:handleWheel({ deltaY = -1 }, 20))
    assert(list.scroll == 0)
    assert(not list:handleWheel({ deltaY = -1 }, 20))

    -- Hit-testing resolves visible rows accurately
    assert(list:hitRow(layout.rowX + 4, layout.rowY + 2, 20) == 1)
    assert(list:hitRow(layout.rowX + 4, layout.rowY + 18 + 2, 20) == 2)
    assert(list:hitRow(layout.track.x + 1, layout.track.y + 1, 20) == nil)

    -- Clicking thumb starts drag, dragging updates scroll, mouseup ends drag
    local kind = list:handleMouseDown({ x = layout.thumb.x + 2, y = layout.thumb.y + 2 }, 20)
    assert(kind == "scrollbar" and list.dragging)
    local moved, draggingNow =
      list:handleMouseMove({ x = layout.thumb.x + 2, y = layout.track.y + layout.track.height }, 20)
    assert(moved and draggingNow and list.scroll == 15)
    assert(list:handleMouseUp() and not list.dragging)

    -- Clicking a row returns "row" + 1-based index
    list:computeLayout(rect, 20)
    local rowKind, idx = list:handleMouseDown({ x = layout.rowX + 10, y = layout.rowY + 1 }, 20)
    assert(rowKind == "row" and idx == 16)

    -- Keyboard navigation respects bounds and page size
    local handled, nextIdx = list:handleKeyDown({ code = "Home" }, 20, 16)
    assert(handled and nextIdx == 1)
    handled, nextIdx = list:handleKeyDown({ code = "PageDown" }, 20, 1)
    assert(handled and nextIdx == 6)
    handled, nextIdx = list:handleKeyDown({ code = "End" }, 20, 6)
    assert(handled and nextIdx == 20)

    -- ensureVisible keeps selection in viewport
    list:ensureVisible(1, 20)
    assert(list.scroll == 0)
    list:ensureVisible(20, 20)
    assert(list.scroll == 15)
  end)

  test("ScrollableList supports read-only dynamic-height lists", function()
    local list = ScrollableList.new({ selectable = false, wheelStep = 2 })
    local rect = { x = 0, y = 20, width = 200, height = 80 }
    local layout = list:computeLayout(rect, 15, 14, { minInnerOne = true })
    assert(layout.visibleRows == 5 and layout.maxScroll == 10)
    assert(list:hitRow(10, 30, 15) == nil)
    assert(list:handleKeyDown({ code = "PageDown" }, 15))
    assert(list.scroll == 5)
    assert(list:handleKeyDown({ code = "End" }, 15))
    assert(list.scroll == 10)
    assert(list:handleKeyDown({ code = "Home" }, 15))
    assert(list.scroll == 0)
  end)
end
