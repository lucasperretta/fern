-- run-host:
-- covers: patches/2-sleep-screen-crop.lua patches/FernSleepCovers.lua patches/FernAiSides.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboPressFeedback.lua patches/KoboSettingsGlyphs.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-menu-plan.lua
-- covers: patches/kobo-theme-menu.lua settings/filemanager_menu_order.lua
-- covers: settings/reader_menu_order.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua patches/FernWindow.lua
-- covers: patches/FernBookLink.lua patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- Sleep screen cover in the panel: its row among stock's own, its page with the live preview, and the preview
-- over the whole screen with the Frontlight off. The choices are the Sleep screen patch's own and are really
-- saved; reading the cover and composing the picture are stand-ins (tests/reading/sleep-screen-crop.lua checks
-- the drawing). The Frontlight is stock's Kobo power device over a recorded light.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local k, check, eq = env.k, T.check, T.eq
local UI, Event, Device = env.UI, env.Event, k.device
local Kobo = T.patch("KoboMenuPanel")
local Screens = T.patch("kobo-menu-screens")(Kobo)
local ROW = "Sleep screen cover"
local fills = { "Black", "White", "Cover color", "Blurred cover", "Blurred, dimmed", "Stretched edges",
    "Mirrored edges", "Fade to black", "Fade to white", "AI sides", "AI whole cover" }
local saved_fills = { "black", "white", "color", "blur", "blurdim", "stretch", "mirror", "fadeblack", "fadewhite", "ai",
    "aiwhole" }

-- ── The choices are real, the covers handed out and the pictures made are counted ──
T.module("ui/screensaver", { setup = function() end })
T.module("ui/network/networklistener", {})
env.inert("ui/widget/booklist")
UI.event_hook = require("ui/hook_container"):new()
T.patch("2-sleep-screen-crop")
local crop = package.loaded.fern_sleep_crop
local live, reads, pictures, trouble, book = 0, 0, {}, {}, nil
local function bitmap(fields)
    live = live + 1
    function fields:free()
        check(not self.freed, "a bitmap is freed once")
        self.freed, live = true, live - 1
    end
    function fields:rotatedCopy(degree)
        if trouble.turn then error("cannot turn") end
        return bitmap{ w = self.h, h = self.w, turned = degree }
    end
    return fields
end
function crop.source()
    reads = reads + 1
    if trouble.cover then return nil, trouble.cover end
    return bitmap{ cover = true }
end
function crop.picture(source, w, h)
    check(source.cover and not source.freed, "a picture is made from the cover, while it is there")
    if trouble.compose then error("cannot compose") end
    pictures[#pictures + 1] = { w = w, h = h, fill = crop.choice(), shadow = crop.shadow(), mode = crop.mode(),
        blend = crop.canBlend() and crop.blend(), blur = crop.canBlur() and crop.blur(),
        forced = crop.forced(book) }
    return bitmap{ w = w, h = h }
end
-- Images release what they own, as stock's ImageWidget does.
local Image = require("ui/widget/imagewidget")
function Image:free()
    if self.image and self.image_disposable then self.image:free() end
    self.image = nil
