local component = require("component")
local computer = require("computer")
local filesystem = require("filesystem")
local internet = require("internet")

local repository = "JacobVanWie/OpenStudioAI"
local branch = "main"
local destination = "/usr/lib/openstudio"
local cacheBuster = tostring(os.time()) .. "-" .. tostring(math.floor(computer.uptime() * 1000))

local files = {
  "openstudio/app.lua",
  "openstudio/ai.lua",
  "openstudio/agent.lua",
  "openstudio/editor.lua",
  "openstudio/files.lua",
  "openstudio/github.lua",
  "openstudio/json.lua",
  "openstudio/lexer.lua",
  "openstudio/patch.lua",
  "openstudio/runner.lua",
  "openstudio/ui.lua",
  "openstudio-ai.lua"
}

if not component.isAvailable("internet") then
  io.stderr:write("OpenStudio AI installer requires an Internet card.\n")
  return
end

local function targetPath(relative)
  if relative == "openstudio-ai.lua" then return "/usr/bin/openstudio.lua" end
  return filesystem.concat(destination, relative:sub(12))
end

local function removeIfExists(path)
  if not filesystem.exists(path) then return true end
  return filesystem.remove(path)
end

local function download(relative, target)
  local url = "https://raw.githubusercontent.com/" .. repository .. "/" .. branch .. "/" ..
    relative .. "?openstudio_cache=" .. cacheBuster
  local requestOk, stream = pcall(internet.request, url, nil, {
    ["Cache-Control"] = "no-cache",
    ["Pragma"] = "no-cache"
  })
  if not requestOk or not stream then
    return nil, "request failed for " .. relative .. "; check the Internet connection."
  end

  local metadata = getmetatable(stream)
  local response = metadata and metadata.__index and metadata.__index.response
  if response then
    local responseOk, status = pcall(response)
    if responseOk and status and status ~= 200 then
      pcall(function() stream.close() end)
      return nil, "HTTP " .. tostring(status) .. " while downloading " .. relative
    end
  end

  local temporary = target .. ".openstudio-part"
  local removed, removeError = removeIfExists(temporary)
  if not removed then
    pcall(function() stream.close() end)
    return nil, "cannot clear previous partial file: " .. tostring(removeError)
  end
  local output, openError = filesystem.open(temporary, "w")
  if not output then
    pcall(function() stream.close() end)
    return nil, "cannot write " .. temporary .. ": " .. tostring(openError)
  end

  local readOk, readError = pcall(function()
    for chunk in stream do
      local wrote, writeError = output:write(chunk)
      if not wrote then error(writeError or "disk write failed") end
    end
  end)
  pcall(function() stream.close() end)
  local closed, closeError = output:close()
  if not readOk then
    removeIfExists(temporary)
    return nil, "download failed for " .. relative .. ": " .. tostring(readError)
  end
  if closed == false then
    removeIfExists(temporary)
    return nil, "could not close " .. temporary .. ": " .. tostring(closeError)
  end
  return temporary
end

local function install(temporary, target)
  local backup = target .. ".openstudio-backup"
  if filesystem.exists(backup) then
    if filesystem.exists(target) then
      local removed, removeError = filesystem.remove(backup)
      if not removed then
        removeIfExists(temporary)
        return nil, "cannot clear old backup: " .. tostring(removeError)
      end
    else
      local restored, restoreError = filesystem.rename(backup, target)
      if not restored then
        removeIfExists(temporary)
        return nil, "cannot restore previous file: " .. tostring(restoreError)
      end
    end
  end

  local hadTarget = filesystem.exists(target)
  if hadTarget then
    local moved, moveError = filesystem.rename(target, backup)
    if not moved then
      removeIfExists(temporary)
      return nil, "cannot preserve existing file: " .. tostring(moveError)
    end
  end

  local moved, moveError = filesystem.rename(temporary, target)
  if not moved then
    if hadTarget then
      local restored, restoreError = filesystem.rename(backup, target)
      if not restored then
        return nil, "install failed and the previous file remains at " .. backup .. ": " .. tostring(restoreError)
      end
    end
    removeIfExists(temporary)
    return nil, "cannot install " .. target .. ": " .. tostring(moveError)
  end

  if hadTarget then
    local removed, removeError = filesystem.remove(backup)
    if not removed then return nil, "installed " .. target .. " but could not remove backup: " .. tostring(removeError) end
  end
  return true
end

for _, relative in ipairs(files) do
  local target = targetPath(relative)
  local parent = filesystem.path(target)
  local made, makeError = filesystem.makeDirectory(parent)
  if not made and not filesystem.isDirectory(parent) then
    io.stderr:write("Cannot create install directory: " .. tostring(makeError) .. "\n")
    return
  end

  local temporary, downloadError = download(relative, target)
  if not temporary then
    io.stderr:write(downloadError .. "\n")
    return
  end
  local installed, installError = install(temporary, target)
  if not installed then
    io.stderr:write(installError .. "\n")
    return
  end
end

io.write("OpenStudio AI installed. Start it with: openstudio\n")
