local editor = require("openstudio.editor")
local files = require("openstudio.files")

local M = {}
local ROOT = "/home"
local MAX_DIRECTORIES = 200
local MAX_SEARCH_FILES = 1000
local MAX_SEARCH_RESULTS = 20

local function within(root, path)
  return path == root or path:sub(1, #root + 1) == root .. "/"
end

local function excluded(path, protectedPaths)
  local lower = path:lower()
  local blocked = {
    "/home/.openstudio-ai",
    "/home/.ssh",
    "/home/.gnupg"
  }
  for _, prefix in ipairs(protectedPaths) do blocked[#blocked + 1] = prefix end
  for _, prefix in ipairs(blocked) do
    if within(prefix, path) then return true end
  end
  local name = lower:match("([^/]+)$") or lower
  return name:match("^%.env") ~= nil or name:find("credential", 1, true) ~= nil or
    name:find("secret", 1, true) ~= nil or name:find("token", 1, true) ~= nil or
    name == "id_rsa" or name == "id_ed25519" or name:match("%.pem$") ~= nil or
    name:match("%.key$") ~= nil
end

local textExtensions = {
  lua = true, txt = true, md = true, json = true, cfg = true, ini = true,
  log = true, xml = true, yaml = true, yml = true, sh = true, py = true,
  csv = true, html = true, htm = true, properties = true
}

function M.new(filesystem, appSource)
  local client = {protectedPaths = {
    "/usr/lib/openstudio",
    "/usr/bin/openstudio.lua"
  }}
  if type(appSource) == "string" and appSource:sub(1, 1) == "@" then
    appSource = appSource:sub(2)
    if appSource:sub(1, 1) == "/" then
      client.protectedPaths[#client.protectedPaths + 1] = appSource
      local applicationRoot = appSource:match("^(.*)/openstudio/app%.lua$")
      if applicationRoot then client.protectedPaths[#client.protectedPaths + 1] = applicationRoot end
    end
  else
    appSource = nil
  end

  function client:resolve(path, base)
    if type(path) ~= "string" or path == "" or #path > 512 then
      return nil, "path must be a non-empty string no longer than 512 bytes"
    end
    if path:find("[%z\1-\31\127]") then return nil, "path contains control characters" end
    if path:sub(1, 1) ~= "/" then path = filesystem.concat(base or ROOT, path) end
    local canonical = filesystem.canonical(path)
    if canonical and #canonical > 1 then canonical = canonical:gsub("/+$", "") end
    if not canonical or not within(ROOT, canonical) then
      return nil, "agent file access is confined to /home"
    end
    if excluded(canonical, client.protectedPaths) then return nil, "that path is protected from AI access" end
    return canonical
  end

  local function list(path)
    local entries, reason = files.list(filesystem, path)
    if not entries then return nil, reason end
    local output = {}
    for _, entry in ipairs(entries) do
      local safePath = client:resolve(entry.path)
      if safePath then
        output[#output + 1] = (entry.directory and "DIR  " or "FILE ") .. entry.name
      end
    end
    return table.concat(output, "\n")
  end

  local function search(query)
    if type(query) ~= "string" or #query < 2 or #query > 100 then
      return nil, "search query must be 2 to 100 bytes"
    end
    local queue, head, directoryCount, fileCount = {ROOT}, 1, 0, 0
    local matches, issues, truncated = {}, {}, false
    while head <= #queue and directoryCount < MAX_DIRECTORIES and
      fileCount < MAX_SEARCH_FILES and #matches < MAX_SEARCH_RESULTS do
      local directory = queue[head]
      head = head + 1
      directoryCount = directoryCount + 1
      local entries = files.list(filesystem, directory)
      if not entries then
        if #issues < 5 then issues[#issues + 1] = "Could not list " .. directory end
      else
        for _, entry in ipairs(entries) do
          local safePath = client:resolve(entry.path)
          if safePath then
            if entry.directory then
              if #queue < MAX_DIRECTORIES then queue[#queue + 1] = safePath end
              if #queue >= MAX_DIRECTORIES then truncated = true end
            else
              local extension = entry.name:match("%.([%w]+)$")
              if extension and textExtensions[extension:lower()] then
                fileCount = fileCount + 1
                local contents, readError = editor.readFile(filesystem, safePath)
                if contents then
                  for lineNumber, line in ipairs((function()
                    local result = {}
                    for item in (contents .. "\n"):gmatch("(.-)\n") do result[#result + 1] = item end
                    return result
                  end)()) do
                    if line:lower():find(query:lower(), 1, true) then
                      local excerpt = line:sub(1, 180)
                      matches[#matches + 1] = safePath .. ":" .. lineNumber .. ": " .. excerpt
                      if #matches >= MAX_SEARCH_RESULTS then break end
                    end
                  end
                elseif #issues < 5 then
                  issues[#issues + 1] = "Could not read " .. safePath .. ": " .. tostring(readError)
                end
              end
            end
          end
          if fileCount >= MAX_SEARCH_FILES or #matches >= MAX_SEARCH_RESULTS then break end
        end
      end
    end
    if head <= #queue or directoryCount >= MAX_DIRECTORIES or fileCount >= MAX_SEARCH_FILES then
      truncated = true
    end
    if #matches == 0 then matches[1] = "No matches found in the scanned text files." end
    for _, issue in ipairs(issues) do matches[#matches + 1] = issue end
    if truncated then matches[#matches + 1] = "Search was bounded by local scan limits; narrow the query or inspect a directory directly." end
    return table.concat(matches, "\n")
  end

  function client:prepare(action, base)
    if type(action) ~= "table" or type(action.action) ~= "string" then
      return nil, "expected a JSON object with an action field"
    end
    if action.action == "done" then
      if type(action.message) ~= "string" then return nil, "done action needs a message" end
      return {kind = "done", message = action.message:sub(1, 3000)}
    elseif action.action == "list" then
      local path, reason = self:resolve(action.path or base, base)
      if not path then return nil, reason end
      if not filesystem.isDirectory(path) then return nil, "list target is not a directory" end
      local result, listError = list(path)
      if not result then return nil, listError end
      return {kind = "result", text = result}
    elseif action.action == "read" then
      local path, reason = self:resolve(action.path, base)
      if not path then return nil, reason end
      if filesystem.isDirectory(path) then return nil, "read target is a directory" end
      local contents, readError = editor.readFile(filesystem, path)
      if not contents then return nil, readError or "file could not be read" end
      return {kind = "result", text = "FILE " .. path .. "\n" .. contents}
    elseif action.action == "search" then
      local result, searchError = search(action.query)
      if not result then return nil, searchError end
      return {kind = "result", text = result}
    elseif action.action == "write" then
      local path, reason = self:resolve(action.path, base)
      if not path then return nil, reason end
      if type(action.content) ~= "string" then return nil, "write action needs string content" end
      if #action.content > editor.MAX_FILE_BYTES then return nil, "file exceeds the 32 KiB editor limit" end
      if filesystem.isDirectory(path) then return nil, "write target is a directory" end
      local parent = filesystem.path(path)
      if not filesystem.isDirectory(parent) then return nil, "parent directory does not exist; create it first" end
      local before = ""
      if filesystem.exists(path) then
        before, reason = editor.readFile(filesystem, path)
        if not before then return nil, reason end
      end
      return {kind = "write", path = path, before = before, content = action.content}
    elseif action.action == "mkdir" then
      local path, reason = self:resolve(action.path, base)
      if not path then return nil, reason end
      if filesystem.exists(path) then return nil, "directory already exists" end
      local parent = filesystem.path(path)
      if not filesystem.isDirectory(parent) then return nil, "parent directory does not exist" end
      return {kind = "mkdir", path = path}
    elseif action.action == "run" then
      local path, reason = self:resolve(action.path, base)
      if not path then return nil, reason end
      if path:sub(-4):lower() ~= ".lua" then return nil, "only Lua files may be run by the agent" end
      if filesystem.isDirectory(path) or not filesystem.exists(path) then return nil, "run target must be an existing Lua file" end
      return {kind = "run", path = path}
    end
    return nil, "unsupported agent action"
  end

  function client:performReadAction(action, base)
    local prepared, reason = self:prepare(action, base)
    if not prepared then return nil, reason end
    if prepared.kind ~= "result" and prepared.kind ~= "done" then
      return nil, "this action needs explicit user approval"
    end
    return prepared
  end

  return client
end

function M.parseAction(source, json)
  if type(source) ~= "string" then return nil, "agent response must be JSON text" end
  source = source:match("^%s*```[%w_-]*%s*(.-)%s*```%s*$") or source
  local action, reason = json.decode(source)
  if type(action) ~= "table" then return nil, reason or "agent response must be a JSON object" end
  return action
end

return M
