local Host = require("tests.pure.helpers.host_fakes")
local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  local function withProjects(fn)
    return Sandbox.withEnv({
      hostDefaults = true,
      modules = {
        ["src.document.model"] = {
          hasMarkedLayers = function(sprite)
            for _, layer in ipairs(sprite.layers) do
              if sprite.supported and layer.valid then
                return true
              end
            end
            return false
          end,
          layers = function(sprite)
            return sprite.layers
          end,
          markedLayer = function(sprite, layer)
            return sprite.supported and layer.valid
          end,
        },
      },
      reload = { "src.session.projects" },
    }, function()
      local Projects = require("src.session.projects")
      return fn(Projects)
    end)
  end

  local function sprite(id, supported, layers)
    local result = {
      id = id,
      isValid = true,
      supported = supported,
      layers = layers,
      events = Host.events(),
    }
    function result:change()
      self.events:emit("change")
    end
    function result:listening()
      return self.events.count() > 0
    end
    return result
  end

  test("project panel opens once and respects dismissal until close", function()
    withProjects(function(Projects)
      local tracker = Projects.new()
      local a = sprite(1, true, { { valid = true } })
      local b = sprite(2, true, { { valid = true } })
      assert(tracker:check(a, { a }, false))
      assert(not tracker:check(a, { a }, false))
      tracker:dismiss(a)
      a:change()
      assert(not tracker:check(a, { a, b }, false))
      assert(tracker:check(b, { a, b }, false))
      assert(not tracker:check(a, { a, b }, false))
      tracker:check(nil, { b }, false)
      assert(not a:listening())
      local reopened = sprite(3, true, { { valid = true } })
      assert(tracker:check(reopened, { b, reopened }, false))
      tracker:close()
      assert(not b:listening() and not reopened:listening())
    end)
  end)

  test("project detection waits for valid layers and avoids repeat scans", function()
    withProjects(function(Projects)
      local tracker = Projects.new()
      local a = sprite(4, true, { { valid = false } })
      assert(not tracker:check(a, { a }, false))
      a.layers[1].valid = true
      assert(not tracker:check(a, { a }, false))
      a:change()
      assert(not tracker:check(a, { a }, true))
      assert(not tracker:check(a, { a }, false))
      tracker:close()
    end)
  end)
end
