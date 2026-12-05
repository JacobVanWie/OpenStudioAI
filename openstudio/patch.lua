local M = {}

function M.diff(before, after, limit)
  local oldLines, newLines = {}, {}
  for line in (before .. "\n"):gmatch("(.-)\n") do oldLines[#oldLines + 1] = line end
  for line in (after .. "\n"):gmatch("(.-)\n") do newLines[#newLines + 1] = line end
  local output = {"--- current", "+++ proposed"}
  local count = math.max(#oldLines, #newLines)
  for index = 1, count do
    local oldLine, newLine = oldLines[index], newLines[index]
    if oldLine == newLine then
      if oldLine then output[#output + 1] = "  " .. oldLine end
    else
      if oldLine then output[#output + 1] = "- " .. oldLine end
      if newLine then output[#output + 1] = "+ " .. newLine end
    end
    if #output >= (limit or 120) then
      output[#output + 1] = "... diff preview truncated ..."
      break
    end
  end
  return output
end

return M
