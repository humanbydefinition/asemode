local Builders = require("tests.pure.helpers.builders")
local GcFake = require("tests.pure.helpers.gc_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  local Preview = require("src.ui.font_preview")
  local Metrics = require("src.fonts.metrics")
  local profile = {
    kind = "truetype",
    cellWidth = 8,
    cellHeight = 8,
    originX = 0,
    baseline = 6,
    scale = 1,
  }
  local function glyph(key, xMax)
    return {
      glyphKey = key,
      contours = { {} },
      xMin = 0,
      xMax = xMax or 8,
      yMin = -2,
      yMax = 6,
      offsetX = 0,
    }
  end

  local function countFilledColor(gc, color)
    local count = 0
    for _, entry in ipairs(gc.filledRects) do
      if entry.color == color then
        count = count + 1
      end
    end
    return count
  end

  local withFixture = Builders.withDrawingFixture

  test("font preview prioritizes clipped outlines and representative glyphs", function()
    local glyphs = { glyph("!"), glyph("A"), glyph("g"), glyph("Z", 9) }
    local masks = { {}, {}, {}, {} }
    local job = { profile = profile, glyphs = glyphs, masks = masks }
    local sample = Preview.sample(job)
    assert(sample[1].key == "Z" and sample[1].clipped and sample[1].index == 4)
    assert(sample[2].key == "A" and sample[3].key == "g")
    assert(not sample[2].clipped and not Metrics.isClipped(profile, glyphs[2]))
    assert(job.masks == masks and job.glyphs == glyphs and glyphs[4].xMax == 9)
  end)

  test("font preview limits the sample and prioritizes clipping", function()
    local glyphs, masks = {}, {}
    for i = 1, 10 do
      glyphs[i], masks[i] = glyph(tostring(i), 9), {}
    end
    local sample = Preview.sample({ profile = profile, glyphs = glyphs, masks = masks })
    assert(#sample == 8)
    for i, item in ipairs(sample) do
      assert(item.index == i and item.clipped and item.edges.right)
    end
  end)

  test("ATASCII preview marks only the edges exceeded by each sampled outline", function()
    local job = require("src.fonts.loader").bundled("atascii", {
      pixelSize = 16,
      cellWidth = 8,
      cellHeight = 8,
    })
    for i in ipairs(job.glyphs) do
      job.masks[i] = {}
    end
    local sample = Preview.sample(job)
    assert(sample[1].key == "!" and sample[1].edges.right and sample[1].edges.bottom)
    assert(sample[2].key == '"' and sample[2].edges.right and not sample[2].edges.bottom)
    assert(sample[7].key == "'" and sample[7].edges.right and not sample[7].edges.bottom)
    for _, item in ipairs(sample) do
      assert(not item.edges.left and not item.edges.top)
    end
  end)

  test("font preview isolates overflow pixels and bounds extreme geometry", function()
    local measured
    local pc = Host.pixelColor()
    local amber = pc.rgba(255, 193, 72, 255)
    Sandbox.withEnv({
      hostDefaults = true,
      globals = {
        Image = Host.fakeImage,
      },
    }, function()
      local Render = require("src.fonts.render")
      Sandbox.withPatch(Render, "mask", function(_, measuredProfile)
        measured = measuredProfile
        return {
          getPixel = function()
            return pc.rgba(255, 255, 255, 255)
          end,
        }
      end, function()
        local g = glyph("A", 10)
        g.xMin, g.yMax, g.yMin = -2, 7, -3
        local job = { profile = profile, glyphs = { g } }
        local sample = { { index = 1, clipped = true } }
        local extent = Preview.prepare(job, sample)
        assert(extent.left == 2 and extent.right == 2 and extent.top == 1 and extent.bottom == 1)
        assert(measured.originX == 2 and measured.baseline == 7)
        local img = sample[1].overflow
        assert(img.width == 12 and img.height == 10)
        assert(img:getPixel(0, 0) == amber and img:getPixel(2, 1) == 0)
        assert(img:getPixel(10, 1) == amber and img:getPixel(2, 9) == amber)
        g.xMax = 10000
        local limited = Preview.prepare(job, sample)
        assert(limited.right == 128 and sample[1].overflow.width == 138)
      end)
    end)
  end)

  test("font preview draws overflow around the original cell mask", function()
    Sandbox.withEnv({ globals = { Rectangle = Host.Rectangle } }, function()
      local gc = GcFake.new({
        width = Preview.WIDTH,
        height = Preview.HEIGHT,
        theme = { color = { editor_face = "background", selected = "border" } },
      })
      local overflowIdx, cellIdx
      local drawImage = gc.drawImage
      function gc:drawImage(image, a, b, ...)
        local idx = #self.images + 1
        if image.kind == "overflow" then
          overflowIdx = idx
        elseif image.kind == "cell" then
          cellIdx = idx
        end
        return drawImage(self, image, a, b, ...)
      end
      local overflow = { kind = "overflow", width = 12, height = 10 }
      local mask = { kind = "cell" }
      local extent = { left = 2, right = 2, top = 1, bottom = 1 }
      Preview.paint(gc, { profile = profile, masks = { mask } }, {
        { index = 1, overflow = overflow, padding = extent },
      }, extent)
      assert(overflowIdx and cellIdx and overflowIdx < cellIdx)
      assert(gc.strokedRects[1].color == "border")
      local outer, inner = gc.images[overflowIdx].dstRect, gc.images[cellIdx].dstRect
      assert(outer.x < inner.x and outer.y < inner.y)
      assert(outer.x + outer.width > inner.x + inner.width)
      assert(outer.y + outer.height > inner.y + inner.height)
    end)
  end)

  test("unclipped preview uses the compact layout and theme border", function()
    Sandbox.withEnv({ globals = { Rectangle = Host.Rectangle } }, function()
      local gc = GcFake.new({
        width = Preview.COMPACT_WIDTH,
        height = Preview.COMPACT_HEIGHT,
        theme = {
          color = { editor_face = "surface", selected = "selection", button_selected_text = "text" },
        },
      })
      local clean = { cellWidth = 8, cellHeight = 8, baseline = 6, clippedGlyphs = 0 }
      Preview.paint(gc, { profile = clean, masks = { {} } }, { { index = 1 } })
      assert(#gc.strokedRects == 1 and gc.strokedRects[1].color == "selection")
      local rect = gc.strokedRects[1].rect
      assert(
        rect.width == rect.height
          and rect.width > clean.cellWidth
          and rect.height < Preview.COMPACT_HEIGHT
      )
      assert(countFilledColor(gc, "text") == 2)
    end)
  end)

  test("font preview paints embedded previews with custom outline and baseline options", function()
    Sandbox.withEnv({ globals = { Rectangle = Host.Rectangle } }, function()
      local gc = GcFake.new({
        width = 512,
        height = 305,
        theme = {
          color = {
            editor_face = "surface",
            selected = "selection",
            button_selected_text = "text",
          },
        },
      })
      local clean = {
        cellWidth = 8,
        cellHeight = 8,
        baseline = 6,
        clippedGlyphs = 0,
        originX = 0,
        scale = 1,
      }
      Preview.paint(gc, { profile = clean, masks = { {} } }, { { index = 1 } }, nil, {
        x = 20,
        y = 30,
        width = 200,
        height = 100,
        maxScale = 5,
        compact = true,
        outlineColor = "muted",
        showBaseline = false,
      })
      assert(gc.themeRects[1])
      assert(
        gc.themeRects[1].rect.x == 20
          and gc.themeRects[1].rect.y == 30
          and gc.themeRects[1].rect.width == 200
          and gc.themeRects[1].rect.height == 100
      )
      assert(#gc.strokedRects == 1 and gc.strokedRects[1].color == "muted")
      assert(gc.strokedRects[1].rect.x > 20 and gc.strokedRects[1].rect.y > 30)
      assert(countFilledColor(gc, "text") == 0, "embedded fitted previews can hide baseline ticks")
    end)
  end)

  test("font preview skips missing and blank outlines and accepts bitmap glyphs", function()
    local job = {
      profile = profile,
      glyphs = {
        { glyphKey = "A", renderFallback = "space", contours = {} },
        { glyphKey = " ", contours = {} },
        { glyphKey = "B", contours = {} },
        { glyphKey = "g", sheetIndex = 0 },
        { glyphKey = " ", contours = { {} }, xMin = 0, xMax = 9, yMin = -2, yMax = 6 },
      },
      masks = { {}, {}, {}, {}, {} },
    }
    local sample = Preview.sample(job)
    assert(#sample == 2 and sample[1].index == 5 and sample[1].edges.right)
    assert(sample[2].key == "g" and not sample[2].clipped)
    job.glyphs[4].renderFallback = "space"
    assert(#Preview.sample(job) == 1)
  end)

  test("unclipped font preview uses the compact canvas size without a label gutter", function()
    withFixture(function(ctx)
      ctx.workflow:preview(ctx.job, function() end)
      assert(ctx.lastDialog.canvasWidget.width == Preview.COMPACT_WIDTH)
      assert(ctx.lastDialog.canvasWidget.height == Preview.COMPACT_HEIGHT)
      for _, spec in ipairs(ctx.lastDialog.labels) do
        assert(spec.label == nil, "font preview info rows must not reserve a native label gutter")
      end
    end)
  end)

  test("font preview shows cel scope and linked-cel unlink notices", function()
    withFixture(function(ctx)
      ctx.workflow:preview(ctx.job, function() end, nil, nil, {
        label = "Frame 3",
        linked = true,
      })
      local foundScope, foundLinked
      for _, spec in ipairs(ctx.lastDialog.labels) do
        if type(spec.text) == "string" then
          foundScope = foundScope or spec.text == "Frame 3"
          foundLinked = foundLinked or spec.text:lower():find("unlink", 1, true) ~= nil
        end
      end
      assert(foundScope and foundLinked)
      ctx.lastDialog:close()
    end)
  end)

  test("font preview connects clipping diagnostics to the canvas and confirmation", function()
    withFixture(function(ctx)
      Sandbox.withPatch(_G, "Image", Host.fakeImage, function()
        local clippedJob = Builders.clippedJob({
          profile = {
            name = "Clipped",
            cellWidth = 8,
            cellHeight = 8,
            naturalWidth = 9,
            naturalHeight = 8,
            baseline = 6,
          },
          glyphs = {
            { glyphKey = "A", contours = { {} }, xMin = 0, xMax = 9, yMin = -2, yMax = 6 },
          },
          masks = { Host.fakeImage(8, 8, 0) },
        })
        local confirmed
        ctx.workflow:preview(clippedJob, function(result, allowClipping)
          confirmed = result == clippedJob and allowClipping
        end)
        assert(
          ctx.lastDialog.canvasWidget.width == Preview.WIDTH
            and ctx.lastDialog.canvasWidget.height == Preview.HEIGHT
        )
        ctx.lastDialog:click("Use font")
        assert(confirmed and ctx.lastDialog.closed)
      end)
    end)
  end)
end
