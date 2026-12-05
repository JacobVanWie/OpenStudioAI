local component = require("component")
local filesystem = require("filesystem")
local internet = require("internet")

local repository = "JacobVanWie/OpenStudioAI"
local branch = "main"
local staging = "/tmp/openstudio-ai-install"
local destination = "/usr/lib/openstudio"

local files = {
  "openstudio/app.lua",
  "openstudio/ai.lua",
  "openstudio/editor.lua",
  "openstudio/files.lua",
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

local ok, reason = filesystem.makeDirectory(staging)
if not ok and not filesystem.isDirectory(staging) then
  io.stderr:write("Cannot create staging directory: " .. tostring(reason) .. "\n")
  return
end

local function download(relative)
  local url = "https://raw.githubusercontent.com/" .. repository .. "/" .. branch .. "/" .. relative
  local request, requestError = pcall(internet.request, url)
  if not request then return nil, "request failed" end
  local stream = requestError
  if not stream then return nil, "request failed" end

  local metadata = getmetatable(stream)
  local response = metadata and metadata.__index and metadata.__index.response
  if response then
    local responseOk, status = pcall(response)
    if responseOk and status and status ~= 200 then
      pcall(function() stream.close() end)
      return nil, "HTTP " .. tostring(status) .. " while downloading " .. relative
    end
  end

  local path = filesystem.concat(staging, relative)
  local parent = filesystem.path(path)
  local made, makeError = filesystem.makeDirectory(parent)
  if not made and not filesystem.isDirectory(parent) then
    pcall(function() stream.close() end)
    return nil, "cannot create staging folder: " .. tostring(makeError)
  end
  local output, openError = filesystem.open(path, "w")
  if not output then
    pcall(function() stream.close() end)
    return nil, "cannot write staged file: " .. tostring(openError)
  end
  local readOk, readError = pcall(function()
    for chunk in stream do
      local wrote, writeError = output:write(chunk)
      if not wrote then error(writeError or "disk write failed") end
    end
  end)
  pcall(function() stream.close() end)
  local closed, closeError = output:close()
  if not readOk then return nil, "download failed for " .. relative .. ": " .. tostring(readError) end
  if closed == false then return nil, "could not close staged file: " .. tostring(closeError) end
  return path
end

for _, relative in ipairs(files) do
  local path, downloadError = download(relative)
  if not path then
    io.stderr:write(downloadError .. "\n")
    filesystem.remove(staging)
    return
  end
end

for _, relative in ipairs(files) do
  local source = filesystem.concat(staging, relative)
  local target = relative == "openstudio-ai.lua"
    and "/usr/bin/openstudio.lua"
    or filesystem.concat(destination, relative:sub(12))
  local parent = filesystem.path(target)
  local made, makeError = filesystem.makeDirectory(parent)
  if not made and not filesystem.isDirectory(parent) then
    io.stderr:write("Cannot create install directory: " .. tostring(makeError) .. "\n")
    filesystem.remove(staging)
    return
  end
  local input, inputError = filesystem.open(source, "r")
  if not input then
    io.stderr:write("Cannot read staged file: " .. tostring(inputError) .. "\n")
    filesystem.remove(staging)
    return
  end
  local output, outputError = filesystem.open(target, "w")
  if not output then
    input:close()
    io.stderr:write("Cannot write " .. target .. ": " .. tostring(outputError) .. "\n")
    filesystem.remove(staging)
    return
  end
  local copyOk, copyError = pcall(function()
    while true do
      local chunk = input:read(1024)
      if not chunk then break end
      local wrote, writeError = output:write(chunk)
      if not wrote then error(writeError or "disk write failed") end
    end
  end)
  input:close()
  output:close()
  if not copyOk then
    io.stderr:write("Install failed for " .. target .. ": " .. tostring(copyError) .. "\n")
    filesystem.remove(staging)
    return
  end
end

filesystem.remove(staging)
io.write("OpenStudio AI installed. Start it with: openstudio\n")
