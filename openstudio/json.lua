local M = {}
M.null = {}

local escapes = {
  ['"'] = '\\"',
  ["\\"] = "\\\\",
  ["\b"] = "\\b",
  ["\f"] = "\\f",
  ["\n"] = "\\n",
  ["\r"] = "\\r",
  ["\t"] = "\\t"
}

local function encodeString(value)
  return '"' .. value:gsub('[%z\1-\31\\"]', function(char)
    return escapes[char] or string.format("\\u%04x", string.byte(char))
  end) .. '"'
end

local function isArray(value)
  local count, maximum = 0, 0
  for key in pairs(value) do
    if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then return false end
    count = count + 1
    if key > maximum then maximum = key end
  end
  return count == maximum
end

local function encode(value, depth)
  if depth > 12 then error("JSON nesting limit exceeded") end
  if value == M.null then return "null" end
  local kind = type(value)
  if kind == "nil" then return "null" end
  if kind == "boolean" or kind == "number" then
    if kind == "number" and (value ~= value or value == math.huge or value == -math.huge) then
      error("cannot encode a non-finite number")
    end
    return tostring(value)
  end
  if kind == "string" then return encodeString(value) end
  if kind ~= "table" then error("unsupported JSON value: " .. kind) end

  local parts = {}
  if isArray(value) then
    for index = 1, #value do parts[#parts + 1] = encode(value[index], depth + 1) end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  for key, item in pairs(value) do
    if type(key) ~= "string" then error("JSON object keys must be strings") end
    parts[#parts + 1] = encodeString(key) .. ":" .. encode(item, depth + 1)
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

function M.encode(value)
  return encode(value, 0)
end

function M.decode(source)
  if type(source) ~= "string" then return nil, "JSON input must be a string" end
  local index, length = 1, #source

  local function whitespace()
    while index <= length and source:sub(index, index):match("%s") do index = index + 1 end
  end

  local function parseString()
    index = index + 1
    local parts, start = {}, index
    while index <= length do
      local char = source:sub(index, index)
      if char == '"' then
        parts[#parts + 1] = source:sub(start, index - 1)
        index = index + 1
        return table.concat(parts)
      elseif char == "\\" then
        parts[#parts + 1] = source:sub(start, index - 1)
        local escaped = source:sub(index + 1, index + 1)
        local simple = {['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t"}
        if simple[escaped] then
          parts[#parts + 1] = simple[escaped]
          index = index + 2
        elseif escaped == "u" then
          local hex = source:sub(index + 2, index + 5)
          if not hex:match("^%x%x%x%x$") then error("invalid Unicode escape") end
          local code = tonumber(hex, 16)
          if code >= 55296 and code <= 56319 then
            if source:sub(index + 6, index + 7) ~= "\\u" then error("missing low surrogate") end
            local lowHex = source:sub(index + 8, index + 11)
            local low = tonumber(lowHex, 16)
            if not lowHex:match("^%x%x%x%x$") or low < 56320 or low > 57343 then
              error("invalid low surrogate")
            end
            code = 65536 + (code - 55296) * 1024 + (low - 56320)
            index = index + 12
          elseif code >= 56320 and code <= 57343 then
            error("unexpected low surrogate")
          else
            index = index + 6
          end
          if code < 128 then
            parts[#parts + 1] = string.char(code)
          elseif code < 2048 then
            parts[#parts + 1] = string.char(192 + math.floor(code / 64), 128 + code % 64)
          elseif code < 65536 then
            parts[#parts + 1] = string.char(224 + math.floor(code / 4096), 128 + math.floor(code / 64) % 64, 128 + code % 64)
          else
            parts[#parts + 1] = string.char(
              240 + math.floor(code / 262144),
              128 + math.floor(code / 4096) % 64,
              128 + math.floor(code / 64) % 64,
              128 + code % 64
            )
          end
        else
          error("invalid string escape")
        end
        start = index
      elseif string.byte(char) < 32 then
        error("control character in string")
      else
        index = index + 1
      end
    end
    error("unterminated string")
  end

  local parseValue
  local function parseArray(depth)
    index = index + 1
    local result = {}
    whitespace()
    if source:sub(index, index) == "]" then index = index + 1; return result end
    while true do
      result[#result + 1] = parseValue(depth + 1)
      whitespace()
      local char = source:sub(index, index)
      if char == "]" then index = index + 1; return result end
      if char ~= "," then error("expected ',' or ']'") end
      index = index + 1
      whitespace()
    end
  end

  local function parseObject(depth)
    index = index + 1
    local result = {}
    whitespace()
    if source:sub(index, index) == "}" then index = index + 1; return result end
    while true do
      if source:sub(index, index) ~= '"' then error("expected object key") end
      local key = parseString()
      whitespace()
      if source:sub(index, index) ~= ":" then error("expected ':'") end
      index = index + 1
      whitespace()
      result[key] = parseValue(depth + 1)
      whitespace()
      local char = source:sub(index, index)
      if char == "}" then index = index + 1; return result end
      if char ~= "," then error("expected ',' or '}'") end
      index = index + 1
      whitespace()
    end
  end

  parseValue = function(depth)
    if depth > 12 then error("JSON nesting limit exceeded") end
    whitespace()
    local char = source:sub(index, index)
    if char == '"' then return parseString() end
    if char == "{" then return parseObject(depth) end
    if char == "[" then return parseArray(depth) end
    local literal = source:sub(index):match("^(true)") or source:sub(index):match("^(false)") or source:sub(index):match("^(null)")
    if literal then
      index = index + #literal
      if literal == "true" then return true end
      if literal == "false" then return false end
      return M.null
    end
    local start = index
    if char == "-" then index = index + 1 end
    local digit = source:sub(index, index)
    if digit == "0" then
      index = index + 1
      if source:sub(index, index):match("%d") then error("leading zero in number") end
    elseif digit:match("[1-9]") then
      repeat index = index + 1 until not source:sub(index, index):match("%d")
    else
      error("invalid value")
    end
    if source:sub(index, index) == "." then
      index = index + 1
      if not source:sub(index, index):match("%d") then error("missing fractional digits") end
      repeat index = index + 1 until not source:sub(index, index):match("%d")
    end
    local exponent = source:sub(index, index)
    if exponent == "e" or exponent == "E" then
      index = index + 1
      local sign = source:sub(index, index)
      if sign == "+" or sign == "-" then index = index + 1 end
      if not source:sub(index, index):match("%d") then error("missing exponent digits") end
      repeat index = index + 1 until not source:sub(index, index):match("%d")
    end
    return tonumber(source:sub(start, index - 1))
  end

  local ok, value = pcall(function()
    local result = parseValue(0)
    whitespace()
    if index <= length then error("trailing data") end
    return result
  end)
  if not ok then return nil, value end
  return value
end

return M
