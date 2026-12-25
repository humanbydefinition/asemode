local Binary = require("src.core.binary")

return function(test, T)
  test("base64 and SHA-256", function()
    local bytes = "a\0\255z"
    assert(Binary.decode(Binary.encode(bytes), 32) == bytes)
    assert(
      Binary.sha256("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    )
    T.throws(function()
      Binary.decode("!===", 32)
    end)
  end)

  test("binary codec preserves all byte values and detects invalid inputs", function()
    local bytes = {}
    for i = 0, 255 do
      bytes[#bytes + 1] = string.char(i)
    end
    bytes = table.concat(bytes)
    for n = 0, 256 do
      local value = bytes:sub(1, n)
      assert(Binary.decode(Binary.encode(value), 256) == value)
    end
    for _, value in ipairs({ "A===", "AB==", "AAA", "AAAA====", "AA=A", "AAA!" }) do
      T.throws(function()
        Binary.decode(value, 256)
      end)
    end
    T.throws(function()
      Binary.decode(Binary.encode(bytes), 255)
    end)
    assert(Binary.sha256("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
  end)
end
