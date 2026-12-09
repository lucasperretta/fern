local Device = require("device")
if not Device:isKobo() then return end

local InfoMessage = require("ui/widget/infomessage")
local MenuSorter = require("ui/menusorter")
local NetworkListener = require("ui/network/networklistener")
local NetworkMgr = require("ui/network/manager")
local PluginLoader = require("pluginloader")
local PluginShare = require("pluginshare")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local time = require("ui/time")
local userpatch = require("userpatch")
local _ = require("gettext")

local script = "/mnt/onboard/.adds/local-ssh/control.sh"

-- State is shared when switching between the library and a book.
local running, owns_listener, held = false, false, false
local starting, grace_until, stopping
local function control(action)
    local handle = io.popen("/bin/sh " .. script .. " " .. action .. ' 2>&1; printf "\\nRESULT:%s\\n" "$?"')
    if not handle then return nil, _("Could not run the local SSH control.") end
    local result = handle:read("*a")
    handle:close()
    if not result then return nil end
    local output, status = result:match("^(.-)\nRESULT:(%d+)\n$")
    output = output and output:gsub("%s+$", "")
    if status == "0" then return output end
    return nil, output ~= "" and output or nil
end

local function setHold(value)
    if held == value then return end
    held = value
    if value then
        UIManager:preventStandby()
    else
        UIManager:allowStandby()
        local timer = PluginLoader:getPluginInstance("autosuspend")
        if timer and timer.task and not timer.going_to_suspend and not Device.screen_saver_mode then
            timer:onInputEvent()
            timer:_unschedule()
            timer:_start()
        end
        if not Device.screen_saver_mode and (G_reader_settings:isTrue("auto_disable_wifi")
                    or NetworkListener._activity_check_scheduled)
                and NetworkMgr:isWifiOn() and NetworkMgr:getNetworkInterfaceName() then
            NetworkListener:_unscheduleActivityCheck()
            NetworkListener:_scheduleActivityCheck()
        end
        logger.info("Local SSH: keep-awake released; normal sleep timer restored")
    end
end

local function refreshStatus()
    local status = control("status")
    local address, connection
    if status then address, connection = status:match("^(%S+) (%a+)$") end
    running = address ~= nil
    if running then
        owns_listener = true
    else
        local ownership = control("ownership")
        if ownership then owns_listener = ownership == "owned" end
    end
    if not running or connection == "connected" then grace_until = nil end
    setHold(running and (connection == "connected"
        or (grace_until ~= nil and UIManager:getTime() < grace_until)))
    return address
end

-- A nil sample means the stock idle timer can't conclude the network is idle.
local getTxPackets = NetworkListener._getTxPackets
function NetworkListener:_getTxPackets()
    if held then return nil end
    return getTxPackets(self)
end

local afterWifiAction = NetworkMgr.afterWifiAction
function NetworkMgr:afterWifiAction(callback)
    if held and self:getBeforeActionFlag() then
        self:clearBeforeActionFlag()
        if callback then callback() end
        return
    end
    return afterWifiAction(self, callback)
end

userpatch.registerPatchPluginFunc("autosuspend", function(plugin)
    if plugin._local_ssh_suspend_patch then return end
    plugin._local_ssh_suspend_patch = true
    local schedule = plugin._schedule
    function plugin:_schedule(...)
        if not held then return schedule(self, ...) end
        -- Scope the flag to the stock timer call. KeepAlive and AutoTurn still own their settings.
        local previous = PluginShare.pause_auto_suspend
        PluginShare.pause_auto_suspend = true
        local ok, err = pcall(schedule, self, ...)
        PluginShare.pause_auto_suspend = previous
        if not ok then error(err, 0) end
    end
end)

local function checkConnection()
    refreshStatus()
    if owns_listener then UIManager:scheduleIn(5, checkConnection) end
end

local function watch()
    UIManager:unschedule(checkConnection)
    if owns_listener then UIManager:scheduleIn(5, checkConnection) end
