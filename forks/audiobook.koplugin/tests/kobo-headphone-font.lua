-- run-host: {fork} {stock}
-- The headphone dialog's serif heading must draw with the real Noto Serif Bold
-- file, never with synthesized bold (lighter and narrower: "Choose headphones"
-- measured 585 px instead of 617 px in the VM render).
--
-- This loads the pinned stock KOReader frontend/ui/font.lua, so the face the
-- heading ends up with is decided by stock's own rules: getFace's file lookup
-- and getAdjustedFace's bold promotion, which is keyed by bare file name.
-- FreeType is a stub that only opens files that exist in the stock fonts
-- directory; glyph pixels need the VM render.
-- Usage: luajit tests/kobo-headphone-font.lua <plugin dir> <stock koreader dir>
local root = assert(arg[1], "pass the plugin directory") .. "/"
local stock = assert(arg[2], "pass the pinned stock KOReader directory")
local passed = 0
local function pass(name) passed = passed + 1; print("PASS " .. name) end
local noop = function() end

local function read(path)
    local f = assert(io.open(path, "rb"), "cannot read " .. path)
    local data = f:read("*a")
    f:close()
    return data
end

-- The stub text widgets below adjust their face the way stock's do.
local ADJUST = "self.face, self.bold = Font:getAdjustedFace(self.face, self.bold)"
assert(read(stock .. "/frontend/ui/widget/textwidget.lua"):find(ADJUST, 1, true),
    "stock TextWidget no longer adjusts its face this way; update this test")

local W, H = 1264, 1680
local Screen = { getWidth = function() return W end, getHeight = function() return H end,
    scaleBySize = function(_, n) return n end, isColorEnabled = function() return false end }

