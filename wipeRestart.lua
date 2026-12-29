-- wipeRestart.lua — deletes all known Quarry files, then re-runs bootstrap.
-- Does NOT delete self 

local QParths = {
    "lib",

    "worker.lua",
    "master.lua",
    "pocket.lua",
    "startup.lua",

    "log.txt", 
    "log.bak", 
    "state",
    "state.bak",
    "master_state",
    "master_state.bak",

    "basalt.lua",

    "bootstrap.lua",
    "manifest.lua",
}

for _, path in ipairs(QParths) do
    if fs.exists(path) then
        local ok, err = pcall(fs.delete, path)
        if not ok then
            print("Failed to delete " .. path .. ": " .. tostring(err))
        end
    end
end

local url = "https://raw.githubusercontent.com/LeCafeBug/Quarry/main/bootstrap.lua?cb="
    .. ("%x"):format(math.random(2^30))

shell.run("wget", "run", url)