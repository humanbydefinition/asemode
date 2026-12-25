local root = assert(app.params.root)
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
local H = require("tests.host.helpers.bootstrap")

local Render = require("src.fonts.render")
local Preview = require("src.ui.font_preview")
local pc = app.pixelColor
local glyph = {
  glyphKey = "X",
  xMin = -2,
  xMax = 10,
  yMin = -4,
  yMax = 8,
  contours = {
    {
      { op = "M", x = -2, y = -4 },
      { op = "L", x = 10, y = -4 },
      { op = "L", x = 10, y = 8 },
      { op = "L", x = -2, y = 8 },
    },
  },
}
do
  local profile = {
    cellWidth = 8,
    cellHeight = 8,
    originX = 0,
    baseline = 6,
    scale = 1,
  }
  local cell = Render.mask(glyph, profile)
  local sample = { { index = 1, clipped = true } }
  local extent = Preview.prepare({ profile = profile, glyphs = { glyph } }, sample)
  assert(extent.left == 2 and extent.right == 2 and extent.top == 2 and extent.bottom == 2)
  local overflow = sample[1].overflow
  for y = 0, overflow.height - 1 do
    for x = 0, overflow.width - 1 do
      local inside = x >= 2 and x < 10 and y >= 2 and y < 10
      local alpha = pc.rgbaA(overflow:getPixel(x, y))
      if inside then
        assert(alpha == 0 and pc.rgbaA(cell:getPixel(x - 2, y - 2)) == 255)
      else
        assert(alpha == 255)
      end
    end
  end
end
H.pass("font-preview")
