-- Run the same synthetic reading test against a stock or candidate cre module.
-- Arguments: absolute module path, scratch directory, reader data path, regular font, font family.
local module_path, scratch, data, font, family = unpack(arg)
local cre = assert(package.loadlib(module_path, "luaopen_cre"))()
cre.registerFont(font)
local filename = scratch .. "/sentence-trial.html"
local f = assert(io.open(filename, "w"))
f:write("<html><head><title>Sentence layout test</title></head><body>")
local cues = 96
for i = 1, cues do
    if (i - 1) % 6 == 0 then f:write("<p>") end
    f:write(('<span id="cue%d" type="storyteller:sentence-span">Start%03dq '):format(i, i))
    for j = 1, ((i % 9) + 1) do f:write("beside the <em>open</em> window ") end
    f:write(("finish%03dq.</span> "):format(i))
    if i % 6 == 0 then f:write("</p>") end
end
f:write("</body></html>")
f:close()

local doc = cre.newDocView(420, 560, 1)
doc:setVisiblePageCount(1)
doc:setHeaderInfo(0)
doc:setPageMargins(10, 10, 10, 10)
doc:setFontSize(22)
doc:setFontFace(family)
doc:setIntProperty("crengine.render.block.rendering.flags", 0x7fffffff)
local sheet = data .. "/epub.css"
local style = "p { text-indent:1em; } p + p { margin-top:.5em; } "
local hint = 'span[type~="storyteller:sentence-span"] { -cr-hint:keep-inline-sentence; }'
doc:setStyleSheet(sheet, style)
assert(doc:loadDocument(filename))
doc:renderDocument()
local function collect()
    local out, split, prev = {}, 0, 0
    for i = 1, cues do
        local start = assert(doc:findAllText(("Start%03dq"):format(i), false, false, 2, false))
        local last = assert(doc:findAllText(("finish%03dq"):format(i), false, false, 2, false))
        assert(#start == 1 and #last == 1, "missing or duplicate text")
        local a, b = start[1].start, last[1].start
        local first, finish = doc:getPageFromXPointer(a), doc:getPageFromXPointer(b)
        assert(first >= prev and finish >= first, "reading order changed")
        prev = finish
        if first ~= finish then split = split + 1 end
        local text = assert(doc:getTextFromXPointers(a, last[1]["end"]))
        out[i] = table.concat({a, b, text}, "\t")
    end
    return split, out
end
local baseline, originals = collect()
assert(baseline > 0, "test did not exercise a page break")
doc:setStyleSheet(sheet, style .. hint)
doc:renderDocument()
local with_hint, active = collect()
for i, value in ipairs(originals) do assert(active[i] == value, "sentence text or anchor changed") end
doc:setStyleSheet(sheet, style)
doc:renderDocument()
local restored, final = collect()
assert(restored == baseline)
for i, value in ipairs(originals) do assert(final[i] == value) end
doc:close()
print(("cues=%d stock_splits=%d hint_splits=%d restored_splits=%d text_and_order=identical"):format(cues, baseline, with_hint, restored))
