--- Quarry master GUI, built on Basalt2 (basalt2.5 API; see
--- https://basalt.madefor.cc/2.5/). Requires an Advanced Computer
--- (color + mouse) -- see docs/SETUP.md. Falls back to master.lua's
--- text UI automatically if basalt.lua isn't installed or the
--- computer has no color terminal (master/startup.lua decides which
--- to launch).
--
-- This file intentionally duplicates master.lua's state/networking
-- glue (setup, saveState/loadState, newJobId, handleMessage,
-- checkHeartbeatTimeouts) rather than refactoring master.lua to
-- share it: master.lua's exact structure (its `commands` table,
-- read()-driven `new` wizard, `__QUARRY_TEST_MODE` hook) is locked
-- down by tests/test_master_integration.lua, so leaving it untouched
-- is the lower-risk choice. Both programs read/write the same
-- `master_state` file, so switching between the CLI and GUI mid-job
-- is safe -- whichever you run next picks up the saved session.
--
-- Everything *below* the glue (lib/*.lua: partitioning, traversal,
-- validation, protocol, comms, persistence) is the same tested code
-- master.lua uses, just driven by button clicks instead of typed
-- commands.
package.path = "lib/?.lua;" .. package.path

local basalt = require("basalt")
local partitionLib = require("partition")
local traversal = require("traversal")
local protocol = require("protocol")
local comms = require("comms")
local persistence = require("persistence")
local validation = require("validation")
local logging = require("logging")

local STATE_PATH = "master_state"
local HEARTBEAT_TIMEOUT = 15
local HEARTBEAT_MISSES_DEAD = 4
local STATUS_REFRESH_SECONDS = 2

----------------------------------------------------------------------
-- Setup (see master.lua for the text-UI twin of this section)
----------------------------------------------------------------------

local log = logging.new({ path = "log.txt", level = "normal" })
local persist = persistence.new()

local modem = peripheral.find("modem", function(_, p) return p.isWireless and p.isWireless() end)
    or peripheral.find("modem")
if not modem then
    print("FATAL: no wireless modem attached. Attach one and reboot.")
    return
end
rednet.open(peripheral.getName(modem))

local selfId = os.getComputerID()
local comm = comms.new({ selfId = selfId, log = log })

local state = {
    config = nil,
    jobId = nil,
    partitions = nil,
    slotWorker = {},
    workers = {},
    homePoints = {},
    deployed = false,
    started = false,
    pendingPocketConfig = nil,
}

local function saveState()
    local ok, err = persist:save(STATE_PATH, state)
    if not ok then log:error("failed to save master state", { error = err }) end
end

local function loadState()
    local data = persist:load(STATE_PATH)
    if data then
        state = data
        state.homePoints = state.homePoints or {}
        state.workers    = state.workers    or {}
        state.slotWorker = state.slotWorker or {}
        state.pendingPocketConfig = nil
        comm:setJobId(state.jobId)
        log:info("master state recovered", { jobId = state.jobId })
    end
end

local function newJobId()
    return string.format("q-%d-%d-%d", selfId, os.epoch and os.epoch("utc") or os.clock() * 1000, math.random(0, 999999))
end

local function bounds(cfg)
    return { minX = cfg.minX, maxX = cfg.maxX, minY = cfg.minY, maxY = cfg.maxY, minZ = cfg.minZ, maxZ = cfg.maxZ }
end

local function registeredWorkerIds()
    local ids = {}
    for id, w in pairs(state.workers) do
        if w.status ~= "GONE" then ids[#ids + 1] = id end
    end
    table.sort(ids)
    return ids
end

loadState()
comm:broadcast(protocol.TYPES.DISCOVER, {})
log:info("gui master starting", { selfId = selfId })

----------------------------------------------------------------------
-- LAYOUT CONFIG (edit here to move/resize GUI elements)
-- All values are terminal cells, (1,1) = top-left.
-- Tabs other than Setup are placeholders; add their entries later.
----------------------------------------------------------------------
local LAYOUT = {
    setup = {
        quarryBounds = {
            NW = { x = 3,  y = 3,  w = 5, h = 3 },
            NE = { x = 21, y = 3,  w = 5, h = 3 },
            SW = { x = 3,  y = 15, w = 5, h = 3 },
            SE = { x = 21, y = 15, w = 5, h = 3 },
        },
        quarryInputs = {
            minX = { x = 2,  y = 9, w = 7 },
            maxX = { x = 20, y = 9, w = 7 },
            minZ = { x = 11, y = 3,  w = 7 },
            maxZ = { x = 11, y = 15, w = 7 },
        },
        yInputs = {
            maxY = { x = 32, y = 6,  w = 7 },
            minY = { x = 32, y = 12, w = 7 },
        },
        unloadPoint = {
            header = { x = 46, y = 1 },
            X = { x = 46, y = 2, w = 5 },
            Y = { x = 53, y = 2, w = 5 },
            Z = { x = 60, y = 2, w = 5 },
        },
        unloadDir = {
            x = 46, y = 5, labelWidth = 14, buttonWidth = 14, buttonHeight = 2, gap = 1,
        },
        liquidPolicy = {
            x = 46, y = 16, labelWidth = 14, buttonWidth = 14, buttonHeight = 2, gap = 1,
        },
        jobSettings = {
            header  = { x = 2, y = 21 },
            workers = { x = 3, y = 22, w = 5 },
            fuel    = { x = 12, y = 22, w = 5 },
            inv     = { x = 20, y = 22, w = 5 },
            cleanup = { x = 28, y = 22 },
        },
        buttons = {
            save      = { x = 2,  y = 26, w = 10, h = 3 },
            validate  = { x = 13, y = 26, w = 10, h = 3 },
            partition = { x = 24, y = 26, w = 10, h = 3 },
            dryrun    = { x = 35, y = 26, w = 10, h = 3 },
            pushConfig = { x = 46, y = 26, w = 10, h = 3 },
        },
        output = {
            x = 2, y = 30, w = 63, h = 5,
        },
    },
    -- placeholders for future layout tuning
    deploy = {},
    status = {},
    home = {},
    help = {},
}

----------------------------------------------------------------------
-- Background message handling (identical logic to master.lua)
----------------------------------------------------------------------

local function touchWorker(id, label)
    state.workers[id] = state.workers[id] or { status = "REGISTERED" }
    state.workers[id].label = label or state.workers[id].label
    state.workers[id].lastSeen = os.clock()
    state.workers[id].misses = 0
end

local function handleMessage(from, msg)
   if msg.type == protocol.TYPES.REGISTER then
    local isNew = not state.workers[from]
    touchWorker(from, msg.payload and msg.payload.label)
    comm:sendAck(from, msg)
    if isNew then
        log:info("worker registered", { workerId = from })
    else
        log:verbose("worker re-registered", { workerId = from })
    end
    elseif msg.type == protocol.TYPES.HEARTBEAT or msg.type == protocol.TYPES.STATUS then
        touchWorker(from)
        state.workers[from].last = msg.payload
        if msg.payload and msg.payload.state then
            state.workers[from].status = msg.payload.state
        end
        if msg.payload and msg.payload.home then
            local h = msg.payload.home
            state.workers[from].home = { x = h.x, y = h.y, z = h.z, facing = h.facing }
            state.homePoints[from] = { x = h.x, y = h.y, z = h.z, facing = h.facing }
            saveState()
        end
    elseif msg.type == protocol.TYPES.CONFIG_REPORT or msg.type == protocol.TYPES.CORNER_REPORT then
        state.pendingPocketConfig = msg.payload
        comm:sendAck(from, msg)
        saveState()
    elseif msg.type == protocol.TYPES.COMPLETE then
        touchWorker(from)
        state.workers[from].status = "COMPLETED"
        state.workers[from].last = msg.payload
        comm:sendAck(from, msg)
        log:info("worker reported completion", { workerId = from })
        saveState()
    end
end

local function checkHeartbeatTimeouts()
    local now = os.clock()
    local idleStatuses = { REGISTERED = true, WAITING_FOR_JOB = true, AT_HOME = true, COMPLETED = true }
    for id, w in pairs(state.workers) do
        if not (w.status and idleStatuses[w.status]) then
            if w.lastSeen and (now - w.lastSeen) > HEARTBEAT_TIMEOUT then
                w.misses = (w.misses or 0) + 1
                w.lastSeen = now
                if w.misses >= HEARTBEAT_MISSES_DEAD then
                    if w.status ~= "UNRESPONSIVE" then
                        log:warn("worker unresponsive", { workerId = id, misses = w.misses })
                    end
                    w.status = "UNRESPONSIVE"
                end
            end
        end
    end
end

local function messageLoop()
    while true do
        local from, msg = comm:pull(2)
        if msg then handleMessage(from, msg) end
        checkHeartbeatTimeouts()
    end
end

----------------------------------------------------------------------
-- GUI shell: header + tabs
----------------------------------------------------------------------

local main = basalt.getMainFrame()
local screenW, screenH = main:getSize()

main:addLabel({
    x = 1, y = 1, width = screenW, height = 1,
    text = " Quarry Master",
    background = colors.gray, foreground = colors.white,
})

local tabs = main:addTabControl({ x = 1, y = 2, width = screenW, height = screenH - 1 })
local setupTab = tabs:addTab("Setup")
local homeTab = tabs:addTab("Homes")
local deployTab = tabs:addTab("Deploy")
local statusTab = tabs:addTab("Status")
local helpTab = tabs:addTab("Help")

----------------------------------------------------------------------
-- Confirmation modal (unchanged)
----------------------------------------------------------------------

local modalW, modalH = math.min(screenW - 4, 44), 7
local modal = main:addFrame({
    x = math.floor((screenW - modalW) / 2) + 1,
    y = math.floor((screenH - modalH) / 2) + 1,
    width = modalW, height = modalH,
    background = colors.black,
    visible = false,
})
local function closeModal()
    modal.visible = false
end

local modalLabel = modal:addLabel({ x = 2, y = 2, width = modalW - 2, height = 3, text = "" })
local modalYes = modal:addButton({ x = 2, y = modalH - 2, width = 10, text = "Yes", background = colors.red, foreground = colors.white })
local modalNo = modal:addButton({ x = modalW - 11, y = modalH - 2, width = 10, text = "No", background = colors.gray, foreground = colors.white })

local pendingConfirm = nil
modalYes:onClick(function()
    local action = pendingConfirm
    closeModal()
    if action then action() end
end)
modalNo:onClick(function()
    closeModal()
end)

local function confirmAction(message, action)
    modalLabel.text = message
    pendingConfirm = action
    modal.visible = true
end

----------------------------------------------------------------------
-- Setup tab: configuration form
----------------------------------------------------------------------

local function labeledInput(parent, x, y, labelText, labelWidth, inputWidth, default)
    parent:addLabel({ x = x, y = y, width = labelWidth, height = 1, text = labelText })
    return parent:addInput({
        x = x + labelWidth + 1, y = y, width = inputWidth,
        text = default ~= nil and tostring(default) or "",
    })
end

local cfg0 = state.config or {}
local up0 = cfg0.unloadPoint or {}

local function logOutput(widget, text)
    widget.text = (widget.text ~= "" and (widget.text .. "\n") or "") .. text
end

local function labeledTop(parent, x, y, labelText, inputWidth, default)
    parent:addLabel({ x = x, y = y, width = inputWidth, height = 1, text = labelText })
    return parent:addInput({
        x = x, y = y + 1, width = inputWidth, height = 1,
        text = default ~= nil and tostring(default) or "",
    })
end

local function inlineInput(parent, x, y, labelText, inputWidth, default)
    parent:addLabel({ x = x, y = y, width = #labelText, height = 1, text = labelText })
    return parent:addInput({
        x = x + #labelText + 1, y = y, width = inputWidth, height = 1,
        text = default ~= nil and tostring(default) or "",
    })
end

setupTab:addLabel({ x = 2, y = 1, text = "Quarry bounds", foreground = colors.yellow })

local output
-- Quarry bounds grid driven by LAYOUT.setup.
local QB = LAYOUT.setup.quarryBounds
local QI = LAYOUT.setup.quarryInputs
local YI = LAYOUT.setup.yInputs

local function cellInput(cfg, label, default)
    setupTab:addLabel({ x = cfg.x, y = cfg.y, width = #label, height = 1, text = label })
    return setupTab:addInput({
        x = cfg.x, y = cfg.y + 1, width = cfg.w, height = 1,
        text = default ~= nil and tostring(default) or "",
    })
end

local function cellButton(cfg, text)
    return setupTab:addButton({
        x = cfg.x,
        y = cfg.y,
        width = cfg.w,
        height = cfg.h,
        text = text,
    })
end

local nwBtn = cellButton(QB.NW, "NW")
local neBtn = cellButton(QB.NE, "NE")
local swBtn = cellButton(QB.SW, "SW")
local seBtn = cellButton(QB.SE, "SE")

local minZIn = cellInput(QI.minZ, "min Z", cfg0.minZ or 0)
local minXIn = cellInput(QI.minX, "min X", cfg0.minX or 0)
local maxXIn = cellInput(QI.maxX, "max X", cfg0.maxX or 0)
local maxZIn = cellInput(QI.maxZ, "max Z", cfg0.maxZ or 0)

local function stackedInput(cfg, label, default)
    setupTab:addLabel({ x = cfg.x, y = cfg.y, width = #label, height = 1, text = label })
    return setupTab:addInput({
        x = cfg.x, y = cfg.y + 1, width = cfg.w, height = 1,
        text = default ~= nil and tostring(default) or "",
    })
end

local maxYIn = stackedInput(YI.maxY, "max Y", cfg0.maxY or 0)
local minYIn = stackedInput(YI.minY, "min Y", cfg0.minY or 0)

setupTab:addLabel({ x = 2, y = 19, width = 42, height = 1,
    text = "Use pocket for corners & unload", foreground = colors.lightGray })

local rightX = LAYOUT.setup.unloadPoint.header.x

local JS = LAYOUT.setup.jobSettings

setupTab:addLabel({
    x = JS.header.x, y = JS.header.y,
    text = "Job settings", foreground = colors.yellow,
})

setupTab:addLabel({ x = JS.workers.x, y = JS.workers.y, width = #"workers", height = 1, text = "workers" })
local workerCountIn = setupTab:addInput({
    x = JS.workers.x, y = JS.workers.y + 1, width = JS.workers.w, height = 1,
    text = tostring(cfg0.workerCount or #registeredWorkerIds()),
})

setupTab:addLabel({ x = JS.fuel.x, y = JS.fuel.y, width = #"fuel", height = 1, text = "fuel" })
local fuelReserveIn = setupTab:addInput({
    x = JS.fuel.x, y = JS.fuel.y + 1, width = JS.fuel.w, height = 1,
    text = tostring(cfg0.fuelReserve or 350),
})

setupTab:addLabel({ x = JS.inv.x, y = JS.inv.y, width = #"inv %", height = 1, text = "inv %" })
local invThreshIn = setupTab:addInput({
    x = JS.inv.x, y = JS.inv.y + 1, width = JS.inv.w, height = 1,
    text = tostring(cfg0.inventoryReturnThreshold or 0.9),
})

local cleanupCheckbox = setupTab:addCheckbox({
    x = JS.cleanup.x, y = JS.cleanup.y,
    text = "cleanup",
    checked = cfg0.cleanupPass or false,
})

setupTab:addLabel({ x = rightX, y = 1, text = "Unload point", foreground = colors.yellow })
local unloadXIn = labeledTop(setupTab, LAYOUT.setup.unloadPoint.X.x, LAYOUT.setup.unloadPoint.X.y, "X", LAYOUT.setup.unloadPoint.X.w, up0.x or 0)
local unloadYIn = labeledTop(setupTab, LAYOUT.setup.unloadPoint.Y.x, LAYOUT.setup.unloadPoint.Y.y, "Y", LAYOUT.setup.unloadPoint.Y.w, up0.y or 0)
local unloadZIn = labeledTop(setupTab, LAYOUT.setup.unloadPoint.Z.x, LAYOUT.setup.unloadPoint.Z.y, "Z", LAYOUT.setup.unloadPoint.Z.w, up0.z or 0)

local tabOrder = {
    minXIn, maxXIn, minYIn, maxYIn, minZIn, maxZIn,
    workerCountIn, fuelReserveIn, invThreshIn,
    unloadXIn, unloadYIn, unloadZIn,
}
for i, input in ipairs(tabOrder) do
    local nextInput = tabOrder[i + 1] or tabOrder[1]
    input:onKey(function(_, keyCode)
        if keyCode == keys.tab then nextInput:focus() end
    end)
end

local function choiceGroup(parent, cfg, label, choices, current)
    parent:addLabel({ x = cfg.x, y = cfg.y, width = cfg.labelWidth, height = 1, text = label, foreground = colors.yellow })
    local selected = current or choices[1]
    local buttons = {}
    for i, choice in ipairs(choices) do
        local btn = parent:addButton({
            x = cfg.x,
            y = cfg.y + 1 + (i - 1) * (cfg.buttonHeight + cfg.gap),
            width = cfg.buttonWidth,
            height = cfg.buttonHeight,
            text = choice,
            background = (choice == selected) and colors.lime or colors.gray,
            foreground = colors.white,
        })
        btn:onClick(function()
            selected = choice
            for _, b in ipairs(buttons) do b.background = colors.gray end
            btn.background = colors.lime
        end)
        buttons[i] = btn
    end
    return {
        get = function() return selected end,
        set = function(choice)
            selected = choice
            for i, b in ipairs(buttons) do
                b.background = (choices[i] == choice) and colors.lime or colors.gray
            end
        end,
        buttons = buttons,
    }
end

local directionGroup = choiceGroup(setupTab, LAYOUT.setup.unloadDir, "Unload dir", { "forward", "up", "down" }, up0.direction)
local liquidGroup = choiceGroup(setupTab, LAYOUT.setup.liquidPolicy, "Liquid policy",
    { "STOP_AT_LIQUID", "BLOCK_LIQUID", "ALLOW_LIQUID" }, cfg0.liquidPolicy)

local function readConfigFromForm()
    local depotPoint = nil
    local cfg = {
        minX = tonumber(minXIn.text), maxX = tonumber(maxXIn.text),
        minY = tonumber(minYIn.text), maxY = tonumber(maxYIn.text),
        minZ = tonumber(minZIn.text), maxZ = tonumber(maxZIn.text),
        workerCount = tonumber(workerCountIn.text),
        fuelReserve = tonumber(fuelReserveIn.text),
        inventoryReturnThreshold = tonumber(invThreshIn.text),
        liquidPolicy = liquidGroup.get(),

        ignoredBlocks = {
            ["bedrock"]        = true,
            ["computercraft:"] = true,
            ["chest"]          = true,
            ["barrel"]         = true,
            ["shulker_box"]    = true,
            ["hopper"]         = true,
            ["vault"]          = true,
            ["minecraft:spawner"] = true,
            ["minecraft:trial_spawner"] = true,
            ["reinforced_deepslate"] = true,
        },

        unloadPoint = {
            x = tonumber(unloadXIn.text) or 0,
            y = tonumber(unloadYIn.text) or 0,
            z = tonumber(unloadZIn.text) or 0,
            direction = directionGroup.get(),
        },
        depotPoint = depotPoint,
        cleanupPass = cleanupCheckbox.checked,
        protocolVersion = protocol.VERSION,
    }
    return cfg
end

local function pushConfigToWorkers()
    local cfg = readConfigFromForm()
    local up = cfg.unloadPoint or {}
    local payload = {
        unloadX = up.x, unloadY = up.y, unloadZ = up.z, unloadDir = up.direction,
        fuelReserve = cfg.fuelReserve,
        inventoryReturnThreshold = cfg.inventoryReturnThreshold,
        liquidPolicy = cfg.liquidPolicy,
    }
    for _, id in ipairs(registeredWorkerIds()) do
        if state.workers[id] and state.workers[id].slot then
            comm:sendReliable(id, protocol.TYPES.CONFIG_REPORT, payload,
                { maxRetries = 3, ackTimeout = 2 })
        end
    end
    output.text = ""
    logOutput(output, "Sent config update to deployed workers.")
end

local function applyPendingPocketConfig()
    local p = state.pendingPocketConfig
    if not p then return end
    state.pendingPocketConfig = nil
    if p.minX then minXIn.text = tostring(p.minX) end
    if p.maxX then maxXIn.text = tostring(p.maxX) end
    if p.minY then minYIn.text = tostring(p.minY) end
    if p.maxY then maxYIn.text = tostring(p.maxY) end
    if p.minZ then minZIn.text = tostring(p.minZ) end
    if p.maxZ then maxZIn.text = tostring(p.maxZ) end
    if p.unloadX then unloadXIn.text = tostring(p.unloadX) end
    if p.unloadY then unloadYIn.text = tostring(p.unloadY) end
    if p.unloadZ then unloadZIn.text = tostring(p.unloadZ) end
    if p.unloadDir and directionGroup and directionGroup.set then
        directionGroup.set(p.unloadDir)
    end
    output.text = ""
    logOutput(output, "Updated from pocket computer.")
    saveState()
end

local buttonsY = LAYOUT.setup.buttons.save.y
local saveBtn = setupTab:addButton({ x = LAYOUT.setup.buttons.save.x, y = buttonsY, width = LAYOUT.setup.buttons.save.w, text = "Save" })
local validateBtn = setupTab:addButton({ x = LAYOUT.setup.buttons.validate.x, y = buttonsY, width = LAYOUT.setup.buttons.validate.w, text = "Validate" })
local partitionBtn = setupTab:addButton({ x = LAYOUT.setup.buttons.partition.x, y = buttonsY, width = LAYOUT.setup.buttons.partition.w, text = "Partition" })
local dryrunBtn = setupTab:addButton({ x = LAYOUT.setup.buttons.dryrun.x, y = buttonsY, width = LAYOUT.setup.buttons.dryrun.w, text = "Dry Run" })
local pushConfigBtn = setupTab:addButton({ x = LAYOUT.setup.buttons.pushConfig.x, y = buttonsY, width = LAYOUT.setup.buttons.pushConfig.w, text = "Update Config",})

local outputY = LAYOUT.setup.output.y
local outputHeight = math.max(2, screenH - outputY - 1)
output = setupTab:addTextBox({
    x = LAYOUT.setup.output.x, y = outputY, width = LAYOUT.setup.output.w, height = outputHeight,
    background = colors.black, foreground = colors.white, text = "Ready.",
})

pushConfigBtn:onClick(function()
    pushConfigToWorkers()
end)

saveBtn:onClick(function()
    local cfg = readConfigFromForm()
    for _, v in pairs({ cfg.minX, cfg.maxX, cfg.minY, cfg.maxY, cfg.minZ, cfg.maxZ, cfg.workerCount, cfg.fuelReserve, cfg.inventoryReturnThreshold }) do
        if v == nil then
            output.text = ""
            logOutput(output, "Error: all numeric fields must be filled in with valid numbers.")
            return
        end
    end
    state.config = cfg
    state.jobId = nil
    state.partitions = nil
    state.slotWorker = {}
    state.deployed = false
    state.started = false
    saveState()
    output.text = ""
    logOutput(output, "Configuration saved. Click Validate, then Partition.")
end)

validateBtn:onClick(function()
    output.text = ""
    if not state.config then logOutput(output, "No configuration saved yet."); return end
    local ok, errs = validation.validateConfig(state.config, { availableWorkers = #registeredWorkerIds() })
    if ok then
        logOutput(output, "Configuration is valid.")
    else
        logOutput(output, #errs .. " problem(s):")
        for _, e in ipairs(errs) do logOutput(output, "  - " .. e) end
    end
end)

partitionBtn:onClick(function()
    output.text = ""
    if not state.config then logOutput(output, "No configuration saved yet."); return end
    local parts, info = partitionLib.compute(bounds(state.config), state.config.workerCount)
    state.partitions = parts
    saveState()
    logOutput(output, string.format("Volume %d blocks. Using %d of %d requested workers (%d idle).",
        info.volume, info.usedWorkers, info.requestedWorkers, info.idleWorkers))
    for i, p in ipairs(parts) do
        logOutput(output, string.format("  slot %d: X[%d,%d] Y[%d,%d] Z[%d,%d] (%d blocks)",
            i, p.partition_min_x, p.partition_max_x, p.partition_min_y, p.partition_max_y,
            p.partition_min_z, p.partition_max_z, p.volume))
    end
end)

dryrunBtn:onClick(function()
    output.text = ""
    if not state.config then logOutput(output, "No configuration saved yet."); return end
    local parts = partitionLib.compute(bounds(state.config), state.config.workerCount)
    local up = state.config.unloadPoint
    local reserve = state.config.fuelReserve or 0
    local totalMovement = 0
    logOutput(output, "DRY RUN -- no blocks broken, no turtles moved.")
    for i, p in ipairs(parts) do
        local start = traversal.startCell(p)
        local outDist = math.abs(start.x - up.x) + math.abs(start.y - up.y) + math.abs(start.z - up.z)
        local estMovement = p.volume + 2 * outDist
        totalMovement = totalMovement + estMovement
        logOutput(output, string.format("  slot %d: start=(%d,%d,%d) est. movement=%d",
            i, start.x, start.y, start.z, estMovement))
    end
    local totalFuelUnits = totalMovement + (#parts * reserve)
    local coalItems = math.ceil(totalFuelUnits / 80)
    local coalStacks = coalItems / 64
    logOutput(output, string.format("Estimated coal needed: %d items, %.1f stacks", coalItems, coalStacks))
end)

----------------------------------------------------------------------
-- Deploy tab 
----------------------------------------------------------------------
local deploySummaryLine1 = deployTab:addLabel({ x = 2, y = 2, width = screenW - 4, height = 1, text = "" })
local deploySummaryLine2 = deployTab:addLabel({ x = 2, y = 3, width = screenW - 4, height = 1, text = "" })
local deployBtn = deployTab:addButton({ x = 2, y = 5, width = 10, text = "Deploy" })
local startBtn = deployTab:addButton({ x = 13, y = 5, width = 10, text = "Start" })
local deployOutput = deployTab:addTextBox({
    x = 2, y = 9, width = screenW - 4, height = math.max(3, screenH - 10),
    background = colors.black, foreground = colors.white, text = "",
})

local function refreshDeploySummary()
    local parts = state.partitions and #state.partitions or 0
    local regs = #registeredWorkerIds()
    deploySummaryLine1.text = string.format("Partitions computed: %d    Registered workers: %d", parts, regs)
    deploySummaryLine2.text = string.format("Deployed: %s    Started: %s", tostring(state.deployed), tostring(state.started))
end
refreshDeploySummary()

local function doDeploy()
    deployOutput.text = ""
    if not state.partitions then logOutput(deployOutput, "Run Partition on the Setup tab first."); return end
    local ids = registeredWorkerIds()
    if #ids < #state.partitions then
        logOutput(deployOutput, string.format("Only %d worker(s) registered, but %d partition(s) computed.", #ids, #state.partitions))
        return
    end
    state.jobId = newJobId()
    comm:setJobId(state.jobId)
    local cfgCopy = state.config
    for i, p in ipairs(state.partitions) do
        local workerId = ids[i]
        local start = traversal.startCell(p)
        local job = {
            protocol = protocol.NAME,
            job_id = state.jobId,
            worker_id = workerId,
            quarry_min_x = state.config.minX, quarry_max_x = state.config.maxX,
            quarry_min_y = state.config.minY, quarry_max_y = state.config.maxY,
            quarry_min_z = state.config.minZ, quarry_max_z = state.config.maxZ,
            partition_min_x = p.partition_min_x, partition_max_x = p.partition_max_x,
            partition_min_y = p.partition_min_y, partition_max_y = p.partition_max_y,
            partition_min_z = p.partition_min_z, partition_max_z = p.partition_max_z,
            starting_position = { x = start.x, y = start.y, z = start.z },
            starting_facing = 0,
            homePoint = state.homePoints[workerId],
            configuration = {
                version = protocol.VERSION,
                fuelReserve = cfgCopy.fuelReserve,
                inventoryReturnThreshold = cfgCopy.inventoryReturnThreshold,
                liquidPolicy = cfgCopy.liquidPolicy,
                ignoredBlocks = cfgCopy.ignoredBlocks,
                unloadPoint = cfgCopy.unloadPoint,
                depotPoint = cfgCopy.depotPoint,
            },
        }
        state.slotWorker[i] = workerId
        state.workers[workerId] = state.workers[workerId] or {}
        state.workers[workerId].status = "DEPLOYING"
        state.workers[workerId].slot = i
        local ok = comm:sendReliable(workerId, protocol.TYPES.JOB_ASSIGN, job, { maxRetries = 5, ackTimeout = 2 })
        state.workers[workerId].status = ok and "ASSIGNED" or "ASSIGN_FAILED"
        logOutput(deployOutput, "worker " .. workerId .. ": " .. (ok and "assigned" or "did not acknowledge"))
    end
    state.deployed = true
    saveState()
    refreshDeploySummary()
end

local function doStart()
    deployOutput.text = ""
    if not state.deployed then logOutput(deployOutput, "Deploy first."); return end
    local delay = state.config.startStagger or 10
    local slots = {}
    for s in pairs(state.slotWorker) do slots[#slots + 1] = s end
    table.sort(slots)
    local sent = 0
    for _, slot in ipairs(slots) do
        local workerId = state.slotWorker[slot]
        local w = state.workers[workerId]
        if w and w.status == "ASSIGNED" then
            sent = sent + 1
            if sent > 1 then
                logOutput(deployOutput, "  waiting " .. delay .. "s before next worker...")
                sleep(delay)
            end
            local ok = comm:sendReliable(workerId, protocol.TYPES.START, {}, { maxRetries = 5, ackTimeout = 2 })
            w.status = ok and "MINING" or "START_FAILED"
            logOutput(deployOutput, "worker " .. workerId .. " (slot " .. slot .. "): "
                .. (ok and "started" or "failed to confirm"))
        end
    end
    state.started = true
    saveState()
    refreshDeploySummary()
end

deployBtn:onClick(function()
    confirmAction("Deploy computed partitions to registered workers?", doDeploy)
end)
startBtn:onClick(function()
    confirmAction("Command all assigned workers to START MINING?", doStart)
end)

----------------------------------------------------------------------
-- Status tab 
----------------------------------------------------------------------

local jobLabel = statusTab:addLabel({ x = 2, y = 1, width = screenW - 4, text = "No active job." })

local statusButtonsY = screenH - 4
local detailHeight = 6
local detailY = statusButtonsY - detailHeight - 2
local workerTable = statusTab:addTable({
    x = 2, y = 2, width = screenW - 4, height = math.max(3, detailY - 3),
    columns = {
        { title = "ID", width = 5 },
        { title = "Status", width = 14 },
        { title = "Progress", width = 9 },
        { title = "Fuel", width = 8 },
        { title = "Inv" },
    },
})

local detailLabel = statusTab:addTextBox({
    x = 2, y = detailY, width = screenW - 4, height = detailHeight,
    background = colors.black, foreground = colors.white,
    text = "Click a worker row for details.",
})

local function refreshStatus()
    jobLabel.text = state.jobId and ("Active job: " .. state.jobId) or "No active job."
    local rows = {}
    local ids = registeredWorkerIds()
    for _, id in ipairs(ids) do
        local w = state.workers[id]
        local last = w.last or {}
        local pct = last.progress and string.format("%d%%", math.floor(last.progress * 100 + 0.5)) or "?"
        rows[#rows + 1] = { id, w.status or "UNKNOWN", pct, tostring(last.fuel or "?"), tostring(last.inventoryUtilization or "?") }
    end
    workerTable:setData(rows)
end
refreshStatus()

workerTable:onSelect(function(self, dataIndex, row)
    local id = row and row[1]
    local w = id and state.workers[id]
    if not w then return end
    local last = w.last or {}
    detailLabel.text = string.format(
        "Worker %d (%s)  slot=%s\npos=(%s,%s,%s)  fuel=%s  inv=%s\nlastError=%s",
        id, tostring(w.label), tostring(w.slot),
        tostring(last.x), tostring(last.y), tostring(last.z),
        tostring(last.fuel), tostring(last.inventoryUtilization),
        tostring(last.lastError))
end)

local function broadcastCommand(msgType)
    local ids = registeredWorkerIds()
    for _, id in ipairs(ids) do
        if state.workers[id] and state.workers[id].slot then
            comm:sendReliable(id, msgType, {}, { maxRetries = 3, ackTimeout = 2 })
        end
    end
    saveState()
    refreshStatus()
end

local pauseBtn = statusTab:addButton({ x = 2, y = screenH - 4, width = 8, text = "Pause" })
local resumeBtn = statusTab:addButton({ x = 11, y = screenH - 4, width = 8, text = "Resume" })
local cancelBtn = statusTab:addButton({ x = 20, y = screenH - 4, width = 8, text = "Cancel" })
local estopBtn = statusTab:addButton({ x = 29, y = screenH - 4, width = 8, text = "ESTOP", background = colors.red, foreground = colors.white })

pauseBtn:onClick(function() broadcastCommand(protocol.TYPES.PAUSE) end)
resumeBtn:onClick(function() broadcastCommand(protocol.TYPES.RESUME) end)
cancelBtn:onClick(function()
    confirmAction("PERMANENTLY cancel the active job for all workers?", function()
        broadcastCommand(protocol.TYPES.CANCEL)
        state.deployed = false
        state.started = false
        saveState()
    end)
end)
estopBtn:onClick(function()
    confirmAction("EMERGENCY STOP all workers immediately?", function()
        broadcastCommand(protocol.TYPES.ESTOP)
    end)
end)

----------------------------------------------------------------------
-- Homes tab
----------------------------------------------------------------------
homeTab:addLabel({
    x = 2, y = 1, width = screenW - 4, height = 2,
    text = "Select a worker below, choose its return-facing direction, "
        .. "then click Set Home. The worker reads its own GPS and refuels "
        .. "from whatever it is facing at its current position.",
})

local selectedHomeWorker = nil
local homeWorkerList = homeTab:addTable({
    x = 2, y = 4, width = math.min(screenW - 4, 44), height = 8,
    columns = {
        { title = "ID", width = 5 },
        { title = "Label", width = 14 },
        { title = "Home", width = 24 },
    },
})

local FACING_NAMES_H = { "north", "east", "south", "west" }
local FACING_BY_NAME_H = { north = 0, east = 1, south = 2, west = 3 }
local facingIdx = 1
local facingBtn = homeTab:addButton({
    x = 2, y = 13, width = 14,
    text = "Face: " .. FACING_NAMES_H[facingIdx],
})
facingBtn:onClick(function()
    facingIdx = (facingIdx % 4) + 1
    facingBtn.text = "Face: " .. FACING_NAMES_H[facingIdx]
end)

local setHomeBtn = homeTab:addButton({
    x = 17, y = 13, width = 12,
    text = "Set Home",
    background = colors.lime, foreground = colors.black,
})

local homeOutput = homeTab:addTextBox({
    x = 2, y = 15, width = screenW - 4,
    height = math.max(2, screenH - 16),
    background = colors.black, foreground = colors.white, text = "",
})

local function refreshHomeList()
    local rows = {}
    local ids = registeredWorkerIds()
    for _, id in ipairs(ids) do
        local w = state.workers[id]
        local h = w and w.home
        local htext = h
            and string.format("(%d,%d,%d) %s", h.x, h.y, h.z,
                FACING_NAMES_H[(h.facing or 0) + 1])
            or "unset"
        rows[#rows + 1] = { id, tostring(w and w.label or "?"), htext }
    end
    homeWorkerList:setData(rows)
end
refreshHomeList()

homeWorkerList:onSelect(function(_, _, row)
    local id = row and row[1]
    if not id then return end
    selectedHomeWorker = id
    homeOutput.text = ""
    logOutput(homeOutput, "Selected worker " .. id .. ".")
end)

setHomeBtn:onClick(function()
    homeOutput.text = ""
    if not selectedHomeWorker then
        logOutput(homeOutput, "Click a worker row first.")
        return
    end
    local facing = FACING_BY_NAME_H[FACING_NAMES_H[facingIdx]]
    local ok = comm:sendReliable(selectedHomeWorker, protocol.TYPES.SET_HOME,
        { facing = facing }, { maxRetries = 3, ackTimeout = 2 })
    if ok then
        logOutput(homeOutput, "SET_HOME acked by worker " .. selectedHomeWorker
            .. "; position reply arriving via STATUS...")
    else
        logOutput(homeOutput, "Worker " .. selectedHomeWorker .. " did not respond.")
    end
end)

tabs:onChange(function()
    refreshDeploySummary()
    refreshStatus()
    refreshHomeList()
    applyPendingPocketConfig()
end)

----------------------------------------------------------------------
-- Help tab
----------------------------------------------------------------------
local BOOTSTRAP_URL = "https://raw.githubusercontent.com/LeCafeBug/Quarry/main/bootstrap.lua"

local helpResetBtn = helpTab:addButton({ x = 2, y = 2, width = 14, text = "Reset Session", background = colors.red, foreground = colors.white })
local helpUpdateBtn = helpTab:addButton({ x = 17, y = 2, width = 14, text = "Update Files", background = colors.blue, foreground = colors.white })

local helpLines = {
    "QUICK SETUP",
    "1. Setup: bounds, workers, fuel, unload point (air above chest, dir down), liquid policy. Save, Validate, Partition.",
    "2. Place turtles at home blocks with coal. Homes tab: select worker, facing, Set Home.",
    "3. Deploy tab: Deploy, then Start.",
    "4. Status tab: monitor, Pause/Resume/Cancel/ESTOP.",
    "Pocket computer: run pocket.lua on wireless pocket computer to capture NW/NE/SW/SE corners and unload chest, then Upload.",
    "Reset wipes master_state and all turtle state files. Update pulls latest code from GitHub (username: LeCafeBug).",
}
local helpOutput = helpTab:addTextBox({
    x = 2, y = 5, width = screenW - 4, height = math.max(3, screenH - 6),
    background = colors.black, foreground = colors.white,
    text = table.concat(helpLines, "\n"),
})

helpResetBtn:onClick(function()
    confirmAction("Wipe master state and reset all workers?", function()
        local ids = registeredWorkerIds()
        for _, id in ipairs(ids) do
            comm:sendReliable(id, protocol.TYPES.WIPE_STATE, {}, { maxRetries = 2, ackTimeout = 1 })
        end
        for _, p in ipairs({ STATE_PATH, STATE_PATH .. ".bak", STATE_PATH .. ".tmp" }) do
            if fs.exists(p) then fs.delete(p) end
        end
        sleep(1)
        os.reboot()
    end)
end)

helpUpdateBtn:onClick(function()
    confirmAction("Download latest files from GitHub and reboot?", function()
        helpOutput.text = ""
        logOutput(helpOutput, "Updating from GitHub...")
        local ok, err = pcall(function()
            shell.run("wipeRestart")
        end)
        if not ok then
            logOutput(helpOutput, "Update failed: " .. tostring(err))
        end
    end)
end)

----------------------------------------------------------------------
-- Run
----------------------------------------------------------------------

local function statusRefreshLoop()
    while true do
        sleep(STATUS_REFRESH_SECONDS)
        refreshStatus()
        refreshDeploySummary()
        refreshHomeList()
        applyPendingPocketConfig()
    end
end

local ok, err = pcall(parallel.waitForAny, function() basalt.run() end, messageLoop, statusRefreshLoop)
if not ok then
    log:error("gui master crashed", { error = tostring(err) })
    print("Fatal error: " .. tostring(err))
end