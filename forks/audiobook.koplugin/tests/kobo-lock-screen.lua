-- run-host:
-- covers: forks/audiobook.koplugin/*.lua
-- tier: read-along
-- The listening lock screen (R75 12.3, lockscreen.lua) with the real player
-- (audiobookplayer.lua, playerbar.lua), the real timers of sleep after pause
-- (pausedsleep.lua) and main.lua's real sleep-cover override, on a fake
-- KOReader that keeps a window stack and counts what reaches the panel:
--   * power: a short press while narration plays locks, another unlocks; a
--     2 s hold is unchanged from stock (KOReader powers off), locked or
--     not, with no lock or unlock first; not playing (or text-to-speech):
--     as before;
--   * cover: closing locks, opening unlocks; a press under a closed cover
--     does nothing;
--   * the lock: light off, the cover, clock and battery, the bar in
--     lock-screen mode on top; KOReader's auto-sleep and standby held off;
--     one full refresh in, one full refresh out;
--   * taps on the light and the bar work, all else is ignored; page buttons reach
--     the reader; the page buttons still find the player in front;
--   * the book advances underneath without a refresh; the unlock shows the
--     narrated sentence (after going back to it when browsed away: retried
--     once, then another way, never shown as followed when it didn't land);
--     a sleep or a close during that wait releases everything at once;
--   * a sheet left over the book closes on unlock: the page is what shows;
--   * the clock refreshes once a minute in its own rectangle; the battery
--     when it changes;
--   * edge cases: pause, end of book (bar kept or gone), the output drop,
--     the sleep timer pausing or suspending, the paused-sleep timeout and
--     its wake on the book page, rotation, a charger (no USB storage popup),
--     the book closed, the window closed by someone else, a failed lock;
--   * nothing is persisted, and every hold is undone on each path;
--   * an error in lockscreen.lua, or a missing lockscreen.lua or pausedsleep.lua, never stops the start,
--     the cover's sleep and wake, or the close.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, L = T.check, T.use("lock-screen")()
local UI, Geom, Widget, Device, LockScreen, PS, PageButtons = L.UI, L.Geom, L.Widget, L.Device, L.LockScreen, L.PS, L.PageButtons
local p, bar, ms, plugin, reader, opts, share, counts = L.p, L.bar, L.ms, L.plugin, L.reader, L.opts, L.share, L.counts
local reset, advance, powerPress, gesture, at = L.reset, L.advance, L.powerPress, L.gesture, L.at

local setDirty = UI.setDirty
--- Holds released: the light, auto-sleep, standby, the filter, the timers.
local function checkReleased(what, light)
    check(not LockScreen.isLocked(), what .. ": unlocked")
    check(L.powerd.is_fl_on == light, what .. ": light " .. tostring(light))
    check(L.share.pause_auto_suspend == false, what .. ": KOReader's auto-sleep back")
    check(UI._prevent_standby_count == 0, what .. ": standby allowed again")
    check(UI.setDirty == setDirty, what .. ": setDirty restored")
    check(not PS.isActive(), what .. ": paused-sleep timers off")
    check(not L.inStack(L.lockWindow() or {}) and not L.stackNames():find("audiobook_lock_screen"), what .. ": window gone")
    check(not p:isLockScreenMode(), what .. ": the player left lock-screen mode")
    check(UI.event_handlers.UsbPlugIn
        and not tostring(debug.getinfo(UI.event_handlers.UsbPlugIn, "S").source):find("lockscreen"),
        what .. ": USB handler restored")
end

-- ════════════════════════════════════════════════════════════════════════
-- 0. main.lua's own start loads the listening lock screen once per run and hooks the power button.
reset(true)
powerPress()
check(LockScreen.isLocked() and counts.sleeps == 0, "main.lua installs the power hook")
LockScreen.unlock("test")
L.App.init(plugin)
check(package.loaded["audiobook_lockscreen"] == LockScreen, "main.lua loads lockscreen.lua once per run")
check(package.loaded["audiobook_pausedsleep"] == PS, "main.lua loads pausedsleep.lua once per run: its wake flag outlives a reopened book")
-- 1. Not playing: power and cover behave as before.
reset()
ms.state = "paused"
powerPress()
check(counts.sleeps == 1 and not LockScreen.isLocked(), "paused: the power press sleeps as before")
L.resume()
reset()
ms.state = "paused"
UI.event_handlers.SleepCoverClosed()
check(counts.sleeps == 1 and not LockScreen.isLocked(), "paused: the cover sleeps as before")
UI.event_handlers.SleepCoverOpened()
check(counts.wakes == 1, "paused: the cover wakes as before")
-- Text-to-speech keeps the old behavior (it has no taller bar).
reset()
p.tts_mode = true
powerPress()
check(counts.sleeps == 1 and not LockScreen.isLocked(), "text-to-speech: the power press sleeps as before")
p.tts_mode = nil

-- 2. A 2 s hold, while playing: unchanged from stock (KOReader powers off).
reset()
powerPress(2.1)
check(counts.poweroff == 1 and not LockScreen.isLocked() and counts.sleeps == 0,
    "a long press: unchanged from stock (power-off), no lock")

-- 2b. Locked, a 2 s hold: unchanged from stock. The power-off runs during
-- the hold; the lock code neither unlocks nor locks first.
reset()
powerPress()
UI:repaint()
UI.event_handlers.PowerPress()
advance(2.1)
check(counts.poweroff == 1 and LockScreen.isLocked() and counts.sleeps == 0,
    "locked, a 2 s hold: stock power-off, no unlock first")
UI.event_handlers.PowerRelease()
check(LockScreen.isLocked() and counts.sleeps == 0 and L.powerd.is_fl_on == false,
    "its release is KOReader's: no unlock, no lock, the light still off")
LockScreen.uninstall(plugin) -- the power-off's Close reaches main.lua's CloseDocument
check(not LockScreen.isLocked() and L.powerd.is_fl_on == false and L.powerd.fl_was_on == true,
    "powering off: the light stays off; the user's light is kept for the boot")
check(share.pause_auto_suspend == false and UI._prevent_standby_count == 0, "powering off: holds released")

-- 3. A short press while playing locks.
reset()
L.cover_loads = 0
local stock_paints = reader.paints or 0
powerPress()
check(LockScreen.isLocked(), "a short press while playing locks")
check(counts.sleeps == 0 and counts.poweroff == 0, "no sleep, no power-off")
check(L.powerd.is_fl_on == false and L.powerd.fl_was_on == true, "light off; the wake and unlock know it was on")
check(share.pause_auto_suspend == true and UI._prevent_standby_count == 1, "auto-sleep and standby held off")
check(PS.isActive(), "the paused-sleep timers run")
check(L.stackNames() == "reader,audiobook_lock_screen,player", "lock screen above the reader, the player on top: " .. L.stackNames())
check(p:isLockScreenMode() and p:isExpanded() and not bar.L.collapse, "the bar: lock-screen mode, expanded, no ⌄")
check(opts.corner_audio_player == true, "the corner choice is not saved")
local sent, painted = UI:repaint()
check(#sent == 1 and sent[1].mode == "full" and sent[1].region.w == L.W and sent[1].region.h == L.H,
    "entering: one full refresh")
check((reader.paints or 0) == stock_paints, "the reader is not painted under the lock screen")
local win = L.lockWindow()
check(painted[1] == win and painted[2] == p, "the lock screen and the bar are painted")
check(L.cover_loads == 1 and win.cover_rect and win.cover_rect.y - win.cover_rect.edge == 120,
    "the cover at the mock's top (60 css px)")
check(win.cover_rect.h == 1036 and win.cover_rect.w == 691 and win.cover_rect.x == math.floor((L.W - 691) / 2),
    "the standalone cover fits the box with its border, aspect kept")
check(win.cover_rect.y + win.cover_rect.h + win.cover_rect.edge + 104 == L.H - 416, "52 css px above the bottom player")
check(win.clock_rect.x == 48 and win.clock_rect.y == 32 and win._clock_str == "09:41", "the clock, top left")
check(win.battery_rect.x + win.battery_rect.w == L.W - 48 and win._bat_level == 72, "the battery, top right")

T.eq(L.coverCorner(win), 0, "the plain cover border is painted, with square corners")

-- 4. Only taps inside the round light button and on bar controls work.
local n_g = #L.reader_gestures
L.powerd.fl_intensity, L.powerd.fl_warmth = 37, 64
gesture("tap", 672, 92) -- inside the bounding square but outside the circle
gesture("tap", 674, 52)
gesture("hold", 632, 52)
gesture("hold_release", 632, 52)
gesture("swipe", 632, 52)
check(not L.powerd.is_fl_on and #L.reader_gestures == n_g, "misses and other gestures are swallowed")
check(gesture("tap", 632, 52) and L.powerd.is_fl_on, "the sun turns the light on")
check(gesture("tap", 632, 52) and not L.powerd.is_fl_on, "the second tap turns it off")
check(L.powerd.fl_intensity == 37 and L.powerd.fl_warmth == 64 and L.powerd.fl_was_on and L.settings_writes == 0,
    "the light level, warmth and wake state are untouched")
check(gesture("tap", 600, 500) and #L.reader_gestures == n_g, "a tap on the cover is ignored")
check(gesture("swipe", 600, 300) and #L.reader_gestures == n_g, "a swipe is ignored")
check(gesture("hold", 100, 60) and #L.reader_gestures == n_g, "a hold on the clock row is ignored")
gesture("hold_release", 100, 60)
local B = bar.L
local x, y = at(B.play)
check(gesture("tap", x, y) and ms.state == "paused", "the play pill pauses")
check(LockScreen.isLocked() and PS.isActive(), "paused: still locked, timers run")
check(gesture("tap", x, y) and ms.state == "playing", "and plays again")

-- 5. Page buttons reach the reader; the page buttons find the player in front.
local n_k = #L.reader_keys
p:handleEvent{ handler = "onKeyPress", args = { { RPgFwd = true, key = "RPgFwd" } } }
check(#L.reader_keys == n_k + 1, "a page key goes on to the reader")
check(PageButtons.player() == p, "the page buttons still drive the player while locked")

-- 6. The book advances underneath with no refresh.
UI:repaint()
local before = reader.paints or 0
UI:setDirty(reader, "partial")                                    -- a page turn
UI:setDirty(reader, function() return "ui", Geom:new{ x = 0, y = 200, w = L.W, h = 90 } end) -- the sentence
UI:setDirty("all", "ui")                                          -- MediaSync's relayout
UI:setDirty(reader, "full")                                       -- the periodic full flash
sent, painted = UI:repaint()
check(#sent == 0 and #painted == 0, "page turns, highlight and relayouts send nothing to the panel")
check((reader.paints or 0) == before and UI._dirty[reader], "the reader is not painted, but stays marked")
-- The bar's own ticks still go out, in the bar.
p:updateTimeDisplay(725, 2470)
sent = UI:repaint()
check(#sent >= 1, "the bar's clock ticks")
for _, r in ipairs(sent) do
    check(r.region.y >= L.H - 416 and r.mode == "fast", "only inside the bar, fast")
end
-- The player's form-change path ("all" with a region) repaints the bar only.
UI:setDirty("all", function() return "ui", Geom:new{ x = 0, y = L.H - 416, w = L.W, h = 416 } end)
sent, painted = UI:repaint()
check(#sent == 1 and sent[1].region.y == L.H - 416 and sent[1].mode == "ui", "a bounded 'all' stays bounded")
check(painted[1] == win, "and never paints the reader")

-- 7. The clock: once a minute, its own rectangle.
UI:repaint()
local before_clock = win._clock_str
advance(60 - math.floor(L.clock()) % 60 - 1.5)
sent = UI:repaint()
check(#sent == 0 and win._clock_str == before_clock, "nothing inside the minute")
advance(2)
sent = UI:repaint()
check(#sent == 1 and sent[1].mode == "ui" and win._clock_str == os.date("%H:%M", L.BASE + math.floor(L.clock()))
    and win._clock_str ~= before_clock, "the next minute: one refresh")
check(sent[1].region.y == win.clock_rect.y and sent[1].region.h == win.clock_rect.h
    and sent[1].region.x == win.clock_rect.x and sent[1].region.w <= L.W / 2, "in the clock's rectangle")
L.powerd.capacity = 71
advance(60)
sent = UI:repaint()
check(#sent == 2, "clock and battery the same minute: two small rectangles")
advance(60)
sent = UI:repaint()
check(#sent == 1 and sent[1].region.x < win.clock_rect.x + win.clock_rect.w, "the clock again")
L.powerd.capacity = 70
advance(30)
check(#UI:repaint() == 0, "a battery change waits for the minute")
advance(30)
sent = UI:repaint()
check(#sent == 2, "clock and battery: two small rectangles")

-- 8. Controls lock: the bar's lock works as built, nothing else changes.
x, y = at(B.lock)
check(gesture("tap", x, y) and p:isControlsLocked(), "the Lock chip locks the controls")
x, y = at(B.play)
check(gesture("tap", x, y) and ms.state == "playing", "a locked control ignores taps")
check(gesture("tap", 600, 500) and #L.reader_gestures == n_g, "outside: still ignored")
UI:repaint()
x, y = at(B.lock)
gesture("touch", x, y); advance(0.25)
sent = UI:repaint()
check(#sent == 1 and sent[1].mode == "fast" and sent[1].region.w == B.lock.w, "hold fill: the chip only")
advance(0.3)
check(not p:isControlsLocked(), "500 ms hold unlocks the controls")
gesture("hold_release", x, y)
check(LockScreen.isLocked(), "still on the lock screen")
UI:repaint()

-- 9. Another short press unlocks: one full refresh to the page.
local hooks_before = L.hook_calls
powerPress()
sent, painted = UI:repaint()
checkReleased("power unlock", true)
check(#sent == 1 and sent[1].mode == "full" and sent[1].region.w == L.W, "leaving: one full refresh")
check(painted[1] == reader, "the page is painted")
check(L.stackNames() == "reader,player", "the stack is as it was")
check(p._tiny and not p:isExpanded(), "the player is back to the corner")
check(L.hook_calls == hooks_before + 1, "KOReader's auto-sleep counts from the unlock")
check(ms.returned == 0, "following narration: no jump needed")
check(L.settings_writes == 0, "nothing was saved")
check(#UI._task_queue == 0, "no clock left scheduled")

-- A temporary light must not become the reader's light on unlock or wake.
for _, sleep in ipairs{ false, true } do
    reset()
    L.powerd.is_fl_on, L.powerd.fl_was_on = false, false
    powerPress()
    UI:repaint()
    gesture("tap", 632, 52)
    check(L.powerd.is_fl_on and not L.powerd.fl_was_on, "the light is on just for the lock screen")
    if sleep then
        L.suspend()
        check(not L.powerd.is_fl_on and not L.powerd.fl_was_on, "suspend leaves the light off")
        L.resume()
    else
        powerPress()
    end
    checkReleased("light originally off", false)
    check(L.powerd.fl_intensity == 37 and L.powerd.fl_warmth == 64 and L.settings_writes == 0, "levels unchanged")
end

-- 10. Browsed away: the unlock goes back to the sentence first, then one refresh.
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
powerPress()
check(ms.returned == 1 and LockScreen.isLocked(), "back to the narrated sentence, still covered")
sent = UI:repaint()
check(#sent == 0, "the jump draws nothing")
advance(0.31)
sent = UI:repaint()
check(#sent == 0, "its highlight repaint draws nothing")
powerPress(0.05)
check(LockScreen.isLocked(), "a press during that wait does not re-lock or double-unlock")
advance(0.2)
sent, painted = UI:repaint()
checkReleased("browsed-away unlock", true)
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "then one full refresh to that page")

-- 10b. A sleep during that wait: everything released at once, the reveal dropped.
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
powerPress()
check(LockScreen.isLocked() and LockScreen.state().unlocking, "waiting for the page to settle")
UI:suspend()
advance(0)
check(counts.sleeps == 1, "a real sleep in the wait")
checkReleased("sleep during the wait", false)
local function fullsIn(list)
    local n = 0
    for _, r in ipairs(list) do if r.mode == "full" then n = n + 1 end end
    return n
end
L.log = {}
advance(1)
UI:repaint()
check(fullsIn(L.log) == 0 and L.inStack(L.screensaver), "the dropped reveal draws nothing under the sleep screen")
L.resume()
UI:repaint()
-- The book closed during the wait.
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
powerPress()
LockScreen.uninstall(plugin)
checkReleased("closed during the wait", true)
UI:repaint()
L.log = {}
advance(1)
UI:repaint()
check(fullsIn(L.log) == 0, "the dropped reveal sends nothing later")
-- The cover closed again during the wait: stays locked.
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
powerPress()
UI.event_handlers.SleepCoverClosed()
advance(1)
check(LockScreen.isLocked() and not LockScreen.state().unlocking and counts.sleeps == 0,
    "the cover closed in the wait: still locked")
UI.event_handlers.SleepCoverOpened()
advance(1)
check(not LockScreen.isLocked(), "opening it unlocks")

-- 10c. The way back fails: tried once more, then another way, and only then
-- the page. Never shown as following narration when it doesn't.
local real_return = ms.returnToNarration
local tries = 0
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
ms.returnToNarration = function(self)
    tries = tries + 1
    if tries == 1 then return false end
    return real_return(self)
end
powerPress()
check(tries == 2 and LockScreen.isLocked(), "a failed return is tried once more, still covered")
advance(0.5)
sent, painted = UI:repaint()
checkReleased("refocused on the retry", true)
check(not plugin._readaloud_browsing_away and LockScreen.lastRefocus() == true, "the page follows narration")
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "then one full refresh to the page")
-- Reported done, but the view did not land (still browsing away after the wait).
tries = 0
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
ms.returnToNarration = function(self)
    tries = tries + 1
    if tries == 1 then
        plugin._readaloud_browsing_away = false
        UI:scheduleIn(0.35, function() plugin._readaloud_browsing_away = true end)
        return true
    end
    return real_return(self)
end
powerPress()
advance(0.5)
check(tries == 2 and LockScreen.isLocked() and #UI:repaint() == 0, "it did not land: tried again, still covered")
advance(0.5)
UI:repaint()
check(not LockScreen.isLocked() and not plugin._readaloud_browsing_away, "then shown, on the sentence")
-- Both fail (false, then an error): the sentence at the audio's time.
tries = 0
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
local navs, views = {}, 0
ms.returnToNarration = function()
    tries = tries + 1
    if tries == 1 then return false end
    error("no cue")
end
ms.timing_data = { { fragment_id = "s1" }, { fragment_id = "s2" } }
ms.media_engine = { getPosition = function() return 42 end }
ms._findSentenceAtTime = function(_, t) return t == 42 and 2 or nil end
ms.navigateToSentenceEntry = function(_, entry)
    navs[#navs + 1] = entry.fragment_id
    UI:setDirty(reader, "partial")
    return true
end
ms.refreshCueForView = function() views = views + 1; plugin._readaloud_browsing_away = false end
powerPress()
check(tries == 2 and navs[1] == "s2" and LockScreen.isLocked(), "both failed: the sentence at the audio's time, covered")
check(#UI:repaint() == 0, "that jump draws nothing")
advance(0.5)
sent, painted = UI:repaint()
check(views == 1 and not LockScreen.isLocked() and not plugin._readaloud_browsing_away,
    "checked against the view, then shown")
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "one full refresh to the page")
-- Every way fails: shown as browsed away, with Return to narration up.
tries = 0
reset()
p:setReturnHint(false)
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
ms.navigateToSentenceEntry = function() return false end
powerPress()
sent, painted = UI:repaint()
check(tries == 2 and not LockScreen.isLocked() and LockScreen.lastRefocus() == false, "no way back: unlocked")
check(plugin._readaloud_browsing_away == true and p._return_hint_active, "shown as browsed away, the return target up")
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "one full refresh")
ms.returnToNarration, ms.navigateToSentenceEntry, ms.refreshCueForView = real_return, nil, nil
ms.timing_data, ms.media_engine, ms._findSentenceAtTime = nil, nil, nil
p:setReturnHint(false)

-- 11. The cover: closing locks, a press under it does nothing, opening unlocks.
reset()
UI.event_handlers.SleepCoverClosed()
check(LockScreen.isLocked() and counts.sleeps == 0 and Device.is_cover_closed == true,
    "closing the cover while playing locks (no sleep)")
check(not plugin._prevented_lid_suspend, "the old lid block is not used")
UI:repaint()
powerPress()
check(LockScreen.isLocked() and counts.sleeps == 0, "a press under the closed cover changes nothing")
UI.event_handlers.SleepCoverOpened()
sent = UI:repaint()
checkReleased("cover unlock", true)
check(Device.is_cover_closed == false and counts.wakes == 0, "opening unlocks, no resume")
check(#sent == 1 and sent[1].mode == "full", "one full refresh")
-- Locked by power, then the cover closes and opens: unlocks on open.
reset()
powerPress()
UI.event_handlers.SleepCoverClosed()
check(LockScreen.isLocked() and counts.sleeps == 0, "cover over a power lock: stays locked")
UI.event_handlers.SleepCoverOpened()
check(not LockScreen.isLocked(), "opening it unlocks")

-- 12. Paused while locked: the 15-minute timer sleeps; the wake shows the page.
reset()
powerPress()
UI:repaint()
plugin._prevented_lid_suspend = true -- as if the old lid block were up
ms.state = "paused"
PS.notePlayState(false)
advance(899)
check(LockScreen.isLocked() and counts.sleeps == 0, "paused: locked, no sleep before 15 min")
L.log = {}
advance(2)
check(counts.sleeps == 1, "paused 15 min: real sleep")
check(plugin._prevented_lid_suspend == false, "before_sleep cleared the lid block")
check(not LockScreen.isLocked() and not L.stackNames():find("audiobook_lock_screen"), "the lock ended at the Suspend")
check(share.pause_auto_suspend == false and UI._prevent_standby_count == 0, "auto-sleep and standby released")
check(L.powerd.fl_was_on == true, "the wake will restore the light")
local fulls = 0
for _, r in ipairs(L.log) do if r.mode == "full" then fulls = fulls + 1 end end
check(#L.log == 1 and fulls == 1, "only the sleep screen's own refresh: " .. #L.log)
check(#UI:repaint() == 0, "the quiet unlock sends nothing after it")
check(PS.wokeFromTimeout(), "the wake is marked as the timer's")
L.resume()
sent, painted = UI:repaint()
check(L.powerd.is_fl_on and not LockScreen.isLocked(), "awake: light on, not locked")
check(painted[1] == reader and L.stackNames() == "reader,player", "the wake shows the book page")
check(p._tiny and not p:isLockScreenMode(), "the player in its book form")
-- A power press now is an ordinary press again (narration paused): sleep.
powerPress()
check(counts.sleeps == 2 and not LockScreen.isLocked(), "after the wake, paused: the press sleeps as before")
L.resume()

-- 12b. A sleep with no sleep screen ("leave the screen as it is"): the page
-- is drawn under the dark light before the device sleeps.
reset()
powerPress()
UI:repaint()
local saved_suspend = UI.event_handlers.Suspend
UI.event_handlers.Suspend = function()
    counts.sleeps = counts.sleeps + 1
    Device.screen_saver_mode = true
    UI:broadcastEvent{ handler = "onSuspend", args = {} }
end
UI:suspend()
advance(0)
sent, painted = UI:repaint()
check(not LockScreen.isLocked() and L.powerd.is_fl_on == false, "no sleep screen: unlocked, light stays off")
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "the page is drawn once before the sleep")
Device.screen_saver_mode = false
UI.event_handlers.Suspend = saved_suspend

-- 13. Headphones or speaker gone while locked (the R76 pause): 5 minutes.
reset()
powerPress()
ms.state = "paused"
L.connected = false
PS.noteConnection(false)
advance(299)
check(LockScreen.isLocked() and counts.sleeps == 0, "output dropped: still locked")
advance(2)
check(counts.sleeps == 1 and not LockScreen.isLocked(), "5 min without output: real sleep, lock ended")
L.resume()

-- 14. The sleep timer: pausing keeps the lock; "suspend device" ends it quietly.
reset()
powerPress()
p:updateSleepTimer(60, true)
UI:repaint()
ms.state = "paused"                        -- the chip's timer ran out and paused
PS.notePlayState(false)
p:updateSleepTimer(0, false)
check(LockScreen.isLocked() and PS.isActive(), "the sleep timer paused: still locked, timers run")
UI:suspend()                               -- its "suspend device" choice
advance(0)
check(counts.sleeps == 1 and not LockScreen.isLocked(), "a sleep by another path ends the lock")
check(not PS.wokeFromTimeout(), "not marked as the timer's wake")
L.resume()
sent, painted = UI:repaint()
check(painted[1] == reader, "the wake shows the book page")

-- 15. End of book: the bar stays (stopped) -> locked; the bar goes -> unlock.
reset()
powerPress()
UI:repaint()
ms.state = "stopped"
PS.notePlayState(false)
check(LockScreen.isLocked(), "end of book, bar kept: still locked")
advance(901)
check(counts.sleeps == 1 and not LockScreen.isLocked(), "and the 15 minutes apply")
L.resume()
reset()
powerPress()
UI:repaint()
ms.state = "stopped"
p:hide()
ms.playback_bar = nil
advance(0)
sent, painted = UI:repaint()
checkReleased("bar gone", true)
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "the bar gone: one full refresh to the page")
p.visible = true
-- A chapter end while locked: the title row repaints, nothing else.
reset()
powerPress()
UI:repaint()
p:updateChapterTitle("9. Chapter Nine")
UI:setDirty("all", "ui") -- the page relayout of the new chapter
sent = UI:repaint()
check(#sent == 1 and sent[1].region.y == L.H - 416 + B.r1.y and sent[1].region.h == B.r1.h,
    "chapter end: the title row only")
check(LockScreen.isLocked(), "still locked")

-- 16. Rotation while locked: one full refresh, laid out again, still locked.
UI:repaint()
L.size(1680, 1264)
p:_doRebuild(L.W, L.H)
UI:onRotation()
check(LockScreen.isLocked() and win ~= nil, "rotated: still locked")
win = L.lockWindow()
local last = L.log[#L.log]
check(last and last.mode == "full" and last.region.w == L.W, "rotation: one full refresh")
check(win.dimen.w == 1680 and win.cover_rect and win.cover_rect.h <= 1264 - 416 - 120 - 104 + 1,
    "the cover fits the landscape room")
T.eq(L.coverCorner(win), 0, "the plain cover border is painted, with square corners")
gesture("tap", 632, 52)
check(not L.powerd.is_fl_on, "portrait light target is gone")
gesture("tap", 840, 52)
check(L.powerd.is_fl_on, "the light is centered in landscape")
UI:setDirty(reader, "partial")
check(#UI:repaint() == 0, "and the page stays covered after it")
L.size(1264, 1680)
p:_doRebuild(L.W, L.H)
UI:onRotation()
T.eq(L.coverCorner(win), 0, "the plain cover border is painted, with square corners")
LockScreen.unlock("test")
UI:repaint()

-- 17. A charger while locked: charging only, no USB-storage popup.
reset()
powerPress()
UI:repaint()
L.powerd.charging = true
UI.event_handlers.UsbPlugIn()
check(counts.mass_storage == 0 and counts.charging == 1, "plugged in while locked: no storage popup")
check(Device.screen_saver_lock == false, "the flag is back")
sent = UI:repaint()
check(#sent == 1 and sent[1].mode == "ui" and sent[1].region.y == win.battery_rect.y, "the battery shows it")
check(LockScreen.isLocked() and counts.sleeps == 0, "still locked, awake")
LockScreen.unlock("test")
UI.event_handlers.UsbPlugIn()
check(counts.mass_storage == 1, "unlocked: the plug behaves as before")

-- 18. The book closes while locked (main.lua's CloseDocument).
reset()
powerPress()
UI:repaint()
plugin:onCloseDocument()
sent = UI:repaint()
checkReleased("book closed", true)
check(#sent <= 1, "no extra refresh of its own")
check(UI.event_handlers.PowerRelease and not LockScreen.isLocked(), "power hook removed with the last owner")
powerPress()
check(counts.sleeps == 1, "after the close the press is stock")
L.resume()

-- The plugin's window torn down without a CloseDocument (an exit, another book).
reset()
powerPress()
UI:repaint()
plugin:onCloseWidget()
checkReleased("plugin closed", true)

-- 19. The window closed by someone else (KOReader tearing down).
reset()
powerPress()
UI:repaint()
UI:close(L.lockWindow())
checkReleased("window closed", true)

-- 20. A failed lock leaves nothing held, and a sheet as it was.
reset()
local kept = Widget:new{ name = "kept" }
UI:show(kept)
local orig_mode = p.setLockScreenMode
p.setLockScreenMode = function(self, on) if on then error("boom") end return orig_mode(self, on) end
powerPress()
p.setLockScreenMode = orig_mode
check(counts.sleeps == 1, "a failed lock falls back to the stock sleep")
check(L.inStack(kept), "a failed lock leaves the sheet open")
L.resume()
checkReleased("failed lock", true)

-- 21. A sheet open over the book: the listening lock screen covers it, and the unlock
-- shows the page (the sheet closes). What is on screen: the windows from
-- the topmost full-screen one up.
local function onScreen()
    local stack, start = UI._window_stack, 1
    for i = #stack, 1, -1 do if stack[i].widget.covers_fullscreen then start = i; break end end
    local t = {}
    for i = start, #stack do
        local w = stack[i].widget
        t[#t + 1] = w.name or (w == p and "player") or "?"
    end
    return table.concat(t, ",")
end
reset()
local sheet = Widget:new{ name = "sheet", covers_fullscreen = false }
function sheet:onCloseWidget() self.closed = true end
UI:show(sheet)
UI:repaint()
powerPress()
check(onScreen() == "audiobook_lock_screen,player", "locked: the lock screen and the bar: " .. onScreen())
UI:repaint()
powerPress()
sent, painted = UI:repaint()
check(onScreen() == "reader,player", "unlocked: the page and the player on screen: " .. onScreen())
check(sheet.closed and not L.inStack(sheet), "the sheet closed")
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "one full refresh, the page painted")
-- The chapter list closes through MediaSync's own closer.
reset()
local menu = Widget:new{ name = "chapters" }
ms._chapter_menu_window = menu
ms._closeModalMenu = function(self)
    local w = self._chapter_menu_window
    self._chapter_menu_window = nil
    UI:close(w)
end
UI:show(menu)
powerPress()
UI:repaint()
powerPress()
UI:repaint()
check(ms._chapter_menu_window == nil and onScreen() == "reader,player", "the chapter list closed by its owner: " .. onScreen())
ms._closeModalMenu = nil
-- Opened from the listening lock screen (the bar's title row), then unlocked.
reset()
powerPress()
UI:repaint()
local sheet2 = Widget:new{ name = "sheet2" }
UI:show(sheet2)
check(onScreen() == "audiobook_lock_screen,player,sheet2", "a sheet from the lock screen: " .. onScreen())
UI:repaint()
powerPress()
sent, painted = UI:repaint()
check(onScreen() == "reader,player" and #sent == 1 and sent[1].mode == "full", "unlocked: the page: " .. onScreen())
-- A sleep while locked: the wake shows the page, not the sheet.
reset()
local sheet3 = Widget:new{ name = "sheet3" }
UI:show(sheet3)
powerPress()
UI:repaint()
UI:suspend()
advance(0)
check(not LockScreen.isLocked() and not L.inStack(sheet3), "the sleep closed the sheet under the sleep screen")
check(#UI:repaint() == 0, "and drew nothing")
L.resume()
UI:repaint()
check(onScreen() == "reader,player", "the wake shows the page: " .. onScreen())
-- A dialog holding typed text stays, with its keyboard.
reset()
local note = Widget:new{ name = "note", _input_widget = {} }
local kb = Widget:new{ name = "VirtualKeyboard" }
UI:show(note)
UI:show(kb)
powerPress()
UI:repaint()
powerPress()
UI:repaint()
check(onScreen() == "reader,player,note,VirtualKeyboard", "typed text kept: " .. onScreen())
UI:close(kb)
UI:close(note)

-- 21b. No player (R79): nothing on screen while narration plays; the lock
-- screen still shows the bar, and the unlock gives nothing back, with the
-- page buttons working throughout.
reset()
p._tiny, p._tall, p._none = false, true, true
p:_applyMinimizedGeometry()
UI:repaint()
check(p:isNoPlayer() and not p:isExpanded() and PageButtons.player() == p, "No player: page keys drive narration")
powerPress()
check(LockScreen.isLocked() and L.stackNames() == "reader,audiobook_lock_screen,player",
    "No player: a short press locks: " .. L.stackNames())
check(p:isLockScreenMode() and p:isExpanded() and not p:isNoPlayer(), "the lock screen shows the bar")
sent, painted = UI:repaint()
check(#sent == 1 and sent[1].mode == "full" and painted[2] == p, "one full refresh; the bar is painted")
x, y = at(bar.L.play)
check(gesture("tap", x, y) and ms.state == "paused", "its play pill pauses")
gesture("tap", x, y)
powerPress()
sent, painted = UI:repaint()
check(not LockScreen.isLocked() and p:isNoPlayer() and not p:isExpanded(), "unlocked: No player again")
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "one full refresh to the page")
check(PageButtons.player() == p, "page keys still drive narration")
check(L.settings_writes == 0, "nothing saved")

-- 22. Nothing is persisted: no settings were written by any lock or unlock.
check(L.settings_writes == 0, "no settings written: " .. L.settings_writes)

-- 23. An error in lockscreen.lua stops there: the plugin starts, the cover still puts the Kobo to sleep
-- and wakes it, and the book still closes.
local function withError(name, run)
    local real, calls = LockScreen[name], 0
    LockScreen[name] = function() calls = calls + 1; error("boom") end
    local ok, err = pcall(run)
    LockScreen[name] = real
    check(calls == 1, name .. " fails once: " .. calls)
    check(ok, "an error in " .. name .. " goes no further: " .. tostring(err))
end
reset()
plugin:onCloseWidget()
local stock_closed, stock_opened = UI.event_handlers.SleepCoverClosed, UI.event_handlers.SleepCoverOpened
local pending, real_pending = 0, plugin._checkPendingAlignedStart
plugin._checkPendingAlignedStart = function() pending = pending + 1 end
plugin._init_ok = nil
withError("install", function() L.App.init(plugin) end)
plugin._checkPendingAlignedStart = real_pending
check(plugin._init_ok and pending == 1, "the plugin starts to the end without the listening lock screen")
check(UI.event_handlers.SleepCoverClosed ~= stock_closed, "with its sleep cover handlers")
UI.event_handlers.SleepCoverClosed()
check(counts.sleeps == 1 and not Device.screen_saver_lock, "closing the cover puts the Kobo to sleep")
UI.event_handlers.SleepCoverOpened()
check(counts.wakes == 1 and not Device.screen_saver_mode, "opening it wakes the Kobo")

reset()
withError("onCoverClosed", function() UI.event_handlers.SleepCoverClosed() end)
check(counts.sleeps == 1 and Device.screen_saver_mode, "onCoverClosed failed while playing: the cover still puts the Kobo to sleep")
withError("onCoverOpened", function() UI.event_handlers.SleepCoverOpened() end)
check(counts.wakes == 1 and not Device.screen_saver_mode and not Device.is_cover_closed,
    "onCoverOpened failed: opening the cover still wakes the Kobo")

for _, close in ipairs{ "onCloseDocument", "onCloseWidget" } do
    reset()
    stock_closed = plugin._orig_sleep_cover_closed
    local stops, real_stop = 0, plugin.stopReadAlong
    plugin.stopReadAlong = function() stops = stops + 1 end
    withError("uninstall", function() plugin[close](plugin) end)
    plugin.stopReadAlong = real_stop
    check(stops == 1, close .. ": narration still stops")
    if close == "onCloseWidget" then
        check(UI.event_handlers.SleepCoverClosed == stock_closed, "and KOReader has its sleep cover handlers back")
    end
    LockScreen.uninstall(plugin)
end

-- 24. lockscreen.lua or pausedsleep.lua cannot be loaded: the plugin starts without it, and the cover still
-- puts the Kobo to sleep while narration is paused, and wakes it.
for _, name in ipairs{ "lockscreen", "pausedsleep" } do
    reset()
    plugin:onCloseWidget()
    local file, key = plugin.path .. "/" .. name .. ".lua", "audiobook_" .. name
    local loaded = package.loaded[key]
    assert(os.remove(file)) -- a link to the checkout's
    local broken = assert(io.open(file, "w")); broken:write("error('boom')\n"); broken:close()
    package.loaded[key], plugin._init_ok, plugin._init_error = nil, nil, nil
    L.App.init(plugin)
    check(plugin._init_ok and not plugin._init_error, name .. ".lua cannot be loaded: the plugin starts")
    check(package.loaded[key] == nil, name .. ".lua is left out")
    ms.state = "paused" -- while it plays, the listening lock screen keeps the Kobo awake
    UI.event_handlers.SleepCoverClosed()
    check(Device.screen_saver_mode and counts.sleeps == 1, "without " .. name .. ".lua the cover puts the Kobo to sleep")
    UI.event_handlers.SleepCoverOpened()
    check(not Device.screen_saver_mode and counts.wakes == 1, "without " .. name .. ".lua opening it wakes the Kobo")
    package.loaded[key] = loaded
end

T.finish()
