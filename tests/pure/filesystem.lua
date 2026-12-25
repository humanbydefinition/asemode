-- Minimal Aseprite filesystem mock for tests running on any host OS.
return {
  filePath = function(path)
    return path:gsub("\\", "/"):match("^(.*)/") or "."
  end,
  joinPath = function(a, b)
    return a .. "/" .. b
  end,
  isFile = function(path)
    local file = io.open(path, "rb")
    if not file then
      return false
    end
    file:close()
    return true
  end,
}
