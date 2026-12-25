local U = require("src.core.util")
local UnicodeNames = require("src.unicode.names")
local Repertoire = require("src.fonts.repertoire")
local ReplacePreview = require("src.ui.replace_preview")
local Task = require("src.core.task")
local M = {}

---Compare two bounding rectangles for exact coordinate match.
---@param a? Rectangle|table First bounds.
---@param b? Rectangle|table Second bounds.
---@return boolean equal True if both bounds match.
local function sameBounds(a, b)
  return a and b and a.x == b.x and a.y == b.y and a.width == b.width and a.height == b.height
end

---Open the Replace selection dialog for the active text selection.
---@param deps table Host services and UI callbacks.
---@param services table `{ workflow, Model, Profile, Edit, visibleSelection, commitFloatingSelection }`.
function M.open(deps, services)
  local workflow = services.workflow
  local Model, Profile, Edit = services.Model, services.Profile, services.Edit
  local visibleSelection = services.visibleSelection
  local commitFloatingSelection = services.commitFloatingSelection
  local drawing = workflow.drawing

  local sprite, layer, activeFrame, activeProfileId = drawing:target()
  local function profileForFrame(frame)
    return Model.celProfileId(sprite, layer, frame)
  end
  local initialFrame = activeFrame or app.frame
  local initialFrameNumber = initialFrame and U.frameNumber(initialFrame) or 1
  activeProfileId = activeProfileId or profileForFrame(initialFrameNumber)
  local index = Profile.index(sprite, activeProfileId)
  local selection = { cells = {}, count = 0, columns = 0, rows = 0 }
  local renderer = ReplacePreview.createRenderer(index)
  local snapshot = drawing:snapshot()
  local timer, listeners, closed, closeDialog = nil, {}, false, nil
  local spriteListeners, task, maskSnapshot, maskBounds = {}, nil, nil, nil
  local dirty, ready, suspended, scanning = true, false, false, false
  local frameNumber = initialFrameNumber
  local failure, validated = nil, false

  ---Tear down background tasks, preview timers, and event listeners.
  local function cleanup()
    if closed then
      return
    end
    closed = true
    workflow.activeReplaceTick = nil
    if task then
      task:cancel()
      task = nil
    end
    if workflow.closeReplaceSelection == closeDialog then
      workflow.closeReplaceSelection = nil
    end
    if timer then
      local t = timer
      timer = nil
      pcall(function()
        t:stop()
      end)
    end
    for _, id in ipairs(listeners) do
      pcall(function()
        app.events:off(id)
      end)
    end
    listeners = {}
    if sprite.isValid and sprite.events then
      for _, id in ipairs(spriteListeners) do
        pcall(function()
          sprite.events:off(id)
        end)
      end
    end
    spriteListeners = {}
  end

  if workflow.closeReplaceSelection then
    workflow.closeReplaceSelection()
  end
  local d = deps.dialog("Replace selection", { autofit = 0, onclose = cleanup })
  closeDialog = function()
    d:close()
    cleanup()
  end
  workflow.closeReplaceSelection = closeDialog

  ---Construct current replacement specification from dialog checkboxes and active stamp.
  ---@return table spec Replacement specification with flags and colors.
  local function currentSpec()
    local data = d.data or {}
    local replaceFg = data.changeFg ~= false
    local replaceBg = data.changeBg ~= false
    local glyphEnabled = data.changeGlyph ~= false
    local stamp = drawing:snapshot()
    local fg, bg, glyph = stamp.fg, stamp.bg, stamp.glyph or ""
    local hasGlyph = glyph ~= ""
    local replaceGlyph = glyphEnabled
    return {
      replaceFg = replaceFg,
      replaceBg = replaceBg,
      glyphEnabled = glyphEnabled,
      replaceGlyph = replaceGlyph,
      fg = fg,
      bg = bg,
      glyph = glyph,
      flags = stamp.flags or 0,
      glyphValid = hasGlyph and pcall(Repertoire.scalar, glyph),
    }
  end

  ---Check whether the replacement operation can be applied.
  ---@param spec table Current replacement specification.
  ---@return boolean can True if conditions are met.
  local function canApply(spec)
    return ready
      and selection.count > 0
      and (spec.replaceFg or spec.replaceBg or spec.replaceGlyph)
      and (not spec.replaceGlyph or spec.glyphValid)
  end

  ---Compute descriptive status and preview guidance text.
  ---@param spec table Current replacement specification.
  ---@return string message Informational status text.
  local function previewInfoText(spec)
    if suspended then
      return "Select an Asemode layer and a visible selection."
    end
    if failure then
      return "Selection unavailable."
    end
    if not ready then
      return "Updating selection..."
    end
    if selection.count == 0 then
      return "No occupied cells in the selection."
    end
    if not (spec.replaceFg or spec.replaceBg or spec.replaceGlyph) then
      return "Select Foreground, Background, or Glyph."
    end
    local cellCountText = selection.count == 1 and "1 selected cell"
      or (selection.count .. " selected cells")
    if spec.replaceGlyph then
      if not spec.glyphValid then
        return "Select a primary stamp."
      end
      local codepoint = utf8.codepoint(spec.glyph)
      local source = index.glyphs[spec.glyph]
      local missing = not source or source.meta.renderFallback and true
      local glyphName = UnicodeNames.name(codepoint) or "Unnamed character"
      if missing then
        return string.format("%s · Missing in font · shown as space", glyphName)
      end
      return string.format("%s · %s", glyphName, cellCountText)
    end
    local channelText = (spec.replaceFg and spec.replaceBg) and "Foreground and Background"
      or (spec.replaceFg and "Foreground only" or "Background only")
    return string.format("%s · %s", cellCountText, channelText)
  end

  ---Repaint preview canvas and refresh Apply button state.
  local function updatePreview()
    local spec = currentSpec()
    d:modify({ id = "glyphPreviewInfo", text = previewInfoText(spec) })
    d:modify({ id = "applyReplace", enabled = canApply(spec) })
    d:repaint()
  end

  ---Invalidate cached selection scan and cancel running task.
  local function invalidate()
    dirty, ready, failure = true, false, nil
    if task then
      task:cancel()
      task = nil
    end
  end

  ---Invalidate state and trigger preview update.
  local function requestRefresh()
    invalidate()
    updatePreview()
  end

  ---Poll host selection and sprite cels, scheduling incremental preview scans.
  local function checkSelection()
    if closed or scanning then
      return
    end
    if not sprite.isValid then
      cleanup()
      return
    end
    scanning = true
    local ok, problem = xpcall(function()
      local active = app.isUIAvailable == nil or (app.sprite == sprite and app.layer == layer)
      local hidden = active and app.isUIAvailable ~= nil and not visibleSelection(sprite)
      if not active or hidden then
        if not suspended then
          suspended = true
          maskSnapshot, maskBounds = nil, nil
          invalidate()
          updatePreview()
        end
        return
      end
      if suspended then
        suspended = false
        invalidate()
      end
      local currentFrame = U.frameNumber(app.frame)
      if currentFrame ~= frameNumber then
        frameNumber = currentFrame
        index = Profile.index(sprite, profileForFrame(currentFrame))
        renderer = ReplacePreview.createRenderer(index)
        invalidate()
      end
      local live, changedMask
      if type(Selection) == "function" then
        live = sprite.selection
        local bounds = live.bounds
        changedMask = not maskSnapshot or not sameBounds(maskBounds, bounds) or maskSnapshot ~= live
        if changedMask then
          local copy = Selection()
          copy:add(live)
          maskSnapshot, maskBounds = copy, bounds
          invalidate()
        end
      else
        -- Host-free test environments do not provide Selection objects.
        invalidate()
      end
      local stamp = drawing:snapshot()
      local stampChanged = stamp.glyph ~= snapshot.glyph
        or stamp.fg ~= snapshot.fg
        or stamp.bg ~= snapshot.bg
        or stamp.flags ~= snapshot.flags
      snapshot = stamp
      if dirty and not task then
        local selected, frame = maskSnapshot, currentFrame
        local scanIndex = Profile.index(sprite, profileForFrame(frame))
        local validationWasReady = validated
        task = Task.new(function(checkpoint)
          local options = {
            selection = selected,
            checkpoint = checkpoint,
            validated = validationWasReady,
          }
          local result = Edit.selectedCells(sprite, layer, frame, options)
          return {
            selection = result,
            index = scanIndex,
            validated = options.validated or options.validationComplete,
          }
        end)
        dirty = false
        updatePreview()
      end
      if task and task:step(8) then
        local result = task.result
        task = nil
        selection, index, validated = result.selection, result.index, result.validated
        renderer = ReplacePreview.createRenderer(index)
        ready = true
        updatePreview()
      elseif stampChanged and ready then
        updatePreview()
      end
    end, debug.traceback)
    scanning = false
    if not ok then
      if task then
        task:cancel()
        task = nil
      end
      dirty, ready, failure = false, false, tostring(problem)
      print("[Asemode selection preview] " .. tostring(problem))
      updatePreview()
    end
  end

  local createTimer = deps.timer or (type(Timer) == "function" and Timer or nil)
  if createTimer then
    local ok, t = pcall(createTimer, {
      interval = 0.05,
      ontick = checkSelection,
    })
    if ok and t then
      timer = t
      if timer.start then
        pcall(function()
          timer:start()
        end)
      end
    end
  end
  workflow.activeReplaceTick = checkSelection

  if app.events and app.events.on then
    pcall(function()
      listeners[#listeners + 1] = app.events:on("sitechange", requestRefresh)
    end)
    pcall(function()
      listeners[#listeners + 1] = app.events:on("aftercommand", function(ev)
        if ev and ev.name == "DeselectMask" then
          suspended = true
          maskSnapshot, maskBounds = nil, nil
          invalidate()
          updatePreview()
        elseif ev and ev.name == "ReselectMask" then
          suspended = false
          requestRefresh()
        end
      end)
    end)
  end
  if sprite.events then
    spriteListeners[#spriteListeners + 1] = sprite.events:on("change", function()
      validated = false
      requestRefresh()
    end)
  end

  ---Build a click handler for attribute checkboxes ensuring at least one remains checked.
  ---@param id string Checkbox identifier.
  ---@return fun() handler Checkbox click handler.
  local function toggleCheckbox(id)
    return function()
      local data = d.data or {}
      if data.changeFg == false and data.changeBg == false and data.changeGlyph == false then
        if type(d.data) == "table" then
          d.data[id] = true
        end
        d:modify({ id = id, selected = true })
      end
      updatePreview()
    end
  end

  local initialSpec = currentSpec()
  d:label({ text = "Applies to occupied cells in the active frame." })
    :check({
      id = "changeFg",
      text = "Foreground",
      selected = true,
      onclick = toggleCheckbox("changeFg"),
    })
    :samerow()
    :check({
      id = "changeBg",
      text = "Background",
      selected = true,
      onclick = toggleCheckbox("changeBg"),
    })
    :samerow()
    :check({
      id = "changeGlyph",
      text = "Glyph",
      selected = true,
      onclick = toggleCheckbox("changeGlyph"),
    })
    :canvas({
      id = "replacePreview",
      width = ReplacePreview.WIDTH,
      height = ReplacePreview.HEIGHT,
      vexpand = false,
      onpaint = function(ev)
        ReplacePreview.paint(ev.context, index, ready and selection or nil, currentSpec(), renderer)
      end,
    })
    :label({ id = "glyphPreviewInfo", text = previewInfoText(initialSpec) })
    :button({
      id = "applyReplace",
      text = "Apply",
      enabled = canApply(initialSpec),
      onclick = deps.guard(function()
        U.check(sprite.isValid, "The document was closed")
        U.check(ready and not suspended, "Wait for the selection preview to finish")
        if app.isUIAvailable ~= nil then
          U.check(app.sprite == sprite and app.layer == layer, "Select the original Asemode layer")
          local live = U.check(visibleSelection(sprite), "Select an area before applying")
          local currentFrame = U.frameNumber(app.frame)
          if
            currentFrame ~= frameNumber
            or not sameBounds(maskBounds, live.bounds)
            or maskSnapshot ~= live
          then
            invalidate()
            checkSelection()
            return
          end
        end
        local spec = currentSpec()
        U.check(
          spec.replaceFg or spec.replaceBg or spec.replaceGlyph,
          "Choose at least one setting to replace"
        )
        if spec.replaceGlyph then
          U.check(spec.glyphValid, "Select a primary stamp")
        end
        commitFloatingSelection()
        local changedTiles = drawing:withSuppression(function()
          local _, tiles = Edit.recolor(
            sprite,
            layer,
            app.frame,
            spec.replaceFg and spec.fg or nil,
            spec.replaceBg and spec.bg or nil,
            spec.replaceGlyph and spec.glyph or nil,
            spec.replaceGlyph and spec.flags or nil
          )
          return tiles
        end)
        if changedTiles and #changedTiles > 0 then
          drawing:recordDrawnTiles(layer, changedTiles)
        end
        app.refresh()
        invalidate()
        checkSelection()
      end),
    })
    :show({ wait = false })
  checkSelection()
end

return M
