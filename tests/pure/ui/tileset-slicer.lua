local DialogFake = require("tests.pure.helpers.dialog_fake")
local GcFake = require("tests.pure.helpers.gc_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

local TilesetSlicer = require("src.ui.tileset_slicer")

local function newGc(width, height)
  return GcFake.new({ width = width, height = height, charWidth = 6, charHeight = 8 })
end

return function(test)
  test(
    "tileset slicer preview resolves grid layout, hit-tests tiles, and reports errors",
    function()
      Sandbox.withEnv({ globals = { Rectangle = Host.Rectangle } }, function()
        local preview = TilesetSlicer.newPreview()
        local fakeImg = { width = 128, height = 128 }
        assert(preview:setImage("UrsaFont.png", fakeImg))
        assert(preview:setLayout({ columns = 16, rows = 16, margin = 0, spacing = 0 }))
        assert(preview.layout.tileWidth == 8 and preview.layout.tileHeight == 8)
        assert(preview.layout.count == 256 and preview.characters[1] == " ")

        local gc = newGc(TilesetSlicer.CANVAS_WIDTH, TilesetSlicer.CANVAS_HEIGHT)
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
    end
  )

  test("tileset slicer preview starts large sheets at 2x zoom like font import", function()
    Sandbox.withEnv({ globals = { Rectangle = Host.Rectangle } }, function()
      local preview = TilesetSlicer.newPreview()
      assert(preview:setImage("large.png", { width = 512, height = 256 }))
      assert(preview:setLayout({ columns = 16, rows = 16, margin = 0, spacing = 0 }))
      assert(preview.deck.zoom == 2 and preview.deck.fitMode == false)

      local gc = newGc(TilesetSlicer.CANVAS_WIDTH, TilesetSlicer.CANVAS_HEIGHT)
      preview:paint(gc)
      assert(preview.drawRect ~= nil and preview.drawRect.zoom == 2)
    end)
  end)

  test(
    "tileset slicer preview deck supports wheel zoom, drag pan, click-to-pin, and toolbar controls",
    function()
      Sandbox.withEnv({ globals = { Rectangle = Host.Rectangle } }, function()
        local preview = TilesetSlicer.newPreview()
        local fakeImg = { width = 128, height = 128 }
        assert(preview:setImage("circlex.png", fakeImg))
        assert(preview:setLayout({ columns = 16, rows = 16, margin = 0, spacing = 0 }))

        local gc = newGc(TilesetSlicer.CANVAS_WIDTH, TilesetSlicer.CANVAS_HEIGHT)
        preview:paint(gc)
        local dr = preview.drawRect
        assert(dr ~= nil and dr.zoom == 2)

        local deck = preview.deck
        local layout = deck.layout
        assert(layout.hudRect.y >= layout.inner.y + layout.inner.height)
        assert(layout.hudRect.y + layout.hudRect.height <= layout.height)
        assert(layout.fitInner.y >= layout.inner.y and layout.fitInner.height > 0)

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
        assert(bottom < layout.inner.y + layout.inner.height)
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

        -- Click on tile 0 pins and second click unpins
        local fitDr = preview.drawRect
        assert(fitDr.inner.y == layout.fitInner.y and fitDr.y >= layout.fitInner.y)
        preview:handleMouseDown({ x = fitDr.x + 1, y = fitDr.y + 1, button = 1 })
        assert(preview:handleMouseUp({ x = fitDr.x + 1, y = fitDr.y + 1, button = 1 }))
        assert(preview.deck.pinnedIndex == 0)

        -- Map selection adds no extra chip; read error adds a warning chip.
        preview.charPath = "custom-character-map-with-a-long-file-name.char"
        local summary = preview.deck.adapter:hudSummary(nil, preview.deck:viewState())
        assert(#summary.chips == 2)
        preview.charPath = nil
        assert(#preview.deck.adapter:hudSummary(nil, preview.deck:viewState()).chips == 2)
        preview.charMapError = "Cannot read .char file"
        summary = preview.deck.adapter:hudSummary(nil, preview.deck:viewState())
        assert(#summary.chips == 3 and summary.chips[3].kind == "warn")
        preview.charMapError = nil

        preview:handleMouseDown({ x = fitDr.x + 1, y = fitDr.y + 1, button = 1 })
        assert(preview:handleMouseUp({ x = fitDr.x + 1, y = fitDr.y + 1, button = 1 }))
        assert(preview.deck.pinnedIndex == nil)

        -- Keyboard navigation pins next cell and Escape unpins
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
    end
  )

  test("import tileset dialog saves to the library", function()
    local alerts = {}
    Sandbox.withEnv({
      hostDefaults = true,
      app = {
        alert = function(spec)
          alerts[#alerts + 1] = spec
        end,
      },
      reload = { "src.ui.tileset_slicer", "src.fonts.loader" },
    }, function()
      local TilesetSlicerReloaded = require("src.ui.tileset_slicer")
      local Loader = require("src.fonts.loader")
      local imageLoads, mapLoads = {}, {}
      local preview = {
        imagePath = nil,
        sheetImage = nil,
        sheetPalette = nil,
        sheetWidth = 256,
        sheetHeight = 256,
        setImage = function(self, path, _, reload)
          if self.imagePath == path and self.sheetImage and not reload then
            return true
          end
          imageLoads[#imageLoads + 1] = { path = path, reload = reload }
          self.imagePath = path
          self.sheetImage = { path = path, width = 256, height = 256 }
          self.sheetPalette = { path = path }
          return true
        end,
        setCharPath = function(self, path, reload)
          if self.charPath == path and not reload then
            return
          end
          mapLoads[#mapLoads + 1] = { path = path, reload = reload }
          self.charPath = path
          self.charMap = path and { format = "playscii", columns = 32, rows = 32, count = 1024 }
        end,
        setLayout = function(self, params)
          self.colorMode = params.colorMode
          self.layout = {
            columns = tonumber(params.columns),
            rows = tonumber(params.rows),
            count = tonumber(params.count),
            marginX = tonumber(params.margin),
            marginY = tonumber(params.margin),
            spacingX = tonumber(params.spacing),
            spacingY = tonumber(params.spacing),
          }
          self.characters = (not self.charMap or self.layout.columns == self.charMap.columns)
              and { "A" }
            or nil
        end,
      }
      local lastCandidateSource
      local inspectCalls = 0
      Sandbox.withPatch(TilesetSlicerReloaded, "newPreview", function()
        return preview
      end, function()
        Sandbox.withPatch(Loader, "inspectTileset", function()
          inspectCalls = inspectCalls + 1
          error("Save must not reread tileset files")
        end, function()
          Sandbox.withPatch(Loader, "tilesetCandidate", function(source)
            lastCandidateSource = source
            return {
              path = source.imagePath,
              charPath = source.charPath,
              tileWidth = 8,
              tileHeight = 8,
              columns = source.layout.columns,
              rows = source.layout.rows,
              count = 256,
              marginX = source.layout.marginX,
              marginY = source.layout.marginY,
              spacingX = source.layout.spacingX,
              spacingY = source.layout.spacingY,
              characters = { " ", "A" },
              hasExplicitMap = source.map ~= nil,
              tilePixels = "pixels",
              sha256 = "sha",
              defaultColorMode = source.colorMode,
              defaultMaskMode = source.maskMode,
              portableTileset = { id = "tileset-v1-sha256:" .. string.rep("a", 64), name = "" },
            }
          end, function()
            local dialogs = {}
            local staged, committed, changed = {}, {}, {}
            local library
            library = {
              error = nil,
              duplicate = false,
              stageTileset = function(_, candidate, name)
                staged[#staged + 1] = { candidate = candidate, name = name }
                return {
                  id = "user-ts-test",
                  kind = "user",
                  name = name,
                  duplicate = library.duplicate,
                }
              end,
              commit = function(_, item)
                committed[#committed + 1] = item
              end,
            }
            local baseDeps = {
              dialog = DialogFake.makeClass(dialogs),
              library = library,
              guard = function(fn)
                return fn
              end,
              onLibraryChanged = function(entry)
                changed[#changed + 1] = entry
              end,
            }

            TilesetSlicerReloaded.open(
              baseDeps,
              { title = "Import Tileset", singleton = "importTileset" }
            )
            local d = dialogs[#dialogs]
            assert(d.shown)
            assert(d.buttonsById.tsSaveLibrary and d.buttonsById.tsCancel)
            assert(d.controls.tsColorMode)
            assert(d.buttonsById.tsSaveLibrary.enabled == false)

            d.data.tsPath = "/tmp/sheet.png"
            d.controls.tsPath.onchange()
            assert(d.data.tsDisplayName == "sheet")
            assert(d.buttonsById.tsSaveLibrary.enabled)
            assert(#imageLoads == 1 and imageLoads[1].reload == true and #mapLoads == 0)
            local loadsBeforeSave = #imageLoads + #mapLoads
            d.data.tsDisplayName = "My Tileset"
            d.data.tsMargin, d.data.tsSpacing = "2", "3"
            d.controls.tsSpacing.onchange()
            d.buttonsById.tsSaveLibrary.onclick()
            assert(#imageLoads + #mapLoads == loadsBeforeSave and inspectCalls == 0)
            assert(
              lastCandidateSource.imagePath == "/tmp/sheet.png"
                and lastCandidateSource.charPath == nil
            )
            assert(
              lastCandidateSource.layout.marginX == 2 and lastCandidateSource.layout.spacingX == 3
            )
            assert(
              lastCandidateSource.image == preview.sheetImage and lastCandidateSource.map == nil
            )
            assert(
              lastCandidateSource.colorMode == "remap"
                and lastCandidateSource.maskMode == "textmode"
            )
            assert(#staged == 1 and staged[1].name == "My Tileset")
            assert(
              #committed == 1 and changed[1].id == "user-ts-test" and changed[1].kind == "user"
            )
            assert(d.closed)

            TilesetSlicerReloaded.open(baseDeps, {
              title = "Import Tileset with Map",
              singleton = "importTilesetMap",
            })
            local mapped = dialogs[#dialogs]
            assert(mapped.buttonsById.tsSaveLibrary)
            mapped.data.tsPath = "/tmp/sheet.png"
            mapped.controls.tsPath.onchange()
            mapped.data.tsCharPath = "/tmp/sheet.char"
            mapped.controls.tsCharPath.onchange()
            assert(mapped.data.tsColumns == "32" and mapped.data.tsRows == "32")
            assert(mapped.data.tsCount == "1024" and mapped.buttonsById.tsSaveLibrary.enabled)
            mapped.data.tsColumns = "16"
            mapped.controls.tsColumns.onchange()
            assert(not mapped.buttonsById.tsSaveLibrary.enabled)
            mapped.data.tsColumns = "32"
            mapped.controls.tsColumns.onchange()
            mapped.data.tsColorMode = mapped.controls.tsColorMode.options[2]
            mapped.controls.tsColorMode.onchange()
            mapped.data.tsDisplayName = "Mapped Tileset"
            library.duplicate = true
            loadsBeforeSave = #imageLoads + #mapLoads
            mapped.buttonsById.tsSaveLibrary.onclick()
            assert(#imageLoads + #mapLoads == loadsBeforeSave and inspectCalls == 0)
            assert(
              lastCandidateSource.map.format == "playscii"
                and lastCandidateSource.layout.count == 1024
            )
            assert(
              lastCandidateSource.map == preview.charMap
                and lastCandidateSource.image == preview.sheetImage
            )
            assert(
              lastCandidateSource.colorMode == "native"
                and lastCandidateSource.maskMode == "textmode"
            )
            assert(#alerts == 1 and mapped.closed)

            library.error = "Saved Library unavailable"
            TilesetSlicerReloaded.open(
              baseDeps,
              { title = "Import Tileset", singleton = "importTilesetError" }
            )
            assert(dialogs[#dialogs].buttonsById.tsSaveLibrary.enabled == false)
          end)
        end)
      end)
    end)
  end)
end
