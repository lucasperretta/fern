-- Run with Lua 5.1 or LuaJIT. Arguments: plugin directory, native cre module,
-- local regular font, font family, KOReader data directory, empty scratch directory.
local root, module, font, family, data, scratch = unpack(arg)
local cre = assert(package.loadlib(module, "luaopen_cre"))()
cre.registerFont(font)
package.loaded.device = {screen = {}}
for _, name in ipairs({"ffi/blitbuffer","ui/geometry","ui/uimanager","logger",
        "ui/time","ui/widget/infomessage","ui/event"}) do package.loaded[name] = {} end
package.loaded.audiobook_gettext = function(s) return s end
local manager = dofile(root.."/highlightmanager.lua"):new{}
local normal = dofile(root.."/utils.lua").normalizeForMatching
local file = scratch.."/cue-end.html"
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
doc:setFontFace(family)
doc:setStyleSheet(data.."/epub.css")
assert(doc:loadDocument(file))
doc:renderDocument()

local function check(id, text, expected, options)
    local cue = options or {}
    cue.fragment_id, cue.text = id, text
    local a,b = manager:_fragmentTextRange(doc, id, cue)
    assert(a and b and doc:getTextFromXPointers(a,b) == expected, id)
    return a,b
end
local sentence = "A long line with shared emphasis wrapping around the page!”"
local a,b = check("a", sentence, sentence)
doc:gotoPage(doc:getPageFromXPointer(a))
local boxes = doc:getWordBoxesFromPositions(a,b,true)
assert(#boxes > 1, "fixture must wrap")
assert(normal(doc:getTextFromXPointer(a)) == normal(sentence))
check("b", "Next?", "Next?")
check("c", "Stop", "Stop.”")
check("d", "“Next word.”", "“Next word.”")
check("e", "Two", "Two")
check("f", "!”", "!”")
check("g", "Last", "Last")
check("j", "Test", "Test.")
check("h", "Before. End…", "Before. End…", {last_fragment_id="i", limit_fragment_id=false})
doc:close()
os.remove(file)
print("Passed wrapped text, nested styling, closing punctuation, unclaimed tails, neighboring cues, and grouped endpoints.")
