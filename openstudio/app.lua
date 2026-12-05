local editorModule = require("openstudio.editor")
local filesModule = require("openstudio.files")
local runner = require("openstudio.runner")
local aiModule = require("openstudio.ai")
local agentModule = require("openstudio.agent")
local githubModule = require("openstudio.github")
local json = require("openstudio.json")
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
  local ai = aiModule.new(filesystem, serialization, internet)
  local appSource = debug and debug.getinfo and debug.getinfo(1, "S").source or nil
  local agent = agentModule.new(filesystem, appSource)
  local github = githubModule.new(filesystem, serialization, internet)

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
    message = not internet and "Offline mode; no Internet card is available."
      or ai:hasKey() and "AI ready; credentials loaded from local settings."
      or "Offline-ready; configure an AI provider.",
    errorLine = nil,
    running = true,
    internetAvailable = internet ~= nil,
    chatOpen = false,
    chatMessages = {},
    chatScroll = 0,
    ai = ai,
    agent = agent,
    github = github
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
    local editor = self:currentEditor()
    self.errorLine = isError and editor and editor.y or nil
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

  local function configureAI()
    if not internet then
      app:setMessage("AI needs an Internet Card; offline editing and execution remain available.", true)
      return
    end
    local provider = app:readPrompt("Provider: openai-compatible or anthropic", app.ai.config.provider)
    if not provider then return end
    local endpointHint = provider == "anthropic"
      and "https://api.anthropic.com/v1/messages"
      or "https://api.openai.com/v1/chat/completions"
    local endpointDefault = provider == app.ai.config.provider and app.ai.config.endpoint ~= ""
      and app.ai.config.endpoint or endpointHint
    local endpoint = app:readPrompt("HTTPS API endpoint (not the key)", endpointDefault)
    if not endpoint then return end
    local model = app:readPrompt("Exact model ID from your provider", app.ai.config.model)
    if not model then return end
    local key = app:readPrompt("API key (blank keeps it; DELETE removes it)", "", true)
    if key == nil then return end
    local ok, reason = app.ai:configure(provider, endpoint, model, key)
    if not ok then app:setMessage(reason or "Could not save AI settings.", true)
    elseif app.ai:hasKey() then app:setMessage("AI settings saved locally. Keep this computer and its files secure.")
    else app:setMessage("AI settings saved without an API key.") end
  end

  local function replaceOpenDocument(path, content)
    for _, document in ipairs(app.documents) do
      if document.editor.path == path then
        local updated = editorModule.new(path, content)
        updated.onChange = document.editor.onChange
        document.editor = updated
      end
    end
    if app.lastErrorPath == path then app.lastError, app.lastErrorPath = nil, nil end
  end

  local function isSettingsPath(path)
    path = filesystem.canonical(path)
    local settingsDirectory = "/home/.openstudio-ai"
    return path == settingsDirectory or path:sub(1, #settingsDirectory + 1) == settingsDirectory .. "/"
  end

  local function syncGitHub()
    if not internet then
      app:setMessage("GitHub sync requires an Internet Card.", true)
      return
    end
    local repo = app:readPrompt("GitHub repository (owner/name)", github.config.repo)
    if not repo then return end
    local branch = app:readPrompt("Existing Git branch", github.config.branch or "main")
    if not branch then return end
    local token = app:readPrompt("Fine-grained GitHub token (blank keeps; DELETE removes)", "", true)
    if token == nil then return end
    local configured, configureError = github:configure(repo, branch, token)
    if not configured then app:setMessage(configureError, true); return end
    repo, branch = github.config.repo, github.config.branch

    local action = app:readPrompt("GitHub sync action: PULL or PUSH", "PULL")
    if not action then return end
    action = action:upper()
    if action ~= "PULL" and action ~= "PUSH" then
      app:setMessage("Choose PULL or PUSH.", true)
      return
    end
    if action == "PUSH" and not github:hasToken() then
      app:setMessage("PUSH requires a GitHub token with Contents write permission.", true)
      return
    end

    local repositoryName = repo:match("/([^/]+)$")
    local defaultRoot = app.directory ~= "/home" and app.directory or "/home/" .. repositoryName
    local rootInput = app:readPrompt("Local project directory under /home", defaultRoot)
    if not rootInput then return end
    if rootInput:sub(1, 1) ~= "/" then rootInput = filesystem.concat("/home", rootInput) end
    local root, rootError = github:validateRoot(rootInput, action == "PUSH")
    if not root then app:setMessage(rootError, true); return end

    if action == "PULL" then
      local remoteFiles, listError = github:listRemoteFiles()
      if not remoteFiles then app:setMessage(listError, true); return end
      if #remoteFiles == 0 then app:setMessage("No supported text files found in the repository."); return end
      if not filesystem.isDirectory(root) then
        if not ui.confirmAction(app, "CREATE LOCAL PROJECT FOLDER", "Create " .. root .. " under /home?") then
          app:setMessage("GitHub pull cancelled.")
          return
        end
        local made, makeError = filesystem.makeDirectory(root)
        if not made and not filesystem.isDirectory(root) then
          app:setMessage("Could not create " .. root .. ": " .. tostring(makeError), true)
          return
        end
      end
      local applied, unchanged, skipped = 0, 0, 0
      for index, file in ipairs(remoteFiles) do
        app:setMessage("Downloading GitHub file " .. index .. "/" .. #remoteFiles .. ": " .. file.path)
        ui.draw(app)
        local content, downloadError = github:downloadFile(file.path)
        if not content then app:setMessage(downloadError, true); return end
        local target = filesystem.canonical(filesystem.concat(root, file.path))
        if target ~= root and target:sub(1, #root + 1) ~= root .. "/" then
          app:setMessage("Rejected unsafe GitHub path: " .. file.path, true)
          return
        end
        if filesystem.isDirectory(target) then
          skipped = skipped + 1
        else
          local current = ""
          if filesystem.exists(target) then
            local readError
            current, readError = editorModule.readFile(filesystem, target)
            if not current then app:setMessage("Could not read " .. target .. ": " .. tostring(readError), true); return end
          end
          if current == content then
            unchanged = unchanged + 1
          else
            local dirty = false
            for _, document in ipairs(app.documents) do
              if document.editor.path == target and document.editor.dirty then dirty = true; break end
            end
            if dirty then
              skipped = skipped + 1
            elseif ui.confirmDiff(app, current, content, "PULL FROM GITHUB: " .. file.path) then
              local parent = filesystem.path(target)
              local made, makeError = filesystem.makeDirectory(parent)
              if not made and not filesystem.isDirectory(parent) then
                app:setMessage("Could not create " .. parent .. ": " .. tostring(makeError), true)
                return
              end
              local wrote, writeError = editorModule.writeFile(filesystem, target, content)
              if not wrote then app:setMessage("Could not write " .. target .. ": " .. tostring(writeError), true); return end
              replaceOpenDocument(target, content)
              applied = applied + 1
            else
              skipped = skipped + 1
            end
          end
        end
      end
      app:setMessage("GitHub pull finished: " .. applied .. " applied, " .. unchanged ..
        " unchanged, " .. skipped .. " skipped.")
      return
    end

    local localFiles, scanError = github:localFiles(root)
    if not localFiles then app:setMessage(scanError, true); return end
    if #localFiles == 0 then app:setMessage("No supported text files found in " .. root .. "."); return end
    for _, file in ipairs(localFiles) do
      for _, document in ipairs(app.documents) do
        if document.editor.path == file.localPath and document.editor.dirty then
          app:setMessage("Save the open file before pushing it to GitHub: " .. file.path, true)
          return
        end
      end
    end
    local uploaded, unchanged, skipped = 0, 0, 0
    for index, file in ipairs(localFiles) do
      app:setMessage("Checking GitHub file " .. index .. "/" .. #localFiles .. ": " .. file.path)
      ui.draw(app)
      local remote, remoteError = github:remoteFile(file.path)
      if remoteError then app:setMessage(remoteError, true); return end
      if remote and remote.content == file.content then
        unchanged = unchanged + 1
      else
        local before = remote and remote.content or ""
        if ui.confirmDiff(app, before, file.content, "PUSH TO GITHUB: " .. file.path) then
          local saved, uploadError = github:uploadFile(file.path, file.content, remote and remote.sha)
          if not saved then app:setMessage(uploadError, true); return end
          uploaded = uploaded + 1
        else
          skipped = skipped + 1
        end
      end
    end
    app:setMessage("GitHub push finished: " .. uploaded .. " uploaded, " .. unchanged ..
      " unchanged, " .. skipped .. " skipped.")
  end

  local function saveChatMessage(role, content)
    content = tostring(content or "")
    if #content > 6000 then content = content:sub(1, 5970) .. "\n[message shortened to fit local memory]" end
    app.chatMessages[#app.chatMessages + 1] = {role = role, content = content}
    local total = 0
    for _, message in ipairs(app.chatMessages) do total = total + #message.content end
    while #app.chatMessages > 8 or total > 12000 do
      local removed = table.remove(app.chatMessages, 1)
      total = total - #removed.content
    end
    app.chatScroll = 0
  end

  local function sendChat()
    if not internet then
      app:setMessage("AI is unavailable offline; editing and execution still work.", true)
      return
    end
    if not app.ai:hasKey() then
      app:setMessage("Choose SETUP in the chat pane before sending a message.", true)
      return
    end
    local document = app:currentDocument()
    local prompt = ui.textArea(app, "MESSAGE OPENSTUDIO AI", "")
    if not prompt or not prompt:match("%S") then return end
    local editor = document and document.editor
    local diagnostic = editor and app.lastErrorPath == editor.path and app.lastError or nil
    local path = editor and editor.path or app.directory
    local source = editor and editor:text() or ""
    local context = isSettingsPath(path)
      and "The active file is protected local settings and was not included."
      or app.ai:context(path, source, diagnostic)
    app:setMessage("AI is thinking...")
    ui.draw(app)
    local answer, reason = app.ai:ask("chat", prompt, context, app.chatMessages)
    if not answer then app:setMessage(reason, true); return end
    saveChatMessage("user", prompt)
    saveChatMessage("assistant", answer)
    app:setMessage("AI replied.")
  end

  local function performAgent()
    if not internet then
      app:setMessage("The coding agent needs an Internet Card.", true)
      return
    end
    if not app.ai:hasKey() then
      app:setMessage("Choose SETUP in the chat pane before starting the agent.", true)
      return
    end
    local request = ui.textArea(app, "OPENOS CODING AGENT - DESCRIBE THE TASK", "")
    if not request or not request:match("%S") then return end

    local document = app:currentDocument()
    local contextPath = document and document.editor.path or app.directory
    local source = document and document.editor:text() or ""
    local diagnostic = document and app.lastErrorPath == document.editor.path and app.lastError or nil
    local safeContextPath = agent:resolve(contextPath)
    local context
    if safeContextPath then
      context = app.ai:context(safeContextPath, source, diagnostic)
    else
      context = "The active file is outside the agent's allowed /home scope and was not shared."
    end
    local listing = agent:performReadAction({action = "list", path = "/home"})
    context = context:sub(1, 12000) ..
      "\n--- allowed computer scope: /home (protected files omitted) ---\n" ..
      (listing and listing.text or "Unable to list /home"):sub(1, 4000)
    local history = {}
    local agentTaskAdded = false
    local nextPrompt = request
    saveChatMessage("user", "Agent task: " .. request)
    local maxSteps = 8

    local function toolResult(text)
      text = tostring(text or "")
      if #text > 10000 then text = text:sub(1, 10000) .. "\n[tool result truncated]" end
      history[#history + 1] = {role = "user", content = "Tool result:\n" .. text}
    end

    for step = 1, maxSteps do
      app:setMessage("Agent step " .. step .. "/" .. maxSteps .. ": asking model...")
      ui.draw(app)
      local answer, requestError = app.ai:ask("agent", nextPrompt, context, history)
      if not answer then
        saveChatMessage("assistant", "Agent stopped: " .. tostring(requestError))
        app:setMessage(requestError, true)
        return
      end
      if not agentTaskAdded then
        history[#history + 1] = {role = "user", content = "Agent task: " .. request}
        agentTaskAdded = true
      end
      history[#history + 1] = {role = "assistant", content = answer}
      local action, parseError = agentModule.parseAction(answer, json)
      if not action then
        toolResult("Rejected model response: " .. tostring(parseError) ..
          ". Return exactly one JSON object with a supported action.")
        nextPrompt = "Your last response was not a supported JSON action. Correct it and return exactly one JSON object."
      else
        local prepared, prepareError = agent:prepare(action, app.directory)
        if not prepared then
          toolResult("Action rejected: " .. tostring(prepareError))
          nextPrompt = "The action was rejected. Choose a valid action within the allowed /home scope."
        elseif prepared.kind == "done" then
          saveChatMessage("assistant", prepared.message)
          app:setMessage("Agent task complete.")
          return
        elseif prepared.kind == "result" then
          toolResult(prepared.text)
          nextPrompt = "Continue the task using the tool result. Return exactly one next JSON action."
        elseif prepared.kind == "mkdir" then
          local approved = ui.confirmAction(app, "APPROVE DIRECTORY CREATION",
            "Create " .. prepared.path .. "? Only directories under /home are allowed.")
          if approved then
            local created, createError = filesystem.makeDirectory(prepared.path)
            toolResult(created and ("Created directory " .. prepared.path) or
              ("Could not create directory: " .. tostring(createError)))
          else
            toolResult("User rejected directory creation: " .. prepared.path)
          end
          nextPrompt = "Continue the task using the tool result. Return exactly one next JSON action."
        elseif prepared.kind == "write" then
          local dirtyOpenFile = false
          for _, openDocument in ipairs(app.documents) do
            if openDocument.editor.path == prepared.path and openDocument.editor.dirty then
              dirtyOpenFile = true
              break
            end
          end
          if dirtyOpenFile then
            toolResult("Write rejected because the target has unsaved editor changes. Save or discard them first.")
          elseif ui.confirmDiff(app, prepared.before, prepared.content) then
            local wrote, writeError = editorModule.writeFile(filesystem, prepared.path, prepared.content)
            if wrote then
              for _, openDocument in ipairs(app.documents) do
                if openDocument.editor.path == prepared.path then
                  local updated = editorModule.new(prepared.path, prepared.content)
                  updated.onChange = openDocument.editor.onChange
                  openDocument.editor = updated
                end
              end
              toolResult("User approved and saved " .. prepared.path)
            else
              toolResult("Write failed: " .. tostring(writeError))
            end
          else
            toolResult("User rejected the proposed file change: " .. prepared.path)
          end
          nextPrompt = "Continue the task using the tool result. Return exactly one next JSON action."
        elseif prepared.kind == "run" then
          local dirtyOpenFile = false
          for _, openDocument in ipairs(app.documents) do
            if openDocument.editor.path == prepared.path and openDocument.editor.dirty then
              dirtyOpenFile = true
              break
            end
          end
          if dirtyOpenFile then
            toolResult("Run rejected because the file has unsaved editor changes. Save it first.")
          elseif ui.confirmAction(app, "APPROVE RUNNING LUA PROGRAM",
            "Run " .. prepared.path .. " with normal OpenOS permissions? It can access files, components, and the network.")
          then
            local result = runner.run(prepared.path)
            if result.ok then
              app.lastError, app.lastErrorPath = nil, nil
              toolResult("Program succeeded.\nOutput:\n" .. table.concat(result.output, "\n"))
            else
              app.lastError, app.lastErrorPath = result.error, prepared.path
              toolResult("Program failed at line " .. tostring(result.line or "?") .. ":\n" ..
                tostring(result.error) .. "\nOutput:\n" .. table.concat(result.output, "\n"))
            end
            app:showText(result.ok and "AGENT PROGRAM OUTPUT" or "AGENT PROGRAM ERROR",
              table.concat(result.output, "\n") .. (result.error and "\n\n" .. result.error or ""))
          else
            toolResult("User rejected running " .. prepared.path)
          end
          nextPrompt = "Continue the task using the tool result. Diagnose errors and propose fixes as needed. Return exactly one next JSON action."
        end
      end
    end
    saveChatMessage("assistant", "Agent paused after " .. maxSteps ..
      " actions to keep the run bounded. Ask it to continue when ready.")
    app:setMessage("Agent paused at the 8-action limit.")
  end

  local function performPatch()
    local document = app:currentDocument()
    if not document then app:setMessage("Open a file before proposing a patch.", true); return end
    if isSettingsPath(document.editor.path) then
      app:setMessage("Protected OpenStudio settings cannot be sent for an AI patch.", true)
      return
    end
    if not internet then app:setMessage("AI is unavailable offline.", true); return end
    if not app.ai:hasKey() then
      app:setMessage("Choose SETUP in the chat pane before requesting a patch.", true)
      return
    end
    local prompt = ui.textArea(app, "DESCRIBE THE CODE CHANGE", "")
    if not prompt or not prompt:match("%S") then return end
    local context = app.ai:context(document.editor.path, document.editor:text())
    app:setMessage("Preparing an approved patch...")
    ui.draw(app)
    local answer, reason = app.ai:ask("patch", prompt, context)
    if not answer then app:setMessage(reason, true); return end
    if #answer > editorModule.MAX_FILE_BYTES then
      app:setMessage("Proposed file exceeds the 32 KiB editor limit.", true)
      return
    end
    local approved = app:confirmDiff(document.editor:text(), answer)
    if approved then
      document.editor.lines = (function()
        local result = {}
        for line in (answer:gsub("\r\n", "\n") .. "\n"):gmatch("(.-)\n") do result[#result + 1] = line end
        if #result > 1 and result[#result] == "" and answer:sub(-1) == "\n" then result[#result] = nil end
        return #result > 0 and result or {""}
      end)()
      document.editor.x, document.editor.y = 1, 1
      document.editor:markDirty()
      app:setMessage("Approved patch is in the editor; save to write it to disk.")
    else
      app:setMessage("Proposed change rejected.")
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
        elseif button.action == "sync" then syncGitHub()
        elseif button.action == "ai" then
          app.chatOpen = not app.chatOpen
          app:setMessage(app.chatOpen and "AI chat opened." or "AI chat closed.")
        elseif button.action == "quit" then
          if app:saveIfDirty() then app.running = false end
        end
        return
      end
    end
    for _, button in ipairs(app.chatButtons) do
      if y == button.y and x >= button.x1 and x <= button.x2 then
        if button.action == "ask" then sendChat()
        elseif button.action == "agent" then performAgent()
        elseif button.action == "patch" then performPatch()
        elseif button.action == "setup" or button.action == "cfg" then configureAI()
        elseif button.action == "close" then
          app.chatOpen = false
          app:setMessage("AI chat closed.")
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

  local function dispatchPaste(value)
    if type(value) ~= "string" or value == "" then return end
    local editor = app:currentEditor()
    if not editor then
      app:setMessage("Open a file before pasting code.", true)
      return
    end
    value = value:gsub("\r\n", "\n"):gsub("\r", "\n")
    value = value:gsub("[%z\1-\8\11\12\14-\31\127]", "")
    local available = editorModule.MAX_FILE_BYTES - #editor:text()
    if available <= 0 then
      app:setMessage("Paste skipped: file is at the 32 KiB limit.", true)
      return
    end
    local truncated = #value > available
    if truncated then value = value:sub(1, available) end
    editor:insert(value)
    app:setMessage(truncated and "Paste truncated at the 32 KiB file limit." or "Pasted clipboard text.", truncated)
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
      elseif code == keys.i then
        app.chatOpen = not app.chatOpen
        app:setMessage(app.chatOpen and "AI chat opened." or "AI chat closed.")
      elseif code == keys.q then
        if app:saveIfDirty() then app.running = false end
      elseif code == keys.g then
        syncGitHub()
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
    if app.chatOpen then
      local width = gpu.getResolution()
      local chatWidth = width >= 64 and math.max(21, math.min(30, math.floor(width * 0.31))) or width
      if width < 64 or x >= width - chatWidth + 1 then
        local visible = math.max(1, height - (width < 64 and 7 or 8))
        local maximum = math.max(0, #(app.chatLines or {}) - visible)
        app.chatScroll = math.max(0, math.min(maximum, (app.chatScroll or 0) + direction))
        return
      end
    end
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
    elseif name == "clipboard" then dispatchPaste(a)
    elseif name == "scroll" then dispatchScroll(a, c) end
  end
  gpu.setBackground(0x000000)
  gpu.setForeground(0xFFFFFF)
  gpu.fill(1, 1, width, height, " ")
  return true
end

return M
