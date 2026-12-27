--[[--
The Sleep timer and Playlist windows, drawn with Fern's window.

The Sleep timer window only chooses and shows. The timer itself stays in main.lua: its start,
the Undo after a stop, the handoff between Home and a book, and the end that passes while the
Kobo sleeps. So this file changes nothing of the sleep path but what the reader asks for here:
a start, a later end or a stop.

Each function returns false when Fern's patches are missing, and the caller keeps its own picker.
--]]
local Font = require("ui/font")
local Screen = require("device").screen
local Box = require("ui/widget/textboxwidget")
local Text = require("ui/widget/textwidget")
local UI = require("ui/uimanager")
local _ = require("audiobook_gettext")
local T = require("ffi/util").template
local floor, max, min = math.floor, math.max, math.min

local M = {}
-- Minutes. The longest is what the picker has always allowed, 3 h 55 min.
local PRESETS = { 15, 30, 45, 60, 120, 180 }
local STEP, SHORTEST, LONGEST = 5, 5, 235

local function fernWindow()
    local W = package.loaded.fern_window
    if not W then
        local ok, made = pcall(function()
            return dofile(require("datastorage"):getDataDir() .. "/patches/FernWindow.lua")
        end)
        W = ok and made
    end
    return type(W) == "table" and type(W.frame) == "function" and type(W.primary) == "function" and W or nil
end

local function icon(W, name)
    return (debug.getinfo(W.frame, "S").source:match("^@(.*/)") or "./") .. "kobo-menu-icons/ink/" .. name .. ".svg"
end

local function points(px) return max(8, floor(px * 100 / Screen:scaleBySize(100) + 0.5)) end

function M.length(minutes)
    local h, m = floor(minutes / 60), minutes % 60
    if h == 0 then return T(_("%1 min"), m) end
    if m == 0 then return T(_("%1 h"), h) end
    return T(_("%1 h %2 min"), h, m)
end

local function pausesAt(when)
    return T(_("Narration pauses at %1"),
        require("datetime").secondsToHour(when, G_reader_settings:isTrue("twelve_hour_clock")))
end

-- ── Sleep timer ─────────────────────────────────────────────────────────
local function button(win, id, label, x, y, w, h, o)
    local active = o.enabled ~= false
    if o.on then win:rect(x, y, w, h, "warning", 18) end
    win:rect(x, y, w, h, o.on and "accent" or active and "edge" or "rule", 18, o.on and 6 or 3)
    local box = win:box(label, o.size, w - 20, { align = "center", bold = o.on,
        fg = active and "ink" or "disabled", bg = o.on and "warning" or "paper" })
    win:place(box, x + 10, y + (h - box:getSize().h) / 2)
    win:target(id, x, y, w, h, o.run, active)
end

local function centered(win, text, size, x, y, width, o)
    o.align = "center"
    local box = win:box(text, size, width, o)
    win:place(box, x, y)
    return box:getSize().h
end

-- Draw again only when a minute on the window changes.
local function follow(win, spec, wait, alive)
    local function tick()
        UI:unschedule(tick)
        if win.closed then return end
        if not alive() then return win:close("stale") end
        win:refresh()
        UI:scheduleIn(wait(), tick)
    end
    spec.onClose = function()
        UI:unschedule(tick)
        if package.loaded.fern_sleep_timer_window == win then package.loaded.fern_sleep_timer_window = nil end
    end
    win.onResume = function() tick() end
    UI:scheduleIn(wait(), tick)
    return tick
end

