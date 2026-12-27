-- run-host:
-- covers: forks/audiobook.koplugin/highlightmanager.lua forks/audiobook.koplugin/utils.lua
-- covers: forks/crengine/crengine/include/*.h forks/crengine/crengine/qimagescale/*
-- covers: forks/crengine/crengine/src/*.cpp forks/crengine/crengine/src/*.h
-- tier: read-along
-- needs: env:KOBO_CRE_MODULE
-- Where a narrated sentence ends on the page (HighlightManager:_fragmentTextRange) in a chapter CREngine laid out:
-- wrapped text and nested styling, closing punctuation outside the cue's element, a tail that belongs to nobody,
-- the next cue's text, and a cue that runs over two elements. KOBO_CRE_MODULE is a cre.so built for this
-- computer from Fern's CREngine; the font and the style sheet are the pinned stock tree's.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
local cre = assert(package.loadlib(T.absolute(os.getenv("KOBO_CRE_MODULE")), "luaopen_cre"))()
cre.registerFont(T.stock() .. "/fonts/noto/NotoSans-Regular.ttf") -- returns nothing; a font it can't load is an error
T.koreader()
T.module("ui/widget/infomessage", {})
T.module("audiobook_gettext", function(s) return s end)
local manager = dofile(T.plugin() .. "/highlightmanager.lua"):new{}
local normal = dofile(T.plugin() .. "/utils.lua").normalizeForMatching
local file = T.folder() .. "/cue-end.html"
local out = assert(io.open(file, "w"))
out:write([[<html><body>
<p><span id="a">A <em>long line with <strong>shared emphasis</strong></em> wrapping around the page!”</span> <span id="b">Next?</span></p>
<p><span id="c">Stop</span>.” <span id="d">“Next word.”</span></p>
<p><span id="e">Two</span><span id="f">!”</span></p>
<p><span id="g">Last</span>’s more text.</p>
<p><span id="j">Test</span>."Another</p>
<p><span id="h">Before.</span> <span id="i"><em>End</em>…</span></p>
</body></html>]])
out:close()
local doc = cre.newDocView(240, 540, 1)
doc:setVisiblePageCount(1)
doc:setHeaderInfo(0)
doc:setFontSize(23)
doc:setFontFace("Noto Sans")
doc:setStyleSheet(T.stock() .. "/data/epub.css")
assert(doc:loadDocument(file), "the chapter opens")
doc:renderDocument()

local function range(id, text, expected, options)
    local cue = options or {}
    cue.fragment_id, cue.text = id, text
    local a,b = manager:_fragmentTextRange(doc, id, cue)
    check(a and b and doc:getTextFromXPointers(a,b) == expected, id .. ": " .. expected)
    return a,b
end
local sentence = "A long line with shared emphasis wrapping around the page!”"
local a,b = range("a", sentence, sentence)
doc:gotoPage(doc:getPageFromXPointer(a))
local boxes = doc:getWordBoxesFromPositions(a,b,true)
check(#boxes > 1, "fixture must wrap")
check(normal(doc:getTextFromXPointer(a)) == normal(sentence), "the range starts in the sentence's own element")
range("b", "Next?", "Next?")
range("c", "Stop", "Stop.”")
range("d", "“Next word.”", "“Next word.”")
range("e", "Two", "Two")
range("f", "!”", "!”")
range("g", "Last", "Last")
range("j", "Test", "Test.")
range("h", "Before. End…", "Before. End…", {last_fragment_id="i", limit_fragment_id=false})
doc:close()
T.finish()
