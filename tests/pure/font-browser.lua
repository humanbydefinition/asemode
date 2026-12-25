local FontBrowser = require("src.ui.font_browser")
local FontImportPreview = require("src.ui.font_import_preview")
local ImportPreviewDeck = require("src.ui.import_preview_deck")
local TilesetSlicer = require("src.ui.tileset_slicer")
local Loader = require("src.fonts.loader")
local Parser = require("src.fonts.parser")

local function mockGc(width, height)
  local calls = { rects = {}, texts = {}, buttons = {} }
  local gc = {
    width = width,
    height = height,
    color = nil,
    theme = {
      color = {
        window_face = { red = 200, green = 192, blue = 176, alpha = 255 },
        editor_face = { red = 45, green = 41, blue = 38, alpha = 255 },
        text = { red = 240, green = 236, blue = 228, alpha = 255 },
        selected = { red = 91, green = 114, blue = 135, alpha = 255 },
        selected_text = { red = 255, green = 255, blue = 255, alpha = 255 },
        disabled = { red = 120, green = 116, blue = 110, alpha = 255 },
        button_normal_text = { red = 28, green = 26, blue = 23, alpha = 255 },
        button_hot_text = { red = 28, green = 26, blue = 23, alpha = 255 },
        button_selected_text = { red = 255, green = 255, blue = 255, alpha = 255 },
      },
    },
    calls = calls,
  }
  function gc:measureText(text)
    return { width = #(text or "") * 6, height = 8 }
  end
  function gc:drawThemeRect(partId, rect)
    calls.buttons[#calls.buttons + 1] = { part = partId, rect = rect }
  end
  function gc:fillRect(rect)
    calls.rects[#calls.rects + 1] = { rect = rect, color = self.color }
  end
  function gc:strokeRect(rect)
    calls.rects[#calls.rects + 1] = { stroke = true, rect = rect, color = self.color }
  end
  function gc:fillText(text, x, y)
    calls.texts[#calls.texts + 1] = { text = text, x = x, y = y, color = self.color }
  end
  function gc:drawImage() end
  return gc
end

local function assertSelectedLabel(gc, label)
  for i = #gc.calls.texts, 1, -1 do
    local call = gc.calls.texts[i]
    if call.text == label then
      assert(call.color == gc.theme.color.button_selected_text, label .. " should use selected ink")
      return
    end
  end
  error("Missing button label: " .. label)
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

  test("import preview blends all color channels", function()
    local from = ImportPreviewDeck.makeColor(10, 20, 30, 40)
    local to = ImportPreviewDeck.makeColor(50, 60, 70, 80)
    local blended = ImportPreviewDeck.blend(from, to, 0.25)
    assert(blended.red == 20 and blended.green == 30 and blended.blue == 40 and blended.alpha == 50)
  end)

  test("font browser filters, searches, navigates by keyboard, and activates links", function()
    local oldRect = Rectangle
    Rectangle = function(x, y, w, h)
      return { x = x, y = y, width = w, height = h }
    end
    local ok, err = pcall(function()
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
      local gc = mockGc(FontBrowser.WIDTH, FontBrowser.HEIGHT)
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
      local shortGc = mockGc(FontBrowser.WIDTH, 60)
      browser:paint(shortGc)
      assert(browser.layout.scrollTrack ~= nil)
      assert(browser:handleWheel({ x = 20, y = 20, deltaY = 1 }))
      assert(browser.scroll > 0)

      -- Empty Tilesets filter shows a clear import hint when no tilesets exist
      local fontsOnly = { entries[1], entries[2] }
      browser:setEntries(fontsOnly, fontsOnly[1])
      browser:setFilter("tileset")
      assert(#browser.filtered == 0 and browser:selected() == nil)
      local emptyGc = mockGc(FontBrowser.WIDTH, FontBrowser.HEIGHT)
      browser:paint(emptyGc)
      local sawHint = false
      for _, t in ipairs(emptyGc.calls.texts) do
        if t.text == "No tilesets yet" then
          sawHint = true
          break
        end
      end
      assert(sawHint, "Expected helpful empty-state message in Tilesets filter")
    end)
    Rectangle = oldRect
    if not ok then
      error(err)
    end
  end)

  test(
    "font browser selected row renders closed right border and scrollbar thumb keeps bottom inset",
    function()
      local oldRect = Rectangle
      Rectangle = function(x, y, w, h)
        return { x = x, y = y, width = w, height = h }
      end
      local ok, err = pcall(function()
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
        -- Select the second-to-last item (like Mycelium OG near the bottom of the list)
        browser:setEntries(entries, entries[13])

        local gc = mockGc(FontBrowser.WIDTH, FontBrowser.HEIGHT)
        browser:paint(gc)

        local layout = browser.layout
        assert(layout and layout.scrollTrack and layout.scrollThumb)

        -- Symmetric inner padding (2px inside the 3px sunken inset -> 5px from listRect edges)
        assert(layout.rowX == 5 and layout.rowY == 5)
        assert(layout.scrollTrack.y == 5)
        assert(layout.scrollTrack.y + layout.scrollTrack.height == layout.listRect.height - 5)
        assert(layout.scrollTrack.x + layout.scrollTrack.width == layout.listRect.width - 5)

        -- Scroll to bottom: thumb must stop 1px above track bottom so bottom rail stays intact
        browser.scroll = #entries - layout.visibleRows
        gc = mockGc(FontBrowser.WIDTH, FontBrowser.HEIGHT)
        browser:paint(gc)
        layout = browser.layout
        local trackBottom = layout.scrollTrack.y + layout.scrollTrack.height
        local thumbBottom = layout.scrollThumb.y + layout.scrollThumb.height
        assert(
          thumbBottom == trackBottom - 1,
          string.format("expected thumbBottom=%d, got %d", trackBottom - 1, thumbBottom)
        )

        -- Verify selected row (entry 13) paints top, bottom, right 1px edges and left 2px bar
        local selectedRow = 13 - browser.scroll - 1
        local expectedRy = layout.rowY + selectedRow * 18
        local hasTop, hasBottom, hasRight, hasLeftBar = false, false, false, false
        for _, call in ipairs(gc.calls.rects) do
          local r = call.rect
          if
            r.x == layout.rowX
            and r.y == expectedRy
            and r.width == layout.rowW
            and r.height == 1
          then
            hasTop = true
          elseif
            r.x == layout.rowX
            and r.y == expectedRy + 17
            and r.width == layout.rowW
            and r.height == 1
          then
            hasBottom = true
          elseif
            r.x == layout.rowX + layout.rowW - 1
            and r.y == expectedRy
            and r.width == 1
            and r.height == 18
          then
            hasRight = true
          elseif r.x == layout.rowX and r.y == expectedRy and r.width == 2 and r.height == 18 then
            hasLeftBar = true
          end
        end
        assert(hasTop, "selected row missing top border")
        assert(hasBottom, "selected row missing bottom border")
        assert(hasRight, "selected row missing right border")
        assert(hasLeftBar, "selected row missing left accent bar")

        -- Grabbing thumb on rightmost 1px column of scrollTrack starts drag cleanly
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

        -- Resizing taller while scrolled to bottom must clamp scroll before computing thumbY
        browser.scroll = #entries - layout.visibleRows
        local tallGc = mockGc(FontBrowser.WIDTH, FontBrowser.HEIGHT + 60)
        browser:paint(tallGc)
        local tallLayout = browser.layout
        assert(
          tallLayout.scrollThumb.y + tallLayout.scrollThumb.height
            <= tallLayout.scrollTrack.y + tallLayout.scrollTrack.height - 1,
          "scrollbar thumb overshot track bottom after resize"
        )
      end)
      Rectangle = oldRect
      if not ok then
        error(err)
      end
    end
  )

  test(
    "tileset slicer preview resolves grid layout, hit-tests tiles, and reports errors",
    function()
      local oldRect = Rectangle
      Rectangle = function(x, y, w, h)
        return { x = x, y = y, width = w, height = h }
      end
      local ok, err = pcall(function()
        local preview = TilesetSlicer.newPreview()
        local fakeImg = { width = 128, height = 128 }
        assert(preview:setImage("UrsaFont.png", fakeImg))
        assert(preview:setLayout({ columns = 16, rows = 16, margin = 0, spacing = 0 }))
        assert(preview.layout.tileWidth == 8 and preview.layout.tileHeight == 8)
        assert(preview.layout.count == 256 and preview.characters[1] == " ")

        local gc = mockGc(TilesetSlicer.CANVAS_WIDTH, TilesetSlicer.CANVAS_HEIGHT)
        preview:paint(gc)
        assert(preview.drawRect ~= nil)

        -- Hover top-left tile (col 0, row 0) -> index 0 (' ')
        assert(preview:handleKeyDown({ code = "0" }))
        preview:paint(gc)
        local dr = preview.drawRect
        assert(preview:handleMouseMove({ x = dr.x + 1, y = dr.y + 1 }))
        assert(preview.hoverTile and preview.hoverTile.index == 0 and preview.hoverTile.char == " ")

        -- Invalid grid reports error cleanly without throwing
        assert(not preview:setLayout({ columns = 0, rows = 16 }))
        assert(preview.layoutError ~= nil and preview.layout == nil)
        preview:paint(gc)
      end)
      Rectangle = oldRect
      if not ok then
        error(err)
      end
    end
  )

  test("tileset slicer preview starts large sheets at 2x zoom like font import", function()
    local oldRect = Rectangle
    Rectangle = function(x, y, w, h)
      return { x = x, y = y, width = w, height = h }
    end
    local ok, err = pcall(function()
      local preview = TilesetSlicer.newPreview()
      assert(preview:setImage("large.png", { width = 512, height = 256 }))
      assert(preview:setLayout({ columns = 16, rows = 16, margin = 0, spacing = 0 }))
      assert(preview.deck.zoom == 2 and preview.deck.fitMode == false)

      local gc = mockGc(TilesetSlicer.CANVAS_WIDTH, TilesetSlicer.CANVAS_HEIGHT)
      preview:paint(gc)
      assert(preview.drawRect ~= nil and preview.drawRect.zoom == 2)
    end)
    Rectangle = oldRect
    if not ok then
      error(err)
    end
  end)

  test("import preview deck formats characters as bare U+ codepoints", function()
    assert(ImportPreviewDeck.formatCharLabel("\u{01EE}") == "U+01EE")
    assert(ImportPreviewDeck.formatCharLabel(" ") == "U+0020")
    assert(ImportPreviewDeck.formatCharLabel("\u{1F600}") == "U+1F600")
    assert(ImportPreviewDeck.formatCharLabel(nil) == "?")
    assert(ImportPreviewDeck.formatCharLabel("") == "?")
  end)

  test(
    "font workflow studio browser switches context controls for tilesets and passes colorMode",
    function()
      local oldApp = app
      local oldRect = Rectangle
      Rectangle = function(x, y, w, h)
        return { x = x, y = y, width = w, height = h }
      end
      local sprite = { isValid = true, width = 64, height = 64 }
      local layer = { isTilemap = true }
      app = { sprite = sprite, layer = layer }

      local prevModel = package.loaded["src.document.model"]
      local prevProfile = package.loaded["src.document.profile"]
      package.loaded["src.document.model"] = {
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
      }
      package.loaded["src.document.profile"] = {
        index = function()
          return { profile = { pixelSize = 8 } }
        end,
        defaultStamps = function()
          return "A", "B"
        end,
      }
      package.loaded["src.ui.font_workflow"] = nil

      local ok, err = pcall(function()
        local lastDialog, lastFont, lastOptions
        local buttons = {}
        local function dialog(title)
          local d = { title = title, data = {}, controls = {}, order = {}, modified = {} }
          lastDialog = d
          setmetatable(d, {
            __index = function(_, name)
              return function(self, arg)
                if name ~= "modify" and type(arg) == "table" and arg.id then
                  self.controls[arg.id] = arg
                  self.order[#self.order + 1] = arg.id
                  if arg.option ~= nil then
                    self.data[arg.id] = arg.option
                  elseif arg.text ~= nil then
                    self.data[arg.id] = arg.text
                  elseif arg.selected ~= nil then
                    self.data[arg.id] = arg.selected
                  end
                end
                if name == "button" and type(arg) == "table" and arg.text then
                  buttons[arg.text] = arg.onclick
                end
                if name == "modify" and type(arg) == "table" and arg.id then
                  self.modified[arg.id] = arg
                  if arg.option ~= nil then
                    self.data[arg.id] = arg.option
                  end
                end
                return self
              end
            end,
          })
          return d
        end
        local job = {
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
        }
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
          dialog = dialog,
          guard = function(fn)
            return fn
          end,
          controls = {
            setNumericEnabled = require("src.ui.controls").new().setNumericEnabled,
            addFontSizeInput = function(_, d)
              return d
            end,
            addNumericInput = function(_, d)
              return d
            end,
          },
          tasks = {
            isActive = function()
              return false
            end,
            start = function(_, _, opts)
              opts.complete()
            end,
          },
          invalidate = function() end,
          isDialogOpen = function()
            return true
          end,
        })

        workflow:importFont(false)
        local d = lastDialog
        -- Initially ATASCII (sfnt) is selected -> font controls visible, tileset controls hidden
        assert(d.modified.fontSizing.visible == true)
        assert(d.controls.aa == nil and d.controls.aaSpacer == nil)
        assert(d.modified.tilesetColorMode.visible == false)
        assert(
          d.controls.tilesetColorModeSpacer
            and d.controls.tilesetColorModeSpacer.visible == false
            and d.controls.tilesetColorModeSpacer.height == 16
        )

        -- Inline option labels share a fixed width and stay non-focusable so inputs align
        local labelWidth = d.controls.fontSizingLabel.width
        assert(type(labelWidth) == "number" and labelWidth > 0)
        for _, labelId in ipairs({ "fontSizingLabel", "sizeLabel", "tilesetColorModeLabel" }) do
          local ctrl = d.controls[labelId]
          assert(ctrl and ctrl.width == labelWidth)
          assert(ctrl.hexpand == false and ctrl.vexpand == false)
          assert(ctrl.onkeydown == nil and ctrl.onkeyup == nil)
        end

        -- Font rasterization has no antialiasing control.
        for _, id in ipairs(d.order) do
          assert(id ~= "aa" and id ~= "aaSpacer")
        end

        -- Simulate user resizing the dialog; selecting another font must not emit visible changes or reset bounds
        local customBounds = { x = 40, y = 50, width = 360, height = 260 }
        d.bounds = customBounds
        d.sizeHint = { width = 340, height = 240 }
        local modifyCalls = 0
        local prevModify = getmetatable(d).__index
        setmetatable(d, {
          __index = function(tbl, name)
            local fn = prevModify(tbl, name)
            if name == "modify" then
              return function(self, arg)
                if arg.visible ~= nil then
                  modifyCalls = modifyCalls + 1
                end
                return fn(self, arg)
              end
            end
            return fn
          end,
        })
        d.data.search = "atascii"
        d.controls.search.onchange()
        assert(modifyCalls == 0, "redundant visible modify would reset Aseprite dialog size")
        assert(d.bounds.width == 360 and d.bounds.height == 260)

        -- Switching to Tilesets toggles visibility once while preserving user-resized bounds
        d.data.search = ""
        d.controls.search.onchange()
        d.data.filter = "Tilesets"
        d.controls.filter.onchange()
        assert(d.modified.fontSizing.visible == false)
        assert(d.modified.size.visible == false)
        assert(d.modified.aaSpacer == nil and d.modified.aa == nil)
        assert(d.modified.tilesetColorMode.visible == true)
        assert(d.modified.tilesetColorModeSpacer.visible == true)
        assert(
          d.bounds.x == 40 and d.bounds.y == 50 and d.bounds.width == 360 and d.bounds.height == 260
        )

        -- Switch library tileset color mode to Native RGBA and add layer
        d.data.tilesetColorMode = "Native tile colors (RGBA)"
        d.controls.tilesetColorMode.onchange()
        buttons["Add layer.."]()
        assert(lastFont.id == "ursafont-tileset")
        assert(lastOptions.colorMode == "native")
        assert(lastOptions.fit == nil)

        -- Unmanaged / no-sprite layout updates in place and aligns all option labels identically
        app.sprite, app.layer = nil, nil
        workflow:importFont(false)
        assert(d.modified.tilesetColorModeSpacer.visible == false)
        assert(d.modified.fontSizing.visible == false)
        assert(d.modified.cellSizing.visible == true)
        local fullWidth = d.controls.cellHeightLabel.width
        assert(type(fullWidth) == "number" and fullWidth >= 64)
        for _, labelId in ipairs({
          "fontSizingLabel",
          "sizeLabel",
          "tilesetColorModeLabel",
          "cellSizingLabel",
          "cellWidthLabel",
          "cellHeightLabel",
        }) do
          local ctrl = d.controls[labelId]
          assert(ctrl and ctrl.width == fullWidth, "mismatched label width for " .. labelId)
          assert(ctrl.hexpand == false and ctrl.vexpand == false)
          assert(ctrl.onkeydown == nil and ctrl.onkeyup == nil)
          local labelGc = mockGc(ctrl.width, 16)
          ctrl.onpaint({ context = labelGc })
          assert(#labelGc.calls.texts == 1)
        end
        app.sprite, app.layer = sprite, layer
      end)

      package.loaded["src.document.model"] = prevModel
      package.loaded["src.document.profile"] = prevProfile
      package.loaded["src.ui.font_workflow"] = nil
      app = oldApp
      Rectangle = oldRect
      if not ok then
        error(err)
      end
    end
  )

  test("controls addNumericInput omits dialog label column when noLabel is true", function()
    local Controls = require("src.ui.controls").new()
    local captured = {}
    local d = {}
    setmetatable(d, {
      __index = function(_, name)
        return function(self, arg)
          if name == "number" then
            captured[#captured + 1] = arg
          end
          return self
        end
      end,
    })
    Controls:addFontSizeInput(d, "8", { noLabel = true })
    Controls:addNumericInput(d, "cellWidth", "Cell width (pixels)", "8", { noLabel = true })
    Controls:addNumericInput(d, "cellHeight", "Cell height (pixels)", "8", { noLabel = false })
    assert(#captured == 3)
    assert(captured[1].label == nil)
    assert(captured[2].label == nil)
    assert(captured[3].label == "Cell height (pixels)")
  end)

  test("user uploaded OTF fonts expose filename and SFNT signature and render OTF badge", function()
    local oldRect = Rectangle
    local oldJson = json
    Rectangle = function(x, y, w, h)
      return { x = x, y = y, width = w, height = h }
    end
    local JSON = require("src.core.json")
    json = { encode = JSON.stringify, decode = JSON.parse }
    local ok, err = pcall(function()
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
      local gc = mockGc(FontBrowser.WIDTH, FontBrowser.HEIGHT)
      browser:paint(gc)

      -- Map each painted row's Y band to its label and badge text
      local badgesByRow = {}
      local namesByRow = {}
      for _, call in ipairs(gc.calls.texts) do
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
    Rectangle = oldRect
    json = oldJson
    if not ok then
      error(err)
    end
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

  test(
    "font browser shows default dimensions before glyph count and omits TrueType / OpenType",
    function()
      local oldRect = Rectangle
      Rectangle = function(x, y, w, h)
        return { x = x, y = y, width = w, height = h }
      end
      local ok, err = pcall(function()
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

        local gc = mockGc(FontBrowser.WIDTH, FontBrowser.HEIGHT)
        browser:paint(gc)

        local sawDetail, sawGenericLabel = false, false
        for _, t in ipairs(gc.calls.texts) do
          if t.text == "8×8 px · 271 glyphs" then
            sawDetail = true
          end
          if t.text:find("TrueType / OpenType", 1, true) then
            sawGenericLabel = true
          end
        end
        assert(sawDetail, "expected detail line '8×8 px · 271 glyphs'")
        assert(not sawGenericLabel, "did not expect 'TrueType / OpenType' label")

        browser:clearCache()
        assert(next(browser.cellDimensions) == nil and next(browser.glyphCounts) == nil)
      end)
      Rectangle = oldRect
      if not ok then
        error(err)
      end
    end
  )

  test(
    "tileset slicer preview deck supports wheel zoom, drag pan, click-to-pin, and toolbar controls",
    function()
      local oldRect = Rectangle
      Rectangle = function(x, y, w, h)
        return { x = x, y = y, width = w, height = h }
      end
      local ok, err = pcall(function()
        local preview = TilesetSlicer.newPreview()
        local fakeImg = { width = 128, height = 128 }
        assert(preview:setImage("circlex.png", fakeImg))
        assert(preview:setLayout({ columns = 16, rows = 16, margin = 0, spacing = 0 }))

        local gc = mockGc(TilesetSlicer.CANVAS_WIDTH, TilesetSlicer.CANVAS_HEIGHT)
        preview:paint(gc)
        local dr = preview.drawRect
        assert(dr ~= nil and dr.zoom == 2)

        local deck = preview.deck
        local layout = deck.layout
        assert(layout.height == 206 and layout.hudRect.y == 154)
        assert(layout.viewRect.y == 0 and layout.inner.height == 148)
        assert(layout.fitInner.y == 23 and layout.fitInner.height == 128)

        -- The grid extends behind the toolbar, while the gap remains interactive.
        local overButton =
          { x = dr.x + 8, y = dr.y + 2, button = 1, deltaY = -1, magnification = 1 }
        local gap = { x = gc.width // 2, y = overButton.y, button = 1 }
        assert(preview:hitTest(overButton.x, overButton.y))
        assert(preview:handleMouseMove(gap) and deck.hoverItem)
        assert(preview:handleMouseMove(overButton) and not deck.hoverItem)
        assert(not preview:handleWheel(overButton))
        assert(not preview:handleTouchMagnify(overButton))
        assert(not preview:handleDoubleClick(overButton))
        assert(preview:handleMouseDown(overButton) and not deck.dragging)
        assert(preview:handleMouseUp(gap) and deck.pinnedIndex == nil and deck.zoom == 2)

        -- Dragging from the grid can reveal the covered top row and the last row.
        preview:handleMouseDown(gap)
        assert(preview:handleMouseMove({ x = gap.x, y = gap.y + 40 }))
        preview:handleMouseUp({ x = gap.x, y = gap.y + 40, button = 1 })
        preview:paint(gc)
        assert(preview.drawRect.y == layout.fitInner.y)
        preview:handleMouseDown({ x = gap.x, y = gap.y + 40, button = 1 })
        assert(preview:handleMouseMove({ x = gap.x, y = gap.y - 400 }))
        preview:handleMouseUp({ x = gap.x, y = gap.y - 400, button = 1 })
        preview:paint(gc)
        local bottom = preview.drawRect.y + preview.drawRect.height
        assert(bottom == layout.inner.y + layout.inner.height - 4)
        deck:centerPan()
        preview:paint(gc)

        -- Wheel zoom in enlarges drawRect to the next supported factor
        assert(preview:handleWheel({ x = dr.x + 8, y = dr.y + 32, deltaY = -1 }))
        preview:paint(gc)
        assert(preview.drawRect.zoom == 3)

        -- Drag pan moves panY negatively (scrolls down the sheet)
        local inner = preview.deck.layout.inner
        preview:handleMouseDown({ x = inner.x + 40, y = inner.y + 80, button = 1 })
        assert(preview:handleMouseMove({ x = inner.x + 40, y = inner.y + 40 }))
        assert(preview.deck.panY < 0)
        preview:handleMouseUp({ x = inner.x + 40, y = inner.y + 40, button = 1 })

        -- Wheel zoom steps through only the supported factors (no 0.75 or 1.5)
        for _, expected in ipairs({ 2, 1, 0.5 }) do
          assert(preview:handleWheel({ x = inner.x + 40, y = inner.y + 40, deltaY = 1 }))
          assert(preview.deck.zoom == expected)
        end
        assert(not preview:handleWheel({ x = inner.x + 40, y = inner.y + 40, deltaY = 1 }))
        assert(preview.deck.zoom == 0.5)
        for _, expected in ipairs({ 1, 2, 3 }) do
          assert(preview:handleWheel({ x = inner.x + 40, y = inner.y + 40, deltaY = -1 }))
          assert(preview.deck.zoom == expected)
        end

        -- Double-click toggles Fit mode and recenters pan
        assert(preview:handleDoubleClick({ x = inner.x + 40, y = inner.y + 40 }))
        assert(preview.deck.fitMode == true and preview.deck.panX == 0 and preview.deck.panY == 0)
        preview:paint(gc)
        assertSelectedLabel(gc, "Fit")

        -- Click on tile 0 pins and second click unpins
        local fitDr = preview.drawRect
        assert(fitDr.inner.y == layout.fitInner.y and fitDr.y >= layout.fitInner.y)
        preview:handleMouseDown({ x = fitDr.x + 1, y = fitDr.y + 1, button = 1 })
        assert(preview:handleMouseUp({ x = fitDr.x + 1, y = fitDr.y + 1, button = 1 }))
        assert(preview.deck.pinnedIndex == 0)
        preview:paint(gc)
        assertSelectedLabel(gc, "Unpin")

        -- Map selection does not add a filename badge to the preview.
        preview.charPath = "custom-character-map-with-a-long-file-name.char"
        gc.calls.texts = {}
        preview:paint(gc)
        local badges = {}
        for _, call in ipairs(gc.calls.texts) do
          local label = call.text:match("^%a+")
          if label then
            badges[label] = call.text
          end
        end
        assert(badges.Sheet and badges.Tiles and badges.Pinned == nil)
        local summary = preview.deck.adapter:hudSummary(nil, preview.deck:viewState())
        assert(#summary.chips == 2)
        preview.charPath = nil
        assert(#preview.deck.adapter:hudSummary(nil, preview.deck:viewState()).chips == 2)
        preview.charMapError = "Cannot read .char file"
        summary = preview.deck.adapter:hudSummary(nil, preview.deck:viewState())
        assert(summary.chips[3].text == "Map error" and summary.chips[3].kind == "warn")
        preview.charMapError = nil

        preview:handleMouseDown({ x = fitDr.x + 1, y = fitDr.y + 1, button = 1 })
        assert(preview:handleMouseUp({ x = fitDr.x + 1, y = fitDr.y + 1, button = 1 }))
        assert(preview.deck.pinnedIndex == nil)

        -- Keyboard navigation pins next cell, Escape unpins, and Mask/Lines buttons toggle
        assert(preview:handleKeyDown({ code = "ArrowRight" }))
        assert(preview.deck.pinnedIndex == 1)
        assert(preview:handleKeyDown({ code = "Escape" }))
        assert(preview.deck.pinnedIndex == nil)

        -- Zooming from Fit resolves the anchor against the inset artwork.
        local anchorY = fitDr.y + 84
        local tileY = (anchorY - fitDr.y) / fitDr.zoom
        assert(preview:handleTouchMagnify({ x = gap.x, y = anchorY, magnification = 1 }))
        preview:paint(gc)
        assert(preview.drawRect.zoom == 1 and preview.drawRect.inner.y == layout.inner.y)
        assert(math.abs((anchorY - preview.drawRect.y) / preview.drawRect.zoom - tileY) <= 1)
      end)
      Rectangle = oldRect
      if not ok then
        error(err)
      end
    end
  )

  test(
    "font import preview renders an opaque, interactive glyph grid with live clipping",
    function()
      local oldRect = Rectangle
      Rectangle = function(x, y, w, h)
        return { x = x, y = y, width = w, height = h }
      end
      local ok, err = pcall(function()
        local res = Loader.resource("atascii")
        local font = Parser.parse(res.bytes)
        local candidate = {
          path = "ATASCII.ttf",
          bytes = res.bytes,
          font = font,
          outlineKind = font.outlineKind,
          name = "ATASCII",
        }
        local preview = FontImportPreview.new()
        preview:setCandidate(candidate)
        preview:setOptions({ pixelSize = 8 })
        assert(preview.profile ~= nil and #preview.allGlyphs > 32)
        assert(preview.profile.cellWidth == 8 and preview.profile.cellHeight == 8)
        local summary =
          preview.deck.adapter:hudSummary(preview.deck:inspectedItem(), preview.deck:viewState())
        assert(#summary.chips == 2)
        for _, chip in ipairs(summary.chips) do
          assert(not chip.text:find("clipped", 1, true))
        end

        local gc = mockGc(FontImportPreview.CANVAS_WIDTH, FontImportPreview.CANVAS_HEIGHT)
        preview:paint(gc)
        assert(preview.drawRect ~= nil and preview.drawRect.zoom == 2)
        local deck = preview.deck
        assert(deck.layout.viewRect.y == 0 and deck.layout.inner.height == 148)
        local pan = { x = gc.width // 2, y = 55, button = 1 }
        preview:handleMouseDown(pan)
        assert(preview:handleMouseMove({ x = pan.x, y = pan.y + 32 }))
        preview:handleMouseUp({ x = pan.x, y = pan.y + 32, button = 1 })
        preview:paint(gc)

        -- The zoom-2 glyph grid is wider than the viewport, so pan right to reveal the first column.
        preview:handleMouseDown(pan)
        assert(preview:handleMouseMove({ x = pan.x + 40, y = pan.y }))
        preview:handleMouseUp({ x = pan.x + 40, y = pan.y, button = 1 })
        preview:paint(gc)

        -- Hover first glyph cell in top-left of grid
        local dr = preview.drawRect
        local hitX = dr.x + math.floor(2 * dr.zoom) + 2
        local hitY = dr.y + math.floor(2 * dr.zoom) + 2
        local cellFill
        for _, call in ipairs(gc.calls.rects) do
          local rect = call.rect
          if
            not call.stroke
            and rect.x == hitX - 2
            and rect.y == hitY - 2
            and rect.width == 16
            and rect.height == 16
          then
            cellFill = call.color
            break
          end
        end
        assert(cellFill and cellFill.alpha == 255, "glyph cells should have opaque backgrounds")
        assert(preview:handleMouseMove({ x = hitX, y = hitY }))
        assert(preview.hoverGlyph ~= nil and preview.hoverGlyph.index == 0)

        local gapX = hitX - 2 + preview.profile.cellWidth * dr.zoom
        assert(preview:handleMouseMove({ x = gapX, y = hitY }))
        assert(preview.hoverGlyph == nil and deck:inspectedItem().index == 0)

        local firstCell = { x = hitX, y = hitY, button = 1 }
        preview:handleMouseDown(firstCell)
        assert(preview:handleMouseUp(firstCell))
        assert(preview:handleMouseMove({ x = gapX + 4, y = hitY }))
        assert(preview.hoverGlyph and preview.hoverGlyph.index == 1)
        local zoomOut = deck.layout.buttons[1]
        assert(preview:handleMouseMove({ x = zoomOut.x + 1, y = zoomOut.y + 1 }))
        assert(preview.hoverGlyph == nil and deck:inspectedItem().index == 0)
        assert(preview:handleKeyDown({ code = "Escape" }))
        assert(deck:inspectedItem().index == 1)

        assert(preview:handleWheel({ x = hitX, y = hitY, deltaY = -1 }))
        preview:paint(gc)
        assert(preview.drawRect.zoom == 3)

        local guidesBtn
        for _, btn in ipairs(preview.deck.buttons) do
          assert(btn.id ~= "viewSample" and btn.id ~= "viewGrid")
          assert(btn.id ~= "blockCycle")
          if btn.id == "toggleOverlay" then
            guidesBtn = btn
          end
        end
        assert(guidesBtn)
        assertSelectedLabel(gc, "Guides")
        preview:handleMouseDown({ x = guidesBtn.x + 2, y = guidesBtn.y + 2, button = 1 })
        preview:paint(gc)
        assertSelectedLabel(gc, "Guides")
        preview:handleMouseUp({ x = guidesBtn.x + 2, y = guidesBtn.y + 2, button = 1 })
        assert(not preview.deck.showOverlay)

        -- Smaller cells report clipping across the full glyph list.
        preview:setOptions({ pixelSize = 14, cellWidth = 8, cellHeight = 8 })
        assert(preview.profile.clippedGlyphs > 0)
        assert(deck:inspectedItem().index == 1)
        assert(deck.adapter:itemCount() == #preview.allGlyphs)
        assert(next(preview.clippedSet))
        preview:paint(gc)

        -- Both import dialogs use the shared preview dimensions.
        assert(FontImportPreview.CANVAS_WIDTH == 264)
        assert(FontImportPreview.CANVAS_WIDTH == TilesetSlicer.CANVAS_WIDTH)
        assert(TilesetSlicer.CANVAS_WIDTH == ImportPreviewDeck.CANVAS_WIDTH)
        assert(FontImportPreview.CANVAS_HEIGHT == TilesetSlicer.CANVAS_HEIGHT)
        preview:clearCache()
      end)
      Rectangle = oldRect
      if not ok then
        error(err)
      end
    end
  )
end
