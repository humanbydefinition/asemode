local Sandbox = require("tests.pure.helpers.sandbox")

return function(test, T)
  test("uninstalled bundled fonts are omitted from the catalog and saved defaults", function()
    local Library = require("src.fonts.library")
    local Settings = require("src.session.settings")
    local library = Library.new({})
    local optionalRegistry
    for _, entry in ipairs(require("src.fonts.bundled")) do
      if entry.id == "chunky" then
        optionalRegistry = entry
      end
    end
    assert(optionalRegistry and optionalRegistry.available == false)
    for _, entry in ipairs(library:catalog()) do
      assert(entry.id ~= "chunky", "Uninstalled optional font must not appear in the catalog")
      assert(entry.available ~= false, "Catalog entries must be installed resources")
      assert(not entry.label:find("Not installed", 1, true))
    end
    for _, entry in ipairs(library:installedBundledFonts()) do
      assert(entry.id ~= "chunky", "Uninstalled optional font must not appear in About fonts")
    end
    T.throws(function()
      library:job(optionalRegistry, { pixelSize = 8 })
    end)
    local values, missing = Settings.read(
      { newSpriteDefaults = {
        fontKind = "bundled",
        fontId = "chunky",
      } },
      library
    )
    assert(missing and values.fontId == "atascii")
    assert(not Settings.update({}, library, "font", { id = "chunky", kind = "bundled" }))
  end)

  test("saved optional font appears as an installed user catalog entry", function()
    local library = require("src.fonts.library").new({})
    local digest = "53ffb5853301ff85d8fdfef0095f65c28f3b7dd1bd29abadb2bf06871764c68e"
    library.records["user-" .. digest] = { displayName = "CHUNKY", sha256 = digest }
    local matches = {}
    for _, entry in ipairs(library:catalog()) do
      assert(entry.available ~= false)
      assert(not entry.label:find("Not installed", 1, true))
      if entry.name == "CHUNKY" then
        matches[#matches + 1] = entry
      end
    end
    assert(#matches == 1, "Expected one CHUNKY entry, found " .. #matches)
    assert(matches[1].kind == "user" and matches[1].label == "CHUNKY (User)")
    assert(matches[1].id == "user-" .. digest and matches[1].sourceUrl)
    local aboutMatches = 0
    for _, entry in ipairs(library:installedBundledFonts()) do
      if entry.id == "user-" .. digest then
        aboutMatches = aboutMatches + 1
        assert(entry.userId == "user-" .. digest and entry.sourceUrl)
      end
    end
    assert(aboutMatches == 1, "Expected one installed user entry for About fonts")
    local Loader = require("src.fonts.loader")
    local job = Sandbox.withPatch(Loader, "user", function(id, _, _, _, sha256)
      assert(id == "user-" .. digest and sha256 == digest)
      return "saved font"
    end, function()
      return library:job(matches[1], {})
    end)
    assert(job == "saved font")
    library.records["user-" .. digest].displayName = "My font"
    local renamed = false
    for _, entry in ipairs(library:catalog()) do
      assert(
        entry.id ~= "chunky",
        "Saved optional font must not restore an unavailable bundled entry"
      )
      assert(entry.available ~= false)
      if entry.id == "user-" .. digest then
        renamed = entry.label == "My font (User)"
      end
    end
    assert(renamed)
    library.records["user-" .. digest] = nil
    local different = string.rep("a", 64)
    library.records["user-" .. different] = { displayName = "CHUNKY", sha256 = different }
    local labels = {}
    for _, entry in ipairs(library:catalog()) do
      labels[entry.label] = true
      assert(not entry.label:find("Not installed", 1, true))
    end
    assert(labels["CHUNKY (User)"] and not labels["CHUNKY (Not installed)"])
  end)

  test("missing bundled font can use its saved original", function()
    local Loader = require("src.fonts.loader")
    local digest = string.rep("a", 64)
    local id = "user-" .. digest
    local result = Sandbox.withPatch(Loader, "user", function(foundId, _, _, _, foundDigest)
      assert(foundId == id and foundDigest == digest)
      return "restored"
    end, function()
      return Loader.fromProfile({
        source = { kind = "bundled", id = "chunky", sha256 = digest },
        name = "CHUNKY",
      }, {}, function(foundId, foundDigest)
        assert(foundId == id and foundDigest == digest)
        return { sha256 = digest }
      end)
    end)
    assert(result == "restored")
  end)

  local function withLibraryFixture(fn)
    local calls = 0
    return Sandbox.withEnv({
      hostDefaults = true,
      modules = {
        -- Mock SFNT parser for testing embedded designer metadata
        ["src.fonts.parser"] = {
          parse = function(bytes)
            calls = calls + 1
            if bytes == "with designer" then
              return { designer = "An Artist" }
            end
            return {}
          end,
        },
      },
      reload = { "src.fonts.library" },
    }, function()
      local Binary = require("src.core.binary")
      local Resources = require("src.fonts.resources")
      local Library = require("src.fonts.library")
      local preferences = {}
      local library = Library.new(preferences)

      local function add(bytes, name)
        local digest = Binary.sha256(bytes)
        local id = "user-" .. digest
        library.records[id] = {
          sha256 = digest,
          byteLength = #bytes,
          base64 = Binary.encode(bytes),
          displayName = name,
        }
        return { id = id, kind = "user", sha256 = digest, name = name }
      end

      return fn({
        Binary = Binary,
        Resources = Resources,
        Library = Library,
        preferences = preferences,
        library = library,
        add = add,
        getCalls = function()
          return calls
        end,
      })
    end)
  end

  test("custom font designer metadata is resolved lazily and cached", function()
    withLibraryFixture(function(fx)
      local entry = fx.add("with designer", "ATASCII")
      assert(fx.library:author(entry) == "An Artist")
      assert(fx.library:author(entry) == "An Artist" and fx.getCalls() == 1)
      assert(fx.preferences.userFontLibraryJson == nil)
      entry.name = "Renamed"
      assert(fx.library:author(entry) == "An Artist" and fx.getCalls() == 1)
      local unknown = fx.add("without designer", "Other")
      assert(fx.library:author(unknown) == "Unknown")
      assert(fx.library:author(unknown) == "Unknown" and fx.getCalls() == 2)
      assert(
        fx.library:authorForCandidate({ bytes = "new font", extractedAuthor = "Creator" })
          == "Creator"
      )
      assert(fx.library:authorForCandidate({ bytes = "unknown font" }) == "Unknown")
    end)
  end)

  test("saved custom fonts retain author after restart and duplicate import", function()
    withLibraryFixture(function(fx)
      local saved = {}
      local first = fx.Library.new(saved)
      local candidate =
        { bytes = "with designer", path = "Artist.ttf", extractedAuthor = "An Artist" }
      local stage = first:stage(candidate, "My font")
      first:commit(stage)
      local payload = saved.userFontLibraryJson
      local reopened = fx.Library.new(saved)
      assert(not reopened.error)
      local entry = { kind = "user", id = stage.id, sha256 = stage.sha256 }
      assert(reopened:author(entry) == "An Artist")
      assert(saved.userFontLibraryJson == payload)
      local duplicate = reopened:stage(candidate, "Different name")
      assert(duplicate.duplicate and duplicate.name == "My font")
      reopened:commit(duplicate)
      assert(saved.userFontLibraryJson == payload)
    end)
  end)

  test("registered author wins for verified exact font bytes", function()
    withLibraryFixture(function(fx)
      local resource = fx.Resources.atascii
      local candidate = { bytes = resource.bytes, extractedAuthor = "Incorrect" }
      assert(fx.library:authorForCandidate(candidate) == "Damian Vila")
      assert(candidate.sha256 == resource.sha256)
      local entry = fx.add(resource.bytes, "Renamed copy")
      assert(fx.library:author(entry) == "Damian Vila")
      assert(fx.library:author({ kind = "bundled", author = "Curated" }) == "Curated")
      fx.library.cache[entry.id] = nil
      fx.library.records[entry.id].base64 = fx.Binary.encode("corrupt")
      assert(fx.library:author(entry) == "Unknown")
      assert(not pcall(function()
        fx.library:resource(entry.id, entry.sha256)
      end))
    end)
  end)

  test("user library stages, persists, migrates, renames, and removes user tilesets", function()
    local Library = require("src.fonts.library")
    local Loader = require("src.fonts.loader")
    local JSON = require("src.core.json")
    local U = require("src.core.util")
    local function tagEmpty(v)
      if type(v) ~= "table" then
        return v
      end
      if next(v) == nil then
        return JSON.object()
      end
      local copy = {}
      for k, val in pairs(v) do
        copy[k] = tagEmpty(val)
      end
      if copy[1] ~= nil then
        return JSON.array(copy)
      end
      return copy
    end
    Sandbox.withEnv({
      hostDefaults = true,
      globals = {
        json = {
          encode = function(v)
            return JSON.stringify(tagEmpty(v))
          end,
          decode = JSON.parse,
        },
      },
    }, function()
      local prefs = {}
      local lib = Library.new(prefs)
      local pixels = "\255\255\255\255\0\0\0\255"
      local candidate1 = {
        assetKind = "tileset",
        path = "/tmp/sheet.png",
        tileWidth = 1,
        tileHeight = 1,
        columns = 2,
        rows = 1,
        count = 2,
        marginX = 0,
        marginY = 0,
        spacingX = 0,
        spacingY = 0,
        hasExplicitMap = false,
        characters = { " ", "!" },
        tilePixels = pixels,
        defaultColorMode = "remap",
        defaultMaskMode = "textmode",
      }
      local candidate2 = U.copy(candidate1)
      candidate2.hasExplicitMap = true
      candidate2.charPath = "/tmp/sheet.char"
      candidate2.characters = { "A", "B" }

      local stage1 = lib:stageTileset(candidate1, "Sheet Auto")
      lib:commit(stage1)
      -- Same image with a different .char map produces a distinct ID and coexists in the library
      local stage2 = lib:stageTileset(candidate2, "Sheet Char")
      assert(not stage2.duplicate and stage2.id ~= stage1.id)
      lib:commit(stage2)

      -- Reload from preferences to verify schemaVersion=2 persistence and integrity checks
      local reloaded = Library.new(prefs)
      assert(not reloaded.error, tostring(reloaded.error))
      local count = reloaded:usage()
      assert(count == 2)
      local res1 = reloaded:resource(stage1.id)
      assert(res1.tilePixels == pixels and res1.portableTileset.id == stage1.tilesetId)

      local foundUser = false
      for _, entry in ipairs(reloaded:catalog()) do
        assert(entry.id ~= "ursafont-tileset", "UrsaFont tileset should not be bundled")
        if entry.id == stage2.id then
          foundUser = true
          local ref, kind = reloaded:portableReference(entry)
          assert(kind == "tileset" and ref and ref.id == stage2.tilesetId)
        end
      end
      assert(foundUser)

      reloaded:rename(stage1.id, "Renamed Sheet")
      assert(reloaded.tilesetRecords[stage1.id].displayName == "Renamed Sheet")
      reloaded:remove(stage1.id)
      assert(reloaded:usage() == 1)

      -- A tileset saved with a locale-dependent ID keeps its local key but exports the verified ID.
      local legacy = U.copy(candidate2)
      legacy.characters = { "ä", "z" }
      legacy.tilePixels = "\255\0\0\255\0\255\0\255"
      legacy.sha256 = nil
      legacy.portableTileset = {
        id = "tileset-v1-sha256:47859d52dafd182bd157f853d61b252cf44f75ef5899a306c1eef3ca04969e41",
      }
      local staged = reloaded:stageTileset(legacy, "Earlier tileset")
      reloaded:commit(staged)
      local oldLibrary = Library.new(prefs)
      local canonical =
        "tileset-v1-sha256:398dae03b86ee3ba008113cb1a1fe7d33aaf39fe55919e80d1570901498e37bf"
      local entry = { id = staged.id, sha256 = staged.sha256, assetKind = "tileset", kind = "user" }
      local ref = oldLibrary:portableReference(entry)
      assert(ref and ref.id == canonical)
      assert(oldLibrary.cache[staged.id] == nil)
      assert(oldLibrary.tilesetRecords[staged.id].tilesetId == legacy.portableTileset.id)
      local exportedRef = Loader.reference({
        kind = "tileset",
        source = { kind = "user", id = staged.id, sha256 = staged.sha256 },
        portableTileset = legacy.portableTileset,
        colorMode = "native",
      }, function(id, digest)
        return oldLibrary:resource(id, digest)
      end)
      assert(exportedRef and exportedRef.id == canonical and exportedRef.colorMode == "native")
    end)
  end)
end
