package.path = "lib/?.lua;" .. package.path
local basalt = require("basalt")
local protocol = require("protocol")
local comms = require("comms")
local logging = require("logging")

local BOOTSTRAP_URL = "https://raw.githubusercontent.com/LeCafeBug/Quarry/main/bootstrap.lua"

local log = logging.new({ path = "pocket_log.txt", level = "normal" })
local modem = peripheral.find("modem")
if not modem then print("No wireless modem found"); return end
rednet.open(peripheral.getName(modem))
local comm = comms.new({ selfId = os.getComputerID(), log = log })

local main = basalt.getMainFrame()
local screenW, screenH = main:getSize()

main:addLabel({ x = 1, y = 1, width = screenW,
    text = " Quarry pocket", background = colors.gray, foreground = colors.white })

local outBox = main:addTextBox({
    x = 2, y = 27, width = screenW - 4, height = math.max(2, screenH - 28),
    background = colors.black, foreground = colors.white, text = "Ready.",
})

local function topInput(x, y, labelText, w, default)
    main:addLabel({ x = x, y = y, width = w, height = 1, text = labelText })
    return main:addInput({ x = x, y = y + 1, width = w, height = 1, text = default or "" })
end

main:addLabel({ x = 2, y = 2, text = "Quarry bounds", foreground = colors.yellow })

local nwB = main:addButton({ x = 2, y = 5, width = 5, text = "NW" })
local neB = main:addButton({ x = 16, y = 5, width = 5, text = "NE" })
local swB = main:addButton({ x = 2, y = 10, width = 5, text = "SW" })
local seB = main:addButton({ x = 16, y = 10, width = 5, text = "SE" })

local minZIn = topInput(9, 5, "min Z", 5)
local maxYIn = topInput(24, 5, "max Y", 5)
local minXIn = topInput(2, 8, "min X", 5)
local maxXIn = topInput(10, 8, "max X", 5)
local maxZIn = topInput(9, 10, "max Z", 5)
local minYIn = topInput(24, 10, "min Y", 5)

local updateBtn = main:addButton({ x = 40, y = 5, width = 10, text = "Update" })

updateBtn:onClick(function()
    outBox.text = "Updating from GitHub..."
    shell.run("wget", "run", BOOTSTRAP_URL)
end)

local function captureCorner(which)
    local gx, _, gz = gps.locate(2)
    if not gx then outBox.text = "GPS failed"; return end
    if which == "NW" then minXIn.text = tostring(gx); minZIn.text = tostring(gz)
    elseif which == "NE" then maxXIn.text = tostring(gx); minZIn.text = tostring(gz)
    elseif which == "SW" then minXIn.text = tostring(gx); maxZIn.text = tostring(gz)
    elseif which == "SE" then maxXIn.text = tostring(gx); maxZIn.text = tostring(gz)
    end
    outBox.text = which .. ": X=" .. gx .. " Z=" .. gz
end
nwB:onClick(function() captureCorner("NW") end)
neB:onClick(function() captureCorner("NE") end)
swB:onClick(function() captureCorner("SW") end)
seB:onClick(function() captureCorner("SE") end)

main:addLabel({ x = 2, y = 14, text = "Unload point", foreground = colors.yellow })
local unloadXIn = topInput(2, 15, "X", 5)
local unloadYIn = topInput(9, 15, "Y", 5)
local unloadZIn = topInput(16, 15, "Z", 5)

local unloadBtn = main:addButton({ x = 24, y = 14, width = 12, text = "Unload Cord" })

local dirCurrent = "down"
main:addLabel({ x = 2, y = 18, text = "Unload direction", foreground = colors.yellow })
local forwardB = main:addButton({ x = 2, y = 19, width = 10, height = 2, text = "forward", background = colors.gray })
local upB = main:addButton({ x = 2, y = 21, width = 10, height = 2, text = "up", background = colors.gray })
local downB = main:addButton({ x = 2, y = 23, width = 10, height = 2, text = "down", background = colors.lime })
forwardB:onClick(function()
    dirCurrent = "forward"
    forwardB.background = colors.lime; upB.background = colors.gray; downB.background = colors.gray
end)
upB:onClick(function()
    dirCurrent = "up"
    upB.background = colors.lime; forwardB.background = colors.gray; downB.background = colors.gray
end)
downB:onClick(function()
    dirCurrent = "down"
    downB.background = colors.lime; forwardB.background = colors.gray; upB.background = colors.gray
end)

unloadBtn:onClick(function()
    local gx, gy, gz = gps.locate(2)
    if gx then
        unloadXIn.text = tostring(gx)
        unloadYIn.text = tostring(gy)
        unloadZIn.text = tostring(gz)
        outBox.text = "Unload: " .. gx .. "," .. gy .. "," .. gz
    else
        outBox.text = "GPS failed"
    end
end)

local uploadBtn = main:addButton({ x = 40, y = 14, width = 10, text = "Upload" })
uploadBtn:onClick(function()
    local payload = {
        minX = tonumber(minXIn.text), maxX = tonumber(maxXIn.text),
        minY = tonumber(minYIn.text), maxY = tonumber(maxYIn.text),
        minZ = tonumber(minZIn.text), maxZ = tonumber(maxZIn.text),
        unloadX = tonumber(unloadXIn.text),
        unloadY = tonumber(unloadYIn.text),
        unloadZ = tonumber(unloadZIn.text),
        unloadDir = dirCurrent,
    }
    comm:broadcast(protocol.TYPES.CONFIG_REPORT, payload)
    outBox.text = "Uploaded to master"
end)

basalt.run()