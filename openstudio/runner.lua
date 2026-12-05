local M = {}

local function traceback(message)
  local details = tostring(message)
  if debug and debug.traceback then return debug.traceback(details, 2) end
  return details
end

local function sourceLine(message)
  return tonumber(tostring(message):match(":(%d+):"))
end

function M.run(path, output)
  local lines = {}
  local function capture(...)
    local parts = {}
    for index = 1, select("#", ...) do parts[index] = tostring(select(index, ...)) end
    local line = table.concat(parts, "\t")
    if #line > 240 then line = line:sub(1, 237) .. "..." end
    if #lines < 32 then lines[#lines + 1] = line end
    if output then output(line) end
  end

  local environment = setmetatable({print = capture}, {__index = _G})
  environment._G = environment
  if os then
    local safeOs = {}
    for key, value in pairs(os) do safeOs[key] = value end
    safeOs.exit = function() error("os.exit is disabled inside the IDE runner", 2) end
    environment.os = safeOs
  end

  local chunk, loadError = loadfile(path, "t", environment)
  if not chunk then return {ok = false, error = tostring(loadError), line = sourceLine(loadError), output = lines} end
  local originalPackagePath = package and package.path
  local directory = path:match("^(.*)/[^/]+$")
  if originalPackagePath and directory then
    package.path = directory .. "/?.lua;" .. directory .. "/?/init.lua;" .. originalPackagePath
  end
  local ok, err = xpcall(chunk, traceback)
  if originalPackagePath then package.path = originalPackagePath end
  if ok then return {ok = true, output = lines} end

  local message = tostring(err)
  local failedLine = sourceLine(message)
  return {ok = false, error = message, line = failedLine, output = lines}
end

return M
