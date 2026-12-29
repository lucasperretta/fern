-- run-host:
-- covers: forks/audiobook.koplugin/*.lua forks/audiobook.koplugin/icons/lucide-fine/*.svg
-- covers: forks/audiobook.koplugin/icons/player-bar/*.svg
-- tier: read-along
-- Same cue and page number after typography changes, with different page text.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local root = T.plugin()
local W = T.use("speed-world")
local S = dofile(root .. "/tests/support/start-world.lua").load(root, W)

local function reflow(mode, starts_split, partial)
    W.case(mode .. (partial and " partial" or " full") .. (starts_split and " now fits" or " now splits"), function()
        local book = W.book{
            {path = "/b/a.mp4", cues = {
                {id = "a1", dur = 10, doc = "c1.xhtml", page = 1, page_to = starts_split and 2 or nil},
                {id = "a2", dur = 8, doc = "c1.xhtml", page = 2},
            }},
            {path = "/b/b.mp4", cues = {{id = "b1", dur = 8, doc = "c2.xhtml", page = 4}}},
        }
        local s = S.session{book = book}
        local doc, rolling = s.app.ui.document, s.app.ui.rolling
        s.app.ui.view.view_mode = mode
        rolling.rendering_hash, rolling.nb_partial_rerenderings = 1, 0
        function doc:getDocumentRenderingHash() return rolling.rendering_hash end
        s:play()
        s:run(0.4)
        local old = s.ms._pf_break
        W.check(starts_split and type(old) == "number" or not starts_split and old == false,
            "initial page break estimate: " .. tostring(old))

        if mode == "scroll" then
            local measure, calls = s.ms._sentencePageBreakFraction, 0
            function s.ms:_sentencePageBreakFraction(cue)
                calls = calls + 1
                return measure(self, cue)
            end
            s.app:onPosUpdate(1001, 1)
            s:run(0.3)
            T.eq(calls, 0, "a small scroll reuses the estimate")
        end

        book.cue_by_id.a1.page_to = not starts_split and 2 or nil
        -- A partial draw can finish after the hash has already been seen.
        if partial then rolling.nb_partial_rerenderings = 1 else rolling.rendering_hash = 2 end
        if mode == "page" then s.app:onPageUpdate(1, 1) else s.app:onPosUpdate(1010, 1) end
        if not partial then s.app:onDocumentRerendered() end
        local fresh = s.ms:_sentencePageBreakFraction(s.ms.timing_data[1])
        W.check(starts_split and fresh == false or not starts_split and type(fresh) == "number",
            "fresh estimate: " .. tostring(fresh))
        s:run(8)
        local expected = starts_split and 1 or 2
        T.eq(s.page, expected, ("after reflow during cue 1, old estimate %s, fresh estimate %s")
            :format(tostring(old), tostring(fresh)))
    end)
end
for _, starts_split in ipairs{true, false} do
    reflow("page", starts_split)
    reflow("scroll", starts_split)
    reflow("scroll", starts_split, true)
    reflow("page", starts_split, true)
end
W.case("A new part can reuse the same cue index and page", function()
    local book = W.book{
        {path = "/b/a.mp4", cues = {{id = "a1", dur = 2.2, doc = "c1.xhtml", page = 1}}},
        {path = "/b/b.mp4", cues = {{id = "a2", dur = 10, doc = "c1.xhtml", page = 1, page_to = 2}}},
    }
    local s = S.session{book = book}
    s:play()
    s:run(1.1)
    W.check(s.ms._pf_break == false, "the first cue fits")
    s:run(2)
    W.check(s.streams[2] and s.streams[2].file == book.parts[2].path, "second part started")
    W.check(type(s.ms:_sentencePageBreakFraction(s.ms.timing_data[1])) == "number",
        "the second part starts with a split cue")
    s:run(7)
    T.eq(s.page, 2, "turn within the new part's first cue")
end)
T.finish()
