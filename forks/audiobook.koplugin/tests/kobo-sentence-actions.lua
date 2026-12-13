-- run-host: {fork} {tmp}
-- Two page-button and rotation details of MediaSync. Bookmark sentence shows
-- the page's dog-ear at once, as the reader's own bookmark toggle does (one
-- dog-ear refresh, only when the mark changes). After a rotation the
-- highlight is placed at the heard position (minus the output latency and
-- the sync offset), as the sync loop places it.
-- Arguments: the plugin dir and an empty temporary directory.
local root = assert(arg[1], "pass the plugin dir") .. "/"
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")
local R = W.runner("sentence actions")
local MediaSync = W.MediaSync

local function bookmarkWorld(on_current_page)
    local dirty = {}
    W.UI.setDirty = function(_, widget, fn)
        local mode, region = fn()
        dirty[#dirty + 1] = { widget = widget, mode = mode, region = region }
    end
    local view = { dialog = "reader", dogear_visible = false, footer_updates = 0 }
    view.dogear = { getRefreshRegion = function() return "dogear" end }
    view.footer = { maybeUpdateFooter = function() view.footer_updates = view.footer_updates + 1 end }
    local events = {}
    local ui = {
        view = view,
        document = { getNormalizedXPointer = function(_, link) return "/body/p[" .. link .. "]" end },
        annotation = { annotations = {} },
        handleEvent = function(_, e) events[#events + 1] = e.name end,
    }
    function ui.annotation:addItem(item)
        self.annotations[#self.annotations + 1] = item
        return #self.annotations
    end
    ui.bookmark = { setDogearVisibility = function()
        view.dogear_visible = on_current_page and #ui.annotation.annotations > 0
    end }
    local ms = setmetatable({
        plugin = { ui = ui },
        overlay_mode = true,
        timing_data = { { fragment_id = "s1" }, { fragment_id = "s2" } },
        _current_sentence_idx = 1,
    }, { __index = MediaSync })
    return ms, view, dirty, events
end

R.case("1. Bookmark sentence shows the dog-ear at once, with one refresh", function()
    local ms, view, dirty, events = bookmarkWorld(true)
    assert(ms:bookmarkCurrentSentence() == true, "bookmarked")
    assert(events[1] == "AnnotationsModified", "the annotation event")
    assert(view.dogear_visible == true, "the dog-ear is on")
    assert(#dirty == 1 and dirty[1].widget == "reader" and dirty[1].mode == "ui"
        and dirty[1].region == "dogear", "one dog-ear refresh")
    assert(view.footer_updates == 1, "the footer count")
    -- A second sentence on the same page: the mark is already there.
    ms._current_sentence_idx = 2
    assert(ms:bookmarkCurrentSentence() == true)
    assert(#dirty == 1 and view.footer_updates == 1, "no refresh when the dog-ear does not change")
    assert(ms:bookmarkCurrentSentence() == false, "the same sentence twice: no duplicate")
end)

R.case("2. a sentence on another page: no dog-ear refresh", function()
    local ms, view, dirty = bookmarkWorld(false)
    assert(ms:bookmarkCurrentSentence() == true)
    assert(view.dogear_visible == false and #dirty == 0, "the shown page has no mark")
end)

R.case("3. rotation resync: the heard position, as the sync loop uses it", function()
    local placed, found
    local ms = setmetatable({
        state = MediaSync.STATE.PLAYING,
        overlay_mode = true,
        _current_sentence_idx = 4,
        media_engine = { position_latency_s = 0.4, getPosition = function() return 10 end },
        plugin = { getSetting = function(_, key, default)
            if key == "smil_sync_offset_ms" then return 100 end
            return default
        end },
        _findSentenceAtTime = function(_, t) found = t; return 4 end,
        refreshCueForView = function() end,
        _updateHighlightAtTime = function(_, t) placed = t end,
    }, { __index = MediaSync })
    ms:resyncAfterRelayout()
    assert(math.abs(placed - 9.5) < 1e-9 and math.abs(found - 9.5) < 1e-9, "10 s - 0.4 s - 0.1 s: " .. tostring(placed))
end)

R.case("4. default page press seeks and updates the highlight without a full refresh", function()
    local s = W.session(W.sampleBook())
    s:start()
    s:run(0.5)
    local dirty_all = 0
    W.UI.setDirty = function(_, widget, mode)
        if widget == "all" and mode == "ui" then dirty_all = dirty_all + 1 end
    end
    local PageButtons = dofile(root .. "pagebuttons.lua")
    local press = PageButtons.selects.press.choices[1]
    assert(press.id == "sentence", "sentence is the default press")
    local player = { plugin = s.app }
    local timing = s.book.parts[1].timing
    press.run(player, { forward = true })
    s:run(0.5)
    assert(s.painted == timing[2].fragment_id, "the highlight advanced")
    press.run(player, { forward = false })
    s:run(0.5)
    assert(s.painted == timing[1].fragment_id, "the highlight moved back")
    assert(dirty_all == 0, "sentence steps queued " .. dirty_all .. " full refreshes")
    s.ms:seekToTime(timing[2].start_time)
    assert(dirty_all == 1, "a direct seek still requests the full refresh")

    local book = s.book
    local next_part = book.parts[2]
    local at = timing[#timing].start_time + 0.3
    local cross = W.session(book, { at = at })
    cross:start()
    cross:run(0.3)
    dirty_all = 0
    press.run({ plugin = cross.app }, { forward = true })
    cross:run(0.8)
    assert(cross.engine.current_path == next_part.path, "the next audio part started")
    assert(cross.painted == next_part.timing[1].fragment_id, "the highlight followed across parts")
    assert(dirty_all == 0, "the delayed sentence seek also skips the full refresh")
end)

R.finish()
