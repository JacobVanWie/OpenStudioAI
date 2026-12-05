local json = require("openstudio.json")
local githubModule = require("openstudio.github")

local function equal(actual, expected)
  assert(actual == expected, tostring(actual) .. " ~= " .. tostring(expected))
end

local diskFiles = {
  ["/home/project/main.lua"] = "print('local main')\n",
  ["/home/project/src/helper.lua"] = "return 2\n",
  ["/home/project/.env"] = "TOKEN=do-not-sync\n"
}
local directories = {
  ["/home"] = true,
  ["/home/project"] = true,
  ["/home/project/src"] = true,
  ["/home/.openstudio-ai"] = true
}

local function canonical(path)
  local parts = {}
  for segment in path:gmatch("[^/]+") do
    if segment == ".." then table.remove(parts)
    elseif segment ~= "." then parts[#parts + 1] = segment end
  end
  return "/" .. table.concat(parts, "/")
end

local filesystem
filesystem = {
  canonical = canonical,
  concat = function(path, child) return canonical(path .. "/" .. child) end,
  path = function(path) return path:match("^(.*)/[^/]*$") or "/" end,
  exists = function(path) path = canonical(path); return diskFiles[path] ~= nil or directories[path] == true end,
  isDirectory = function(path) return directories[canonical(path)] == true end,
  makeDirectory = function(path)
    path = canonical(path)
    local parent = path:match("^(.*)/[^/]*$") or "/"
    if parent ~= path and parent ~= "" then filesystem.makeDirectory(parent) end
    directories[path] = true
    return true
  end,
  list = function(path)
    path = canonical(path)
    local prefix, entries = path .. "/", {}
    local function add(fullPath, isDirectory)
      if fullPath:sub(1, #prefix) ~= prefix then return end
      local relative = fullPath:sub(#prefix + 1)
      local name = relative:match("^([^/]+)")
      if not name then return end
      local nested = relative:find("/", 1, true) ~= nil
      entries[(nested or isDirectory) and (name .. "/") or name] = true
    end
    for filePath in pairs(diskFiles) do add(filePath, false) end
    for directoryPath in pairs(directories) do
      if directoryPath ~= path then add(directoryPath, true) end
    end
    local names = {}
    for name in pairs(entries) do names[#names + 1] = name end
    table.sort(names)
    local index = 0
    return function()
      index = index + 1
      return names[index]
    end
  end,
  open = function(path, mode)
    path = canonical(path)
    if mode == "w" then
      local content = ""
      return {
        write = function(_, value) content = content .. value; return true end,
        close = function() diskFiles[path] = content; return true end
      }
    end
    local content, position = diskFiles[path], 1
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
}

local remoteFiles = {
  ["src/remote.lua"] = {content = "return 'from GitHub'\n", sha = "sha-remote"},
  ["README.md"] = {content = "Project readme\n", sha = "sha-readme"},
  [".env"] = {content = "TOKEN=not-for-sync\n", sha = "sha-secret"}
}
local uploadCount = 0
local function listRemote(directory)
  local prefix = directory == "" and "" or directory .. "/"
  local entries, seen = {}, {}
  for path, file in pairs(remoteFiles) do
    if path:sub(1, #prefix) == prefix then
      local remainder = path:sub(#prefix + 1)
      local first, rest = remainder:match("^([^/]+)(/.*)$")
      if rest then
        if not seen[first] then
          seen[first] = true
          entries[#entries + 1] = {type = "dir", path = prefix .. first}
        end
      elseif remainder ~= "" then
        entries[#entries + 1] = {
          type = "file", path = path, size = #file.content, sha = file.sha
        }
      end
    end
  end
  return entries
end

local function response(body, status, message)
  local sent = false
  return setmetatable({close = function() end}, {
    __index = {response = function() return status or 200, message or "OK", {} end},
    __call = function()
      if sent then return nil end
      sent = true
      return body
    end
  })
end

local internet = {
  request = function(url, body, headers, method)
    assert(headers["X-GitHub-Api-Version"] == "2022-11-28")
    if headers.Authorization then
      assert(headers.Authorization == "Bearer github-test-token")
    else
      assert(method ~= "PUT", "GitHub writes must include the saved token")
    end
    local endpoint = url:gsub("^https://api%.github%.com", "")
    local apiPath, query = endpoint:match("^(.-)%?ref=([^&]+)")
    if query then assert(query == "main") else apiPath = endpoint end
    if endpoint:find("per_page=", 1, true) then assert(endpoint:find("per_page=100", 1, true)) end
    local relative = apiPath:match("^/repos/example/project/contents/?(.*)$")
    assert(relative ~= nil, "unexpected GitHub API URL: " .. url)
    relative = relative:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)
    method = method or "GET"
    if method == "PUT" then
      local payload = assert(json.decode(body))
      local previous = remoteFiles[relative]
      if previous and payload.sha ~= previous.sha then return response('{"message":"SHA mismatch"}', 409, "Conflict") end
      local content = assert(githubModule.decodeBase64(payload.content))
      uploadCount = uploadCount + 1
      remoteFiles[relative] = {content = content, sha = "sha-upload-" .. uploadCount}
      return response('{"content":{"sha":"' .. remoteFiles[relative].sha .. '"}}', 200, "OK")
    elseif headers.Accept == "application/vnd.github.raw+json" then
      local file = remoteFiles[relative]
      if not file then return response('{"message":"Not Found"}', 404, "Not Found") end
      return response(file.content, 200, "OK")
    elseif relative == "" or (function()
      for path in pairs(remoteFiles) do
        if path:sub(1, #relative + 1) == relative .. "/" then return true end
      end
      return false
    end)() then
      return response(json.encode(listRemote(relative)), 200, "OK")
    elseif not remoteFiles[relative] then
      return response('{"message":"Not Found"}', 404, "Not Found")
    else
      local file = remoteFiles[relative]
      return response(json.encode({
        sha = file.sha,
        size = #file.content,
        encoding = "base64",
        content = githubModule.encodeBase64(file.content)
      }), 200, "OK")
    end
  end
}

local serialization = {serialize = json.encode, unserialize = json.decode}
local github = githubModule.new(filesystem, serialization, internet)
assert(github:configure("example/project", "main", "github-test-token"))
assert(github:hasToken())
assert(not github:configure("../example/project", "main", ""))
assert(not github:configure("example/project", "main", "token\ninjected"))
assert(not github:validateRoot("/home/.openstudio-ai", false))
local restored = githubModule.new(filesystem, serialization, internet)
assert(restored:hasToken(), "GitHub token should persist locally")

local remote, listError = github:listRemoteFiles()
assert(remote, listError)
assert(#remote == 2, "GitHub listing should omit credential files")
local download = assert(github:downloadFile("src/remote.lua"))
assert(download:find("from GitHub", 1, true))
local metadata = assert(github:remoteFile("README.md"))
equal(metadata.content, "Project readme\n")
assert(select(3, github:remoteFile("missing.lua")) == 404)

local localProject, scanError = github:localFiles("/home/project")
assert(localProject, scanError)
equal(#localProject, 2)
equal(localProject[1].path, "main.lua")
local created, uploadError = github:uploadFile("new.lua", "return 3\n")
assert(created, uploadError)
equal(remoteFiles["new.lua"].content, "return 3\n")
local updated, updateError = github:uploadFile("README.md", "Updated readme\n", metadata.sha)
assert(updated, updateError)
equal(remoteFiles["README.md"].content, "Updated readme\n")
assert(not github:uploadFile("../outside.lua", "bad"))
assert(github:configure("example/project", "main", "DELETE"))
assert(not github:hasToken())
assert(github:listRemoteFiles(), "public repository reads should work without a token")
assert(not github:uploadFile("new.lua", "return 4\n"), "uploads should require a token")

print("GitHub sync smoke test passed.")
