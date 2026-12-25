return function(test, _T)
  test("shared utilities validate and serialize values", function()
    local U = require("src.core.util")
    assert(U.isHexColor("#12aBcD00") and not U.isHexColor("#123456"))
    assert(U.isSha256(string.rep("a", 64)) and not U.isSha256(string.rep("A", 64)))
    assert(U.key("A", "fg", "bg") == "A\0fgbg")
    assert(U.key("A", "fg", "bg", 0) == "A\0fgbg:0")
    assert(U.frameNumber(3) == 3 and U.frameNumber({ frameNumber = 4 }) == 4)
    assert(U.cleanError("file.lua:12: failed") == "failed")
  end)

  test("filesystem mock resolves both path separator styles", function()
    local fs = require("tests.pure.helpers.host_fakes").fs
    assert(fs.filePath("./src/unicode/names.lua") == "./src/unicode")
    assert(fs.filePath([[.\src\unicode\names.lua]]) == "./src/unicode")
    assert(fs.filePath("names.lua") == ".")
  end)
end
