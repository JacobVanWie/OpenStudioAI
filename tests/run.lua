package.path = "./?.lua;./?/init.lua;" .. package.path

local json = require("openstudio.json")
local lexer = require("openstudio.lexer")
local editor = require("openstudio.editor")
local runner = require("openstudio.runner")
local files = require("openstudio.files")
local patch = require("openstudio.patch")
local agentModule = require("openstudio.agent")
local githubModule = require("openstudio.github")

local function equal(actual, expected, message)
  assert(actual == expected, (message or "values differ") .. ": " .. tostring(actual) .. " ~= " .. tostring(expected))
end

local decoded, decodeError = json.decode('{"name":"OpenStudio","ok":true,"items":[1,"two"]}')
assert(decoded, decodeError)
equal(decoded.name, "OpenStudio")
equal(decoded.ok, true)
equal(decoded.items[2], "two")
local encoded = json.encode({name = "Lua\nIDE", count = 3})
local roundTrip = json.decode(encoded)
equal(roundTrip.name, "Lua\nIDE")
equal(roundTrip.count, 3)
assert(not json.decode('{"broken":'))
equal(json.decode("null"), json.null)
equal(json.decode('"\\ud83d\\ude00"'), "\240\159\152\128")
assert(not json.decode("01"))
assert(not json.decode("2."))

local tokenLines = lexer.tokenize({"--[[ comment", "still ]] return 5"})
equal(tokenLines[1][1].kind, "comment")
equal(tokenLines[2][1].kind, "comment")
equal(tokenLines[2][3].kind, "keyword")
equal(tokenLines[2][5].kind, "number")

local buffer = editor.new("/tmp/test.lua", "ab\ncd")
buffer.x = 2
buffer:insert("!")
equal(buffer.lines[1], "a!b")
buffer:newline()
equal(buffer.lines[1], "a!")
equal(buffer.lines[2], "b")
buffer:backspace()
equal(buffer.lines[1], "a!b")
equal(buffer.dirty, true)
equal(buffer:text(), "a!b\ncd")

local manyLines = {"--[["}
for index = 2, 32 do manyLines[index] = "comment" end
manyLines[33] = "return 1"
local cachedEditor = editor.new("/tmp/large.lua", table.concat(manyLines, "\n"))
local cachedTokens = cachedEditor:tokensForRange(33, 33, 20)
equal(cachedTokens[33][1].kind, "comment")
cachedEditor.x, cachedEditor.y = 5, 1
cachedEditor:insert(" ]]")
cachedTokens = cachedEditor:tokensForRange(33, 33, 20)
equal(cachedTokens[33][1].kind, "keyword")

local fakeFiles = {
  concat = function(path, name) return path .. "/" .. name end,
  list = function()
    local entries, index = {"z.lua", "src/", "a.lua"}, 0
    return function()
      index = index + 1
      return entries[index]
    end
  end,
  isDirectory = function(path) return path:match("/src$") ~= nil end
}
local listed = files.list(fakeFiles, "/home")
equal(listed[1].name, "src")
equal(listed[1].directory, true)
equal(listed[2].name, "a.lua")
assert(not files.join(fakeFiles, "/home", "../private.lua"))
local diff = table.concat(patch.diff("print('old')", "print('new')"), "\n")
assert(diff:find("- print('old')", 1, true))
assert(diff:find("+ print('new')", 1, true))

