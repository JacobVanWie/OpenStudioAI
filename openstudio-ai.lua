local ok, reason = require("openstudio.app").run()
if not ok and reason then
  io.stderr:write("OpenStudio AI: " .. tostring(reason) .. "\n")
end
