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

----------------------------------------------------------------------
-- LAYOUT CONFIG
-- Edit these numbers to move/resize elements. All values are terminal
-- cells, with (1,1) at the top-left of the pocket screen.
----------------------------------------------------------------------
local LAYOUT = {
    -- 3x3 quarry grid: 5x5 direction buttons + 7-wide coordinate cells
    dirButtons = {
        NW = { x = 3,  y = 3,  w = 5, h = 3 },
        NE = { x = 20, y = 3,  w = 5, h = 3 },
        SW = { x = 3,  y = 15, w = 5, h = 3 },
        SE = { x = 20, y = 15, w = 5, h = 3 },
    },
    quarryInputs = {
        minX = { x = 2,  y = 10, w = 7 },
        maxX = { x = 19, y = 10, w = 7 },
        minZ = { x = 10, y = 4,  w = 7 },
        maxZ = { x = 10, y = 16, w = 7 },
    },
    yInputs = {
        maxY = { x = 28, y = 8, w = 7 },
        minY = { x = 28, y = 13, w = 7 },
    },
    unloadInputs = {
        X = { x = 2,  y = 21, w = 7 },
        Y = { x = 12, y = 21, w = 7 },
        Z = { x = 22, y = 21, w = 7 },
    },
    sideButtons = {
        update    = { x = 40, y = 5,  w = 10, h = 3 },
        upload    = { x = 40, y = 13, w = 10, h = 3 },
        setUnload = { x = 40, y = 21, w = 10, h = 3 },
    },
    unloadDirButtons = {
        forward = { x = 2,  y = 24, w = 10, h = 2 },
        up      = { x = 13, y = 24, w = 10, h = 2 },
        down    = { x = 24, y = 24, w = 10, h = 2 },
    },
    outBox = {
        x = 2, y = 27, w = screenW - 4, h = math.max(2, screenH - 28),
    },
}

----------------------------------------------------------------------
-- HEADER
----------------------------------------------------------------------
main:addLabel({
    x = 1, y = 1, width = screenW,
    text = " Quarry pocket",
    background = colors.gray, foreground = colors.white,
})

main:addLabel({
    x = 2, y = 2,
    text = "Quarry bounds",
    foreground = colors.yellow,
})

----------------------------------------------------------------------
-- QUARRY 3x3 GRID
----------------------------------------------------------------------
local function addDirButton(name, cfg)
    return main:addButton({
        x = cfg.x, y = cfg.y,
        width = cfg.w, height = cfg.h,
        text = name,
    })
end

local nwB = addDirButton("NW", LAYOUT.dirButtons.NW)
local neB = addDirButton("NE", LAYOUT.dirButtons.NE)
local swB = addDirButton("SW", LAYOUT.dirButtons.SW)
local seB = addDirButton("SE", LAYOUT.dirButtons.SE)

local function labeledInput(cfg, label, default)
    main:addLabel({
        x = cfg.x, y = cfg.y - 1,
        width = #label, height = 1,
        text = label,
    })
    return main:addInput({
        x = cfg.x, y = cfg.y,
        width = cfg.w, height = 1,
        text = default or "",
    })
end

local minXIn = labeledInput(LAYOUT.quarryInputs.minX, "min X")
local maxXIn = labeledInput(LAYOUT.quarryInputs.maxX, "max X")
local minZIn = labeledInput(LAYOUT.quarryInputs.minZ, "min Z")
local maxZIn = labeledInput(LAYOUT.quarryInputs.maxZ, "max Z")

local maxYIn = labeledInput(LAYOUT.yInputs.maxY, "max Y")
local minYIn = labeledInput(LAYOUT.yInputs.minY, "min Y")

----------------------------------------------------------------------
-- SIDE BUTTONS
----------------------------------------------------------------------
local updateBtn = main:addButton({
    x = LAYOUT.sideButtons.update.x,
    y = LAYOUT.sideButtons.update.y,
    width = LAYOUT.sideButtons.update.w,
    height = LAYOUT.sideButtons.update.h,
    text = "Update",
})

