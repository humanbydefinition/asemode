local GcFake = require("tests.pure.helpers.gc_fake")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  test(
    "used glyph projection and glyph browser support all 4 awareness modes and hover badges",
    function()
      Sandbox.withEnv({
        hostDefaults = true,
        reload = { "src.ui.glyph_browser" },
      }, function()
        local Theme = require("src.ui.theme")
        local X, Y, D =
          app.pixelColor.TILE_XFLIP, app.pixelColor.TILE_YFLIP, app.pixelColor.TILE_DFLIP
        local UsedGlyphs = require("src.document.used_glyphs")
        local GlyphBrowser = require("src.ui.glyph_browser")
        local Profile = require("src.document.profile")
        local Transforms = require("src.document.transforms")
        local colorizedCalls = {}
        Sandbox.withPatch(Profile, "colorize", function(mask, fg, bg)
          colorizedCalls[#colorizedCalls + 1] = { fg = fg, bg = bg }
          return { width = mask.width, height = mask.height, fg = fg, bg = bg }
        end, function()
          Sandbox.withPatch(Transforms, "renderMask", function(mask)
            return mask
          end, function()
            local scan = {
              invalid = 0,
              entries = {
                {
                  glyph = "A",
                  flags = 0,
                  count = 5,
                  colors = {
                    c1 = { foregroundRGBA = "#ffffffff", backgroundRGBA = "#ffffff00", count = 2 },
                    c2 = { foregroundRGBA = "#ffffffff", backgroundRGBA = "#00000000", count = 1 },
                    c3 = { foregroundRGBA = "#ff0000ff", backgroundRGBA = "#000000ff", count = 2 },
                  },
                },
                {
                  glyph = "A",
                  flags = D | X,
                  count = 4,
                  colors = {
                    c1 = { foregroundRGBA = "#ffffffff", backgroundRGBA = "#00000000", count = 4 },
                  },
                },
              },
            }

            local charOnly = UsedGlyphs.project(scan, { orientation = false, colors = false })
            assert(#charOnly.entries == 1 and charOnly.entries[1].count == 9)
            assert(charOnly.entries[1].flags == nil and charOnly.entries[1].fg == nil)

            local orientOnly = UsedGlyphs.project(scan, { orientation = true, colors = false })
            assert(#orientOnly.entries == 2 and orientOnly.entries[1].count == 5)
            assert(orientOnly.entries[2].flags == (D | X) and orientOnly.entries[2].count == 4)

            local colorOnly = UsedGlyphs.project(scan, { orientation = false, colors = true })
            assert(#colorOnly.entries == 2)
            -- White on transparent (#ffffff00 + #00000000 across both orientations) = 2 + 1 + 4 = 7.
            assert(
              colorOnly.entries[1].fg == "#ffffffff"
                and colorOnly.entries[1].bg == "#00000000"
                and colorOnly.entries[1].count == 7
                and colorOnly.entries[1].flags == nil
            )
            assert(
              colorOnly.entries[2].fg == "#ff0000ff"
                and colorOnly.entries[2].bg == "#000000ff"
                and colorOnly.entries[2].count == 2
            )

            local full = UsedGlyphs.project(scan, { orientation = true, colors = true })
            assert(#full.entries == 3)
            assert(full.entries[1].flags == (D | X) and full.entries[1].count == 4)
            assert(
              full.entries[2].flags == 0
                and full.entries[2].fg == "#ffffffff"
                and full.entries[2].bg == "#00000000"
                and full.entries[2].count == 3
            )
            assert(
              full.entries[3].flags == 0
                and full.entries[3].fg == "#ff0000ff"
                and full.entries[3].bg == "#000000ff"
                and full.entries[3].count == 2
            )

            -- GlyphBrowser renders per-item colors, routes full click metadata, and formats hover badges.
            local selected, tips = {}, {}
            local browser = GlyphBrowser.new({
              gridCellSize = 20,
              changed = function() end,
              select = function(glyph, button, flags, fg, bg)
                selected[#selected + 1] =
                  { glyph = glyph, button = button, flags = flags, fg = fg, bg = bg }
              end,
              tooltip = function(msg)
                tips[#tips + 1] = msg
              end,
            })
            browser:setProfile({
              profile = { name = "TestFont" },
              supportedOrder = { "A" },
              missingOrder = {},
              glyphs = {
                A = { meta = {}, tile = { image = { width = 8, height = 8 } } },
              },
            })
            browser:setUsed(scan, nil, nil, { orientation = true, colors = true })
            browser:setQuery("", "All characters")
            local selections = {}
            local gc = GcFake.new()
            Sandbox.withPatch(Theme, "glyphSelection", function(_, x, _, _, primary, secondary)
              selections[#selections + 1] = { x = x, primary = primary, secondary = secondary }
            end, function()
              browser:paint({ context = gc }, {
                glyph = "A",
                bgGlyph = "A",
                fg = "#ffffffff",
                bg = "#ffffff00",
                secondaryFg = "#ff0000ff",
                secondaryBg = "#000000ff",
                flags = 0,
                bgFlags = 0,
              }, { x = 0, y = 0, width = 184, height = 200 })
            end)

            -- Only cell 2 matches primary (white/transparent @ 0 deg); only cell 3 matches secondary (red/black @ 0 deg).
            assert(#selections == 3)
            assert(selections[1].primary == false and selections[1].secondary == false)
            assert(selections[2].primary == true and selections[2].secondary == false)
            assert(selections[3].primary == false and selections[3].secondary == true)

            -- Hovering cell 1 (90 deg, 4 cells) includes the orientation badge in tooltip and footer info.
            local grid = browser:geometry()
            browser:handleMouseMove({ x = grid.x + 2, y = grid.y + 2 })
            assert(tips[#tips]:find("90°", 1, true) and tips[#tips]:find("4 cells", 1, true))
            local footerInfo = browser:information({ glyph = "A", flags = 0, bgFlags = 0 })
            assert(footerInfo:find("90°", 1, true) and footerInfo:find("4 cells", 1, true))

            -- Clicking cell 3 routes exact glyph, flags, fg, and bg.
            browser:handleMouseDown({ x = grid.x + 42, y = grid.y + 2, button = MouseButton.RIGHT })
            assert(
              selected[#selected].glyph == "A"
                and selected[#selected].button == MouseButton.RIGHT
                and selected[#selected].flags == 0
                and selected[#selected].fg == "#ff0000ff"
                and selected[#selected].bg == "#000000ff"
            )

            -- Color-aware previews remain cached when active drawing colors change.
            local countBefore = #colorizedCalls
            browser:paint({ context = gc }, {
              glyph = "A",
              bgGlyph = "A",
              fg = "#00ff00ff",
              bg = "#0000ffff",
              flags = 0,
              bgFlags = 0,
            }, { x = 0, y = 0, width = 184, height = 200 })
            -- Cached grid-item color pairs must not recolor when active drawing colors change.
            for i = countBefore + 1, #colorizedCalls do
              local call = colorizedCalls[i]
              local isCachedGridPair = (call.fg == "#ffffffff" and call.bg == "#00000000")
                or (call.fg == "#ff0000ff" and call.bg == "#000000ff")
              assert(not isCachedGridPair, "cached grid-item preview recolored unnecessarily")
            end

            -- Hovering an oriented Recently used entry also reports its orientation badge via information().
            browser:setUsed(nil, nil)
            browser:setRecent(
              { { glyph = "A", bits = 1, fg = "#ffffffff", bg = "#00000000" } },
              nil,
              { orientation = true, colors = false }
            )
            browser:setQuery("", "All characters")
            assert(browser:keys()[1].flags == X)
            browser:setRecent(
              { { glyph = "A", bits = 2, fg = "#ffffffff", bg = "#00000000" } },
              nil,
              { orientation = true, colors = false }
            )
            browser:setQuery("", "All characters")
            assert(browser:keys()[1].flags == Y)
            browser:setRecent(
              { { glyph = "A", flags = D | X, fg = "#ffffffff", bg = "#00000000" } },
              nil,
              { orientation = true, colors = false }
            )
            browser:setQuery("", "All characters")
            browser:layout(184, 200)
            local recentGrid = browser:geometry()
            browser:handleMouseMove({ x = recentGrid.x + 2, y = recentGrid.y + 2 })
            local recentInfo = browser:information({ glyph = "A", flags = 0, bgFlags = 0 })
            assert(recentInfo:find("90°", 1, true))
          end)
        end)
      end)
    end
  )
end
