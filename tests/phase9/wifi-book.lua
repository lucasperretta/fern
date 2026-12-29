-- run-host:
-- covers: patches/*.lua patches/*.patch tests/phase9/support/account.lua
-- covers: tests/sync/support/registered.lua tests/sync/support/storyteller.lua
-- tier: everyday
-- Real Storyteller Sync, panel and bookmark workers on a simulated clock. The
-- quiet Wi-Fi stand-in broadcasts the connection before calling the requester.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local A = T.use("account")()
local W, k, server, check, eq = A.W, A.k, A.server, T.check, T.eq
require("LocatorHelper").buildEpubSpine = function() end
local net = require("ui/network/manager")
local battery, attempts, offs, manual = 80, 0, 0, 0
local radio, quiet = A.wifi, { generation = 0 }
net.quietWifi = quiet
function k.device:getPowerDevice() return { getCapacity = function() return battery end } end
function quiet:radioFault() return self.fault end
function quiet:connectFor(seconds, done)
    attempts = attempts + 1
    check(seconds > 0 and seconds <= 65, "the connection has a deadline")
    self.connection, net.pending_connection = { done = done }, true
end
function quiet:request(done, options)
    self.connection = self.connection or {}
    self.connection.sync_owner = not self.claimed and options.sync_owner or nil
    self.claimed, manual, self.action = true, manual + 1, done
    return true
end
function net:disableWifi(_, interactive)
    check(not interactive and not quiet.cleanup, "only a quiet Off outside cleanup")
    offs = offs + 1
    quiet.generation = quiet.generation + 1
    quiet.connection, net.pending_connection, radio.on, quiet.claimed = nil, false, false, nil
    quiet.action = nil
    if A.plugin.onNetworkDisconnecting then A.plugin:onNetworkDisconnecting() end
end
local function answer(reason)
    local done, action = quiet.connection and quiet.connection.done, quiet.action
    quiet.connection, quiet.action, net.pending_connection = nil, nil, false
    if not reason then
        radio.on = true
        A.plugin:onNetworkConnected()
    end
    if done then done(not reason, reason) end
    if action then action() end
    W.pass(0)
end
local function open(id, off)
    A.settings.auto_sync_choice = not off
    A.open(id == false and { storyteller_book_unlinked = true } or { storyteller_book_uuid = id or "book" })
    A.plugin:onReaderReady()
    W.pass(0)
    return A.plugin.book_sync
end
local function close()
    A.plugin:onCloseDocument()
    A.plugin:onCloseWidget()
end
local function reset()
    close()
    W.pass(700)
    net:disableWifi()
    attempts, offs, manual = 0, 0, 0
    server.forget()
    server.put(10, 1)
end
radio.on = false
k.settings.fern_wifi_user_off, k.settings.wifi_was_on = true, false
server.put(10, 1)
server.read_delay = 3
local book = open()
eq(attempts, 1, "a linked book starts Wi-Fi after Off by hand")
check(not book.session and not A.asked_wifi and A.windows() == 0, "the page is free while Wi-Fi starts")
local before = k.clock
answer()
check(k.clock == before and book.compare_job, "a slow server leaves the reader free too")
W.pass(4)
check(book.session and book.session.remote and not book.dialog and A.windows() == 0, "equal positions need no choice or notice")
eq(server.requests(), 1, "connection event and callback together check once")
server.read_delay = 0
W.pass(110)
close()
open("second")
W.pass(6)
eq(attempts, 1, "another book uses the same connection")
eq(offs, 0, "the first deadline was withdrawn")
close()
server.put(40, 2)
book = open("second")
W.pass(1)
eq(server.requests(), 3, "leaving and reopening checks every time")
check(book.dialog and W.page == 10, "different positions ask before moving")
close()
W.pass(119)
eq(offs, 0, "closing leaves the full two minutes for a switch")
W.pass(2)
eq(offs, 1, "one Off after the last use, even on Home")
check(k.settings.fern_wifi_user_off and not k.settings.wifi_was_on, "the saved Off survives")
reset()
open()
answer()
W.pass(110)
W.page = 12
A.plugin.book_sync:autoSave()
W.pass(15)
check(server.writes() == 1 and offs == 0, "an automatic save renews the two minutes")
W.pass(107)
eq(offs, 1, "the last save is followed by Off")
reset()
open()
answer()
local playing, pauses = true, 0
local player = { media_sync = { isPlaying = function() return playing end },
    notifyAudioPaused = function() pauses = pauses + 1 end,
    bt_manager = setmetatable({}, { __index = function() error("do not touch headphones") end }) }
A.ui.audiobook = player
W.pass(300)
check(offs == 0 and W.idle(), "no polling or Off during narration with headphones")
playing = false
player:notifyAudioPaused()
W.pass(1)
check(pauses == 1 and offs == 1, "the native pause runs before Off")
reset()
open()
answer()
package.loaded.fern_abs = { saving = { item = true } }
W.pass(150)
eq(offs, 0, "an Audiobookshelf download in the background keeps Wi-Fi")
package.loaded.fern_abs = nil
reset()
radio.on = true
open()
W.pass(150)
eq(offs, 0, "Wi-Fi already on belongs to the reader")
reset()
net.pending_connection = true
open()
answer()
W.pass(150)
eq(offs, 0, "a connection already in progress is never ours to end")
reset()
open()
quiet.claimed = true
answer()
W.pass(150)
eq(offs, 0, "a reader action joined the connection")
reset()
open()
answer()
W.pass(2)
A.panel()
A.tap("sync")
W.pass(150)
check(offs == 0 and server.requests() == 2, "Sync now takes over a live connection")
A.close()
reset()
open()
answer()
W.pass(2)
net:disableWifi(nil, false)
radio.on = true
W.pass(150)
eq(offs, 1, "a later connection is never turned off by an earlier deadline")
reset()
open()
local late_join = quiet.connection.done
A.panel()
A.tap("sync")
local late_sync = quiet.action
A.tap("cancel:sync")
check(not quiet.connection and not net.pending_connection and offs == 1,
    "Cancel stops the connection that Sync now took from the opening book")
if late_join then late_join(true) end
if late_sync then late_sync() end
W.pass(60)
check(not radio.on and server.requests() == 0, "neither late callback can complete a canceled Sync now")
A.close()
reset()
open()
A.settings.auto_sync_choice = false
A.plugin:registerEvents()
check(not quiet.connection and not radio.on, "turning off Automatically sync cancels the pending start")
reset()
open()
answer()
A.plugin:accountChanged()
W.pass(2)
eq(A.plugin.book_sync.session, nil, "an answer cannot cross an account change")
reset()
server.put(40, 2000)
server.read_delay = 2
book = open()
answer()
W.page = 40
W.pass(3)
check(book.session and not book.dialog and book.session.position.page == 40, "the answer compares the page now on screen")
server.read_delay = 0
reset()
local previous = { storyteller_book_uuid = "old", storyteller_book_owner = "another-account" }
A.open(previous)
A.plugin:onReaderReady()
W.pass(1)
eq(attempts, 0, "a link from a previous sign-in cannot turn on Wi-Fi")
reset()
local owner = A.plugin.book_sync.accountOf(A.settings)
previous.storyteller_book_check = { uuid = "old", account = owner, found = false }
A.open(previous)
A.plugin:onReaderReady()
W.pass(1)
eq(attempts, 0, "a link ruled out by this account cannot start Wi-Fi")
reset()
local excluded
package.loaded.storyteller_home_save_positions = function(id) excluded = id end
previous.storyteller_book_check.found = true
A.open(previous)
A.plugin:onReaderReady()
W.pass(1)
eq(attempts, 1, "a validated link from a renewed sign-in can connect")
answer()
W.pass(1)
eq(excluded, "old", "the verified edition is excluded from the waiting saves")
reset()
radio.on, excluded = true, nil
previous.storyteller_book_check.found = false
A.open(previous)
A.plugin:onReaderReady()
W.pass(1)
eq(excluded, nil, "a rejected link cannot choose which edition to exclude")
package.loaded.storyteller_home_save_positions = nil
reset()
battery, radio.on = 5, true
book = open()
W.pass(1)
check(attempts == 0 and server.requests() == 1 and book.session, "5% still checks an existing connection")
battery = 80
reset()
open(false)
close()
open(nil, true)
close()
battery = 5
open()
close()
battery, quiet.fault = 6, true
open()
close()
eq(attempts, 0, "no start when unlinked, automatic sync off, at 5%, or with a radio fault")
quiet.fault = nil
open()
eq(attempts, 1, "6% permits an attempt")
battery = 80
local late = quiet.connection.done
close()
if late then late(true) end
W.pass(2)
check(not quiet.connection and server.requests() == 0, "close during connection stops it and ignores a late answer")
reset()
open()
answer()
k.device.screen_saver_mode, quiet.suspended = true, true
net:disableWifi()
A.plugin:onSuspend()
W.pass(200)
check(not A.plugin.book_sync.dialog and offs == 1 and W.idle(), "sleep stops the open check and its deadline")
k.device.screen_saver_mode, quiet.suspended = false, false
reset()
open()
answer()
W.pass(1)
quiet.exiting = true
W.pass(150)
eq(offs, 0, "a deadline never operates the radio during Exit")
quiet.exiting = nil
reset()
open()
quiet.cleanup = {}
answer("failed")
quiet.cleanup = nil
close()
W.pass(599)
open()
eq(attempts, 1, "no second start within ten minutes after a miss")
A.panel()
A.tap("sync")
eq(manual, 1, "Sync now still asks for Wi-Fi")
answer()
W.pass(2)
eq(server.requests(), 1, "only the reader's check runs after the manual connection")
A.close()
reset()
open()
answer("timeout")
close()
W.pass(599)
open()
close()
eq(attempts, 1, "a timeout also backs off")
W.pass(1)
open()
eq(attempts, 2, "a new visit after ten minutes tries again")
close()

for _, auto in ipairs({ true, false }) do
    reset()
    open()
    answer()
    W.pass(1)
    close()
    W.pass(118)
    A.settings.auto_sync_choice = auto
    A.api.delay, A.api.books = 3, { { uuid = "next", title = "Next", authors = {} } }
    A.open({}, "Next")
    server.read_delay = 3
    A.plugin:onReaderReady()
    W.pass(4)
    check(offs == 0 and A.plugin.book_sync.compare_job, "the previous deadline leaves the new bookmark read connected")
    W.pass(3)
    check(A.plugin.book_sync:comparedSession(), "the second book completes its first comparison")
    eq(attempts, 1, "matching borrows Wi-Fi without starting it")
    W.pass(118)
    eq(offs, 0, "the last reply gets the usual two minutes")
    W.pass(2)
    eq(offs, 1, "the connection still ends once")
    server.read_delay = 0
end
T.finish()