local function choose(W, plugin, o, current)
    local last = tonumber(plugin:getSetting("sleep_timer_last_minutes", 15)) or 15
    local minutes = max(SHORTEST, min(LONGEST, floor(last / STEP + 0.5) * STEP))
    local win
    local function set(value)
        return function()
            if value == minutes then return end
            minutes = value
            win:refresh()
        end
    end
    local function body(self, x, y, width, m)
        local each = floor((width - 32) / 3)
        for i, preset in ipairs(PRESETS) do
            local column, line = (i - 1) % 3, floor((i - 1) / 3)
            button(self, "preset:" .. preset, M.length(preset), x + column * (each + 16), y + 30 + line * 106, each, 90,
                { size = 35, on = preset == minutes, run = set(preset) })
        end
        local top, shown = y + 260, M.length(minutes)
        local label = Text:new{ text = shown, face = Font:getFace("NotoSerif-Bold.ttf", points(m.pairText)) }
        local value = max(210, label:getSize().w + 8)
        label:free()
        local left = x + floor((width - value - 2 * (112 + 34)) / 2)
        local number = self:box(shown, m.pairText, value, { serif = true, align = "center" })
        button(self, "minus", "−", left, top, 112, 104,
            { size = m.digit, enabled = minutes > SHORTEST, run = set(max(SHORTEST, minutes - STEP)) })
        self:place(number, left + 146, top + (104 - number:getSize().h) / 2)
        button(self, "plus", "+", left + 180 + value, top, 112, 104,
            { size = m.digit, enabled = minutes < LONGEST, run = set(min(LONGEST, minutes + STEP)) })
        return 398 + centered(self, pausesAt(os.time() + minutes * 60), m.text, x, y + 398, width, { fg = "muted" }) + 8
    end
    local spec = { title = _("Sleep timer"), icon = icon(W, "timer"), buildBody = body, actions = {
        { label = _("Cancel"), cancel = true, id = "cancel" },
        W.primary(_("Start timer"), function()
            if not current() then return end
            -- A timer that began meanwhile keeps its length, and is what the window shows now.
            if plugin:getSleepTimerRemaining() > 0 then return M.show(plugin, o) end
            if o.start then o.start(minutes) else plugin:_startSleepTimer(minutes) end
            if o.after then o.after() end
        end),
    } }
    win = W.frame(spec)
    follow(win, spec, function() return 60 - os.time() % 60 end, current)
    return win
end

local function running(W, plugin, o, current)
    local win, tick
    local function left() return plugin:getSleepTimerRemaining() end
    local function alive() return current() and left() > 0 end
    local function add(minutes)
        return function()
            if alive() then
                local more = min(minutes * 60, LONGEST * 60 - left())
                if more <= 0 then return end
                -- The same timer with a later end: a timer from Home stays one, and the length
                -- that Start timer remembers stays what the reader chose there.
                plugin:_resumeSleepTimer(plugin._sleep_timer_end + more,
                    (plugin._sleep_timer_minutes or 0) + more / 60, plugin._sleep_timer_from_home)
                if o.after then o.after() end
            end
            tick()
        end
    end
    local function body(self, x, y, width, m)
        local seconds = left()
        local remaining = self:box(M.length(max(1, math.ceil(seconds / 60))), m.output, width, { serif = true, align = "center" })
        self:place(remaining, x, y + 77 - remaining:getSize().h / 2)
        local text = centered(self, pausesAt(os.time() + seconds), m.text, x, y + 135, width, { fg = "muted" })
        local top, each = y + 189 + text, floor((width - m.gap) / 2)
        for i, minutes in ipairs({ 5, 15 }) do
            button(self, "add:" .. minutes, "+" .. M.length(minutes), x + (i - 1) * (each + m.gap), top, each, m.height,
                { size = m.button, enabled = seconds < LONGEST * 60, run = add(minutes) })
        end
        return top + m.height - m.top + m.gap - y
    end
    local spec = { title = _("Sleep timer"), icon = icon(W, "timer"), buildBody = body, actions = {
        W.primary(_("Stop timer"), function()
            if alive() then plugin:_stopSleepTimerWithUndo{ after = o.after, above = o.above } end
        end),
    } }
    win = W.frame(spec)
    tick = follow(win, spec, function()
        local rest = left() % 60
        return rest > 0 and rest or 60
    end, alive)
    return win
end

--- Show the Sleep timer window: the lengths, or the timer that runs.
-- @param o table  start(minutes) in place of the plugin's own start; after() once the timer changed;
--   above, the y of a bar at the bottom that the Undo stays clear of
function M.show(plugin, o)
    local W = fernWindow()
    if not (W and plugin and plugin.getSleepTimerRemaining and plugin._startSleepTimer
            and plugin._resumeSleepTimer and plugin._stopSleepTimerWithUndo) then return false end
    -- The window belongs to the book or Home it was opened over. Neither its buttons nor its
    -- minutes may reach a timer once that one closed.
    local ui = plugin.ui
    local document, shown = ui and ui.document, ui and UI:isWidgetShown(ui)
    local function current()
        return plugin.ui == ui and (ui and ui.document) == document and (not shown or UI:isWidgetShown(ui))
    end
    -- One window at a time, whoever asks: a player, the panel or a page button. Each loads this file
    -- for itself.
    local open = package.loaded.fern_sleep_timer_window
    if open then open:close() end
    local build = plugin:getSleepTimerRemaining() > 0 and running or choose
    local win = build(W, plugin, o or {}, current)
    package.loaded.fern_sleep_timer_window = win
    UI:show(win)
    return win
