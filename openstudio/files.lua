local M = {}

function M.join(filesystem, directory, name)
  if type(name) ~= "string" or name == "" or name == "." or name == ".." or name:find("[/\\]") then
    return nil, "use a single file or folder name"
  end
  return filesystem.concat(directory, name)
end

function M.list(filesystem, directory)
  local iterator, reason = filesystem.list(directory)
  if not iterator then return nil, reason end
  local entries, count = {}, 0
  for name in iterator do
    count = count + 1
    if count > 200 then break end
    local isDirectory = name:sub(-1) == "/"
    local cleanName = isDirectory and name:sub(1, -2) or name
    entries[#entries + 1] = {
      name = cleanName,
      path = filesystem.concat(directory, cleanName),
      directory = isDirectory
    }
  end
  table.sort(entries, function(left, right)
    if left.directory ~= right.directory then return left.directory end
    return left.name:lower() < right.name:lower()
  end)
  return entries
end

function M.createFile(filesystem, directory, name)
  local path, reason = M.join(filesystem, directory, name)
  if not path then return nil, reason end
  if filesystem.exists(path) then return nil, "that name already exists" end
  local handle, openError = filesystem.open(path, "w")
  if not handle then return nil, openError end
  local ok, writeError = handle:close()
  if ok == false then return nil, writeError or "could not close new file" end
  return path
end

function M.createDirectory(filesystem, directory, name)
  local path, reason = M.join(filesystem, directory, name)
  if not path then return nil, reason end
  if filesystem.exists(path) then return nil, "that name already exists" end
  local ok, createError = filesystem.makeDirectory(path)
  if not ok then return nil, createError end
  return path
end

function M.rename(filesystem, path, name)
  local destination, reason = M.join(filesystem, filesystem.path(path), name)
  if not destination then return nil, reason end
  if filesystem.exists(destination) then return nil, "that name already exists" end
  local ok, renameError = filesystem.rename(path, destination)
  if not ok then return nil, renameError end
  return destination
end

return M
