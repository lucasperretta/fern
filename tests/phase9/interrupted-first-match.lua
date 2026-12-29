-- run-host:
-- covers: patches/FernBookLink.lua patches/storyteller*.patch tests/phase9/support/account.lua tests/support/sync-world.lua
-- covers: tests/sync/support/*.lua
-- tier: everyday
-- A turn before the first catalog reply stays on the reader until a position can be compared.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local A = T.use("account")()
local W, server = A.W, A.server
local title = "Invented local EPUB"
local settings = require("luasettings")
local api = require("StorytellerApi")
local ffi = require("ffi/util")
ffi.fsyncOpenedFile = function() end -- host fixture reopens the file; it does not simulate power loss
local lfs = require("libs/libkoreader-lfs")
local attributes = lfs.attributes
function lfs.attributes(path, field)
    if field == "modification" then return os.time() end
    return attributes(path, field)
end

require("LocatorHelper").buildEpubSpine = function() return {} end
require("ui/network/manager").quietWifi = {
    connectFor = function() error("an unknown edition cannot start Wi-Fi") end,
}
local requests, inline
function api.getBooks()
    requests = requests + 1
    if coroutine.running() then W.sleep(2.5) else inline = inline + 1 end
    return true, { { uuid = "book", title = title, authors = {} } }, 200
end

-- Use KOReader's position save and Exit methods. Mock the drawing and the
-- reader's event dispatch across the fixture's document boundary.
local function native(path, first, last, env)
    local file = assert(io.open(T.stock() .. "/frontend/apps/reader/" .. path .. ".lua"))
    local source = file:read("*a")
    file:close()
    local start = assert(source:find(first, 1, true))
    local stop = assert(source:find(last, start + #first, true))
    setfenv(assert(loadstring(source:sub(start, stop - 1))), setmetatable(env, { __index = _G }))()
end

local Rolling, Menu = {}, {}
native("modules/readerrolling", "function ReaderRolling:onSaveSettings()", "function ReaderRolling:onReaderReady()",
    { ReaderRolling = Rolling })
native("modules/readermenu", "function ReaderMenu:exitOrRestart(", "function ReaderMenu:onShowMenu(",
    { ReaderMenu = Menu, UIManager = A.k.ui.manager })

local function flush()
    Rolling.onSaveSettings(A.ui.rolling)
    assert(A.ui.doc_settings:flush())
end
local function close()
    A.plugin:onCloseDocument()
    flush()
    A.plugin:onCloseWidget()
end
local function open(path)
    local sidecar = settings:open(path)
    A.open(sidecar.data, title)
    A.ui.doc_settings = sidecar
    local rolling = A.ui.rolling
    rolling.ui, rolling.view = A.ui, { footer = {} }
    rolling.xpointer = sidecar:readSetting("last_xpointer") or "/p10"
    W.page = assert(tonumber(rolling.xpointer:match("^/p(%d+)$")))
    A.plugin:onReaderReady()
    W.pass(0.1)
    return A.plugin.book_sync
end
local function turn(page)
    W.page = page
    A.ui.rolling.xpointer = "/p" .. page
    if A.plugin.onPageUpdate then A.plugin:onPageUpdate(page) end
end
local function interrupted(path, page, event, label)
    local start = requests
    local book = open(path)
    T.check(book.open_check == "link", label .. " waits for the catalog in a worker")
    T.eq(requests, start + 1, label .. " starts one catalog request")
    turn(page)
    if event == "sleep" then
        flush() -- KOReader flushes the reader before Suspend.
        A.k.device.screen_saver_mode = true
        A.plugin:onSuspend()
        W.pass(3)
        T.eq(settings:open(path):readSetting("last_xpointer"), "/p" .. page, label .. " saves on sleep")
        A.k.device.screen_saver_mode = false
        close()
    elseif event == "disconnect" then
        if A.plugin.onNetworkDisconnecting then A.plugin:onNetworkDisconnecting() end
        A.wifi.on = false
        W.pass(3)
        T.eq(A.saved.storyteller_book_uuid, nil, label .. " ignores a reply after disconnection")
        close()
        A.wifi.on = true
    elseif event == "exit" then
        A.ui.onClose = close
        Menu.exitOrRestart({ ui = A.ui, onTapCloseMenu = function() end })
        W.pass(0.1)
    else
        close()
    end
    W.pass(3)
    local saved = settings:open(path)
    T.eq(saved:readSetting("last_xpointer"), "/p" .. page, label .. " keeps the local page on disk")
    T.eq(saved:readSetting("storyteller_book_uuid"), nil, label .. " leaves no link from a canceled reply")
    T.eq(saved:readSetting("storyteller_last_place"), nil, label .. " leaves no unverified reading position for Sync")
    T.check(not next(G_reader_settings:readSetting("storyteller_waiting") or {}), label .. " leaves nothing waiting for Sync")
    T.check(not book.compare_job and not book.dialog, label .. " leaves no job or position sheet")
    T.eq(server.requests(), 0, label .. " reads no bookmark without a match")
    T.eq(server.writes(), 0, label .. " sends no position")
    T.eq(A.queue:count(), 0, label .. " does not queue an engine write")
    T.eq(inline, 0, label .. " makes no inline catalog request")
end

-- The stock engine uses the time of the push, unlike the position sheet's
-- read timestamp. Give it a server that records what was actually sent.
local update = api.updatePosition
function api.updatePosition(_, _, _, _, position, time)
    server.put(position.page, time)
    return true
end
A.settings.auto_sync_choice, A.settings.sync_on_book_boundaries = true, false
A.settings.sync_forward, A.settings.sync_backward = 1, 2
local function engineVisit(page)
    local path = T.folder() .. "/metadata.lua"
    requests, inline = 0, 0
    server.forget()
    server.put(page, 1)
    open(path)
    return path
end
local path = engineVisit(10)
T.eq(inline, 1, "Automatically sync alone finishes matching before a turn")
turn(11)
W.pass(3)
T.eq(W.page, 11, "a late automatic answer cannot silently undo a turn")
close()
T.eq(server.get().locator.page, 11, "the close saves the turn")
T.eq(settings:open(path):readSetting("last_xpointer"), "/p11", "the local turn survives close")

A.settings.sync_backward = 3
engineVisit(33)
T.check(A.plugin.engine.position_question, "a forward choice blocks input before the first turn")
-- A question already on screen blocks page turns until dismissed.
if not A.plugin.engine.position_question then turn(11) end
W.pass(3)
local question = A.plugin.engine.position_question
T.check(question, "the forward choice appears")
server.put(44, 2)
if question then question.dismiss() end
close()
T.eq(server.get().locator.page, 44, "dismissal and close preserve a newer server position")

path = engineVisit(10)
turn(11)
close()
T.eq(settings:open(path):readSetting("last_xpointer"), "/p11", "an immediate close keeps the local turn")
open(path)
T.eq(W.page, 11, "the second visit starts from the saved turn")
W.pass(3)
close()
T.eq(server.get().locator.page, 11, "with backward sync off the turn reaches Storyteller by the second close")
api.updatePosition = update
-- Calling dismiss directly left the fixture's window above the next book.
if question then A.k.ui.manager:close(question.window) end

for _, mode in ipairs({ { true, true }, { false, true } }) do
    A.settings.auto_sync_choice, A.settings.sync_on_book_boundaries = unpack(mode)
    A.settings.sync_forward, A.settings.sync_backward = 1, 3 -- Ask ahead, never go back.
    local mode_label = mode[1] and "both switches" or "boundaries alone"
    for _, event in ipairs({ "close", "sleep", "exit", "disconnect", "twice", "competing bookmark" }) do
        local label = mode_label .. ", " .. event
        local path = T.folder() .. "/metadata.lua"
        requests, inline = 0, 0
        server.forget()
        server.put(10, 1)
        interrupted(path, 11, event, label)
        local page = event == "twice" and 12 or 11
        if event == "twice" then interrupted(path, page, "close", label .. " again") end
        T.eq(server.get().locator.page, 10, label .. " keeps the earlier bookmark until comparison")

        if event == "competing bookmark" then server.put(33, 2) end
        local book = open(path)
        T.eq(W.page, page, label .. " restores the page from disk")
        W.pass(3)
        T.eq(A.saved.storyteller_book_uuid, "book", label .. " links on reopening")
        T.eq(server.requests(), 1, label .. " compares once after matching")
        T.eq(server.writes(), 0, label .. " waits for the reader before writing")
        if event == "competing bookmark" then
            T.check(book.dialog and book.session.position.page == page, label .. " offers both positions")
            if book.dialog then W.tap(book.dialog, "Decide later") end
        else
            T.check(book.dialog and book.session.position.page == page, label .. " compares the restored position")
            if book.dialog then
                W.tap(book.dialog, "Keep Kobo")
                W.pass(3)
            end
            T.eq(server.writes(), 1, label .. " Keep Kobo sends the restored page once")
            T.eq(server.get().locator.page, page, label .. " saves the page to Storyteller")
        end
        close()
        T.eq(settings:open(path):readSetting("last_xpointer"), "/p" .. page, label .. " keeps the local page after comparison")
        if event == "competing bookmark" then
            T.eq(server.writes(), 0, label .. " never overwrites the competing bookmark")
            T.eq(server.get().locator.page, 33, label .. " keeps the competing bookmark")
        end
    end
end
T.finish()
