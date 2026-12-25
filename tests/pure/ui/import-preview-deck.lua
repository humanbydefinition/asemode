local ImportPreviewDeck = require("src.ui.import_preview_deck")

return function(test)
  test("import preview blends all color channels", function()
    local from = ImportPreviewDeck.makeColor(10, 20, 30, 40)
    local to = ImportPreviewDeck.makeColor(50, 60, 70, 80)
    local blended = ImportPreviewDeck.blend(from, to, 0.25)
    assert(blended.red == 20 and blended.green == 30 and blended.blue == 40 and blended.alpha == 50)
  end)

  test("import preview deck formats characters as bare U+ codepoints", function()
    assert(ImportPreviewDeck.formatCharLabel("\u{01EE}") == "U+01EE")
    assert(ImportPreviewDeck.formatCharLabel(" ") == "U+0020")
    assert(ImportPreviewDeck.formatCharLabel("\u{1F600}") == "U+1F600")
    assert(ImportPreviewDeck.formatCharLabel(nil) == "?")
    assert(ImportPreviewDeck.formatCharLabel("") == "?")
  end)
end
