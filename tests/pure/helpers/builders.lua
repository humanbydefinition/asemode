-- Shared pure-Lua data builders for font jobs, portable documents, and drawing fixtures.
local DialogFake = require("tests.pure.helpers.dialog_fake")
local Host = require("tests.pure.helpers.host_fakes")
local JSON = require("src.core.json")
local Sandbox = require("tests.pure.helpers.sandbox")

local M = {}

---Deep-copy a Lua value while preserving metatables (such as JSON.array tags).
---@param value any Source value.
---@return any copy Deep-copied value.
local function deepCopy(value)
  if type(value) ~= "table" then
    return value
  end
  local copy = {}
  for k, v in pairs(value) do
    copy[deepCopy(k)] = deepCopy(v)
  end
  return setmetatable(copy, getmetatable(value))
end

---Recursively merge plain object tables from overrides into target.
---@param target table Destination table modified in place.
---@param overrides? table Source override fields.
---@return table target Updated destination table.
local function deepMerge(target, overrides)
  if not overrides then
    return target
  end
  for k, v in pairs(overrides) do
    if JSON.isObject(v) and JSON.isObject(target[k]) then
      deepMerge(target[k], v)
    else
      target[k] = deepCopy(v)
    end
  end
  return target
end

---Build a valid AsemodeFontJob with default atascii 8x8 metrics and empty masks.
---@param overrides? table Optional job or nested `profile` field overrides.
---@return table job Fake AsemodeFontJob.
function M.fontJob(overrides)
  overrides = overrides or {}
  local profile = {
    id = "atascii",
    name = "ATASCII",
    kind = "truetype",
    cellWidth = 8,
    cellHeight = 8,
    naturalWidth = 8,
    naturalHeight = 8,
    pixelSize = 8,
    originX = 0,
    baseline = 7,
    scale = 1,
    advance = 8,
    clippedGlyphs = 0,
    source = { kind = "bundled", id = "atascii", sha256 = string.rep("a", 64) },
  }
  if overrides.profile then
    deepMerge(profile, overrides.profile)
  end

  local glyphs = overrides.glyphs and deepCopy(overrides.glyphs)
    or {
      { glyphKey = "0", advance = profile.advance },
      { glyphKey = "1", advance = profile.advance },
      { glyphKey = "A", advance = profile.advance },
    }

  local masks = overrides.masks
  if masks == nil then
    masks = {}
    for i = 1, #glyphs do
      masks[i] = Host.fakeImage(profile.cellWidth, profile.cellHeight, 0)
    end
  end

  local job = {
    profile = profile,
    glyphs = glyphs,
    masks = masks,
    position = 0,
  }

  ---Populate up to batch missing masks and report completion.
  ---@param batch? integer Maximum glyphs to process; defaults to 16.
  ---@return boolean done True when all glyphs have masks.
  function job:step(batch)
    local limit = math.min(#self.glyphs, self.position + (batch or 16))
    for i = self.position + 1, limit do
      if not self.masks[i] then
        self.masks[i] = Host.fakeImage(self.profile.cellWidth, self.profile.cellHeight, 0)
      end
      self.position = i
    end
    return self.position >= #self.glyphs
  end

  ---Process all remaining glyphs and return this job.
  ---@return table self Completed font job.
  function job:finish()
    while not self:step(64) do
    end
    return self
  end

  for key, value in pairs(overrides) do
    if key ~= "profile" and key ~= "glyphs" and key ~= "masks" then
      job[key] = value
    end
  end

  return job
end

---Build a font job configured with clipped glyph diagnostics.
---@param overrides? table Optional job or nested `profile` field overrides.
---@return table job Fake clipped AsemodeFontJob.
function M.clippedJob(overrides)
  local merged = {}
  local profile = {
    clippedGlyphs = 1,
    naturalWidth = 10,
    naturalHeight = 10,
  }
  if overrides then
    for key, value in pairs(overrides) do
      if key ~= "profile" then
        merged[key] = value
      end
    end
    if overrides.profile then
      deepMerge(profile, overrides.profile)
    end
  end
  merged.profile = profile
  return M.fontJob(merged)
end

---Build a minimal valid v4.2.0 portable textmode.document table.
---@param overrides? table Optional shallow or nested field overrides.
---@return table doc Deep-copied portable document table with JSON.array tags.
function M.portableDoc(overrides)
  local doc = {
    format = "textmode.document",
    formatVersion = "4.2.0",
    metadata = {
      createdAt = "2026-01-01T00:00:00.000Z",
      generator = {
        name = "asemode-test",
        version = "1.0.0",
      },
    },
    frames = JSON.array({
      {
        durationMs = 100,
        layers = JSON.array({
          {
            id = "base",
            name = "Base",
            visible = true,
            opacity = 1,
            blendMode = "normal",
            offsetX = 0,
            offsetY = 0,
            rotationZ = 0,
            grid = {
              cols = 1,
              rows = 1,
              cellWidth = 8,
              cellHeight = 8,
            },
            cells = {
              encoding = "object-rows-v1",
              rows = JSON.array({
                JSON.array({
                  {
                    x = 0,
                    y = 0,
                    character = "A",
                    foreground = { r = 255, g = 255, b = 255, a = 255 },
                    background = { r = 0, g = 0, b = 0, a = 255 },
                    transform = {
                      invert = false,
                      flipX = false,
                      flipY = false,
                      rotation = 0,
                    },
                  },
                }),
              }),
            },
          },
        }),
      },
    }),
  }
  return deepMerge(doc, overrides)
end

---Create an isolated drawing/font-workflow fixture inside Sandbox.withEnv.
---@param fn fun(ctx: table) Test body receiving the per-test fixture context.
function M.withDrawingFixture(fn)
  local sprite = Host.fakeSprite({ width = 8, height = 8 })
  local layer = { meta = { fontProfileId = "old" }, tiles = {}, sprite = sprite }
  local gridWidth = 8
  local model = {
    layers = function()
      return { layer }
    end,
    textLayer = function()
      return true
    end,
    managed = function()
      return true
    end,
    coverage = function()
      return { columns = 1, rows = 1 }
    end,
    geometry = function()
      return { cellWidth = gridWidth, cellHeight = 8 }
    end,
    meta = function(value)
      return value.meta
    end,
    setMeta = function(value, meta)
      value.meta = meta
    end,
    requireEligible = function() end,
  }
  local tileColors = {}
  local profile = {
    defaultStamps = function(input)
      if input.glyphs then
        return "0", "1"
      end
      local supported = {}
      for _, glyph in ipairs(input) do
        if not glyph.renderFallback then
          supported[#supported + 1] = glyph.glyphKey
        end
      end
      return supported[1] or input[1].glyphKey, supported[2] or supported[1] or input[1].glyphKey
    end,
    invalidate = function() end,
    paintVariants = function(index)
      return index.variants
    end,
    index = function(_, id)
      return {
        id = id or "old",
        profile = { pixelSize = 8, cellWidth = 8, cellHeight = 8 },
        glyphs = { ["0"] = { meta = {} }, ["1"] = { meta = {} } },
        variants = {
          ["0\0#ffffffff#000000ff:0"] = 10,
          ["1\0#ffffffff#000000ff:0"] = 11,
        },
      }
    end,
    install = function()
      return "new"
    end,
    orientedTile = function(_, _, glyph, fg, bg, flags)
      local ti = glyph == "0" and 10 or 11
      if fg and bg then
        tileColors[ti] = { fg = fg, bg = bg }
      end
      return ti | (flags or 0)
    end,
    decode = function(targetLayer, tile)
      local ti = tile & 0xffff
      local flags = tile & 0x70000000
      if ti == 0 then
        return nil, flags
      end
      assert(ti == 10 or ti == 11, "old tile is outside the new tileset")
      local colors = tileColors[ti] or { fg = "#ffffffff", bg = "#000000ff" }
      return {
        fontProfileId = targetLayer.meta.fontProfileId,
        glyphKey = ti == 10 and "0" or "1",
        imageHash = "12345678",
        foregroundRGBA = colors.fg,
        backgroundRGBA = colors.bg,
      },
        flags
    end,
  }
  function model.hasMarkedLayers(value)
    if not value or not model.markedLayer then
      return false
    end
    for _, candidate in ipairs(model.layers(value)) do
      if model.markedLayer(value, candidate) then
        return true
      end
    end
    return false
  end
  function model.celProfileId(_, targetLayer)
    return targetLayer and targetLayer.meta and targetLayer.meta.fontProfileId or nil, false
  end
  function model.editable(targetSprite, targetLayer, frame)
    return model.celProfileId(targetSprite, targetLayer, frame)
  end

  local ctx = {
    sprite = sprite,
    layer = layer,
    model = model,
    profile = profile,
    layerSignature = "unchanged",
    lastReplaceCall = nil,
    buttons = {},
    lastDialog = nil,
    libraryDialog = nil,
    lastOptions = nil,
    lastFont = nil,
    setGridWidth = function(width)
      gridWidth = width
    end,
  }

  Sandbox.withEnv({
    hostDefaults = true,
    app = {
      sprite = sprite,
      layer = layer,
      fgTile = 99,
      bgTile = 98,
      isUIAvailable = false,
      site = { tilemapMode = 1 },
      preferences = {
        document = function()
          return { grid = { snap = false } }
        end,
      },
    },
    modules = {
      ["src.document.base"] = model,
      ["src.document.model"] = model,
      ["src.document.stamp_state"] = Sandbox.NIL,
      ["src.document.profile"] = profile,
      ["src.fonts.loader"] = {
        ensureCharacters = function() end,
        inspect = function(path)
          return { path = path, name = "Uploaded", extractedAuthor = "Font Designer" }
        end,
      },
      ["src.document.validate"] = { requireValid = function() end },
      ["src.core.task"] = {
        new = function(taskFn)
          return taskFn
        end,
      },
      ["src.session.drawing"] = Sandbox.NIL,
      ["src.session.host_modes"] = Sandbox.NIL,
      ["src.session.stamp_session"] = Sandbox.NIL,
      ["src.session.native_operations"] = Sandbox.NIL,
      ["src.document.rotate"] = Sandbox.NIL,
      ["src.document.flatten"] = Sandbox.NIL,
      ["src.session.stamps"] = Sandbox.NIL,
      ["src.ui.font_workflow"] = Sandbox.NIL,
    },
  }, function()
    local realEdit = dofile("src/document/edit.lua")
    package.loaded["src.document.edit"] = {
      characters = function()
        return {}
      end,
      layerSignature = function()
        return ctx.layerSignature
      end,
      replaceFont = function()
        ctx.lastReplaceCall = { kind = "layer" }
        layer.meta.fontProfileId = "new"
      end,
      replaceCelsFont = function(_, _, frames)
        ctx.lastReplaceCall = { kind = "cels", frames = frames }
      end,
      hasLayer = realEdit.hasLayer,
      selectedFrames = realEdit.selectedFrames,
      hasLinkedCelOutsideScope = realEdit.hasLinkedCelOutsideScope,
    }
    ctx.drawing = require("src.session.drawing").new({
      changed = function() end,
      guard = function(callback)
        return callback
      end,
      blocksDrawing = function()
        return false
      end,
      remember = function() end,
    })
    ctx.dialog = function(title, opts)
      local d = DialogFake.new(title, opts)
      d.data.size = "8"
      d.data.aa = false
      d.data.source = "library"
      d.data.clip = false
      local baseButton = d.button
      d.button = function(self, arg)
        if type(arg) == "table" and arg.text and arg.onclick then
          ctx.buttons[arg.text] = arg.onclick
        end
        return baseButton(self, arg)
      end
      ctx.lastDialog = d
      if title == "Fonts & Tilesets" then
        ctx.libraryDialog = d
      end
      return d
    end
    ctx.job = M.fontJob({
      glyphs = { { glyphKey = "0" }, { glyphKey = "1" } },
      masks = {},
      profile = {
        name = "new",
        cellWidth = 8,
        cellHeight = 8,
        baseline = 1,
        naturalWidth = 8,
        naturalHeight = 8,
        clippedGlyphs = 0,
      },
    })
    ctx.library = {
      author = function(_, entry)
        return entry.author or "Unknown"
      end,
      authorForCandidate = function(_, candidate)
        return candidate.extractedAuthor or "Unknown"
      end,
      catalog = function()
        return {
          { id = "atascii", kind = "bundled", label = "Font", author = "Curated" },
          { id = "rook", kind = "bundled", label = "Other font", author = "Curated" },
        }
      end,
      job = function(_, selected, options)
        ctx.lastFont, ctx.lastOptions = selected, options
        return ctx.job
      end,
    }
    ctx.workflow = require("src.ui.font_workflow").new({
      library = ctx.library,
      drawing = ctx.drawing,
      dialog = ctx.dialog,
      guard = function(callback)
        return callback
      end,
      controls = {
        setNumericEnabled = require("src.ui.controls").new().setNumericEnabled,
        addFontSizeInput = function(_, d)
          return d
        end,
        addNumericInput = function(_, d)
          return d
        end,
      },
      tasks = {
        isActive = function()
          return false
        end,
        start = function(_, _, options)
          options.complete()
        end,
      },
      invalidate = function() end,
      isDialogOpen = function(d)
        return not d.closed
      end,
    })
    fn(ctx)
  end)
end

return M
