local editorModule = require("openstudio.editor")
local filesModule = require("openstudio.files")
local runner = require("openstudio.runner")
local aiModule = require("openstudio.ai")
local ui = require("openstudio.ui")

local M = {}

local function basename(path)
  return (path:match("([^/]+)$") or path)
end

local function dirname(path)
  local parent = path:match("^(.*)/[^/]*$")
  return parent and parent ~= "" and parent or "/"
end

function M.run()
  local component = require("component")
  local gpu = component.gpu
  if not gpu then return nil, "OpenStudio AI requires a screen and GPU." end
  local event, keyboard = require("event"), require("keyboard")
  local filesystem, serialization = require("filesystem"), require("serialization")
  local internet = component.isAvailable("internet") and require("internet") or nil
  local width, height = gpu.getResolution()
  if width < 24 or height < 8 then return nil, "Connect a screen with at least 24x8 characters." end
  local sidebarWidth = math.max(12, math.min(24, math.floor(width * 0.27)))

  local app = {
    gpu = gpu,
    event = event,
    keyboard = keyboard,
    filesystem = filesystem,
    documents = {},
    active = 0,
    directory = "/home",
    fileScroll = 1,
    selectedPath = nil,
    message = internet and "Offline-ready; AI needs an API key." or "Offline mode; no Internet card is available.",
    errorLine = nil,
    running = true,
    ai = aiModule.new(filesystem, serialization, internet)
  }

  function app:fileList()
    return filesModule.list(filesystem, self.directory)
  end

  function app:currentDocument()
    return self.documents[self.active]
  end

  function app:currentEditor()
    local document = self:currentDocument()
    return document and document.editor
  end

  function app:setMessage(message, isError)
    self.message = tostring(message or "")
    if isError then self.errorLine = self.currentEditor() and self.currentEditor().y or nil
    else self.errorLine = nil end
  end

  function app:openFile(path, create)
    if path:sub(1, 1) ~= "/" then path = filesystem.concat(self.directory, path) end
    path = filesystem.canonical(path)
    if filesystem.isDirectory(path) then
      self.directory, self.message = path, "Browsing " .. path
      self.selectedPath = nil
      self.fileScroll = 1
      return true
    end
    if not create and not filesystem.exists(path) then return nil, "File does not exist: " .. path end
    if filesystem.isDirectory(path) then return nil, "Select a file, not a folder." end
    for index, document in ipairs(self.documents) do
      if document.editor.path == path then self.active = index; return true end
    end
    if #self.documents >= 6 then return nil, "Close a tab before opening another file (6-tab limit)." end
    local source = ""
    if not create then
      local reason
      source, reason = editorModule.readFile(filesystem, path)
      if not source then return nil, reason end
    end
    local buffer = editorModule.new(path, source)
    buffer.onChange = function()
      self.lastError, self.lastErrorPath = nil, nil
    end
    self.documents[#self.documents + 1] = {editor = buffer}
    self.active = #self.documents
    self.directory = dirname(path)
    self.fileScroll = 1
    self.selectedPath = path
    self.message = "Opened " .. basename(path)
    self.errorLine = nil
    return true
  end

  function app:saveCurrent()
    local document = self:currentDocument()
    if not document then return nil, "No file is open." end
    local ok, reason = editorModule.writeFile(filesystem, document.editor.path, document.editor:text())
    if not ok then return nil, reason end
    document.editor.dirty = false
    self.message = "Saved " .. basename(document.editor.path)
    self.errorLine = nil
    return true
  end

  function app:closeTab(index)
    local document = self.documents[index]
    if not document then return end
    local original = self.active
    if document.editor.dirty then
      self.active = index
      local answer = self:readPrompt("Close " .. basename(document.editor.path) .. ". Save? y/n", "y")
      if answer and answer:lower() == "y" then
        local ok, reason = self:saveCurrent()
        if not ok then self.active = original; self:setMessage(reason, true); return end
      elseif not answer or answer:lower() ~= "n" then
        self.active = original
        return
      end
    end
    table.remove(self.documents, index)
    if #self.documents == 0 then self.active = 0
    elseif original > index then self.active = original - 1
    elseif original == index then self.active = math.min(index, #self.documents)
    else self.active = original end
    self:setMessage("Closed " .. basename(document.editor.path))
  end

  function app:readPrompt(label, default, masked)
    return ui.prompt(self, label, default, masked)
  end

  function app:showText(title, content)
    ui.showText(self, title, content)
  end

  function app:confirmDiff(before, after)
    return ui.confirmDiff(self, before, after)
  end

  function app:saveIfDirty()
    local original = self.active
    for index, document in ipairs(self.documents) do
      if document.editor.dirty then
        self.active = index
        local answer = self:readPrompt("Unsaved " .. basename(document.editor.path) .. ". Save? y/n", "y")
        if answer and answer:lower() == "y" then
          local ok, reason = self:saveCurrent()
          if not ok then self.active = original; self:setMessage(reason, true); return false end
        elseif not answer or answer:lower() ~= "n" then
          self.active = original
          return false
        end
      end
    end
    self.active = original
    return true
  end

  local function selectedEntry()
    if not app.selectedPath then return nil end
    local entries = app:fileList()
    if not entries then return nil end
    for _, entry in ipairs(entries) do
      if entry.path == app.selectedPath then return entry end
    end
  end

  local function fileAction(action)
    if action == "up" then
      app.directory = dirname(app.directory)
      app.selectedPath = nil
      app.fileScroll = 1
      return
    end
    if action == "entry" then
      local entry = app.clickedEntry
      if not entry then return end
      app.selectedPath = entry.path
      if entry.directory then
        app.directory = entry.path
        app.fileScroll = 1
      else
        local ok, reason = app:openFile(entry.path, false)
        if not ok then app:setMessage(reason, true) end
      end
      return
    end
    if action == "newFile" or action == "newDirectory" then
      local name = app:readPrompt(action == "newFile" and "New file name" or "New folder name")
      if not name or name == "" then return end
      local path, reason
      if action == "newFile" then path, reason = filesModule.createFile(filesystem, app.directory, name)
      else path, reason = filesModule.createDirectory(filesystem, app.directory, name) end
      if not path then app:setMessage(reason, true); return end
      app.selectedPath = path
      if action == "newFile" then
        local ok, openError = app:openFile(path, false)
        if not ok then app:setMessage(openError, true) end
      else
        app:setMessage("Created folder " .. basename(path))
      end
      return
    end
    if action == "rename" then
      local entry = selectedEntry()
      if not entry then app:setMessage("Select a file or folder first.", true); return end
      local name = app:readPrompt("Rename to", entry.name)
      if not name or name == "" then return end
      local destination, reason = filesModule.rename(filesystem, entry.path, name)
      if not destination then app:setMessage(reason, true); return end
      local prefix = entry.path .. "/"
      for _, document in ipairs(app.documents) do
        if document.editor.path == entry.path then
          document.editor.path = destination
        elseif entry.directory and document.editor.path:sub(1, #prefix) == prefix then
          document.editor.path = destination .. document.editor.path:sub(#entry.path + 1)
        end
      end
      if app.lastErrorPath == entry.path then app.lastErrorPath = destination
      elseif entry.directory and app.lastErrorPath and app.lastErrorPath:sub(1, #prefix) == prefix then
        app.lastErrorPath = destination .. app.lastErrorPath:sub(#entry.path + 1)
      end
      app.selectedPath = destination
      app:setMessage("Renamed to " .. name)
      return
    end
    if action == "delete" then
      local entry = selectedEntry()
      if not entry then app:setMessage("Select a file or folder first.", true); return end
      local answer = app:readPrompt("Type DELETE to remove " .. entry.name)
      if answer ~= "DELETE" then app:setMessage("Delete cancelled."); return end
      local prefix = entry.path .. "/"
      for _, document in ipairs(app.documents) do
        local path = document.editor.path
        if (path == entry.path or entry.directory and path:sub(1, #prefix) == prefix) and document.editor.dirty then
          app:setMessage("Save or discard the open file before deleting it.", true)
          return
        end
      end
      local ok, reason = filesystem.remove(entry.path)
      if not ok then app:setMessage(reason, true); return end
      if app.lastErrorPath == entry.path or entry.directory and app.lastErrorPath and app.lastErrorPath:sub(1, #prefix) == prefix then
        app.lastError, app.lastErrorPath = nil, nil
      end
      for index = #app.documents, 1, -1 do
        local path = app.documents[index].editor.path
        if path == entry.path or entry.directory and path:sub(1, #prefix) == prefix then
          table.remove(app.documents, index)
          if app.active >= index then app.active = math.max(0, app.active - 1) end
        end
      end
      if #app.documents == 0 then app.active = 0
      else app.active = math.max(1, math.min(app.active, #app.documents)) end
      app.selectedPath = nil
      app:setMessage("Deleted " .. entry.name)
    end
  end

  local function performRun()
    local document = app:currentDocument()
    if not document then app:setMessage("Open a Lua file before running.", true); return end
    if document.editor.dirty then
      local ok, reason = app:saveCurrent()
      if not ok then app:setMessage(reason, true); return end
    end
    app:setMessage("Running " .. basename(document.editor.path) .. "...")
    local result = runner.run(document.editor.path)
    if result.line then
      document.editor.y = math.max(1, math.min(#document.editor.lines, result.line))
      document.editor.x = 1
    end
    if result.ok then
      app.errorLine = nil
      app.lastError, app.lastErrorPath = nil, nil
      app:setMessage("Program finished.")
    else
      app.lastError, app.lastErrorPath = result.error, document.editor.path
      app:setMessage("Runtime error at line " .. tostring(result.line or "?"), true)
    end
    app:showText(result.ok and "PROGRAM OUTPUT" or "RUNTIME ERROR / STACK TRACE",
      (#result.output > 0 and table.concat(result.output, "\n") .. "\n\n" or "") ..
      (result.error or "Program completed without errors."))
  end

  local function performAI()
    local document = app:currentDocument()
    if not document then app:setMessage("Open a file before asking AI.", true); return end
    if not internet then app:setMessage("AI is unavailable offline; editing and execution still work.", true); return end
    local configure = not app.ai:hasKey()
    if not configure then
      local answer = app:readPrompt("Change AI provider, endpoint, model, or key? y/n", "n")
      if not answer then return end
      configure = answer:lower() == "y"
    end
    if configure then
      local provider = app:readPrompt("Provider: openai-compatible or anthropic", app.ai.config.provider)
      if not provider then return end
      local endpointHint = provider == "anthropic" and "https://api.anthropic.com/v1/messages" or "https://your-provider.example/v1/chat/completions"
      local endpointDefault = provider == app.ai.config.provider and app.ai.config.endpoint ~= "" and app.ai.config.endpoint or endpointHint
      local endpoint = app:readPrompt("HTTPS API endpoint", endpointDefault)
      if not endpoint then return end
      local model = app:readPrompt("Model name", app.ai.config.model)
      if not model then return end
      local key = app:readPrompt("API key (held only in memory)", "", true)
      if not key then return end
      local ok, reason = app.ai:configure(provider, endpoint, model, key)
      if not ok then app:setMessage(reason or "Could not save AI settings.", true); return end
    end

    local task = app:readPrompt("AI action: explain / review / generate / debug / patch", "explain")
    if not task then return end
    task = task:lower()
    if task ~= "explain" and task ~= "review" and task ~= "generate" and task ~= "debug" and task ~= "patch" then
      app:setMessage("Choose explain, review, generate, debug, or patch.", true); return
    end
    local prompt = app:readPrompt("What should the assistant do?", task == "debug" and "Diagnose the last runtime error" or "")
    if not prompt then return end
    local diagnostic = task == "debug" and
      (app.lastErrorPath == document.editor.path and app.lastError or "No captured runtime error is available for this file.") or nil
    local context = app.ai:context(document.editor.path, document.editor:text(), diagnostic)
    app:setMessage("Contacting configured AI backend...")
    local answer, reason = app.ai:ask(task, prompt, context)
    if not answer then app:setMessage(reason, true); return end

    if task == "patch" then
      if #answer > editorModule.MAX_FILE_BYTES then app:setMessage("Proposed file exceeds the 32 KiB editor limit.", true); return end
      local approved = app:confirmDiff(document.editor:text(), answer)
      if approved then
        document.editor.lines = (function()
          local result = {}
          for line in (answer:gsub("\r\n", "\n") .. "\n"):gmatch("(.-)\n") do result[#result + 1] = line end
          if #result > 1 and result[#result] == "" and answer:sub(-1) == "\n" then result[#result] = nil end
          return #result > 0 and result or {""}
        end)()
        document.editor.x = 1
        document.editor.y = 1
        document.editor:markDirty()
        app:setMessage("Proposed replacement applied to the editor; save to write it to disk.")
      else
        app:setMessage("Proposed change rejected.")
      end
    else
      app:showText("AI " .. task:upper(), answer)
      app:setMessage("AI response received.")
    end
  end

  local function dispatchTouch(_, _, x, y)
    for _, button in ipairs(app.buttons) do
      if y == 1 and x >= button.x1 and x <= button.x2 then
        if button.action == "open" then
          local path = app:readPrompt("Open file or directory", app.directory .. "/")
          if path then
            local ok, reason = app:openFile(path, false)
            if not ok then app:setMessage(reason, true) end
          end
        elseif button.action == "save" then
          local ok, reason = app:saveCurrent()
          if not ok then app:setMessage(reason, true) end
        elseif button.action == "run" then performRun()
        elseif button.action == "ai" then performAI()
        elseif button.action == "quit" then
          if app:saveIfDirty() then app.running = false end
        end
        return
      end
    end
    for _, tab in ipairs(app.tabButtons) do
      if y == 2 and x >= tab.x1 and x <= tab.x2 then
        if x == tab.closeX then app:closeTab(tab.index)
        else app.active = tab.index end
        return
      end
    end
    if y == 2 and app.tabNavigation and #app.documents > 0 then
      if x == 1 then app.active = math.max(1, app.active - app.tabNavigation.step); return
      elseif x == width then app.active = math.min(#app.documents, app.active + app.tabNavigation.step); return end
    end
    for _, button in ipairs(app.fileButtons) do
      if y == 3 and x >= button.x1 and x <= button.x2 then fileAction(button.action); return end
      if button.y == y and x >= button.x1 and x <= button.x2 then
        app.clickedEntry = button.entry
        fileAction(button.action)
        return
      end
    end
  end

  local function dispatchKey(char, code)
    local keys = keyboard.keys
    local editor = app:currentEditor()
    local control = keyboard.isControlDown()
    if control then
      if code == keys.s then
        local ok, reason = app:saveCurrent()
        if not ok then app:setMessage(reason, true) end
      elseif code == keys.o then
        local path = app:readPrompt("Open file or directory", app.directory .. "/")
        if path then
          local ok, reason = app:openFile(path, false)
          if not ok then app:setMessage(reason, true) end
        end
      elseif code == keys.f and editor then
        local needle = app:readPrompt("Find text")
        if needle and needle ~= "" then
          for offset = 0, #editor.lines - 1 do
            local line = ((editor.y - 1 + offset) % #editor.lines) + 1
            local found = editor.lines[line]:find(needle, 1, true)
            if found then editor.y, editor.x, app.message = line, found, "Found: " .. needle; break end
          end
        end
      elseif code == keys.n then fileAction("newFile")
      elseif code == keys.r then performRun()
      elseif code == keys.w then
        if app.active > 0 then app:closeTab(app.active) end
      elseif code == keys.q then
        if app:saveIfDirty() then app.running = false end
      end
      return
    end
    if not editor then return end
    if code == keys.left then editor:move(-1, 0)
    elseif code == keys.right then editor:move(1, 0)
    elseif code == keys.up then editor:move(0, -1)
    elseif code == keys.down then editor:move(0, 1)
    elseif code == keys.home then editor:home()
    elseif code == keys["end"] then editor:finish()
    elseif code == keys.pageUp then editor:page(-1, 8)
    elseif code == keys.pageDown then editor:page(1, 8)
    elseif code == keys.back then editor:backspace()
    elseif code == keys.delete then editor:delete()
    elseif code == keys.enter then editor:newline()
    elseif code == keys.tab then editor:insert("  ")
    elseif char and char >= 32 and char <= 126 then editor:insert(string.char(char)) end
  end

  local function dispatchScroll(x, direction)
    if x > sidebarWidth then return end
    local entries = app:fileList()
    if not entries then return end
    local visible = math.max(1, height - 5)
    local maximum = math.max(1, #entries - visible + 1)
    app.fileScroll = math.max(1, math.min(maximum, (app.fileScroll or 1) + direction))
  end

  local ok, reason = app:openFile("/home", false)
  if not ok then app.directory = filesystem.exists("/home") and "/home" or "/" end
  while app.running do
    ui.draw(app)
    local name, address, a, b, c = event.pull()
    if name == "interrupted" then app.running = false
    elseif name == "touch" then dispatchTouch(name, address, a, b)
    elseif name == "key_down" then dispatchKey(a, b)
    elseif name == "scroll" then dispatchScroll(a, c) end
  end
  gpu.setBackground(0x000000)
  gpu.setForeground(0xFFFFFF)
  gpu.fill(1, 1, width, height, " ")
  return true
end

return M
