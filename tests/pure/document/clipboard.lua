local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

local function withPatches(entries, fn)
  local function step(i)
    local entry = entries[i]
    if not entry then
      return fn()
    end
    return Sandbox.withPatch(entry[1], entry[2], entry[3], function()
      return step(i + 1)
    end)
  end
  return step(1)
end

return function(test)
  test("copy and paste handle pure empty space and mixed occupied/empty regions", function()
    local geometry = { cellWidth = 8, cellHeight = 8, originX = 0, originY = 0 }
    local image = Host.fakeImage(3, 2, Host.constants().ColorMode.TILEMAP, { 1, 0, 0, 0, 0, 0 })
    local celData
    local sprite = Host.fakeSprite({ width = 24, height = 16 })
    local layer = sprite:newLayer()
    layer.cel = function()
      return celData
    end
    local txCount = 0

    Sandbox.withEnv({
      hostDefaults = true,
      app = {
        sprite = sprite,
        layer = layer,
        frame = { frameNumber = 1 },
        transaction = function(_, fn)
          txCount = txCount + 1
          fn()
        end,
      },
      reload = { "src.document.clipboard" },
    }, function()
      local Clipboard = require("src.document.clipboard")
      local Model = require("src.document.model")
      local Profile = require("src.document.profile")
      local Validate = require("src.document.validate")

      withPatches({
        {
          Model,
          "editable",
          function()
            return "prof"
          end,
        },
        {
          Model,
          "geometry",
          function()
            return geometry
          end,
        },
        {
          Model,
          "coverage",
          function()
            return { firstCol = 0, firstRow = 0, columns = 3, rows = 2 }
          end,
        },
        {
          Model,
          "celOrigin",
          function()
            return 0, 0
          end,
        },
        {
          Model,
          "meta",
          function()
            return { fontProfileId = "prof" }
          end,
        },
        {
          Model,
          "celProfileId",
          function()
            return "prof", false
          end,
        },
        {
          Model,
          "expandTilemapCel",
          function()
            return image, celData, 0, 0
          end,
        },
        { Validate, "requireValid", function() end },
        { Profile, "invalidate", function() end },
        {
          Profile,
          "index",
          function()
            return {
              profile = { kind = "bitmap", cellWidth = 8, cellHeight = 8 },
              order = { "A" },
              glyphs = { A = { meta = {} } },
            }
          end,
        },
        {
          Profile,
          "decode",
          function(_, pixel)
            if pixel == 1 then
              return {
                glyphKey = "A",
                foregroundRGBA = "#ffffffff",
                backgroundRGBA = "#000000ff",
              },
                0
            end
            return nil
          end,
        },
        {
          Profile,
          "orientedTile",
          function()
            return 1
          end,
        },
      }, function()
        local function makeSelection(x, y, w, h)
          return Host.fakeSelection({ x = x, y = y, width = w, height = h })
        end

        -- 1. Copying empty space on a frame with no cel succeeds without error.
        celData = nil
        local emptyCopied = Clipboard.copy(sprite, layer, 1, makeSelection(8, 0, 16, 8))
        assert(#emptyCopied.cells == 2)
        assert(emptyCopied.cells[1].empty == true and emptyCopied.cells[1].col == 0)
        assert(emptyCopied.cells[2].empty == true and emptyCopied.cells[2].col == 1)

        -- Pasting empty cells onto an already empty frame is a clean no-op (no cel created).
        local emptyPrep =
          Clipboard.prepare(sprite, layer, 1, makeSelection(0, 0, 8, 8), emptyCopied)
        assert(emptyPrep.missing == 0 and not emptyPrep.needsSpace and #emptyPrep.writes == 2)
        Clipboard.apply(emptyPrep)
        assert(txCount == 0)

        -- 2. Pasting empty cells over an occupied cel clears those cells to 0.
        celData = { image = image, position = { x = 0, y = 0 } }
        local clearPrep =
          Clipboard.prepare(sprite, layer, 1, makeSelection(0, 0, 8, 8), emptyCopied)
        Clipboard.apply(clearPrep)
        assert(txCount == 1)
        assert(image:getPixel(0, 0) == 0 and image:getPixel(1, 0) == 0)

        -- 3. Copying mixed occupied + empty selection preserves both occupied and empty cells.
        image:drawPixel(0, 0, 1)
        image:drawPixel(1, 0, 0)
        image:drawPixel(2, 0, 1)
        local mixedCopied = Clipboard.copy(sprite, layer, 1, makeSelection(0, 0, 16, 8))
        assert(#mixedCopied.cells == 2)
        assert(mixedCopied.cells[1].glyph == "A" and not mixedCopied.cells[1].empty)
        assert(mixedCopied.cells[2].empty == true)
        local mixedPrep =
          Clipboard.prepare(sprite, layer, 1, makeSelection(8, 0, 8, 8), mixedCopied)
        Clipboard.apply(mixedPrep)
        assert(image:getPixel(1, 0) == 1 and image:getPixel(2, 0) == 0)

        -- 4. Copying a sub-cell empty marquee falls back to the covered cell without error.
        local subCell = Clipboard.copy(sprite, layer, 1, makeSelection(16, 0, 2, 2))
        assert(#subCell.cells == 1 and subCell.cells[1].empty == true)

        -- 4b. Disconnected sub-cell selections copy only intersecting cells, never an unselected midpoint.
        image:drawPixel(0, 0, 1)
        image:drawPixel(1, 0, 1)
        image:drawPixel(2, 0, 0)
        local disconnected = {
          isEmpty = false,
          bounds = { x = 0, y = 0, width = 17, height = 1 },
          contains = function(_, px, py)
            return py == 0 and (px == 0 or px == 16)
          end,
        }
        local sparseSub = Clipboard.copy(sprite, layer, 1, disconnected)
        assert(#sparseSub.cells == 2)
        assert(sparseSub.cells[1].col == 0 and sparseSub.cells[1].glyph == "A")
        assert(sparseSub.cells[2].col == 2 and sparseSub.cells[2].empty == true)

        -- 4c. Disconnected off-canvas pixels whose bounds span the canvas copy zero cells.
        local offCanvasSpan = {
          isEmpty = false,
          bounds = { x = -4, y = -4, width = 32, height = 24 },
          contains = function(_, px, py)
            return (px == -4 and py == -4) or (px == 27 and py == 19)
          end,
        }
        local noneCopied = Clipboard.copy(sprite, layer, 1, offCanvasSpan)
        assert(#noneCopied.cells == 0)

        -- 5. Pasting past the canvas edge clips naturally without error and ignores clipped missing glyphs.
        local overhang = {
          col = 0,
          row = 0,
          cells = {
            { col = 0, row = 0, glyph = "A", fg = "#ffffffff", bg = "#000000ff", flags = 0 },
            { col = 1, row = 0, glyph = "🦄", fg = "#ffffffff", bg = "#000000ff", flags = 0 },
          },
        }
        local clipped = Clipboard.prepare(sprite, layer, 1, makeSelection(16, 0, 8, 8), overhang)
        assert(
          #clipped.writes == 1 and clipped.writes[1].col == 2 and clipped.writes[1].glyph == "A"
        )
        assert(clipped.missing == 0)
        Clipboard.apply(clipped)
        assert(image:getPixel(2, 0) == 1)

        -- Completely off-canvas paste produces zero writes cleanly without error.
        local offCanvas = Clipboard.prepare(sprite, layer, 1, makeSelection(32, 0, 8, 8), overhang)
        assert(#offCanvas.writes == 0 and offCanvas.missing == 0)
        local txBefore = txCount
        Clipboard.apply(offCanvas)
        assert(txCount == txBefore)
      end)
    end)
  end)
end
