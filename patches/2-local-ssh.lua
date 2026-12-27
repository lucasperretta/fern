local Device = require("device")
if not Device:isKobo() then return end

local InfoMessage = require("ui/widget/infomessage")
local MenuSorter = require("ui/menusorter")
local NetworkListener = require("ui/network/networklistener")
local NetworkMgr = require("ui/network/manager")
local PluginLoader = require("pluginloader")
local PluginShare = require("pluginshare")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local time = require("ui/time")
local userpatch = require("userpatch")
local _ = require("gettext")

local script = "/mnt/onboard/.adds/local-ssh/control.sh"

-- State is shared when switching between the library and a book.
local running, owns_listener, held = false, false, false
local address_now -- what the last status read said; shown as the row's value
local starting, grace_until, stopping, resume_wanted
-- The last start that didn't finish, as the SSH status row's short value
-- ("No Wi-Fi", "Not started"). Cleared by the next Start or Stop.
local failed
-- Stock gives up on Wi-Fi after 45 s (`NetworkMgr:connectivityCheck`, 180
-- tries of 0.25 s) without calling back, and a busy radio returns at once
-- without a call either. A start still waiting after this long has failed.
local WIFI_WAIT = 50
-- One control runs in the background at a time and Fern's thread never waits for it.
-- What the menu, a sleep or a lost connection asks meanwhile waits in `queued` (the last
-- ask wins) and runs when it ends, whatever its result; `reconnected` notes a connection.
local background, queued, reconnected
local function parse(result)
    if not result then return nil end
    local output, status = result:match("^(.-)\nRESULT:(%d+)\n$")
    output = output and output:gsub("%s+$", "")
    if status == "0" then return output, nil, status end
    return nil, output ~= "" and output or nil, status
end

local function control(action)
    local handle = io.popen("/bin/sh " .. script .. " " .. action .. ' 2>&1; printf "\\nRESULT:%s\\n" "$?"')
    if not handle then return nil, _("Couldn’t run the local SSH control.") end
    local result = handle:read("*a")
    handle:close()
    return parse(result)
end

-- The status check under way in the background, if any (askStatus). Whatever reads the state itself,
-- or changes it, forgets the check first: an answer from before must not count after. Without its
-- `.part` file the check has nothing to rename at its end, so no file stays behind.
local checking
local function forgetCheck()
    if not checking then return end
    os.remove(checking.path .. ".part")
    os.remove(checking.path)
    checking = nil
end

-- A start waits up to 3 s for the listener, so a restart nobody tapped runs in the
-- background and a timer reads its result: page turns and narration go on.
local runs = 0
local ended
local function runInBackground(ask)
    forgetCheck() -- its end reads the state
    runs = runs + 1
    local run = {action = ask.action, menu = ask.menu, quiet = ask.quiet}
    local path = "/tmp/local-ssh-control." .. runs
    background = run
    os.remove(path)
    os.execute(("( (/bin/sh %s %s; printf '\\nRESULT:%%s\\n' \"$?\") >%s.part 2>&1; mv %s.part %s)"
        .. " </dev/null >/dev/null 2>&1 &"):format(script, run.action, path, path, path))
    local waited = 0
    local function collect()
        local file = io.open(path)
        if not file and waited < 30 then
            waited = waited + 1
            UIManager:scheduleIn(1, collect)
            return
        end
        local result
        if file then
            result = file:read("*a")
            file:close()
            os.remove(path)
        end
        background = nil
        ended(run, parse(result))
    end
    UIManager:scheduleIn(1, collect)
end

local checkConnection
local function watch(always)
    UIManager:unschedule(checkConnection)
    if always or owns_listener then UIManager:scheduleIn(5, checkConnection) end
end

local function setHold(value)
    if held == value then return end
    held = value
    if value then
        UIManager:preventStandby()
        -- Every hold needs the poll that releases it when the client leaves.
        watch()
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

-- What the script answered: the status, and without an address who owns the listener.
local function take(address, connection, ownership)
    running = address ~= nil
    address_now = address
    if running then
        owns_listener = true
    elseif ownership then
        owns_listener = ownership == "owned"
    end
    if not running or connection == "connected" then grace_until = nil end
    setHold(running and (connection == "connected"
        or (grace_until ~= nil and UIManager:getTime() < grace_until)))
    return address
