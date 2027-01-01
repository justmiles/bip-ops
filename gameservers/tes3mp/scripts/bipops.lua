-- BipOps server script for TES3MP (CoreScripts 0.8.1). Loaded from customScripts.lua, which
-- start.sh writes at every launch. It never runs anything a player sends.
--
-- 1. Settings: start.sh writes /tmp/tes3mp/bipops-settings.json (JSON encoder, never Lua
--    source). Each value is checked for its type and range here and copied into `config`
--    before the server initialises, so no setting can add code.
-- 2. Status: every 5 s (and on each connect/disconnect) /tmp/tes3mp/status.json gets the
--    number of connected players. start.sh turns it into the ready and player count lines.
-- 3. Save on stop: on OnServerExit (SIGTERM included) every logged-in player, every loaded
--    cell, the record stores and the world are written to disk.
-- 4. Owner claim: "/bipopsadmin" opens a password dialog. The game client hashes what is
--    typed before sending it, so the password never reaches the server or its log in plain
--    text. A match with the hash start.sh stored makes the player the server owner (rank 3).

local dkjson = require("dkjson")

local RUN_DIR = "/tmp/tes3mp"
local SETTINGS_FILE = RUN_DIR .. "/bipops-settings.json"
local STATUS_FILE = RUN_DIR .. "/status.json"
local ADMIN_GUI_ID = 31337
local MAX_ADMIN_ATTEMPTS = 3
-- CoreScripts lets a connection guess an account password without limit until its 60 s login
-- time runs out (over 1,000 guesses in 30 s in a test). After this many wrong tries the
-- connection is kicked.
local MAX_LOGIN_ATTEMPTS = 5

local bipops = {}
local adminHash = nil
local adminAttempts = {}
local loginAttempts = {}

local function log(message)
    tes3mp.LogMessage(enumerations.log.INFO, "[BipOps] " .. message)
end

local function readSettings()
    local file = io.open(SETTINGS_FILE, "r")
    if file == nil then
        log("No settings file; using the defaults")
        return {}
    end
    local text = file:read("*a")
    file:close()
    local data = dkjson.decode(text)
    if type(data) ~= "table" then
        log("Settings file unreadable; using the defaults")
        return {}
    end
    return data
end

local function setBool(settings, key, configKey)
    if type(settings[key]) == "boolean" then
        config[configKey] = settings[key]
    end
end

local function setInt(settings, key, configKey, low, high)
    local value = settings[key]
    if type(value) == "number" and value == math.floor(value) and value >= low and value <= high then
        config[configKey] = value
    end
end

local settings = readSettings()
setInt(settings, "difficulty", "difficulty", -100, 100)
setInt(settings, "maxClientsPerIP", "maxClientsPerIP", 1, 64)
setBool(settings, "allowConsole", "allowConsole")
setBool(settings, "allowBedRest", "allowBedRest")
setBool(settings, "allowWildernessRest", "allowWildernessRest")
setBool(settings, "allowWait", "allowWait")
setBool(settings, "passTimeWhenEmpty", "passTimeWhenEmpty")
setBool(settings, "enforceDataFiles", "enforceDataFiles")
if type(settings.adminHash) == "string" and settings.adminHash:match("^[0-9a-f]+$") and #settings.adminHash == 64 then
    adminHash = settings.adminHash
end

-- The world folder is the only place the game reads from or writes to. Only the stock JSON
-- storage is used (no SQL).
config.databaseType = "json"

-- Players that passed the server password and data file checks (OnPlayerConnect), logged in
-- or still at the login dialog. Tracked here because CoreScripts keeps a Players entry for
-- someone who leaves before logging in.
local connected = {}

local function countPlayers()
    local count = 0
    for _ in pairs(connected) do
        count = count + 1
    end
    return count
end

local function writeStatus()
    local tmp = STATUS_FILE .. ".tmp"
    local file = io.open(tmp, "w")
    if file == nil then
        return
    end
    file:write(dkjson.encode({ players = countPlayers(), time = os.time() }))
    file:close()
    os.rename(tmp, STATUS_FILE)
end

function BipOpsStatusTimer()
    writeStatus()
    tes3mp.RestartTimer(bipops.statusTimer, time.seconds(5))
end

