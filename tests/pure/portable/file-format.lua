return function(test)
  local FileFormat = require("src.portable.file_format")

  test("portable file formats map suffixes, labels, and pretty output", function()
    assert(FileFormat.DEFAULT == "textmode")
    local labels = FileFormat.labels()
    assert(#labels == 2)
    assert(FileFormat.suffix("textmode") == ".textmode")
    assert(FileFormat.suffix("textmode.json") == ".textmode.json")
    for i, id in ipairs({ "textmode", "textmode.json" }) do
      local label = FileFormat.label(id)
      assert(type(label) == "string" and label ~= "")
      assert(label == labels[i])
      assert(FileFormat.fromLabel(label) == id)
    end
    assert(FileFormat.fromLabel("unknown") == nil)
    assert(FileFormat.pretty("textmode") == false and FileFormat.pretty("textmode.json") == true)
    assert(not pcall(FileFormat.format, "unknown"))
  end)

  test("portable filename normalization covers suffixes, paths, and directories", function()
    local cases = {
      { "poster", "poster.textmode", "poster.textmode.json" },
      { "poster.TEXTMODE", "poster.TEXTMODE", "poster.textmode.json" },
      { "poster.textmode.json", "poster.textmode", "poster.textmode.json" },
      { "poster.JSON", "poster.textmode", "poster.JSON" },
      { "poster.v2", "poster.v2.textmode", "poster.v2.textmode.json" },
      { "poster.TEXTMODE.JSON", "poster.textmode", "poster.TEXTMODE.JSON" },
      { "poster.foo.JSON", "poster.foo.textmode", "poster.foo.JSON" },
      { "poster.textmode", "poster.textmode", "poster.textmode.json" },
      {
        "/tmp/art/poster.textmode.json",
        "/tmp/art/poster.textmode",
        "/tmp/art/poster.textmode.json",
      },
      {
        "C:\\art\\poster.textmode.json",
        "C:\\art\\poster.textmode",
        "C:\\art\\poster.textmode.json",
      },
      { "C:/art\\poster", "C:/art\\poster.textmode", "C:/art\\poster.textmode.json" },
      { "/tmp/v1.2/poster", "/tmp/v1.2/poster.textmode", "/tmp/v1.2/poster.textmode.json" },
      {
        "资料/海报 postér",
        "资料/海报 postér.textmode",
        "资料/海报 postér.textmode.json",
      },
      {
        "/tmp/art/poster.v2.TEXTMODE.JSON",
        "/tmp/art/poster.v2.textmode",
        "/tmp/art/poster.v2.TEXTMODE.JSON",
      },
    }
    for _, item in ipairs(cases) do
      local compact, compactProblem = FileFormat.normalize(item[1], "textmode")
      local formatted, formattedProblem = FileFormat.normalize(item[1], "textmode.json")
      assert(
        compact == item[2],
        item[1] .. " compact -> " .. tostring(compact) .. " " .. tostring(compactProblem)
      )
      assert(
        formatted == item[3],
        item[1] .. " formatted -> " .. tostring(formatted) .. " " .. tostring(formattedProblem)
      )
    end

    for _, invalid in ipairs({
      "",
      "   ",
      "dir/",
      "dir\\",
      "/",
      ".",
      "..",
      ".json",
      ".textmode",
      ".textmode.json",
      ".TEXTMODE",
      "/tmp/.json",
      "C:\\.textmode.json",
      " .json",
    }) do
      local compact, compactProblem = FileFormat.normalize(invalid, "textmode")
      local formatted, formattedProblem = FileFormat.normalize(invalid, "textmode.json")
      assert(
        compact == nil and type(compactProblem) == "string",
        "expected failure for " .. invalid
      )
      assert(
        formatted == nil and type(formattedProblem) == "string",
        "expected failure for " .. invalid
      )
    end

    local switched = assert(FileFormat.normalize("poster.textmode", "textmode.json"))
    assert(switched == "poster.textmode.json")
    assert(FileFormat.normalize(switched, "textmode") == "poster.textmode")
    assert(FileFormat.normalize(switched, "textmode.json") == "poster.textmode.json")
    local switchedCase = assert(FileFormat.normalize("dir/poster.TEXTMODE", "textmode"))
    assert(switchedCase == "dir/poster.TEXTMODE")
    local changed = assert(FileFormat.normalize(switchedCase, "textmode.json"))
    assert(changed == "dir/poster.textmode.json")
    assert(FileFormat.normalize(changed, "textmode") == "dir/poster.textmode")

    local directories = {
      ["/tmp/existing"] = true,
      ["/tmp/poster.textmode"] = true,
      ["C:\\pictures\\poster.textmode.json"] = true,
    }
    local options = {
      isDirectory = function(path)
        return directories[path] == true
      end,
    }
    assert(FileFormat.normalize("/tmp/existing", "textmode", options) == nil)
    assert(FileFormat.normalize("/tmp/poster.textmode", "textmode", options) == nil)
    assert(FileFormat.normalize("C:\\pictures\\poster", "textmode.json", options) == nil)
    assert(
      FileFormat.normalize("/tmp/new-poster", "textmode", options) == "/tmp/new-poster.textmode"
    )
  end)
end
