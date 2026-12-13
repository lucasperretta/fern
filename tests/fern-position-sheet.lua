-- run-host: {repo} {tmp} {stock}
-- Host test for patches/2-fern-position-sheet.lua (R73, the reading-position
-- Verdict sheet), with StorytellerBookSync.lua built from the four Storyteller
-- Sync patches as tests/run-host.sh builds it, and stock KOReader's own
-- InputContainer, Geom, GestureRange, Event and Key, so taps and keys are
-- dispatched the way the reader dispatches them.
-- 1. Same behaviour: every way out (Keep Kobo, Use Storyteller, Decide later,
--    a tap outside, Back or a page button) has the same effect through the
--    sheet as through the stock ButtonDialog, in both directions and when the
--    two round to the same tenth.
-- 2. The side named ahead is where Use Storyteller goes: the landing page is
--    resolved as the plugin's jump resolves it (fragment, then chapter
--    progression); unknown or contrary: no side is named.
-- 3. Narration turning the page while the sheet is open: the next paint
--    names the side ahead from the page now.
-- 4. Callbacks are read at tap time, so the wrappers that
--    2-fern-reading-sync.lua adds (loaded here as shipped) run.
-- 5. Texts: "Storyteller is 6.5% ahead" / "Kobo is 6.5% ahead", the
--    positions line behind → ahead, the button wording, the filled button on
--    the ahead side; "Both at about 47.8%" with both buttons outlined.
-- 6. Accent: the palette accent's badge fill, else #176343.
-- 7. Refresh: "ui" when shown; on close a regional "flashui" over the frame
--    and its shadow over reader text, "ui" over the panel.
-- 8. Place: just above the footer; keys (Back, Menu or Left, page keys);
--    stock dialog kept when turned off, without a percentage, with one
--    outside 0..1, or with other buttons.
-- Usage: luajit tests/fern-position-sheet.lua <repo root> <tmp dir> <KOReader dir>
local repo, tmp = assert(arg[1], "repo root"), assert(arg[2], "tmp dir")
local stock = assert(arg[3], "stock KOReader tree")
package.path = stock .. "/frontend/?.lua;" .. package.path
-- As KOReader's setupkoenv provides them on LuaJIT.
table.pack = table.pack or function(...) return { n = select("#", ...), ... } end
table.unpack = table.unpack or unpack
local failures, checks = 0, 0
local function check(cond, msg)
    checks = checks + 1
    if not cond then failures = failures + 1; print("FAIL " .. msg) end
end
local function eq(a, b, msg) check(a == b, ("%s: expected %s, got %s"):format(msg, tostring(b), tostring(a))) end