end

-- ── Playlist ────────────────────────────────────────────────────────────
-- At most two lines, which a row of 88 has room for.
local function twoLines(win, text, width, fg, bg)
    local face = Font:getFace("cfont", points(38))
    return Box:new{ text = text, face = face, width = width, line_height = 0.2, height = 2 * floor(1.2 * face.size + 0.5),
        height_adjust = true, height_overflow_show_ellipsis = true, fgcolor = win:color(fg), bgcolor = win:color(bg) }
end
--- Show the tracks, with Shuffle and Loop first. A track closes the list; Shuffle and Loop keep it.
-- MediaSync keeps it in the two fields of its other lists, so a new track moves the mark and
-- the listening lock screen can close it.
function M.playlist(ms)
    local W = fernWindow()
    if not W then return false end
    ms:_closeModalMenu()
    local win, page
    local list = { item_table = {}, fern_current = function() return ms.current_playlist_idx or 1 end }
    function list:updateItems() if win then win:refresh() end end
    local function row(self, id, label, x, y, width, h, o)
        if o.current then self:rect(x - 20, y, width + 40, h, "warning") end
        if o.mark then self:icon(icon(W, o.mark), 50, x + 8, y + (h - 50) / 2, o.enabled == false and "disabled" or "accent") end
        local left = o.mark and 80 or 8
        local text = twoLines(self, label, width - left - (o.current and 76 or 8),
            o.enabled == false and "disabled" or "ink", o.current and "warning" or "paper")
        self:place(text, x + left, y + (h - text:getSize().h) / 2)
        if o.current then self:icon(icon(W, "check"), 44, x + width - 52, y + (h - 44) / 2, "accent") end
        self:target(id, x, y, width, h, o.run, o.enabled)
    end
    local function toggle(fn)
        return function()
            fn(ms)
            page = nil
            list:updateItems()
        end
    end
    local function body(self, x, y, width, _m, room)
        local files = ms.playlist_files or {}
        local at = list.fern_current()
        list.item_table.current = at
        row(self, "shuffle", _("Shuffle"), x, y, width, 88,
            { mark = ms.is_shuffled and "boxcheck" or "box", enabled = #files > 1, run = toggle(ms.shufflePlaylist) })
        row(self, "loop", _("Loop"), x, y + 88, width, 88,
            { mark = ms.loop_enabled and "boxcheck" or "box", run = toggle(ms.toggleLoop) })
        self:rect(x, y + 176, width, 3, "line")
        local top, each = y + 179, #files
        if 179 + #files * 106 > room then each = max(1, floor((room - 179 - 116) / 106)) end
        local pages = max(1, math.ceil(#files / max(1, each)))
        page = max(1, min(pages, page or math.ceil(at / max(1, each))))
        for i = (page - 1) * each + 1, min(#files, page * each) do
            row(self, "track:" .. i, files[i].name, x, top, width, 106, { current = i == at, run = function()
                ms:_closeModalMenu()
                ms:switchToPlaylistFile(i)
            end })
            if i < #files and i < page * each and i ~= at and i + 1 ~= at then self:rect(x, top + 103, width, 3, "rule") end
            top = top + 106
        end
        if pages > 1 then
            top = y + 179 + each * 106 + 10
            centered(self, page .. " / " .. pages, 33, x, top + 26, width, { fg = "muted" })
            for i, id in ipairs({ "prev", "next" }) do
                local to = page + (i == 1 and -1 or 1)
                local active = to >= 1 and to <= pages
                local left = x + floor(width / 2) + (i == 1 and -166 or 70)
                local arrow = self:box(i == 1 and "←" or "→", 46, 96, { align = "center", fg = active and "muted" or "disabled" })
                self:place(arrow, left, top + (96 - arrow:getSize().h) / 2)
                self:target(id, left, top, 96, 96, function()
                    page = to
                    self:refresh()
                end, active)
            end
            top = top + 106
        end
        return top - y
    end
    win = W.frame{ title = _("Playlist"), buildBody = body, onClose = function()
        if ms._chapter_menu == list then ms._chapter_menu, ms._chapter_menu_window = nil, nil end
    end }
    ms._chapter_menu, ms._chapter_menu_window = list, win
    UI:show(win)
    return win
end

return M