local uploadBtn = main:addButton({
    x = LAYOUT.sideButtons.upload.x,
    y = LAYOUT.sideButtons.upload.y,
    width = LAYOUT.sideButtons.upload.w,
    height = LAYOUT.sideButtons.upload.h,
    text = "Upload",
})

local unloadBtn = main:addButton({
    x = LAYOUT.sideButtons.setUnload.x,
    y = LAYOUT.sideButtons.setUnload.y,
    width = LAYOUT.sideButtons.setUnload.w,
    height = LAYOUT.sideButtons.setUnload.h,
    text = "Set Unload",
})

----------------------------------------------------------------------
-- UNLOAD POINT SECTION
----------------------------------------------------------------------
main:addLabel({
    x = 2, y = 20,
    text = "Unload point",
    foreground = colors.yellow,
})

local function rowInput(cfg, label, default)
    main:addLabel({
        x = cfg.x, y = cfg.y,
        width = #label, height = 1,
        text = label,
    })
    return main:addInput({
        x = cfg.x + #label + 1,
        y = cfg.y,
        width = cfg.w, height = 1,
        text = default or "",
    })
end

local unloadXIn = rowInput(LAYOUT.unloadInputs.X, "X")
local unloadYIn = rowInput(LAYOUT.unloadInputs.Y, "Y")
local unloadZIn = rowInput(LAYOUT.unloadInputs.Z, "Z")

----------------------------------------------------------------------
-- UNLOAD DIRECTION SECTION
----------------------------------------------------------------------
main:addLabel({
    x = 2, y = 23,
    text = "Unload direction",
    foreground = colors.yellow,
})

local dirCurrent = "down"

local function addDirChoice(name, cfg, isDefault)
    return main:addButton({
        x = cfg.x, y = cfg.y,
        width = cfg.w, height = cfg.h,
        text = name,
        background = isDefault and colors.lime or colors.gray,
    })
end

local forwardB = addDirChoice("forward", LAYOUT.unloadDirButtons.forward, false)
local upB      = addDirChoice("up",      LAYOUT.unloadDirButtons.up,      false)
local downB    = addDirChoice("down",    LAYOUT.unloadDirButtons.down,    true)

local function setDirButtons(active)
    forwardB.background = (active == "forward") and colors.lime or colors.gray
    upB.background      = (active == "up")      and colors.lime or colors.gray
    downB.background    = (active == "down")    and colors.lime or colors.gray
end

forwardB:onClick(function()
    dirCurrent = "forward"; setDirButtons("forward")
end)
upB:onClick(function()
    dirCurrent = "up"; setDirButtons("up")
end)
downB:onClick(function()
    dirCurrent = "down"; setDirButtons("down")
end)

----------------------------------------------------------------------
-- OUTPUT BOX
----------------------------------------------------------------------
local outBox = main:addTextBox({
    x = LAYOUT.outBox.x,
    y = LAYOUT.outBox.y,
    width = LAYOUT.outBox.w,
    height = LAYOUT.outBox.h,
    background = colors.black,
    foreground = colors.white,
    text = "Ready.",
})

----------------------------------------------------------------------
-- LOGIC
----------------------------------------------------------------------
updateBtn:onClick(function()
    outBox.text = "Updating from GitHub..."
    shell.run("wipeRestart")
end)

local function captureCorner(which)
    local gx, _, gz = gps.locate(2)
    if not gx then outBox.text = "GPS failed"; return end
    gx = math.floor(gx + 0.5)
    gz = math.floor(gz + 0.5)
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

unloadBtn:onClick(function()
    local gx, gy, gz = gps.locate(2)
    if gx then
        gx = math.floor(gx + 0.5)
        gy = math.floor(gy + 0.5) - 1
        gz = math.floor(gz + 0.5)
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