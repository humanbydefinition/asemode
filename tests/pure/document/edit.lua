local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

local function withFakeHost(reload, fn)
  local unlinked = {}
  return Sandbox.withEnv({
    hostDefaults = true,
    globals = {
      Image = Host.fakeImage,
    },
    app = {
      command = {
        UnlinkCel = function()
          local cel = app.layer and app.frame and app.layer:cel(app.frame.frameNumber)
          if cel then
            unlinked[#unlinked + 1] = cel
            cel.image = cel.image:clone()
          end
          return true
        end,
      },
    },
    reload = reload,
  }, function()
    return fn(unlinked)
  end)
end

local function withReplaceEnv(opts, fn)
  local options = opts or {}
  local appOverrides = {
    frame = 1,
    refresh = options.refresh or function() end,
  }
  for k, v in pairs(options.app or {}) do
    appOverrides[k] = v
  end
  return Sandbox.withEnv({
    hostDefaults = true,
    app = appOverrides,
    globals = options.globals,
    modules = options.modules,
  }, fn)
end

return function(test)
  test(
    "Edit.previewGridSize and Edit.resizeGrid compute canvas bounds and update sprite",
    function()
      withFakeHost({
        "src.document.base",
        "src.document.transforms",
        "src.document.profile",
        "src.document.stamp_state",
        "src.document.remap",
        "src.document.migrate",
        "src.document.model",
        "src.document.validate",
        "src.document.edit",
      }, function()
        local Edit = require("src.document.edit")
        local sprite = Host.fakeSprite({
          width = 32,
          height = 24,
          meta = {
            schemaVersion = 2,
            cellWidth = 8,
            cellHeight = 8,
            originX = 0,
            originY = 0,
            background = "transparent",
          },
        })
        local grow = Edit.previewGridSize(sprite, 6, 4)
        assert(grow.width == 48 and grow.height == 32 and grow.expandsRight and grow.expandsBottom)
        local shrink = Edit.previewGridSize(sprite, 2, 2)
        assert(
          shrink.width == 16 and shrink.height == 16 and shrink.hidesRight and shrink.hidesBottom
        )
        local cols, rows = Edit.resizeGrid(sprite, 6, 4)
        assert(cols == 6 and rows == 4 and sprite.width == 48 and sprite.height == 32)
      end)
    end
  )

  test("selectedCells captures occupied cells inside the selection bounding box", function()
    withReplaceEnv({
      modules = {
        ["src.document.model"] = {
          editable = function() end,
          geometry = function()
            return { cellWidth = 8, cellHeight = 8 }
          end,
        },
        ["src.document.validate"] = {
          requireValid = function() end,
        },
        ["src.document.profile"] = {
          decode = function(_, tile)
            if tile == 0 then
              return nil, 0
            end
            return {
              glyphKey = tile == 1 and "A" or "B",
              foregroundRGBA = "#ffffffff",
              backgroundRGBA = "#000000ff",
            },
              tile == 2 and 0x10000000 or 0
          end,
        },
        ["src.document.edit"] = Sandbox.NIL,
      },
    }, function()
      local Edit = require("src.document.edit")

      local image = Host.fakeImage(4, 4, ColorMode.TILEMAP)
      image:drawPixel(0, 0, 1) -- outside selection (center 4,4)
      image:drawPixel(2, 1, 2) -- inside selection (center 20,12)
      image:drawPixel(1, 1, 1) -- inside selection (center 12,12)
      image:drawPixel(1, 2, 0) -- inside selection, but empty (tile 0)
      local cel = {
        position = Point(0, 0),
        image = image,
      }
      local sprite = Host.fakeSprite({ width = 32, height = 32 })
      sprite.selection = Host.fakeSelection({ x = 8, y = 8, width = 16, height = 16 })
      local layer = sprite:newLayer()
      layer.cel = function()
        return cel
      end
      local result = Edit.selectedCells(sprite, layer, 1)
      assert(result.count == 2)
      assert(result.minCol == 1 and result.minRow == 1)
      assert(result.columns == 2 and result.rows == 1)
      assert(result.cells[1].col == 1 and result.cells[1].glyphKey == "A")
      assert(
        result.cells[2].col == 2
          and result.cells[2].glyphKey == "B"
          and result.cells[2].flags == 0x10000000
      )
    end)
  end)

  test("replacement applies primary orientation and preserves it for color-only edits", function()
    local captured, collected
    withReplaceEnv({
      modules = {
        ["src.document.model"] = {
          editable = function()
            return "font"
          end,
        },
        ["src.document.profile"] = {
          orientedTile = function(_, _, _, _, _, flags)
            captured = flags
            return 1
          end,
        },
        ["src.document.edit"] = Sandbox.NIL,
      },
    }, function()
      local Edit = require("src.document.edit")
      Sandbox.withPatch(Edit, "change", function(_, _, _, transform, collectTiles)
        collected = collectTiles
        return transform(
          { glyphKey = "A", foregroundRGBA = "fg", backgroundRGBA = "bg" },
          0x10000000
        )
      end, function()
        for _, flags in ipairs({ 0, 0x10000000, 0x20000000, 0x60000000 }) do
          Edit.recolor({}, {}, 1, nil, nil, "A", flags)
          assert(captured == flags and collected == true)
        end
        Edit.recolor({}, {}, 1, "fg", nil, nil)
        assert(captured == 0x10000000 and collected == false)
      end)
    end)
  end)
end
