-- Slate OS boot script.
-- Copy this file to the computer root (as startup.lua) and the slate folder
-- to /slate, and the system comes up whenever the computer starts.

if not fs.exists("/slate/boot.lua") then
  term.clear()
  term.setCursorPos(1, 1)
  print("Slate OS is not installed.")
  print("Copy the slate folder to /slate on this computer,")
  print("then run /slate/boot.lua or reboot.")
  return
end

shell.run("/slate/boot.lua")
