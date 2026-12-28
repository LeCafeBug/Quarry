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

-- Intermediate direction buttons: square, side = 5.
-- NW at (6,6); D=9; SW at (6,15); NE at (15,6); SE at (15,15).
local inputW = 5
local side = inputW
local nwX, nwY = 6, 6
local D = 9
local swY = nwY + D

local nwB = main:addButton({ x = nwX,     y = nwY, width = side, height = side, text = "NW" })
local swB = main:addButton({ x = nwX,     y = swY, width = side, height = side, text = "SW" })
local neB = main:addButton({ x = nwX + D, y = nwY, width = side, height = side, text = "NE" })
local seB = main:addButton({ x = nwX + D, y = swY, width = side, height = side, text = "SE" })

-- Label-above-input, left-aligned (label x = input x, like the Y inputs).
local function labeledInput(x, labelY, label, default, w)
    main:addLabel({ x = x, y = labelY, width = #label, height = 1, text = label })
    return main:addInput({
        x = x, y = labelY + 1, width = w or inputW, height = 1,
        text = default or "",
    })
end

-- -x: x center 8.5 (aligned with NW/SW), y center 13 (midpoint NW/SW).
local minXIn = labeledInput(6, 12, "min X")

-- +x: x center 17.5 (aligned with NE/SE), same y.
local maxXIn = labeledInput(15, 12, "max X")

-- -z: y center 8.5 (aligned with NW/NE), x center 13. Width 4 to fit the
-- 4-column gap between NW and NE.
local minZIn = labeledInput(11, 7, "min Z", nil, 4)

-- +z: y center 17.5 (aligned with SW/SE), same x.
local maxZIn = labeledInput(11, 16, "max Z", nil, 4)

-- Y cells: horizontally centered between NE/SE right edge (x=20) and
-- Update left edge (x=40) -> center x=30. Input x=28 width 5 -> center 30.
-- y: centered between NE (8.5) and +x (13.5) -> 11; and +x (13.5) and
-- SE (17.5) -> 15.5. 1-row rounding: input rows 11 and 15.
main:addLabel({ x = 28, y = 10, width = 5, height = 1, text = "max Y" })
local maxYIn = main:addInput({ x = 28, y = 11, width = inputW, height = 1, text = "" })

main:addLabel({ x = 28, y = 14, width = 5, height = 1, text = "min Y" })
local minYIn = main:addInput({ x = 28, y = 15, width = inputW, height = 1, text = "" })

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

----------------------------------------------------------------------
-- Unload section: single horizontal row of X/Y/Z inputs + Unload +
-- Upload, plus a horizontal row of direction buttons. Placed below the
-- 4x3 quarry box (ends ~y=18) and above the fixed Ready box at y=27.
----------------------------------------------------------------------

main:addLabel({ x = 2, y = 20, text = "Unload point", foreground = colors.yellow })

-- Label + input on the same line. Returns the input widget.
local function rowInput(x, y, label, w, default)
    main:addLabel({ x = x, y = y, width = #label, height = 1, text = label })
    return main:addInput({
        x = x + #label + 1, y = y,
        width = w, height = 1,
        text = default or "",
    })
end

-- One horizontal row: X [in]  Y [in]  Z [in]  [Unload]  [Upload]
local unloadXIn = rowInput(2,  21, "X", 4)
local unloadYIn = rowInput(9,  21, "Y", 4)
local unloadZIn = rowInput(16, 21, "Z", 4)

local unloadBtn = main:addButton({
    x = 40, y = 21, width = 10,
    text = "Set Unload",
})
local uploadBtn = main:addButton({
    x = 40, y = 13, width = 10,
    text = "Upload",
})

-- Direction label, then three direction buttons on ONE horizontal row.
main:addLabel({ x = 2, y = 23, text = "Unload direction", foreground = colors.yellow })

local dirCurrent = "down"
local forwardB = main:addButton({ x = 2,  y = 24, width = 10, height = 2, text = "forward", background = colors.gray })
local upB      = main:addButton({ x = 13, y = 24, width = 10, height = 2, text = "up",      background = colors.gray })
local downB    = main:addButton({ x = 24, y = 24, width = 10, height = 2, text = "down",    background = colors.lime })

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