local M = {}

---Rasterize a glyph outline into a cell-sized alpha mask.
---@param glyph table Glyph outline and horizontal offset.
---@param profile table Cell geometry, scale, and baseline.
---@return Image mask Rendered glyph mask.
function M.mask(glyph, profile)
  local image = Image(profile.cellWidth, profile.cellHeight, ColorMode.RGB)
  local gc =
    assert(image.context, "This Aseprite build has no Image.context; use a standard Skia build")
  gc.antialias = false
  gc.color = Color(255, 255, 255, 255)
  gc:beginPath()

  ---Transform a glyph coordinate into raster pixel coordinates.
  ---@param x number Font-unit x coordinate.
  ---@param y number Font-unit y coordinate.
  ---@return number px Raster pixel x coordinate.
  ---@return number py Raster pixel y coordinate.
  local function point(x, y)
    return profile.originX + (glyph.offsetX or 0) + x * profile.scale,
      profile.baseline - y * profile.scale
  end

  for _, contour in ipairs(glyph.contours or {}) do
    if contour[1] and contour[1].op then
      -- Segment contours: move/line/quadratic/cubic in font units.
      local currentX, currentY = 0, 0
      for _, segment in ipairs(contour) do
        if segment.op == "M" then
          gc:moveTo(point(segment.x, segment.y))
          currentX, currentY = segment.x, segment.y
        elseif segment.op == "L" then
          gc:lineTo(point(segment.x, segment.y))
          currentX, currentY = segment.x, segment.y
        elseif segment.op == "Q" then
          local x0, y0 = point(currentX, currentY)
          local qx, qy = point(segment.x1, segment.y1)
          local x1, y1 = point(segment.x, segment.y)
          gc:cubicTo(
            x0 + (qx - x0) * 2 / 3,
            y0 + (qy - y0) * 2 / 3,
            x1 + (qx - x1) * 2 / 3,
            y1 + (qy - y1) * 2 / 3,
            x1,
            y1
          )
          currentX, currentY = segment.x, segment.y
        elseif segment.op == "C" then
          local ax, ay = point(segment.x1, segment.y1)
          local bx, by = point(segment.x2, segment.y2)
          local ex, ey = point(segment.x, segment.y)
          gc:cubicTo(ax, ay, bx, by, ex, ey)
          currentX, currentY = segment.x, segment.y
        else
          error("Unknown outline segment: " .. tostring(segment.op), 2)
        end
      end
      gc:closePath()
    end
  end
  gc:fill()
  return image
end

return M