local agentFiles = {
  ["/home/project/main.lua"] = "print('unique search phrase')\n",
  ["/home/project/notes.txt"] = "project notes\n",
  ["/home/project/.env.local"] = "SECRET=do-not-share\n",
  ["/home/ide-source/openstudio/app.lua"] = "IDE source\n"
}
local agentDirectories = {
  ["/home"] = true,
  ["/home/project"] = true,
  ["/home/ide-source"] = true,
  ["/home/ide-source/openstudio"] = true,
  ["/home/.ssh"] = true,
  ["/home/.openstudio-ai"] = true
}
local agentListings = {
  ["/home"] = {"project/", "ide-source/", ".ssh/", ".openstudio-ai/"},
  ["/home/project"] = {"main.lua", "notes.txt", ".env.local"},
  ["/home/ide-source"] = {"openstudio/"},
  ["/home/ide-source/openstudio"] = {"app.lua"}
}
local function canonicalAgentPath(path)
  local parts = {}
  for part in path:gmatch("[^/]+") do
    if part == ".." then table.remove(parts)
    elseif part ~= "." then parts[#parts + 1] = part end
  end
  return "/" .. table.concat(parts, "/")
end
local agentFilesystem = {
  canonical = canonicalAgentPath,
  concat = function(path, child) return path .. (path:sub(-1) == "/" and "" or "/") .. child end,
  path = function(path) return path:match("^(.*)/[^/]*$") end,
  exists = function(path) return agentFiles[path] ~= nil or agentDirectories[path] == true end,
  isDirectory = function(path) return agentDirectories[path] == true end,
  list = function(path)
    local entries, index = agentListings[path] or {}, 0
    return function()
      index = index + 1
      return entries[index]
    end
  end,
  open = function(path, mode)
    if mode == "w" then return nil, "write not expected in a prepare test" end
    local content, position = agentFiles[path], 1
    if not content then return nil, "missing" end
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
local localAgent = agentModule.new(agentFilesystem, "@/home/ide-source/openstudio/app.lua")
local protectedPath, protectedReason = localAgent:resolve("/home/.openstudio-ai/settings")
assert(not protectedPath and protectedReason:find("protected", 1, true))
assert(not localAgent:resolve("/home/.ssh/id_ed25519"))
assert(not localAgent:resolve("/home/project/.env.local"))
assert(not localAgent:resolve("/home/ide-source/openstudio/app.lua"))
assert(not localAgent:resolve("/etc/passwd"))
assert(not localAgent:resolve("/home/project/../../etc/passwd"))
equal(localAgent:resolve("main.lua", "/home/project"), "/home/project/main.lua")
local homeListing = assert(localAgent:prepare({action = "list", path = "/home"}))
assert(not homeListing.text:find("ide-source", 1, true))
assert(not homeListing.text:find(".ssh", 1, true))
assert(not homeListing.text:find(".openstudio-ai", 1, true))
local projectListing = assert(localAgent:prepare({action = "list", path = "/home/project"}))
assert(not projectListing.text:find(".env.local", 1, true))
local searchResult = assert(localAgent:prepare({action = "search", query = "unique search"}))
assert(searchResult.text:find("/home/project/main.lua:1", 1, true))
local safeWrite = assert(localAgent:prepare({
  action = "write", path = "/home/project/new.lua", content = "print('new')"
}))
equal(safeWrite.kind, "write")
assert(not localAgent:performReadAction({action = "write", path = "/home/project/new.lua", content = ""}))
local mkdir = assert(localAgent:prepare({action = "mkdir", path = "/home/project/new-dir"}))
equal(mkdir.kind, "mkdir")
local runAction = assert(localAgent:prepare({action = "run", path = "/home/project/main.lua"}))
equal(runAction.kind, "run")
assert(not localAgent:prepare({action = "run", path = "/home/project/notes.txt"}))
local parsedAgentAction = assert(agentModule.parseAction('```json\n{"action":"read","path":"/home/project/main.lua"}\n```', json))
equal(parsedAgentAction.action, "read")
assert(not agentModule.parseAction("not json", json))
equal(githubModule.encodeBase64("OpenAI"), "T3BlbkFJ")
equal(githubModule.decodeBase64("T3BlbkFJ"), "OpenAI")
assert(not githubModule.safeRelative("../private.lua"))
assert(not githubModule.safeRelative(".env"))
assert(githubModule.safeRelative(".github/workflows/check.yml"))

local captured = {}
local runOk = runner.run("tests/fixtures/ok.lua", function(line) captured[#captured + 1] = line end)
equal(runOk.ok, true)
equal(captured[1], "runner smoke test")
local localRun = runner.run("tests/fixtures/require.lua", function(line) captured[#captured + 1] = line end)
equal(localRun.ok, true)
equal(captured[2], "local dependency loaded")
local runError = runner.run("tests/fixtures/error.lua")
equal(runError.ok, false)
equal(runError.line, 2)
assert(runError.error:find("expected test failure", 1, true))

local ai = require("openstudio.ai")
local stored, requestHeaders, requestBody = {["/home/helper.lua"] = "return 3"}, nil, nil
local directories = {["/home"] = true, ["/home/.openstudio-ai"] = true}
local fakeFilesystem = {
  exists = function(path) return stored[path] ~= nil or directories[path] == true end,
  isDirectory = function(path) return directories[path] == true end,
  path = function(path) return path:match("^(.*)/[^/]*$") .. "/" end,
  concat = function(path, child) return path .. child end,
  makeDirectory = function(path)
    if directories[path] then return nil, "already exists" end
    directories[path] = true
    return true
  end,
  open = function(path, mode)
    if directories[path] then return nil, "is a directory" end
    if mode == "w" then
      local buffer = ""
      return {
        write = function(_, value) buffer = buffer .. value; stored[path] = buffer; return true end,
        close = function() return true end
      }
    end
    local content, position = stored[path], 1
    if not content then return nil, "missing" end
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
local serialization = {
  serialize = json.encode,
  unserialize = json.decode
}
local internet = {
  request = function(endpoint, body, headers, method)
    equal(endpoint, "https://example.test/v1/chat/completions")
    equal(method, "POST")
    requestHeaders, requestBody = headers, body
    local response, sent = '{"choices":[{"message":{"content":"mock answer"}}]}', false
    return setmetatable({close = function() end}, {
      __index = {response = function() return 200, "OK", {} end},
      __call = function()
        if sent then return nil end
        sent = true
        return response
      end
    })
  end
}
local aiClient = ai.new(fakeFilesystem, serialization, internet)
assert(aiClient:configure("openai-compatible", "https://example.test/v1/chat/completions", "model-x", "test-secret"))
assert(stored["/home/.openstudio-ai/settings"]:find("test-secret", 1, true),
  "API key should persist in a settings file inside the config directory")
local restoredAI = ai.new(fakeFilesystem, serialization, internet)
assert(restoredAI:hasKey(), "saved API key should load after restart")
assert(restoredAI:configure("openai-compatible", "https://example.test/v1/chat/completions", "model-x", ""))
equal(restoredAI.key, "test-secret", "blank key should keep the saved credential")
assert(restoredAI:configure("openai-compatible", "https://example.test/v1/chat/completions", "model-x", "DELETE"))
assert(not restoredAI:hasKey(), "DELETE should clear the locally saved credential")
local clearedAI = ai.new(fakeFilesystem, serialization, internet)
assert(not clearedAI:hasKey(), "cleared credentials should stay cleared after restart")
local failedInternet = {
  request = function()
    return setmetatable({close = function() end}, {
      __index = {response = function() return 413, "Payload Too Large", {} end},
      __call = function() error("response body unavailable") end
    })
  end
}
local diagnosticAI = ai.new(fakeFilesystem, serialization, failedInternet)
assert(diagnosticAI:configure("openai-compatible", "https://example.test/v1/chat/completions", "model-x", "test-secret"))
local _, responseError = diagnosticAI:ask("agent", "create a demo", "bounded context")
assert(responseError:find("HTTP 413", 1, true), "agent should report provider HTTP errors")
assert(not responseError:find("test-secret", 1, true), "provider diagnostics must not expose API keys")
local context = aiClient:context("/home/main.lua", 'local helper = require("helper")', "runtime error")
assert(context:find("return 3", 1, true))
local answer = aiClient:ask("debug", "diagnose", context)
equal(answer, "mock answer")
equal(requestHeaders.Authorization, "Bearer test-secret")
assert(requestBody:find("runtime error", 1, true))
answer = aiClient:ask("chat", "follow-up", context, {
  {role = "user", content = "Earlier question"},
  {role = "assistant", content = "Earlier answer"}
})
equal(answer, "mock answer")
local chatRequest = json.decode(requestBody)
equal(chatRequest.messages[2].content, "Earlier question")
equal(chatRequest.messages[3].role, "assistant")
equal(chatRequest.messages[4].content:find("follow-up", 1, true) ~= nil, true)

local gpuCalls, renderedText, eventIndex, currentBackground, drawnCells, controlDown = 0, {}, 0, 0, {}, false
local gpu = {
  getResolution = function() return 80, 25 end,
  setForeground = function() gpuCalls = gpuCalls + 1 end,
  setBackground = function(color) gpuCalls = gpuCalls + 1; currentBackground = color end,
  set = function(x, y, value)
    gpuCalls = gpuCalls + 1
    renderedText[#renderedText + 1] = value
    for offset = 1, #value do drawnCells[y .. ":" .. (x + offset - 1)] = currentBackground end
  end,
  fill = function() gpuCalls = gpuCalls + 1 end
}
local ui = require("openstudio.ui")
local promptApp = {
  gpu = gpu,
  keyboard = {keys = {}},
  event = {pull = function() return "key_down", "keyboard", 0, 0x01 end},
  buttons = {},
  documents = {},
  active = 0,
  directory = "/home",
  fileList = function() return {} end,
  currentEditor = function() return nil end
}
equal(ui.prompt(promptApp, "Escape should cancel", ""), nil)
equal(ui.confirmDiff(promptApp, "old", "new"), false)
ui.showText(promptApp, "Modal smoke test", "A result line")
local promptEvents = {
  {"clipboard", "keyboard", "https://paste.example/key", "player"},
  {"key_down", "keyboard", 0, 28, "player"}
}
local promptEventIndex = 0
local pastedPrompt = {
  gpu = gpu,
  keyboard = {keys = {enter = 28, escape = 1, back = 14}},
  event = {pull = function()
    promptEventIndex = promptEventIndex + 1
    return table.unpack(promptEvents[promptEventIndex])
  end},
  buttons = {},
  documents = {},
  active = 0,
  directory = "/home",
  fileList = function() return {} end,
  currentEditor = function() return nil end
}
equal(ui.prompt(pastedPrompt, "Paste API endpoint", ""), "https://paste.example/key",
  "clipboard events should paste into setup prompts")
local textAreaEvents = {
  {"clipboard", "keyboard", "first line\nsecond line", "player", false},
  {"key_down", "keyboard", 0, 28, "player", true}
}
local textAreaEventIndex = 0
local textAreaApp = {
  gpu = gpu,
  keyboard = {
    keys = {enter = 28, escape = 1, back = 14, delete = 211},
    isControlDown = function() return controlDown end
  },
  event = {pull = function()
    textAreaEventIndex = textAreaEventIndex + 1
    controlDown = textAreaEvents[textAreaEventIndex][6] == true
    return table.unpack(textAreaEvents[textAreaEventIndex])
  end},
  buttons = {},
  documents = {},
  active = 0,
  directory = "/home",
  fileList = function() return {} end,
  currentEditor = function() return nil end
}
equal(ui.textArea(textAreaApp, "Chat message", ""), "first line\nsecond line",
  "the multiline chat composer should preserve clipboard line breaks")
local highlightedEditor = editor.new("/home/highlight.lua", "return 1\nprint('next line')")
local renderApp = {
  gpu = gpu,
  documents = {{editor = highlightedEditor}},
  active = 1,
  directory = "/home",
  fileList = function() return {} end,
  currentEditor = function(self) return self.documents[self.active].editor end
}
ui.draw(renderApp)
local renderedCalls = gpuCalls
ui.draw(renderApp)
equal(gpuCalls, renderedCalls, "unchanged frames should not repaint the screen")
local hasGitHubSync = false
for _, button in ipairs(renderApp.buttons) do
  if button.action == "sync" then hasGitHubSync = true end
end
assert(hasGitHubSync, "the main toolbar should expose GitHub sync")
equal(drawnCells["4:27"], ui.colors.text, "the cursor should use its selected-cell background")
equal(drawnCells["5:27"], ui.colors.background, "cursor highlighting must not leak to the next line")
local chatRenderApp = {
  gpu = gpu,
  documents = {},
  active = 0,
  directory = "/home",
  chatOpen = true,
  internetAvailable = false,
  chatMessages = {},
  ai = {hasKey = function() return false end},
  fileList = function() return {} end,
  currentEditor = function() return nil end
}
ui.draw(chatRenderApp)
assert(table.concat(renderedText, "\n"):find("AI CHAT", 1, true))
assert(table.concat(renderedText, "\n"):find("+", 1, true), "chat pane should have visible borders")
package.preload.component = function()
  return {gpu = gpu, isAvailable = function() return false end}
end
package.preload.event = function()
  local events = {
    {"touch", "screen", 57, 1, 0, "player"},
    {"touch", "screen", 1, 5, 0, "player"},
    {"key_down", "keyboard", string.byte("X"), 45, "player", false},
    {"clipboard", "keyboard", "paste\ntext", "player"},
    {"touch", "screen", 70, 1, 0, "player"},
    {"key_down", "keyboard", string.byte("I"), 73, "player", true},
    {"interrupted"}
  }
  return {
    pull = function()
      eventIndex = eventIndex + 1
      controlDown = events[eventIndex][6] == true
      return table.unpack(events[eventIndex])
    end
  }
end
package.preload.keyboard = function()
  return {keys = {i = 73}, isControlDown = function() return controlDown end}
end
package.preload.filesystem = function()
  local source = "print('hello')"
  return {
    canonical = function(path) return path end,
    isDirectory = function(path) return path == "/home" or path == "/" end,
    exists = function(path) return path == "/home" or path == "/" or path == "/home/example.lua" end,
    concat = function(path, name) return path .. "/" .. name end,
    list = function()
      local yielded = false
      return function()
        if yielded then return nil end
        yielded = true
        return "example.lua"
      end
    end,
    open = function()
      local position = 1
      return {
        read = function(_, count)
          local chunk = source:sub(position, position + count - 1)
          position = position + #chunk
          return chunk ~= "" and chunk or nil
        end,
        close = function() return true end
      }
    end
  }
end
package.preload.serialization = function()
  return {unserialize = function() return nil end}
end
local app = require("openstudio.app")
equal(app.run(), true)
assert(gpuCalls > 0, "the native GPU renderer should draw and restore the screen")
assert(table.concat(renderedText, "\n"):find("Xprint", 1, true), "clicking a file and typing should render the active editor")
assert(table.concat(renderedText, "\n"):find("paste", 1, true), "clipboard events should paste into the active editor")
assert(table.concat(renderedText, "\n"):find("AI CHAT", 1, true), "the AI toolbar action should open the chat sidebar")
assert(table.concat(renderedText, "\n"):find("GitHub sync requires an Internet Card", 1, true),
  "the GitHub sync toolbar action should explain offline behavior")

dofile("tests/installer.lua")
dofile("tests/github.lua")

print("OpenStudio AI smoke tests passed.")
