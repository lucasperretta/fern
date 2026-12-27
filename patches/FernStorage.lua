--[[
Storage: a page of the panel on Home. It shows the free space, what fills the
rest, and the books from the largest to the smallest. Remove takes an unchanged
Storyteller download off the Kobo, after a question.

Opening the page only reads. Measuring runs in short steps, so taps and
repaints come between two of them, and stops when the page is left. It runs
again when the controller reports a change of a download (transferChanged).

KoboMenuPanel.lua opens the page through package.loaded.fern_panel_pages.
Remove goes through the Storyteller Home controller (StorytellerHome.lua):
  downloadedBook(path, read)  the book this file is the unchanged download of;
                              read: a table that keeps what it reads of earlier
                              sign-ins, for one measuring
  removalBlocked(path, uuid)  "open", "playing", "downloading" or nil
  takeDownload(path)          checks again and removes: true, or nil and why not
Without them no book can be removed here.
It calls Storage.transferChanged() when a download has started or ended.
Storage.ask is the one question for a removal; the Home book sheet uses it too.
]]
local BB = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local Device = require("device")
local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local FFIUtil = require("ffi/util")
local Font = require("ui/font")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local time = require("ui/time")
local _ = require("gettext")
local T = FFIUtil.template
local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min

local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Theme = package.loaded.kobo_theme or dofile(dir .. "KoboThemeLoad.lua")
local W = package.loaded.fern_window or dofile(dir .. "FernWindow.lua")

local Storage = {}
Storage.STEP, Storage.PAUSE = 0.01, 0.01 -- seconds of measuring, and between two steps
-- Audiobook Read-Along clears prepared narration when it starts with less
-- free space than this (epubmediaoverlay.lua, cleanupCaches).
local ALMOST_FULL = 1024 * 1024 * 1024

local REFUSED = {
    open = _("This book is open. Close it, then remove the download."),
    playing = _("This book is playing. Stop the narration, then remove the download."),
    downloading = _("This book is downloading. Remove the download when it has finished."),
}
local BUSY = { open = _("Open"), playing = _("Playing"), downloading = _("Downloading") }

-- ── Sizes and files ─────────────────────────────────────────────────────
-- As KOReader writes sizes (1 GB is 1000 MB), with the unit kept on the line.
local function sizeText(bytes)
    local mb = floor(bytes / 1e6 + 0.5)
    if mb >= 1000 then return ("%.1f\u{00A0}GB"):format(bytes / 1e9) end
    if mb >= 1 then return ("%d\u{00A0}MB"):format(mb) end
    return ("%d\u{00A0}kB"):format(floor(max(0, bytes) / 1e3 + 0.5))
end
Storage.sizeText = sizeText

local function mode(path) return lfs.attributes(path, "mode") end

local function homeFolder()
    local folder = require("apps/filemanager/filemanagerutil").getHomeFolder()
    return folder and folder:gsub("(.)/+$", "%1")
end

-- The whole storage and its free part, or nil when they can't be read. df
-- itself reports no failure: it repeats its last answer.
local function space()
    local ok, total, free = pcall(function()
        local folder = homeFolder()
        if not folder or mode(folder) ~= "directory" then return end
        return FFIUtil.df(folder)
    end)
    if ok and total and free and total > 0 and free >= 0 and free <= total then return total, free end
end

-- The value of the Storage row: the free space, or nothing.
function Storage.status()
    local _total, free = space()
    return free and T(_("%1 available"), sizeText(free))
end

-- Bytes of the files in a folder and below it. pause() comes after each one.
local function folderSize(path, pause)
    local bytes = 0
    local readable, names, handle = pcall(lfs.dir, path)
    if not readable then return 0 end
    for name in names, handle do
        if name ~= "." and name ~= ".." then
            local file = path .. "/" .. name
            local found = lfs.symlinkattributes(file) or {}
            if found.mode == "directory" then bytes = bytes + folderSize(file, pause)
            elseif found.mode == "file" then bytes = bytes + (found.size or 0) end
            if pause then pause() end
        end
    end
    return bytes
end

-- ── Prepared narration ──────────────────────────────────────────────────
local function narrationPlugin()
    local ok, audio = pcall(function() return require("pluginloader"):getPluginInstance("audiobook") end)
    return ok and type(audio) == "table" and audio or nil
end

-- The folder with every book's copies, and a function for one book's.
local function copyFolders(audio)
    if not (audio and type(audio.path) == "string" and audio._overlayCacheModule) then return end
    local ok, module = pcall(audio._overlayCacheModule, audio)
    if not ok or not (module and module._simpleHash) then return end
    local root = audio.path:gsub("/+$", "") .. "/cache/overlays"
    return root, function(path) return root .. "/" .. module:_simpleHash(path) end
end