end

local function readStatus(status)
    if status then return status:match("^(%S+) (%a+)$") end
end

-- The state right now: Fern's thread waits for the script. For a tap, a start, a stop and a restart.
local function refreshStatus()
    forgetCheck()
    local address, connection = readStatus((control("status")))
    return take(address, connection, not address and control("ownership") or nil)
end

-- The checks nobody tapped for, every five seconds and when a menu is built, run in the
-- background, so pages and narration don't wait for the script. This touches the path to sleep,
-- because the hold for a client and the timers that ask for it depend on the answer: one answer is
-- awaited at a time, for up to 30 s, and one that can't be had this way is read directly.
local CHECK_LIMIT = 30
-- The firmware has no `timeout`, so the check has a session of its own and a sleep as its watchdog.
-- A check that ends stops the sleep, and nothing is left. A sleep that runs out means that something
-- hangs: Python then ends the whole session, the script, what it runs and this shell too.
-- The shell makes the `.part` file before it returns, so forgetCheck always finds it.
-- The path is that of control.sh, whatever Fern was started with.
local CHECK = [[PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
command -v setsid >/dev/null || exit 3
exec >{path}.part 2>&1 </dev/null
setsid /bin/sh -c '
    sleep {limit} >/dev/null 2>&1 & watchdog=$!
    ( /bin/sh {script} status; r=$?; printf "\nRESULT:%s\n" "$r"
      if [ "$r" != 0 ]; then /bin/sh {script} ownership; printf "\nRESULT:%s\n" "$?"; fi
      mv {path}.part {path}; kill -KILL "$watchdog" ) &
    exec >/dev/null 2>&1
    wait "$watchdog" && /usr/bin/python3 -IS -c "import os, sys; os.killpg(int(sys.argv[1]), 9)" "$$"
' &]]
local checks = os.time() -- so a new Fern doesn't use the names of the one before
local pause, resume, refreshOpenPanel

-- Once per run of Fern: why Fern waits for the script again.
local told
local function notInBackground(reason)
    if told then return end
    told = true
    logger.warn("Local SSH: the status check didn't start in the background, so Fern waits for it:", reason)
end

local function answered(check, answer)
    local status, ownership = answer:match("^(.-\nRESULT:%d+\n)(.*)$")
    local was_running, was_address, was_owned = running, address_now, owns_listener
    if not check.gave_up and not status then
        notInBackground(check.failure or "no result in its file")
        refreshStatus()
    else
        forgetCheck()
        local address, connection = readStatus((parse(status)))
        take(address, connection, (parse(ownership)))
    end
    if not owns_listener then UIManager:unschedule(checkConnection) end
    if check.pause and owns_listener then
        pause()
        -- The connection that would have restarted it came before this answer. The pause has just read the state.
        if check.reconnected then resume(true) end
    elseif check.for_menu
            and (running ~= was_running or address_now ~= was_address or owns_listener ~= was_owned) then
        refreshOpenPanel()
    end
end

local function askStatus(for_menu)
    -- Counted from the question, so the answers come at least as often as when Fern waited for them.
    watch(true)
    if checking then
        checking.for_menu = checking.for_menu or for_menu
        return
    end
    checks = checks + 1
    local check = {path = "/tmp/local-ssh-status." .. checks, asked = time.now(), for_menu = for_menu}
    -- `asked` is the real time: UIManager's is that of the last task round, which can be long ago.
    checking = check
    local function collect()
        if checking ~= check then return end
        local file = io.open(check.path)
        if file then
            local answer = file:read("*a")
            file:close()
            answered(check, answer or "")
        elseif UIManager:getTime() - check.asked < time.s(CHECK_LIMIT) then
            UIManager:scheduleIn(0.1, collect)
        else
            check.gave_up = true
            answered(check, "")
        end
    end
    local launched, _, code = os.execute((CHECK:gsub("{(%a+)}", {path = check.path, limit = CHECK_LIMIT, script = script})))
    if launched == 0 or launched == true then
        UIManager:scheduleIn(0.1, collect)
    else
        check.failure = "shell result " .. (code or (launched or -256) / 256) -- 3: no setsid
        answered(check, "")
    end
end

-- KOReader's sleep and Wi-Fi idle timers decide by the hold. One that comes due while a check runs
-- decides after its answer, as when Fern waited for the script: the check may just be finding a client.
-- It waits for that one check only, so a script that doesn't answer never holds it for long.
local waits = setmetatable({}, {__mode = "k"})
local function decidesLater(timer, task, ...)
    local waits_for = waits[timer]
    waits[timer] = nil
    if held or not task or not checking or (waits_for and waits_for ~= checking) then return false end
    waits[timer] = checking
    UIManager:scheduleIn(0.1, task, ...)
    return true
end

local scheduleActivityCheck = NetworkListener._scheduleActivityCheck
function NetworkListener:_scheduleActivityCheck()
    if decidesLater(NetworkListener, NetworkListener._scheduleActivityCheck) then
        NetworkListener._activity_check_scheduled = true -- so stock's unschedule finds it
        return
    end
    return scheduleActivityCheck(self)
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
        if decidesLater(self, self.task, ...) then return end
        if not held then return schedule(self, ...) end
        -- Scope the flag to the stock timer call. KeepAlive and AutoTurn still own their settings.
        local previous = PluginShare.pause_auto_suspend
        PluginShare.pause_auto_suspend = true
        local ok, err = pcall(schedule, self, ...)
        PluginShare.pause_auto_suspend = previous
        if not ok then error(err, 0) end
    end
end)

function checkConnection() askStatus() end

-- Confirmations and status answers close after 4 s. An error (`failed`)
-- stays until the next tap or key, so it can still be read after a look away.
local function inform(text, failed)
    -- An error waits for a tap and shows the one × (fern_close; U3).
    UIManager:show(InfoMessage:new{ text = text, timeout = not failed and 4 or nil, fern_close = failed or nil })
end

-- A success from the Tools rows shows nothing: the rows stay open and
-- redraw (keep_menu_open), and they show the state: Start dims, Stop
-- lights, the SSH status row's value is the address (or Starting…, Off),
-- and the SSH access row one level up has the check and the address (R17,
-- K2). A Start outside the menu shows a status bar sign with the address
-- available on tap. A successful Stop clears the sign quietly.
local function shown(menu)
    if not menu then return false end
    -- Fern shows a container around the panel; stock callbacks may get the menu itself.
    return UIManager:isWidgetShown(menu.show_parent or menu)
end

local function signalStart(message)
    local Sign = package.loaded.kobo_status_sign
    if type(Sign) == "table" and Sign.show then
        local ok = pcall(Sign.show, { kind = "ssh-on", text = _("SSH on"), detail = message })
        if ok then return end
    end
    inform(message)
end

local function clearStartSign()
    local Sign = package.loaded.kobo_status_sign
    if type(Sign) == "table" and Sign.clear then
        pcall(Sign.clear, "ssh-on")
    end
end

local function start(menu)
    if starting then return end
    local request = {}
    starting = request
    failed = nil
    local function connected()
        if starting ~= request then return end
        starting = nil
        if background then
            forgetCheck()
            queued = {action = "start", menu = menu}
            return
        end
        local message, err = control("start")
        if message then
            owns_listener = true
            resume_wanted = nil
            grace_until = UIManager:getTime() + time.s(90)
        else
            failed = _("Not started")
        end
        refreshStatus()
        watch()
        local visible = shown(menu)
        if visible then menu:updateItems() end
        if message == nil then
            inform(err or _("Couldn’t start local SSH."), true)
        elseif not visible then
            signalStart(message)
        end
    end
    if NetworkMgr:isWifiOn() and NetworkMgr:isConnected() then
        connected()
    else
        local previous = NetworkMgr.fern_wifi_wait_cancel
        NetworkMgr.fern_wifi_wait_cancel = function()
            if starting ~= request then return end
            starting = nil
            if shown(menu) then menu:updateItems() end
        end
        local ok, waiting = pcall(NetworkMgr.turnOnWifiAndWaitForConnection, NetworkMgr, connected)
        NetworkMgr.fern_wifi_wait_cancel = previous
        if not ok then
            starting = nil
            error(waiting, 0)
        end
        if waiting == false then
            starting = nil
            failed = _("No Wi-Fi")
            -- In the menu the row's value says it (U9); elsewhere the
            -- instruction stays until tapped.
            if shown(menu) then
                menu:updateItems()
            else
                inform(_("Connect the Kobo to Wi-Fi, then start SSH again."), true)
            end
        else
            -- The status row says "Starting…" while Wi-Fi comes up.
            if shown(menu) then menu:updateItems() end
            -- Wi-Fi never came up: the row says so and Start lights again.
            -- Stock has already shown its own Wi-Fi failure, so no popup;
            -- the redraw is the menu's own rows, only while it is open.
            UIManager:scheduleIn(WIFI_WAIT, function()
                if starting ~= request then return end
                starting = nil
                failed = _("No Wi-Fi")
                if shown(menu) then menu:updateItems() end
            end)
        end
    end
end

local quit = UIManager.quit
-- "pause" stops without counting as a Stop, so the access can come back.
local function stop(menu, quiet, action)
    if stopping then return false end
    action = action or "stop"
    starting = nil
    failed = nil
    if action ~= "pause" then resume_wanted = nil end
    if background then
        forgetCheck()
        queued = {action = action, menu = menu, quiet = quiet}
        return true
    end
    stopping = true
    local message, err = control(action)
    stopping = nil
    grace_until = nil
    refreshStatus()
    watch()
    local visible = shown(menu)
    if visible then menu:updateItems() end
    if message then
        clearStartSign()
    elseif not quiet then
        inform(err or _("Couldn’t stop local SSH."), true)
    end
    return message ~= nil, err
end

local function pendingStart()
    if starting then return true end
    if queued then return queued.action == "start" end
    return background and (background.action == "start" or background.action == "resume")
end

function refreshOpenPanel()
    UIManager:broadcastEvent(Event:new("FernSSHStatusChanged"))
end

-- Use the same service controls in the reader and library Tools tabs.
local function sshMenu()
    return {
        id = "ssh",
        text = _("SSH access"),
        checked_func = function() return running end,
        -- No shell call while painting: the 5 s status check keeps it current.
        mandatory_func = function() return running and address_now or nil end,
        sub_item_table = {
            fern_ssh = true,
            { text = _("Start SSH"), keep_menu_open = true,
                enabled_func = function() return not running and not starting end, callback = start },
            { text = _("Stop SSH"), keep_menu_open = true,
                enabled_func = function() return running or owns_listener or resume_wanted == true
                    or pendingStart() == true end,
                callback = function(menu) stop(menu) end },
            {
                text = _("SSH status"),
                keep_menu_open = true,
                -- The state as the row's value; no shell call while painting.
                mandatory_func = function()
                    if running and address_now then return address_now end
                    if pendingStart() then return _("Starting…") end
                    if owns_listener then return _("No address") end
                    if failed then return failed end
                    if resume_wanted then return _("Resume pending") end
                    return _("Off")
                end,
                -- A tap reads the state now. In the menu the row's value
                -- answers; the one instruction (no address) still shows.
                callback = function(menu)
                    local address = refreshStatus()
                    watch()
                    if shown(menu) then
                        menu:updateItems()
                        if not address and owns_listener then
                            inform(_("No Wi-Fi address. Stop SSH, then start it."))
                        end
                        return
                    end
                    inform(address and (_("SSH is on at ") .. address)
                        or (owns_listener and _("No Wi-Fi address. Stop SSH, then start it.")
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
            pcall(askStatus, true)
            logger.info("Local SSH: added SSH access to Tools", prefix)
            return tabs
        end
    end
    logger.warn("Local SSH: Tools tab missing", prefix)
    return tabs
end

-- The listener is bound to one address, so sleep and a lost connection stop it.
-- If it was on, it starts again at the next connection, at the address that brings.
function pause()
    local heading = queued and queued.action or background and background.action
    if heading then
        forgetCheck() -- that control ends with a fresh one
        -- During a control, an access on its way on stops when that control ends.
        if heading ~= "start" and heading ~= "resume" then return end
    elseif not owns_listener then
        -- The way to sleep doesn't wait for a check: if it finds a listener, its answer stops that.
        if checking then checking.pause, checking.reconnected = true, nil end
        return
    end
    stop(nil, true, "pause")
    resume_wanted, reconnected = true, nil
    refreshOpenPanel()
    logger.info("Local SSH: stopped for sleep or a lost connection; restarts on reconnect")
end

function resume(just_read)
    if not resume_wanted or starting or stopping then return end
    if background then reconnected = true; return end
    reconnected = nil
    if not (NetworkMgr:isWifiOn() and NetworkMgr:isConnected()) then return end
    if not just_read then refreshStatus() end
    if running then
        resume_wanted = nil
        refreshOpenPanel()
        return
    end
    -- The script refuses after a Stop made anywhere (in Fern or from outside it) and first
    -- stops a listener left at an earlier address.
    runInBackground({action = "resume"})
    refreshOpenPanel()
end

function ended(run, message, err, status)
    local starts = run.action == "start" or run.action == "resume"
    if message and starts then owns_listener = true end
    if message and not starts then clearStartSign() end
    local ask = queued
    queued = nil
    if ask then
        runInBackground(ask)
        refreshOpenPanel()
        return
    end
    if message and starts then grace_until = UIManager:getTime() + time.s(90) end
    local address = refreshStatus()
    watch()
    if run.action == "resume" then
        -- Wanted until the access answers, so a failure is tried again at the next connection.
        if address or status == "3" then resume_wanted = nil end
        logger.info("Local SSH: restart after reconnecting", message and "done" or "failed:",
            ((err or "no result"):gsub("%d+%.%d+%.%d+%.%d+", "<address>")))
    elseif run.action == "start" and message then
        resume_wanted = nil
    end
    if run.action == "start" and not message then failed = _("Not started") end
    -- After a queued action, refresh the open rows. A Start outside the menu
    -- shows a sign, and an error stays until tapped.
    local visible = shown(run.menu)
    if visible then run.menu:updateItems() else refreshOpenPanel() end
    if run.action == "start" or (run.action == "stop" and not run.quiet) then
        local on = run.action == "start"
        if message == nil then
            inform(err or (on and _("Couldn’t start local SSH.") or _("Couldn’t stop local SSH.")), true)
        elseif on and not visible then
            signalStart(message)
        end
    end
    if resume_wanted and reconnected then UIManager:nextTick(resume) end
end

local onSuspend = NetworkListener.onSuspend
function NetworkListener:onSuspend(...)
    starting = nil
    pause()
    return onSuspend(self, ...)
end

local onNetworkDisconnected = NetworkListener.onNetworkDisconnected
function NetworkListener:onNetworkDisconnected(...)
    pause()
    return onNetworkDisconnected(self, ...)
end

local onNetworkConnected = NetworkListener.onNetworkConnected
function NetworkListener:onNetworkConnected(...)
    -- After the other listeners: starting takes about a second.
    if resume_wanted then UIManager:nextTick(resume) end
    if checking and checking.pause then checking.reconnected = true end
    return onNetworkConnected(self, ...)
end

userpatch.registerPatchPluginFunc("SSH", function(plugin)
    -- Keep the stock dispatcher action pointed at the same service if present.
    function plugin:isRunning() return running end
    function plugin:start() start() end
    function plugin:stop() return stop() end
    function plugin:stopPlugin() return stop(nil, true) end
end)

-- Development tooling that is not shipped restarts Fern by itself and sets this flag just
-- before. Across such a restart (exit code 85: the launch script starts a new Fern and leaves
-- Wi-Fi as it is) the listener stays up and the next Fern adopts it, so the computer keeps its
-- way in. Nothing in Fern sets the flag: every other exit and restart stops the owned listener.
local function keptAcrossRestart(self, exit_code)
    return PluginShare.local_ssh_keep_on_restart == true and (exit_code or rawget(self, "_exit_code")) == 85
end

function UIManager:quit(exit_code, ...)
    local leaving = exit_code ~= false and not self._fern_test_closing_start_box
    if leaving and not keptAcrossRestart(self, exit_code) then
        if background then
            -- Fern doesn't wait for the control in progress: the script's Stop waits for it.
            resume_wanted, queued = nil, nil
            os.execute(("/bin/sh %s stop </dev/null >/dev/null 2>&1 &"):format(script))
        else
            -- A menu's check may be about to find a listener, and no answer comes after this.
            if checking and not owns_listener then refreshStatus() end
            if owns_listener or starting then stop(nil, true) end
        end
    end
    if leaving then forgetCheck() end
    return quit(self, exit_code, ...)
end

-- Adopt the existing listener after an application restart, if it is live.
refreshStatus()
watch()
logger.info("Local SSH: Tools menu hook loaded")
