return function(test)
  local Panel = require("src.ui.import_clipped_fonts")

  local COLORS = {
    window_face = { red = 210, green = 201, blue = 188, alpha = 255 },
    editor_face = { red = 91, green = 78, blue = 90, alpha = 255 },
    text = { red = 20, green = 18, blue = 16, alpha = 255 },
    selected = { red = 217, green = 93, blue = 83, alpha = 255 },
    selected_text = { red = 255, green = 255, blue = 255, alpha = 255 },
    button_normal_text = { red = 20, green = 18, blue = 16, alpha = 255 },
    button_selected_text = { red = 255, green = 255, blue = 255, alpha = 255 },
    disabled = { red = 140, green = 132, blue = 120, alpha = 255 },
  }

  local function makeDialog()
    local widgets = {}
    local d = { repaints = 0 }
    function d:canvas(spec)
      if spec.id then
        widgets[spec.id] = spec
      end
      return d
    end
    function d:separator(spec)
      if spec and spec.id then
        widgets[spec.id] = spec
      end
      return d
    end
    function d:button(spec)
      if spec.id then
        widgets[spec.id] = spec
      end
      return d
    end
    function d:newrow()
      return d
    end
    function d:samerow()
      return d
    end
    function d:repaint()
      self.repaints = self.repaints + 1
    end
    function d:modify(spec)
      local widget = assert(widgets[spec.id], "Unknown widget " .. tostring(spec.id))
      for key, value in pairs(spec) do
        widget[key] = value
      end
      return d
    end
    function d:show(spec)
      self.shown = spec
    end
    function d:close()
      self.closed = true
    end
    return d, widgets
  end

  local function paintCanvas(widget, width, height)
    local texts = {}
    local gc = {
      width = width or widget.width,
      height = height or widget.height,
      theme = { color = COLORS },
    }
    function gc:measureText(text)
      return { width = math.floor(#text * 4.2), height = 8 }
    end
    function gc:fillRect() end
    function gc:strokeRect() end
    function gc:drawThemeRect() end
    function gc:drawImage() end
    function gc:fillText(text)
      texts[#texts + 1] = text
    end
    widget.onpaint({ context = gc })
    return table.concat(texts, "\n")
  end

  local function makeJob(profile)
    return {
      profile = profile,
      glyphs = {},
      masks = {},
      fit = profile.fit,
    }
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
      job = makeJob(profile),
    }
  end

  test(
    "clipped fonts panel inspects multiple sources, fits in place, and hides redundant actions",
    function()
      local oldRectangle = Rectangle
      Rectangle = function(x, y, width, height)
        return { x = x, y = y, width = width, height = height }
      end
      local ok, err = pcall(function()
        local d, widgets = makeDialog()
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
        assert(d.shown and d.shown.wait == false and not d.shown.autoscrollbars)
        assert(
          widgets.clippedFontsBody.width == Panel.WIDTH
            and widgets.clippedFontsBody.height == Panel.HEIGHT
        )
        assert(widgets.fitSelected.text == "Fit ATASCII" and widgets.fitSelected.enabled)
        assert(
          widgets.fitAll.visible and widgets.fitAll.text == "Fit all (2)" and widgets.fitAll.enabled
        )
        assert(widgets.resetFit.visible and not widgets.resetFit.enabled)

        local paint = paintCanvas(widgets.clippedFontsBody, Panel.WIDTH, Panel.HEIGHT)
        for _, needle in ipairs({
          "arcade-kit.textmode.json",
          "Target 4×8 px · 3 sources clip",
          "ATASCII",
          "379",
          "May clip",
          "4×8 cell",
          "Clipped pixels",
          "379 of 386 clip",
          "Natural 8×8 px",
          "1 missing",
          "Used by",
          "F1·HUD",
          "F2·HUD",
          "+1",
          "Fit scales ATASCII down to fit 4×8 px cells",
        }) do
          assert(paint:find(needle, 1, true), "missing painted text: " .. needle .. "\n" .. paint)
        end
        assert(
          not paint:find("F3·HUD", 1, true),
          "Used by must cap labeled pills at 2 and fold the rest into +N"
        )

        -- Select row 2 (Rook) and row 3 (non-fittable tileset).
        widgets.clippedFontsBody.onmousedown({ x = 20, y = 27 + 28 + 6 })
        assert(widgets.fitSelected.text == "Fit Rook" and widgets.fitSelected.enabled)
        widgets.clippedFontsBody.onmousedown({ x = 20, y = 27 + 56 + 6 })
        assert(widgets.fitSelected.text == "Fit unavailable" and not widgets.fitSelected.enabled)
        local tilesetPaint = paintCanvas(widgets.clippedFontsBody, Panel.WIDTH, Panel.HEIGHT)
        assert(tilesetPaint:find("Tileset", 1, true) and tilesetPaint:find("Clipped tile", 1, true))

        -- Fit ATASCII enters pending state and calls back into the import workflow.
        widgets.clippedFontsBody.onmousedown({ x = 20, y = 26 + 6 })
        assert(widgets.fitSelected.text == "Fit ATASCII")
        widgets.fitSelected.onclick()
        assert(#actions == 1 and actions[1].action == "toggle" and actions[1].key == "atascii")
        assert(not widgets.fitSelected.enabled and not widgets.fitAll.enabled)
        local pendingPaint = paintCanvas(widgets.clippedFontsBody, Panel.WIDTH, Panel.HEIGHT)
        assert(pendingPaint:find("Checking import choices...", 1, true))

        -- Refreshed fitted source shows explicit size transition (8 -> 4 px).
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
        assert(widgets.fitSelected.text == "Undo fit" and widgets.fitSelected.enabled)
        assert(widgets.resetFit.visible and widgets.resetFit.enabled)
        assert(widgets.fitAll.text == "Fit all (1)" and widgets.fitAll.enabled)
        local fittedPaint = paintCanvas(widgets.clippedFontsBody, Panel.WIDTH, Panel.HEIGHT)
        for _, needle in ipairs({
          "Target 4×8 px · 2 sources clip",
          "8 -> 4 px",
          "Fits",
          "No overflow",
          "0 of 386 clip",
          "Fitted to 4 px.",
          "Lower half of cell stays empty.",
        }) do
          assert(
            fittedPaint:find(needle, 1, true),
            "missing fitted text: " .. needle .. "\n" .. fittedPaint
          )
        end

        -- Single-source panel hides redundant batch buttons (Fit all and Reset fit).
        panel:update({ sources = { atascii }, cellWidth = 4, cellHeight = 8 })
        assert(not widgets.fitAll.visible)
        assert(not widgets.resetFit.visible)
        panel:update({ sources = { fittedAtascii }, cellWidth = 4, cellHeight = 8 })
        assert(not widgets.fitAll.visible)
        assert(not widgets.resetFit.visible)
        assert(widgets.fitSelected.text == "Undo fit" and widgets.fitSelected.enabled)
        local singlePaint = paintCanvas(widgets.clippedFontsBody, Panel.WIDTH, Panel.HEIGHT)
        assert(singlePaint:find("Target 4×8 px · All fit", 1, true))

        -- Error state disables fitting actions cleanly.
        panel:setError("Import check failed")
        assert(not widgets.fitSelected.enabled)
        local errorPaint = paintCanvas(widgets.clippedFontsBody, Panel.WIDTH, Panel.HEIGHT)
        assert(errorPaint:find("Could not check fit: Import check failed", 1, true))
        panel:close()
        assert(d.closed)
      end)
      Rectangle = oldRectangle
      assert(ok, err)
    end
  )

  test(
    "clipped fonts panel scrolls, navigates by keyboard, and builds sources from plans",
    function()
      local oldRectangle = Rectangle
      Rectangle = function(x, y, width, height)
        return { x = x, y = y, width = width, height = height }
      end
      local ok, err = pcall(function()
        -- Verify pure source projection preserves fitted sources and prunes removed ones.
        local records = {}
        local job = {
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
        }
        local fontEntry = { job = job }
        local plan = {
          fonts = { fontEntry },
          layers = { { font = fontEntry, frameIndex = 1, name = "HUD" } },
        }
        local built = Panel.buildSources(plan, { [job] = "atascii" }, {}, records, function(text)
          return text
        end)
        assert(#built == 1 and built[1].missing == 1 and built[1].layers[1] == "F1·HUD")

        -- Fitted version still appears in the panel so users can undo fit in place.
        local fittedJob = {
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
        }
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

        -- Long list scrolling and keyboard navigation.
        local d, widgets = makeDialog()
        local sources = {}
        for i = 1, 10 do
          sources[i] = source("s" .. i, "Font " .. i, { clipped = i * 10, glyphs = 100 })
        end
        Panel.create({
          dialog = d,
          fileName = "long-list.textmode.json",
          cellWidth = 4,
          cellHeight = 8,
          sources = sources,
          onAction = function() end,
        })
        local paint = paintCanvas(widgets.clippedFontsBody, Panel.WIDTH, Panel.HEIGHT)
        assert(paint:find("Font 1", 1, true) and not paint:find("Font 10", 1, true))

        widgets.clippedFontsBody.onkeydown({ code = "End" })
        assert(widgets.fitSelected.text == "Fit Font 10")
        paint = paintCanvas(widgets.clippedFontsBody, Panel.WIDTH, Panel.HEIGHT)
        assert(paint:find("Font 10", 1, true) and not paint:find("Font 2", 1, true))

        widgets.clippedFontsBody.onkeydown({ code = "Home" })
        assert(widgets.fitSelected.text == "Fit Font 1")
        widgets.clippedFontsBody.onwheel({ deltaY = 1 })
        paint = paintCanvas(widgets.clippedFontsBody, Panel.WIDTH, Panel.HEIGHT)
        assert(widgets.fitSelected.text == "Fit Font 1")
        assert(paint:find("Font 3", 1, true))
      end)
      Rectangle = oldRectangle
      assert(ok, err)
    end
  )
end