local function copySize(path)
    local audio = narrationPlugin()
    local _root, folder = copyFolders(audio)
    if not folder or not audio._removeOverlayCacheFor or mode(folder(path)) ~= "directory" then return 0 end
    return folderSize(folder(path))
end

-- Removes a removed book's copies and returns the bytes that really went.
local function removeCopy(path)
    local bytes = copySize(path)
    if bytes == 0 then return 0 end
    local audio = narrationPlugin()
    local job = audio._overlay_job
    if job and job.doc_path == path then return 0 end -- being written now
    local _root, folder = copyFolders(audio)
    pcall(audio._removeOverlayCacheFor, audio, path)
    return mode(folder(path)) == "directory" and max(0, bytes - folderSize(folder(path))) or bytes
end

-- ── The Storyteller Home controller ─────────────────────────────────────
local function controllerOf(ui)
    local chooser = ui and ui.file_chooser
    if not chooser then return end
    if chooser._storyteller_home then return chooser._storyteller_home end
    -- In another folder Home's own controller is gone.
    local stand_in = package.loaded.fern_storyteller_storage
    local ok, home = pcall(stand_in or error, chooser, narrationPlugin)
    return ok and home or nil
end

local function canRemove(home)
    return home and home.downloadedBook and home.removalBlocked and home.takeDownload and true or false
end

local function downloadOf(home, path, read, index)
    if not canRemove(home) then return end
    local ok, book, link, checked = pcall(home.downloadedBook, home, path, read, index)
    if ok then return book, link, checked end
end

-- ── Remove ──────────────────────────────────────────────────────────────
local function notice(text, closed)
    return W.notice{ text = text, cancel = { label = _("Close") }, onClose = closed }
end

-- The question, the last checks and the removal. done(freed) comes after a
-- removal with the bytes freed; done(nil) after a refusal or a failure, once
-- its notice is closed. Cancel calls nothing. Returns the window.
function Storage.ask(home, path, title, done)
    done = done or function() end
    local shown
    local function say(why)
        shown = notice(REFUSED[why] or _("Couldn’t remove the download."), function() done(nil) end)
        return shown
    end
    local book = downloadOf(home, path)
    if not book then return say("changed") end
    local why = home:removalBlocked(path, book.uuid)
    if why then return say(why) end

    local size, copy = lfs.attributes(path, "size") or 0, copySize(path)
    local frees = copy > 0
        and T(_("This frees about %1: the book (%2) and its temporary copies (%3)."),
            sizeText(size + copy), sizeText(size), sizeText(copy))
        or T(_("This frees about %1."), sizeText(size))
    local rest = T(_("%1 Your reading progress, notes, highlights and collections stay. The book stays in Storyteller. Download it again over Wi-Fi (%2)."),
        frees, sizeText(size))
    local function remove()
        local ok, taken, reason = pcall(home.takeDownload, home, path)
        if not ok then
            logger.warn("Storage: could not finish removing a download:", taken)
            taken = mode(path) ~= "file"
        end
        if not taken then
            say(reason)
        else
            local freed = size + removeCopy(path)
            done(freed)
        end
        if home.rebuild then home:rebuild(false) end
    end
    local function question(heading, text)
        return { title = heading, body = text, actions = {
            { label = _("Cancel"), cancel = true, id = "cancel" }, W.primary(_("Remove"), remove) } }
    end
    shown = W.frame(question(T(_("Remove the download of “%1”?"), title), rest))
    if shown.textViews then
        -- So long a title would scroll in the heading: it goes in the text whole.
        shown:free()
        shown = W.frame(question(_("Remove the download?"), "“" .. title .. "”\n\n" .. rest))
    end
    UIManager:show(shown)
    return shown
end

-- ── Measuring ───────────────────────────────────────────────────────────
local other_files = { log = true, py = true, sh = true } -- KOReader opens these; none is a book
local function isBook(name)
    return DocumentRegistry:hasProvider(name) and not DocumentRegistry:isImageFile(name)
        and not other_files[(name:match("%.([^.]+)$") or ""):lower()]
end

local function linkOf(path)
    if not DocSettings:hasSidecarFile(path) then return end
    local ok, uuid = pcall(function() return DocSettings:open(path):readSetting("storyteller_book_uuid") end)
    return ok and uuid or nil
end

local Model = {}
Model.__index = Model

function Model:readSpace()
    self.total, self.free = space()
    self.failed = not self.total
    -- A running download has grown by a part of what is no longer free.
    for _i, book in ipairs(self.books) do
        local size = book.partial and lfs.attributes(book.path, "size")
        if size and size ~= book.size then book.size, book.measured_w = size, nil end
    end
    return not self.failed
end

local function busyWith(home, path, uuid)
    if not canRemove(home) then return end
    local ok, why = pcall(home.removalBlocked, home, path, uuid)
    return ok and why or nil
end

