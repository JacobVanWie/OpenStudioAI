local patch = require("openstudio.patch")

local M = {}
local colors = {
  background = 0x101820,
  panel = 0x1B2732,
  text = 0xD6DEE5,
  muted = 0x8394A2,
  accent = 0x61AFEF,
  keyword = 0xC678DD,
  string = 0x98C379,
  comment = 0x6A9955,
  number = 0xD19A66,
  error = 0xE06C75,
  success = 0x56B6C2,
  cursor = 0x263645
}

local lastForeground, lastBackground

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

local function fill(gpu, x, y, width, height, color)
  if width < 1 or height < 1 then return end
  bg(gpu, color)
  gpu.fill(x, y, width, height, " ")
end

local function text(gpu, x, y, value, color, width, back)
  if y < 1 or x < 1 or width < 1 then return end
  value = tostring(value or "")
  if #value > width then value = value:sub(1, width) end
  if back then bg(gpu, back) end
  fg(gpu, color or colors.text)
  gpu.set(x, y, value)
end

local function dimensions(app)
  local width, height = app.gpu.getResolution()
  return width, height, math.max(12, math.min(24, math.floor(width * 0.27)))
end

function M.draw(app)
  local gpu, width, height, side = app.gpu, dimensions(app)
  local editor = app:currentEditor()
  lastForeground, lastBackground = nil, nil
  app.buttons, app.tabButtons, app.fileButtons, app.tabNavigation = {}, {}, {}, nil
  fill(gpu, 1, 1, width, height, colors.background)

  fill(gpu, 1, 1, width, 1, colors.panel)
  local compact = width < 50
  local brand = compact and "OSAI" or "OPENSTUDIO AI"
  text(gpu, 2, 1, brand, colors.accent, math.min(#brand, width - 1))
  local labels = compact
    and {{"O", "open"}, {"S", "save"}, {"R", "run"}, {"AI", "ai"}, {"X", "quit"}}
    or {{"OPEN", "open"}, {"SAVE", "save"}, {"RUN", "run"}, {"AI", "ai"}, {"QUIT", "quit"}}
  local x = compact and 7 or math.max(17, width - 30)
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

  fill(gpu, 1, 3, side, 1, colors.panel)
  text(gpu, 1, 3, ".. +F +D R X", colors.accent, side)
  app.fileButtons = {
    {x1 = 1, x2 = 2, action = "up"},
    {x1 = 4, x2 = 5, action = "newFile"},
    {x1 = 7, x2 = 8, action = "newDirectory"},
    {x1 = 10, x2 = 10, action = "rename"},
    {x1 = 12, x2 = 12, action = "delete"}
  }
  fill(gpu, side + 1, 3, width - side, 1, colors.panel)
  text(gpu, side + 2, 3, editor and editor.path or "No file open", colors.muted, width - side - 2)

  local directory = app.directory
  text(gpu, 1, 4, directory, colors.muted, side, colors.background)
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
        entry.directory and colors.accent or colors.text, side, selected and 0x304050 or colors.background)
      app.fileButtons[#app.fileButtons + 1] = {x1 = 1, x2 = side, y = row, action = "entry", entry = entry}
    end
  end

  local contentX, contentWidth, top, bottom = side + 6, math.max(1, width - side - 5), 4, height - 1
  local numberWidth = math.max(2, #tostring(editor and #editor.lines or 1))
  if editor then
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

  fill(gpu, 1, height, width, 1, colors.panel)
  local position = editor and ("Ln " .. editor.y .. ", Col " .. editor.x) or "No file"
  local messageColor = app.errorLine and colors.error or colors.muted
  text(gpu, 2, height, position .. "  " .. (app.message or "Ready"), messageColor, width - 2)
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
    local name, _, char, code = app.event.pull()
    if name == "interrupted" then return nil end
    if name == "key_down" then
      if code == keys.enter then return value
      elseif code == escape then return nil
      elseif code == keys.back then value = value:sub(1, -2)
      elseif char and char >= 32 and char <= 126 and #value < 240 then value = value .. string.char(char) end
    end
  end
end

function M.confirmDiff(app, before, after)
  local lines, offset, keys = patch.diff(before, after), 0, app.keyboard.keys
  local escape = keys.escape or 0x01
  while true do
    M.draw(app)
    local available = drawBox(app, "PROPOSED CHANGE - y applies, n rejects", lines, offset)
    local name, _, char, code = app.event.pull()
    if name == "interrupted" then return false end
    if name == "key_down" then
      if char == string.byte("y") or char == string.byte("Y") then return true end
      if char == string.byte("n") or char == string.byte("N") or code == escape then return false end
      if code == keys.down then offset = math.min(math.max(0, #lines - available), offset + 1)
      elseif code == keys.up then offset = math.max(0, offset - 1)
      elseif code == keys.enter then return false end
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
    if name == "interrupted" or name == "key_down" and (code == escape or code == keys.enter) then return end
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
