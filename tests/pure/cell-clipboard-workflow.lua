return function(test)
  test("copy requires an active Asemode selection", function()
    local oldApp = app
    local model = require("src.document.model")
    local oldTextLayer = model.textLayer
    local sprite, layer = { selection = { isEmpty = true } }, {}
    app = {
      sprite = sprite,
      layer = layer,
      isUIAvailable = true,
      command = { DeselectMask = { enabled = false }, ReselectMask = { enabled = false } },
    }
    rawset(model, "textLayer", function(s, l)
      return s == sprite and l == layer
    end)
    local document = require("src.ui.document_workflow").new({ drawing = {}, library = {} })
    assert(not document:canCopyCells())
    sprite.selection.isEmpty = false
    assert(document:canCopyCells())
    sprite.selection.isEmpty = true
    assert(not document:canCopyCells(), "empty selection enabled copy")
    sprite.selection.isEmpty = false
    app.layer = {}
    assert(not document:canCopyCells(), "ordinary layer enabled copy")
    rawset(model, "textLayer", oldTextLayer)
    app = oldApp
  end)

  test("cell paste confirms missing glyphs before changing the document", function()
    local oldApp = app
    local sprite, layer, selection = {}, {}, {}
    sprite.selection = selection
    local confirm, applied, cancels = 2, 0, 0
    app = {
      pixelColor = {},
      isUIAvailable = true,
      frame = 1,
      command = {
        DeselectMask = { enabled = true },
        ReselectMask = { enabled = false },
        Cancel = function(params)
          assert(params and params.type == "noop")
          cancels = cancels + 1
        end,
      },
      alert = function()
        return confirm
      end,
      tip = function() end,
      refresh = function() end,
    }
    local workflow = require("src.ui.document_workflow")
    local clipboard = require("src.document.clipboard")
    local oldCopy, oldPrepare, oldApply = clipboard.copy, clipboard.prepare, clipboard.apply
    rawset(clipboard, "copy", function()
      return { cells = { {}, {} } }
    end)
    rawset(clipboard, "prepare", function(_, _, _, selected, copied)
      assert(selected == selection and #copied.cells == 2)
      return { missing = 2 }
    end)
    rawset(clipboard, "apply", function()
      applied = applied + 1
    end)
    local drawing = {
      target = function()
        return sprite, layer
      end,
      ensureActive = function() end,
      flush = function() end,
      withSuppression = function(_, fn)
        fn()
      end,
    }
    local document = workflow.new({ drawing = drawing, library = {}, invalidate = function() end })
    document:copyCells()
    document:pasteCells()
    assert(applied == 0, "cancel changed the document")
    confirm = 1
    document:pasteCells()
    assert(applied == 1, "confirmed paste was not applied")
    assert(cancels == 3, "copy and paste should commit any floating selection move")
    clipboard.copy, clipboard.prepare, clipboard.apply = oldCopy, oldPrepare, oldApply
    app = oldApp
  end)

  test("copy and paste handle pure empty space and mixed occupied/empty regions", function()
    local oldApp, oldPoint = app, Point
    local Clipboard = require("src.document.clipboard")
    local Model = require("src.document.model")
    local Profile = require("src.document.profile")
    local Validate = require("src.document.validate")
    local oldEditable = Model.editable
    local oldGeometry = Model.geometry
    local oldCoverage = Model.coverage
    local oldCelOrigin = Model.celOrigin
    local oldExpand = Model.expandTilemapCel
    local oldMeta = Model.meta
    local oldCelProfileId = Model.celProfileId
    local oldIndex = Profile.index
    local oldDecode = Profile.decode
    local oldOriented = Profile.orientedTile
    local oldInvalidate = Profile.invalidate
    local oldRequireValid = Validate.requireValid

    local ok, err = pcall(function()
      local geometry = { cellWidth = 8, cellHeight = 8, originX = 0, originY = 0 }
      local grid = { [0] = { [0] = 1, [1] = 0, [2] = 0 }, [1] = { [0] = 0, [1] = 0, [2] = 0 } }
      local celData
      local function makeImage()
        return {
          width = 3,
          height = 2,
          getPixel = function(_, x, y)
            return (grid[y] and grid[y][x]) or 0
          end,
          drawPixel = function(_, x, y, v)
            grid[y] = grid[y] or {}
            grid[y][x] = v
          end,
        }
      end

      local sprite = { width = 24, height = 16 }
      local layer = {
        cel = function()
          return celData
        end,
      }
      local txCount = 0
      app = {
        sprite = sprite,
        layer = layer,
        frame = { frameNumber = 1 },
        transaction = function(_, fn)
          txCount = txCount + 1
          fn()
        end,
      }
      Point = function(x, y)
        return { x = x, y = y }
      end

      rawset(Model, "editable", function()
        return "prof"
      end)
      rawset(Model, "geometry", function()
        return geometry
      end)
      rawset(Model, "coverage", function()
        return { firstCol = 0, firstRow = 0, columns = 3, rows = 2 }
      end)
      rawset(Model, "celOrigin", function()
        return 0, 0
      end)
      rawset(Model, "meta", function()
        return { fontProfileId = "prof" }
      end)
      rawset(Model, "celProfileId", function()
        return "prof", false
      end)
      rawset(Model, "expandTilemapCel", function()
        return makeImage(), celData, 0, 0
      end)
      rawset(Validate, "requireValid", function() end)
      rawset(Profile, "invalidate", function() end)
      rawset(Profile, "index", function()
        return {
          profile = { kind = "bitmap", cellWidth = 8, cellHeight = 8 },
          order = { "A" },
          glyphs = { A = { meta = {} } },
        }
      end)
      rawset(Profile, "decode", function(_, pixel)
        if pixel == 1 then
          return {
            glyphKey = "A",
            foregroundRGBA = "#ffffffff",
            backgroundRGBA = "#000000ff",
          },
            0
        end
        return nil
      end)
      rawset(Profile, "orientedTile", function()
        return 1
      end)

      local function makeSelection(x, y, w, h)
        return {
          isEmpty = false,
          bounds = { x = x, y = y, width = w, height = h },
          contains = function(_, px, py)
            return px >= x and px < x + w and py >= y and py < y + h
          end,
        }
      end

      -- 1. Copying empty space on a frame with no cel succeeds without error.
      celData = nil
      local emptyCopied = Clipboard.copy(sprite, layer, 1, makeSelection(8, 0, 16, 8))
      assert(#emptyCopied.cells == 2)
      assert(emptyCopied.cells[1].empty == true and emptyCopied.cells[1].col == 0)
      assert(emptyCopied.cells[2].empty == true and emptyCopied.cells[2].col == 1)

      -- Pasting empty cells onto an already empty frame is a clean no-op (no cel created).
      local emptyPrep = Clipboard.prepare(sprite, layer, 1, makeSelection(0, 0, 8, 8), emptyCopied)
      assert(emptyPrep.missing == 0 and not emptyPrep.needsSpace and #emptyPrep.writes == 2)
      Clipboard.apply(emptyPrep)
      assert(txCount == 0)

      -- 2. Pasting empty cells over an occupied cel clears those cells to 0.
      celData = { image = makeImage(), position = { x = 0, y = 0 } }
      local clearPrep = Clipboard.prepare(sprite, layer, 1, makeSelection(0, 0, 8, 8), emptyCopied)
      Clipboard.apply(clearPrep)
      assert(txCount == 1)
      assert(grid[0][0] == 0 and grid[0][1] == 0)

      -- 3. Copying mixed occupied + empty selection preserves both occupied and empty cells.
      grid[0][0] = 1
      grid[0][1] = 0
      grid[0][2] = 1
      local mixedCopied = Clipboard.copy(sprite, layer, 1, makeSelection(0, 0, 16, 8))
      assert(#mixedCopied.cells == 2)
      assert(mixedCopied.cells[1].glyph == "A" and not mixedCopied.cells[1].empty)
      assert(mixedCopied.cells[2].empty == true)
      local mixedPrep = Clipboard.prepare(sprite, layer, 1, makeSelection(8, 0, 8, 8), mixedCopied)
      Clipboard.apply(mixedPrep)
      assert(grid[0][1] == 1 and grid[0][2] == 0)

      -- 4. Copying a sub-cell empty marquee falls back to the covered cell without error.
      local subCell = Clipboard.copy(sprite, layer, 1, makeSelection(16, 0, 2, 2))
      assert(#subCell.cells == 1 and subCell.cells[1].empty == true)

      -- 4b. Disconnected sub-cell selections copy only intersecting cells, never an unselected midpoint.
      grid[0][0] = 1
      grid[0][1] = 1
      grid[0][2] = 0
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
      assert(#clipped.writes == 1 and clipped.writes[1].col == 2 and clipped.writes[1].glyph == "A")
      assert(clipped.missing == 0)
      Clipboard.apply(clipped)
      assert(grid[0][2] == 1)

      -- Completely off-canvas paste produces zero writes cleanly without error.
      local offCanvas = Clipboard.prepare(sprite, layer, 1, makeSelection(32, 0, 8, 8), overhang)
      assert(#offCanvas.writes == 0 and offCanvas.missing == 0)
      local txBefore = txCount
      Clipboard.apply(offCanvas)
      assert(txCount == txBefore)
    end)

    rawset(Model, "editable", oldEditable)
    rawset(Model, "geometry", oldGeometry)
    rawset(Model, "coverage", oldCoverage)
    rawset(Model, "celOrigin", oldCelOrigin)
    rawset(Model, "expandTilemapCel", oldExpand)
    rawset(Model, "meta", oldMeta)
    rawset(Model, "celProfileId", oldCelProfileId)
    rawset(Profile, "index", oldIndex)
    rawset(Profile, "decode", oldDecode)
    rawset(Profile, "orientedTile", oldOriented)
    rawset(Profile, "invalidate", oldInvalidate)
    rawset(Validate, "requireValid", oldRequireValid)
    app, Point = oldApp, oldPoint
    if not ok then
      error(err)
    end
  end)
end