-- Reads a listed book again: it may have changed, or be gone. By its path, as
-- the list may have been measured again since it was drawn.
function Model:recheck(path)
    local size = mode(path) == "file" and lfs.attributes(path, "size")
    if not size then return self:drop(path) end
    for _i, book in ipairs(self.books) do
        if book.path == path then
            book.size, book.copy = size, copySize(path)
            book.removable = downloadOf(self.home, path) ~= nil
        end
    end
end

function Model:drop(path)
    for i, book in ipairs(self.books) do
        if book.path == path then table.remove(self.books, i) break end
    end
end

function Model:sums()
    local sum = { storyteller = 0, other = 0, temporary = self.temporary, can_free = 0, listed = false }
    for _i, book in ipairs(self.books) do
        local kind = book.storyteller and "storyteller" or "other"
        sum[kind] = sum[kind] + book.size
        sum.listed = sum.listed or book.storyteller
        if book.removable and not busyWith(self.home, book.path, book.uuid) then
            sum.can_free = sum.can_free + book.size + book.copy
        end
    end
    sum.used = self.total - self.free
    sum.rest = max(0, sum.used - sum.storyteller - sum.other - sum.temporary)
    return sum
end

function Model:stop()
    if self.task then UIManager:unschedule(self.task) end
    self.task = nil
end

-- KOReader removes every sidecar file it can't read when it opens a book's
-- settings (docsettings.lua), and measuring opens those of every book. So
-- nothing can be removed while a step runs; no other code runs during it.
local function resumeReadOnly(work)
    local remove = os.remove
    os.remove = function() return nil, "Storage only reads" end -- luacheck: ignore
    local ok, problem = coroutine.resume(work) -- raises no error
    os.remove = remove -- luacheck: ignore
    return ok, problem
end