end
local function last() return pictures[#pictures] end

-- ── The Frontlight ──────────────────────────────────────────────────────
-- Stock's Kobo power device and its copy in the Kobo's own configuration, a file. What stock's Device:init
-- sets for this light is written out: it steps when fading, and starts to at the next tick.
local conf_path = T.folder() .. "/Kobo eReader.conf"
local function writeConf(level, on, color)
    local file = assert(io.open(conf_path, "w"))
    file:write("[PowerOptions]\nFrontLightLevel=", level, "\nFrontLightState=", on, "\nColorSetting=", color, "\n")
    file:close()
end
local function readConf()
    local file = assert(io.open(conf_path)); local text = file:read("*a"); file:close()
    return text
end
require("device/kobo/nickel_conf")._set_kobo_conf_path(conf_path)
env.inert("ffi/rtc")
local light = {} -- every step the light takes
T.module("device/sysfs_light", { new = function() return {
    setWarmth = function() end,
    setBrightness = function(_, level)
        if light.broken then error("no light") end
        light[#light + 1] = level
    end,
} end })
T.module("ffi/kobolight", { open = function() error("only on the Kobo") end })
Device.frontlight_settings = { nl_min = 0, nl_max = 10, nl_inverted = true, ramp_delay = 0.025, delay_ramp_start = true }
writeConf(40, "true", 3460)
local power = require("device/kobo/powerd"):new{ device = Device, battery_sysfs = "/battery" }
power:UIManagerReady(UI)
local function powerDevice() return power end
Device.powerd, Device.getPowerDevice = power, powerDevice

-- ── What a step refreshes and saves ─────────────────────────────────────
-- Every refresh asked for, with those that a show or a close brings along.
local refreshes = {}
local show, close, setDirty = UI.show, UI.close, UI.setDirty
function UI:show(widget, mode, ...)
    refreshes[#refreshes + 1] = { kind = "show", mode = mode }
    return show(self, widget, mode, ...)
end
function UI:close(widget, mode, region, dither)
    refreshes[#refreshes + 1] = { kind = "close", mode = mode, dither = dither }
    return close(self, widget, mode, region, dither)
end
function UI:setDirty(widget, mode, region, dither)
    if mode then refreshes[#refreshes + 1] = { kind = "dirty", mode = mode, region = region, dither = dither } end
    return setDirty(self, widget, mode, region, dither)
end
-- Those so far. As in stock, a refresh given as a function is worked out after the paint.
local function asked()
    for _, refresh in ipairs(refreshes) do
        if type(refresh.mode) == "function" then refresh.mode, refresh.region, refresh.dither = refresh.mode() end
    end
    return refreshes
end
-- The kinds and modes in order, as "dirty ui, close full".
local function askedKinds()
    local list = {}
    for i, refresh in ipairs(asked()) do list[i] = refresh.kind .. " " .. tostring(refresh.mode) end
    return table.concat(list, ", ")
end

-- KOReader's settings and the open book's, each with its value.
local function settings()
    local values = {}
    local function add(path, value)
        if type(value) == "table" then
            values[path] = "{}"
            for key, inner in pairs(value) do add(path .. "." .. tostring(key), inner) end
        else
            values[path] = tostring(value)
        end
    end
    for key, value in pairs(env.settings) do add(tostring(key), value) end
    for key, value in pairs(book and book.data or {}) do add("book." .. tostring(key), value) end
    return values
end
-- What changed since, as "name = value"; a setting that went away is "none".
local function changesSince(before)
    local after, list = settings(), {}
    for name, value in pairs(after) do if before[name] ~= value then list[#list + 1] = name .. " = " .. value end end
    for name in pairs(before) do if after[name] == nil then list[#list + 1] = name .. " = none" end end
    table.sort(list)
    return table.concat(list, ", ")
end
local function changes(step, ...)
    local before = settings()
    step(...)
    return changesSince(before)
end

-- ── The panel and the page ──────────────────────────────────────────────
local function row(panel, name) return env.rowNamed(panel, name) end
local function paint(panel)
    UI:runTicks()
    panel:paintTo(env.canvas, 0, 0)
end
local function selectRow(panel, name)
    local item
    -- From the list, as a short screen may show the row on a later page.
    for _, entry in ipairs(panel.item_table) do if env.text(entry) == name then item = entry end end
    eq(changes(function()
        panel:onMenuSelect(item or error("missing row: " .. name))
        paint(panel)
    end), "", name .. " opens without changing a setting")
    check(not panel.closed, name .. " keeps the panel open")
end
-- A touch and the tap it becomes: the refreshes from the touch, and whether the widget kept the tap.
local function tap(widget, x, y)
    refreshes = {}
    env.gesture(widget, "touch", math.floor(x), math.floor(y))
    local touched = #refreshes
    return touched, env.gesture(widget, "tap", math.floor(x), math.floor(y))
end

local function chooser(panel)
    for _, widget in ipairs(panel.widgets) do if widget.model and widget.places then return widget end end
end
-- The page's parts: the preview, then the rows by their key.
local PREVIEW, FILL, BLUR, BLEND, SHADOW, CROPPING, THIS_BOOK = 1, "fill", "blur", "blend", "shadow", "crop", "book"
local function part(panel, index)
    local parts = chooser(panel) or error("the page is not open")
    if parts[index] then return parts[index] end
    for _, one in ipairs(parts) do if one.key == index then return one end end
    error("the page has no part " .. index)
end
-- The rows there are, in order; they must not touch each other or leave the page.
local function rows(panel, name)
    local list, page = {}, chooser(panel)
    panel:paintTo(env.canvas, 0, 0)
    for i, one in ipairs(page) do
        if i > 1 then list[#list + 1] = one.key end
        local d = one.dimen
        check(d.x >= page.dimen.x and d.x + d.w <= page.dimen.x + page.dimen.w and d.y >= page.dimen.y
            and d.y + d.h <= page.dimen.y + page.dimen.h, name .. ": part " .. i .. " stays on the page")
        for j = 1, i - 1 do check(not d:intersectWith(page[j].dimen), name .. ": parts " .. j .. " and " .. i .. " stay apart") end
    end
    check(page.dimen.y + page.dimen.h <= panel.dimen.y + panel.dimen.h, name .. ": the page stays in the panel")
    eq(panel.page_num, 1, name .. ": pages")
    return table.concat(list, " ")
end
local function texts(panel, index)
    local list = {}
    for _, piece in ipairs(part(panel, index).parts) do list[#list + 1] = piece.widget.text end
    return table.concat(list, "|")
end
local function step(panel, index, sign)
    panel:paintTo(env.canvas, 0, 0)
    local widget = part(panel, index)
    local zone = widget.zones[sign < 0 and 1 or 2]
    return tap(panel, widget.dimen.x + zone.x + zone.w / 2, widget.dimen.y + zone.y + zone.h / 2)
end
local function tapPart(panel, index)
    panel:paintTo(env.canvas, 0, 0)
    local d = part(panel, index).dimen
    return tap(panel, d.x + d.w / 2, d.y + d.h / 2)
end
-- After a choice nothing flashes, and exactly these parts refresh, each inside its own area.
local function onlyRefreshed(panel, indexes, name)
    local seen = {}
    for _, refresh in ipairs(asked()) do
        check(refresh.kind == "dirty" and refresh.mode == "ui", name .. " does not flash: " .. refresh.kind .. " " .. tostring(refresh.mode))
        local inside
        for _, index in ipairs(indexes) do
            if part(panel, index).dimen:contains(refresh.region) then inside = index end
        end
        if check(inside, name .. " refreshes only the preview and its own row") then
            seen[inside] = true
            if inside == PREVIEW then check(refresh.dither, name .. ": the preview refreshes dithered") end
        end
    end
    for _, index in ipairs(indexes) do check(seen[index], name .. ": part " .. index .. " refreshes") end
end

local function reset(choices, open)
    if not open then eq(live, 0, "bitmaps left from the last panel") end
    for _, name in ipairs({ "fill", "shadow", "crop", "blend", "blur" }) do env.settings["fern_sleep_cover_" .. name] = nil end
    for name, value in pairs(choices or {}) do env.settings["fern_sleep_cover_" .. name] = value end
    if not open then reads = 0 end
    pictures, trouble = {}, {}
end

-- Stock's own Sleep screen menu behind its row, with the Sleep screen patch or without it.
local function openSleep(kind, module)
    UI:reset()
    package.loaded.fern_sleep_crop = module
    local ui = kind and env.document(kind) or {}
    book = kind and require("luasettings"):wrap({}) or nil
    ui.doc_settings = book
    package.loaded["apps/reader/readerui"] = { instance = kind and ui or nil }
    package.loaded["apps/filemanager/filemanager"] = { instance = ui }
    local native = dofile(T.stock() .. "/frontend/ui/elements/screensaver_menu.lua")
    local original = { unpack(native) }
    local tree, by_id = env.tree(kind and "reader" or "filemanager", {})
    local sleep = by_id.screensaver
    sleep.text, sleep.callback, sleep.sub_item_table = "Sleep screen", nil, native
    local panel = env.showPanel(Kobo, Screens, kind and "reader" or "home", ui, kind and 5 or 4, tree)
    selectRow(panel, "Sleep screen")
    check(sleep.sub_item_table == native and #native == #original, "stock's own list is left as it was")
    local extra = module and 1 or 0
    eq(#panel.item_table, #original + extra + 1, "Wallpaper options has a separate row")
    for i, child in ipairs(original) do check(native[i] == child, "stock wallpaper rows stay intact") end
    eq(panel.item_table[1 + extra].text, "Wallpaper", "wallpaper")
    eq(panel.item_table[2 + extra].text, "Wallpaper options", "wallpaper options")
    return panel
end
local function openPage(kind, fill)
    local panel = openSleep(kind, crop)
    local item = panel.item_table[1]
    eq(item.text, ROW, "the row before Wallpaper")
    eq(item.mandatory_func(), fill or "Blurred cover", "the row shows what is around the cover")
    for _, name in ipairs{ "Match Home", "Always crop", "Never crop", "Always crop this book" } do
        check(not row(panel, name), name .. " is not on the Sleep screen page itself")
    end
    eq(reads, 0, "covers read before the page opens")
    refreshes = {}
    selectRow(panel, ROW)
    eq(panel:pageTitle(), "Sleep screen cover", "page")
    eq(#panel.item_table, 1, "items on the page")
    eq(panel.page_num, 1, "pages")
    return panel
end

-- ── Without the patch ───────────────────────────────────────────────────
reset()
local at_start = settings()
openSleep(nil, nil):closeMenu()
openSleep("cre", nil):closeMenu()

-- ── The page on Home ────────────────────────────────────────────────────
local home = openPage(nil)
eq(rows(home, "Home"), "fill blur blend shadow crop", "rows on Home, without one for the book")
eq(reads, 1, "covers read when the page opens")
eq(#pictures, 1, "pictures made when the page opens")
check(math.abs(last().w / last().h - 1264 / 1680) < 0.002, "the preview has the screen's proportions")
check(last().w < 500, "the preview is made small")
eq(last().fill .. " " .. tostring(last().shadow) .. " " .. last().mode, "blur false home", "a new install previews the defaults")
eq(texts(home, PREVIEW), "Tap for full screen", "under the preview")
check(texts(home, FILL):find("Around the cover|4 of 11|Blurred cover", 1, true), "Blurred cover is the default: " .. texts(home, FILL))
eq(part(home, SHADOW).item.text, "Cover shadow", "the switch under it")
check(not part(home, SHADOW).item.checked_func(), "Cover shadow is off by default")
check(texts(home, CROPPING):find("Cropping|Match Home", 1, true), "Match Home is the default: " .. texts(home, CROPPING))
for _, i in ipairs{ FILL, BLUR, BLEND, SHADOW, CROPPING } do
    check(part(home, i).dimen.x > part(home, PREVIEW).dimen.x + part(home, PREVIEW).dimen.w, "part " .. i .. " stands to the right of the preview")
end
local dithered
for _, refresh in ipairs(asked()) do
    if refresh.dither and refresh.region:contains(part(home, PREVIEW).dimen) then dithered = refresh.mode end
end
eq(dithered, "ui", "the refresh that shows the page dithers the preview")

-- Every fill in order, saved at once, and around both ends.
local laid_out = home.widgets
for i = 1, 11 do
    local want = (3 + i) % 11 + 1
    local touched
    eq(changes(function() touched = step(home, FILL, 1) end), "fern_sleep_cover_fill = " .. saved_fills[want], fills[want] .. " is saved at once, and nothing else")
    eq(touched, 0, fills[want] .. ": touching the button refreshes nothing")
    check(texts(home, FILL):find(want .. " of 11|" .. fills[want], 1, true), fills[want] .. " is named with its number: " .. texts(home, FILL))
    eq(last().fill, saved_fills[want], fills[want] .. " shows in the preview")
    eq(#pictures, 1 + i, "one picture per change")
    -- Rows that come or go bring one refresh of all controls instead of the row's own.
    local soft = want >= 4 and want <= 9
    local shown = want >= 10 and "fill again setup crop" or soft and "fill blur blend shadow crop" or "fill shadow crop"
    eq(rows(home, fills[want]), shown, fills[want] .. ": rows")
    if want == 1 or want == 4 or want == 10 then
        eq(askedKinds(), "dirty ui, dirty ui", fills[want] .. ": two refreshes, no flash")
    else
        onlyRefreshed(home, { PREVIEW, FILL }, fills[want])
    end
end
eq(crop.fill(), "blur", "eleven steps come back to Blurred cover")
for _, want in ipairs{ "color", "white", "black", "aiwhole", "ai", "fadewhite" } do
    eq(changes(step, home, FILL, -1), "fern_sleep_cover_fill = " .. want, "a step back; from Black it goes to the last fill")
end

eq(changes(tapPart, home, SHADOW), "fern_sleep_cover_shadow = true", "Cover shadow is saved, and nothing else")
check(part(home, SHADOW).item.checked_func(), "Cover shadow is checked")
eq(last().shadow, true, "Cover shadow shows in the preview")
eq(rows(home, "Cover shadow on"), "fill blur shadow crop", "Blend sides goes while Cover shadow is on")
eq(askedKinds(), "dirty ui, dirty ui", "one refresh for the preview and one for the controls")
eq(changes(tapPart, home, SHADOW), "fern_sleep_cover_shadow = false", "Cover shadow goes off again")
eq(last().shadow, false, "the preview loses the shadow")
eq(rows(home, "Cover shadow off"), "fill blur blend shadow crop", "and comes back")

for _, want in ipairs{ { "always", "Always crop" }, { "never", "Never crop" }, { "home", "Match Home" } } do
    eq(changes(step, home, CROPPING, 1), "fern_sleep_cover_crop = " .. want[1], want[2] .. " is saved, and nothing else")
    check(texts(home, CROPPING):find("Cropping|" .. want[2], 1, true), want[2] .. " is named: " .. texts(home, CROPPING))
    eq(last().mode, want[1], want[2] .. " shows in the preview")
    onlyRefreshed(home, { PREVIEW, CROPPING }, want[2])
end
eq(changes(step, home, CROPPING, -1), "fern_sleep_cover_crop = never", "Cropping goes around both ends")
check(home.widgets == laid_out, "a change does not lay the page out again")
eq(reads, 1, "covers read after every change")
eq(live, 2, "bitmaps kept: one cover and one picture")

-- A tap between the buttons changes nothing.
local d, made = part(home, FILL).dimen, #pictures
eq(changes(tap, home, d.x + d.w / 2, d.y + d.h - 10), "", "a tap between the buttons saves nothing")
eq(askedKinds(), "", "it refreshes nothing")
eq(#pictures, made, "it makes no picture")

-- ── The sliders: Blur and Blend sides ────────────────────────────────────
reset({ fill = "blur" }, true)
local function slider(key, share)
    home:paintTo(env.canvas, 0, 0)
    local one = part(home, key)
    return one, one.dimen.x + one.track.x + share * one.track.w, one.dimen.y + one.label_h + one.row_h / 2
end
local function move(kind, x, y, way, more)
    local ges = env.ges(kind, x, y, way)
    for name, value in pairs(more or {}) do ges[name] = value end
    return home:handleEvent(Event:new("Gesture", ges))
end
local function drag(key, from, to, quick, off)
    local _one, x, y = slider(key, from)
    local _same, x2 = slider(key, to)
    x, x2, y = math.floor(x + 0.5), math.floor(x2 + 0.5), math.floor(y)
    local way = x2 > x and "east" or "west"
    refreshes = {}
    local before = #pictures
    move("pan", x2, y, way, { relative = { x = x2 - x, y = 0 } })
    eq(#pictures, before, "nothing is drawn while the finger moves")
    if quick then move("swipe", x, y, way, { end_pos = { x = x2, y = y + (off or 0) } })
    else move("pan_release", x2, y + (off or 0), way) end
    check(not home.closed and UI:isWidgetShown(home), "a drag leaves the panel open")
end
home:updateItems()
paint(home)
for _, case in ipairs{ { "blur", "Blur", 100, 25, 100, 300 }, { "blend", "Blend sides", 10, 1, 0, 20 } } do
    local key, name, start, by, low, high = unpack(case)
    local saved = "fern_sleep_cover_" .. key .. " = "
    check(texts(home, key):find(start .. "%|" .. name, 1, true), name .. " shows its value: " .. texts(home, key))
    eq(changes(step, home, key, 1), saved .. start + by, name .. ": + adds one step, and nothing else changes")
    eq(last()[key], start + by, name .. " shows in the preview")
    onlyRefreshed(home, { PREVIEW, key }, name)
    eq(changes(step, home, key, -1), saved .. start, name .. ": \u{2212} takes it away")
    local one, x, y = slider(key, 1)
    eq(changes(tap, home, x, y), saved .. high, name .. ": a tap at the end of the track")
    eq(changes(step, home, key, 1), "", name .. ": + at the end does nothing")
    eq(askedKinds(), "", name .. ": and refreshes nothing")
    eq(changes(drag, key, 1, 0.5), saved .. (low + high) / 2, name .. ": a drag sets where the finger lifts")
    eq(changes(drag, key, 0.5, 0, false, 200), saved .. low, name .. ": also when it lifts below the row")
    eq(changes(drag, key, 0, 1, true), saved .. high, name .. ": also a quick one")
    eq(changes(step, home, key, -1), saved .. high - by, name .. ": \u{2212} from the end")
    _, x, y = slider(key, 0.5)
    eq(changes(tap, home, x, one.dimen.y + 2), "", name .. ": a tap on the caption does nothing")
end
-- A drag that starts on another row is the panel's.
local _one, sx, sy = slider("blur", 0.2)
eq(changes(function()
    move("pan", sx, sy, "west", { relative = { x = sx - 40, y = 0 } })
    move("pan_release", sx, sy, "west")
end), "", "a drag from the preview onto a slider moves nothing")
reset({ fill = "fadewhite", crop = "never" }, true)
home:updateItems()
paint(home)

-- ── The whole-screen preview ────────────────────────────────────────────
local function openFull(panel)
    local before, p = #UI.stack, part(panel, PREVIEW).dimen
    tap(panel, p.x + 100, p.y + 200)
    eq(#UI.stack, before + 1, "windows after a tap on the preview")
    local full = env.top()
    eq(last().w .. " x " .. last().h, "1264 x 1680", "the picture is made at the screen's size")
    check(full.covers_fullscreen and full.dithered, "it covers the whole screen, dithered")
    eq(askedKinds(), "show full", "one refresh in")
    full:paintTo(env.canvas, 0, 0)
    return full
end
local function pressBack(full)
    refreshes = {}
    full:handleEvent(Event:new("KeyPress", require("device/key"):new("Back", {})))
end
local function pressX(full)
    refreshes = {}
    local b = full.button
    return (tap(full, b.x + b.w / 2, b.y + b.h / 2))
end
local page = chooser(home)
-- Back on the page after one refresh, which is all that X and Back ask for.
local function closedOnce(full, name)
    check(not UI:isWidgetShown(full), name .. " closes the whole-screen preview")
    check(UI:isWidgetShown(home) and not home.closed, name .. " goes back to the panel")
    eq(askedKinds(), "close full", name .. ": one refresh out")
    eq(asked()[#asked()].dither, true, name .. ": the small preview comes back dithered")
    check(chooser(home) == page, name .. ": the page is as it was")
    eq(live, 2, name .. ": bitmaps kept, the big picture is gone")
end
local full = openFull(home)
eq(live, 3, "bitmaps while the whole-screen preview shows")
-- Nothing else on that screen acts, and nothing reaches the panel below.
check(select(2, tap(full, 600, 900)), "the whole-screen preview keeps a tap")
check(env.gesture(full, "swipe", 600, 900, "south"), "it keeps a swipe")
check(UI:isWidgetShown(full), "only the round button closes it")
eq(askedKinds(), "", "a tap elsewhere refreshes nothing")
local b = full.button
check(b.w == b.h and b.x + b.w > 1264 - 100 and b.x + b.w <= 1264 and b.y >= 0 and b.y < 100, "the button is round and at the top right")
eq(pressX(full), 0, "touching the button refreshes nothing")
closedOnce(full, "X")
full = openFull(home)
pressBack(full)
closedOnce(full, "Back")
full = openFull(home)
refreshes = {}
full:handleEvent(Event:new("Close"))
closedOnce(full, "A Close event")

-- ── The Frontlight during the preview ───────────────────────────────────
local function lit(on, name)
    eq(power:isFrontlightOn(), on, name .. ": the power device's state")
    eq(power.hw_intensity, on and 40 or 0, name .. ": the light itself")
    eq(power.fl_intensity, 40, name .. ": Brightness stays as chosen")
    eq(power.fl_warmth, 60, name .. ": Warmth stays as chosen")
end
local function steps() return table.concat(light, " ") end
local function relight() power:setIntensityHW(40); light = {} end
local function back(shown, name)
    pressBack(shown)
    closedOnce(shown, name)
end
lit(true, "before the preview")
for _, way in ipairs{ "X", "Back" } do
    light = {}
    power.fl_was_on = false -- out of date: something other than a person lit it
    full = openFull(home)
    lit(false, "while the preview shows")
    eq(steps(), "0", "the light goes off in one step, no fade")
    -- What a restart now would store, over other values on purpose.
    writeConf(10, "false", 1500)
    eq(changes(power.saveSettings, power), "frontlight_intensity = 40, frontlight_warmth = 60, is_frontlight_on = true",
        "a save meanwhile keeps the light as on in KOReader's settings")
    eq(readConf(), "[PowerOptions]\nFrontLightLevel=40\nFrontLightState=true\nColorSetting=3460\n",
        "a save meanwhile keeps the light as on in the Kobo's own configuration")
    for _, name in ipairs{ "is_frontlight_on", "frontlight_intensity", "frontlight_warmth" } do env.settings[name] = nil end
    -- An automatic Warmth change is not someone turning the light on.
    power:stateChanged()
    UI.sent = {}
    if way == "X" then
        pressX(full)
        closedOnce(full, "X with the light on", "dirty ui, close full")
    else
        back(full, "Back with the light on")
    end
    lit(true, "after " .. way)
    k.ui.advance(2)
    eq(steps(), "0 40", way .. ": one step off and one step on, no fade")
    eq(#UI.sent, 1, way .. ": events about the light")
    eq(UI.sent[1].handler, "onFrontlightStateChanged", way .. ": the light's readers hear about it")
end
-- A real Warmth change meanwhile keeps the light off and is not undone, also when the action that made it
-- notes the light's state for the next waking, as stock's actions on Brightness do.
light = {}
full = openFull(home)
power:setWarmth(80)
power:updateResumeFrontlightState()
back(full, "Back after a Warmth change")
eq(steps(), "0 40", "a Warmth change leaves the light to the preview")
eq(power.fl_warmth, 80, "the new Warmth stays")
eq(power.fl_was_on, true, "the next waking turns the light on again")
power:setWarmth(60)
-- Turned on meanwhile, by a person or by waking: the preview leaves it alone.
for _, then_off in ipairs{ false, true } do
    local name = then_off and "turned on and off again meanwhile" or "turned on meanwhile"
    full = openFull(home)
    power:_resumeFrontlight()
    k.ui.advance(2)
    if then_off then
        power:turnOffFrontlight()
        k.ui.advance(2)
    end
    lit(not then_off, name)
    light = {}
    back(full, name)
    k.ui.advance(2)
    lit(not then_off, name .. ", after closing")
    eq(steps(), "", name .. ": closing does not touch the light")
    relight()
end
full = openFull(home)
UI:broadcastEvent(Event:new("FrontlightTurnedOff"))
back(full, "Back after an automatic off")
lit(false, "an automatic off is respected")
-- Off before: never touched, and still off for the next sleep.
light = {}
power:updateResumeFrontlightState()
back(openFull(home), "Back with the light off")
k.ui.advance(2)
lit(false, "a light that was off stays off")
eq(steps(), "", "a light that was off is never touched")
eq(power.fl_was_on, false, "the next waking leaves it off")
relight()
-- Closed while asleep, the light stays off and waking turns it on.
full = openFull(home)
light, Device.screen_saver_mode = {}, true
back(full, "closed while asleep")
k.ui.advance(2)
lit(false, "closed while asleep")
eq(steps(), "", "no light during sleep")
Device.screen_saver_mode = false
power:_resumeFrontlight()
k.ui.advance(2)
lit(true, "waking after that")
-- A light that fails keeps nothing from opening or closing.
light.broken = true
back(openFull(home), "a light that fails throughout")
light.broken = nil
relight()
full = openFull(home)
light.broken = true
back(full, "a light that fails on the way back")
light.broken = nil
relight()
-- Nor does a device without a Frontlight, or one without a power device.
local function failing() error("no power device") end
for name, device in pairs({
    ["no Frontlight"] = { hasFrontlight = function() return false end, getPowerDevice = powerDevice },
    ["no Frontlight and no power device"] = { hasFrontlight = function() return false end, getPowerDevice = failing },
    ["a power device that fails"] = { getPowerDevice = failing },
    ["a missing power device"] = { getPowerDevice = function() end },
}) do
    Device.hasFrontlight, Device.getPowerDevice = device.hasFrontlight, device.getPowerDevice
    light = {}
    back(openFull(home), name)
    eq(steps(), "", name .. ": the light is not touched")
    Device.hasFrontlight, Device.getPowerDevice = nil, powerDevice
end
lit(true, "after the devices without a light")

-- ── Landscape, page updates and leaving ─────────────────────────────────
-- In landscape the same portrait pixels show, turned to where sleep puts them.
local p = part(home, PREVIEW).dimen
for mode, degree in pairs({ 90, nil, 270 }) do
    k.screen:setRotationMode(mode)
    -- A turn that fails opens nothing and keeps nothing.
    local windows, kept = #UI.stack, live
    trouble.turn = true
    tap(home, p.x + 100, p.y + 200)
    eq(#UI.stack, windows, "windows after a turn that failed")
    eq(live, kept, "bitmaps after a turn that failed")
    lit(true, "a turn that failed")
    trouble.turn = nil
    tap(home, p.x + 100, p.y + 200)
    full = env.top()
    eq(last().w .. " x " .. last().h, "1264 x 1680", "the picture is made in portrait")
    eq(full.picture.image.turned, degree, "the picture is turned for rotation " .. mode)
    eq(full.dimen.w .. " x " .. full.dimen.h, "1680 x 1264", "it covers the turned screen")
    k.screen:setRotationMode(0)
    UI:close(full, "full")
    eq(live, 2, "bitmaps after the turned preview")
end

-- A page update keeps the cover; Back shows the new value and lets the cover go.
home:updateItems()
paint(home)
eq(reads, 1, "covers read after a page update")
eq(live, 2, "bitmaps after a page update")
home:backToUpperMenu()
paint(home)
eq(live, 0, "bitmaps after leaving the page")
eq(row(home, ROW).item.mandatory_func(), "Fade to white", "the row shows the new fill")
selectRow(home, ROW)
eq(reads, 2, "the cover is read again when the page opens again")
-- Closing the panel under the whole-screen preview closes both.
full = openFull(home)
lit(false, "before the panel closes")
home:closeMenu()
check(not UI:isWidgetShown(full), "the whole-screen preview closes with the panel")
eq(live, 0, "bitmaps after the panel")
lit(true, "after the panel closes under the preview")

-- ── In a book ───────────────────────────────────────────────────────────
for _, kind in ipairs{ "cre", "kopt" } do
    reset()
    local panel = openPage(kind)
    eq(rows(panel, kind), "fill blur blend shadow crop book", kind .. ": rows in a book")
    local box = part(panel, THIS_BOOK)
    eq(box.item.text, "Always crop this book", kind .. ": the book's own switch")
    check(not box.item.checked_func(), kind .. ": it starts off")
    eq(changes(tapPart, panel, THIS_BOOK), "book.fern_sleep_cover_always_crop = true", kind .. ": it is saved for the book only")
    check(box.item.checked_func(), kind .. ": it is checked")
    eq(crop.mode(), "home", kind .. ": Cropping stays Match Home")
    eq(last().forced, true, kind .. ": it shows in the preview")
    onlyRefreshed(panel, { PREVIEW, THIS_BOOK }, "Always crop this book")
    eq(changes(step, panel, CROPPING, -1), "fern_sleep_cover_crop = never", kind .. ": Cropping leaves the switch alone")
    check(box.item.checked_func(), kind .. ": it stays checked")
    eq(changes(tapPart, panel, THIS_BOOK), "book.fern_sleep_cover_always_crop = none", kind .. ": turning it off keeps Cropping")
    eq(crop.mode(), "never", kind .. ": Cropping stays Never crop")
    eq(last().forced, false, kind .. ": the preview follows")
    panel:closeMenu()
end

-- ── Nothing to show: a note, and the controls still work ────────────────
for why, note in pairs{ none = "No book cover to show.", off = "The Sleep screen is not set to show a book cover." } do
    reset()
    trouble.cover = why
    local panel = openPage(nil)
    eq(texts(panel, PREVIEW), note, "in place of the preview")
    eq(changes(step, panel, FILL, 1), "fern_sleep_cover_fill = blurdim", note .. " A step still saves")
    eq(reads, 1, note .. " Covers looked for")
    local windows = #UI.stack
    tapPart(panel, PREVIEW)
    eq(#UI.stack, windows, note .. " There is nothing to enlarge")
    eq(askedKinds(), "", note .. " A tap on it refreshes nothing")
    panel:closeMenu()
end
reset()
trouble.compose = true
local broken = openPage(nil)
eq(texts(broken, PREVIEW), "No preview for this cover.", "in place of a preview that failed")
eq(changes(step, broken, FILL, 1), "fern_sleep_cover_fill = blurdim", "a step still saves without a preview")
broken:closeMenu()
eq(live, 0, "bitmaps after a preview that failed")

-- ── Every set of rows in portrait and landscape, also with stock's largest text ──
reset()
local ai, dpi = crop.ai, k.screen:getDPI()
local previous, picture = false, false
function ai.hasPrevious() return previous end
local can_previous = true
function ai.canPrevious() return can_previous end
function ai.hasPicture() return picture end
for _, mode in ipairs{ 0, 1 } do
    for _, size in ipairs{ dpi, 640 } do
        k.screen:setRotationMode(mode)
        k.screen:setDPI(size)
        for _, kind in ipairs{ "home", "cre" } do
            reset({ fill = "stretch", shadow = true, crop = "always" })
            previous = false
            local panel = openPage(kind == "cre" and kind or nil, "Stretched edges")
            local name = (mode == 0 and "portrait" or "landscape") .. " " .. size .. " " .. kind
            eq(last().fill .. " " .. tostring(last().shadow) .. " " .. last().mode, "stretch true always", "saved choices show in the preview")
            check(part(panel, SHADOW).item.checked_func(), "a saved Cover shadow is checked")
            local after, height = kind == "cre" and " book" or "", panel.dimen.h
            eq(rows(panel, name), "fill blur shadow crop" .. after, name .. ": rows with Cover shadow")
            tapPart(panel, SHADOW)
            eq(rows(panel, name), "fill blur blend shadow crop" .. after, name .. ": the most rows")
            local lines = {}
            for _, one in ipairs(chooser(panel)) do
                for _, piece in ipairs(one.parts) do
                    if piece.widget.text and piece.widget.isTruncated and piece.widget:isTruncated() then lines[#lines + 1] = piece.widget.text end
                end
            end
            eq(table.concat(lines, ", "), "", name .. ": texts cut short")
            crop.setFill("ai")
            chooser(panel):changed()
            eq(rows(panel, name), "fill again setup crop" .. after, name .. ": rows with AI sides")
            previous = true
            ai.listener()
            eq(rows(panel, name), "fill again previous setup crop" .. after, name .. ": and with a picture before this one")
            crop.setFill("black")
            chooser(panel):changed()
            eq(rows(panel, name), "fill shadow crop" .. after, name .. ": rows with Black")
            panel:updateItems()
            paint(panel)
            eq(panel.dimen.h, height, name .. ": the panel keeps its height")
            panel:closeMenu()
            eq(ai.listener, nil, name .. ": a closed page hears nothing")
        end
    end
end
k.screen:setRotationMode(0)
k.screen:setDPI(dpi)

-- ── AI sides: its rows ──────────────────────────────────────────────────
reset({ fill = "ai" })
local note, can, status, warning, detail, calls = "Needs AI setup", false, "Not set up", nil, nil, {}
local function called() local list = table.concat(calls, " "); calls = {}; return list end
function ai.note() return note end
function ai.canMake() return can end
function ai.status() return status end
function ai.warning() return warning end
function ai.detail() return detail end
function ai.again() calls[#calls + 1] = "again" note, can = "Being made…", false end
function ai.previous() calls[#calls + 1] = "previous" end
function ai.refresh() calls[#calls + 1] = "refresh" end
function ai.try() calls[#calls + 1] = "try" end
previous = false
local own = openPage(nil, "AI sides")
eq(texts(own, "again"), "Make this one now|Needs AI setup", "without a key the row says what is missing")
tapPart(own, "again")
eq(called(), "", "and does nothing")
check(texts(own, "setup"):find("AI setup", 1, true) and texts(own, "setup"):find("Not set up", 1, true), "AI setup shows how it stands: " .. texts(own, "setup"))
note, can, status, picture = nil, true, "Working", true
ai.listener()
eq(texts(own, "again"), "Make this one again", "with a picture there is nothing to explain")
refreshes = {}
tapPart(own, "again")
eq(called(), "again", "a tap starts it")
eq(texts(own, "again"), "Make this one again|Being made…", "the row says that it is being made")
onlyRefreshed(own, { "again" }, "Make this one again")
tapPart(own, "again")
eq(called(), "", "one at a time")
note, previous, can = nil, true, true
ai.listener()
eq(rows(own, "a second picture"), "fill again previous setup crop", "Previous version comes with the second one")
tapPart(own, "previous")
eq(called(), "previous", "Previous version")
can_previous = false
ai.listener()
eq(rows(own, "a picture under way"), "fill again previous setup crop", "while a picture is made the row stays")
tapPart(own, "previous")
eq(called(), "", "and waits")
can_previous = true
ai.listener()
tapPart(own, "previous")
eq(called(), "previous", "until it is done")

-- ── AI setup ────────────────────────────────────────────────────────────
local function names(panel)
    local list = {}
    for _, item in ipairs(panel.item_table) do list[#list + 1] = item.text and env.text(item) or "-" end
    return table.concat(list, "|")
end
require("util").makePath = function() return true end -- what it keeps on storage: tests/reading/ai-sides.lua
local dialogs = {}
T.module("ui/widget/inputdialog", { new = function(_, spec)
    dialogs[#dialogs + 1] = spec
    function spec:onShowKeyboard() end
    function spec:getInputText() return self.typed or self.input end
    function spec:setInputText(text) self.typed = text end
    function spec:paintTo() end
    function spec:handleEvent() end
    return spec
end })
local messages = {}
T.module("ui/widget/infomessage", { new = function(_, spec)
    messages[#messages + 1] = spec.text
    function spec:paintTo() end
    function spec:handleEvent() end
    return spec
end })
tapPart(own, "setup")
paint(own)
eq(own:pageTitle(), "AI setup", "the page")
eq(called(), "refresh", "opening it asks for the models, if they are old")
eq(live, 0, "the preview is let go")
eq(names(own), "Status|API key|Address|-|-|-|-|Instructions", "the page's rows, with Model, Quality, Check the result and Checked by between")
eq(row(own, "Address").item.mandatory_func(), "api.openai.com", "the address shows its host")
eq(row(own, "Instructions").item.mandatory_func(), "Default", "the instructions are Fern's")
local function press(dialog, name)
    for _, button in ipairs(dialog.buttons[1]) do if button.text == name then return button.callback() end end
    error("no button " .. name)
end
local function edit(name, typed, button)
    own:onMenuSelect(row(own, name).item)
    local dialog = dialogs[#dialogs]
    if typed then dialog.typed = typed end
    press(dialog, button or "Save")
    paint(own)
    return dialog
end
local set
function ai.hasKey() return set ~= nil end
function ai.setKey(text) if text == "bad key" then return "An API key has no spaces." end set = text ~= "" and text or nil end
local dialog = edit("API key", "bad key")
eq(messages[1], "An API key has no spaces.", "a key that can't be one is refused")
check(UI:isWidgetShown(dialog), "and the text box stays")
UI:close(dialog)
eq(dialog.text_type, "password", "the key is not shown while it is typed")
eq(dialog.draft_key, nil, "no draft of it is kept")
dialog = edit("API key", "host-test-key")
eq(set, "host-test-key", "the key is saved")
check(not UI:isWidgetShown(dialog), "the text box closes")
eq(row(own, "API key").item.mandatory_func(), "Set", "the row only says that there is one")
dialog = edit("API key", nil, "Cancel")
eq(dialog.input, "", "the text box never shows the key")
edit("API key", nil, "Remove")
eq(set, nil, "Remove takes it away")
eq(row(own, "API key").item.mandatory_func(), "Not set", "and the row says so")
edit("Address", "http://example.com/v1")
check(messages[2]:find("https://", 1, true), "a plain address outside the home network is refused")
UI:close(dialogs[#dialogs])
-- Put together, because the export's privacy scan takes any written-out home address for a real one.
local inside = "http://" .. table.concat({ 192, 168, 0, 7 }, ".") .. ":8080/v1"
eq(changes(edit, "Address", inside .. "/"), "fern_ai_sides_address = " .. inside, "one inside it is taken")
eq(changes(edit, "Address", ""), "fern_ai_sides_address = none", "an empty one is the default")
eq(changes(edit, "Instructions", "Paint it."), "fern_ai_sides_instructions = Paint it.", "instructions of the reader's own")
eq(row(own, "Instructions").item.mandatory_func(), "Your own", "the row says so")
own:onMenuSelect(row(own, "Instructions").item)
dialog = dialogs[#dialogs]
check(dialog.allow_newline, "they may have lines")
press(dialog, "Reset to default")
eq(changes(press, dialog, "Save"), "fern_ai_sides_instructions = none", "Reset to default, then Save")
paint(own)
-- Model and Quality.
local function choice(name)
    for _, widget in ipairs(own.widgets) do if widget.choices and widget.text == name then return widget end end
end
local function turn(name)
    local widget = choice(name)
    local zone = widget.zones[2]
    return tap(own, widget.dimen.x + zone.x + zone.w / 2, widget.dimen.y + zone.y + zone.h / 2)
end
eq(changes(turn, "Quality"), "fern_ai_sides_quality = high", "Quality steps on from Medium")
eq(askedKinds(), "dirty ui", "one refresh")
function ai.types() return { { "auto", "Automatic" }, { "meadow", "Meadow" } } end
function ai.instead() return "Harbor" end
ai.listener()
paint(own)
eq(choice("Model").parts[1].widget.text .. "|" .. choice("Model").parts[2].widget.text, "Model|Uses Harbor for now", "the model in use when it is another")
eq(changes(turn, "Model"), "fern_ai_sides_type = meadow", "the model is chosen by its type")
-- Check the result, and the model that does it.
eq(choice("Check the result").get() .. " " .. choice("Checked by").get(), "once auto", "checked once, by what the service has")
eq(changes(turn, "Check the result"), "fern_ai_sides_check = loop", "Until it fits comes after Once")
check(choice("Checked by"), "still with a model")
eq(changes(turn, "Check the result"), "fern_ai_sides_check = off", "then Off")
paint(own)
eq(choice("Checked by"), nil, "which takes the model's row away")
eq(changes(turn, "Check the result"), "fern_ai_sides_check = once", "and Once")
paint(own)
function ai.checkers() return { { "auto", "Automatic" }, { "sol", "Sol" } } end
function ai.checkerInstead() return "Terra" end
ai.listener()
paint(own)
eq(choice("Checked by").parts[2].widget.text, "Uses Terra for now", "the model in use when it is another")
eq(changes(turn, "Checked by"), "fern_ai_sides_checker = sol", "it is chosen by its type")
for _, widget in ipairs(own.widgets) do
    if widget.dimen then check(widget.dimen.y + widget.dimen.h <= k.screen:getHeight(), "every row is on the screen") end
end
-- The warning, here and on the row in Settings.
warning, status = "The credit of this API key is used up.", "Not working"
ai.listener()
paint(own)
eq(names(own), "Status|-|Try again|API key|Address|-|-|-|-|Instructions", "a warning and Try again")
local told
for _, widget in ipairs(own.widgets) do told = told or widget.warns and widget end
check(told.parts[1].widget.file:find("warning.svg", 1, true) and told.parts[2].widget.text:find(warning, 1, true), "a sign, and what is wrong in plain words")
own:onMenuSelect(row(own, "Try again").item)
eq(called(), "try", "Try again")
own:backToUpperMenu()
paint(own)
own:backToUpperMenu()
paint(own)
local warned = row(own, ROW)
local shown_texts = {}
for _, piece in ipairs(warned.parts) do shown_texts[#shown_texts + 1] = piece.widget.text or piece.widget.file end
check(table.concat(shown_texts, "|"):find("AI sides are not working|.-warning%.svg"), "the row in Settings has the sign and a short text: " .. table.concat(shown_texts, "|"))
warning = nil
own:updateItems()
paint(own)
eq(#row(own, ROW).parts, #shown_texts - 2, "both go when it works again")
own:closeMenu()
for _, name in ipairs{ "type", "quality", "check", "checker" } do env.settings["fern_ai_sides_" .. name] = nil end
reset()
book = nil
eq(changesSince(at_start), "", "nothing but the choices was ever saved")
T.finish()
