local Builders = require("tests.pure.helpers.builders")
local DialogFake = require("tests.pure.helpers.dialog_fake")
local GcFake = require("tests.pure.helpers.gc_fake")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  local Panel = require("src.ui.import_clipped_fonts")

  local function paintCanvas(widget, width, height)
    local gc = GcFake.paintCanvas(widget, width or widget.width, height or widget.height, {
      themeMode = "light",
    })
    local texts = {}
    for _, entry in ipairs(gc.texts) do
      texts[#texts + 1] = entry.text
    end
    return table.concat(texts, "\n")
  end

  local function source(key, name, options)
    options = options or {}
    local fitted = options.fitted == true
    local clipped = options.clipped or 379
    local pixels = fitted and (options.fitPx or 4) or (options.pixels or 8)
    local profile = {
      name = name,
      kind = options.kind == "TILESET" and "tileset" or "truetype",
      pixelSize = pixels,
      naturalWidth = fitted and pixels or 8,
      naturalHeight = fitted and pixels or 8,
      cellWidth = 4,
      cellHeight = 8,
      clippedGlyphs = fitted and (options.currentClipped or 0) or clipped,
      fit = fitted and { primaryClipped = options.primaryClipped or 0, scope = "Used" } or nil,
    }
    return {
      key = key,
      name = name,
      kind = options.kind or "FONT",
      requested = options.requested or (options.kind == "TILESET" and "Native RGBA" or "8 px"),
      requestedPx = options.kind ~= "TILESET" and (options.pixels or 8) or nil,
      listMeta = options.listMeta or (options.kind == "TILESET" and "RGBA" or "8 px"),
      natural = options.natural or "8×8 px",
      glyphs = options.glyphs or 386,
      missing = options.missing or 0,
      clipped = clipped,
      fitSupported = options.fitSupported ~= false,
      layers = options.layers or { "F1·HUD", "F2·HUD" },
      fitted = fitted,
      job = Builders.fontJob({ profile = profile, glyphs = {}, masks = {}, fit = profile.fit }),
    }
  end

  test(
    "clipped fonts panel inspects multiple sources, fits in place, and hides redundant actions",
    function()
      Sandbox.withEnv({ hostDefaults = true }, function()
        local d = DialogFake.new()
        local widgets = d.controls
        local actions = {}
        local atascii = source("atascii", "ATASCII", {
          clipped = 379,
          missing = 1,
          layers = { "F1·HUD", "F2·HUD", "F3·HUD" },
        })
        local rook =
          source("rook", "Rook", { clipped = 247, glyphs = 256, layers = { "F2·Title" } })
        local tileset = source("ursa", "UrsaFont", {
          kind = "TILESET",
          clipped = 96,
          glyphs = 256,
          requested = "Native RGBA",
          listMeta = "RGBA",
          layers = { "F3·Map" },
          fitSupported = false,
        })
        local panel = Panel.create({
          dialog = d,
          fileName = "arcade-kit.textmode.json",
          cellWidth = 4,
          cellHeight = 8,
          sources = { atascii, rook, tileset },
          onAction = function(action, key)
            actions[#actions + 1] = { action = action, key = key }
          end,
        })
        panel:show()
        assert(d.shown and d.showOptions.wait == false and not d.showOptions.autoscrollbars)
        assert(widgets.fitSelected.enabled)
        assert(widgets.fitAll.visible and widgets.fitAll.enabled)
        assert(widgets.resetFit.visible and not widgets.resetFit.enabled)

        local paint = paintCanvas(widgets.clippedFontsBody, Panel.WIDTH, Panel.HEIGHT)
        for _, needle in ipairs({
          "arcade-kit.textmode.json",
          "ATASCII",
          "379",
          "F1·HUD",
          "F2·HUD",
          "+1",
        }) do
          assert(paint:find(needle, 1, true), "missing painted text: " .. needle .. "\n" .. paint)
        end
        assert(
          not paint:find("F3·HUD", 1, true),
          "Used by must cap labeled pills at 2 and fold the rest into +N"
        )

        -- Select row 2 (Rook) and row 3 (non-fittable tileset).
        widgets.clippedFontsBody.onmousedown({ x = 20, y = 27 + 28 + 6 })
        assert(widgets.fitSelected.enabled)
        widgets.clippedFontsBody.onmousedown({ x = 20, y = 27 + 56 + 6 })
        assert(not widgets.fitSelected.enabled)

        -- Fit ATASCII enters pending state and calls back into the import workflow.
        widgets.clippedFontsBody.onmousedown({ x = 20, y = 26 + 6 })
        assert(widgets.fitSelected.enabled)
        widgets.fitSelected.onclick()
        assert(#actions == 1 and actions[1].action == "toggle" and actions[1].key == "atascii")
        assert(not widgets.fitSelected.enabled and not widgets.fitAll.enabled)

        -- Refreshed fitted source re-enables actions and shows size transition (8 -> 4).
        local fittedAtascii = source("atascii", "ATASCII", {
          clipped = 379,
          missing = 1,
          fitted = true,
          primaryClipped = 0,
          currentClipped = 0,
        })
        panel:update({
          sources = { fittedAtascii, rook, tileset },
          cellWidth = 4,
          cellHeight = 8,
        })
        assert(widgets.fitSelected.enabled)
        assert(widgets.resetFit.visible and widgets.resetFit.enabled)
        assert(widgets.fitAll.enabled)
        local fittedPaint = paintCanvas(widgets.clippedFontsBody, Panel.WIDTH, Panel.HEIGHT)
        assert(fittedPaint:find("8 -> 4", 1, true), fittedPaint)

        -- Single-source panel hides redundant batch buttons (Fit all and Reset fit).
        panel:update({ sources = { atascii }, cellWidth = 4, cellHeight = 8 })
        assert(not widgets.fitAll.visible)
        assert(not widgets.resetFit.visible)
        panel:update({ sources = { fittedAtascii }, cellWidth = 4, cellHeight = 8 })
        assert(not widgets.fitAll.visible)
        assert(not widgets.resetFit.visible)
        assert(widgets.fitSelected.enabled)

        -- Error state disables fitting actions cleanly.
        panel:setError("Import check failed")
        assert(not widgets.fitSelected.enabled)
        local errorPaint = paintCanvas(widgets.clippedFontsBody, Panel.WIDTH, Panel.HEIGHT)
        assert(errorPaint:find("Import check failed", 1, true))
        panel:close()
        assert(d.closed)
      end)
    end
  )

  test("clipped fonts panel builds sources from plans and retains fitted entries", function()
    Sandbox.withEnv({ hostDefaults = true }, function()
      local records = {}
      local job = Builders.fontJob({
        profile = {
          name = "ATASCII",
          kind = "truetype",
          pixelSize = 8,
          naturalWidth = 8,
          naturalHeight = 8,
          cellWidth = 4,
          cellHeight = 8,
          clippedGlyphs = 12,
        },
        glyphs = { { renderFallback = true }, { renderFallback = false } },
        masks = {},
      })
      local fontEntry = { job = job }
      local plan = {
        fonts = { fontEntry },
        layers = { { font = fontEntry, frameIndex = 1, name = "HUD" } },
      }
      local built = Panel.buildSources(plan, { [job] = "atascii" }, {}, records, function(text)
        return text
      end)
      assert(#built == 1 and built[1].missing == 1 and built[1].layers[1] == "F1·HUD")

      local fittedJob = Builders.fontJob({
        profile = {
          name = "ATASCII",
          kind = "truetype",
          pixelSize = 4,
          naturalWidth = 4,
          naturalHeight = 4,
          cellWidth = 4,
          cellHeight = 8,
          clippedGlyphs = 0,
        },
        glyphs = job.glyphs,
        masks = {},
      })
      local fittedPlan = {
        fonts = { { job = fittedJob } },
        layers = { { font = { job = fittedJob }, frameIndex = 1, name = "HUD" } },
      }
      fittedPlan.layers[1].font = fittedPlan.fonts[1]
      local builtFitted = Panel.buildSources(
        fittedPlan,
        { [fittedJob] = "atascii" },
        { atascii = true },
        records,
        function(text)
          return text
        end
      )
      assert(#builtFitted == 1 and builtFitted[1].fitted and builtFitted[1].requestedPx == 8)
    end)
  end)
end
