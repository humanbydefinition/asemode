return function(test)
  test("unnamed portable layers use Untitled for native import groups", function()
    local stages = require("src.document.portable_stages").new({
      diagnostic = function() end,
    })
    local entry = {
      source = { id = "source-layer-id" },
      name = "Untitled",
      font = {},
      blendMode = "normal",
    }
    local plan = { layers = { entry }, layerVariants = {}, maxCols = 1, maxRows = 1 }
    stages:buildSplitLayerGroups(plan, { mode = "new" })
    assert(plan.layerVariants[1].name == "Untitled")
  end)

  test("explicit portable layer names remain on native import groups", function()
    local stages = require("src.document.portable_stages").new({
      diagnostic = function() end,
    })
    local entry = {
      source = { id = "source-layer-id", name = "Background" },
      name = "Background",
      font = {},
      blendMode = "normal",
    }
    local plan = { layers = { entry }, layerVariants = {}, maxCols = 1, maxRows = 1 }
    stages:buildSplitLayerGroups(plan, { mode = "new" })
    assert(plan.layerVariants[1].name == "Background")
  end)
end
