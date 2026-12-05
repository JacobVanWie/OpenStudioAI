local M = {}

local keywords = {}
for word in ("and break do else elseif end false for function if in local nil not or repeat return then true until while"):gmatch("%S+") do
  keywords[word] = true
end

local function longBracketStart(text, index)
  local equals = text:sub(index):match("^%[(=*)%[")
  return equals, equals and (index + #equals + 1) or nil
end

local function longBracketEnd(text, index, equals)
  return text:find("]" .. equals .. "]", index, true)
end

function M.tokenizeLine(text, state, tokenLimit)
  state = state or {block = false, equals = ""}
  local tokens, index = {}, 1
  local function add(last, kind)
    local first = index
    local visibleLast = math.min(last, tokenLimit or #text)
    if first <= visibleLast then
      local previous = tokens[#tokens]
      if previous and previous.kind == kind and previous.last + 1 == first then
        previous.last = visibleLast
      else
        tokens[#tokens + 1] = {first = first, last = visibleLast, kind = kind}
      end
    end
    index = last + 1
  end

  while index <= #text do
    local char = text:sub(index, index)
    if state.block then
      local first, last = longBracketEnd(text, index, state.equals)
      if first then
        add(last, "comment")
        state.block = false
      else
        add(#text, "comment")
      end
    elseif state.longString then
      local first, last = longBracketEnd(text, index, state.equals)
      if first then
        add(last, "string")
        state.longString = false
      else
        add(#text, "string")
      end
    elseif text:sub(index, index + 1) == "--" then
      local equals, after = longBracketStart(text, index + 2)
      if equals then
        local first, last = longBracketEnd(text, after, equals)
        if first then
          add(last, "comment")
        else
          add(#text, "comment")
          state.block, state.equals = true, equals
        end
      else
        add(#text, "comment")
      end
    elseif char == '"' or char == "'" then
      local quote, cursor = char, index + 1
      while cursor <= #text do
        local current = text:sub(cursor, cursor)
        if current == "\\" then
          cursor = cursor + 2
        elseif current == quote then
          cursor = cursor + 1
          break
        else
          cursor = cursor + 1
        end
      end
      add(math.min(cursor - 1, #text), "string")
    elseif char == "[" then
      local equals, after = longBracketStart(text, index)
      if equals then
        local first, last = longBracketEnd(text, after, equals)
        if first then
          add(last, "string")
        else
          add(#text, "string")
          state.longString, state.equals = true, equals
        end
      else
        add(index, "symbol")
      end
    elseif char:match("%d") then
      local number = text:sub(index):match("^0[xX][%da-fA-F]+") or text:sub(index):match("^%d+%.?%d*[eE]?[+-]?%d*")
      if not number or not tonumber(number) then number = text:sub(index, index) end
      add(index + #number - 1, "number")
    elseif char:match("[%a_]") then
      local word = text:sub(index):match("^[%a_][%w_]*")
      add(index + #word - 1, keywords[word] and "keyword" or "identifier")
    else
      add(index, "plain")
    end
  end
  return tokens, state
end

function M.tokenize(lines)
  local result, state = {}, {block = false, longString = false, equals = ""}
  for index, line in ipairs(lines) do
    result[index], state = M.tokenizeLine(line, state)
  end
  return result
end

return M
