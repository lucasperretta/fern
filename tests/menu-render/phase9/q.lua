-- Run with KOBO_RENDER_SCRIPT pointing here. Stage the early loader, the cue
-- patch, storyteller/libkoreader-cre.so and the EPUB from
-- tests/sentence-pagination/synthetic.py create() as q.epub in KOBO_PATCHES.
-- Store the ZIP entries uncompressed so the fixture exceeds the 30 KB cache minimum.
-- Real ARM page drawing. Playback state is a fixture. No sound or player UI.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
KOBO_COLOR = false
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
fakeDevice.screen = screen
local power = { getCapacity = function() return 100 end, isCharging = function() return false end,
    isCharged = function() return true end, getBatterySymbol = function() return "" end }
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    canUseWAL = true, isKobo = true, hasGSensor = true, hasClipboard = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {} } end
    if k == "getPowerDevice" then return function() return power end end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
require("document/canvascontext"):init(fakeDevice)
local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local s = ""
        for j = 3, 0, -1 do
            local idx = math.floor(n / 64 ^ j) % 64
            s = s .. b64chars:sub(idx + 1, idx + 1)
        end
        if not b then s = s:sub(1, 2) .. "==" elseif not c then s = s:sub(1, 3) .. "=" end
        out[#out + 1] = s
    end
    return table.concat(out)
end
local function emit(name)
    local path = "/tmp/" .. name .. ".png"
    screen.bb:writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end
dofile("patches/1-storyteller-pagination.lua")
assert(package.preload["libs/libkoreader-cre"], "Fern renderer missing")
dofile("patches/2-fern-cue-layout.lua")
local cre = require("libs/libkoreader-cre")
cre.initCache("/cache", 16 * 1024 * 1024, true, 40)
for _, weight in ipairs({"Regular", "Italic", "Bold", "BoldItalic"}) do
    cre.registerFont("fonts/noto/NotoSerif-" .. weight .. ".ttf")
end
local path = "patches/q.epub"
local ui = { menu = {registerToMainMenu = function() end}, rolling = {}, document = {file = path} }
local style = require("apps/reader/modules/readerstyletweak"):new{ui = ui}
local settings = require("luasettings"):wrap{style_tweaks_enabled = false}
style:onReadSettings(settings)
local css = assert(style:getCssText())
assert(css:find("keep-inline-sentence", 1, true))
local function render(width, height, extra)
    local doc = cre.newDocView(width, height, 1)
    doc:setVisiblePageCount(1)
    doc:setHeaderInfo(0)
    doc:setPageMargins(22, 32, 22, 125)
    doc:setFontSize(47)
    doc:setFontFace("Noto Serif")
    doc:setIntProperty("crengine.cache.filesize.min", 0)
    doc:setIntProperty("crengine.render.block.rendering.flags", 0x7fffffff)
    doc:setStyleSheet("data/epub.css", extra)
    assert(doc:loadDocument(path))
    doc:renderDocument()
    return doc
end
local function bounds(doc)
    local first = doc:findAllText("One", false, false, 200, false)
    local last = doc:findAllText("word", false, false, 200, false)
    assert(#first == 171 and #last == 171)
    local starts, ends = {}, {}
    for i = 1, #first do
        starts[i] = doc:getPageFromXPointer(first[i].start)
        ends[i] = doc:getPageFromXPointer(last[i].start)
    end
    return starts, ends
end
for _, orientation in ipairs({"portrait", "landscape"}) do
    if orientation == "landscape" then W, H = H, W end
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BB8)
    local ordinary = render(W, H, "")
    local a, b = bounds(ordinary)
    local index
    for i = 2, 119 do
        if a[i] ~= b[i] then index = i; break end
    end
    assert(index, "needs a crossing cue")
    ordinary:close()
    local doc = render(W, H, css)
    local first, last = bounds(doc)
    assert(first[index] == last[index] and first[index] > last[index - 1])
    assert(first[120] < last[120], "oversized cue must split")
    local pages = doc:getPages()
    step(orientation .. " cue " .. (index - 1) .. " ordinary " .. a[index] .. "-" .. b[index]
        .. " together " .. first[index] .. " of " .. pages)
    for _, state in ipairs({"before", "playing"}) do
        ui.audiobook = {state = state}
        assert(style:getCssText() == css)
        for _, night in ipairs({false, true}) do
            for offset = -1, 0 do
                doc:gotoPage(first[index] + offset)
                doc:drawCurrentPage(screen.bb, false)
                screen.bb:setInverse(night and 1 or 0)
                emit(table.concat({orientation, night and "night" or "light", state,
                    offset == -1 and "previous" or "cue"}, "-"))
            end
        end
        assert(doc:getPages() == pages)
    end
    doc:close()
    local reopened = render(W, H, css)
    local again, ends = bounds(reopened)
    assert(reopened:getPages() == pages and table.concat(first, ",") == table.concat(again, ",")
        and table.concat(last, ",") == table.concat(ends, ","))
    assert(reopened:hasCacheFile(), "expected a saved layout")
    step("reopened with a cache file")
    reopened:close()
end
step("all cue checks passed")
end)
if not ok then print("KOBO_ERROR " .. tostring(err)) end