-- ── Build StorytellerBookSync.lua from the patches ──────────────────────
local build_dir = tmp .. "/sync"
local script = tmp .. "/build.sh"
local file = assert(io.open(script, "wb"))
file:write([==[
set -e
patch_files() { # patch file...
    awk -v want=" ${*:2} " '
        left > 0 || right > 0 {
            c = substr($0, 1, 1)
            if (c != "+" && c != "\\") left--
            if (c != "-" && c != "\\") right--
            if (keep) print
            next
        }
        /^--- / { from = $0; next }
        /^\+\+\+ / {
            name = $2; sub(/^b\//, "", name)
            keep = index(want, " " name " ") > 0
            if (keep) { print from; print }
            next
        }
        /^@@ / {
            split($2, a, ","); split($3, b, ",")
            left = (2 in a) ? a[2] : 1; right = (2 in b) ? b[2] : 1
            if (keep) print
        }' "$1"
}
rm -rf "$2"; mkdir -p "$2"
for patch in storyteller-book-sync storyteller-keep-kobo-responsive-v2 storyteller-suspend-sync \
        storyteller-session-fixes; do
    patch_files "$1/patches/$patch.patch" StorytellerBookSync.lua | (cd "$2" && patch -s -F0 -p1)
done
]==])
file:close()
assert(os.execute("bash " .. script .. " '" .. repo .. "' '" .. build_dir .. "'") == 0, "could not build the plugin file")

-- ── Stubs ───────────────────────────────────────────────────────────────
local noop = function() end
local settings_values = {}
G_reader_settings = {
    isTrue = function(_, k) return settings_values[k] == true end,
    readSetting = function(_, k) return settings_values[k] end,
}
local SW, SH = 1264, 1680
local function u(n) return math.floor(n * math.min(SW, SH) / 500 + 0.5) end
local has_keys, few_keys = true, false
package.loaded.device = {
    input = { group = { Back = { "Back" }, PgFwd = { "LPgFwd", "RPgFwd" }, PgBack = { "LPgBack", "RPgBack" } } },
    screen = {
        getWidth = function() return SW end, getHeight = function() return SH end,
        scaleBySize = function(_, v) return v end,
    },
    hasKeys = function() return has_keys end,
    hasFewKeys = function() return few_keys end,
    isTouchDevice = function() return true end,
}
package.loaded.logger = { warn = noop, info = noop, dbg = noop }
package.loaded.gettext = setmetatable({}, { __call = function(_, t) return t end })
package.loaded["ffi/util"] = { template = function(s, ...)
    local args = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end }
package.loaded.socket = { gettime = function() return 0 end }
package.loaded["ui/time"] = { s = function(n) return n end, now = function() return 0 end }
package.loaded.dbg = { guard = noop }

local BB = {
    TYPE_BB8 = 1, TYPE_BBRGB32 = 5,
    Color8 = function(v) return { kind = "gray", a = v } end,
    ColorRGB32 = function(r, g, b, a) return { kind = "rgb", r = r, g = g, b = b, alpha = a } end,
}
BB.COLOR_WHITE, BB.COLOR_BLACK = BB.Color8(255), BB.Color8(0)
function BB.new(w, h)
    return { w = w, h = h, px = {},
        fill = noop,
        setPixel = function(self, x, y, c) self.px[y * w + x] = c.a end,
        getWidth = function() return w end, getHeight = function() return h end }
end
package.loaded["ffi/blitbuffer"] = BB
package.loaded["ui/font"] = { getFace = function(_, name, size) return { name = name, size = size } end }

-- Stock's own geometry, events and keys.
local Geom = require("ui/geometry")
local Event = require("ui/event")
local Key = require("device/key")
local function point(x, y) return Geom:new{ x = x, y = y, w = 0, h = 0 } end

local Widget = {}
Widget.__index = Widget
function Widget:extend(o) o = o or {}; o.__index = o; return setmetatable(o, { __index = self }) end
function Widget:new(o)
    o = setmetatable(o or {}, self)
    if o.init then o:init() end
    return o
end
local Text = Widget:extend{}
function Text:getSize()
    local w = math.floor(#self.text * self.face.size * 0.5)
    if self.max_width then w = math.min(w, self.max_width) end
    return { w = w, h = math.floor(self.face.size * 1.4) }
end
function Text:paintTo(bb, x, y)
    bb.log[#bb.log + 1] = { op = "text", text = self.text, x = x, y = y, size = self:getSize(), color = self.fgcolor,
        file = self.face.name }
end
function Text:free() self.freed = true end
package.loaded["ui/widget/textwidget"] = Text

local stock_made = 0
package.loaded["ui/widget/buttondialog"] = { new = function(_, o)
    stock_made = stock_made + 1
    o._stock = true
    return o
end }
package.loaded["ui/widget/infomessage"] = { new = function(_, o) return o end }
package.loaded["ui/network/manager"] = { isConnected = function() return true end }

local shown, dirty = {}, {}
local UIManager = {
    show = function(_, widget)
        shown[#shown + 1] = widget
        if widget.onShow then widget:onShow() end
    end,
    close = function(_, widget)
        for i = #shown, 1, -1 do
            if shown[i] == widget then
                table.remove(shown, i)
                if widget.onCloseWidget then widget:onCloseWidget() end
            end
        end
    end,
    setDirty = function(_, widget, kind, region) dirty[#dirty + 1] = { widget = widget, kind = kind, region = region } end,
    scheduleIn = noop, unschedule = noop, nextTick = noop,
}
package.loaded["ui/uimanager"] = UIManager

-- Positions. `position` is the Kobo now: its page and its percentage
-- (0..1). A Storyteller locator carries the page its chapter progression
-- resolves to (`page`, nil when it can't be resolved) and, optionally, a
-- fragment (`xpath`) whose page is in `fragments`.
local position = { page = 413, part = 0.413 }
local fragments = {}
local located = 0
local function locator(page, part, xpath)
    return { href = "ch1", page = page, xpath = xpath, locations = { totalProgression = part } }
end
local Locator = {
    buildCurrentLocator = function()
        located = located + 1
        return locator(position.page, position.part)
    end,
    locatorsEqual = function(a, b) return a and b and a.page == b.page and a.href == b.href or false end,
    createXPathFromLocator = function(value) return value.xpath end,
    getPageFromLocator = function(value) return value.page end,
}
package.loaded["LocatorHelper"] = Locator
package.loaded["StorytellerApi"] = {}
package.loaded["StorytellerBookLink"] = { resolveBookUuid = function(_, cb) cb("book") end }
package.loaded["StorytellerBookmarkJob"] = { start = noop }

local BookSync = dofile(build_dir .. "/StorytellerBookSync.lua")
local Sheet = dofile(repo .. "/patches/2-fern-position-sheet.lua")
eq(package.loaded.fern_position_sheet, Sheet, "the patch registers the factory")
package.loaded.fern_position_sheet = nil
check(getmetatable(Sheet.Sheet).__index == require("ui/widget/container/inputcontainer"),
    "the sheet is stock's InputContainer")

-- ── One choice, through the stock dialog or the sheet ───────────────────
local document = {
    getCurrentPage = function() return position.page end,
    getPageCount = function() return 1000 end,
    isXPointerInDocument = function(_, xp) return fragments[xp] ~= nil end,
    getPageFromXPointer = function(_, xp) return fragments[xp] end,
    isXPointerInCurrentPage = function(_, xp) return fragments[xp] == position.page end,
}
local function newBookSync(events)
    local doc_settings = { readSetting = function(_, k) return k == "storyteller_book_uuid" and "book" or nil end }
    local ui = { document = document, doc_settings = doc_settings, link = {} }
    local plugin = {
        name = "storytellersync",
        settings = { server_url = "server", auth_token = "token" },
        isLoggedIn = function() return true end,
        ui = ui,
        -- As StorytellerSyncEngine:syncToRemoteLocator (pinned ef852ec):
        -- the fragment, else the chapter progression, else the percentage.
        engine = { syncToRemoteLocator = function(_, value, xpath)
            local target
            if xpath and ui.link and ui.document:isXPointerInDocument(xpath) then
                target = ui.document:getPageFromXPointer(xpath)
            else
                target = Locator.getPageFromLocator(value, ui)
            end
            target = target or math.floor(value.locations.totalProgression * 1000)
            events[#events + 1] = "jump " .. target
            position.page, position.part = target, value.locations.totalProgression
        end },
    }
    local book_sync = BookSync:new(plugin)
    book_sync.active = false
    book_sync.keepKobo = function(_, session, remote)
        events[#events + 1] = "keep kobo " .. session.position.page .. " over " .. tostring(remote.locator.page)
    end
    plugin.book_sync = book_sync
    return book_sync
end

local function present(book_sync, kobo, storyteller)
    position.page, position.part = kobo[1], kobo[2]
    local xpath
    if storyteller[3] then
        xpath = "#frag" .. storyteller[3]
        fragments[xpath] = storyteller[3]
    end
    book_sync:presentComparison("book", locator(kobo[1], kobo[2]),
        { locator = locator(storyteller[1], storyteller[2], xpath), timestamp = 7 }, true)
    return book_sync.dialog
end

-- Dispatch through stock's InputContainer, as UIManager does.
local function tapAt(dialog, x, y)
    return dialog:handleEvent(Event:new("Gesture", { ges = "tap", pos = point(x, y) }))
end
local function press(dialog, name)
    return dialog:handleEvent(Event:new("KeyPress", Key:new(name, {})))
end
local function center(box) return box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2) end
local function buttonOf(dialog, side)
    for _, button in ipairs(dialog.geom.buttons) do
        if button.side == side then return button end
    end
    error("no " .. side .. " button")
end

-- The sheet's own target for an action.
local function sheetTap(dialog, action)
    local L = dialog.geom
    if action == "kobo" or action == "storyteller" then
        return tapAt(dialog, center(buttonOf(dialog, action).box))
    elseif action == "later" then
        return tapAt(dialog, center(L.later_hit))
    elseif action == "outside" then
        return tapAt(dialog, 20, 20)
    elseif action == "inside" then
        return tapAt(dialog, L.x + math.floor(L.w / 2), L.y + 4)
    elseif action == "key" then
        return press(dialog, "Back")
    end
end

-- What stock's ButtonDialog does for the same action.
local function stockTap(dialog, action)
    if action == "kobo" then dialog.buttons[1][1].callback()
    elseif action == "storyteller" then dialog.buttons[1][2].callback()
    elseif action == "later" then dialog.buttons[2][1].callback()
    elseif action == "outside" or action == "key" then
        if dialog.tap_close_callback then dialog.tap_close_callback() end
        UIManager:close(dialog)
    end
end

local CASES = {
    storyteller = { kobo = { 413, 0.413 }, storyteller = { 478, 0.478 } },
    kobo = { kobo = { 478, 0.478 }, storyteller = { 413, 0.413 } },
    equal = { kobo = { 478, 0.4781 }, storyteller = { 479, 0.4779 } },
}

local function run(mode, case, action)
    package.loaded.fern_position_sheet = mode == "sheet" and Sheet or nil
    shown, dirty = {}, {}
    local c = CASES[case]
    local events = {}
    local book_sync = newBookSync(events)
    local dialog = present(book_sync, c.kobo, c.storyteller)
    assert(dialog and shown[1] == dialog, "the choice is shown")
    if mode == "sheet" then sheetTap(dialog, action) else stockTap(dialog, action) end
    local session = book_sync.session
    events[#events + 1] = ("dialog %s, shown %d, page %d, accepted %s"):format(
        tostring(book_sync.dialog == nil and "closed" or "open"), #shown, position.page,
        tostring(session and session.remote and session.remote.locator and session.remote.locator.page))
    package.loaded.fern_position_sheet = nil
    return table.concat(events, "; "), dialog
end

for case in pairs(CASES) do
    for _, action in ipairs({ "kobo", "storyteller", "later", "outside", "key" }) do
        local before = stock_made
        local stock_result = run("stock", case, action)
        eq(stock_made, before + 1, case .. "/" .. action .. ": stock builds a ButtonDialog without the patch")
        local sheet, dialog = run("sheet", case, action)
        eq(stock_made, before + 1, case .. "/" .. action .. ": the sheet replaces the ButtonDialog")
        check(dialog.geom ~= nil, case .. "/" .. action .. ": the sheet is shown")
        eq(sheet, stock_result, case .. "/" .. action .. ": same outcome as the stock dialog")
    end
end
-- Spot checks of the outcomes themselves.
eq(run("sheet", "storyteller", "kobo"), "keep kobo 413 over 478; dialog closed, shown 0, page 413, accepted nil",
    "Stay at 41.3% keeps the Kobo position")
eq(run("sheet", "storyteller", "storyteller"), "jump 478; dialog closed, shown 0, page 478, accepted 478",
    "Jump ahead uses Storyteller")
eq(run("sheet", "kobo", "storyteller"), "jump 413; dialog closed, shown 0, page 413, accepted 413",
    "Go back uses Storyteller")
eq(run("sheet", "kobo", "later"), "dialog closed, shown 0, page 478, accepted nil", "Decide later moves nothing")
-- A tap on the sheet itself does nothing.
do
    local events, dialog = run("sheet", "storyteller", "inside")
    eq(events, "dialog open, shown 1, page 413, accepted nil", "a tap on the sheet's paper keeps it open")
    check(dialog.geom, "inside tap ran on the sheet")
end

-- ── Texts, sides and accent ─────────────────────────────────────────────
local function paint(sheet, rgb)
    local bb = { log = {}, getType = function() return rgb and BB.TYPE_BBRGB32 or BB.TYPE_BB8 end }
    function bb:paintRoundedRect(x, y, w, h, c, r)
        assert(c.kind == "gray", "the plain painter takes grays only (it flattens RGB to gray)")
        self.log[#self.log + 1] = { op = "rect", x = x, y = y, w = w, h = h, color = c, r = r }
    end
    if rgb then
        function bb:paintRoundedRectRGB32(x, y, w, h, c, r)
            assert(c.kind == "rgb", "the RGB32 painter takes RGB colors")
            self.log[#self.log + 1] = { op = "rect", x = x, y = y, w = w, h = h, color = c, r = r }
        end
    end
    function bb:colorblitFrom(mask, x, y, _, _, w, h, c)
        self.log[#self.log + 1] = { op = "glyph", x = x, y = y, w = w, h = h, color = c, mask = mask }
    end
    function bb:colorblitFromRGB32(mask, x, y, _, _, w, h, c)
        self.log[#self.log + 1] = { op = "glyph", x = x, y = y, w = w, h = h, color = c, mask = mask }
    end
    sheet:paintTo(bb, 0, 0)
    return bb.log
end

local function texts(log)
    local out = {}
    for _, item in ipairs(log) do if item.op == "text" then out[item.text] = item end end
    return out
end

-- ── The side named ahead is where Use Storyteller goes ──────────────────
-- kobo = { page, part }, storyteller = { chapter page, part, fragment page }.
local MOVES = {
    { "forward on both", { 413, 0.413 }, { 478, 0.478 }, "storyteller" },
    { "back on both", { 478, 0.478 }, { 413, 0.413 }, "kobo" },
    { "a higher percentage whose chapter page is behind (review B1)", { 125, 0.413 }, { 111, 0.478 }, nil },
    { "a lower percentage whose chapter page is ahead", { 125, 0.478 }, { 140, 0.413 }, nil },
    { "the fragment first: forward, though the chapter page is behind", { 125, 0.413 }, { 111, 0.478, 130 },
        "storyteller" },
    { "the fragment first: back, though the chapter page is ahead", { 125, 0.478 }, { 140, 0.413, 120 }, "kobo" },
    { "the fragment first: behind a higher percentage", { 125, 0.413 }, { 140, 0.478, 120 }, nil },
    { "unresolved (the percentage fallback)", { 125, 0.413 }, { nil, 0.478 }, nil },
}
for _, m in ipairs(MOVES) do
    local name, kobo, storyteller, ahead = m[1], m[2], m[3], m[4]
    package.loaded.fern_position_sheet = Sheet
    shown, dirty = {}, {}
    local events = {}
    local book_sync = newBookSync(events)
    local dialog = present(book_sync, kobo, storyteller)
    local t = texts(paint(dialog, true))
    local v = dialog.verdict
    eq(v.ahead, ahead, name .. ": the side named ahead")
    if ahead then
        check(buttonOf(dialog, ahead).primary, name .. ": the ahead side is filled")
    else
        check(v.neutral, name .. ": no side named")
        check(not buttonOf(dialog, "kobo").primary and not buttonOf(dialog, "storyteller").primary,
            name .. ": both buttons outlined")
        local k, s = ("%.1f%%"):format(kobo[2] * 100), ("%.1f%%"):format(storyteller[2] * 100)
        check(t["Kobo " .. k .. " · Storyteller " .. s], name .. ": both positions in the headline")
        check(t["Keep Kobo"] and t["Use Storyteller"], name .. ": the plugin's own labels")
        check(not dialog.geom.disc, name .. ": no ahead disc")
    end
    for text in pairs(t) do
        check(not text:find("ahead to", 1, true) or ahead == "storyteller", name .. ": no Jump ahead unless forward")
        check(not text:find("Go back", 1, true) or ahead == "kobo", name .. ": no Go back unless backward")
    end
    local before = position.page
    sheetTap(dialog, "storyteller")
    local after = position.page
    check(after ~= before, name .. ": Use Storyteller moved the reader")
    if ahead == "storyteller" then check(after > before, name .. ": and forward, as the sheet said") end
    if ahead == "kobo" then check(after < before, name .. ": and back, as the sheet said") end
    package.loaded.fern_position_sheet = nil
end
-- The plugin's where() for another document: no side named.
do
    package.loaded.fern_position_sheet = Sheet
    local book_sync = newBookSync({})
    local dialog = present(book_sync, { 413, 0.413 }, { 478, 0.478 })
    book_sync.plugin.ui.document = {}
    paint(dialog, true)
    check(dialog.verdict.neutral, "another document: no side named")
    book_sync.plugin.ui.document = document
    package.loaded.fern_position_sheet = nil
end

-- ── Narration turns the page while the sheet is open ────────────────────
do
    package.loaded.fern_position_sheet = Sheet
    shown, dirty = {}, {}
    local events = {}
    local book_sync = newBookSync(events)
    local dialog = present(book_sync, { 125, 0.477 }, { 126, 0.478 })
    local t = texts(paint(dialog, true))
    check(t["Storyteller is 0.1% ahead"] and t["Jump ahead to 47.8%"] and t["Stay at 47.7%"],
        "narration: Storyteller ahead at first")
    local reads = located
    paint(dialog, true)
    eq(located, reads, "narration: a repaint on the same page reads no position")
    -- Narration turns to page 127 (47.9%).
    position.page, position.part = 127, 0.479
    dirty = {}
    t = texts(paint(dialog, true))
    eq(located, reads + 1, "narration: a new page reads the position once")
    check(t["Kobo is 0.1% ahead"] and t["Go back to 47.8%"] and t["Stay at 47.9%"],
        "narration: the next paint names the Kobo ahead")
    check(not t["Jump ahead to 47.8%"] and not t["Stay at 47.7%"], "narration: no stale labels")
    check(buttonOf(dialog, "kobo").primary and not buttonOf(dialog, "storyteller").primary,
        "narration: the Kobo side is filled now")
    eq(dialog.geom.buttons[2].side, "kobo", "narration: the filled button moved to the right")
    eq(#dirty, 0, "narration: same size, no refresh of its own")
    sheetTap(dialog, "storyteller")
    eq(events[#events], "jump 126", "narration: Go back goes back")
    check(position.page < 127, "narration: the move is backward, as shown")

    -- A page turn onto the landing page: no side named; the sheet is
    -- shorter, and its old area is refreshed with the page.
    shown, dirty = {}, {}
    events = {}
    book_sync = newBookSync(events)
    dialog = present(book_sync, { 125, 0.477 }, { 128, 0.479 })
    paint(dialog, true)
    local tall = dialog:bounds()
    position.page, position.part = 128, 0.4791
    dirty = {}
    t = texts(paint(dialog, true))
    check(t["Both at about 47.9%"], "narration: on the landing page, both at about 47.9%")
    check(dialog.geom.h < tall.h, "narration: the shorter sheet")
    eq(#dirty, 1, "narration: one refresh for the change of size")
    local r = dirty[1] and dirty[1].region
    check(dirty[1] and dirty[1].kind == "ui" and dirty[1].widget == nil and r and r:contains(tall)
        and r:contains(dialog:bounds()), "narration: ui over the old and the new area")
    -- Taps follow what is painted.
    -- (The page moved since the choice opened, so Keep Kobo accepts the
    -- bookmark shown, as storyteller-session-fixes.patch does.)
    sheetTap(dialog, "kobo")
    check(book_sync.dialog == nil and #events == 0 and book_sync.session.remote.locator.page == 128,
        "narration: the Keep Kobo button where it is painted now")
    package.loaded.fern_position_sheet = nil
end

-- ── Real wrappers: 2-fern-reading-sync.lua as shipped ───────────────────
local reading_sync
do
    package.loaded.pluginloader = { createPluginInstance = function() return true end }
    reading_sync = dofile(repo .. "/patches/2-fern-reading-sync.lua")
    local function row(kobo, storyteller)
        package.loaded.fern_position_sheet = Sheet
        shown, dirty = {}, {}
        local events = {}
        local book_sync = newBookSync(events)
        local item = { text = "Sync now", callback = function() present(book_sync, kobo, storyteller) end }
        reading_sync.answering(item, book_sync.plugin)
        local menu = { repaints = 0, updateItems = function(m) m.repaints = m.repaints + 1 end }
        item.callback(menu)
        local dialog = book_sync.dialog
        check(dialog and dialog.geom and shown[#shown] == dialog, "panel: the sheet is shown from the row")
        local job = item._fern_job
        check(job and job.choice_widget == dialog, "panel: the row waits on the sheet")
        return item, menu, dialog, book_sync, events, job
    end
    local item, menu, dialog, book_sync, events, job = row({ 413, 0.413 }, { 478, 0.478 })
    sheetTap(dialog, "storyteller")
    eq(events[1], "jump 478", "panel: Jump ahead runs the plugin's jump through the row's wrapper")
    eq(job.choice, false, "panel: the wrapper saw the choice")
    eq(item._fern_job, nil, "panel: the row is finished")
    check(menu.repaints > 0, "panel: the row repaints")
    eq(#shown, 0, "panel: the sheet closed")

    item, menu, dialog, book_sync, events, job = row({ 413, 0.413 }, { 478, 0.478 })
    sheetTap(dialog, "kobo")
    eq(events[1], "keep kobo 413 over 478", "panel: Stay runs Keep Kobo through the wrapper")
    eq(item._fern_job, nil, "panel: Stay finishes the row")

    for _, way in ipairs({ "outside", "key", "later" }) do
        item, menu, dialog, book_sync, events, job = row({ 413, 0.413 }, { 478, 0.478 })
        sheetTap(dialog, way)
        eq(#events, 0, "panel: " .. way .. " moves nothing")
        eq(item._fern_job, nil, "panel: " .. way .. " finishes the row")
        eq(book_sync.dialog, nil, "panel: " .. way .. " closes the plugin's dialog")
        eq(#shown, 0, "panel: " .. way .. " closes the sheet")
        eq(position.page, 413, "panel: " .. way .. " keeps the page")
    end

    -- Closing the panel while the sheet is open closes the sheet.
    item, menu, dialog, book_sync, events, job = row({ 413, 0.413 }, { 478, 0.478 })
    dirty = {}
    menu:onCloseWidget()
    eq(#shown, 0, "panel closed: the sheet closes with it")
    eq(book_sync.dialog, nil, "panel closed: no dialog left")
    eq(dirty[1] and dirty[1].kind, "flashui", "panel closed: the sheet's area refreshes as on any close")
    package.loaded.fern_position_sheet = nil
end

-- ── Late-bound callbacks ─────────────────────────────────────────────────
do
    package.loaded.fern_position_sheet = Sheet
    shown, dirty = {}, {}
    local events = {}
    local book_sync = newBookSync(events)
    local dialog = present(book_sync, { 413, 0.413 }, { 478, 0.478 })
    local wrapped = {}
    for _, row in ipairs(dialog.buttons) do
        for _, entry in ipairs(row) do
            local callback = entry.callback
            entry.callback = function(...) wrapped[#wrapped + 1] = entry.text; return callback(...) end
        end
    end
    sheetTap(dialog, "storyteller")
    eq(wrapped[1], "Use Storyteller", "a wrapper added after construction runs on tap")
    eq(events[1], "jump 478", "and the plugin's callback after it")
    package.loaded.fern_position_sheet = nil
end

-- ── Texts, sides and accent (the sheet alone) ───────────────────────────
-- where(): the page now and the landing page, in the percentages' order.
local function spec(kobo_part, storyteller_part, buttons, no_where)
    return {
        title = "Choose a reading position", dismissable = true, tap_close_callback = noop,
        kobo_locator = kobo_part and locator(1, kobo_part), storyteller_locator = storyteller_part and locator(2, storyteller_part),
        where = not no_where and function()
            return 500, (storyteller_part or 0) > (kobo_part or 0) and 600 or 400
        end or nil,
        buttons = buttons or { { { text = "Keep Kobo", callback = noop }, { text = "Use Storyteller", callback = noop } },
            { { text = "Decide later", id = "close", callback = noop } } },
    }
end

local function inside(item, box)
    local w, h = item.w or (item.size and item.size.w) or 0, item.h or (item.size and item.size.h) or 0
    return item.x >= box.x and item.y >= box.y and item.x + w <= box.x + box.w and item.y + h <= box.y + box.h
end

local function rgbOf(c) return c and c.kind == "rgb" and ("%02x%02x%02x"):format(c.r, c.g, c.b) end

-- Storyteller ahead.
do
    local sheet = Sheet:new(spec(0.413, 0.478))
    check(sheet.geom, "storyteller ahead: a sheet")
    local log = paint(sheet, true)
    local t = texts(log)
    for _, s in ipairs({ "Storyteller is 6.5% ahead", "Kobo 41.3%", "Storyteller 47.8%", "Stay at 41.3%",
            "Jump ahead to 47.8%", "Decide later" }) do
        check(t[s], "storyteller ahead shows " .. s)
    end
    check(not t["Choose a reading position"], "no title")
    eq(t["Storyteller is 6.5% ahead"].file, "noto/NotoSerif-Bold.ttf", "headline in the serif bold")
    eq(t["Storyteller 47.8%"].file, "noto/NotoSans-Bold.ttf", "the ahead position in bold")
    check(t["Kobo 41.3%"].x < t["Storyteller 47.8%"].x, "behind → ahead")
    local L = sheet.geom
    eq(L.buttons[1].side, "kobo", "Kobo (behind) on the left")
    eq(L.buttons[2].side, "storyteller", "Storyteller (ahead) on the right")
    check(not L.buttons[1].primary and L.buttons[2].primary, "only the ahead side is filled")
    check(L.buttons[2].box.w > L.buttons[1].box.w, "the filled button is the wider one")
    eq(L.disc.kind, "storyteller", "the disc carries the Storyteller glyph")
    -- The filled button: accent fill, white bold label.
    local fill
    for _, item in ipairs(log) do
        if item.op == "rect" and item.x == L.buttons[2].box.x and item.y == L.buttons[2].box.y and item.w == L.buttons[2].box.w then
            fill = item
        end
    end
    eq(rgbOf(fill and fill.color), "176343", "no theme: the fallback accent #176343")
    eq(t["Jump ahead to 47.8%"].color, BB.COLOR_WHITE, "white label on the filled button")
    eq(t["Jump ahead to 47.8%"].file, "noto/NotoSans-Bold.ttf", "bold label on the filled button")
    check(t["Decide later"].color.a > t["Storyteller is 6.5% ahead"].color.a, "Decide later is lighter (quiet) gray")
    -- Everything inside the frame; Decide later top right.
    local frame = Geom:new{ x = L.x, y = L.y, w = L.w, h = L.h }
    for _, item in ipairs(log) do
        if item.op ~= "rect" then check(inside(item, frame), "inside the frame: " .. (item.text or item.op)) end
    end
    check(t["Decide later"].x > t["Storyteller is 6.5% ahead"].x + t["Storyteller is 6.5% ahead"].size.w,
        "Decide later right of the headline")
    check(t["Decide later"].y < t["Kobo 41.3%"].y, "Decide later on the headline's row")
    check(L.later_hit.h >= u(40), "Decide later has a 40-unit target")
    -- Glyphs drawn, white in the disc.
    local glyphs = 0
    for _, item in ipairs(log) do if item.op == "glyph" then glyphs = glyphs + 1 end end
    eq(glyphs, 4, "disc glyph, arrow and a glyph on each button")
    -- Grayscale: the fill is the accent's gray.
    local gray_log = paint(sheet, false)
    for _, item in ipairs(gray_log) do
        if item.op == "rect" then check(item.color.kind == "gray", "grayscale target: gray paints only") end
    end
end

-- Kobo ahead.
do
    local sheet = Sheet:new(spec(0.478, 0.413))
    local t = texts(paint(sheet, true))
    for _, s in ipairs({ "Kobo is 6.5% ahead", "Storyteller 41.3%", "Kobo 47.8%", "Go back to 41.3%", "Stay at 47.8%" }) do
        check(t[s], "kobo ahead shows " .. s)
    end
    check(t["Storyteller 41.3%"].x < t["Kobo 47.8%"].x, "kobo ahead: behind → ahead")
    local L = sheet.geom
    eq(L.buttons[1].side, "storyteller", "kobo ahead: Storyteller (behind) left")
    check(L.buttons[2].side == "kobo" and L.buttons[2].primary, "kobo ahead: Kobo filled on the right")
    eq(L.disc.kind, "kobo", "kobo ahead: the disc carries the Kobo glyph")
end

-- The difference is taken between the rounded values shown.
do
    local t = texts(paint(Sheet:new(spec(0.41349, 0.47851)), true))
    check(t["Kobo 41.3%"] and t["Storyteller 47.9%"] and t["Storyteller is 6.6% ahead"],
        "headline difference matches the shown numbers (47.9 - 41.3)")
    t = texts(paint(Sheet:new(spec(0, 1)), true))
    check(t["Storyteller is 100.0% ahead"] and t["Kobo 0.0%"], "start and end of the book")
end

-- Equal after rounding.
do
    local sheet = Sheet:new(spec(0.4781, 0.4779))
    local log = paint(sheet, true)
    local t = texts(log)
    check(t["Both at about 47.8%"], "equal: Both at about 47.8%")
    check(t["Keep Kobo"] and t["Use Storyteller"], "equal: the plugin's own labels")
    check(not t["Kobo 47.8%"], "equal: no positions line")
    local L = sheet.geom
    check(not L.disc, "equal: no ahead disc")
    check(not L.buttons[1].primary and not L.buttons[2].primary, "equal: both buttons outlined")
    eq(L.buttons[1].side, "kobo", "equal: Kobo left")
    check(math.abs(L.buttons[1].box.w - L.buttons[2].box.w) <= 1, "equal: half and half")
    check(L.h < Sheet:new(spec(0.413, 0.478)).geom.h, "equal: a shorter sheet")
end

-- No where() (an older plugin build): no side named.
do
    local sheet = Sheet:new(spec(0.413, 0.478, nil, true))
    local t = texts(paint(sheet, true))
    check(t["Kobo 41.3% · Storyteller 47.8%"], "no where(): both positions, no side named")
    check(not sheet.geom.buttons[1].primary and not sheet.geom.buttons[2].primary, "no where(): both outlined")
    local failing = spec(0.413, 0.478)
    failing.where = function() error("gone") end
    check(Sheet:new(failing).verdict.neutral, "a failing where(): no side named")
end

-- Palette accent through the badge fill.
do
    local resolved = { accent = { 0x99, 0x4a, 0x5c }, ink = { 0x25, 0x2a, 0x24 } }
    package.loaded.kobo_theme = { resolved = function() return resolved end }
    Sheet._setTile({ badgeFill = function(accent)
        eq(accent, resolved.accent, "the badge fill is taken from the palette accent")
        return { 0x5a, 0x10, 0x22 }
    end })
    eq(table.concat(Sheet.accentFill(), ","), "90,16,34", "accent: the palette's badge fill")
    local sheet = Sheet:new(spec(0.413, 0.478))
    local L, fill = sheet.geom, nil
    for _, item in ipairs(paint(sheet, true)) do
        if item.op == "rect" and item.x == L.buttons[2].box.x and item.w == L.buttons[2].box.w then fill = item end
    end
    eq(rgbOf(fill and fill.color), "5a1022", "the filled button paints the palette fill")
    Sheet._setTile(false)
    eq(table.concat(Sheet.accentFill(), ","), "23,99,67", "no tile module: #176343")
    package.loaded.kobo_theme = nil
end

-- ── Refresh ─────────────────────────────────────────────────────────────
do
    shown, dirty = {}, {}
    local sheet = Sheet:new(spec(0.413, 0.478))
    UIManager:show(sheet)
    eq(dirty[1].kind, "ui", "shown with ui")
    local b = sheet:bounds()
    eq(b.h, sheet.geom.h + sheet.geom.shadow, "the refresh region covers the shadow")
    paint(sheet, true)
    UIManager:close(sheet)
    eq(dirty[2].kind, "flashui", "closed over reader text with a regional flashui")
    local r = dirty[2].region
    check(r.x == sheet.geom.x and r.y == sheet.geom.y and r.w == sheet.geom.w
        and r.h == sheet.geom.h + sheet.geom.shadow, "the flash covers the frame and its shadow")
    eq(dirty[2].widget, nil, "the close repaints what is under the sheet")
    package.loaded.kobo_popup_rules = { overReader = function() return false end }
    shown, dirty = {}, {}
    sheet = Sheet:new(spec(0.413, 0.478))
    UIManager:show(sheet)
    UIManager:close(sheet)
    eq(dirty[2].kind, "ui", "over the panel: ui (the panel repaints itself)")
    package.loaded.kobo_popup_rules = { overReader = function() return true end }
    shown, dirty = {}, {}
    sheet = Sheet:new(spec(0.413, 0.478))
    UIManager:show(sheet)
    paint(sheet, true)
    paint(sheet, true)
    UIManager:close(sheet)
    eq(dirty[2].kind, "flashui", "the popup rule's reader case: flashui")
    eq(#dirty, 2, "one refresh to show, one to close; repaints add none")
    package.loaded.kobo_popup_rules = nil
end

-- ── Place and size ──────────────────────────────────────────────────────
do
    local L = Sheet:new(spec(0.413, 0.478)).geom
    eq(L.w, SW - 2 * u(16), "full width less the margins")
    eq(L.y + L.h + L.shadow, SH - u(53), "outside the reader: where the mock puts it")
    package.loaded["apps/reader/readerui"] = { instance = { view = {
        footer_visible = true, footer = { getHeight = function() return 70 end } } } }
    L = Sheet:new(spec(0.413, 0.478)).geom
    eq(L.y + L.h + L.shadow, SH - 70 - u(10), "just above the page number")
    package.loaded["apps/reader/readerui"] = { instance = { view = { footer_visible = false } } }
    L = Sheet:new(spec(0.413, 0.478)).geom
    eq(L.y + L.h + L.shadow, SH - u(16), "no footer: low near the bottom")
    package.loaded["apps/reader/readerui"] = nil
    SW, SH = 1680, 1264
    L = Sheet:new(spec(0.413, 0.478)).geom
    eq(L.w, u(470), "landscape: capped width")
    eq(L.x, math.floor((SW - L.w) / 2), "landscape: centered")
    local turned = Sheet:new(spec(0.413, 0.478))
    SW, SH = 1264, 1680
    turned:onSetDimensions()
    eq(turned.geom.w, SW - 2 * u(16), "a rotation lays the sheet out again")
    eq(turned.ges_events.TapSheet[1].range.w, SW, "and its tap range follows the screen")
    shown = { turned }
    tapAt(turned, SW - 10, 10)
    eq(#shown, 0, "after a rotation, a tap in the new screen's corner closes it")
end

-- ── Keys, dispatched through stock's InputContainer ─────────────────────
local function closesOn(key, s)
    local calls = 0
    local o = s or spec(0.413, 0.478)
    o.tap_close_callback = function() calls = calls + 1 end
    local sheet = Sheet:new(o)
    shown = { sheet }
    press(sheet, key)
    return #shown == 0 and calls == 1, sheet
end
for _, key in ipairs({ "Back", "Menu", "RPgFwd", "LPgFwd", "RPgBack", "LPgBack" }) do
    check(closesOn(key), key .. " closes as Decide later")
end
check(not closesOn("Home"), "Home does not close")
check(not closesOn("Left"), "Left does not close on a device with keys")
few_keys = true
check(closesOn("Left"), "few keys: Left closes, as stock")
check(not closesOn("Menu"), "few keys: Menu does not")
few_keys = false
do
    has_keys = false
    eq(Sheet:new(spec(0.413, 0.478)).key_events.Close, nil, "no keys: no key binding")
    has_keys = true
    local fixed = spec(0.413, 0.478)
    fixed.dismissable = false
    check(not closesOn("Back", fixed), "not dismissable: Back keeps it")
    local sheet = Sheet:new(fixed)
    shown = { sheet }
    tapAt(sheet, 10, 10)
    eq(#shown, 1, "not dismissable: a tap outside keeps it")
    -- Not movable (stock's MovableContainer): a swipe on the sheet is not taken.
    sheet = Sheet:new(spec(0.413, 0.478))
    check(not sheet:handleEvent(Event:new("Gesture", { ges = "swipe", direction = "north",
        pos = point(center(sheet.geom.buttons[1].box)) })), "a swipe on the sheet does nothing")
end

-- ── Stock dialog kept ───────────────────────────────────────────────────
do
    local before = stock_made
    settings_values.kobo_reader_sheets_off = true
    check(Sheet:new(spec(0.413, 0.478))._stock, "kobo_reader_sheets_off: stock dialog")
    settings_values.kobo_reader_sheets_off = nil
    check(Sheet:new(spec(nil, 0.478))._stock, "no Kobo percentage: stock dialog")
    check(Sheet:new(spec(0.413, 0 / 0))._stock, "a NaN percentage: stock dialog")
    check(Sheet:new(spec(-0.004, 0.478))._stock, "a negative percentage: stock dialog")
    check(Sheet:new(spec(0.413, 1.2))._stock, "a percentage above 100: stock dialog")
    check(Sheet:new(spec(0.413, math.huge))._stock, "an infinite percentage: stock dialog")
    check(Sheet:new(spec(0, 1)).geom, "0 and 1 are valid")
    local other = spec(0.413, 0.478, { { { text = "Keep Kobo", callback = noop }, { text = "Something else", callback = noop } },
        { { text = "Decide later", id = "close", callback = noop } } })
    local made = Sheet:new(other)
    check(made._stock and made.ges_events == nil and getmetatable(made) == nil,
        "other buttons: the stock dialog gets the plugin's spec untouched")
    eq(stock_made, before + 7, "seven stock dialogs")
end

print(("%d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