-- Walks the Home folder and the folders with temporary copies, a step at a
-- time, then calls ready() once. It writes and removes nothing.
-- quiet: the list shown stays until the new one is there.
function Model:measure(ready, quiet)
    self:stop()
    self.measuring = self.measuring or not quiet
    local step_end
    local function pause() if time.now() >= step_end then coroutine.yield() end end
    local found, seen, copies, read = {}, {}, {}, {}
    local home, state = self.home, self.home and self.home.state
    local catalog, recorded = {}, {}
    -- Save battery on large libraries. Only this measurement uses the
    -- index. Keep duplicates in catalog order for the download checks.
    local index = { books = state and state.books, paths = {}, links = {} }
    local function append(map, key, book)
        local list = map[key] or {}
        list[#list + 1] = book
        map[key] = list
    end
    for _i, book in ipairs(index.books or {}) do
        local uuid = book.uuid
        catalog[uuid] = book
        append(index.links, uuid, book)
        local record = state.downloads and state.downloads[uuid]
        if type(record) == "table" and record.path then append(index.paths, record.path, book) end
    end
    for uuid, record in pairs(state and state.downloads or {}) do
        if type(record) == "table" and record.path then recorded[record.path] = uuid end
    end
    for uuid, path in pairs(home and home.local_books or {}) do recorded[path] = uuid end
    local chooser, bookinfo = self.ui.file_chooser, self.ui.bookinfo

    local function add(path, name, size)
        local download, link, checked = downloadOf(home, path, read, index)
        local uuid = download and download.uuid or recorded[path]
        if not uuid then
            if checked then uuid = link or nil else uuid = linkOf(path) end
        end
        local book = download or catalog[uuid]
        local title = book and book.title
        if not title and bookinfo then
            local ok, props = pcall(bookinfo.getDocProps, bookinfo, path, nil, true)
            title = ok and props and props.display_title
        end
        found[#found + 1] = { path = path, title = title or name:gsub("%.[^.]+$", ""), size = size, copy = 0,
            uuid = uuid, storyteller = uuid ~= nil, narration = book and book.format == "readaloud",
            removable = download ~= nil }
        seen[path] = true
        if uuid then seen[uuid] = true end
    end

    local work = coroutine.create(function()
        local folders, visited = { homeFolder() }, {}
        visited[FFIUtil.realpath(folders[1]) or folders[1]] = true
        local at = 1
        while folders[at] do
            local folder = folders[at]
            local readable, names, handle = pcall(lfs.dir, folder)
            if not readable and at == 1 then error("the Home folder is not readable", 0) end
            for name in readable and names or function() end, handle do
                if name:sub(1, 1) ~= "." then
                    local path = folder .. "/" .. name
                    local attributes = lfs.attributes(path) or {}
                    if attributes.mode == "directory" and (not chooser.show_dir or chooser:show_dir(name)) then
                        local real = FFIUtil.realpath(path) or path -- a link can lead back
                        if not visited[real] then visited[real], folders[#folders + 1] = true, path end
                    elseif attributes.mode == "file" and isBook(name) then
                        add(path, name, attributes.size or 0)
                    end
                end
                pause()
            end
            at = at + 1
        end
        -- Downloads kept outside the Home folder, and what the running one has so far.
        for path in pairs(recorded) do
            local size = not seen[path] and mode(path) == "file" and lfs.attributes(path, "size")
            if size then add(path, path:match("[^/]+$"), size) end
            pause()
        end
        for key, job in pairs(state or {}) do
            local uuid = type(key) == "string" and key:match("^download:(.+)$")
            if uuid and not seen[uuid] and type(job) == "table" and job.book and job.partial and not job.waiting then
                found[#found + 1] = { path = job.partial, title = job.book.title, uuid = uuid, storyteller = true, copy = 0,
                    size = lfs.attributes(job.partial, "size") or 0, expected = job.expected_size, partial = true }
            end
        end
        local audio = narrationPlugin()
        local root, folder = copyFolders(audio)
        local temporary = folderSize(DataStorage:getDataDir() .. "/cache", pause)
        if root and mode(root) == "directory" then
            for name in lfs.dir(root) do
                if name ~= "." and name ~= ".." and mode(root .. "/" .. name) == "directory" then
                    copies[root .. "/" .. name] = folderSize(root .. "/" .. name, pause)
                    temporary = temporary + copies[root .. "/" .. name]
                end
            end
            for _i, book in ipairs(audio._removeOverlayCacheFor and found or {}) do
                book.copy = copies[folder(book.path)] or 0
            end
        end
        self.temporary = temporary
    end)
    local function step()
        if not self.alive() then return self:stop() end
        step_end = time.now() + time.s(Storage.STEP)
        local ok, problem = resumeReadOnly(work)
        if ok and coroutine.status(work) ~= "dead" then
            UIManager:scheduleIn(Storage.PAUSE, step)
            return
        end
        self.task, self.measuring = nil, false
        if ok then
            self.books = found
            self:readSpace()
        else
            -- The place in the code only: the rest can name a book.
            logger.warn("Storage: could not measure:", tostring(problem):match("[^/]+%.lua:%d+") or "Home folder")
            self.failed = true
        end
        ready()
    end
    self.task = step
    UIManager:scheduleIn(Storage.PAUSE, step)
end

-- ── Drawing ─────────────────────────────────────────────────────────────
-- The drawing uses the Kobo's own pixels, 1264 on the short side. Text and
-- what holds it also grow with KOReader's larger text (KoboMenuPanel.lua).
local function px(n) return floor(n * min(Screen:getWidth(), Screen:getHeight()) / 1264 + 0.5) end
local function boost()
    local base = math.ceil(1000 * min(Screen:getWidth(), Screen:getHeight()) / 600)
    return max(0.85, min(1.6, Screen:scaleBySize(1000) / base))
end
local MEDIUM = Font.FORCE_SYNTHETIZED_BOLD or true

local function face(size, bold)
    return Font:getFace(bold and "tfont" or "cfont",
        max(8, floor(size * 100 / Screen:scaleBySize(100) + 0.5)))
end

local function textWidth(text, size, bold, medium)
    local label = TextWidget:new{ text = text, face = face(size, bold), bold = medium and MEDIUM or nil }
    local width = label:getSize().w
    label:free()
    return width
end

local function paintRect(bb, rgb, x, y, w, h, color)
    if w <= 0 or h <= 0 then return end
    if rgb then bb:paintRectRGB32(x, y, w, h, color) else bb:paintRect(x, y, w, h, color) end
end
local function paintRound(bb, rgb, x, y, w, h, color, radius)
    if rgb then bb:paintRoundedRectRGB32(x, y, w, h, color, radius) else bb:paintRoundedRect(x, y, w, h, color, radius) end
end
local function paintBorder(bb, rgb, x, y, w, h, line, color, radius)
    if rgb then bb:paintBorderRGB32(x, y, w, h, line, color, radius) else bb:paintBorder(x, y, w, h, line, color, radius) end
end

-- Slanted stripes, so a gray screen tells temporary copies from the rest.
local function paintStripes(bb, rgb, x, y, w, h, color)
    local period, thick = px(15), px(7)
    for row = 0, h - 1 do
        local start = -((row + h) % period)
        while start < w do
            local from, to = max(0, start), min(w, start + thick)
            paintRect(bb, rgb, x + from, y + row, to - from, 1, color)
            start = start + period
        end
    end
end

-- One bar of parts, or a legend's square: { bytes, color, striped } in order.
local Bar = {}
Bar.__index = Bar
function Bar:free() end -- luacheck: ignore
function Bar:handleEvent() end -- luacheck: ignore
function Bar:paintTo(bb, x, y)
    local gap, line = px(5), px(3)
    paintRound(bb, self.rgb, x, y, self.w, self.h, self.paper, self.radius)
    local left = 0
    for i, part in ipairs(self.parts) do
        local w = part.w - (i < #self.parts and gap or 0)
        if part.color then
            if i == 1 then
                paintRound(bb, self.rgb, x, y, w, self.h, part.color, min(self.radius, floor(w / 2)))
                if #self.parts > 1 then
                    paintRect(bb, self.rgb, x + self.radius, y, w - self.radius, self.h, part.color)
                end
            else
                paintRect(bb, self.rgb, x + left, y, w, self.h, part.color)
            end
            if part.striped then
                local inset = #self.parts == 1 and line or 0
                paintStripes(bb, self.rgb, x + left + inset, y + line, w - 2 * inset, self.h - 2 * line, self.paper)
            end
        end
        left = left + part.w
    end
    paintBorder(bb, self.rgb, x, y, self.w, self.h, line, self.line, self.radius)
end

local function mix(a, b, fraction)
    local color = {}
    for i = 1, 3 do color[i] = floor(a[i] + (b[i] - a[i]) * fraction + 0.5) end
    return color
end

-- The bar follows the palette: a deep accent for Storyteller books, a light one
-- for other books, its opposite hue for temporary copies, the row rule for the rest.
local function barColors(theme)
    local accent, high, low = theme.accent, max(unpack(theme.accent)), min(unpack(theme.accent))
    local deep, light, opposite = {}, {}, {}
    for i = 1, 3 do
        deep[i] = floor(accent[i] * 0.78 + 0.5)
        light[i] = min(255, floor(accent[i] * 1.5 + 0.5))
        opposite[i] = high + low - accent[i]
    end
    return { storyteller = deep, other = light, temporary = mix(opposite, theme.head_line, 0.5),
        rest = mix(theme.row_line, theme.paper, 0.2) }
end

local LEGEND = {
    { "storyteller", _("Storyteller books") }, { "other", _("Other books") },
    { "temporary", _("Temporary copies") }, { "rest", _("Everything else") },
}

-- Lays the page out in the panel's content width, at most limit high.
-- self: the inline row of FernWindow.lua; act: what its controls do.
local function build(self, model, width, limit, act)
    local wide = Screen:getWidth() > Screen:getHeight()
    local grown = boost()
    local function tx(n) return floor(px(n) * grown + 0.5) end
    local theme = Theme.resolved()
    local colors = self.colors
    colors.card, colors.outline = theme.card, theme.step_line
    for name, color in pairs(barColors(theme)) do colors["bar_" .. name] = color end

    -- Text at a baseline, as the drawing gives it. pitch: between two lines.
    local function box(text, size, w, o)
        o = o or {}
        local font = face(tx(size), o.bold)
        return TextBoxWidget:new{ text = text, width = max(1, floor(w)), alignment = o.align or "left", face = font,
            bold = o.medium and MEDIUM or nil, line_height = tx(o.pitch or size * 1.2) / font.size - 1,
            height = o.lines and tx(o.pitch or size * 1.2) * o.lines, height_adjust = true,
            height_overflow_show_ellipsis = o.lines and true or nil,
            fgcolor = self:color(o.fg or "ink"), bgcolor = self:color(o.bg or "paper") }
    end
    local function lines(widget) return max(1, min(widget:getVisLineCount(), widget:getAllLineCount())) end
    local function put(widget, x, baseline) self:place(widget, x, baseline - widget:getBaseline()) end
    local function button(id, label, x, y, w, run)
        self:rect(x, y, w, tx(66), "outline", px(15), px(3))
        put(box(label, 31, w - px(8), { bold = true, fg = "accent", align = "center", lines = 1 }), x + px(4), y + tx(44))
        self:target(id, x - px(14), y - tx(20), w + px(34), tx(106), run)
    end
    local function plain(run)
        return function()
            model.removed = nil
            run()
        end
    end

    if model.failed then -- no number is better than a wrong one
        local message = box(_("Couldn’t read the storage."), 36, width, { lines = 2, pitch = 50 })
        put(message, 0, tx(68))
        local label, y = _("Retry"), tx(44 + 50 * lines(message))
        button("retry", label, 0, y, textWidth(label, tx(31), true) + px(48), plain(act.retry))
        return width, y + tx(66) + px(20)
    end

    local column = wide and px(600) or width
    local sums = not model.measuring and model:sums()
    local used = model.total - model.free

    -- The free space, and what is used of the whole.
    local number, available = sizeText(model.free), _("available")
    local taken = T(_("%1 of %2 used"), sizeText(used), sizeText(model.total))
    local number_w = textWidth(number, tx(58), true) + px(2)
    local taken_w = textWidth(taken, tx(31)) + px(4)
    local one = not wide and number_w + textWidth(available, tx(36)) + taken_w + px(60) <= width
    put(box(number, 58, min(number_w, column), { bold = true, lines = 1 }), 0, tx(76))
    if number_w + px(80) < column then
        put(box(available, 36, column - number_w - px(16) - (one and taken_w or 0), { lines = 1 }), number_w + px(14), tx(76))
    end
    if one then put(box(taken, 31, taken_w, { fg = "muted", align = "right", lines = 1 }), width - taken_w, tx(76))
    else put(box(taken, 31, column, { fg = "muted", lines = 1 }), 0, tx(126)) end
    local y = tx(one and 108 or 156)

    -- The bar and its legend.
    local parts = {}
    local function part(name, bytes)
        if bytes > 0 then
            parts[#parts + 1] = { name = name, bytes = bytes, striped = name == "temporary",
                color = name ~= "free" and self:color("bar_" .. name) or nil }
        end
    end
    if sums then
        for _i, key in ipairs(LEGEND) do part(key[1], sums[key[1]]) end
    else
        part("rest", used)
    end
    part("free", model.free)
    local largest, over = parts[1], -column
    for _i, p in ipairs(parts) do
        p.w = max(px(16), floor(p.bytes / model.total * column + 0.5))
        over = over + p.w
        if p.w > largest.w then largest = p end
    end
    largest.w = largest.w - over
    local function bar(list, x, top, w, h, radius)
        self:place(setmetatable({ parts = list, w = w, h = h, radius = radius, rgb = self.rgb,
            paper = self:color("paper"), line = self:color("outline") }, Bar), x, top)
    end
    bar(parts, 0, y, column, px(50), px(12))
    y = y + px(50 + 26)
    if sums then
        local columns, gap = wide and 1 or 2, px(60)
        local cell = floor((column - gap * (columns - 1)) / columns)
        local labels = {}
        for _i, key in ipairs(LEGEND) do labels[key[1]] = key[2] end
        local listed = {}
        for _i, p in ipairs(parts) do if p.name ~= "free" then listed[#listed + 1] = p end end
        for i = 1, #listed, columns do
            local row_h = tx(56)
            for k = i, min(i + columns - 1, #listed) do
                local p, x = listed[k], (k - i) * (cell + gap)
                local value = sizeText(p.bytes)
                local value_w = textWidth(value, tx(31), true) + px(4)
                local label = box(labels[p.name], 31, cell - px(50) - value_w - px(18), { pitch = 38, lines = 3 })
                bar({ { w = px(32), color = p.color, striped = p.striped } }, x, y + tx(28) - px(16), px(32), px(32), px(7))
                put(label, x + px(50), y + tx(39))
                put(box(value, 31, value_w, { bold = true, align = "right", lines = 1 }), x + cell - value_w, y + tx(39))
                row_h = max(row_h, tx(18 + 38 * lines(label)))
            end
            y = y + row_h
        end
    end
    y = y + px(16)

    local function note(text, strong)
        local label = box(text, 30, column, { pitch = 41, lines = 4, bold = strong, fg = strong and "ink" or "muted" })
        put(label, 0, y + tx(32))
        y = y + tx(41 * lines(label)) + px(4)
    end
    if sums then
        if model.free < ALMOST_FULL and model.clears then
            note(_("Almost full. When it starts, Fern clears prepared narration, except the open book’s."), true)
        end
        note(sums.can_free > 0 and T(_("About %1 can be freed by removing Storyteller downloads."), sizeText(sums.can_free))
            or sums.listed and _("No downloads can be removed right now.") or _("No Storyteller downloads to remove."))
    end

    -- The books: below, or beside in landscape.
    local left = wide and column + px(64) or 0
    local list_w, right = width - left, width
    local side_h = y
    y = wide and px(14) or y + px(20)
    local list_top = y
    if model.removed and not model.measuring then
        local text_w = list_w - px(96)
        local freed = box(T(_("Removed. About %1 freed."), sizeText(model.removed.freed)), 31, text_w,
            { bold = true, pitch = 40, lines = 2, bg = "card" })
        local h = tx(34 + 40 * (lines(freed) + 1))
        self:rect(left, y, list_w, h, "card", px(14))
        self:icon(dir .. "kobo-menu-icons/ink/check.svg", px(36), left + px(22), y + (h - px(36)) / 2, "accent")
        put(freed, left + px(76), y + tx(48))
        put(box(model.removed.title, 31, text_w, { fg = "muted", lines = 1, bg = "card" }), left + px(76),
            y + tx(48 + 40 * lines(freed)))
        y = y + h + px(10)
    end
    put(box(_("Books, largest first"), 30, list_w, { bold = true, fg = "accent", lines = 1 }), left, y + tx(42))
    y = y + tx(62)
    self:rect(left, y, list_w, px(2), "rule")
    y = y + px(2)

    local height
    if model.measuring then
        put(box(_("Measuring…"), 36, list_w, { fg = "muted", lines = 1 }), left, y + tx(66))
        height = limit
    else
        local remove = _("Remove")
        local button_w = textWidth(remove, tx(31), true) + px(48)
        local size_right, size_w = right, 0
        table.sort(model.books, function(a, b)
            if a.size ~= b.size then return a.size > b.size end
            if a.title ~= b.title then return a.title < b.title end
            return a.path < b.path
        end)
        for _i, book in ipairs(model.books) do
            if sums.listed then size_right = right - button_w - px(28) end
            local value = sizeText(book.size)
            local w = model.widths[value .. grown] or textWidth(value, tx(33), true) + px(4)
            model.widths[value .. grown] = w
            size_w = max(size_w, w)
        end
        local text_w = size_right - size_w - left - px(24)
        -- Heights first, so only the books on screen are laid out.
        local function measured(book)
            if book.measured_w == text_w then return end
            book.measured_w = text_w
            book.title_lines = textWidth(book.title, tx(36), false, true) <= text_w and 1 or 2
            book.source = book.partial and book.expected
                    and T(_("Storyteller, %1 of %2"), sizeText(book.size), sizeText(book.expected))
                or not book.storyteller and _("Not from Storyteller")
                or book.narration and _("Storyteller, with narration") or _("Storyteller")
            if textWidth(book.source, tx(29)) <= text_w then
                book.source_lines = 1
            else
                local label = box(book.source, 29, text_w, { pitch = 36, lines = 3 })
                book.source_lines = lines(label)
                label:free()
            end
            book.height = tx(107 + 43 * (book.title_lines - 1) + 36 * (book.source_lines - 1))
        end
        local function paged(room)
            local pages, h = { {} }, 0
            for _i, book in ipairs(model.books) do
                measured(book)
                if h + book.height > room and #pages[#pages] > 0 then pages[#pages + 1], h = {}, 0 end
                table.insert(pages[#pages], book)
                h = h + book.height
            end
            return pages
        end
        local pages, pager_h = paged(limit - y), px(98)
        if #pages > 1 then pages = paged(limit - y - pager_h - px(2)) end
        model.page = max(1, min(model.page, #pages))
        for i, book in ipairs(pages[model.page]) do
            local h, middle = book.height, y + floor(book.height / 2)
            put(box(book.title, 36, text_w, { medium = true, pitch = 43, lines = 2 }), left, y + tx(46))
            put(box(book.source, 29, text_w, { fg = "muted", pitch = 36, lines = 3 }), left,
                y + h - tx(21 + 36 * (book.source_lines - 1)))
            put(box(sizeText(book.size), 33, size_w, { bold = true, align = "right", lines = 1 }), size_right - size_w, middle + tx(12))
            local why = book.partial and "downloading" or book.uuid and busyWith(model.home, book.path, book.uuid)
            if why then
                local label, size = BUSY[why], 29
                while size > 22 and textWidth(label, tx(size)) > button_w do size = size - 1 end
                -- Centered in the button's place; a long word may use the gap beside it.
                local w = min(button_w + px(24), max(button_w, textWidth(label, tx(size)) + px(4)))
                put(box(label, size, w, { fg = "muted", align = "center", lines = 1 }), right - w, middle + tx(11))
            elseif book.removable then
                self:rect(right - button_w, middle - tx(33), button_w, tx(66), "outline", px(15), px(3))
                put(box(remove, 31, button_w - px(8), { bold = true, fg = "accent", align = "center", lines = 1 }),
                    right - button_w + px(4), middle + tx(11))
                self:target("remove:" .. book.path, right - button_w - px(14), y, button_w + px(34), h,
                    function()
                        local card = model.removed
                        model.removed = nil
                        act.remove(book, card)
                    end)
            end
            if i < #pages[model.page] then self:rect(left, y + h - px(2), list_w, px(2), "rule") end
            y = y + h
        end
        height = #pages > 1 and limit or min(limit, max(wide and side_h or 0, y))
        if #pages > 1 then
            local top, center = limit - pager_h - px(2), left + floor(list_w / 2)
            local icon = px(45)
            local function turn(id, name, target, x, from, to)
                local active = target >= 1 and target <= #pages
                self:icon(dir .. "kobo-menu-icons/ink/" .. name .. ".svg", icon, x - icon / 2, top + (pager_h - icon) / 2,
                    active and "ink" or "rule")
                self:target(id, from, top, to - from, pager_h, plain(function() act.turn(target) end), active)
            end
            turn("prev", "back", model.page - 1, center - px(138), left, center - px(50))
            turn("next", "skip", model.page + 1, center + px(138), center + px(50), right)
            put(box(model.page .. " / " .. #pages, 31, px(100), { fg = "muted", align = "center", lines = 1 }),
                center - px(50), top + floor(pager_h / 2) + tx(11))
        end
    end
    if wide then self:rect(column + px(32), px(22), px(2), max(list_top, height - px(27)), "rule") end
    return width, height
end

-- ── The page ────────────────────────────────────────────────────────────
-- A download has started, or it ended, failed or was canceled: the open page
-- measures again. Without one this does nothing. The page is held weakly: a
-- panel can close or change its category with another page over this one, and
-- nothing tells this one then.
local open_page = setmetatable({}, { __mode = "v" })
function Storage.transferChanged()
    if open_page.changed then open_page.changed() end
end

-- Runs draw once the Sleep screen is gone. Every way out of it ends in cleanup,
-- after the wake too, when it waits for a tap (as in 2-clean-library-grid.lua).
local after_sleep, hooked
local function drawAfterSleep(draw)
    after_sleep = draw
    if hooked then return end
    hooked = true
    local SleepScreen = require("ui/screensaver") -- loaded: it is on
    local cleanup = SleepScreen.cleanup
    function SleepScreen:cleanup(...)
        cleanup(self, ...)
        local waiting = after_sleep
        after_sleep = nil
        if waiting then waiting() end
    end
end

function Storage.open(panel)
    local ui = panel.ui
    if not (ui and ui.file_chooser) then return false end
    local list = { kobo_title = _("Storage") }
    local model = setmetatable({ ui = ui, home = controllerOf(ui), books = {}, temporary = 0, page = 1, widths = {} }, Model)
    local audio = narrationPlugin()
    model.clears = copyFolders(audio) ~= nil
    local function onScreen() return not panel.closed and panel.item_table == list end
    function model.alive()
        if panel.closed then return false end
        if panel.item_table == list then return true end
        for _i, under in ipairs(panel.item_table_stack or {}) do if under == list then return true end end
        return false
    end
    -- With the panel's own redraw at the wake, if that is still to come.
    local function redrawSoon() if onScreen() then panel:refreshSoon() end end
    local function redraw()
        if not onScreen() then return end
        if Device.screen_saver_mode then return drawAfterSleep(redrawSoon) end
        panel:updateItems(panel.page)
    end
    function model.changed()
        if model.alive() and not model.failed then model:measure(redraw, true) end
    end
    open_page.changed = model.changed -- the model lives as long as the page
    local act = {}
    function act.turn(page)
        model.page = page
        redraw()
    end
    function act.retry()
        model.failed = false
        if model:readSpace() then model:measure(redraw) end
        redraw()
    end
    function act.remove(book, card)
        -- A second tap finds the question of the first one.
        if model.window and not model.window.closed then return end
        model.window = Storage.ask(model.home, book.path, book.title, function(freed)
            if freed then
                model:drop(book.path)
                model.temporary = max(0, model.temporary - (freed - book.size))
                model.removed = { title = book.title, freed = freed }
            else
                model:recheck(book.path)
            end
            model:readSpace()
            -- What is being measured may still hold the book as it was.
            if model.task then model:measure(redraw, true) end
            redraw()
        end)
        if card then redraw() end -- the card of an earlier removal goes with this tap
    end

    list[1] = { ignored_by_menu_search = true, kobo_widget = function(owner, width)
        local limit = min(owner.max_h, Screen:getHeight() - owner.top) - owner.head_h - px(27)
        local row = W._row(function(self) return build(self, model, width, limit, act) end, owner.show_parent)
        row.width, row.height = width, row.dimen.h
        local group = Device.input.group
        if Device:hasKeys() and group.PgFwd and group.PgBack then
            row.key_events.PageForward = { { group.PgFwd } }
            row.key_events.PageBack = { { group.PgBack } }
        end
        local gesture, free = row.onGesture, row.free
        function row:onGesture(ges)
            local pos, d = ges.pos, self.dimen
            local inside = pos.x >= d.x and pos.x < d.x + d.w and pos.y >= d.y and pos.y < d.y + d.h
            if ges.ges == "swipe" and inside then
                local direction = require("ui/bidi").flipDirectionIfMirroredUILayout(ges.direction)
                if direction == "west" and self:control("next") then return self:activate("next") end
                if direction == "east" and self:control("prev") then return self:activate("prev") end
                return
            end
            local card = model.removed
            local taken = gesture(self, ges)
            -- The card of the last removal goes with the next tap.
            if ges.ges == "tap" and inside and card and model.removed == card then
                model.removed = nil
                redraw()
            end
            return taken
        end
        function row:free()
            if panel.closed then -- its question and the measuring end with it
                model:stop()
                if model.window and not model.window.closed then model.window:close() end
            end
            free(self)
        end
        return row
    end }
    if model:readSpace() then model:measure(redraw) end
    panel:onMenuSelect({ text = _("Storage"), menu_item_id = "fern_storage", sub_item_table = list })
    return true
end

package.loaded.fern_storage = Storage
package.loaded.fern_panel_pages = package.loaded.fern_panel_pages or {}
package.loaded.fern_panel_pages.storage = Storage
return Storage
