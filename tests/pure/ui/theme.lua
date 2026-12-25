local GcFake = require("tests.pure.helpers.gc_fake")

return function(test)
  local Theme = require("src.ui.theme")

  test("theme signature changes with theme colors", function()
    local colors = GcFake.themeColors("dark")
    local first = Theme.signature({ color = colors })
    assert(first == Theme.signature({ color = colors }))
    colors.selected.red = 4
    assert(first ~= Theme.signature({ color = colors }))
  end)

  test(
    "theme disabled icon color guarantees dark-theme contrast and preserves light theme",
    function()
      local dark = GcFake.themeColors("dark")
      dark.disabled = { red = 32, green = 33, blue = 37, alpha = 255 }
      local darkDisabled = Theme.disabledIconColor(dark)
      assert(darkDisabled.red > 80 and darkDisabled.green > 80 and darkDisabled.blue > 80)

      local light = GcFake.themeColors("light")
      local lightDisabled = Theme.disabledIconColor(light)
      assert(lightDisabled == light.disabled)

      local primary, secondary = Theme.toolIconColors(dark, "normal", true)
      assert(primary == dark.button_normal_text)
      assert(secondary.red < primary.red and secondary.red > dark.window_face.red)
    end
  )
end
