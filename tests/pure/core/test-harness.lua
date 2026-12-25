local DialogFake = require("tests.pure.helpers.dialog_fake")
local GcFake = require("tests.pure.helpers.gc_fake")
local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test, T)
  test("harness Sandbox.withEnv restores globals and transitive modules after error", function()
    local sentinelKey = "__asemode_harness_sentinel"
    local existingKey = "__asemode_harness_existing"
    local tempModule = "tests.pure.helpers._missing_harness_mod"
    local stubModule = "tests.pure.helpers._stub_harness_mod"
    local savedExisting = rawget(_G, existingKey)
    rawset(_G, existingKey, "before")
    local ok, err = pcall(function()
      Sandbox.withEnv({
        hostDefaults = true,
        globals = {
          [sentinelKey] = "inside",
          [existingKey] = "overwritten",
        },
        modules = {
          [stubModule] = { value = 42 },
        },
      }, function()
        T.eq(rawget(_G, sentinelKey), "inside")
        T.eq(rawget(_G, existingKey), "overwritten")
        T.truthy(rawget(_G, "app").pixelColor)
        package.loaded[tempModule] = { loaded = true }
        error("boom-sandbox")
      end)
    end)
    local restoredExisting = rawget(_G, existingKey)
    rawset(_G, existingKey, savedExisting)
    T.falsy(ok)
    T.contains(tostring(err), "boom-sandbox")
    T.eq(rawget(_G, sentinelKey), nil)
    T.eq(restoredExisting, "before")
    T.eq(package.loaded[tempModule], nil)
    T.eq(package.loaded[stubModule], nil)
    T.eq(rawget(_G, "app"), nil)
  end)

  test("harness Sandbox.withEnv supports Sandbox.NIL and multi-value returns", function()
    local key = "__asemode_harness_nil_test"
    rawset(_G, key, "keep")
    local a, b = Sandbox.withEnv({
      globals = { [key] = Sandbox.NIL },
    }, function()
      T.eq(rawget(_G, key), nil)
      return 10, 20
    end)
    local restored = rawget(_G, key)
    rawset(_G, key, nil)
    T.eq(a, 10)
    T.eq(b, 20)
    T.eq(restored, "keep")
  end)

  test("harness Sandbox.withPatch, withTempFile, and capturePrint restore on error", function()
    local target = { value = "orig" }
    local err = T.throws(function()
      Sandbox.withPatch(target, "value", "patched", function()
        T.eq(target.value, "patched")
        error("patch-fail")
      end)
    end, "patch-fail")
    T.eq(target.value, "orig")
    T.truthy(err)

    local capturedPath
    T.throws(function()
      Sandbox.withTempFile(".txt", function(path)
        capturedPath = path
        local f = assert(io.open(path, "wb"))
        f:write("temp")
        f:close()
        T.truthy(Host.fs.isFile(path))
        error("temp-fail")
      end)
    end, "temp-fail")
    T.falsy(Host.fs.isFile(capturedPath))

    local lines = Sandbox.capturePrint(function()
      print("alpha", 123)
      print("beta")
    end)
    T.deepEq(lines, { "alpha\t123", "beta" })
  end)

  test("harness DialogFake tracks chaining, modify, data sync, and single onclose", function()
    local closeCalls = 0
    local clicked = false
    local d = DialogFake.new("Demo", {
      onclose = function()
        closeCalls = closeCalls + 1
      end,
    })
    d:entry({ id = "name", text = "init" })
      :combobox({ id = "mode", option = "a", options = { "a", "b" } })
      :button({
        id = "apply",
        text = "Apply",
        onclick = function()
          clicked = true
        end,
      })
      :show()
    T.truthy(d.shown)
    T.eq(d.data.name, "init")
    T.eq(d.data.mode, "a")
    T.deepEq(d:actionButtonIds(), { "apply" })
    d:modify({ id = "name", text = "next", enabled = false })
    T.eq(d.modifyCalls, 1)
    T.eq(d.data.name, "next")
    T.eq(d.controls.name.enabled, false)
    d:click("apply")
    T.truthy(clicked)
    d:close()
    d:close()
    T.truthy(d.closed)
    T.eq(closeCalls, 1)
  end)

  test("harness GcFake paints canvas and restores saved graphics state", function()
    local widget = {
      onpaint = function(ev)
        local gc = ev.context
        gc.color = { red = 10, green = 20, blue = 30, alpha = 255 }
        gc:save()
        gc.color = { red = 200, green = 0, blue = 0, alpha = 255 }
        gc:fillRect({ x = 2, y = 3, width = 10, height = 8 })
        gc:fillText("hi", 2, 3)
        gc:restore()
        T.eq(gc.color.red, 10)
        T.eq(gc:measureText("abcd").width, 16)
      end,
    }
    local gc = GcFake.paintCanvas(widget, 64, 48)
    T.eq(gc.width, 64)
    T.eq(gc.height, 48)
    T.eq(#gc.filledRects, 1)
    T.eq(#gc.texts, 1)
    T.eq(gc.texts[1].text, "hi")
  end)

  test("harness assertions report clear diagnostics", function()
    T.eq(42, 42)
    T.neq(1, 2)
    T.near(1.0, 1.0 + 1e-8)
    T.deepEq({ a = 1, b = { 2, 3 } }, { a = 1, b = { 2, 3 } })
    T.contains("hello world", "world")
    T.matches("abc-123", "^%a+%-%d+$")
    T.throws(function()
      T.eq(1, 2, "count")
    end, "count")
    T.throws(function()
      T.deepEq({ a = { b = 2 } }, { a = { b = 3 } })
    end, "$.a.b")
  end)
end
