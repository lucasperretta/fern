-- run-host:
-- covers: patches/2-reader-close-refresh.lua patches/FernLoadingBar.lua
-- covers: patches/kobo-menu-screens.lua patches/KoboMenuPanel.lua forks/audiobook.koplugin/*.lua
-- covers: forks/audiobook.koplugin/tests/support/speed-world.lua
-- covers: forks/audiobook.koplugin/tests/support/start-world.lua
-- covers: forks/audiobook.koplugin/tests/support/start-machine.lua
-- tier: read-along
-- Audiobook Read-Along on stock UIManager with Fern's close refresh and
-- loading bar. Record the page paint, request and screen update separately
-- so that two full requests merged by stock cannot look like one.
-- Not held here: the reader's own page turn refresh and its periodic full
-- refresh (stock ReaderView), what the panel looks like, and what its rows
-- refresh when tapped (tests/panel/audio.lua).
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local path = package.path
local stock, fork = T.stock(), T.plugin()
local function noop() end
G_reader_settings = {isTrue = noop, nilOrTrue = noop, readSetting = noop, saveSetting = noop}

local W = dofile(fork .. "/tests/support/speed-world.lua")(T)
local world_ui = package.loaded["ui/uimanager"]
local loaded = package.loaded
local device = loaded.device
device.input, device._UIManagerReady = {}, noop
device.screen.bb = setmetatable({}, {__index = function() return noop end})
device.screen.beforePaint, device.screen.afterPaint = noop, noop
device.screen.isColorEnabled = function() return false end
device.screen.night_mode = false

-- The screen: every refresh stock sends, and what is on screen then.
local sent, state = {}, nil
local painted, requested
for name, mode in pairs{A2 = "a2", Fast = "fast", UI = "ui", Partial = "partial", NoMergeUI = "[ui]",
        NoMergePartial = "[partial]", FlashUI = "flashui", FlashPartial = "flashpartial", Full = "full"} do
    device.screen["refresh" .. name] = function(_, x, y, w, h)
        sent[#sent + 1] = state(mode, {x = x, y = y, w = w, h = h})
    end
end

loaded["ui/event"] = {new = function(_, name, ...)
    return {name = name, handler = "on" .. name, args = {n = select("#", ...), ...}}
end}
loaded.dbg = setmetatable({}, {__index = function() return noop end})
loaded.gettext, loaded.util = function(s) return s end, {}
loaded["ffi/blitbuffer"] = {COLOR_WHITE = 255, Color8 = function(v) return v end}
loaded["ui/geometry"] = dofile(stock .. "/frontend/ui/geometry.lua")
loaded["ui/hook_container"] = dofile(stock .. "/frontend/ui/hook_container.lua")
local ui = dofile(stock .. "/frontend/ui/uimanager.lua")
loaded["ui/uimanager"] = ui
-- Stock merges overlapping requests by calling itself recursively.
local refresh, merging = ui._refresh, false
function ui:_refresh(mode, ...)
    if merging then return refresh(self, mode, ...) end
    if mode == "full" then requested[#requested + 1] = painted or false end
    merging = true
    refresh(self, mode, ...)
    merging = false
end
-- Timers on the virtual clock. As in stock's loop, a task for the next tick
-- runs before the next repaint, and one that it asks for in turn runs after
-- that repaint: stock's own tickAfterNext.
local ticks = {}
ui.scheduleIn = world_ui.scheduleIn
ui.getTime = world_ui.getTime
function ui:nextTick(fn, ...)
    local args = {n = select("#", ...), ...}
    ticks[#ticks + 1] = {fn = fn, run = function() fn(unpack(args, 1, args.n)) end}
end
function ui:unschedule(fn)
    for i = #ticks, 1, -1 do if ticks[i].fn == fn then table.remove(ticks, i) end end
    return world_ui.unschedule(self, fn)
end
local function runTicks()
    local due = ticks
    ticks = {}
    for _, tick in ipairs(due) do
        local ok, err = xpcall(tick.run, debug.traceback)
        if not ok then table.insert(W.timerErrors(), err) end
    end
end

local Widget = dofile(stock .. "/frontend/ui/widget/widget.lua")
loaded["ui/widget/widget"] = Widget
local InfoMessage = Widget:extend{modal = true}
function InfoMessage:onTapClose() ui:close(self); return true end
loaded["ui/widget/infomessage"] = InfoMessage
-- Stock ButtonDialog's own show and close, without its layout.
local ButtonDialog = Widget:extend{}
do
    local f = assert(io.open(stock .. "/frontend/ui/widget/buttondialog.lua"))
    local source = f:read("*a")
    f:close()
    for _, name in ipairs{"onShow", "onCloseWidget", "onClose"} do
        local code = assert(source:match("\n(function ButtonDialog:" .. name .. "%(.-\nend)\n"), "stock ButtonDialog:" .. name)
        assert(loadstring("local ButtonDialog, UIManager = ...\n" .. code))(ButtonDialog, ui)
    end
    function ButtonDialog:init() self.movable = {dimen = loaded["ui/geometry"]:new{x = 100, y = 300, w = 400, h = 200}} end
end
loaded["ui/widget/buttondialog"] = ButtonDialog

local plain_close = ui.close
T.patch("2-reader-close-refresh")
T.check(ui.close ~= plain_close, "the close-refresh patch is on")
local LoadingBar = T.patch("FernLoadingBar")
package.path = path -- the player's other widgets are the fixture's
local S = dofile(fork .. "/tests/support/start-world.lua")
S.keep_button_dialog = true
S.load(fork, W, ui)

local A8 = {audio = "/b/one.mp4", pos = 18.765, cue = "a8"} -- a8 begins at 18.329 s

local assert = W.check
local function eq(got, want, what)
    W.counted()
    if got ~= want then error(string.format("%s: got %s, want %s", what, tostring(got), tostring(want)), 2) end
end

-- An open book with nothing pending. Each step runs the due timers, then
-- repaints, as stock's loop does.
local function open(opts)
    LoadingBar._reset()
    ui._window_stack, ui._dirty, ui._refresh_stack, ui._refresh_func_stack = {}, {}, {}, {}
    ui.refresh_count, ticks = 0, {}
    local s = S.session(opts)
    local reader = s.app.ui
    reader.name, reader.covers_fullscreen = "ReaderUI", true
    -- The page as start-world.lua has it, with the highlight the app paints on it.
    reader.audiobook = s.app
    local function noticeShown()
        for window in ui:topdown_widgets_iter() do
            if window._is_notice then return true end
        end
        return false
    end
    function reader.paintTo()
        local clean = not noticeShown() and not LoadingBar.shown() and s:loadingText() == nil
        s:paintPage()
        painted = {clean = clean, audio = s.engine.is_playing, page = s.page}
    end
    -- The highlight refreshes the page through the reader's window.
    reader.dialog = reader
    state = function(mode, region)
        s:showRegion(region) -- the display shows what was painted there
        local st = s.engine._sim_stream
        return {at = W.now(), paint = painted, requests = requested, mode = mode, region = region,
            whole = region.w >= 600 and region.h >= 800, notice = noticeShown(),
            bar = LoadingBar.shown(), text = s:loadingText() ~= nil,
            audio = st ~= nil and s.engine.is_playing, highlight = s:shownHighlight(), page = s:shownPage()}
    end
    function s:frame()
        runTicks()
        ui:_repaint()
        painted, requested = nil, {}
        self:watchHighlight()
    end
    function s:step(seconds)
        self:frame()
        for _ = 1, math.floor(seconds / 0.01 + 0.5) do
            self:run(0.01)
            self:frame()
        end
    end
    requested = {}
    ui:show(reader)
    s:step(0.1)
    sent = {}
    return s
end
-- The full refreshes since the last look, and any other flash of the whole
-- display.
local function fulls()
    local out = {}
    for _, r in ipairs(sent) do
        if r.mode == "full" then
            assert(r.whole, "a full refresh of a part of the display")
            if r.audio then
                eq(#r.requests, 1, "one full request before merging")
                assert(r.paint and r.paint.clean and r.paint.audio, "a fresh page after loading ended and audio started")
                eq(r.requests[1], r.paint, "full request after that paint")
                eq(r.paint.page, r.page, "the page painted and displayed")
                eq(r.notice or r.bar or r.text, false, "loading mark at the refresh")
            end
        end
        if r.whole and (r.mode == "full" or r.mode:find("^flash")) then out[#out + 1] = r end
    end
    sent = {}
    return out
end
-- Every refresh in the first second of the audio, in order, with its time from
-- the audio's beginning.
local function firstSecond(s, want, what)
    local began, got = s.streams[#s.streams].spawned_at, {}
    -- The player's parts, and the loading bar's strip.
    local parts, bar = {["0,0 600x7"] = "the loading bar"}, s.ms.playback_bar:getTallBar()
    local function key(r) return string.format("%d,%d %dx%d", r.x, r.y, r.w, r.h) end
    for _, part in ipairs{"play", "volume", "speed", "title"} do parts[key(bar:partRect(part)[1])] = part end
    for _, r in ipairs(sent) do
        local at, on = r.at - began, r.region
        if at > -0.001 and at < 0.999 then
            if not r.notice and not (on.w == 400 and on.h == 200) then -- the notice's own, held by noticeUp
                got[#got + 1] = string.format("%s, %s, %.2f", r.whole and "display" or parts[key(on)] or key(on), r.mode, at)
            end
        end
    end
    eq(table.concat(got, "; "), want, what .. ", refreshes in the first second")
end
-- The notice is up at the tap, before any time passes, and painted in the
-- first frame after it.
local function noticeUp(s, what)
    local notice = s.app._audiobook_start_notice
    assert(notice and ui:isWidgetShown(notice), what .. ": the notice is up at the tap")
    local top = #ui._window_stack
    while ui._window_stack[top].widget.toast do top = top - 1 end -- the loading bar's strip
    eq(ui._window_stack[top].widget, notice, what .. ", over everything else")
    eq(notice.buttons[1][1].text, "Cancel", what .. ", its button")
    sent = {}
    s:frame()
    assert(sent[1] and sent[1].notice and sent[1].region.w == 400 and sent[1].region.h == 200,
        what .. ": the notice is refreshed first")
end
-- The one full refresh came as the audio began, and the display showed the
-- sentence heard within `limit` of that and ever since.
local function inTime(s, full, limit, what)
    local st = s.streams[#s.streams]
    if full then eq(string.format("%.2f", full.at - st.spawned_at), "0.00", what .. ", the full refresh after the audio") end
    assert(st.lit and st.lit <= limit + 0.0001,
        string.format("%s: the highlight shows %s s after the audio, at most %.2f", what, tostring(st.lit), limit))
    assert(st.dark < 0.0601, string.format("%s: the sentence heard did not show for %.2f s", what, st.dark))
end
-- The panel as Play is pressed in it: the code of its card for
-- Original narration (patches/kobo-menu-screens.lua), which hands the start
-- the panel's window and a function to call back, and the panel's own answer
-- to that call (patches/KoboMenuPanel.lua). The card's layout is left out.
local function source(file, from)
    local f = assert(io.open(T.repo .. "/patches/" .. file))
    local code = f:read("*a"):match("\n(" .. from:gsub("%p", "%%%0") .. ".-\nend)\n")
    f:close()
    return assert(code, from .. " in " .. file)
end
local function load(code, ...) return assert(loadstring(code))(...) end
local narration = load("local hasOverlays, bookInfo, _, T = ...\n"
    .. source("kobo-menu-screens.lua", "local function narration(ui)") .. "\nreturn narration",
    function(plugin) return plugin:_hasMediaOverlays() end, noop, function(text) return text end,
    function(text, a, b) return (text:gsub("%%1", a):gsub("%%2", b)) end)
local Panel, Card = {}, {}
load("local Panel = ...\n" .. source("KoboMenuPanel.lua", "function Panel:refreshNarrationCard()"), Panel)
load("local Card, UIManager = ...\n" .. source("KoboMenuPanel.lua", "function Card:refreshState()"), Card, ui)
load("local Card, _ = ...\n" .. source("KoboMenuPanel.lua", "function Card:says()"), Card, function(text) return text end)
local function openPanel(s)
    local reader = s.app.ui
    reader.audiobook, reader.doc_props = s.app, {}
    local item = assert(narration(reader), "the panel has the card")
    local window = Widget:new{}
    local panel = setmetatable({visible = true, tab_item_table = {}, show_parent = window}, {__index = Panel})
    local card = setmetatable({item = item, panel = panel, _painted = true, free = noop,
        dimen = loaded["ui/geometry"]:new{x = 70, y = 60, w = 500, h = 115}}, {__index = Card})
    function card:buildParts()
        self.shown, self.shown_action = { self:says() }, self.item.kobo_card.action
    end
    card:buildParts()
    panel.widgets = {card}
    reader._kobo_panel = panel
    ui:show(window)
    s:step(0.1)
    sent = {}
    -- A tap on the card, and what it says.
    function panel:tap() item.callback(self) end
    function panel:says() return card.shown[1] end
    function panel:close()
        self.visible, reader._kobo_panel = false, nil
        ui:close(window)
    end
    function panel:onTop() return ui:getTopmostVisibleWidget() == window end
    return panel
end
local function noErrors(s)
    local e = s:timerErrors()[1]
    if e then error("error in a timer: " .. e, 2) end
    if s.strange[1] then error("asked of a stand-in that does not have it: " .. s.strange[1], 2) end
end

W.case("saved timing: one full refresh, once the first sentence plays and is marked", function()
    local s = open()
    s:play()
    noticeUp(s, "Play")
    eq(#fulls(), 0, "full refreshes under the notice")
    s:step(5)
    firstSecond(s, "display, full, 0.00; volume, ui, 0.05", "saved timing")
    local got = fulls()
    eq(#got, 1, "full refreshes")
    eq(got[1].audio, true, "audio runs by then")
    eq(got[1].highlight, "a1", "the sentence marked by then")
    eq(got[1].notice or got[1].bar or got[1].text, false, "a loading mark on screen")
    inTime(s, got[1], 0, "saved timing")
    noErrors(s)
end)

W.case("already prepared: one full refresh with the first highlight", function()
    local s = open{saved = A8, page = 2}
    s.app:_startSmilPlayback(S.BOOK, nil, true, {prepare_only = true})
    s:step(2)
    eq(#fulls(), 0, "full refreshes while preparing")
    s:playTap()
    noticeUp(s, "a tap on the player")
    eq(#fulls(), 0, "full refreshes under the notice")
    s:step(1)
    firstSecond(s, "play, ui, 0.00; display, full, 0.05", "already prepared")
    local got = fulls()
    eq(#got, 1, "full refreshes")
    eq(got[1].audio, true, "audio runs by then")
    eq(got[1].highlight, "a8", "the sentence marked by then")
    eq(s:shownHighlight(), "a8", "still marked")
    eq(got[1].notice or got[1].bar or got[1].text, false, "a loading mark on screen")
    s:step(3)
    eq(#fulls(), 0, "full refreshes while it plays on")
    eq(string.format("%.2f", got[1].at - s.streams[1].spawned_at), "0.05", "first highlight")
    inTime(s, nil, 0.05, "already prepared")
    noErrors(s)
end)

W.case("no saved timing: the full refresh waits for the first sentence", function()
    local s = open{cached = false}
    s:play()
    noticeUp(s, "Play")
    s:step(0.03)
    assert(LoadingBar.shown() and s:loadingText(), "the load begins at once")
    eq(#fulls(), 0, "full refreshes at the start of the load")
    s.workers[1]:progress(6, 12)
    s:step(3)
    eq(#fulls(), 0, "full refreshes while it loads")
    s.workers[1]:finish()
    s:step(2)
    eq(s:shownHighlight(), "a1", "the first sentence is marked")
    firstSecond(s, "display, full, 0.00; volume, ui, 0.05", "no saved timing")
    eq(LoadingBar.shown(), false, "the loading bar has gone")
    local got = fulls()
    eq(#got, 1, "full refreshes at the first sentence")
    eq(got[1].highlight, "a1", "first sentence")
    inTime(s, got[1], 0.01, "no saved timing") -- the frame after the worker's result
    noErrors(s)
end)

W.case("a second Play during the load shares the one full refresh", function()
    local s = open{cached = false}
    s:play()
    s:step(1)
    eq(#fulls(), 0, "the first Play")
    s:playTap()
    noticeUp(s, "a second Play")
    s:step(1)
    -- "Still loading…" is on top when the notice closes, so the refresh waits.
    eq(#fulls(), 0, "full refreshes under the message")
    for w in pairs(s.windows) do
        if w.text == "Still loading. Playback starts when ready." then ui:close(w) end
    end
    s:step(1)
    eq(#fulls(), 0, "full refreshes once the message goes")
    s.workers[1]:finish()
    s:step(2)
    local got = fulls()
    eq(#got, 1, "full refreshes for both taps")
    eq(got[1].highlight, "a1", "first sentence")
    noErrors(s)
end)

W.case("Cancel: one full refresh and a page with nothing left on it", function()
    local s = open()
    s:play()
    s:frame()
    local tapped = W.now()
    s:cancelNotice()
    s:step(3)
    local got = fulls()
    eq(#got, 1, "Cancel on the notice, full refreshes")
    eq(got[1].at, tapped, "Cancel on the notice, the frame of the full refresh")
    eq(got[1].audio or got[1].notice or got[1].bar, false, "Cancel on the notice, anything left")
    eq(#ui._window_stack, 1, "Cancel on the notice, windows")

    s = open{cached = false}
    s:play()
    s:step(1)
    eq(#fulls(), 0, "before Cancel during the load")
    tapped = W.now()
    s.ms:stop() -- Cancel loading in the panel, or the player's close button
    s:step(3)
    got = fulls()
    eq(got[1].at, tapped, "Cancel during the load, the frame of the full refresh")
    eq(#got, 1, "Cancel during the load, full refreshes")
    eq(got[1].bar or got[1].text or got[1].audio, false, "Cancel during the load, anything left")
    eq(got[1].highlight, "none", "Cancel during the load, highlight")
    eq(#ui._window_stack, 1, "Cancel during the load, windows")
    noErrors(s)
end)

W.case("the start gets a full refresh even with a quiet notice", function()
    -- Closing the stock InfoMessage does not itself request a full refresh.
    local s = open{fern = false}
    s:play()
    s:step(2)
    eq(s:shownHighlight(), "a1", "narration started")
    eq(#fulls(), 1, "full refreshes with the stock notice")
    noErrors(s)
end)

W.case("Play from the open panel: one full refresh, once the panel closes", function()
    for _, kind in ipairs{"saved timing", "already prepared"} do
        local prepared = kind == "already prepared"
        local s = open(prepared and {saved = A8, page = 2} or nil)
        if prepared then
            s.app:_startSmilPlayback(S.BOOK, nil, true, {prepare_only = true})
            s:step(2)
        end
        local panel = openPanel(s)
        eq(panel:says(), "Ready", kind .. ", the card")
        panel:tap()
        noticeUp(s, kind .. ", the card")
        s:step(0.05)
        eq(#s.streams, 1, kind .. ", streams at once")
        eq(panel:says():match("^Playing"), "Playing", kind .. ", the card at once")
        s:step(1)
        eq(s:shownHighlight(), prepared and "a8" or "a1", kind .. ", narration started under the panel")
        -- The panel's Play is a whole start for an already prepared book too.
        firstSecond(s, "display, partial, 0.00; volume, ui, 0.05", kind)
        eq(#s.streams, 1, kind .. ", streams")
        eq(panel:says():match("^Playing"), "Playing", kind .. ", the card once it plays")
        eq(panel:onTop(), true, kind .. ", the panel stays above the player")
        eq(panel.show_parent.modal, nil, kind .. ", the panel's window is an ordinary one again")
        eq(#fulls(), 0, kind .. ", full refreshes under the panel")
        panel:close()
        s:step(0.1)
        local got = fulls()
        eq(#got, 1, kind .. ", full refreshes once the panel closes")
        eq(got[1].audio and got[1].highlight ~= "none", true, kind .. ", narration on the page by then")
        eq(got[1].notice or got[1].bar or got[1].text, false, kind .. ", a loading mark on screen")
        inTime(s, nil, 0, kind)
        s:step(3)
        eq(#fulls(), 0, kind .. ", full refreshes while it plays on")
        noErrors(s)
    end
end)

W.case("no saved timing: wait for both the panel to close and the start", function()
    for _, closed in ipairs{"while it loads", "once it plays"} do
        local s = open{cached = false}
        local panel = openPanel(s)
        panel:tap()
        noticeUp(s, closed .. ", the card")
        s:step(0.1)
        eq(#s.workers, 1, closed .. ", workers")
        eq(panel:says(), "Cancel loading", closed .. ", the card while it loads")
        eq(#fulls(), 0, closed .. ", full refreshes under the panel")
        local function close(loading)
            panel:close()
            s:step(1)
            local got = fulls()
            if loading then
                eq(#got, 0, "no full refresh during the load")
                return
            end
            eq(#got, 1, closed .. ", full refreshes once the panel closes")
            eq(got[1].bar, loading, closed .. ", the loading bar on screen then")
            eq(got[1].audio, not loading, closed .. ", audio by then")
        end
        if closed == "while it loads" then close(true) end
        s.workers[1]:progress(6, 12)
        s:step(1)
        s.workers[1]:finish()
        s:step(2)
        eq(s:shownHighlight(), "a1", closed .. ", the first sentence is marked")
        inTime(s, nil, 0.01, closed)
        local got = fulls()
        eq(#got, closed == "while it loads" and 1 or 0, closed .. ", full refreshes at the first sentence")
        if got[1] then eq(got[1].highlight, "a1", "first sentence") end
        if closed == "once it plays" then
            eq(panel:says():match("^Playing"), "Playing", closed .. ", the card")
            close(false)
        end
        s:step(3)
        eq(#fulls(), 0, closed .. ", full refreshes while it plays on")
        noErrors(s)
    end
end)

W.case("narration changes sentences and turns a page without another full refresh", function()
    local s = open()
    s:play()
    s:step(1)
    eq(#fulls(), 1, "first Play")
    s:step(11)
    eq(s:shownPage(), 2, "the next page")
    eq(s:shownHighlight(), "a5", "first sentence on the next page")
    for _, r in ipairs(sent) do
        assert(not r.notice and not r.bar and not r.text, "a loading mark during narration")
    end
    eq(#fulls(), 0, "sentences and the page turn")
    noErrors(s)
end)

W.case("repositioning, pause, resume and a part change: no full refresh", function()
    local s = open()
    s:play()
    s:step(3)
    fulls()
    -- `turned`: the page changed, which refreshes the whole display once, without a flash.
    local function none(what, turned)
        local whole = 0
        for _, r in ipairs(sent) do
            assert(not r.notice and not r.bar and not r.text, what .. ": a loading mark was shown")
            assert(not r.mode:find("full") and not r.mode:find("flash"), what .. ": asked for " .. r.mode)
            if r.whole then
                eq(r.mode, "partial", what .. ", the page's refresh")
                whole = whole + 1
            end
        end
        eq(whole, turned and 1 or 0, what .. ", refreshes of the whole display")
        sent = {}
        noErrors(s)
    end
    s:doubleTap("a4"); s:step(1.5); none("double tap on this page")
    s:doubleTap("a6"); s:step(1.5); none("double tap on the next page", true)
    s.ms:pause(); s:step(0.5); none("pause")
    s:doubleTap("a7"); s:step(1.5); none("double tap while paused")
    s.ms:pause(); s:step(0.5)
    s.ms:resume(); s:step(1.5); none("resume")
    s:doubleTap("b14"); s:step(1.5); none("double tap on another part", true)
    s:doubleTap("b12"); s:step(1.5); none("double tap back", true)
    s:step(3)
    eq(s.engine.current_path, "/b/two.mp4", "the next part plays")
    none("part change", true)
end)

W.case("Play from either player, a double tap, a selection, Home and Choose a device", function()
    for _, how in ipairs{"bottom", "minified", "double tap", "selection", "Home", "device"} do
        local s = open{form = how == "minified" and how or "bottom"}
        local cue = "a1"
        if how == "double tap" then
            s:doubleTap("a3")
            cue = "a3"
        elseif how == "selection" then
            local sheet = Widget:new{}
            ui:show(sheet)
            s:step(0.1)
            ui:close(sheet)
            s.app:_playAfterSelectionCloses(s:word("a3"))
            cue = "a3"
        elseif how == "Home" then
            S.Audiobook._pending_aligned_start = {path = S.BOOK, action = "start"}
            s.app:_checkPendingAlignedStart()
        elseif how == "device" then
            s:connect()
            s:play()
            s:step(1)
            eq(#fulls(), 0, "waiting for a device")
            s:connect(S.ADDRESS)
            assert(s.picker.connected(S.ADDRESS))
        else
            s.app:_startSmilPlayback(S.BOOK, nil, true, {prepare_only = true})
            s:step(1)
            s:playTap()
        end
        s:step(2)
        noErrors(s)
        local got = fulls()
        eq(#got, 1, how .. ", full refreshes")
        eq(got[1].highlight, cue, how .. ", first sentence")
    end
end)

W.case("a page that settles late gets its full refresh with the highlight", function()
    for _, delay in ipairs{0.2, 0.6} do
        local s = open{saved = A8, page = 5}
        s.settles = delay
        s:play()
        s:step(delay)
        eq(#fulls(), 0, "still settling")
        s:step(1)
        local got = fulls()
        eq(#got, 1, "full refreshes")
        eq(got[1].highlight, "a8", "on the settled page")
        noErrors(s)
    end
end)

W.case("an unavailable highlight still gets one clean page", function()
    local s = open{saved = A8, page = 5}
    s.settles = 10
    s:play()
    s:step(3)
    eq(#fulls(), 0, "during retries")
    s:step(2)
    local got = fulls()
    eq(#got, 1, "full refreshes")
    eq(got[1].audio, true, "still playing")
    eq(got[1].highlight, "none", "no lines available")
    noErrors(s)
end)

-- What a start leaves owed: paid once, on a page that is ready, and never lost.
local KEEP = {keep_media_overlay_bar = true}
local function prepared(opts)
    opts.settings = KEEP
    local s = open(opts)
    s.app:_startSmilPlayback(S.BOOK, nil, true, {prepare_only = true})
    s:step(3)
    eq(#fulls(), 0, "full refreshes while preparing")
    eq(s.ms.state .. " " .. tostring(s.engine.current_path), "stopped " .. opts.saved.audio, "prepared")
    return s
end
local function closeMessages(s)
    for w in pairs(s.windows) do if w.text then ui:close(w) end end
    s:step(1)
end
-- Exactly one since the last look, with this highlight and page.
local function one(what, highlight, page)
    local got = fulls()
    eq(#got, 1, what .. ", full refreshes")
    eq(got[1].notice or got[1].bar or got[1].text, false, what .. ", a loading mark on screen")
    eq(got[1].highlight, highlight, what .. ", the sentence marked")
    if page then eq(got[1].page, page, what .. ", the page") end
    return got[1]
end
-- The row of the chapter list that says so, tapped in a window over the page.
local function pickChapter(s, title)
    local rows
    s.ms._showModalMenu = function(_, menu) rows = menu.items end
    s.ms:showOverlayChapterList()
    s.ms._chapter_menu_window = Widget:new{}
    ui:show(s.ms._chapter_menu_window)
    s:step(0.1)
    for _, row in ipairs(rows) do if row.text == title then return row.callback() end end
    error("no chapter " .. title)
end

W.case("a jump into another part starts a prepared book: one full refresh on its page", function()
    local END = {audio = "/b/one.mp4", pos = 60}
    for _, how in ipairs{"Skip", "progress pill", "Chapters"} do
        local s = prepared(how == "Chapters" and {saved = {audio = "/b/two.mp4", pos = 20}, page = 8}
            or {saved = END, page = 6})
        local page = s.page
        if how == "Skip" then s:tapPlayer("forward")
        elseif how == "progress pill" then s.ms.playback_bar.on_seek(0.9)
        else pickChapter(s, "Chapter One") end
        s:step(1)
        eq(s.ms.state .. " " .. #s.streams, "playing 1", how .. ", narration")
        local got = one(how, s.painted)
        assert(got.page ~= page and got.page == s.page, how .. ": the page narration turned to")
        inTime(s, nil, 0.05, how)
        eq(string.format("%.2f", got.at - s.streams[1].spawned_at), "0.05", how .. ", with the highlight")
        s:step(3)
        eq(#fulls(), 0, how .. ", full refreshes later")
        noErrors(s)
    end
    -- The same jump inside a session is quiet, playing or paused.
    for _, paused in ipairs{false, true} do
        local s = open{saved = END, page = 6}
        s:play()
        s:step(1)
        one("Play", s.painted)
        if paused then s.ms:pause() end
        s:tapPlayer("forward")
        s:step(1)
        eq(s.engine.current_path, "/b/two.mp4", "the next part")
        if paused then s.ms:resume(); s:step(1) end
        eq(#fulls(), 0, "a jump inside a session" .. (paused and ", paused" or ""))
        noErrors(s)
    end
end)

W.case("Play narration from here keeps the closing sheet's full refresh", function()
    local function fromHere(s, id)
        local sheet = Widget:new{}
        ui:show(sheet)
        s:step(0.1)
        fulls()
        ui:close(sheet)
        s.app:_playAfterSelectionCloses(s:word(id))
        s:step(0.2)
        eq(#fulls(), 0, "full refreshes before it starts")
    end
    for _, state in ipairs{"playing", "paused"} do
        local s = open()
        s:play()
        s:step(2)
        if state == "paused" then s.ms:pause(); s:step(0.5) end
        fromHere(s, "a6")
        s:step(2)
        one(state, "a6", 2)
        noErrors(s)
    end
    -- The same, where the start gives up without a word.
    local s = open()
    s:play()
    s:step(2)
    fromHere(s, "a6")
    s.app._startSmilPlaybackFromSelection = noop
    s:step(1)
    eq(#s.streams, 1, "no new start")
    one("no new start", "a1")
    -- Fern's loading dialog, then stock's notice, whose close owes nothing.
    -- KOReader's periodic full refresh stays out of the count.
    local periodic = ui.FULL_REFRESH_COUNT
    ui.FULL_REFRESH_COUNT = 0
    for _, fern in ipairs{true, false} do
        s = open{archive = "plain", fern = fern}
        fromHere(s, "a3")
        s:step(1)
        eq(#s.messages, 1, "no narration, the message")
        eq(#fulls(), 0, "full refreshes under the message")
        closeMessages(s)
        one("no narration, once the message goes", "none")
        noErrors(s)
    end
    ui.FULL_REFRESH_COUNT = periodic
    -- Sleep in between drops the start, not the refresh.
    s = open()
    s.app.currentReadAlongBluetoothAction = function() return s.action end
    fromHere(s, "a3")
    s.action = "another"
    s:step(1)
    eq(#s.streams, 0, "a start that no longer counts")
    one("a start that no longer counts", "none")
    noErrors(s)
end)

W.case("a start that fails, or is canceled or stopped, still ends with one full refresh", function()
    for _, keep in ipairs{true, false} do
        for _, how in ipairs{"no narration", "file replaced", "canceled", "no output"} do
            local what = how .. (keep and ", the player stays" or "")
            local s = open{cached = how == "no output", settings = {keep_media_overlay_bar = keep}}
            if keep then
                s.ms:pinOverlayChrome()
                s:step(0.5)
                fulls()
            end
            s.lost = how == "no output"
            s:play()
            s:step(1)
            if how ~= "no output" then eq(#fulls(), 0, what .. ", while it loads") end
            if how == "no narration" then s.workers[1]:fail("no timing data")
            elseif how == "file replaced" then s.fingerprint = "11:99"; s.workers[1]:finish()
            elseif how == "canceled" then s.ms:stop() end
            s:step(1)
            eq(#s.messages, how == "canceled" and 0 or 1, what .. ", messages")
            if s.messages[1] then eq(#fulls(), 0, what .. ", under the message") end
            closeMessages(s)
            one(what, "none")
            s:step(5)
            eq(#fulls(), 0, what .. ", full refreshes later")
            noErrors(s)
        end
    end
    -- After a second Play, two messages cover the book.
    local s = open{cached = false}
    s:play()
    s:step(1)
    s:playTap()
    s:step(0.5)
    s.workers[1]:fail("no timing data")
    s:step(1)
    eq(#s.messages, 2, "a second Play, messages")
    eq(#fulls(), 0, "a second Play, under the messages")
    closeMessages(s)
    one("a second Play, once the messages go", "none")
    noErrors(s)
    -- Without a message: the start itself breaks, or sleep cancels the load
    -- and leaves the page up.
    for _, how in ipairs{"broken start", "sleep"} do
        local s = open{cached = false, settings = KEEP}
        s:play()
        s:step(1)
        eq(#fulls(), 0, how .. ", while it loads")
        if how == "sleep" then s.app:onSuspend()
        else
            s.app._startSmilPlayback = function() error("invented") end
            s.workers[1]:finish()
        end
        s:step(1)
        eq(#s.messages .. " " .. #s.streams, "0 0", how .. ", messages and streams")
        one(how, "none")
    end
    -- Stop while the first highlight is still missing.
    s = open{saved = A8, page = 5, settings = KEEP}
    s.settles = 0.2
    s:play()
    s:step(0.1)
    eq(#fulls(), 0, "before Stop")
    local stopped = W.now()
    s.app:stopReadAlong()
    s:step(5)
    eq(one("Stop", "none").at, stopped, "Stop, the frame of the full refresh")
    noErrors(s)
end)

W.case("a second action before the first highlight keeps the one full refresh", function()
    for _, second in ipairs{"double tap", "part change"} do
        -- The first part ends about two seconds after 62 s.
        local tap = second == "double tap"
        local s = open{saved = tap and A8 or {audio = "/b/one.mp4", pos = 62}, page = 1}
        s.settles = tap and 1.5 or 2.5
        s:play()
        s:step(tap and 0.9 or 2.3)
        if tap then s:doubleTap("b3") end
        s:step(1.4)
        eq(#fulls(), 0, second .. ", while the new page settles")
        s:step(2.5)
        eq(#s.streams, 2, second .. ", two streams")
        one(second, tap and "b3" or "b14", tap and 4 or 7)
        s:step(5)
        eq(#fulls(), 0, second .. ", full refreshes later")
        noErrors(s)
    end
end)

W.case("Play on another page than the prepared one: the full refresh comes with the start", function()
    local s = prepared{saved = A8, page = 2}
    s:turnTo(5)
    s:step(1)
    fulls()
    s:playTap()
    s:step(1)
    eq(string.format("%.2f", one("Play", "none", 5).at - s.streams[1].spawned_at), "0.05", "after the audio")
    s:step(5)
    eq(#fulls(), 0, "with narration's page turn")
    noErrors(s)
end)

W.case("no full refresh by itself while paused or after sleep", function()
    local function pausedEarly()
        local s = open{saved = A8, page = 5}
        s.settles = 0.6
        s:play()
        s:step(0.2)
        s.ms:pause()
        return s
    end
    local s = pausedEarly()
    s:step(6)
    eq(#fulls(), 0, "paused")
    s.ms:resume()
    s:step(3)
    one("Play goes on with the start", "a8", 2)
    noErrors(s)
    -- A dialog the reader closes meanwhile takes it.
    s = pausedEarly()
    local dialog = Widget:new{}
    ui:show(dialog)
    s:step(1)
    ui:close(dialog)
    s:step(1)
    eq(#fulls(), 1, "a dialog closed while paused")
    s.ms:resume()
    s:step(3)
    eq(#fulls(), 0, "Play after it")
    noErrors(s)
    -- A notice that goes by itself does not take it. One tapped away does.
    for _, tapped in ipairs{false, true} do
        s = open{cached = false, saved = A8, page = 5}
        s.settles = 0.6
        s:play()
        s:step(1)
        s:playTap()
        s:step(0.5)
        local notice
        for w in pairs(s.windows) do
            if w.text == "Still loading. Playback starts when ready." then notice = w end
        end
        s.workers[1]:finish()
        for _ = 1, 100 do
            if s.ms.state == "playing" then break end
            s:step(0.01)
        end
        s:step(0.1)
        assert(s:press(164), "the headphone button")
        eq(s.ms.state .. " " .. s:shownHighlight(), "paused none", "paused before the first highlight")
        s:step(1)
        eq(#fulls(), 0, "paused under the notice")
        if tapped then notice:onTapClose() else ui:close(notice) end
        s:step(1)
        eq(#fulls(), tapped and 1 or 0, "paused, the notice " .. (tapped and "tapped away" or "gone by itself"))
        assert(s:press(164), "the headphone button again")
        s:step(3)
        if tapped then eq(#fulls(), 0, "Play after the tap") else one("Play after the notice", "a8", 2) end
        noErrors(s)
    end
    -- So does the wake, which stock refreshes in full.
    s = pausedEarly()
    local cover = Widget:new{name = "ScreenSaver", covers_fullscreen = true}
    ui:show(cover)
    s:step(6)
    ui:close(cover)
    s:step(1)
    eq(#fulls(), 0, "after the wake")
    s.ms:resume()
    s:step(3)
    eq(#fulls(), 0, "Play after the wake")
    noErrors(s)
end)

W.case("a separate audio file: the notice's own full refresh, once it plays", function()
    local plain = dofile
    dofile = function(file) -- luacheck: ignore
        if not file:find("m4bparser.lua", 1, true) then return plain(file) end
        return {new = function() return {parse = function() return {} end, extractCoverArt = noop} end}
    end
    local s = open()
    s.app.media_engine = s.engine
    s.app:_playAudioFile("/c/other.mp4")
    s:step(3)
    dofile = plain -- luacheck: ignore
    eq(one("a separate audio file", "none").audio, true, "audio runs by then")
    noErrors(s)
end)

W.case("Play after Stop gets a new refresh when the player stays", function()
    local s = open{saved = A8, page = 2, settings = {keep_media_overlay_bar = true}}
    s:play()
    s:step(5)
    eq(#fulls(), 1, "first Play")
    s.app:stopReadAlong()
    s:step(1)
    s:playTap()
    s:step(1)
    local got = fulls()
    eq(#got, 1, "new full refresh")
    eq(got[1].highlight, "a10", "the sentence reached before Stop")
    noErrors(s)
end)

W.case("the start owns the refresh even without a notice or a visible player", function()
    local s = open{settings = {player_opens_as = "none"}}
    s.app:_startSmilPlayback(S.BOOK, nil, true)
    s:step(1)
    assert(s.ms.playback_bar._none, "No player")
    eq(s:count("notice"), 0, "no notice")
    local got = fulls()
    eq(#got, 1, "full refreshes")
    eq(got[1].highlight, "a1", "the first sentence")
    noErrors(s)
end)

W.case("headphone buttons cannot start a stopped session and resume stays quiet", function()
    local s = open()
    eq(s:press(164), false, "before Play")
    s:play()
    s:step(1)
    eq(#fulls(), 1, "first Play")
    assert(s:press(164))
    s:step(1)
    eq(s.ms.state, "paused", "headphone pause")
    assert(s:press(164))
    s:step(1)
    eq(s.ms.state, "playing", "headphone resume")
    eq(#fulls(), 0, "headphone pause and resume")
    noErrors(s)
end)

W.case("Play after Stop on another page: one full refresh, on the page of its sentence", function()
    for _, page in ipairs{1, 4} do
        local s = open{saved = A8, page = 2, settings = KEEP}
        s:play()
        s:step(5)
        one("the first Play", "a8")
        s.app:stopReadAlong()
        s:step(1)
        s:turnTo(page)
        s:step(1)
        fulls()
        s:playTap()
        s:step(1)
        local got = one("Play after Stop, from page " .. page, "a10", 3)
        inTime(s, nil, 0.05, "Play after Stop, from page " .. page)
        assert(got.at - s.streams[2].spawned_at <= 0.0501, "with the start")
        s:step(3)
        eq(#fulls(), 0, "full refreshes later")
        noErrors(s)
    end
end)

W.case("the player's close button cancels a waiting selection and pays its full refresh once", function()
    for _, state in ipairs{"playing", "paused", "prepared", "stopped"} do
        for _, keep in ipairs{true, false} do
            if keep or state == "playing" or state == "paused" then
                local what = state .. (keep and ", Keep the audiobook bar" or "")
                local s
                if state == "prepared" then
                    s = prepared{saved = A8, page = 2}
                else
                    s = open{saved = A8, page = 2, settings = {keep_media_overlay_bar = keep}}
                    s:play()
                    s:step(2)
                    if state == "paused" then s.ms:pause() end
                    if state == "stopped" then s.app:stopReadAlong() end
                    s:step(0.5)
                end
                local before = #s.streams
                local sheet = Widget:new{}
                ui:show(sheet)
                s:step(0.1)
                fulls()
                ui:close(sheet)
                s.app:_playAfterSelectionCloses(s:word("a6"))
                s:step(0.1)
                s.ms.playback_bar.on_close()
                s:step(3)
                eq(#s.streams, before, what .. ", audio started")
                one(what, "none")
                noErrors(s)
            end
        end
    end
end)

T.finish()
