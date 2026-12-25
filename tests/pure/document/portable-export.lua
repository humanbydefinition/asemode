local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  local function withExportSummary(fn)
    local sprite = { frames = { { duration = 0.1 }, { duration = 0.1 }, { duration = 0.1 } } }
    local function layer(name, uuid, frames)
      local source = {
        name = name,
        uuid = uuid,
        isTilemap = true,
        isVisible = true,
        opacity = 255,
        parent = sprite,
      }
      function source:cel(number)
        return frames[number] and { opacity = 255, zIndex = self.zIndex or 0 } or nil
      end
      return source
    end
    local first = layer("First", "a", { true, false, true })
    local second = layer("Second", "b", { false, true, true })
    sprite.layers = { first, second }
    local extent = { columns = 0, rows = 0, partial = false }
    local encodeCalls, encodeFailure = {}, nil

    Sandbox.withEnv({
      hostDefaults = true,
      modules = {
        ["src.document.model"] = {
          layers = function()
            local result = {}
            local function visit(layers)
              for _, item in ipairs(layers) do
                if item.isGroup then
                  visit(item.layers)
                else
                  result[#result + 1] = item
                end
              end
            end
            visit(sprite.layers)
            return result
          end,
          meta = function()
            return { schemaVersion = 1, fontProfileId = 1 }
          end,
          celProfileId = function()
            return 1, false
          end,
          layerManaged = function()
            return true
          end,
          geometry = function()
            return {}
          end,
          coverage = function()
            return extent
          end,
        },
        ["src.portable.codec"] = {
          format = "textmode.document",
          version = "4.0.0",
          encode = function(_, options)
            encodeCalls[#encodeCalls + 1] = options
            if encodeFailure then
              return encodeFailure
            end
            return { ok = true, text = "{}" }
          end,
          message = function(result)
            local err = result.error or result
            return (err.code or "EXPORT_ERROR")
              .. (err.path and " at " .. err.path or "")
              .. ": "
              .. err.message
          end,
        },
        ["src.document.profile"] = {
          index = function()
            return { profile = {} }
          end,
        },
        ["src.fonts.loader"] = {
          reference = function()
            return nil
          end,
        },
        ["src.document.validate"] = {
          exportContext = function()
            return {}
          end,
        },
        ["src.document.blend"] = {
          blendName = function()
            return "normal"
          end,
        },
        ["src.document.snapshot"] = {
          capture = function(_, present, frameNumber)
            local entries = {}
            for _, source in ipairs(present) do
              entries[#entries + 1] = { layer = source, cel = source:cel(frameNumber), rows = {} }
            end
            return { layers = entries, geometry = {}, extent = extent, outside = 0 }
          end,
        },
      },
      reload = { "src.document.portable_export" },
    }, function()
      local export = require("src.document.portable_export").export
      fn({
        sprite = sprite,
        first = first,
        second = second,
        export = export,
        encodeCalls = encodeCalls,
        setEncodeFailure = function(failure)
          encodeFailure = failure
        end,
      })
    end)
  end

  test("export summary counts layers per frame and distinct source layers", function()
    withExportSummary(function(fx)
      local all = fx.export(fx.sprite, fx.first, 1, { target = "all", frames = "all" })
      assert(all.review.minLayers == 1 and all.review.maxLayers == 2 and not all.review.layerName)
      local one = fx.export(fx.sprite, fx.first, 1, { target = "selected", frames = "all" })
      assert(
        one.review.minLayers == 0 and one.review.maxLayers == 1 and one.review.layerName == "First"
      )
      local active = fx.export(fx.sprite, fx.first, 2, { target = "all", frames = "selected" })
      assert(
        active.review.minLayers == 1
          and active.review.maxLayers == 1
          and active.review.layerName == "Second"
      )
      local none = fx.export(fx.sprite, fx.first, 2, { target = "selected", frames = "selected" })
      assert(
        none.review.minLayers == 0 and none.review.maxLayers == 0 and not none.review.layerName
      )
    end)
  end)

  test("export summary omits empty layer names and preserves z-order through groups", function()
    withExportSummary(function(fx)
      local all = fx.export(fx.sprite, fx.first, 1, { target = "all", frames = "all" })
      assert(all.document.frames[1].layers[1].name == "First")
      assert(all.document.frames[2].layers[1].name == "Second")
      fx.first.name = ""
      local unnamed =
        fx.export(fx.sprite, fx.first, 1, { target = "selected", frames = "selected" })
      assert(unnamed.document.frames[1].layers[1].name == nil)
      fx.first.name = "First"
      -- A group occupies a stacking position even though it is not exported.
      local group = {
        name = "Group",
        isGroup = true,
        isVisible = true,
        parent = fx.sprite,
        layers = { fx.second },
      }
      fx.second.parent, fx.first.zIndex = group, 1
      fx.sprite.layers = { fx.first, group }
      local grouped = fx.export(fx.sprite, fx.first, 3, { target = "all" })
      local layers = grouped.document.frames[1].layers
      assert(layers[1].id == "a" and layers[2].id == "b")
    end)
  end)

  test("export summary defaults to formatted JSON and supports compact output", function()
    withExportSummary(function(fx)
      fx.export(fx.sprite, fx.first, 1, { target = "all", frames = "all" })
      assert(
        fx.encodeCalls[#fx.encodeCalls].pretty == true,
        "direct exporters default to formatted JSON"
      )
      local compact =
        fx.export(fx.sprite, fx.first, 1, { target = "all", frames = "all", pretty = false })
      assert(compact.text == "{}" and fx.encodeCalls[#fx.encodeCalls].pretty == false)
    end)
  end)

  test("export summary gives LIMIT_EXCEEDED guidance for pretty and compact JSON", function()
    withExportSummary(function(fx)
      fx.setEncodeFailure({
        ok = false,
        error = {
          code = "LIMIT_EXCEEDED",
          message = "Serialized JSON exceeds the byte budget",
          path = "$",
        },
      })
      local prettyOk, prettyErr =
        pcall(fx.export, fx.sprite, fx.first, 1, { target = "all", frames = "all" })
      local prettyText = tostring(prettyErr):lower()
      assert(not prettyOk and prettyText:find("limit_exceeded", 1, true))
      assert(prettyText:find("compact", 1, true))
      assert(prettyText:find("narrow", 1, true))
      local compactOk, compactErr =
        pcall(fx.export, fx.sprite, fx.first, 1, { target = "all", frames = "all", pretty = false })
      local compactText = tostring(compactErr):lower()
      assert(not compactOk and compactText:find("limit_exceeded", 1, true))
      assert(compactText:find("narrow", 1, true))
      assert(not compactText:find("compact", 1, true))
    end)
  end)
end
