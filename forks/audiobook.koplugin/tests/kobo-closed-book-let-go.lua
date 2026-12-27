-- run-host:
-- covers: forks/audiobook.koplugin/*.lua
-- tier: read-along
-- rounds: checkout installed
-- Audiobook Read-Along lets go of a book or a Home that closed: none of its tasks is left in KOReader's queue, and
-- its plugin can be collected.
--
-- On the Kobo, every opened book and every Home stayed in memory, some 10 MB for each round, until the Kobo stopped
-- answering: the timer for Audiobookshelf set itself again every minute, also after its book or Home had closed.
--
-- Checked here: many books and Homes, opened and closed, leave nothing behind; one such timer runs at any time, once a
-- minute, and does what it did, also after sleep and after a change of its settings; it ends too when the close comes
-- in the middle of its work; and the cleanup of old caches, a minute after a start, is left to the next start.
--
-- A new timer that a start sets going and no close ends fails here, whatever its name. One that only a tap, a menu or
-- narration starts does not: this test does none of these.
--
-- What is real: main.lua and the modules it loads at a start. The clock, the queue and KOReader are stand-ins.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
-- A folder of links to the plugin's files: the plugin writes its debug.log beside them.
local root = T.folder() .. "/audiobook.koplugin"
assert(os.execute(("mkdir '%s' && ln -s '%s'/*.lua '%s'/"):format(root, T.plugin(), root)) == 0)
local clock, queue = 0, {}
local UIManager = { _audiobook_pactl_cleaned = true }
function UIManager:scheduleIn(seconds, action) queue[#queue + 1] = { at = clock + seconds, action = action } end
function UIManager:nextTick(action) self:scheduleIn(0, action) end
function UIManager:unschedule(action)
    for i = #queue, 1, -1 do if queue[i].action == action then table.remove(queue, i) end end
end
local function pass(seconds)
    local stop = clock + seconds
    while true do
        table.sort(queue, function(a, b) return a.at < b.at end)
        if not queue[1] or queue[1].at > stop then break end
        local task = table.remove(queue, 1)
        clock = math.max(clock, task.at)
        local ok, err = pcall(task.action)
        T.check(ok, "a task failed: " .. tostring(err))
    end
    clock = stop
end
os.execute = function() return 0 end -- luacheck: ignore
io.popen = function() return { read = function() return "0" end, lines = function() return function() end end, close = function() end } end -- luacheck: ignore
local anything
anything = setmetatable({}, { __index = function() return anything end, __call = function() return anything end })
local function no() return false end
local modules = {
    device = setmetatable({ isAndroid = no, isKindle = no, isPocketBook = no, isKobo = no }, { __index = function() return anything end }),
    logger = setmetatable({}, { __index = function() return function() end end }),
    ["ui/uimanager"] = UIManager,
    ["libs/libkoreader-lfs"] = { dir = function() return function() end end, attributes = function() end },
    ["ui/widget/container/widgetcontainer"] = { extend = function(self, t) return setmetatable(t or {}, { __index = self }) end },
    audiobook_gettext = function(s) return s end,
}
local real_require = require
require = function(name) -- luacheck: ignore
    if modules[name] then return modules[name] end
    if name == "ffi" or name == "bit" then return real_require(name) end
    return anything
end
package.loaded.audiobook_pausedsleep, package.loaded.audiobook_lockscreen = {}, {}
local app = dofile(root .. "/main.lua")
local settings, cleanups = {}, 0
app.getSetting = function(_, key, default)
    if settings[key] ~= nil then return settings[key] end
    return default
end
app.setSetting = function() end
app._savePosition = function() end
app._cleanupCaches = function() cleanups = cleanups + 1 end

local live = setmetatable({}, { __mode = "k" })
local sent, recorded, during = 0, {}, nil
local function open(document)
    local ui = { document = document, menu = { registerToMainMenu = function() end } }
    local plugin = setmetatable({ path = root, ui = ui }, { __index = app })
    app.init(plugin)
    T.check(plugin._abs_sync, "the Audiobookshelf part did not load, so this test shows nothing")
    T.check(plugin.media_sync, "the player did not load: " .. tostring(plugin._media_modules_error))
    -- What the timer does once a minute, seen from outside.
    plugin._abs_sync.flush = function()
        sent = sent + 1
        if during then during(plugin) end
    end
    plugin._abs_sync.recordProgress = function(_, item, _, position) recorded[#recorded + 1] = item .. "@" .. position end
    live[plugin] = true
    return plugin
end
local function close(plugin)
    if plugin.ui.document then app.onCloseDocument(plugin) end
    app.onCloseWidget(plugin)
end
local BOOK = { file = "book.epub" }
local function sentIn(seconds)
    sent = 0
    pass(seconds)
    return sent
end

-- 1. Many rounds: nothing is left, and nothing holds a closed one.
for _ = 1, 20 do
    for _, document in ipairs{ BOOK, false } do
        local plugin = open(document or nil)
        pass(20)
        close(plugin)
    end
end
T.eq(#queue, 0, "tasks of closed books and Homes in the queue right after the last close")
pass(120)
T.eq(#queue, 0, "tasks of closed books and Homes in the queue two minutes later")
collectgarbage() collectgarbage()
local held = 0
for _ in pairs(live) do held = held + 1 end
T.check(held <= 1, held .. " of 40 closed plugins are still held") -- the last one may still be in a register

-- 2. The cleanup of old caches: not after a close, once a minute after the start of one that stays open.
T.eq(cleanups, 0, "cleanups by books and Homes that closed after 20 seconds")
local home = open(nil)
pass(59)
T.eq(cleanups, 0, "cleanups in the first 59 seconds")
pass(300)
T.eq(cleanups, 1, "cleanups while one Home stays open")

-- 3. The timer: without an account it sends nothing; it reads the account each time.
T.eq(sentIn(60), 0, "sent without an Audiobookshelf account")
settings.abs_server_url, settings.abs_api_token = "https://books.example", "token"
T.eq(sentIn(300), 5, "sent in five minutes, once the account is set")
settings.abs_api_token = ""
T.eq(sentIn(300), 0, "sent in five minutes after the account is removed")
settings.abs_api_token = "token"
T.eq(sentIn(60), 1, "sent in a minute after the account is set again")
-- After sleep the task that fell due runs once, and the next one a minute later.
clock = clock + 3600
T.eq(sentIn(1), 1, "sent on wake after an hour of sleep")
T.eq(sentIn(300), 5, "sent in the five minutes after the wake")
-- A second start in the same Home adds no second timer.
app._startAbsSyncTimer(home)
T.eq(sentIn(300), 5, "sent in five minutes after a second start")
close(home)
T.eq(sentIn(300), 0, "sent in five minutes after Home closed")

-- 4. A book after a Home, many times: still one timer.
for _ = 1, 5 do
    close(open(nil))
    local book = open(BOOK)
    T.eq(sentIn(180), 3, "sent in three minutes in a book opened from Home")
    close(book)
end

-- 5. An Audiobookshelf recording that plays: its place is recorded each minute, until the close.
local book = open(BOOK)
local player, place = book.media_sync, 100
book.media_sync = { _abs_item_id = "item", isPlaying = function() return true end, isPaused = no,
    media_engine = { current_path = "one.mp3", getPosition = function() place = place + 60 return place end } }
book._absGlobalPlaybackPos = function(_, position) return position end
pass(120)
T.eq(table.concat(recorded, " "), "item@160 item@220", "recorded in two minutes")
book.media_sync = player
close(book)
pass(120)
T.eq(#recorded, 2, "places recorded after the close")

-- 6. The book closes in the middle of the timer's work.
book = open(BOOK)
during = close
T.eq(sentIn(60), 1, "sent in the minute of the close")
during = nil
T.eq(#queue, 0, "tasks left when the close came in the middle of the timer's work")
T.finish()
