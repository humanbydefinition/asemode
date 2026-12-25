local DialogFake = require("tests.pure.helpers.dialog_fake")

return function(test, _T)
  test("numeric inputs auto-clamp upper bound and prevent negative numbers", function()
    local Controls = require("src.ui.controls")
    local controls = Controls.new()
    local changed = false
    local d = DialogFake.new()
    controls:addNumericInput(d, "count", "Count", "10", {
      min = 1,
      max = 1024,
      onchange = function()
        changed = true
      end,
    })
    d.data.count = "5000"
    d:trigger("count", "onchange")
    assert(d.modified.count and d.modified.count.text == "1024")
    assert(d.data.count == "1024")
    assert(changed)

    d.data.count = "-10"
    d:trigger("count", "onchange")
    assert(d.modified.count.text == "1")
    assert(d.data.count == "1")

    d.data.count = "0"
    d:trigger("count", "onchange")
    assert(d.modified.count.text == "1")
    assert(d.data.count == "1")
  end)

  test("controls addNumericInput omits dialog label column when noLabel is true", function()
    local Controls = require("src.ui.controls").new()
    local d = DialogFake.new()
    Controls:addFontSizeInput(d, "8", { noLabel = true })
    Controls:addNumericInput(d, "cellWidth", "Cell width (pixels)", "8", { noLabel = true })
    Controls:addNumericInput(d, "cellHeight", "Cell height (pixels)", "8", { noLabel = false })
    assert(d.controls.size and d.controls.cellWidth and d.controls.cellHeight)
    assert(d.controls.size.label == nil)
    assert(d.controls.cellWidth.label == nil)
    assert(d.controls.cellHeight.label == "Cell height (pixels)")
  end)
end
