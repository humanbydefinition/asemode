local GcFake = require("tests.pure.helpers.gc_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

local FontBrowser = require("src.ui.font_browser")

local function newGc(width, height)
  return GcFake.new({ width = width, height = height, charWidth = 6, charHeight = 8 })
end

return function(test)
  test("font browser keeps visible selection in view across layout changes", function()
    local entries = {}
    for i = 1, 12 do
      entries[i] = { id = tostring(i), kind = "user", name = tostring(i) }
    end
    for _, initialHeight in ipairs({ 120, 138 }) do
      local browser = FontBrowser.new({})
      browser:setEntries(entries, entries[12])
      browser:computeLayout(326, initialHeight)
      browser:select(entries[12])
      browser:computeLayout(326, initialHeight + 36)
      local layout = browser:computeLayout(326, initialHeight)
      assert(browser.scroll + layout.visibleRows >= 12, "selected row must remain visible")
      browser.scroll = 0
      browser:computeLayout(326, initialHeight - 18)
      assert(browser.scroll == 0, "resizing must preserve deliberate scrolling away from selection")
    end
  end)

  test("clicking items preserves the list position during layout changes", function()
    for _, height in ipairs({ 120, 138 }) do
      local entries = {}
      for i = 1, 12 do
        entries[i] = { id = tostring(i), kind = "user", name = tostring(i) }
      end
      local browser
      browser = FontBrowser.new({
        onSelect = function()
          browser:computeLayout(326, height + 18)
          browser:computeLayout(326, height)
        end,
      })
      browser:setEntries(entries, entries[12])
      local layout = browser:computeLayout(326, height)
      local scroll = browser.scroll
      local row = 11 - scroll - 1
      assert(browser:handleMouseDown({ x = 10, y = layout.rowY + row * 18 + 2 }))
      assert(browser:selected().id == "11")
      browser:computeLayout(326, height)
      assert(browser.scroll == scroll, "selection must preserve the list position")
    end
  end)

  test("font browser filters, searches, navigates by keyboard, and activates links", function()
    Sandbox.withEnv({ globals = { Rectangle = Host.Rectangle } }, function()
      local selectedEvents, openedLinks = {}, {}
      local entries = {
        {
          id = "atascii",
          kind = "bundled",
          assetKind = "sfnt",
          name = "ATASCII",
          label = "ATASCII",
          file = "atascii.ttf",
          author = "Damian Vila",
          authorUrl = "https://example.com/author",
          sourceUrl = "https://example.com/source",
        },
        {
          id = "unscii-8",
          kind = "bundled",
          assetKind = "sfnt",
          name = "unscii-8",
          label = "unscii-8",
          file = "unscii-8.otf",
          author = "Viznut",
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
          sourceUrl = "https://example.com/ursa",
        },
        {
          id = "user-ts-abc",
          kind = "user",
          assetKind = "tileset",
          name = "Kenney 1-Bit",
          label = "Kenney 1-Bit (Tileset · User)",
          tileWidth = 16,
          tileHeight = 16,
          tileCount = 512,
          defaultColorMode = "native",
          author = "Unknown",
        },
      }
      local library = {
        author = function(_, entry)
          return entry.author or "Unknown"
        end,
      }
      local browser = FontBrowser.new({
        library = library,
        geometry = { cellWidth = 8, cellHeight = 8 },
        onSelect = function(entry)
          selectedEvents[#selectedEvents + 1] = entry and entry.id or "none"
        end,
        onOpenLink = function(linkKey)
          openedLinks[#openedLinks + 1] = linkKey
        end,
      })
      browser:setEntries(entries, entries[1])
      assert(#browser.filtered == 4 and browser:selected().id == "atascii")

      -- Paint and verify layout & link buttons
      local gc = newGc(FontBrowser.WIDTH, FontBrowser.HEIGHT)
      browser:paint(gc)
      assert(browser.layout and #browser.layout.buttons == 2)
      local authorBtn = browser.layout.buttons[1]
      assert(browser:handleMouseDown({ x = authorBtn.x + 2, y = authorBtn.y + 2, button = 1 }))
      assert(browser:handleMouseUp({ x = authorBtn.x + 2, y = authorBtn.y + 2, button = 1 }))
      assert(#openedLinks == 1 and openedLinks[1] == "authorUrl")

      -- Keyboard navigation
      assert(browser:handleKeyDown({ code = "ArrowDown" }))
      assert(browser:selected().id == "unscii-8")
      assert(browser:handleKeyDown({ code = "End" }))
      assert(browser:selected().id == "user-ts-abc")
      assert(browser:handleKeyDown({ code = "Home" }))
      assert(browser:selected().id == "atascii")

      -- Filter to tilesets only
      browser:setFilter("tileset")
      assert(#browser.filtered == 2 and browser:selected().id == "ursafont-tileset")

      -- Search narrows by name or author
      browser:setFilter("all")
      browser:setSearch("viznut")
      assert(#browser.filtered == 1 and browser:selected().id == "unscii-8")
      browser:setSearch("")
      assert(#browser.filtered == 4)

      -- Wheel scrolling with small height
      local shortGc = newGc(FontBrowser.WIDTH, 60)
      browser:paint(shortGc)
      assert(browser.layout.scrollTrack ~= nil)
      assert(browser:handleWheel({ x = 20, y = 20, deltaY = 1 }))
      assert(browser.scroll > 0)

      -- Empty Tilesets filter paints non-empty guidance inside listRect.
      local fontsOnly = { entries[1], entries[2] }
      browser:setEntries(fontsOnly, fontsOnly[1])
      browser:setFilter("tileset")
      assert(#browser.filtered == 0 and browser:selected() == nil)
      local emptyGc = newGc(FontBrowser.WIDTH, FontBrowser.HEIGHT)
      browser:paint(emptyGc)
      local listRect = browser.layout.listRect
      local sawEmptyState = false
      for _, t in ipairs(emptyGc.texts) do
        if
          type(t.text) == "string"
          and t.text:match("%S")
          and t.x >= listRect.x
          and t.x < listRect.x + listRect.width
          and t.y >= listRect.y
          and t.y < listRect.y + listRect.height
        then
          sawEmptyState = true
          break
        end
      end
      assert(sawEmptyState, "expected non-empty empty-state text painted inside listRect")
    end)
  end)

  test(
    "font browser selected row renders closed right border and scrollbar thumb keeps bottom inset",
    function()
      Sandbox.withEnv({ globals = { Rectangle = Host.Rectangle } }, function()
        local entries = {}
        for i = 1, 14 do
          entries[i] = {
            id = "font-" .. tostring(i),
            kind = "bundled",
            assetKind = "sfnt",
            name = "Font " .. tostring(i),
            label = "Font " .. tostring(i),
            file = "font-" .. tostring(i) .. ".ttf",
            author = "Author",
          }
        end
        local browser = FontBrowser.new({
          library = {
            author = function(_, e)
              return e.author
            end,
          },
        })
        browser:setEntries(entries, entries[13])

        local gc = newGc(FontBrowser.WIDTH, FontBrowser.HEIGHT)
        browser:paint(gc)

        local layout = browser.layout
        assert(layout and layout.scrollTrack and layout.scrollThumb)

        -- Symmetric inset between row bounds, scrollbar track, and listRect edges.
        local pad = layout.rowX
        assert(pad > 0 and layout.rowY == pad and layout.scrollTrack.y == pad)
        assert(layout.scrollTrack.y + layout.scrollTrack.height == layout.listRect.height - pad)
        assert(layout.scrollTrack.x + layout.scrollTrack.width == layout.listRect.width - pad)

        -- Scroll to bottom: thumb must stay strictly above track bottom edge.
        browser.scroll = #entries - layout.visibleRows
        gc = newGc(FontBrowser.WIDTH, FontBrowser.HEIGHT)
        browser:paint(gc)
        layout = browser.layout
        local trackBottom = layout.scrollTrack.y + layout.scrollTrack.height
        local thumbBottom = layout.scrollThumb.y + layout.scrollThumb.height
        assert(
          thumbBottom < trackBottom,
          string.format("expected thumbBottom < %d, got %d", trackBottom, thumbBottom)
        )

        -- Selected row paints top, bottom, and right borders plus a left accent bar.
        local selectedRow = 13 - browser.scroll - 1
        local rowTop = layout.rowY + selectedRow * 18
        local rowBottom = rowTop + 18
        local hasTop, hasBottom, hasRight, hasLeftBar = false, false, false, false
        for _, call in ipairs(gc.rects) do
          local r = call.rect
          if r.x == layout.rowX and r.y == rowTop and r.width == layout.rowW and r.height == 1 then
            hasTop = true
          elseif
            r.x == layout.rowX
            and r.y == rowBottom - 1
            and r.width == layout.rowW
            and r.height == 1
          then
            hasBottom = true
          elseif
            r.x == layout.rowX + layout.rowW - 1
            and r.y == rowTop
            and r.width == 1
            and r.y + r.height == rowBottom
          then
            hasRight = true
          elseif
            r.x == layout.rowX
            and r.y == rowTop
            and r.width > 1
            and r.width < layout.rowW
            and r.y + r.height == rowBottom
          then
            hasLeftBar = true
          end
        end
        assert(hasTop, "selected row missing top border")
        assert(hasBottom, "selected row missing bottom border")
        assert(hasRight, "selected row missing right border")
        assert(hasLeftBar, "selected row missing left accent bar")

        -- Grabbing thumb on rightmost column of scrollTrack starts drag cleanly.
        assert(browser:handleMouseDown({
          x = layout.scrollTrack.x + layout.scrollTrack.width - 1,
          y = layout.scrollThumb.y + 2,
          button = 1,
        }))
        assert(browser.draggingScrollbar == true)
        assert(browser:handleMouseMove({ x = layout.scrollTrack.x, y = layout.scrollTrack.y }))
        assert(browser.scroll == 0)
        assert(browser:handleMouseUp({ x = layout.scrollTrack.x, y = layout.scrollTrack.y }))
        assert(browser.draggingScrollbar == false)

        -- Resizing taller while scrolled to bottom must clamp scroll before computing thumbY.
        browser.scroll = #entries - layout.visibleRows
        local tallGc = newGc(FontBrowser.WIDTH, FontBrowser.HEIGHT + 60)
        browser:paint(tallGc)
        local tallLayout = browser.layout
        assert(
          tallLayout.scrollThumb.y + tallLayout.scrollThumb.height
            < tallLayout.scrollTrack.y + tallLayout.scrollTrack.height,
          "scrollbar thumb overshot track bottom after resize"
        )
      end)
    end
  )

  test("user uploaded OTF fonts expose filename and SFNT signature and render OTF badge", function()
    Sandbox.withEnv({ hostDefaults = true }, function()
      local Library = require("src.fonts.library")
      local prefs = {}
      local lib = Library.new(prefs)

      local cffOtf = lib:stage(
        { bytes = "OTTO\0\12\0\0\0\0\0\0", path = "/tmp/Lexis-Regular.otf" },
        "Lexis Regular"
      )
      lib:commit(cffOtf)
      local glyfOtf =
        lib:stage({ bytes = "\0\1\0\0\0\12\0\0\0\0\0\1", path = "/tmp/Hybrid.otf" }, "Hybrid OTF")
      lib:commit(glyfOtf)
      local renamedCff =
        lib:stage({ bytes = "OTTO\0\12\0\0\0\0\0\2", path = "/tmp/RenamedCff.ttf" }, "Renamed CFF")
      lib:commit(renamedCff)
      local plainTtf =
        lib:stage({ bytes = "\0\1\0\0\0\12\0\0\0\0\0\3", path = "/tmp/Retro.ttf" }, "Retro TTF")
      lib:commit(plainTtf)

      local reloaded = Library.new(prefs)
      assert(not reloaded.error, tostring(reloaded.error))
      local byId = {}
      local userEntries = {}
      for _, entry in ipairs(reloaded:catalog()) do
        if entry.kind == "user" then
          byId[entry.id] = entry
          userEntries[#userEntries + 1] = entry
        end
      end

      assert(byId[cffOtf.id].file == "Lexis-Regular.otf")
      assert(byId[cffOtf.id].outlineKind == "cff")
      assert(byId[glyfOtf.id].file == "Hybrid.otf")
      assert(byId[glyfOtf.id].outlineKind == "glyf")
      assert(byId[renamedCff.id].file == "RenamedCff.ttf")
      assert(byId[renamedCff.id].outlineKind == "cff")
      assert(byId[plainTtf.id].file == "Retro.ttf")
      assert(byId[plainTtf.id].outlineKind == "glyf")

      local browser = FontBrowser.new({ library = reloaded })
      browser:setEntries(userEntries, byId[cffOtf.id])
      local gc = newGc(FontBrowser.WIDTH, FontBrowser.HEIGHT)
      browser:paint(gc)

      -- Map each painted row's Y band to its label and badge text
      local badgesByRow = {}
      local namesByRow = {}
      for _, call in ipairs(gc.texts) do
        if call.x < browser.layout.listRect.width then
          local row = math.floor((call.y - browser.layout.rowY) / 18)
          if call.text == "OTF" or call.text == "TTF" then
            badgesByRow[row] = call.text
          else
            namesByRow[row] = call.text
          end
        end
      end
      local badgeByName = {}
      for row, name in pairs(namesByRow) do
        badgeByName[name] = badgesByRow[row]
      end
      assert(badgeByName["Lexis Regular"] == "OTF")
      assert(badgeByName["Hybrid OTF"] == "OTF")
      assert(badgeByName["Renamed CFF"] == "OTF")
      assert(badgeByName["Retro TTF"] == "TTF")
      for name in pairs(badgeByName) do
        assert(name:sub(1, 2) ~= "* ", "user entries must not include a star prefix")
      end
    end)
  end)

  test(
    "font browser scales 6x8 and 8x8 specimens uniformly across default and resized sizes",
    function()
      local browser = FontBrowser.new({})
      local defaultLayout = browser:computeLayout(FontBrowser.WIDTH, FontBrowser.HEIGHT)
      local availW = defaultLayout.specRect.width - 6 - 12
      local availH = defaultLayout.specRect.height - 6 - 12

      -- 8-column x 2-row SFNT specimens: 6x8 -> 55x19, 8x8 -> 71x19
      local scale6x8, w6x8, h6x8 = FontBrowser.specimenScale("sfnt", 55, 19, availW, availH)
      local scale8x8, w8x8, h8x8 = FontBrowser.specimenScale("sfnt", 71, 19, availW, availH)
      assert(scale8x8 == 2 and scale6x8 == 2, "expected both 6x8 and 8x8 to scale at 2x by default")
      assert(h6x8 == h8x8 and h8x8 == 38)
      assert(w6x8 == 110 and w8x8 == 142 and w8x8 <= availW)

      -- Intermediate resized preview: 6x8 must not jump to 3x before 8x8 fits at 3x
      local mid6 = FontBrowser.specimenScale("sfnt", 55, 19, 196, 60)
      local mid8 = FontBrowser.specimenScale("sfnt", 71, 19, 196, 60)
      assert(mid6 == 2 and mid8 == 2)

      -- Large resized preview: both transition to 3x together
      local big6 = FontBrowser.specimenScale("sfnt", 55, 19, 220, 64)
      local big8 = FontBrowser.specimenScale("sfnt", 71, 19, 220, 64)
      assert(big6 == 3 and big8 == 3)

      -- Tileset specimens use the same spacing and reference scale as font specimens.
      local ts6 = FontBrowser.specimenScale("tileset", 55, 19, availW, availH)
      local ts8 = FontBrowser.specimenScale("tileset", 71, 19, availW, availH)
      local ts16 = FontBrowser.specimenScale("tileset", 135, 35, availW, availH)
      assert(ts6 == 2 and ts8 == 2 and ts16 == 1)
    end
  )

  test("font browser shows default dimensions before glyph count and clears cache", function()
    Sandbox.withEnv({ globals = { Rectangle = Host.Rectangle } }, function()
      local entry = {
        id = "t64",
        kind = "bundled",
        assetKind = "sfnt",
        name = "T64",
        label = "T64",
        file = "T64.ttf",
        author = "littlebitspace",
      }
      local browser = FontBrowser.new({
        library = {
          author = function(_, e)
            return e.author
          end,
        },
      })
      browser:setEntries({ entry }, entry)
      browser.glyphCounts["bundled:t64"] = 271
      browser.cellDimensions["bundled:t64"] = { width = 8, height = 8 }

      local gc = newGc(FontBrowser.WIDTH, FontBrowser.HEIGHT)
      browser:paint(gc)

      local sawOrderedDetail = false
      for _, t in ipairs(gc.texts) do
        local dimPos = t.text:find("8", 1, true)
        local countPos = t.text:find("271", 1, true)
        if dimPos and countPos and dimPos < countPos then
          sawOrderedDetail = true
          break
        end
      end
      assert(sawOrderedDetail, "expected detail line with cell dimensions before glyph count")

      browser:clearCache()
      assert(next(browser.cellDimensions) == nil and next(browser.glyphCounts) == nil)
    end)
  end)
end