customEventHooks.registerHandler("OnServerPostInit", function(eventStatus)
    -- Wrap the engine's connect and disconnect callbacks (globals in serverCore.lua, defined
    -- after this script is loaded) so every connection is counted, logged in or not.
    local stockConnect = OnPlayerConnect
    local stockDisconnect = OnPlayerDisconnect
    OnPlayerConnect = function(pid, ...)
        connected[pid] = true
        adminAttempts[pid] = nil
        loginAttempts[pid] = nil
        writeStatus()
        return stockConnect(pid, ...)
    end
    OnPlayerDisconnect = function(pid, ...)
        connected[pid] = nil
        adminAttempts[pid] = nil
        loginAttempts[pid] = nil
        writeStatus()
        return stockDisconnect(pid, ...)
    end
    -- A kick closes the connection without calling OnPlayerDisconnect when it happens inside
    -- OnPlayerConnect (bad name, banned name), so a kicked player stops counting right away.
    local stockKick = tes3mp.Kick
    tes3mp.Kick = function(pid, ...)
        connected[pid] = nil
        loginAttempts[pid] = nil
        local result = stockKick(pid, ...)
        writeStatus()
        return result
    end
    bipops.statusTimer = tes3mp.CreateTimer("BipOpsStatusTimer", time.seconds(5))
    tes3mp.StartTimer(bipops.statusTimer)
    writeStatus()
    log("Settings applied: difficulty " .. tostring(config.difficulty) ..
        ", console " .. tostring(config.allowConsole) ..
        ", bed rest " .. tostring(config.allowBedRest) ..
        ", wilderness rest " .. tostring(config.allowWildernessRest) ..
        ", wait " .. tostring(config.allowWait) ..
        ", pass time when empty " .. tostring(config.passTimeWhenEmpty) ..
        ", shared journal " .. tostring(config.shareJournal) ..
        ", shared faction ranks " .. tostring(config.shareFactionRanks) ..
        ", shared topics " .. tostring(config.shareTopics) ..
        ", data file check " .. tostring(config.enforceDataFiles) ..
        ", clients per IP " .. tostring(config.maxClientsPerIP) ..
        ", owner claim " .. (adminHash ~= nil and "on" or "off"))
end)

local function saveAll()
    local saved = 0
    for pid, player in pairs(Players) do
        if player ~= nil and player:IsLoggedIn() then
            player:SaveToDrive()
            saved = saved + 1
        end
    end
    local cells = 0
    for _, cell in pairs(LoadedCells) do
        if cell ~= nil then
            cell:SaveToDrive()
            cells = cells + 1
        end
    end
    for _, store in pairs(RecordStores) do
        if store ~= nil then
            store:SaveToDrive()
        end
    end
    if WorldInstance ~= nil then
        WorldInstance:SaveToDrive()
    end
    log("Saved " .. saved .. " player(s), " .. cells .. " loaded cell(s), the record stores and the world")
end

customEventHooks.registerHandler("OnServerExit", function(eventStatus)
    local ok, err = pcall(saveAll)
    if not ok then
        tes3mp.LogMessage(enumerations.log.ERROR, "[BipOps] Save on exit failed: " .. tostring(err))
    end
end)

customCommandHooks.registerCommand("bipopsadmin", function(pid, cmd)
    if adminHash == nil then
        tes3mp.SendMessage(pid, "The server owner has not set an admin password.\n", false)
        return
    end
    if Players[pid]:IsServerOwner() then
        tes3mp.SendMessage(pid, "You are already the owner of this server.\n", false)
        return
    end
    if (adminAttempts[pid] or 0) >= MAX_ADMIN_ATTEMPTS then
        tes3mp.SendMessage(pid, "Too many wrong admin passwords. Reconnect to try again.\n", false)
        return
    end
    tes3mp.PasswordDialog(pid, ADMIN_GUI_ID, "Enter the server's admin password:", "")
end)

customEventHooks.registerValidator("OnGUIAction", function(eventStatus, pid, idGui, data)
    if idGui == guiHelper.ID.LOGIN and Players[pid] ~= nil and not Players[pid]:IsLoggedIn() then
        loginAttempts[pid] = (loginAttempts[pid] or 0) + 1
        if loginAttempts[pid] > MAX_LOGIN_ATTEMPTS then
            log(logicHandler.GetChatName(pid) .. " was kicked after " .. MAX_LOGIN_ATTEMPTS .. " wrong passwords")
            tes3mp.SendMessage(pid, "Too many wrong passwords.\n", false)
            tes3mp.Kick(pid)
            return customEventHooks.makeEventStatus(false, false)
        end
        return
    end
    if idGui ~= ADMIN_GUI_ID then
        return
    end
    if adminHash ~= nil and Players[pid] ~= nil and Players[pid]:IsLoggedIn() and
        (adminAttempts[pid] or 0) < MAX_ADMIN_ATTEMPTS then
        if data == adminHash then
            Players[pid].data.settings.staffRank = 3
            Players[pid]:QuicksaveToDrive()
            adminAttempts[pid] = nil
            log(logicHandler.GetChatName(pid) .. " claimed server owner with the admin password")
            tes3mp.SendMessage(pid, "You are now the owner of this server.\n", false)
        else
            adminAttempts[pid] = (adminAttempts[pid] or 0) + 1
            log(logicHandler.GetChatName(pid) .. " entered a wrong admin password")
            tes3mp.SendMessage(pid, "Wrong admin password.\n", false)
        end
    end
    return customEventHooks.makeEventStatus(false, false)
end)

return bipops
