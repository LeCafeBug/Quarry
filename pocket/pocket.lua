package.path = "lib/?.lua;" .. package.path
local basalt = require("basalt")
local protocol = require("protocol")
local comms = require("comms")
local logging = require("logging")

local log = logging.new({ path = "pocket_log.txt", level = "normal" })
local modem = peripheral.find("modem")
if not modem then print("No wireless modem found"); return end
rednet.open(peripheral.getName(modem))
local comm = comms.new({ selfId = os.getComputerID(), log = log })

local main = basalt.getMainFrame()
local screenW, screenH = main:getSize()

main:addLabel({ x = 1, y = 1, width = screenW,
    text = " Quarry pocket", background = colors.gray, foreground = colors.white })

local function input(x, y, label, w)
    main:addLabel({ x = x, y = y, text = label })
    return main:addInput({ x = x + #label + 1, y = y, width = w or 5, text = "" })
end

main:addLabel({ x = 2, y = 2, text = "Quarry bounds", foreground = colors.yellow })

local nwB = main:addButton({ x = 2, y = 4, width = 5, height = 2, text = "NW" })
local neB = main:addButton({ x = screenW - 7, y = 4, width = 5, height = 2, text = "NE" })
local swB = main:addButton({ x = 2, y = 7, width = 5, height = 2, text = "SW" })
local seB = main:addButton({ x = screenW - 7, y = 7, width = 5, height = 2, text = "SE" })

local minZIn = input(9, 4, "min Z", 5)
local maxZIn = input(22, 4, "max Z", 5)
local minXIn = input(9, 7, "min X", 5)
local maxXIn = input(22, 7, "max X", 5)
local maxYIn = input(9, 10, "max Y", 5)
local minYIn = input(22, 10, "min Y", 5)

local outBox = main:addTextBox({
    x = 2, y = 21, width = screenW - 4, height = 3,
    background = colors.black, foreground = colors.white, text = "Ready.",
})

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

main:addLabel({ x = 2, y = 13, text = "Unload point", foreground = colors.yellow })
local unloadXIn = input(2, 14, "X", 5)
local unloadYIn = input(10, 14, "Y", 5)
local unloadZIn = input(18, 14, "Z", 5)

local dirCurrent = "down"
local forwardB = main:addButton({ x = 2, y = 16, width = 8, height = 1, text = "forward", background = colors.gray })
local upB = main:addButton({ x = 11, y = 16, width = 6, height = 1, text = "up", background = colors.gray })
local downB = main:addButton({ x = 18, y = 16, width = 6, height = 1, text = "down", background = colors.lime })
forwardB:onClick(function() dirCurrent = "forward"; forwardB.background = colors.lime; upB.background = colors.gray; downB.background = colors.gray end)
upB:onClick(function() dirCurrent = "up"; upB.background = colors.lime; forwardB.background = colors.gray; downB.background = colors.gray end)
downB:onClick(function() dirCurrent = "down"; downB.background = colors.lime; forwardB.background = colors.gray; upB.background = colors.gray end)

local unloadBtn = main:addButton({ x = 2, y = 18, width = 8, height = 1, text = "Unload" })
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

local uploadBtn = main:addButton({ x = 11, y = 18, width = 8, height = 1, text = "Upload" })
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