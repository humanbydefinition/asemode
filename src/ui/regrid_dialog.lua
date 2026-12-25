local U = require("src.core.util")
local M = {}

---Open the Grid and Cell Size dialog for the active document.
---@param deps table Host services and UI callbacks.
---@param services table `{ Model, Edit, drawing, resolveUser }`.
function M.open(deps, services)
  local Model, Edit, drawing, resolveUser =
    services.Model, services.Edit, services.drawing, services.resolveUser
  if deps.focusDialog and deps.focusDialog("regrid") then
    return
  end
  local sprite = U.check(app.sprite, "Open an Asemode document first")
  U.check(Model.supported(sprite), "Open a valid Asemode document first")
  local g = U.copy(Model.geometry(sprite))
  local extent = Model.coverage(sprite, g)
  local d = deps.dialog("Grid", { singleton = "regrid" })

  ---Present a modal confirmation summary before applying grid or cell resizing.
  ---@param title string Dialog title.
  ---@param sections table[] List of descriptive summary sections.
  ---@param button table Action button descriptor.
  ---@param apply fun(preview: Dialog) Confirmation callback.
  local function openConfirmResizeDialog(title, sections, button, apply)
    local preview = deps.dialog(title)
    for _, section in ipairs(sections) do
      preview:separator({ text = section.title })
      for _, label in ipairs(section.labels) do
        preview:label(label)
      end
    end
    button.onclick = deps.guard(function()
      apply(preview)
    end)
    preview:newrow():button(button):show({ wait = false, autoscrollbars = true })
  end

  ---Prepare and preview font rerendering for modified pixel cell dimensions.
  local function previewCellSize()
    deps.guard(function()
      local data = d.data
      local width = deps.controls:clampInt(data.width, 1, 128, g.cellWidth)
      local height = deps.controls:clampInt(data.height, 1, 128, g.cellHeight)
      local jobs = Edit.prepareRegrid(sprite, width, height, resolveUser)
      deps.font:runJobs(jobs, function()
        local summary = Edit.previewRegrid(sprite, width, height)
        local clipped = 0
        for _, item in ipairs(jobs) do
          clipped = clipped + item.job.profile.clippedGlyphs
        end
        openConfirmResizeDialog("Confirm regrid", {
          {
            title = "Size changes",
            labels = {
              {
                label = "Cell size",
                text = string.format(
                  "%d x %d to %d x %d px",
                  g.cellWidth,
                  g.cellHeight,
                  width,
                  height
                ),
              },
              {
                label = "Canvas",
                text = string.format(
                  "%d x %d to %d x %d px",
                  sprite.width,
                  sprite.height,
                  summary.width,
                  summary.height
                ),
              },
              {
                label = "Visible grid",
                text = string.format(
                  "%d x %d to %d x %d cells",
                  extent.columns,
                  extent.rows,
                  summary.coverage.columns,
                  summary.coverage.rows
                ),
              },
              { label = "Fonts", text = tostring(#jobs) .. " · sizes unchanged" },
              {
                label = "Preserved",
                text = summary.mixed and "Canvas and native artwork" or "Columns and rows",
              },
              {
                label = "Edge cells",
                text = "Partial cells are included",
                visible = summary.coverage.partial,
              },
            },
          },
          {
            title = "Content impact",
            labels = {
              { label = "Clipped glyphs", text = tostring(clipped) },
              { label = "Clipped cells", text = tostring(summary.clipped) },
              { label = "Hidden cells", text = tostring(summary.hidden) },
              { label = "Count scope", text = "Cells across all frames" },
              { label = "Hidden data", text = "Retained", visible = summary.hidden > 0 },
            },
          },
        }, { id = "applyRegrid", text = "Regrid" }, function(preview)
          U.check(sprite.isValid, "The document was closed")
          app.sprite = sprite
          drawing:flush()
          Edit.regrid(sprite, jobs, width, height, true, true)
          preview:close()
          d:close()
          deps.invalidate()
          drawing:invalidateStamps()
        end)
      end)
    end)()
  end

  ---Calculate and confirm canvas resizing while preserving existing textmode cells.
  local function resizeGrid()
    deps.guard(function()
      U.check(sprite.isValid, "The document was closed")
      local columns = deps.controls:clampInt(d.data.columns, 1, 1024, extent.columns)
      local rows = deps.controls:clampInt(d.data.rows, 1, 1024, extent.rows)
      local nextSize = Edit.previewGridSize(sprite, columns, rows)
      local currentExtent = Model.coverage(sprite)
      local oldWidth, oldHeight = sprite.width, sprite.height
      openConfirmResizeDialog("Confirm canvas size", {
        {
          title = "Size changes",
          labels = {
            {
              label = "Canvas",
              text = string.format(
                "%d x %d to %d x %d px",
                oldWidth,
                oldHeight,
                nextSize.width,
                nextSize.height
              ),
            },
            {
              label = "Grid",
              text = string.format(
                "%d x %d to %d x %d cells",
                currentExtent.columns,
                currentExtent.rows,
                columns,
                rows
              ),
            },
            {
              label = "Cell size",
              text = string.format("%d x %d px (unchanged)", g.cellWidth, g.cellHeight),
            },
            { label = "Anchor", text = "Top-left" },
            { label = "Applies to", text = "All layers" },
          },
        },
        {
          title = "Content impact",
          labels = {
            {
              label = "Right edge",
              text = nextSize.hidesRight and "Hides content"
                or (nextSize.expandsRight and "Exposes more area" or "Unchanged"),
            },
            {
              label = "Bottom edge",
              text = nextSize.hidesBottom and "Hides content"
                or (nextSize.expandsBottom and "Exposes more area" or "Unchanged"),
            },
            { label = "Preserved", text = "Stored pixels and cel positions" },
            {
              label = "Hidden data",
              text = "Retained",
              visible = nextSize.hidesRight or nextSize.hidesBottom,
            },
          },
        },
      }, { text = "Apply canvas size" }, function(preview)
        U.check(sprite.isValid, "The document was closed")
        local current = Model.geometry(sprite)
        U.check(
          sprite.width == oldWidth
            and sprite.height == oldHeight
            and current.cellWidth == g.cellWidth
            and current.cellHeight == g.cellHeight
            and current.originX == g.originX
            and current.originY == g.originY,
          "The canvas or grid changed; preview the canvas size again"
        )
        app.sprite = sprite
        Edit.resizeGrid(sprite, columns, rows)
        preview:close()
        d:close()
        deps.invalidate()
      end)
    end)()
  end

  d:tab({ id = "grid", text = "Grid Size" })
  deps.controls:addNumericInput(
    d,
    "columns",
    "Columns",
    tostring(extent.columns),
    { min = 1, max = 1024 }
  )
  deps.controls:addNumericInput(d, "rows", "Rows", tostring(extent.rows), { min = 1, max = 1024 })
  d:label({ text = "Resizes the shared grid dimensions." })
    :button({ id = "resizeGrid", text = "Resize grid..", onclick = resizeGrid })
    :tab({ id = "cell", text = "Cell Size" })
  deps.controls:addNumericInput(
    d,
    "width",
    "Cell width",
    tostring(g.cellWidth),
    { min = 1, max = 128 }
  )
  deps.controls:addNumericInput(
    d,
    "height",
    "Cell height",
    tostring(g.cellHeight),
    { min = 1, max = 128 }
  )
  d:label({ text = "Sets each cell's pixel dimensions." })
    :button({ id = "resizeCells", text = "Resize cells..", onclick = previewCellSize })
    :endtabs({ id = "size", selected = "grid" })
    :show({ wait = false, autoscrollbars = true })
end

return M
