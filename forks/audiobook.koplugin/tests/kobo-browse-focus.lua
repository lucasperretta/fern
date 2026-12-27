-- run-host:
-- covers: forks/audiobook.koplugin/focusdim.lua forks/audiobook.koplugin/highlightmanager.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediasync.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- Browsing away from the narrated page and back, on main.lua's own page-turn handler, MediaSync's pause, resume
-- and Return to narration, and HighlightManager's lookup by cue: a page the reader turned to stays undimmed and
-- shows the control; narration that catches up, a turn back and Return paint the cue again; nothing seeks, and
-- the same words elsewhere are not taken for the sentence.
-- Only the geometric range lookup and hardware playback are simulated.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
local k = T.koreader()
package.loaded.logger.warn = function() end -- the plugin's log
local manager = k.ui.manager
T.module("ui/widget/infomessage", {})
T.module("audiobook_gettext", function(x) return x end)
local function noop() end
local page, clock, resumes, jumps, lookalikes = 1, 1, 0, 0, 0
local painted, painted_page, hint
local timers -- what is scheduled, by its delay
function manager:scheduleIn(delay, fn) timers[delay] = fn end
function manager:nextTick(fn) fn() end
function manager:unschedule(fn) for delay, waiting in pairs(timers) do if waiting == fn then timers[delay] = nil end end end

local Audiobook = dofile(T.plugin() .. "/main.lua")
local MediaSync = dofile(T.plugin() .. "/mediasync.lua")
local Highlight = dofile(T.plugin() .. "/highlightmanager.lua")
local doc = {
    getCurrentPage=function() return page end, getCurrentPos=function() return page*100 end,
    clearSelection=noop,
}
local app = setmetatable({
    ui={rolling={}, document=doc}, _init_ok=true,
    getSetting=function(_, key, fallback)
        return key=="aligned_focus_dim" and 55 or fallback
    end,
    _hideReturnToReadAloudButton=function() hint=false end,
    _showReturnToReadAloudButton=function() hint=true end,
}, {__index=Audiobook})
local hm = Highlight:new{plugin=app, ui=app.ui}
local pages = {a=1, b=1, c=2, d=3}
hm._highlightByFragmentId=function(self, _, id)
    if pages[id] ~= page then return false end
    self._pending_boxes = {{x=8,y=10,w=28,h=7}}
    self:_captureViewForBoxes()
    self.is_highlighting = true
    painted, painted_page = id, page
    return true
end
hm._fragmentOnCurrentDoc=function() return true end
hm._highlightSentenceRolling=function()
    lookalikes = lookalikes + 1  -- same wording exists on the wrong page
    return false
end
local clock_engine = {
    BACKENDS={ANDROID="android"}, backend="kobo", getPosition=function() return clock end,
    pause=noop, resume=function() resumes=resumes+1 end,
}
local ms = MediaSync:new{plugin=app, media_engine=clock_engine, highlight_manager=hm}
app.media_sync = ms
ms._gotoSmilFragment=function() jumps=jumps+1;return false end
ms._cacheResolvedXPointer=noop
ms._followSentenceAcrossPages=noop
ms._publishPlayState=noop
ms._refreshPlaybackTimeUi=noop
ms._startSyncLoop=noop
ms._startPositionPoller=noop
ms.overlay_mode = true
ms.state = ms.STATE.PLAYING
ms.timing_data = {}
for i,id in ipairs({"a","b","c","d"}) do
    ms.timing_data[i]={start_time=(i-1)*4,end_time=i*4,text="Repeated phrase.",fragment_id=id}
end
ms._total_sentences = #ms.timing_data
timers={}
local function turn(n)
    local prev=page
    page=n
    app:onPageUpdate(page, prev)
end
local function tick(at)
    clock=at
    ms:_updateHighlightAtTime(clock)
end

tick(1)
check(painted=="a" and hm:_boxesMatchCurrentView(), "narration paints its sentence")
turn(2)
check(hint and not hm:hasHighlights(), "manual page remains undimmed")
tick(5)
check(not hm:hasHighlights() and page==2 and hint, "look-alike text did not resume follow")
tick(9)
check(hm:hasHighlights() and painted=="c" and painted_page==2 and not hint, "catch-up paints on the same page")
ms:pause()
turn(3)
turn(2)
check(hm:_boxesMatchCurrentView() and not hint and ms.state==ms.STATE.PAUSED, "rapid back while paused repaints")
hm:clearHighlights() -- A layout redraw drops coordinates while the cue index stays the same.
ms:resume()
check(resumes==1 and hm:_boxesMatchCurrentView() and painted=="c" and not hint, "same-cue resume repaints")
ms:pause()
turn(1)
ms:resume()
check(resumes==2 and not hm:hasHighlights() and hint, "resume on another page must leave it clear")
ms:_withAutoPageTurn(turn, 2)
check(hint, "our own PageUpdate should not be treated as a manual turn")
turn(3)
check(hint and not hm:hasHighlights(), "manual turn immediately after automatic turn")
tick(13)
check(not hint and painted=="d" and hm:_boxesMatchCurrentView(), "second catch-up")
check(lookalikes==0 and jumps==0, "browse, pause and resume must not seek or search repeated text")

-- Return to narration from the mini player while paused.
turn(1)
check(hint and app._readaloud_browsing_away, "manual turn away shows the return control")
ms:pause()
local resumes_before, clock_before = resumes, clock
check(not ms:returnToNarration() and hint and app._readaloud_browsing_away, "failed navigation keeps the control")
ms._gotoSmilFragment=function(_, _, id)
    jumps=jumps+1
    turn(pages[id])
    return true
end
timers={}
check(ms:returnToNarration() and page==3 and not hint and not app._readaloud_browsing_away, "tap returns to the narrated page")
check(ms.state==ms.STATE.PAUSED and resumes==resumes_before and clock==clock_before, "return keeps pause and position")
check(timers[0.3], "cue repaint scheduled after return")
timers[0.3]()
check(painted=="d" and painted_page==3 and hm:_boxesMatchCurrentView(), "paused return repaints the cue")
turn(3)
check(not hint, "matched page stays without the control")
timers[0.35]()
check(not hint and page==3, "settled return keeps the control hidden")
-- A fallback that lands beside the cue restores the control once settled.
turn(1)
check(hint, "away again")
ms._gotoSmilFragment=function() turn(2); return true end
timers={}
check(ms:returnToNarration() and not hint, "Return hides the control at once")
timers[0.3]()
timers[0.35]()
check(hint and app._readaloud_browsing_away and page==2, "off-cue landing shows the control again")
T.finish()
