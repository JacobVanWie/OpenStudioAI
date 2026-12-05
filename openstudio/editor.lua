local lexer = require("openstudio.lexer")
local M = {}
local MAX_FILE_BYTES = 32768

local Editor = {}
Editor.__index = Editor

local function copyState(state)
  return {block = state.block, longString = state.longString, equals = state.equals}
end

local function splitLines(text)
  text = text:gsub("\r\n", "\n"):gsub("\r", "\n")
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  if #lines > 1 and lines[#lines] == "" and text:sub(-1) == "\n" then lines[#lines] = nil end
  return #lines > 0 and lines or {""}
end

function M.new(path, text)
  return setmetatable({
    path = path,
    lines = splitLines(text or ""),
    x = 1,
    y = 1,
    scroll = 1,
    dirty = false,
    lexCheckpoints = {[1] = {block = false, longString = false, equals = ""}},
    visibleCache = nil
  }, Editor)
end

function Editor:text()
  return table.concat(self.lines, "\n")
end

function Editor:markDirty(fromLine)
  self.dirty = true
  if self.onChange then self.onChange() end
  fromLine = math.max(1, fromLine or 1)
  local firstStaleCheckpoint = math.floor((fromLine - 1) / 32) * 32 + 33
  for line in pairs(self.lexCheckpoints) do
    if line >= firstStaleCheckpoint then self.lexCheckpoints[line] = nil end
  end
  self.visibleCache = nil
end

function Editor:tokensForRange(first, last, width)
  local cached = self.visibleCache
  if cached and cached.first == first and cached.last == last and cached.width == width then
    return cached.tokens
  end

  local checkpointLine = math.floor((first - 1) / 32) * 32 + 1
  while checkpointLine > 1 and not self.lexCheckpoints[checkpointLine] do
    checkpointLine = checkpointLine - 32
  end
  local state = copyState(self.lexCheckpoints[checkpointLine] or {block = false, longString = false, equals = ""})
  for line = checkpointLine, first - 1 do
    local _, nextState = lexer.tokenizeLine(self.lines[line], state, 0)
    state = copyState(nextState)
    if line % 32 == 0 then self.lexCheckpoints[line + 1] = copyState(state) end
  end

  local result = {}
  for line = first, math.min(last, #self.lines) do
    local tokens, nextState = lexer.tokenizeLine(self.lines[line], state, width)
    result[line] = tokens
    state = copyState(nextState)
    if line % 32 == 0 then self.lexCheckpoints[line + 1] = copyState(state) end
  end
  self.visibleCache = {first = first, last = last, width = width, tokens = result}
  return result
end

function Editor:insert(text)
  local changedLine = self.y
  local line = self.lines[self.y]
  local left, right = line:sub(1, self.x - 1), line:sub(self.x)
  local pieces = splitLines(text)
  if #pieces == 1 then
    self.lines[self.y] = left .. pieces[1] .. right
    self.x = self.x + #pieces[1]
  else
    self.lines[self.y] = left .. pieces[1]
    for offset = 2, #pieces - 1 do table.insert(self.lines, self.y + offset - 1, pieces[offset]) end
    table.insert(self.lines, self.y + #pieces - 1, pieces[#pieces] .. right)
    self.y = self.y + #pieces - 1
    self.x = #pieces[#pieces] + 1
  end
  self:markDirty(changedLine)
end

function Editor:backspace()
  if self.x > 1 then
    local line = self.lines[self.y]
    self.lines[self.y] = line:sub(1, self.x - 2) .. line:sub(self.x)
    self.x = self.x - 1
  elseif self.y > 1 then
    local changedLine = self.y - 1
    local previous = self.lines[self.y - 1]
    self.x = #previous + 1
    self.lines[self.y - 1] = previous .. self.lines[self.y]
    table.remove(self.lines, self.y)
    self.y = self.y - 1
    self:markDirty(changedLine)
    return
  else
    return
  end
  self:markDirty(self.y)
end

function Editor:delete()
  local line = self.lines[self.y]
  if self.x <= #line then
    self.lines[self.y] = line:sub(1, self.x - 1) .. line:sub(self.x + 1)
  elseif self.y < #self.lines then
    self.lines[self.y] = line .. self.lines[self.y + 1]
    table.remove(self.lines, self.y + 1)
  else
    return
  end
  self:markDirty(self.y)
end

function Editor:newline()
  local changedLine = self.y
  local line = self.lines[self.y]
  self.lines[self.y] = line:sub(1, self.x - 1)
  table.insert(self.lines, self.y + 1, line:sub(self.x))
  self.y, self.x = self.y + 1, 1
  self:markDirty(changedLine)
end

function Editor:move(dx, dy)
  self.y = math.max(1, math.min(#self.lines, self.y + dy))
  self.x = math.max(1, math.min(#self.lines[self.y] + 1, self.x + dx))
end

function Editor:home()
  self.x = 1
end

function Editor:finish()
  self.x = #self.lines[self.y] + 1
end

function Editor:page(delta, height)
  self:move(0, delta * math.max(1, height))
end

function M.readFile(filesystem, path)
  local handle, reason = filesystem.open(path, "r")
  if not handle then return nil, reason end
  local chunks, total = {}, 0
  while total <= MAX_FILE_BYTES do
    local chunk, readError = handle:read(math.min(1024, MAX_FILE_BYTES + 1 - total))
    if not chunk then
      if readError then handle:close(); return nil, readError end
      break
    end
    total = total + #chunk
    chunks[#chunks + 1] = chunk
  end
  handle:close()
  if total > MAX_FILE_BYTES then return nil, "file exceeds the 32 KiB editor limit" end
  return table.concat(chunks)
end

function M.writeFile(filesystem, path, text)
  if #text > MAX_FILE_BYTES then return nil, "file exceeds the 32 KiB editor limit" end
  local handle, reason = filesystem.open(path, "w")
  if not handle then return nil, reason end
  local ok, writeError = handle:write(text)
  local closed, closeError = handle:close()
  if not ok then return nil, writeError or "write failed" end
  if closed == false then return nil, closeError or "close failed" end
  return true
end

M.MAX_FILE_BYTES = MAX_FILE_BYTES
return M
