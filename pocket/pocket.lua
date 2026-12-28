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

-- 4x3 quarry-bounds grid: 24x18, cells 6x6.
-- Fits above the fixed Ready box at y=27.
local QB_X, QB_Y = 2, 2
local CW, CH = 6, 6

local function px(c) return QB_X + c * CW end
local function py(r) return QB_Y + r * CH end

local function cellInput(c, r, label, default)
    main:addLabel({
        x = px(c), y = py(r),
        width = CW, height = 1,
        text = label,
    })
    return main:addInput({
        x = px(c), y = py(r) + 2,
        width = CW - 1, height = 1,
        text = default or "",
    })
end

local function cellButton(c, r, text)
    return main:addButton({
        x = px(c) + 1,
        y = py(r) + 1,
        width = CW - 2,
        height = 3,
        text = text,
    })
end

local nwB = cellButton(0, 0, "NW")
local neB = cellButton(2, 0, "NE")
local swB = cellButton(0, 2, "SW")
local seB = cellButton(2, 2, "SE")
local minZIn = cellInput(1, 0, "min Z")
local minXIn = cellInput(0, 1, "min X")
local maxXIn = cellInput(2, 1, "max X")
local maxZIn = cellInput(1, 2, "max Z")

-- Y values sit in column 3, vertically between the rows.
main:addLabel({ x = px(3), y = py(0) + CH - 2, width = CW, height = 1, text = "max Y" })
local maxYIn = main:addInput({
    x = px(3), y = py(0) + CH - 1,
    width = CW - 1, height = 1, text = "",
})

main:addLabel({ x = px(3), y = py(1) + CH - 2, width = CW, height = 1, text = "min Y" })
local minYIn = main:addInput({
    x = px(3), y = py(1) + CH - 1,
    width = CW - 1, height = 1, text = "",
})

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
    x = 23, y = 21, width = 10, height = 2,
    text = "Unload",
})
local uploadBtn = main:addButton({
    x = 34, y = 21, width = 10, height = 2,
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