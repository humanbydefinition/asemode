local U = require("src.core.util")
local UsedGlyphs = require("src.document.used_glyphs")
local M = {}

local USED_ALL_FRAMES = "Most used: all frames"
local USED_CURRENT_FRAME = "Most used: current frame"

M.ALL_FRAMES = USED_ALL_FRAMES
M.CURRENT_FRAME = USED_CURRENT_FRAME

---Check whether a group dropdown option selects a Used-glyphs view.
---@param option? string Selected option in the category dropdown.
---@return boolean isUsed True when option selects a Used-glyphs view.
function M.isUsedGroup(option)
  return option == USED_ALL_FRAMES or option == USED_CURRENT_FRAME
end

---Create a cooperative Used-glyphs watcher bound to sprite change events.
---@param options table `{ active, isUsageUnchanged, scrollRow, onDirty, onComplete, onStateChange }`.
---@return table watcher Used-glyphs watcher.
function M.new(options)
  local watcher = { current = nil }

  local function publish(nextState)
    watcher.current = nextState
    if options.onStateChange then
      options.onStateChange(nextState)
    end
  end

  ---Mark the active Used-glyphs scan stale and restart on the next tick.
  function watcher:invalidate()
    local used = self.current
    if not used then
      return
    end
    used.generation = used.generation + 1
    if used.result and options.scrollRow then
      used.scroll = options.scrollRow()
    end
    if used.task then
      used.task:cancel()
    end
    used.task, used.error = nil, nil
    used.stale = true
    options.onDirty()
  end

  ---Cancel any running scan and detach the sprite change listener.
  function watcher:close()
    local used = self.current
    if not used then
      return
    end
    if used.task then
      used.task:cancel()
    end
    if used.sprite and used.sprite.isValid and used.listener then
      used.sprite.events:off(used.listener)
    end
    publish(nil)
  end

  ---Reset the watcher when a site change moves away from the observed target.
  ---@param sprite Sprite? Current sprite.
  ---@param layer Layer? Current layer.
  ---@param currentFrame integer? Current frame number.
  function watcher:onSiteChange(sprite, layer, currentFrame)
    local used = self.current
    if
      used
      and (
        sprite ~= used.sprite
        or layer ~= used.layer
        or (used.frame and used.frame ~= currentFrame)
      )
    then
      self:close()
    end
  end

  ---Advance the cooperative Used-glyphs scan for the current panel selection.
  ---@param mode string Selected panel group option.
  function watcher:tick(mode)
    if not M.isUsedGroup(mode) then
      self:close()
      return
    end
    local sprite, layer = options.active()
    local frame = mode == USED_CURRENT_FRAME and app.frame and app.frame.frameNumber or nil
    local used = self.current
    if not used or used.sprite ~= sprite or used.layer ~= layer or used.frame ~= frame then
      self:close()
      used = { sprite = sprite, layer = layer, frame = frame, generation = 0 }
      publish(used)
      if sprite then
        used.listener = sprite.events:on("change", function(ev)
          if not options.isUsageUnchanged() or (ev and ev.fromUndo) then
            self:invalidate()
          end
        end)
      end
      options.onDirty()
    end
    if not sprite or not layer then
      return
    end
    if not used.task and (not used.result or used.stale) and not used.error then
      used.task = UsedGlyphs.new(sprite, layer, frame)
      used.taskGeneration = used.generation
    end
    if used.task then
      local task, generation = used.task, used.taskGeneration
      local ok, done = pcall(function()
        return task:step(6)
      end)
      if self.current ~= used or used.task ~= task or generation ~= used.generation then
        return
      end
      if not ok then
        used.task, used.result, used.error = nil, nil, U.cleanError(done)
        options.onDirty()
      elseif done then
        used.result, used.task, used.stale = task.result, nil, false
        if options.onComplete then
          options.onComplete(used.scroll)
        end
        options.onDirty()
      end
    end
  end

  return watcher
end

return M
