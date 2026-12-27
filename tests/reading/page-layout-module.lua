-- run-host:
-- covers: forks/crengine/crengine/include/*.h forks/crengine/crengine/qimagescale/*
-- covers: forks/crengine/crengine/src/*.cpp forks/crengine/crengine/src/*.h
-- tier: tools
-- needs: env:KOBO_CRE_MODULE
-- Compare ordinary flow with the renderer hint on the same open document.
-- KOBO_CRE_MODULE is a cre.so built for this computer from Fern's CREngine.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local cre = assert(package.loadlib(T.absolute(os.getenv("KOBO_CRE_MODULE")), "luaopen_cre"))()
cre.registerFont(T.stock() .. "/fonts/noto/NotoSans-Regular.ttf") -- returns nothing; a font it can't load is an error

local CUES = 96
local html = { "<html><head><title>Cues</title></head><body>" }
for i = 1, CUES do
    html[#html + 1] = ('%s<span id="cue%d" type="storyteller:sentence-span">Start%03dq %sfinish%03dq.</span> %s'):format(
        i % 6 == 1 and "<p>" or "", i, i, ("beside the <em>open</em> window "):rep(i % 9 + 1), i, i % 6 == 0 and "</p>" or "")
end
html[#html + 1] = "</body></html>"
local path = T.folder() .. "/cues.html"
local file = assert(io.open(path, "w"))
file:write(table.concat(html))
file:close()

local sheet, style = T.stock() .. "/data/epub.css", "p { text-indent:1em; } p + p { margin-top:.5em; } "
local hint = 'span[type~="storyteller:sentence-span"] { -cr-hint:keep-inline-sentence; }'
local doc = cre.newDocView(420, 560, 1)
doc:setVisiblePageCount(1)
doc:setHeaderInfo(0)
doc:setPageMargins(10, 10, 10, 10)
doc:setFontSize(22)
doc:setFontFace("Noto Sans")
doc:setIntProperty("crengine.render.block.rendering.flags", 0x7fffffff)
doc:setStyleSheet(sheet, style)
assert(doc:loadDocument(path), "the book opens")

-- How many cues are on two pages, which pages they are on, and each one's text and anchors.
local function layout(css)
    doc:setStyleSheet(sheet, css)
    doc:renderDocument()
    local split, pages, texts, last_page, ordered = 0, {}, {}, 0, true
    for i = 1, CUES do
        local first = doc:findAllText(("Start%03dq"):format(i), false, false, 2, false)
        local last = doc:findAllText(("finish%03dq"):format(i), false, false, 2, false)
        assert(first and last and #first == 1 and #last == 1, "cue " .. i .. " is in the book once")
        local from, to = doc:getPageFromXPointer(first[1].start), doc:getPageFromXPointer(last[1].start)
        ordered = ordered and from >= last_page and to >= from
        last_page = to
        if from ~= to then split = split + 1 end
        pages[i] = from .. "-" .. to
        texts[i] = table.concat({ first[1].start, last[1].start,
            assert(doc:getTextFromXPointers(first[1].start, last[1]["end"])) }, "\t")
    end
    check(ordered, "the cues follow each other")
    return split, table.concat(pages, " "), table.concat(texts, "\n")
end
local split, pages, texts = layout(style)
check(split > 0, "ordinary flow splits some cues")
local hint_split, _, hint_texts = layout(style .. hint)
eq(hint_split, 0, "the hint keeps every fitting cue together")
check(hint_texts == texts, "the hint preserves cue text and anchors")
local final_split, final_pages, final_texts = layout(style)
eq(final_split, split, "ordinary flow restores the same split cues")
check(final_pages == pages and final_texts == texts, "ordinary flow restores the same pages, text and anchors")
doc:close()
T.finish()
