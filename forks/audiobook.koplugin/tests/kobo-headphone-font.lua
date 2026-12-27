-- run-host:
-- covers: forks/audiobook.koplugin/btnames.lua forks/audiobook.koplugin/headphonedialog.lua
-- covers: forks/audiobook.koplugin/headphonepicker.lua
-- tier: read-along
-- The serif heading of Choose a device draws with the real Noto Serif Bold file, not with bold made up from the
-- Regular one, which is lighter and narrower. Stock's own font.lua decides which file a face ends up with. FreeType is
-- a stand-in that opens only files that are among stock's fonts, so the glyphs themselves need the render harness.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader{ color = false, scale = function(n) return n end }

-- ── Stock's font.lua over the real fonts folder ──
require("logger").err = function() end -- stock reports each font file the last case hides
local fontdir = T.stock() .. "/fonts"
local font_files = {}
do
    local find = assert(io.popen('find "' .. fontdir .. '" -type f'))
    for line in find:lines() do font_files[#font_files + 1] = line end
    find:close()
    check(#font_files > 0, "no font files under " .. fontdir)
end
local opened, scans, hidden = {}, 0, {}
T.module("fontlist", { fontdir = fontdir, getFontList = function()
    scans = scans + 1
    return font_files
end })
T.module("ffi/freetype", { newFaceSize = function(path, size)
    for _, pattern in ipairs(hidden) do
        if path:find(pattern, 1, true) then error("hidden for the test: " .. path) end
    end
    local f = io.open(path, "rb")
    if not f then error("no such font file: " .. path) end
    f:close()
    opened[#opened + 1] = path
    return { path = path, size = size, getEmboldenHalfStrength = function() return 1 end }
end })
local Font = require("ui/font")

-- The library's sized boxes, with the face that stock's text widgets would draw.
local ADJUST = "self.face, self.bold = Font:getAdjustedFace(self.face, self.bold)"
for _, name in ipairs({ "textwidget", "textboxwidget" }) do
    local file = assert(io.open(T.stock() .. "/frontend/ui/widget/" .. name .. ".lua"))
    check(file:read("*a"):find(ADJUST, 1, true), "stock's " .. name .. " no longer adjusts its face this way: update this test")
    file:close()
end
local widgets, D = T.use("widgets"), T.use("dialogs")
T.module("ui/font", Font)
for _, Widget in ipairs({ widgets.TextWidget, widgets.TextBoxWidget }) do
    local init = Widget.init
    function Widget:init()
        self.requested_face, self.requested_bold = self.face, self.bold
        self.face, self.bold = Font:getAdjustedFace(self.face, self.bold)
        if init then init(self) end
    end
end
D.real()
local Dialog, Picker, Text = D.Dialog, D.Picker, widgets.TextWidget

local HEADINGS = {
    choose = "Choose a device", scanning = "Searching for devices", pairing = "Pairing device",
    connecting = "Connecting to device", failed = "Stereo audio unavailable", power = "Bluetooth unavailable",
}
local device = { name = "AirPods Max", address = "AA:00:00:00:00:01", paired = true }

-- The heading widget of a dialog in `state`, as stock would draw it.
local function heading(state, fields)
    local picker = Picker.new{ list = function() return { device } end }
    picker:open()
    picker.state, picker.selected = state, device
    for k, v in pairs(fields or {}) do picker[k] = v end
    local dialog = Dialog:new{ picker = picker }
    local title = fields and fields.title or HEADINGS[state]
    for _, part in ipairs(dialog.parts) do
        if part.widget.text == title then return part.widget end
    end
    error("no heading '" .. title .. "' in state " .. state)
end

-- What reaches the glyph renderer: the font file, and whether stock emboldens
-- its glyphs (rendertext.lua: bold and not face.is_real_bold).
local function drawn(widget)
    local file = widget.face.ftsize.path
    return file:sub(#fontdir + 2), (widget.bold and not widget.face.is_real_bold) and true or false
end

do -- every state's heading: the real Bold file, no synthesized bold
    for state in pairs(HEADINGS) do
        local file, synthesized = drawn(heading(state))
        eq(file, "noto/NotoSerif-Bold.ttf", state .. " heading draws with " .. file)
        check(not synthesized, state .. " heading must not use synthesized bold")
    end
    local file, synthesized = drawn(heading("failed", { failure_kind = "pairing", title = "Pairing didn’t finish" }))
    check(file == "noto/NotoSerif-Bold.ttf" and not synthesized, "pairing failure heading draws with " .. file)
end

do -- the regression: stock does not promote a Regular face named by path
    local by_path = Text:new{ text = "x", face = Font:getFace("noto/NotoSerif-Regular.ttf", 20), bold = true }
    local file, synthesized = drawn(by_path)
    check(file == "noto/NotoSerif-Regular.ttf" and synthesized,
        "stock now promotes a path-named Regular face; the dialog could go back to it")
    local by_name = Text:new{ text = "x", face = Font:getFace("NotoSerif-Regular.ttf", 20), bold = true }
    file, synthesized = drawn(by_name)
    check(file == "noto/NotoSerif-Bold.ttf" and not synthesized, "stock promotes the bare name to the Bold file")
end

do -- the heading needs no font list scan; body text keeps the UI font
    Font.faces = {}
    scans = 0
    heading("choose")
    local after_heading = scans
    Font.faces = {}
    scans, opened = 0, {}
    local picker = Picker.new{ list = function() return { device } end }
    picker:open()
    local dialog = Dialog:new{ picker = picker }
    local serif = 0
    for _, path in ipairs(opened) do if path:find("NotoSerif", 1, true) then serif = serif + 1 end end
    eq(serif, 1, "the dialog opens one serif face, got " .. serif)
    for _, part in ipairs(dialog.parts) do
        local w = part.widget
        if w.text and w.text ~= "Choose a device" then
            check(not w.face.ftsize.path:find("Serif", 1, true), "body text is not serif: " .. w.text)
        end
    end
    -- The UI font (a bare name in stock's font map) scans; the heading adds none.
    eq(scans, after_heading, "the serif heading adds no font list scan")
end

do -- if fonts/noto moves, the bare name still finds and promotes the real bold
    Font.faces = {}
    -- Only the direct path fails; the font list still finds the file elsewhere.
    local moved = fontdir .. "/noto/NotoSerif-Bold.ttf"
    for i, path in ipairs(font_files) do
        if path == moved then font_files[i] = fontdir .. "/noto/./NotoSerif-Bold.ttf" end
    end
    hidden = { "/fonts/noto/NotoSerif-Bold.ttf" }
    local widget = heading("choose")
    check(widget.requested_face.realname == "NotoSerif-Regular.ttf" and widget.requested_bold == true,
        "falls back to the bare Regular name with bold requested")
    local file, synthesized = drawn(widget)
    check(file:find("NotoSerif-Bold.ttf", 1, true) and not synthesized, "the fallback is still real bold: " .. file)
    -- No serif file at all: the UI font, bold.
    Font.faces = {}
    hidden = { "NotoSerif" }
    widget = heading("choose")
    check(widget.requested_face.realname == Font.fontmap.cfont and widget.requested_bold == true,
        "falls back to the UI font, bold")
    hidden = {}
end

T.finish()
