local Sandbox = require("tests.pure.helpers.sandbox")

return function(test)
  test("menu registration preserves command order and stamp action bindings", function()
    local events, actions = {}, {}
    local controller = {
      document = {},
      portable = {},
      font = {},
      drawing = {
        runAction = function(_, id)
          actions[#actions + 1] = id
        end,
        canRunAction = function()
          return true
        end,
      },
      guard = function(_, fn)
        return fn
      end,
      start = function() end,
      close = function() end,
    }
    local modules = {
      ["src.ui.controller"] = {
        new = function()
          return controller
        end,
      },
      ["src.document.model"] = {},
      ["src.session.stamps"] = {
        TARGETS = {
          {
            id = "primary",
            groupId = "asemode_stamps_primary",
            title = "Primary",
            target = "primary",
            commandPrefix = "Asemode",
          },
          {
            id = "secondary",
            groupId = "asemode_stamps_secondary",
            title = "Secondary",
            target = "secondary",
            commandPrefix = "AsemodeSecondary",
          },
          {
            id = "both",
            groupId = "asemode_stamps_both",
            title = "Both",
            target = "both",
            commandPrefix = "AsemodeBoth",
          },
        },
        definitions = {
          { command = "FirstStamp", title = "First", id = "first" },
          { command = "SecondStamp", title = "Second", id = "second" },
        },
      },
    }
    Sandbox.withEnv({
      hostDefaults = true,
      app = { apiVersion = 41, version = 2 },
      globals = {
        Version = function()
          return 1
        end,
      },
      modules = modules,
    }, function()
      assert(loadfile("src/main.lua", "t"))()
      local plugin = {
        newMenuGroup = function(_, entry)
          events[#events + 1] = entry
        end,
        newCommand = function(_, entry)
          events[#events + 1] = entry
        end,
      }
      init(plugin)
      local ids = {}
      for _, event in ipairs(events) do
        ids[#ids + 1] = event.id
      end
      assert(table.concat(ids, ",") == table.concat({
        "asemode_menu",
        "AsemodeNew",
        "AsemodeImport",
        "AsemodePanel",
        "AsemodeLayer",
        "asemode_stamps",
        "asemode_stamps_primary",
        "FirstStamp",
        "SecondStamp",
        "asemode_stamps_secondary",
        "SecondaryFirstStamp",
        "SecondarySecondStamp",
        "asemode_stamps_both",
        "BothFirstStamp",
        "BothSecondStamp",
        "asemode_selection",
        "AsemodeReplace",
        "AsemodeCopyCells",
        "AsemodePasteCells",
        "AsemodeFont",
        "AsemodeRegrid",
        "AsemodeExport",
        "AsemodeSettings",
        "AsemodeKeyboardShortcuts",
        "AsemodeCredits",
      }, ","))
      local byId = {}
      for _, event in ipairs(events) do
        byId[event.id] = event
      end
      assert(byId.FirstStamp and byId.SecondStamp)
      byId.FirstStamp.onclick()
      byId.SecondStamp.onclick()
      assert(actions[1] == "first" and actions[2] == "second")
      exit(plugin)
    end)
  end)
end