end

local function inform(text)
    UIManager:show(InfoMessage:new{ text = text, timeout = 4 })
end

local function start(menu)
    if starting then return end
    local request = {}
    starting = request
    local function connected()
        if starting ~= request then return end
        starting = nil
        local message, err = control("start")
        if message then
            owns_listener = true
            grace_until = UIManager:getTime() + time.s(90)
        end
        refreshStatus()
        watch()
        if menu and UIManager:isWidgetShown(menu) then menu:updateItems() end
        inform(message or err or _("Could not start local SSH."))
    end
    if NetworkMgr:isWifiOn() and NetworkMgr:isConnected() then
        connected()
    else
        if NetworkMgr:turnOnWifiAndWaitForConnection(connected) == false then
            starting = nil
            inform(_("Connect the Kobo to Wi-Fi, then start SSH again."))
        else
            UIManager:scheduleIn(60, function()
                if starting == request then starting = nil end
            end)
        end
    end
end

local quit = UIManager.quit
local function stop(menu, quiet)
    if stopping then return false end
    stopping = true
    starting = nil
    local message, err = control("stop")
    stopping = nil
    grace_until = nil
    refreshStatus()
    watch()
    if menu and UIManager:isWidgetShown(menu) then menu:updateItems() end
    if not quiet then inform(message or err or _("Could not stop local SSH.")) end
    return message ~= nil, err
end

-- Use the same service controls in the reader and library Tools tabs.
local function sshMenu()
    return {
        id = "ssh",
        text = _("SSH access"),
        checked_func = function() return running end,
        sub_item_table = {
            { text = _("Start SSH"), enabled_func = function() return not running end, callback = start },
            { text = _("Stop SSH"), callback = function(menu) stop(menu) end },
            {
                text = _("SSH status"),
                callback = function()
                    local address = refreshStatus()
                    watch()
                    inform(address and (_("SSH is on at ") .. address)
                        or (owns_listener and _("SSH has no Wi-Fi address. Tap Stop before restarting it.")
                            or _("SSH is off.")))
                end,
            },
        },
    }
end

local mergeAndSort = MenuSorter.mergeAndSort
function MenuSorter:mergeAndSort(prefix, items, order)
    if prefix ~= "reader" and prefix ~= "filemanager" then
        return mergeAndSort(self, prefix, items, order)
    end
    -- Replace the stock row after sorting so menu order files cannot relocate it.
    items.ssh = nil
    local tabs = mergeAndSort(self, prefix, items, order)
    for _, tab in ipairs(tabs) do
        if tab.id == "tools" then
            table.insert(tab, 1, sshMenu())
            if pcall(refreshStatus) then watch() end
            logger.info("Local SSH: added SSH access to Tools", prefix)
            return tabs
        end
    end
    logger.warn("Local SSH: Tools tab missing", prefix)
    return tabs
end

local onSuspend = NetworkListener.onSuspend
function NetworkListener:onSuspend(...)
    starting = nil
    if owns_listener then stop(nil, true) end
    return onSuspend(self, ...)
end

local onNetworkDisconnected = NetworkListener.onNetworkDisconnected
function NetworkListener:onNetworkDisconnected(...)
    if owns_listener then stop(nil, true) end
    return onNetworkDisconnected(self, ...)
end

userpatch.registerPatchPluginFunc("SSH", function(plugin)
    -- Keep the stock dispatcher action pointed at the same service if present.
    function plugin:isRunning() return running end
    function plugin:start() start() end
    function plugin:stop() return stop() end
    function plugin:stopPlugin() return stop(nil, true) end
end)

function UIManager:quit(exit_code, ...)
    if exit_code ~= false and (owns_listener or starting) then stop(nil, true) end
    return quit(self, exit_code, ...)
end

-- Adopt the existing listener after an application restart, if it is live.
refreshStatus()
watch()
logger.info("Local SSH: Tools menu hook loaded")
