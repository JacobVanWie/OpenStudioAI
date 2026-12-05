package.path = "./?.lua;./?/init.lua;" .. package.path

local json = require("openstudio.json")
local lexer = require("openstudio.lexer")
local editor = require("openstudio.editor")
local runner = require("openstudio.runner")
local files = require("openstudio.files")
local patch = require("openstudio.patch")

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
local fakeFilesystem = {
  exists = function(path) return stored[path] ~= nil end,
  isDirectory = function() return false end,
  path = function(path) return path:match("^(.*)/[^/]*$") .. "/" end,
  concat = function(path, child) return path .. child end,
  makeDirectory = function() return true end,
  open = function(path, mode)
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
assert(not stored["/home/.openstudio-ai"]:find("test-secret", 1, true))
local context = aiClient:context("/home/main.lua", 'local helper = require("helper")', "runtime error")
assert(context:find("return 3", 1, true))
local answer = aiClient:ask("debug", "diagnose", context)
equal(answer, "mock answer")
equal(requestHeaders.Authorization, "Bearer test-secret")
assert(requestBody:find("runtime error", 1, true))

local gpuCalls, renderedText, eventIndex = 0, {}, 0
local gpu = {
  getResolution = function() return 80, 25 end,
  setForeground = function() gpuCalls = gpuCalls + 1 end,
  setBackground = function() gpuCalls = gpuCalls + 1 end,
  set = function(_, _, value) gpuCalls = gpuCalls + 1; renderedText[#renderedText + 1] = value end,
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
package.preload.component = function()
  return {gpu = gpu, isAvailable = function() return false end}
end
package.preload.event = function()
  local events = {
    {"touch", "screen", 1, 5, 0, "player"},
    {"key_down", "keyboard", string.byte("X"), 45, "player"},
    {"interrupted"}
  }
  return {
    pull = function()
      eventIndex = eventIndex + 1
      return table.unpack(events[eventIndex])
    end
  }
end
package.preload.keyboard = function()
  return {keys = {}, isControlDown = function() return false end}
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

dofile("tests/installer.lua")

print("OpenStudio AI smoke tests passed.")
