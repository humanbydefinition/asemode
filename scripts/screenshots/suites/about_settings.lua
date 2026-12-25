-- Suite: About, Settings & New Sprite
return function(ctx)
  local harness, controller = ctx.harness, ctx.controller

  local about = harness:open(function()
    controller:about()
  end)
  about:capture("about"):close()

  local aboutFonts = harness:open(function()
    controller:about()
  end, { tab = "fonts" })
  aboutFonts:set("font", "ATASCII")
  aboutFonts:capture("about-fonts"):close()

  local settings = harness:open(function()
    controller:settings()
  end)
  settings:capture("settings")
  local confirmClear = settings:clickAndOpen("clearRecent")
  confirmClear:capture("confirm-clear-recent")
  assert(
    settings:isOpen(controller),
    "Settings closed while the clear recent history confirmation was open"
  )
  confirmClear:close()
  assert(
    settings:isOpen(controller),
    "Settings closed after dismissing the clear recent history confirmation"
  )
  settings:close()

  local newSprite = harness:open(function()
    controller.document:newDocument()
  end)
  harness:waitUntil(function()
    return newSprite:labelText("newCellDimensions") ~= "Calculating..."
  end, "new sprite dimensions")
  newSprite:capture("new-sprite")
  newSprite:set("cols", "1024"):set("rows", "1024"):set("size", "128")
  harness:waitUntil(function()
    return newSprite:labelText("newCanvasDimensions") == "Exceeds canvas limits"
  end, "new sprite canvas limit warning")
  newSprite:capture("new-sprite-limits"):close()
end
