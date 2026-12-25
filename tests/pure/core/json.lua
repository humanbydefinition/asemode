local JSON = require("src.core.json")

return function(test, T)
  test("typed JSON retains distinct values", function()
    local v = JSON.parse('{"a":[],"b":{},"n":null,"s":"a\\u0000😀","dup":1,"dup":2}')
    assert(
      JSON.isArray(v.a)
        and JSON.isObject(v.b)
        and v.n == JSON.null
        and v.s == "a\0😀"
        and v.dup == 2
    )
    local again = JSON.parse(JSON.stringify(v))
    assert(again.s == v.s and again.n == JSON.null)
  end)

  test("JSON rejects malformed input and limits", function()
    for _, value in ipairs({ "[1,]", "01", '"\\q"', "true false" }) do
      T.throws(function()
        JSON.parse(value)
      end)
    end
    T.throws(function()
      JSON.parse("[[[]]]", { maxDepth = 1 })
    end)
    T.throws(function()
      JSON.stringify({ a = "long" }, { maxBytes = 2 })
    end)
    local calls = 0
    JSON.parse('"' .. string.rep("a", 1024) .. '"', {
      checkpoint = function()
        calls = calls + 1
      end,
    })
    assert(calls > 0)
  end)
end
