local patch = require("openstudio.patch")
local editorModule = require("openstudio.editor")

local M = {}
local colors = {
  background = 0x08131F,
  panel = 0x15344A,
  sidebar = 0x102A3D,
  chat = 0x0D2636,
  separator = 0x397A9D,
  text = 0xE5F0F7,
  muted = 0x9BB1BF,
  accent = 0x55C2F2,
  keyword = 0xC678DD,
  string = 0x98C379,
  comment = 0x6A9955,
  number = 0xD19A66,
  error = 0xE06C75,
  success = 0x56B6C2,
  cursor = 0x263645
}

local lastForeground, lastBackground
local frameRows

local function fg(gpu, color)
  if lastForeground ~= color then
    gpu.setForeground(color)
    lastForeground = color
  end
end

local function bg(gpu, color)
  if lastBackground ~= color then
    gpu.setBackground(color)
    lastBackground = color
  end
end

local function addCommand(y, command)
  local row = frameRows[y]
  if not row then
    row = {}
    frameRows[y] = row
  end
  row[#row + 1] = command
end

local function fill(gpu, x, y, width, height, color)
  if width < 1 or height < 1 then return end
  if frameRows then
    for row = math.max(1, y), y + height - 1 do
      addCommand(row, {kind = "fill", x = x, width = width, color = color})
    end
    return
  end
  bg(gpu, color)
  gpu.fill(x, y, width, height, " ")
end

local function drawText(gpu, x, y, value, color, back)
  local previousBackground = lastBackground
  if back then bg(gpu, back) end
  fg(gpu, color or colors.text)
  gpu.set(x, y, value)
  if back and previousBackground and previousBackground ~= back then bg(gpu, previousBackground) end
end

local function text(gpu, x, y, value, color, width, back)
  if y < 1 or x < 1 or width < 1 then return end
  value = tostring(value or "")
  if #value > width then value = value:sub(1, width) end
  if frameRows then
    addCommand(y, {kind = "text", x = x, value = value, color = color or colors.text, back = back})
  else
    drawText(gpu, x, y, value, color, back)
  end
end

local function border(gpu, x, y, width, height, color, back)
  if width < 2 or height < 2 then return end
  local horizontal = string.rep("-", width - 2)
  text(gpu, x, y, "+" .. horizontal .. "+", color, width, back)
  text(gpu, x, y + height - 1, "+" .. horizontal .. "+", color, width, back)
  for row = y + 1, y + height - 2 do
    text(gpu, x, row, "|", color, 1, back)
    text(gpu, x + width - 1, row, "|", color, 1, back)
  end
end

local function dimensions(app)
  local width, height = app.gpu.getResolution()
  local side = math.max(12, math.min(24, math.floor(width * 0.27)))
  local chatWidth = app.chatOpen and width >= 64 and math.max(21, math.min(30, math.floor(width * 0.31))) or 0
  return width, height, side, chatWidth
end

local function appendWrapped(lines, value, width, color)
  value = tostring(value or "")
  for raw in (value .. "\n"):gmatch("(.-)\n") do
    if raw == "" then
      lines[#lines + 1] = {text = "", color = color}
    else
      while #raw > width do
        local split = raw:sub(1, width):match("^.*()%s") or width
        if split < math.floor(width * 0.55) then split = width end
        lines[#lines + 1] = {text = raw:sub(1, split), color = color}
        raw = raw:sub(split + 1):gsub("^%s+", "")
      end
      lines[#lines + 1] = {text = raw, color = color}
    end
  end
end

local function buildChatLines(app, width)
  local lines = {}
  if app.ai and app.ai:hasKey() then
    local messages = app.chatMessages or {}
    if #messages == 0 then
      appendWrapped(lines, "Ask about the open file, request an explanation or review, or get help debugging. Use PATCH for a proposed file replacement that you can approve before applying.", width, colors.muted)
    else
      for _, message in ipairs(messages) do
        local isUser = message.role == "user"
        lines[#lines + 1] = {text = isUser and "You:" or "AI:", color = isUser and colors.accent or colors.success}
        appendWrapped(lines, message.content, width, colors.text)
      end
    end
  else
    local guide = {
      "Connect a model to start chatting:",
      "1. Get an API key from your provider.",
      "2. Choose OpenAI-compatible or Anthropic.",
      "3. Enter its HTTPS API endpoint.",
      "OpenAI: api.openai.com/v1/chat/completions",
      "Anthropic: api.anthropic.com/v1/messages",
      "4. Enter the exact model ID from your provider.",
      "5. Enter your API key at SETUP.",
      "The key is saved locally in plain text. Keep this computer secure. Prompts and code go to your provider; API use may cost money."
    }
    if not app.internetAvailable then
      table.insert(guide, 1, "AI is offline: connect an Internet Card. Editing and running local files still work.")
    end
    for _, line in ipairs(guide) do appendWrapped(lines, line, width, colors.muted) end
  end
  return lines
end

local function flushFrame(app, width, height)
  local gpu, cache = app.gpu, app.renderCache
  if not cache or cache.width ~= width or cache.height ~= height then
    cache = {width = width, height = height, rows = {}}
    app.renderCache = cache
  end
  lastForeground, lastBackground = nil, nil
  for y = 1, height do
    local commands = frameRows[y] or {}
    local parts = {}
    for _, command in ipairs(commands) do
      local encoded = command.kind .. ":" .. command.x .. ":" ..
        (command.width or "") .. ":" .. (command.color or "") .. ":" ..
        (command.back or "") .. ":" .. (command.value or "")
      parts[#parts + 1] = #encoded .. ":" .. encoded
    end
    local signature = table.concat(parts)
    if cache.rows[y] ~= signature then
      bg(gpu, colors.background)
      gpu.fill(1, y, width, 1, " ")
      for _, command in ipairs(commands) do
        if command.kind == "fill" then
          bg(gpu, command.color)
          gpu.fill(command.x, y, command.width, 1, " ")
        else
          drawText(gpu, command.x, y, command.value, command.color, command.back)
        end
      end
      cache.rows[y] = signature
    end
  end
  for y in pairs(cache.rows) do
    if y > height then cache.rows[y] = nil end
  end
end

function M.draw(app)
  local gpu, width, height, side, chatWidth = app.gpu, dimensions(app)
  local chatOverlay = app.chatOpen and chatWidth == 0
  local editor = app:currentEditor()
  app.chatLines = app.chatOpen and buildChatLines(app, math.max(8, (chatOverlay and width or chatWidth) - 2)) or nil
  frameRows = {}
  app.buttons, app.tabButtons, app.fileButtons, app.tabNavigation, app.chatButtons = {}, {}, {}, nil, {}

  fill(gpu, 1, 1, width, 1, colors.panel)
  local compact = width < 50
  local brand = compact and "OSAI" or "OPENSTUDIO AI"
  text(gpu, 2, 1, brand, colors.accent, math.min(#brand, width - 1))
  local aiLabel = app.chatOpen and (compact and "C" or "CHAT") or "AI"
  local labels = compact
    and {{"O", "open"}, {"S", "save"}, {"R", "run"}, {aiLabel, "ai"}, {"X", "quit"}}
    or {{"OPEN", "open"}, {"SAVE", "save"}, {"RUN", "run"}, {aiLabel, "ai"}, {"SYNC", "sync"}, {"QUIT", "quit"}}
  local requiredWidth = 0
  for _, item in ipairs(labels) do requiredWidth = requiredWidth + #("[" .. item[1] .. "]") + 1 end
  local x = compact and 7 or math.max(17, width - requiredWidth + 1)
  for _, item in ipairs(labels) do
    local label = "[" .. item[1] .. "]"
    local labelWidth = math.min(#label, math.max(3, width - x + 1))
    text(gpu, x, 1, label, colors.text, labelWidth)
    app.buttons[#app.buttons + 1] = {x1 = x, x2 = x + labelWidth - 1, action = item[2]}
    x = x + labelWidth + 1
    if x > width then break end
  end

  fill(gpu, 1, 2, width, 1, 0x15212B)
  text(gpu, 1, 2, "<", colors.accent, 1, 0x15212B)
  text(gpu, width, 2, ">", colors.accent, 1, 0x15212B)
  local visibleTabs = math.max(1, math.floor((width - 7) / 7))
  local tabCount = math.min(#app.documents, visibleTabs)
  local firstTab = app.active > tabCount and app.active - tabCount + 1 or 1
  local tabWidth = tabCount > 0 and math.floor((width - 4 - (tabCount - 1)) / tabCount) or 0
  app.tabNavigation = {step = visibleTabs}
  x = 3
  for index = firstTab, math.min(#app.documents, firstTab + tabCount - 1) do
    local document = app.documents[index]
    local label = document.editor.path:match("([^/]+)$") or document.editor.path
    if document.editor.dirty then label = "*" .. label end
    local slot = math.min(math.max(5, #label + 3), tabWidth)
    if slot <= 0 then break end
    text(gpu, x, 2, label, index == app.active and colors.accent or colors.muted, slot - 2, index == app.active and colors.panel or nil)
    text(gpu, x + slot - 1, 2, "x", colors.muted, 1, index == app.active and colors.panel or nil)
    app.tabButtons[#app.tabButtons + 1] = {x1 = x, x2 = x + slot - 1, closeX = x + slot - 1, index = index}
    x = x + slot + 1
  end

  if not chatOverlay then
    fill(gpu, 1, 3, side, 1, colors.panel)
    text(gpu, 1, 3, ".. +F +D R X", colors.accent, side)
    app.fileButtons = {
      {x1 = 1, x2 = 2, action = "up"},
      {x1 = 4, x2 = 5, action = "newFile"},
      {x1 = 7, x2 = 8, action = "newDirectory"},
      {x1 = 10, x2 = 10, action = "rename"},
      {x1 = 12, x2 = 12, action = "delete"}
    }
    fill(gpu, side + 1, 3, width - side - chatWidth, 1, colors.panel)
    text(gpu, side + 2, 3, editor and editor.path or "No file open", colors.muted, width - side - chatWidth - 2)

    fill(gpu, 1, 4, side, height - 5, colors.sidebar)
    text(gpu, 1, 4, app.directory, colors.muted, side, colors.sidebar)
    fill(gpu, side + 1, 4, width - side - chatWidth - 1, height - 5, colors.background)
    local entries, reason = app:fileList()
    if not entries then
      text(gpu, 1, 5, reason or "Cannot list directory", colors.error, side)
    else
      local visible = math.max(0, height - 5)
      local first = math.max(1, math.min(app.fileScroll or 1, math.max(1, #entries - visible + 1)))
      for offset = 0, math.min(visible - 1, #entries - first) do
        local entry = entries[first + offset]
        local row = offset + 5
        local selected = app.selectedPath == entry.path
        text(gpu, 1, row, (entry.directory and "[+] " or "    ") .. entry.name,
          entry.directory and colors.accent or colors.text, side, selected and 0x304050 or colors.sidebar)
        app.fileButtons[#app.fileButtons + 1] = {x1 = 1, x2 = side, y = row, action = "entry", entry = entry}
      end
    end
  end

  local contentX, contentWidth, top, bottom = side + 6, math.max(1, width - side - chatWidth - 7), 4, height - 1
  local numberWidth = math.max(2, #tostring(editor and #editor.lines or 1))
  if chatOverlay then
    contentX, contentWidth = 2, width - 2
  end
  if chatOverlay then
    border(gpu, 1, 3, width, height - 5, colors.separator, colors.background)
    text(gpu, 3, 4, "AI CHAT", colors.accent, width - 4, colors.background)
    local chatContent = app.chatLines or {}
    local visibleLines = math.max(1, height - 10)
    app.chatScroll = math.max(0, math.min(app.chatScroll or 0, math.max(0, #chatContent - visibleLines)))
    local firstLine = math.max(1, #chatContent - visibleLines - app.chatScroll + 1)
    for index = firstLine, #chatContent do
      text(gpu, 3, index - firstLine + 5, chatContent[index].text, chatContent[index].color, width - 4)
    end
    text(gpu, 3, height - 5, "Click ASK to type; scroll for history.", colors.muted, width - 4)
    local buttonLabels = app.ai and app.ai:hasKey()
      and {{{"ASK", "ask"}, {"AGT", "agent"}}, {{"PATCH", "patch"}, {"CFG", "cfg"}}}
      or {{{"SETUP", "setup"}, {"ASK", "ask"}}, {{"AGT", "agent"}, {"X", "close"}}}
    for rowIndex, rowButtons in ipairs(buttonLabels) do
      local buttonX = 2
      for _, item in ipairs(rowButtons) do
        local label = "[" .. item[1] .. "]"
        local buttonY = height - 3 + rowIndex
        text(gpu, buttonX, buttonY, label, colors.accent, #label)
        app.chatButtons[#app.chatButtons + 1] = {x1 = buttonX, x2 = buttonX + #label - 1, y = buttonY, action = item[2]}
        buttonX = buttonX + #label + 1
      end
    end
  elseif editor then
    local bodyHeight = math.max(1, bottom - top + 1)
    if editor.y < editor.scroll then editor.scroll = editor.y end
    if editor.y >= editor.scroll + bodyHeight then editor.scroll = editor.y - bodyHeight + 1 end
    local tokenLines = editor:tokensForRange(editor.scroll, editor.scroll + bodyHeight - 1, contentWidth)
    for offset = 0, bodyHeight - 1 do
      local lineNumber = editor.scroll + offset
      local row = top + offset
      if lineNumber <= #editor.lines then
        text(gpu, side + 1, row, string.format("%" .. numberWidth .. "d", lineNumber), colors.muted, numberWidth)
        text(gpu, side + 1 + numberWidth, row, " ", colors.muted, 1)
        local column = 1
        for _, token in ipairs(tokenLines[lineNumber] or {}) do
          local tokenColor = colors.text
          if token.kind == "keyword" then tokenColor = colors.keyword
          elseif token.kind == "string" then tokenColor = colors.string
          elseif token.kind == "comment" then tokenColor = colors.comment
          elseif token.kind == "number" then tokenColor = colors.number end
          local tokenText = editor.lines[lineNumber]:sub(token.first, token.last)
          local shown = tokenText:sub(column - token.first + 1, column - token.first + contentWidth)
          if #shown > 0 then text(gpu, contentX + column - 1, row, shown, tokenColor, contentWidth - column + 1) end
          column = token.last + 1
          if column > contentWidth then break end
        end
        if lineNumber == editor.y then
          local cursorX = contentX + editor.x - 1
          if cursorX <= width then
            local character = editor.lines[lineNumber]:sub(editor.x, editor.x)
            text(gpu, cursorX, row, character == "" and " " or character, colors.background, 1, colors.text)
          end
        end
      end
    end
  else
    text(gpu, contentX, top + 1, "Open or create a Lua file to begin.", colors.muted, contentWidth)
  end

  if app.chatOpen and not chatOverlay then
    local chatX = width - chatWidth + 1
    fill(gpu, chatX, 3, chatWidth, height - 3, colors.chat)
    border(gpu, chatX, 3, chatWidth, height - 6, colors.separator, colors.chat)
    text(gpu, chatX + 2, 4, "AI CHAT", colors.accent, chatWidth - 4, colors.chat)
    local chatContent = app.chatLines or {}
    local visibleLines = math.max(1, height - 10)
    app.chatScroll = math.max(0, math.min(app.chatScroll or 0, math.max(0, #chatContent - visibleLines)))
    local firstLine = math.max(1, #chatContent - visibleLines - app.chatScroll + 1)
    for index = firstLine, #chatContent do
      text(gpu, chatX + 2, index - firstLine + 5, chatContent[index].text,
        chatContent[index].color, chatWidth - 4, colors.chat)
    end
    text(gpu, chatX + 2, height - 5, "ASK to type; scroll for history.", colors.muted, chatWidth - 4, colors.chat)
    local buttonLabels = app.ai and app.ai:hasKey()
      and {{{"ASK", "ask"}, {"AGT", "agent"}}, {{"PATCH", "patch"}, {"CFG", "cfg"}}}
      or {{{"SETUP", "setup"}, {"ASK", "ask"}}, {{"AGT", "agent"}, {"X", "close"}}}
    for rowIndex, rowButtons in ipairs(buttonLabels) do
      local buttonX = chatX + 2
      for _, item in ipairs(rowButtons) do
        local label = "[" .. item[1] .. "]"
        local buttonY = height - 3 + rowIndex
        text(gpu, buttonX, buttonY, label, colors.accent, #label, colors.chat)
        app.chatButtons[#app.chatButtons + 1] = {x1 = buttonX, x2 = buttonX + #label - 1, y = buttonY, action = item[2]}
        buttonX = buttonX + #label + 1
      end
    end
  end

  for row = 4, height - 1 do
    text(gpu, side + 4, row, "|", colors.separator, 1, colors.background)
    text(gpu, width - chatWidth - 1, row, "|", colors.separator, 1, colors.background)
  end
  if chatWidth > 0 then
    for row = 3, height - 1 do text(gpu, width - chatWidth + 1, row, "|", colors.separator, 1, colors.chat) end
  end

  fill(gpu, 1, height, width, 1, colors.panel)
  local position = editor and ("Ln " .. editor.y .. ", Col " .. editor.x) or "No file"
  local messageColor = app.errorLine and colors.error or colors.muted
  text(gpu, 2, height, position .. "  " .. (app.message or "Ready"), messageColor, width - 2)
  flushFrame(app, width, height)
  frameRows = nil
end

local function restoreAfterOverlay(app)
  app.renderCache = nil
end

local function drawBox(app, title, lines, offset, tint)
  local gpu = app.gpu
  local width, height = gpu.getResolution()
  local boxWidth, boxHeight = math.max(12, width - 6), math.max(6, height - 4)
  local left, top = math.max(1, math.floor((width - boxWidth) / 2)), math.max(1, math.floor((height - boxHeight) / 2))
  fill(gpu, left, top, boxWidth, boxHeight, colors.panel)
  text(gpu, left + 1, top, title, tint or colors.accent, boxWidth - 2, colors.panel)
  local available = boxHeight - 3
  for row = 1, available do
    local line = lines[offset + row]
    if line then
      local color = line:sub(1, 2) == "- " and colors.error or (line:sub(1, 2) == "+ " and colors.success or colors.text)
      text(gpu, left + 1, top + row, line, color, boxWidth - 2)
    end
  end
  text(gpu, left + 1, top + boxHeight - 1, "Up/Down scroll   Enter or Esc close", colors.muted, boxWidth - 2)
  return available
end

function M.prompt(app, label, initial, masked)
  local value, keys = initial or "", app.keyboard.keys
  local escape = keys.escape or 0x01
  while true do
    M.draw(app)
    local gpu, width, height = app.gpu, app.gpu.getResolution()
    local boxWidth = math.min(math.max(24, #label + 8), width - 4)
    local left, top = math.floor((width - boxWidth) / 2), math.max(2, math.floor(height / 2) - 1)
    fill(gpu, left, top, boxWidth, 4, colors.panel)
    text(gpu, left + 1, top, label, colors.accent, boxWidth - 2, colors.panel)
    local shown = masked and string.rep("*", #value) or value
    text(gpu, left + 1, top + 2, shown .. "_", colors.text, boxWidth - 2, colors.background)
    text(gpu, left + 1, top + 3, "Enter accepts  Esc cancels  Shift+Ins pastes", colors.muted, boxWidth - 2, colors.panel)
    local name, _, char, code = app.event.pull()
    if name == "interrupted" then restoreAfterOverlay(app); return nil end
    if name == "clipboard" and type(char) == "string" then
      local pasted = char:gsub("[\r\n\t]", " "):gsub("[%z\1-\31\127]", "")
      value = (value .. pasted):sub(1, 240)
    elseif name == "key_down" then
      if code == keys.enter then restoreAfterOverlay(app); return value
      elseif code == escape then restoreAfterOverlay(app); return nil
      elseif code == keys.back then value = value:sub(1, -2)
      elseif char and char >= 32 and char <= 126 and #value < 240 then value = value .. string.char(char) end
    end
  end
end

function M.textArea(app, label, initial)
  local buffer = editorModule.new("/chat-input", initial or "")
  local keys = app.keyboard.keys
  local escape = keys.escape or 0x01
  local maximumBytes = 6000
  while true do
    M.draw(app)
    local gpu, width, height = app.gpu, app.gpu.getResolution()
    local boxWidth = math.max(12, width - 4)
    local boxHeight = math.max(5, math.min(10, height - 2))
    local left, top = 2, math.max(1, height - boxHeight - 1)
    local bodyHeight = math.max(1, boxHeight - 3)
    local bodyWidth = math.max(1, boxWidth - 4)
    if buffer.y < buffer.scroll then buffer.scroll = buffer.y end
    if buffer.y >= buffer.scroll + bodyHeight then buffer.scroll = buffer.y - bodyHeight + 1 end
    local firstColumn = math.max(1, buffer.x - bodyWidth + 1)

    fill(gpu, left, top, boxWidth, boxHeight, colors.chat)
    border(gpu, left, top, boxWidth, boxHeight, colors.separator, colors.chat)
    text(gpu, left + 2, top, label, colors.accent, boxWidth - 4, colors.chat)
    for offset = 0, bodyHeight - 1 do
      local lineNumber = buffer.scroll + offset
      local row = top + offset + 1
      local line = buffer.lines[lineNumber]
      if line then
        text(gpu, left + 2, row, line:sub(firstColumn, firstColumn + bodyWidth - 1),
          colors.text, bodyWidth, colors.chat)
      end
      if lineNumber == buffer.y then
        local cursorX = left + 2 + buffer.x - firstColumn
        if cursorX >= left + 2 and cursorX < left + boxWidth - 2 then
          local character = buffer.lines[lineNumber]:sub(buffer.x, buffer.x)
          text(gpu, cursorX, row, character == "" and " " or character, colors.background, 1, colors.accent)
        end
      end
    end
    local hint = width < 50 and "Ctrl+Enter sends"
      or "Enter newline  Ctrl+Enter send  Esc cancel  Shift+Ins paste"
    text(gpu, left + 2, top + boxHeight - 2, hint, colors.muted, boxWidth - 4, colors.chat)

    local name, _, char, code = app.event.pull()
    if name == "interrupted" then
      restoreAfterOverlay(app)
      return nil
    elseif name == "clipboard" and type(char) == "string" then
      local pasted = char:gsub("\r\n", "\n"):gsub("\r", "\n")
        :gsub("[%z\1-\8\11\12\14-\31\127]", "")
      local available = maximumBytes - #buffer:text()
      if available > 0 then
        if #pasted > available then pasted = pasted:sub(1, available) end
        buffer:insert(pasted)
      end
    elseif name == "key_down" then
      if code == escape then
        restoreAfterOverlay(app)
        return nil
      elseif code == keys.enter then
        if app.keyboard.isControlDown() then
          local value = buffer:text()
          restoreAfterOverlay(app)
          return value
        elseif #buffer:text() < maximumBytes then
          buffer:newline()
        end
      elseif code == keys.left then buffer:move(-1, 0)
      elseif code == keys.right then buffer:move(1, 0)
      elseif code == keys.up then buffer:move(0, -1)
      elseif code == keys.down then buffer:move(0, 1)
      elseif code == keys.home then buffer:home()
      elseif code == keys["end"] then buffer:finish()
      elseif code == keys.pageUp then buffer:page(-1, bodyHeight)
      elseif code == keys.pageDown then buffer:page(1, bodyHeight)
      elseif code == keys.back then buffer:backspace()
      elseif code == keys.delete then buffer:delete()
      elseif code == keys.tab then
        if #buffer:text() + 2 <= maximumBytes then buffer:insert("  ") end
      elseif char and char >= 32 and char <= 126 and #buffer:text() < maximumBytes then
        buffer:insert(string.char(char))
      end
    end
  end
end

function M.confirmDiff(app, before, after, title)
  local lines, offset, keys = patch.diff(before, after), 0, app.keyboard.keys
  local escape = keys.escape or 0x01
  while true do
    M.draw(app)
    local available = drawBox(app, title or "PROPOSED CHANGE - y applies, n rejects", lines, offset)
    local name, _, char, code = app.event.pull()
    if name == "interrupted" then restoreAfterOverlay(app); return false end
    if name == "key_down" then
      if char == string.byte("y") or char == string.byte("Y") then restoreAfterOverlay(app); return true end
      if char == string.byte("n") or char == string.byte("N") or code == escape then restoreAfterOverlay(app); return false end
      if code == keys.down then offset = math.min(math.max(0, #lines - available), offset + 1)
      elseif code == keys.up then offset = math.max(0, offset - 1)
      elseif code == keys.enter then restoreAfterOverlay(app); return false end
    end
  end
end

function M.confirmAction(app, title, detail)
  local keys = app.keyboard.keys
  local escape = keys.escape or 0x01
  local lines = {}
  appendWrapped(lines, detail, math.max(10, app.gpu.getResolution() - 12), colors.text)
  while true do
    M.draw(app)
    local gpu, width, height = app.gpu, app.gpu.getResolution()
    local boxWidth, boxHeight = math.max(12, width - 6), math.max(6, math.min(height - 4, #lines + 4))
    local left, top = math.max(1, math.floor((width - boxWidth) / 2)), math.max(1, math.floor((height - boxHeight) / 2))
    fill(gpu, left, top, boxWidth, boxHeight, colors.panel)
    border(gpu, left, top, boxWidth, boxHeight, colors.separator, colors.panel)
    text(gpu, left + 2, top, title, colors.accent, boxWidth - 4, colors.panel)
    for index = 1, math.min(#lines, boxHeight - 3) do
      text(gpu, left + 2, top + index, lines[index].text, lines[index].color, boxWidth - 4, colors.panel)
    end
    text(gpu, left + 2, top + boxHeight - 2, "Y approve  N or Esc cancel", colors.muted, boxWidth - 4, colors.panel)
    local name, _, char, code = app.event.pull()
    if name == "interrupted" then restoreAfterOverlay(app); return false end
    if name == "key_down" then
      if char == string.byte("y") or char == string.byte("Y") then restoreAfterOverlay(app); return true end
      if char == string.byte("n") or char == string.byte("N") or code == escape then
        restoreAfterOverlay(app)
        return false
      end
    end
  end
end

function M.showText(app, title, content)
  local width, height = app.gpu.getResolution()
  local wrap = math.max(10, width - 10)
  local lines = {}
  for raw in (tostring(content or "") .. "\n"):gmatch("(.-)\n") do
    if raw == "" then lines[#lines + 1] = ""
    else
      local remaining = raw
      while #remaining > wrap do
        lines[#lines + 1] = remaining:sub(1, wrap)
        remaining = remaining:sub(wrap + 1)
      end
      lines[#lines + 1] = remaining
    end
  end
  local offset, keys = 0, app.keyboard.keys
  local escape = keys.escape or 0x01
  while true do
    M.draw(app)
    local available = drawBox(app, title, lines, offset)
    local name, _, _, code = app.event.pull()
    if name == "interrupted" or name == "key_down" and (code == escape or code == keys.enter) then
      restoreAfterOverlay(app)
      return
    end
    if name == "key_down" then
      if code == keys.down then offset = math.min(math.max(0, #lines - available), offset + 1)
      elseif code == keys.up then offset = math.max(0, offset - 1)
      elseif code == keys.pageDown then offset = math.min(math.max(0, #lines - available), offset + available)
      elseif code == keys.pageUp then offset = math.max(0, offset - available) end
    end
  end
end

M.colors = colors
return M