-- ── Stock Font with a FreeType stub over the real fonts directory ────────
local fontdir = stock .. "/fonts"
local font_files = {}
do
    local find = assert(io.popen('find "' .. fontdir .. '" -type f'))
    for line in find:lines() do font_files[#font_files + 1] = line end
    find:close()
    assert(#font_files > 0, "no font files under " .. fontdir)
end
local opened, scans, hidden = {}, 0, {}
package.loaded.fontlist = { fontdir = fontdir, getFontList = function()
    scans = scans + 1
    return font_files
end }
package.loaded["ffi/freetype"] = { newFaceSize = function(path, size)
    for _, pattern in ipairs(hidden) do
        if path:find(pattern, 1, true) then error("hidden for the test: " .. path) end
    end
    local f = io.open(path, "rb")
    if not f then error("no such font file: " .. path) end
    f:close()
    opened[#opened + 1] = path
    return { path = path, size = size, getEmboldenHalfStrength = function() return 1 end }
end }
package.loaded.device = { screen = Screen, hasKeys = function() return false end }
package.loaded.logger = { warn = noop, dbg = noop, info = noop, err = noop }
package.loaded.util = { splitFilePathName = function(path)
    local dir, name = path:match("^(.*/)([^/]*)$")
    if dir then return dir, name end
    return "", path
end }
G_reader_settings = { nilOrTrue = function() return true end, has = function() return false end }
local Font = dofile(stock .. "/frontend/ui/font.lua")
package.loaded["ui/font"] = Font

-- ── Stub widgets ─────────────────────────────────────────────────────────
local function class(base)
    local c = {}
    c.__index = c
    setmetatable(c, { __index = base })
    function c:extend(o) o = o or {}; o.__index = o; return setmetatable(o, { __index = self }) end
    function c:new(o) o = setmetatable(o or {}, self); if o.init then o:init() end; return o end
    return c
end
local Geom = class()
function Geom:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
local Text = class()
function Text:init()
    self.requested_face, self.requested_bold = self.face, self.bold
    self.face, self.bold = Font:getAdjustedFace(self.face, self.bold)
end
function Text:getSize()
    return { w = math.floor(#self.text * self.face.size * 0.5), h = math.floor(self.face.size * 1.4) }
end
function Text:free() end
function Text:paintTo() end
local Box = class(Text)
function Box:getSize()
    local lines = math.max(1, math.ceil(#self.text * self.face.size * 0.5 / self.width))
    return { w = self.width, h = math.floor(lines * self.face.size * 1.45) }
end
local Icon = class()
function Icon:getSize() return { w = self.width, h = self.height } end
function Icon:paintTo() end
package.loaded["ffi/blitbuffer"] = { Color8 = function(v) return { v } end,
    ColorRGB32 = function(r, g, b) return { r, g, b } end }
package.loaded["ui/geometry"] = Geom
package.loaded["ui/gesturerange"] = { new = function(_, o) return o end }
package.loaded["ui/widget/iconwidget"] = Icon
package.loaded["ui/widget/container/inputcontainer"] = class()
package.loaded["ui/widget/textboxwidget"] = Box
package.loaded["ui/widget/textwidget"] = Text
package.loaded["ui/uimanager"] = { setDirty = noop, close = noop }
package.loaded.audiobook_gettext = function(s) return s end
package.loaded["ffi/util"] = { template = function(s, v) return (s:gsub("%%1", tostring(v))) end }

local Dialog = dofile(root .. "headphonedialog.lua")
local Picker = dofile(root .. "headphonepicker.lua")

local HEADINGS = {
    choose = "Choose headphones", scanning = "Scan for headphones", pairing = "Pairing headphones",
    connecting = "Connecting headphones", failed = "Stereo audio unavailable", power = "Bluetooth unavailable",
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
        assert(file == "noto/NotoSerif-Bold.ttf", state .. " heading draws with " .. file)
        assert(not synthesized, state .. " heading must not use synthesized bold")
    end
    local file, synthesized = drawn(heading("failed", { failure_kind = "pairing", title = "Pairing didn’t finish" }))
    assert(file == "noto/NotoSerif-Bold.ttf" and not synthesized, "pairing failure heading draws with " .. file)
    pass("every heading draws with fonts/noto/NotoSerif-Bold.ttf and no synthesized bold")
end

do -- the regression: stock does not promote a Regular face named by path
    local by_path = Text:new{ text = "x", face = Font:getFace("noto/NotoSerif-Regular.ttf", 20), bold = true }
    local file, synthesized = drawn(by_path)
    assert(file == "noto/NotoSerif-Regular.ttf" and synthesized,
        "stock now promotes a path-named Regular face; the dialog could go back to it")
    local by_name = Text:new{ text = "x", face = Font:getFace("NotoSerif-Regular.ttf", 20), bold = true }
    file, synthesized = drawn(by_name)
    assert(file == "noto/NotoSerif-Bold.ttf" and not synthesized, "stock promotes the bare name to the Bold file")
    pass("stock promotes only the bare Regular name; a path-named Regular face gets synthesized bold")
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
    assert(serif == 1, "the dialog opens one serif face, got " .. serif)
    for _, part in ipairs(dialog.parts) do
        local w = part.widget
        if w.text and w.text ~= "Choose headphones" then
            assert(not w.face.ftsize.path:find("Serif", 1, true), "body text is not serif: " .. w.text)
        end
    end
    -- The UI font (a bare name in stock's font map) scans; the heading adds none.
    assert(scans == after_heading, "the serif heading adds no font list scan")
    pass("the heading loads its file directly; body text stays in the UI font")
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
    assert(widget.requested_face.realname == "NotoSerif-Regular.ttf" and widget.requested_bold == true,
        "falls back to the bare Regular name with bold requested")
    local file, synthesized = drawn(widget)
    assert(file:find("NotoSerif-Bold.ttf", 1, true) and not synthesized, "the fallback is still real bold: " .. file)
    -- No serif file at all: the UI font, bold.
    Font.faces = {}
    hidden = { "NotoSerif" }
    widget = heading("choose")
    assert(widget.requested_face.realname == Font.fontmap.cfont and widget.requested_bold == true,
        "falls back to the UI font, bold")
    hidden = {}
    pass("fallbacks: the bare Regular name (promoted to real bold), then the UI font")
end

print(("Headphone heading font: %d checks passed (stock font rules, stub FreeType; pixels need the VM render)."):format(passed))
