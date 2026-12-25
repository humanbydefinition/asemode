local U = require("src.core.util")
local FileFormat = require("src.portable.file_format")
local Controls = require("src.ui.controls")
local M = {}

---Replace control characters for native dialog display.
---@param value string Display text.
---@return string display Safe display text.
local function displayText(value)
  return (value:gsub("[%z\1-\31]", "?"))
end

---Check whether a destination path is an existing directory.
---@param candidate string Candidate path.
---@return boolean isDirectory True if the host reports an existing directory.
local function isExistingDirectory(candidate)
  return app.fs and app.fs.isDirectory ~= nil and app.fs.isDirectory(candidate) or false
end

---Check whether a destination path currently exists as a file.
---@param candidate string Candidate path.
---@return boolean exists True if the host reports an existing file.
local function fileExists(candidate)
  return app.fs and app.fs.isFile ~= nil and app.fs.isFile(candidate) or false
end

---Prepare and review a portable export before writing the file.
---@param deps table Host services and UI callbacks.
---@param helpers table `{ PortableExport, runPortableTask, sanitizeLabel, warningLabel }`.
---@param sprite Sprite Source document.
---@param layer Layer? Selected source layer.
---@param frame Frame Source frame.
---@param options table Export selection and file format options.
---@param path string Destination path before normalization.
function M.exportDocument(deps, helpers, sprite, layer, frame, options, path)
  local PortableExport = helpers.PortableExport
  local runPortableTask = helpers.runPortableTask
  local sanitizeLabel = helpers.sanitizeLabel
  local warningLabel = helpers.warningLabel
  local tasks, library = deps.tasks, deps.library

  U.check(
    sprite.isValid and app.sprite == sprite and app.frame == frame,
    "The captured export sprite or frame changed"
  )
  U.check(not tasks:isActive(), "Finish or cancel the current import first")
  options = options or {}
  local requestedFormat = options.format
  if requestedFormat == nil then
    requestedFormat = options.pretty == true and "textmode.json" or FileFormat.DEFAULT
  end
  local formatOk, formatEntry = pcall(FileFormat.format, requestedFormat)
  U.check(formatOk, "Unknown Textmode Document format: " .. tostring(requestedFormat))
  local format = formatEntry.value
  local formatLabel = formatEntry.label
  options.format = format
  options.pretty = formatEntry.pretty
  local finalPath, pathProblem = FileFormat.normalize(path, format, {
    isDirectory = isExistingDirectory,
  })
  if finalPath and not finalPath:find("[/\\]") then
    finalPath, pathProblem = nil, "Choose a folder for this file."
  end
  U.check(finalPath, pathProblem or "Choose a Textmode Document filename")
  local changed = false
  local subscription = sprite.events:on("change", function()
    changed = true
  end)
  ---Verify that the captured export sprite and frame have not mutated.
  local function check()
    U.check(
      not changed and sprite.isValid and app.sprite == sprite and app.frame == frame,
      "The export source changed; open Export again"
    )
  end
  local subscribed, handedOff = true, false
  ---Unsubscribe from sprite change events and mark subscription as inactive.
  local function unsubscribe()
    if not subscribed then
      return
    end
    subscribed = false
    if sprite.isValid then
      sprite.events:off(subscription)
    end
  end
  local started, startError = pcall(function()
    runPortableTask(
      "Prepare Textmode Export",
      function(checkpoint)
        options.checkpoint = function(message, fraction)
          check()
          checkpoint(message, fraction)
        end
        options.resolveFont = function(id, digest, checkpoint)
          return library:resource(id, digest, checkpoint)
        end
        return PortableExport.export(sprite, layer, frame, options)
      end,
      function(result)
        local d = deps.dialog("Review Textmode Export", {
          onclose = function()
            unsubscribe()
          end,
        })
        local fileName = sanitizeLabel(U.basename(finalPath), 80) or "Textmode document"
        -- Aligned label canvases avoid Aseprite's global label gutter, following
        -- the Font Metrics Preview pattern, so notes and Save stay flush left.
        local function summaryField(id, label, text)
          Controls.addAlignedLabel(d, id, label, 54)
          d:samerow():label({ text = text }):newrow()
        end
        summaryField("reviewFileLabel", "File:", fileName)
        summaryField("reviewFormatLabel", "Format:", formatLabel)
        local frameCount = #result.document.frames
        local frameText = tostring(frameCount)
        if #sprite.frames > 1 then
          if options.frames == "all" then
            frameText = frameText .. " (all)"
          else
            local frameNumber = U.frameNumber(frame)
            frameText = frameText .. " (frame " .. frameNumber .. ")"
          end
        end
        local review = result.review
        local layerText = tostring(review.layerCount or review.maxLayers)
        if review.layerName then
          local name = sanitizeLabel(review.layerName, 20)
          if name then
            layerText = layerText .. " (" .. name .. ")"
          end
        end
        summaryField("reviewFramesLabel", "Frames:", frameText)
        summaryField("reviewLayersLabel", "Layers:", layerText)
        summaryField("reviewCoverageLabel", "Coverage:", "Current canvas")
        d:label({ text = "Partial edge cells are included whole." }):newrow()
        if #result.excluded > 0 then
          warningLabel(d, "Native layers are not exported.")
        end
        if result.outside > 0 then
          warningLabel(d, result.outside .. " occupied cell(s) outside the canvas are omitted.")
        end
        if result.usesLocalTileMasks then
          warningLabel(
            d,
            "Tileset layers that use Alpha or Luminance masks can look different in JSON. "
              .. "Portable remap uses the Textmode mask."
          )
        end
        d
          :button({
            text = "Save",
            focus = true,
            onclick = deps.guard(function()
              check()
              local savePath, saveProblem = FileFormat.normalize(finalPath, format, {
                isDirectory = isExistingDirectory,
              })
              U.check(savePath, saveProblem or "Choose a Textmode Document filename")
              U.check(not isExistingDirectory(savePath), "Cannot save to an existing folder.")
              if fileExists(savePath) then
                local choice = app.alert({
                  title = "Replace Textmode Document",
                  text = {
                    "A file already exists:",
                    displayText(savePath),
                    "Replace it?",
                  },
                  buttons = { "Replace", "Cancel" },
                })
                if choice ~= 1 then
                  return
                end
              end
              check()
              local written, writeError = pcall(U.write, savePath, result.text)
              if not written then
                local reason = U.cleanError(tostring(writeError)):lower()
                local friendly = (
                  reason:find("read-only", 1, true)
                  or reason:find("permission", 1, true)
                  or reason:find("access", 1, true)
                  or reason:find("denied", 1, true)
                )
                    and "The selected folder is not writable."
                  or "The file could not be written."
                app.alert({
                  title = "Cannot save Textmode Document",
                  text = { friendly, "Cancel, choose a writable folder, and try again." },
                  buttons = { "OK" },
                })
                return
              end
              d:close()
            end),
          })
          :show({ wait = false, autoscrollbars = true })
        handedOff = true
      end,
      nil,
      nil,
      function()
        if not handedOff then
          unsubscribe()
        end
      end
    )
  end)
  if not started then
    unsubscribe()
    error(startError, 0)
  end
end

return M
