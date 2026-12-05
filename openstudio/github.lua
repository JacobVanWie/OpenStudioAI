local json = require("openstudio.json")
local editor = require("openstudio.editor")

local M = {}
local CONFIG_DIRECTORY = "/home/.openstudio-ai"
local CONFIG_PATH = CONFIG_DIRECTORY .. "/github"
local ROOT = "/home"
local MAX_FILES = 50
local MAX_DIRECTORIES = 100
local MAX_LOCAL_ENTRIES_PER_DIRECTORY = 200
local MAX_REMOTE_ENTRIES_PER_DIRECTORY = 100
local MAX_TOTAL_BYTES = 131072
local MAX_RESPONSE_BYTES = 65536
local API = "https://api.github.com"
local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local textExtensions = {
  lua = true, txt = true, md = true, json = true, cfg = true, ini = true,
  log = true, xml = true, yaml = true, yml = true, sh = true, py = true,
  csv = true, html = true, htm = true, properties = true, css = true,
  js = true, toml = true, c = true, h = true
}

local function within(root, path)
  return path == root or path:sub(1, #root + 1) == root .. "/"
end

local function encodeUrl(value)
  return (value:gsub("([^A-Za-z0-9%-_%.~])", function(character)
    return string.format("%%%02X", string.byte(character))
  end))
end

local function encodePath(path)
  local encoded = {}
  for segment in path:gmatch("[^/]+") do encoded[#encoded + 1] = encodeUrl(segment) end
  return table.concat(encoded, "/")
end

local function safePath(path)
  if type(path) ~= "string" or path == "" or #path > 512 or path:sub(1, 1) == "/" or
    path:find("//", 1, true) or path:find("[\\%z\1-\31\127]") then
    return false
  end
  for segment in path:gmatch("[^/]+") do
    local lower = segment:lower()
    if segment == "." or segment == ".." or lower == ".git" or lower == ".ssh" or
      lower == ".gnupg" or lower == ".openstudio-ai" or lower:match("^%.env") or
      lower:find("credential", 1, true) or lower:find("secret", 1, true) or
      lower:find("token", 1, true) or lower == "id_rsa" or lower == "id_ed25519" or
      lower:match("%.pem$") or lower:match("%.key$") then
      return false
    end
  end
  return true
end

local function safeRelative(path)
  if not safePath(path) then return false end
  local name = path:match("([^/]+)$") or path
  if name == ".gitignore" or name == "LICENSE" or name == "Makefile" then return true end
  local extension = name:match("%.([%w]+)$")
  return extension ~= nil and textExtensions[extension:lower()] == true
end

local function encodeBase64(value)
  local output = {}
  for index = 1, #value, 3 do
    local first, second, third = value:byte(index, index + 2)
    second, third = second or 0, third or 0
    local combined = first * 65536 + second * 256 + third
    output[#output + 1] = alphabet:sub(math.floor(combined / 262144) % 64 + 1, math.floor(combined / 262144) % 64 + 1)
    output[#output + 1] = alphabet:sub(math.floor(combined / 4096) % 64 + 1, math.floor(combined / 4096) % 64 + 1)
    output[#output + 1] = index + 1 <= #value
      and alphabet:sub(math.floor(combined / 64) % 64 + 1, math.floor(combined / 64) % 64 + 1) or "="
    output[#output + 1] = index + 2 <= #value
      and alphabet:sub(combined % 64 + 1, combined % 64 + 1) or "="
  end
  return table.concat(output)
end

local function decodeBase64(value)
  local lookup = {}
  for index = 1, #alphabet do lookup[alphabet:sub(index, index)] = index - 1 end
  value = value:gsub("%s", "")
  local output, buffer, bits = {}, 0, 0
  for character in value:gmatch(".") do
    if character == "=" then break end
    local digit = lookup[character]
    if digit == nil then return nil, "GitHub returned invalid base64 content" end
    buffer, bits = buffer * 64 + digit, bits + 6
    if bits >= 8 then
      bits = bits - 8
      output[#output + 1] = string.char(math.floor(buffer / 2 ^ bits) % 256)
      buffer = buffer % 2 ^ bits
    end
  end
  return table.concat(output)
end

local function responseInfo(request)
  local metadata = getmetatable(request)
  local index = type(metadata) == "table" and metadata.__index
  local response = type(index) == "table" and index.response
  if type(response) ~= "function" then return nil end
  local ok, status, message = pcall(response)
  if not ok then return nil end
  return tonumber(status), type(message) == "string" and message or nil
end

local function errorMessage(body, statusMessage)
  local decoded = json.decode(body)
  local message = decoded and decoded.message
  if type(message) ~= "string" and decoded and type(decoded.error) == "table" then
    message = decoded.error.message
  end
  return type(message) == "string" and message or statusMessage or "request rejected"
end

function M.new(filesystem, serialization, internet)
  local config = {repo = "", branch = "main", token = nil}
  if filesystem.exists(CONFIG_PATH) and not filesystem.isDirectory(CONFIG_PATH) then
    local handle = filesystem.open(CONFIG_PATH, "r")
    if handle then
      local serialized = handle:read(4096) or ""
      handle:close()
      local ok, saved = pcall(serialization.unserialize, serialized)
      if ok and type(saved) == "table" then
        if type(saved.repo) == "string" then config.repo = saved.repo end
        if type(saved.branch) == "string" then config.branch = saved.branch end
        if type(saved.token) == "string" then config.token = saved.token end
      end
    end
  end
  local client = {config = config}

  local function persist()
    local made, makeError = filesystem.makeDirectory(CONFIG_DIRECTORY)
    if not made and not filesystem.isDirectory(CONFIG_DIRECTORY) then return nil, makeError end
    local handle, openError = filesystem.open(CONFIG_PATH, "w")
    if not handle then return nil, openError end
    local wrote, writeError = handle:write(serialization.serialize(client.config))
    local closed, closeError = handle:close()
    if not wrote then return nil, writeError end
    if closed == false then return nil, closeError end
    return true
  end

  function client:configure(repo, branch, token)
    repo, branch, token = tostring(repo or ""):match("^%s*(.-)%s*$"),
      tostring(branch or ""):match("^%s*(.-)%s*$"), tostring(token or ""):match("^%s*(.-)%s*$")
    if not repo:match("^[%w%.%-_]+/[%w%.%-_]+$") then
      return nil, "repository must be owner/name"
    end
    if branch == "" or #branch > 200 or branch:find("[%z\1-\31\127]") then
      return nil, "enter a valid Git branch name"
    end
    if token ~= "" and token ~= "DELETE" and (#token > 512 or token:find("[%c]")) then
      return nil, "GitHub token contains invalid characters or is too long"
    end
    local nextToken = self.config.token
    if token == "DELETE" then nextToken = nil
    elseif token ~= "" then nextToken = token end
    local previous = self.config
    self.config = {repo = repo, branch = branch, token = nextToken}
    local saved, saveError = persist()
    if not saved then self.config = previous; return nil, saveError end
    return true
  end

  function client:hasToken()
    return type(self.config.token) == "string" and self.config.token ~= ""
  end

  function client:validateRoot(root, mustExist)
    if type(root) ~= "string" then return nil, "choose a project directory under /home" end
    root = filesystem.canonical(root)
    if not root or not within(ROOT, root) or root == ROOT then
      return nil, "project directory must be under /home"
    end
    if not safePath(root:sub(#ROOT + 2)) then
      return nil, "project directory is protected from GitHub sync"
    end
    if filesystem.exists(root) and not filesystem.isDirectory(root) then
      return nil, "project path is a file, not a directory"
    end
    if mustExist and not filesystem.isDirectory(root) then
      return nil, "choose an existing project directory under /home"
    end
    return root
  end

  local function request(path, body, method, accept, limit)
    if not internet then return nil, "GitHub sync requires an Internet Card." end
    if client.config.repo == "" then return nil, "configure a GitHub repository first" end
    local headers = {
      ["Accept"] = accept or "application/vnd.github+json",
      ["X-GitHub-Api-Version"] = "2022-11-28",
      ["Cache-Control"] = "no-cache"
    }
    if body then headers["Content-Type"] = "application/json" end
    if client:hasToken() then headers.Authorization = "Bearer " .. client.config.token end
    local ok, stream = pcall(internet.request, API .. path, body, headers, method or "GET")
    if not ok or not stream then return nil, "could not start GitHub request; check the network" end
    local chunks, size = {}, 0
    local readOk, readError = pcall(function()
      for chunk in stream do
        if type(chunk) ~= "string" then error("GitHub returned a non-text response chunk") end
        size = size + #chunk
        if size > (limit or MAX_RESPONSE_BYTES) then error("GitHub response exceeds the local size limit") end
        chunks[#chunks + 1] = chunk
      end
    end)
    local status, statusMessage = responseInfo(stream)
    pcall(function() stream.close() end)
    if not readOk then
      local detail = status and ("HTTP " .. status .. (statusMessage and " " .. statusMessage or ""))
        or tostring(readError):gsub("[%c]", " "):sub(1, 160)
      return nil, "GitHub response read failed: " .. detail, status
    end
    local response = table.concat(chunks)
    if status and (status < 200 or status >= 300) then
      return nil, "GitHub HTTP " .. status .. ": " ..
        tostring(errorMessage(response, statusMessage)):gsub("[%c]", " "):sub(1, 160), status
    end
    return response, nil, status
  end

  local function contentsPath(path)
    return "/repos/" .. client.config.repo .. "/contents" ..
      (path and path ~= "" and "/" .. encodePath(path) or "")
  end

  local function apiBranchQuery()
    return "?ref=" .. encodeUrl(client.config.branch)
  end

  function client:listRemoteFiles()
    local queue, head, directoryCount, totalBytes, result = {""}, 1, 0, 0, {}
    while head <= #queue and directoryCount < MAX_DIRECTORIES do
      local directory = queue[head]
      head, directoryCount = head + 1, directoryCount + 1
      local response, reason = request(contentsPath(directory) .. apiBranchQuery() .. "&per_page=100")
      if not response then return nil, reason end
      local decoded, decodeError = json.decode(response)
      if type(decoded) ~= "table" then return nil, "GitHub directory response was invalid: " .. tostring(decodeError) end
      if #decoded >= MAX_REMOTE_ENTRIES_PER_DIRECTORY then
        return nil, "GitHub folder has too many entries to sync safely: " .. (directory ~= "" and directory or "/")
      end
      for _, entry in ipairs(decoded) do
        if type(entry) == "table" and type(entry.path) == "string" then
          if entry.type == "dir" and safePath(entry.path) then
            if #queue >= MAX_DIRECTORIES then return nil, "repository has too many directories to sync" end
            queue[#queue + 1] = entry.path
          elseif entry.type == "file" and safeRelative(entry.path) and tonumber(entry.size) then
            local size = tonumber(entry.size)
            if size > editor.MAX_FILE_BYTES then
              return nil, "remote file exceeds the 32 KiB limit: " .. entry.path
            end
            if #result >= MAX_FILES then return nil, "repository has more than 50 supported text files" end
            totalBytes = totalBytes + size
            if totalBytes > MAX_TOTAL_BYTES then return nil, "repository exceeds the 128 KiB sync limit" end
            result[#result + 1] = {path = entry.path, size = size, sha = entry.sha}
          end
        end
      end
    end
    if head <= #queue then
      return nil, "repository has too many directories to sync"
    end
    table.sort(result, function(left, right) return left.path < right.path end)
    return result
  end

  function client:downloadFile(path)
    if not safeRelative(path) then return nil, "remote file path is not allowed" end
    local body, reason = request(contentsPath(path) .. apiBranchQuery(), nil, "GET",
      "application/vnd.github.raw+json", editor.MAX_FILE_BYTES)
    if not body then return nil, reason end
    return body
  end

  function client:localFiles(root)
    local reason
    root, reason = self:validateRoot(root, true)
    if not root then return nil, reason end
    local queue, head, directoryCount, totalBytes, result = {{path = root, relative = ""}}, 1, 0, 0, {}
    while head <= #queue and directoryCount < MAX_DIRECTORIES do
      local current = queue[head]
      head, directoryCount = head + 1, directoryCount + 1
      local iterator, reason = filesystem.list(current.path)
      if not iterator then return nil, "cannot list " .. current.path .. ": " .. tostring(reason) end
      local entryCount = 0
      for name in iterator do
        entryCount = entryCount + 1
        if entryCount > MAX_LOCAL_ENTRIES_PER_DIRECTORY then
          return nil, "local folder has too many entries to sync safely: " .. current.path
        end
        local isDirectory = name:sub(-1) == "/"
        local cleanName = isDirectory and name:sub(1, -2) or name
        local path = filesystem.concat(current.path, cleanName)
        local relative = current.relative == "" and cleanName or current.relative .. "/" .. cleanName
        if isDirectory then
          if safePath(relative) then
            if #queue >= MAX_DIRECTORIES then return nil, "project has too many directories to sync" end
            queue[#queue + 1] = {path = path, relative = relative}
          end
        elseif safeRelative(relative) then
          if #result >= MAX_FILES then return nil, "project has more than 50 supported text files" end
          local contents, readError = editor.readFile(filesystem, path)
          if not contents then return nil, "cannot read " .. path .. ": " .. tostring(readError) end
          totalBytes = totalBytes + #contents
          if totalBytes > MAX_TOTAL_BYTES then return nil, "project exceeds the 128 KiB sync limit" end
          result[#result + 1] = {path = relative, localPath = path, content = contents}
        end
      end
    end
    if head <= #queue then
      return nil, "project has too many directories to sync"
    end
    table.sort(result, function(left, right) return left.path < right.path end)
    return result
  end

  function client:remoteFile(path)
    if not safeRelative(path) then return nil, "file path is not allowed" end
    local response, reason, status = request(contentsPath(path) .. apiBranchQuery())
    if not response then
      if status == 404 then return nil, nil, 404 end
      return nil, reason, status
    end
    local decoded, decodeError = json.decode(response)
    if type(decoded) ~= "table" or type(decoded.sha) ~= "string" or type(decoded.content) ~= "string" then
      return nil, "GitHub file metadata was invalid: " .. tostring(decodeError)
    end
    if tonumber(decoded.size) and tonumber(decoded.size) > editor.MAX_FILE_BYTES then
      return nil, "remote file exceeds the 32 KiB limit"
    end
    local content, decodeReason = decodeBase64(decoded.content)
    if not content then return nil, decodeReason end
    if #content > editor.MAX_FILE_BYTES then return nil, "remote file exceeds the 32 KiB limit" end
    return {sha = decoded.sha, content = content}
  end

  function client:uploadFile(path, content, sha)
    if not safeRelative(path) then return nil, "file path is not allowed" end
    if type(content) ~= "string" or #content > editor.MAX_FILE_BYTES then
      return nil, "file exceeds the 32 KiB limit"
    end
    if not self:hasToken() then return nil, "a GitHub token with Contents write permission is required" end
    local payload = {
      message = "OpenStudio AI: sync " .. path,
      content = encodeBase64(content),
      branch = self.config.branch
    }
    if sha then payload.sha = sha end
    local body, encodeError = json.encode(payload)
    if not body then return nil, encodeError or "could not encode GitHub file update" end
    local response, reason = request(contentsPath(path), body, "PUT")
    if not response then return nil, reason end
    local decoded, decodeError = json.decode(response)
    if type(decoded) ~= "table" or type(decoded.content) ~= "table" then
      return nil, "GitHub upload response was invalid: " .. tostring(decodeError)
    end
    return true
  end

  return client
end

M.safeRelative = safeRelative
M.encodeBase64 = encodeBase64
M.decodeBase64 = decodeBase64
return M
