local files, directories = {}, {["/"] = true}

local function canonical(path)
  local parts = {}
  for segment in path:gmatch("[^/]+") do
    if segment == ".." then table.remove(parts)
    elseif segment ~= "." then parts[#parts + 1] = segment end
  end
  local result = "/" .. table.concat(parts, "/")
  return result == "" and "/" or result
end

local function makeDirectory(path)
  path = canonical(path)
  if path == "/" then directories[path] = true; return true end
  local parent = path:match("^(.*)/[^/]*$") or "/"
  if parent == "" then parent = "/" end
  makeDirectory(parent)
  directories[path] = true
  return true
end

local function openFile(path, mode)
  path = canonical(path)
  if path:sub(1, 5) == "/tmp/" then return nil, "not enough space" end
  if mode == "w" then
    local buffer = ""
    return {
      write = function(_, value) buffer = buffer .. value; files[path] = buffer; return true end,
      close = function() files[path] = buffer; return true end
    }
  end
  local content, position = files[path], 1
  if not content then return nil, "missing file" end
  return {
    read = function(_, count)
      local chunk = content:sub(position, position + count - 1)
      position = position + #chunk
      return chunk ~= "" and chunk or nil
    end,
    close = function() return true end
  }
end

local function concat(path, child)
  return canonical(path .. "/" .. child)
end

local function pathParent(path)
  return (path:match("^(.*)/[^/]*$") or "") .. "/"
end

local filesystem = {
  concat = concat,
  path = pathParent,
  exists = function(path) return files[canonical(path)] ~= nil or directories[canonical(path)] == true end,
  isDirectory = function(path) return directories[canonical(path)] == true end,
  makeDirectory = makeDirectory,
  open = openFile,
  rename = function(oldPath, newPath)
    oldPath, newPath = canonical(oldPath), canonical(newPath)
    if not files[oldPath] then return nil, "missing source" end
    if files[newPath] then return nil, "destination exists" end
    files[newPath], files[oldPath] = files[oldPath], nil
    return true
  end,
  remove = function(path)
    path = canonical(path)
    files[path], directories[path] = nil, nil
    for name in pairs(files) do
      if name:sub(1, #path + 1) == path .. "/" then files[name] = nil end
    end
    for name in pairs(directories) do
      if name:sub(1, #path + 1) == path .. "/" then directories[name] = nil end
    end
    return true
  end
}

package.loaded.component = nil
package.loaded.computer = nil
package.loaded.filesystem = nil
package.loaded.internet = nil
package.preload.component = function() return {isAvailable = function() return true end} end
local uptime = 0
package.preload.computer = function()
  return {uptime = function() uptime = uptime + 0.125; return uptime end}
end
package.preload.filesystem = function() return filesystem end
local currentCacheBuster, previousCacheBuster
package.preload.internet = function()
  return {
    request = function(url, data, headers)
      local relative = url:match("/main/([^?]+)")
      local cacheBuster = url:match("[?]openstudio_cache=([%d%-]+)$")
      assert(relative and cacheBuster, "installer requests should have a unique cache-busting query")
      assert(data == nil, "module downloads should use GET")
      assert(headers["Cache-Control"] == "no-cache" and headers.Pragma == "no-cache",
        "module downloads should request uncached responses")
      if relative == "openstudio/app.lua" then
        previousCacheBuster = currentCacheBuster
        currentCacheBuster = cacheBuster
        assert(currentCacheBuster ~= previousCacheBuster, "each installer run should use a new cache buster")
      end
      assert(cacheBuster == currentCacheBuster, "one install should use one consistent cache buster")
      local input = assert(io.open(relative, "rb"))
      local contents = input:read("*a")
      input:close()
      local sent = false
      return setmetatable({close = function() end}, {
        __index = {response = function() return 200, "OK", {} end},
        __call = function()
          if sent then return nil end
          sent = true
          return contents
        end
      })
    end
  }
end

dofile("install.lua")
assert(files["/usr/bin/openstudio.lua"], "launcher should be installed")
for _, module in ipairs({
  "app.lua", "ai.lua", "agent.lua", "editor.lua", "files.lua", "github.lua", "json.lua",
  "lexer.lua", "patch.lua", "runner.lua", "ui.lua"
}) do
  assert(files["/usr/lib/openstudio/" .. module], module .. " should be installed")
end
assert(not directories["/tmp/openstudio-ai-install"], "installer should not create a staging directory")
local installedUi = files["/usr/lib/openstudio/ui.lua"]
assert(installedUi, "UI module should be installed without using /tmp")
files["/usr/lib/openstudio/ui.lua"] = "previous version"
dofile("install.lua")
assert(files["/usr/lib/openstudio/ui.lua"] == installedUi, "installer should replace existing files")
assert(not files["/usr/lib/openstudio/ui.lua.openstudio-part"], "temporary download should be renamed away")
assert(not files["/usr/lib/openstudio/ui.lua.openstudio-backup"], "successful upgrades should remove backups")

print("Installer smoke test passed.")
