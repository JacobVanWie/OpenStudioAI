local component = require("component")

local computer = require("computer")
local uptime = computer.uptime()

print("Hello from OpenStudio AI!")
print("OpenComputers uptime: " .. string.format("%.2f", uptime) .. " seconds")

if component.isAvailable("gpu") then
  print("A GPU is available.")
end
