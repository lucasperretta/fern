-- run-host:
-- covers: forks/audiobook.koplugin/mediasync.lua forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- A pause right after narration turned the page, on MediaSync's own Follow narration page (aligned): the
-- paint that was still waiting shows the cue once, on that page only, and nothing turns a page while paused.
-- An auto turn paints its cue at once (one refresh with the page, R74); the
-- delayed paint is the fallback for a view where the cue was not found yet,
-- so the stale-callback cases below start with an unsettled view.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
local k = T.koreader()
package.loaded.logger.warn = function() end -- the plugin's log
T.module("ui/widget/infomessage", {})
T.module("audiobook_gettext", function(s) return s end)
local noop=function() end
local scheduled={} -- by its delay
function k.ui.manager:scheduleIn(delay, fn) scheduled[delay]=fn end
function k.ui.manager:nextTick(fn) fn() end
local MS=dofile(T.plugin() .. "/mediasync.lua")
local function exercise(path, stale, settled)
    scheduled={}
    local page,pos,clock,turns,paints=3,300,1,0,0
    local doc={getCurrentPage=function() return page end,getCurrentPos=function() return pos end}
    local function turn()
        turns=turns+1;page=page+1;pos=page*100
    end
    local plugin={ui={rolling={},document=doc,handleEvent=function(_,ev)
        check(ev.handler=="onGotoViewRel", "only a turn of the page is sent");turn() end}}
    local engine={BACKENDS={ANDROID="android"},backend="kobo",getPosition=function() return clock end,pause=noop}
    local hm={highlightSentence=function() paints=paints+1;return turns>0 and settled end,clearHighlights=noop}
    local ms=MS:new{plugin=plugin,media_engine=engine,highlight_manager=hm}
    ms._ensureSentenceHighlighted=noop
    ms._cacheResolvedXPointer=noop
    ms._refreshPlaybackTimeUi=noop
    ms._publishPlayState=noop
    ms.overlay_mode=true; ms.state=ms.STATE.PLAYING
    ms.timing_data={{text="text",fragment_id="s1",start_time=0,end_time=4},{text="next",fragment_id="s2",start_time=4,end_time=8}}
    ms._total_sentences=2
    ms._gotoSmilFragment=function() turn();return true end
    ms._sentencePageBreakFraction=function() return path=="split" and 0.2 or false end
    if path=="split" then
        ms._current_sentence_idx=1
        ms:_followSentenceAcrossPages(ms.timing_data[1],clock)
    else
        ms:_updateHighlightAtTime(clock)
    end
    check(turns==1,path..": one turn")
    if settled then
        -- Painted with the turn: nothing is left for a delayed paint.
        check(next(scheduled)==nil and paints==(path=="split" and 1 or 2),path..": painted later")
        check(ms._highlighted_sentence_idx==1,path..": not marked painted")
        return
    end
    ms:pause()
    check(ms.state==ms.STATE.PAUSED,path..": paused")
    local before=paints
    if stale=="cue" then ms._current_sentence_idx=2
    elseif stale=="seek" then clock=5
    elseif stale=="other session" then ms._chain_generation=ms._chain_generation+1
    elseif stale=="closed" then ms.state=ms.STATE.STOPPED
    elseif stale=="manual" then plugin._readaloud_browsing_away=true
    elseif stale=="other page" then page=page+1
    elseif stale=="other scroll" then pos=pos+40
    elseif stale=="other book" then plugin.ui.document={}
    end
    local callback=assert(scheduled[path=="split" and 0.5 or 0.35])
    settled=true
    callback()
    check(paints-before==(stale and 0 or 1),path..": the waiting paint, "..(stale and "stale: "..stale or "still good"))
    check(turns==1, "paused callback moved page")
    local cleanup=scheduled[path=="split" and 1.5 or 2.0]
    if cleanup then cleanup() end
    check(plugin._media_sync_page_follow_count==0,path..": no page follow left counted")
    if not stale then
        hm.highlightSentence=function() return false end
        ms:_updateHighlightAtTime(5)
        check(turns==1,"paused clock snap navigated")
    end
end
for _,path in ipairs({"cue jump","split"}) do
    exercise(path,nil,true)
    exercise(path)
    for _,stale in ipairs({"cue","seek","other session","closed","manual","other page","other scroll","other book"}) do
        exercise(path,stale)
    end
end
T.finish()
