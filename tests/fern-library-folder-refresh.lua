-- run-host: {patches} {stock}
-- LuaJIT tests/fern-library-folder-refresh.lua <patches directory> <stock KOReader tree>
-- The floating Home folder's refreshes through the real UIManager queue
-- (stock ui/uimanager.lua and ui/geometry.lua). Count calls that reach Screen,
-- after any UIManager coalescing, and check the waveform and region.
local patches = assert(arg[1], "pass the patches directory")
local stock = assert(arg[2], "pass the stock KOReader tree")
package.path = stock .. "/frontend/?.lua;" .. package.path
local mods = package.loaded
local checks = 0
local function check(ok, message)
    checks = checks + 1
    if not ok then error("FAIL " .. message, 2) end
end
local noop = function() end

-- What reaches the screen: one entry per Screen refresh call.
local sent = {}
local function recorder(mode)
    return function(_screen, x, y, w, h, dither)
        sent[#sent + 1] = { mode = mode, x = x, y = y, w = w, h = h, dither = dither and true or false }
    end
end
local Screen = {
    hw_dithering = true, bb = setmetatable({}, { __index = function() return noop end }),
    beforePaint = noop, afterPaint = noop,
    getWidth = function() return 1264 end, getHeight = function() return 1680 end,
    scaleBySize = function(_, n) return n end,
    refreshA2 = recorder("a2"), refreshFast = recorder("fast"), refreshUI = recorder("ui"),
    refreshPartial = recorder("partial"), refreshNoMergeUI = recorder("[ui]"),
    refreshNoMergePartial = recorder("[partial]"), refreshFlashUI = recorder("flashui"),
    refreshFlashPartial = recorder("flashpartial"), refreshFull = recorder("full"),
}
G_reader_settings = { -- luacheck: ignore
    isTrue = function() return false end, isFalse = function() return false end,
    nilOrTrue = function() return true end,
    readSetting = function(_, _k, default) return default end,
}
mods.device = { screen = Screen, input = {}, hasKeys = function() return false end, _UIManagerReady = noop }
mods["ui/time"] = { now = function() return 0 end, s = function(n) return n end, us = function(n) return n end }
mods.dbg = { guard = noop, is_on = false, v = noop }
mods["ffi/util"] = { template = function(s, a, b) return (s:gsub("%%1", tostring(a)):gsub("%%2", tostring(b))) end }
mods.util = {}
mods.logger = { dbg = noop, info = noop, warn = noop }
mods.gettext = setmetatable({ ngettext = function(one, many, n) return n == 1 and one or many end },
    { __call = function(_, s) return s end })
mods["ui/event"] = { new = function(_, name) return { handler = "on" .. name } end }

local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
-- Scheduled work is run by hand; nothing here waits.
local scheduled = {}
function UIManager:scheduleIn(_s, fn) scheduled[#scheduled + 1] = fn end
function UIManager:unschedule() end

local class = {}
function class:extend(o)
    o = o or {}
    self.__index = self
    return setmetatable(o, self)
end
function class:new(o)
    o = self:extend(o)
    if o.init then o:init() end
    return o
end

mods["ffi/blitbuffer"] = { isColor8 = function(c) return c.color8 == true end }
mods["ui/font"] = { getFace = function(_, name, px) return { name = name, size = px } end }
mods["ui/gesturerange"] = class:extend{}
mods["ui/widget/container/inputcontainer"] = class:extend{}
mods["libs/libkoreader-lfs"] = { attributes = function() return "directory" end }
local function textWidget(o)
    local w = math.floor(#(o.text or "") * o.face.size * 0.6)
    o.getSize = function() return { w = w, h = math.floor(o.face.size * 1.2) } end
    o.paintTo, o.free = noop, noop
    return o
end
mods["ui/widget/textwidget"] = { new = function(_, o) return textWidget(o) end }
mods["ui/widget/textboxwidget"] = { new = function(_, o) return textWidget(o) end }
mods["ui/renderimage"] = { scaleBlitBuffer = function(_, _img, w, h)
    return { getWidth = function() return w end, getHeight = function() return h end, free = noop }
end }
mods["document/documentregistry"] = { hasProvider = function() return true end }
local FileChooser = { onMenuSelect = noop, refreshPath = noop }
mods["ui/widget/filechooser"] = FileChooser

local extracting, infos = false, {}
local cover = { getWidth = function() return 600 end, getHeight = function() return 900 end }
infos["/Books/Sea/Tides.epub"] = { cover_bb = cover, has_cover = "Y" }
mods.bookinfomanager = {
    getBookInfo = function(_, path, with_cover)
        local info = infos[path]
        if not info then return nil end
        if not with_cover then return { has_cover = info.has_cover } end
        return info
    end,
    extractInBackground = function(_, list) extracting = list; return true end,
    isExtractingInBackground = function() return extracting ~= false end,
}

-- The Home sheet as far as the folder builds on it: a frame at BOUNDS whose
-- body (the grid view) sits HEADER px below its top.
local BOUNDS = { x = 100, y = 100, w = 1064, h = 1400 }
local HEADER = 120
local Sheet = class:extend{}
function Sheet:bounds() return Geom:new{ x = BOUNDS.x, y = BOUNDS.y, w = BOUNDS.w, h = BOUNDS.h } end
function Sheet:refresh() self.build(self) end
function Sheet:u(n) return n end
function Sheet:hairline() return 1 end
function Sheet:box() return textWidget({ text = "Sea", face = { size = 21 } }) end
function Sheet:add(widget) self.view = widget end
function Sheet:handleEvent(event)
    local handler = self[event.handler]
    if handler then return handler(self, event) end
end
function Sheet:paintTo(bb)
    if self.view then self.view:paintTo(bb, BOUNDS.x + 32, BOUNDS.y + HEADER) end
end
function Sheet:close() UIManager:close(self) end
mods.kobo_home_sheets = {
    serifFile = function() return "serif" end,
    rowGlyph = function() return nil end,
    Sheet = { new = function(_, o)
        local p = Sheet:new(o)
        p.key_events = {}
        p.dimen = { w = 1264, h = 1680 }
        p.band = { h = 1400 }
        p.body_width = 1000
        p.colors = { paper = { color8 = true }, edge = {}, ink = "ink", muted = "muted" }
        o.build(p)
        return p
    end },
}

dofile(patches .. "/2-fern-library-folder.lua")
local Folder = assert(mods.fern_library_folder, "module published")

-- Home: a full-screen window under the folder, dithered as a cover grid is.
local home = { name = "filemanager", covers_fullscreen = true, dithered = true,
    handleEvent = noop, paintTo = noop }
UIManager:show(home)
UIManager:forceRePaint()

-- 13 items on a 4 × 3 grid: two pages, so the pager shows.
local items = {
    { text = "Tides.epub", path = "/Books/Sea/Tides.epub", is_file = true },
    { text = "Late.epub", path = "/Books/Sea/Late.epub", is_file = true },
    { text = "Short pieces/", path = "/Books/Sea/Short pieces" },
}
for i = 4, 13 do items[i] = { text = "Book " .. i .. ".epub", path = "/Books/Sea/Book" .. i .. ".epub", is_file = true } end
local chooser = {
    name = "filemanager", display_mode_type = "mosaic", path = "/Books",
    inner_dimen = { w = 1264, h = 1680 }, nb_cols = 4, nb_rows = 3, item_width = 280, item_height = 420,
    item_margin = 16, ui = {},
    genItemTableFromPath = function() return items end,
    getList = function() return {}, { 1 } end,
}

local function contains(region, rect)
    return region.x <= rect.x and region.y <= rect.y and region.x + region.w >= rect.x + rect.w
        and region.y + region.h >= rect.y + rect.h
end

-- A flash_ui tile unhighlight is already queued when the folder opens.
for _, flash_ui in ipairs({ true, false }) do
    sent = {}
    if flash_ui then UIManager:setDirty(nil, "ui", Geom:new{ x = 300, y = 150, w = 280, h = 420 }) end
    check(Folder.open(chooser, { path = "/Books/Sea" }), "the folder opens")
    check(#sent == 0, "open leaves refreshes to the existing queue")
    UIManager:forceRePaint()
    check(#sent == 1, "open sends one screen update with flash_ui=" .. tostring(flash_ui) .. ": " .. #sent)
    check(sent[1].mode == "full" and sent[1].dither and contains(sent[1], BOUNDS),
        "open covers the whole panel with full dither")
    if flash_ui then
        chooser.ui._fern_folder:close()
        UIManager:forceRePaint()
    end
end

local panel = chooser.ui._fern_folder
for _, turn in ipairs({ { delta = 1, cover = false }, { delta = -1, cover = true } }) do
    sent = {}
    panel:turn(turn.delta)
    check(#sent == 0, "page turn leaves refreshes to the existing queue")
    UIManager:forceRePaint()
    check(#sent == 1, "a page turn sends one screen update: " .. #sent)
    local r = sent[1]
    check(r.mode == (turn.cover and "full" or "ui") and r.dither == turn.cover,
        "page turn uses the cover waveform only for the cover page")
    check(r.y == panel.view:gridRect().y and r.y + r.h == BOUNDS.y + BOUNDS.h,
        "the page turn updates the grid and pager, leaving the header alone")
end

-- 🖼️ A late cover: its own tile, "ui", dithered, nothing else.
infos["/Books/Sea/Late.epub"] = { cover_bb = cover, has_cover = "Y" }
extracting = false
sent = {}
-- Run what is due twice (a waiting launch, then its check), the job done each time.
for _round = 1, 2 do
    local due = scheduled
    scheduled = {}
    for _i, fn in ipairs(due) do fn(); extracting = false end
end
UIManager:forceRePaint()
local tile = panel.view:screenTile(2)
check(#sent == 1 and sent[1].mode == "ui" and sent[1].dither and sent[1].x == tile.x and sent[1].y == tile.y
    and sent[1].w == tile.w and sent[1].h == tile.h,
    "the late cover repaints its tile alone with ui")

-- 🔁 A reload after a delete that leaves one page: the panel shrinks; Home's
-- strips go first (dithered, as Home), then the panel update.
for i = 13, 4, -1 do table.remove(items, i) end
local shrink = 100
local own_bounds = Sheet.bounds
local rebuilt = false
function Sheet:refresh()
    self.build(self)
    rebuilt = true
end
function Sheet:bounds()
    if rebuilt then return Geom:new{ x = BOUNDS.x, y = BOUNDS.y + shrink / 2, w = BOUNDS.w, h = BOUNDS.h - shrink } end
    return own_bounds(self)
end
sent = {}
panel:reload()
UIManager:forceRePaint()
check(#sent == 3, "two exposed strips and one panel update: " .. #sent)
for i = 1, 2 do
    local r = sent[i]
    check(r.mode == "ui" and r.dither
        and (r.y + r.h <= BOUNDS.y + shrink / 2 or r.y >= BOUNDS.y + BOUNDS.h - shrink / 2),
        "an exposed Home strip takes Home's dither")
end
check(sent[3].mode == "full" and sent[3].dither and contains(sent[3], panel:bounds()),
    "the smaller panel updates once")

print(("PASS Fern floating folder through the real UIManager queue: one update for open and page turns,"
    .. " late cover, shrink (%d checks)"):format(checks))
