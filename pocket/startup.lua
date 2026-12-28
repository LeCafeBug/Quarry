-- Pocket computer bootstrap. Auto"grrr"run 
local useGui = fs.exists("basalt.lua") and fs.exists("pocket.lua") and term.isColour()
if not useGui then
    print("Pocket needs Basalt2 and an Advanced Pocket Computer (colour + touchscreen).")
    print("Run 'pocket.lua' manually once installed.")
    return
end
local ok = shell.run("pocket.lua")
if not ok then
    print("pocket.lua stopped. Run it again or reboot.")
end