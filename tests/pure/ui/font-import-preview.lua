local GcFake = require("tests.pure.helpers.gc_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

local FontImportPreview = require("src.ui.font_import_preview")
local ImportPreviewDeck = require("src.ui.import_preview_deck")
local TilesetSlicer = require("src.ui.tileset_slicer")
local Loader = require("src.fonts.loader")
local Parser = require("src.fonts.parser")

return function(test)
  test(
    "font import preview renders an opaque, interactive glyph grid with live clipping",
    function()
      Sandbox.withEnv({ globals = { Rectangle = Host.Rectangle } }, function()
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
          assert(chip.kind ~= "warn")
        end

        local gc = GcFake.new({
          width = FontImportPreview.CANVAS_WIDTH,
          height = FontImportPreview.CANVAS_HEIGHT,
          charWidth = 6,
          charHeight = 8,
        })
        preview:paint(gc)
        assert(preview.drawRect ~= nil and preview.drawRect.zoom == 2)
        local deck = preview.deck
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
        for _, call in ipairs(gc.filledRects) do
          local rect = call.rect
          if
            rect.x == hitX - 2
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

        local overlayBtn
        for _, btn in ipairs(preview.deck.buttons) do
          if btn.id == "toggleOverlay" then
            overlayBtn = btn
          end
        end
        assert(overlayBtn and preview.deck.showOverlay)
        preview:handleMouseDown({ x = overlayBtn.x + 2, y = overlayBtn.y + 2, button = 1 })
        preview:paint(gc)
        assert(preview.deck.showOverlay)
        preview:handleMouseUp({ x = overlayBtn.x + 2, y = overlayBtn.y + 2, button = 1 })
        assert(not preview.deck.showOverlay)

        -- Smaller cells report clipping across the full glyph list.
        preview:setOptions({ pixelSize = 14, cellWidth = 8, cellHeight = 8 })
        assert(preview.profile.clippedGlyphs > 0)
        assert(deck:inspectedItem().index == 1)
        assert(deck.adapter:itemCount() == #preview.allGlyphs)
        assert(next(preview.clippedSet))
        preview:paint(gc)

        -- Both import dialogs share identical preview dimensions.
        assert(FontImportPreview.CANVAS_WIDTH == TilesetSlicer.CANVAS_WIDTH)
        assert(TilesetSlicer.CANVAS_WIDTH == ImportPreviewDeck.CANVAS_WIDTH)
        assert(FontImportPreview.CANVAS_HEIGHT == TilesetSlicer.CANVAS_HEIGHT)
        preview:clearCache()
      end)
    end
  )
end
