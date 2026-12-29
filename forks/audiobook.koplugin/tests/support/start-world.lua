-- The start of narration on the host, from Play to the first sentence: the
-- plugin's real main.lua, MediaSync, MediaEngine, player callbacks, headphone
-- actions and loading line, on speed-world.lua's virtual clock.
--
-- What is real: _startReaderAudiobook and everything it calls in main.lua
-- (the notice, the output check's handling, both entry points, the cold load,
-- the first sentence, the seek after a start, the player's space), all of
-- MediaSync (start, position poller, turning the page to the sentence),
-- MediaEngine's load, play and seek down to the shell command it starts (the
-- second output check, the headphones' volume, the watch on the output) and what
-- it does when that command ends, the highlight manager with its painting,
-- the player with its bottom player (forms, taps, loading line, clock,
-- refreshes and the icons it paints), the plugin's settings as KOReader keeps
-- them, the look for narration in the book's file, the choice of the output,
-- the headphones' volume and the watch on the output, and the headphone
-- buttons from the input device they open to the action they run.
-- What is simulated: the Kobo itself (start-machine.lua: what shell commands,
-- child processes and the kernel's files answer; the stream heard is the one
-- the command asks for, with its file, time, speed and output, and
-- speed-world.lua plays it), turning the radio on, the Choose a device
-- dialog, the EPUB parser and its worker (saved timing or none, results given
-- by the test; `on_disk` runs the real ones on a real file), KOReader's input
-- layer, the page (page numbers, one xpointer and one 30 px line per cue,
-- margins that move no text) and the pixels: the player paints on a canvas
-- that keeps only which icons, the highlight on one that keeps what is dimmed
-- or marked at points on and between the lines.
--
-- Every step is logged in order in s.log, as {t = seconds, what = text}.
local S = {}

local function noop() end
local BOOK = "/books/invented.epub"
S.BOOK = BOOK
-- The name BOOK's reading position is kept under, written out: readers have
-- positions saved under such names, so it is not asked of the app. The same
-- digits name the folder of its extracted audio.
local POSITION_KEY = "pos_1efc0898"
local TITLES = {["c1.xhtml"] = "Chapter One", ["c2.xhtml"] = "Chapter Two"}
-- Two chapter files with one name: the parser names the second by its path.
local SAME_NAME = {docs = {"one/chapter.xhtml", "two/chapter.xhtml"},
    of = {["c1.xhtml"] = "one/chapter.xhtml", ["c2.xhtml"] = "two/chapter.xhtml"},
    titles = {["chapter.xhtml"] = "Chapter One", ["OPS/two/chapter.xhtml"] = "Chapter Two"}}

-- The icons the player shows for its play button, by file name.
local PLAY_ICONS = {["play-white"] = "play", ["pause-white"] = "pause", ["hourglass-white"] = "hourglass",
    play_arrow = "play", pause = "pause", hourglass = "hourglass"}
local painted_icons
local current -- the session the replaced modules log to
-- What stands in for a part of KOReader has only what the start asks it for,
-- by name; every one of those names is in stock's own. Anything else is
-- missing, as a name that stock does not have is, and fails the test.
local function only(what, names, value, base)
    local known = {}
    -- `value` for each of them, unless `base` has it.
    for name in names:gmatch("%S+") do known[name] = value end
    return setmetatable(base or {}, {__index = function(_, name)
        if known[name] ~= nil then return known[name] end
        if current then current.strange[#current.strange + 1] = what .. " " .. tostring(name) end
    end})
end
local function zero() return 0 end
local CANVAS = only("a canvas's", "addblitFrom blitFrom free getInverse getType paintBorder paintCircle paintRect"
    .. " paintRoundedRect setInverse", zero)
local WIDGETS = {}
for name in ("button container/centercontainer container/framecontainer container/inputcontainer horizontalgroup"
        .. " horizontalspan linewidget textboxwidget textwidget verticalgroup verticalspan"):gmatch("%S+") do
    WIDGETS["ui/widget/" .. name] = true
end

-- Where the page is looked at: in the lines, beside them and between them.
local LINE = {x = 20, y = 20, w = 500, h = 30, step = 40}
local POINTS = {}
for row = 0, 18 do
    for _, x in ipairs{5, 22, 270, 517, 560} do
        for _, y in ipairs{-5, 1, 15, 29} do
            POINTS[#POINTS + 1] = {x = x, y = LINE.y + LINE.step * row + y, row = row,
                inside = x >= LINE.x and x < LINE.x + LINE.w and y >= 0}
        end
    end
end
local PAINTS = {lightenRect = "dim", darkenRect = "mark", invertRect = "mark", paintRect = "mark"}
local function covers(r, p) return p.x >= r.x and p.x < r.x + r.w and p.y >= r.y and p.y < r.y + r.h end

-- The headphones saved, and another pair (start-machine.lua).
local ADDRESS, OTHER = "11:22:33:44:55:66", "AA:BB:CC:DD:EE:FF"
S.ADDRESS, S.OTHER = ADDRESS, OTHER
local Machine

-- What else is in the plugin's settings: other books' reading positions (the
-- oldest saved in 1970, as far as its time says), an audio file's, and an
-- option this version does not know. A start keeps all of it.
local function otherSettings()
    return {
        aligned_positions = {
            pos_0a0a0a01 = {path = "/books/another.epub", audio_path = "/c/other.mp4", position = 1234.567,
                chapter_title = "Chapter Nine", fragment_id = "s3", text_doc = "x9.xhtml", timestamp = 1790000000},
            pos_0a0a0a02 = {path = "/books/oldest.epub", audio_path = "/c/oldest.mp4", position = 0.5,
                chapter_title = "Preface", timestamp = 1},
        },
        audio_positions = {pos_0a0a0a03 = {path = "/audio/plain.m4b", position = 77.7, timestamp = 1790000001}},
        an_option_of_a_later_version = {kept = true},
    }
end
local function copyOf(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for k, v in pairs(value) do copy[k] = copyOf(v) end
    return copy
end
S.copyOf = copyOf
-- Every field of a settings table as lines, sorted.
local function linesOf(value, name, out)
    out = out or {}
    if type(value) == "table" then
        if next(value) == nil then out[#out + 1] = name .. " = {}" end
        for k, v in pairs(value) do linesOf(v, name .. "." .. tostring(k), out) end
    else
        out[#out + 1] = name .. " = " .. (type(value) == "number" and string.format("%.6f", value) or tostring(value))
    end
    return out
end
local function textOf(settings)
    local lines = linesOf(settings, "settings")
    table.sort(lines)
    return lines
end
-- What two such lists do not share, or nil.
local function differences(got, want)
    local differ, has, wants = {}, {}, {}
    for _, line in ipairs(got) do has[line] = true end
    for _, line in ipairs(want) do
        wants[line] = true
        if not has[line] then differ[#differ + 1] = "missing: " .. line end
    end
    for _, line in ipairs(got) do if not wants[line] then differ[#differ + 1] = "not expected: " .. line end end
    return differ[1] and "\n      " .. table.concat(differ, "\n      ")
end
function S.same(got, want, what)
    local differ = differences(textOf(got), textOf(want))
    if differ then error(what .. ":" .. differ, 2) end
end

-- A minimal widget class: enough for the player to lay itself out.
local function class(base)
    local t = {}
    t.__index = t
    setmetatable(t, {__index = base})
    function t:extend(o)
        local c = class(self)
        for k, v in pairs(o or {}) do c[k] = v end
        return c
    end
    function t:new(o)
        o = setmetatable(o or {}, self)
        if o.init then o:init() end
        return o
    end
    return t
end

local W, Audiobook, Player, Media, PageButtons, HighlightManager, Device, real_dofile

-- A cue's sentence: eight words, of which the first four are half its length.
-- A cue that runs onto the next page has those on the first one.
local function textFor(id) return id .. " alpha bravo delta", "gamma sigma omega " .. ("x"):rep(#id - 1) end
function S.sentence(id)
    local a, b = textFor(id)
    return a .. " " .. b
end
local function base(doc) return doc:match("[^/]*$") end

-- The shared test book with times that are never whole seconds, or whole
-- tenths, except where a part begins. As in real books, every chapter file
-- counts its sentences from the same identifier: a3 and b3 are both "s3".
-- `folder`: where its audio files are, in place of /b and /c.
-- `gaps`: seconds without a cue before the cues named. `same_name`: the two
-- chapter files have one name, in folders of their own.
function S.book(folder, gaps, same_name)
    local pattern, parts = {2.437, 3.118, 1.709, 2.843, 3.521, 2.264}, {}
    local counted = {}
    for i, part in ipairs(W.sampleBook().parts) do
        local cues = {}
        for k, e in ipairs(part.timing) do
            counted[e.text_doc] = (counted[e.text_doc] or 0) + 1
            cues[k] = {id = e.id, frag = "s" .. counted[e.text_doc], dur = pattern[(k - 1) % #pattern + 1],
                doc = same_name and SAME_NAME.of[e.text_doc] or e.text_doc,
                page = e.page, page_to = e.page_to, gap = gaps and gaps[e.id]}
        end
        parts[i] = {path = folder and part.path:gsub("^/%a", folder) or part.path, cues = cues}
    end
    local book = W.book(parts)
    book.same_name = same_name
    return book
end

-- world: speed-world.lua, its W.tmp set. ui: a UIManager to use instead of the
-- world's own (its timers must be the world's). Call before the first session.
function S.load(root, world, ui)
    root = root:gsub("/+$", "") .. "/"
    W = world
    real_dofile = dofile
    if ui then package.loaded["ui/uimanager"] = ui end
    S.UI = ui or package.loaded["ui/uimanager"]

    local Geom = class()
    function Geom:copy() return Geom:new{x = self.x, y = self.y, w = self.w, h = self.h} end
    function Geom:combine(b)
        local x, y = math.min(self.x, b.x), math.min(self.y, b.y)
        return Geom:new{x = x, y = y, w = math.max(self.x + self.w, b.x + b.w) - x,
            h = math.max(self.y + self.h, b.y + b.h) - y}
    end
    if not ui then package.loaded["ui/geometry"] = Geom end
    local Widget = class()
    Widget.free, Widget.resetLayout = noop, noop
    function Widget:paintTo(bb, x, y) for _, child in ipairs(self) do child:paintTo(bb, x, y) end end
    function Widget:setText(text) self.text = text end
    function Widget:getSize()
        return Geom:new{w = self.width or (self.text and 8 * #self.text) or 0, h = self.height or 16}
    end
    function Widget:handleEvent(ev)
        local handler = self[ev.handler or "on" .. ev.name]
        if handler then return handler(self, unpack(ev.args or {})) end
    end
    package.loaded["ui/font"] = {getFace = function(_, name, size)
        if name ~= "cfont" or type(size) ~= "number" then
            current.strange[#current.strange + 1] = "the font " .. tostring(name) .. " " .. tostring(size)
        end
        return {size = size}
    end}
    package.loaded["ui/widget/container/widgetcontainer"] = Widget
    package.loaded["ui/size"] = only("ui/size", "", nil, {border = {thin = 1}, padding = {large = 10}, line = {thin = 1}})
    local BB = package.loaded["ffi/blitbuffer"] or {COLOR_WHITE = 255}
    BB.gray = BB.gray or function(v) return v end
    BB.Color8 = BB.Color8 or function(v) return {a = v} end
    BB.COLOR_BLACK, BB.COLOR_DARK_GRAY = BB.COLOR_BLACK or {a = 0}, BB.COLOR_DARK_GRAY or {a = 0x88}
    BB.isColor8 = BB.isColor8 or function() return true end -- every one here is a gray
    BB.new = BB.new or function() return CANVAS end
    package.loaded["ffi/blitbuffer"] = only("ffi/blitbuffer", "", nil, BB)
    package.loaded["ui/widget/imagewidget"] = Widget:extend{paintTo = function(self, _, x, y)
        painted_icons[#painted_icons + 1] = {file = self.file, x = x + self.width / 2, y = y + self.height / 2}
    end}
    -- Files: the book's own size and date, and what is in the test's folder.
    package.loaded["libs/libkoreader-lfs"] = {attributes = function(file, what)
        if file == current.path then return what == "mode" and "file" or current.epub end
        local f = file:find(W.tmp, 1, true) == 1 and io.open(file)
        if f then
            local size = f:seek("end")
            f:close()
            return what == "mode" and "file" or {mode = "file", size = size, modification = 1}
        end
    end}
    -- The list of places found in the book, in a settings file of its own.
    package.loaded.luasettings = {open = function(_, file)
        assert(file == "/settings/audiobook_smil_cache.lua", "another settings file: " .. file)
        return current.places
    end}
    package.loaded.datastorage = {getSettingsDir = function() return "/settings" end}
    local util = package.loaded.util or {}
    package.loaded.util = util
    util.shell_escape = util.shell_escape or function(args) -- as stock's
        local out = {}
        for i, arg in ipairs(args) do out[i] = "'" .. arg:gsub("'", "'\\''") .. "'" end
        return table.concat(out, " ")
    end
    table.insert(package.loaders or package.searchers, function(name)
        if WIDGETS[name] then return function() return Widget end end
    end)

    -- KOReader's input layer: what the headphone buttons open and register with.
    Device = package.loaded.device
    if type(rawget(Device, "input")) ~= "table" then Device.input = {} end
    function Device.input:isEvKeyPress(ev) return ev.value == 1 end
    function Device.input:open(path)
        self.opened_devices[path] = 9
        current.opened[#current.opened + 1] = path
        current:note("headphone buttons attached: " .. path)
        return 9
    end
    function Device.input:close(path) self.opened_devices[path] = nil; return true end
    Device.hasEinkScreen = function() return true end
    Device.screen.unscaleBySize = function(_, px) return px end
    Device.screen.isColorEnabled = function() return false end
    Device.screen.night_mode, Device.screen.hw_dithering = false, false
    Device.model = "Kobo_monza" -- the reference device: BlueZ and PulseAudio
    only("Device", "isAndroid isKindle", function() return false end, Device)
    only("the screen's", "getRotationMode", zero, Device.screen)

    Machine = dofile(root .. "tests/support/start-machine.lua")
    Machine.install(W, function() return current end)
    S.sinkOf, S.nodeOf, S.T0 = Machine.sinkOf, Machine.nodeOf, Machine.T0
    -- A small book with narration, and one whose narration was taken out.
    local text = {"mimetype", "application/epub+zip"}
    Machine.zip(W.tmp .. "/narrated.epub", {text, {"OPS/c1.xhtml", "invented"}, {"OPS/smil/c1.smil", "<smil/>"}})
    Machine.zip(W.tmp .. "/plain.epub", {text, {"OPS/c1.xhtml", "invented"}})
    Machine.zip(W.tmp .. "/stripped.epub", {text, {"OPS/c1.xhtml", "invented"},
        {"OPS/storyteller-readaloud.css", ".s {}"}})

    W.load((root:gsub("/$", "")))
    W.MediaEngine.PULSE_WORKER_FILE, W.MediaEngine.PULSE_TMP = W.tmp .. "/worker", W.tmp
    if ui then W.UI = ui end
    Player = dofile(root .. "audiobookplayer.lua")
    Media = dofile(root .. "btmediacontrol.lua")
    Media.INPUT_DEVICES = W.tmp .. "/input-devices"
    PageButtons = dofile(root .. "pagebuttons.lua")
    HighlightManager = dofile(root .. "highlightmanager.lua")
    Audiobook = dofile(root .. "main.lua")
    S.Audiobook, S.Player, S.Media, S.root = Audiobook, Player, Media, root
    S.Overlay = dofile(root .. "epubmediaoverlay.lua")
    S.OverlayLoader = dofile(root .. "overlayloader.lua")
    S.BTManager = dofile(root .. "btmanager.lua")
    -- Of the headphones' screens only the dialog is simulated. As the real one
    -- does, it saves the pair that connected before it answers.
    local BtUI = dofile(root .. "btui.lua")
    function BtUI.showPlaybackDevicePicker(plugin, on_connected, opts)
        assert(plugin == current.app, "the dialog's plugin")
        current:note("Choose a device" .. (opts and opts.failure and ": " .. opts.failure or ""))
        local picker = {opts = opts or {}}
        function picker.connected(address)
            plugin:setSetting("bt_device_addr", address)
            plugin:setSetting("bt_device_name", Machine.PAIRS[address].name)
            return on_connected(address)
        end
        current.picker = picker
        return picker
    end
    function BtUI.closeHeadphonePicker(plugin, why)
        assert(plugin == current.app, "the dialog's plugin")
        local picker = current.picker
        current.picker = nil
        if picker then
            current:note("Choose a device closed: " .. why)
            picker.opts.on_dismissed()
        end
    end
    local watch = BtUI.watchActiveOutput
    function BtUI.watchActiveOutput(plugin, engine)
        local watching = watch(plugin, engine)
        local on = plugin._output_watch and plugin._output_watch.address
        current:engineStep("output watched" .. (watching and on == current.on and "" or ": " .. tostring(on)))
        return watching
    end
    S.BtUI = BtUI

    -- main.lua fills its module locals in init(), which needs a whole reader.
    local locals = {
        UIManager = S.UI, Device = package.loaded.device, Time = package.loaded["ui/time"],
        InfoMessage = package.loaded["ui/widget/infomessage"],
        T = package.loaded["ffi/util"].template,
        Utils = dofile(root .. "utils.lua"), BtMediaControl = Media, PLUGIN_PATH = root,
        BtUI = BtUI,
    }
    for _, fn in pairs(Audiobook) do
        if type(fn) == "function" then
            for i = 1, 200 do
                local name, value = debug.getupvalue(fn, i)
                if not name then break end
                if locals[name] ~= nil and value == nil then debug.setupvalue(fn, i, locals[name]) end
            end
        end
    end

    -- The parser, its worker and the player come from the session.
    local replaced = {
        [root .. "epubmediaoverlay.lua"] = function() return current.Parser end,
        [root .. "overlayloader.lua"] = function() return current.Loader end,
        [root .. "audiobookplayer.lua"] = function() return current.Player end,
    }
    dofile = function(path) -- luacheck: ignore
        if current and replaced[path] then return replaced[path]() end
        return real_dofile(path)
    end
    return S
end

-- opts: cached (the book has saved timing, default true), page (shown at
-- Play, 1), settings, saved ({audio, pos, cue}: the last reading position),
-- fern (false: without the Fern theme, so stock notices), book (S.book()),
-- buttons (the headphone buttons are attached already), form (the player's:
-- "bottom", the default, "minified", or "one row", which it has without
-- playerbar.lua), path and key (the book's, and the name its reading position
-- is kept under), device (false: no headphones are saved), reconnect (the
-- app's switch to connect them itself; unset, it does for saved ones),
-- archive (the book's file: "narrated", "plain" or "stripped"), on_disk (the
-- book is a real file that the app's own parser and worker read, and `cached`
-- counts for nothing), spell (how that file's manifest, narration and contents
-- write a chapter file's path, {opf, text, toc}, each a function), places (the list of places found in an earlier session),
-- missing (the audio parts not copied out of the book's file yet), copy_s (how
-- long the app itself is busy copying one), copy_first (a first start's copy
-- ends by itself after so many seconds), reflow
-- (new margins lay the page out again: its first words are others; "shift": the
-- old first line is then on the page before).
function S.session(opts)
    opts = opts or {}
    local path, key = opts.path or BOOK, opts.path and assert(opts.key, "the position's name") or POSITION_KEY
    local cache = W.tmp .. "/plugin/cache/overlays/" .. key:sub(5)
    local book = opts.book or S.book(opts.on_disk and cache .. "/OPS/audio", nil, opts.same_name)
    -- The plugin reads its timing through the parser: only this book's parts.
    -- Each read is a new copy, as the parser's is, so a start that changes an
    -- entry does not change `timing` or book.cue_by_id, which the checks read.
    -- It has the parser's fields and none of the test's own.
    -- The chapter files: their names, and their paths in the book.
    local timing, spine, spine_paths = {}, {}, {}
    local titles = book.same_name and SAME_NAME.titles or book.titles or TITLES
    for i, doc in ipairs(book.same_name and SAME_NAME.docs or book.docs or {"text/c1.xhtml", "text/c2.xhtml"}) do
        spine[i], spine_paths[i] = base(doc), "OPS/" .. doc
    end
    for i = 1, book.part_count or 2 do -- the sample book's third part is another book's
        for _, e in ipairs(book.parts[i].timing) do
            if e.text_doc:sub(1, 4) ~= "OPS/" then -- in full, as the parser names it
                e.text_doc = "OPS/" .. (e.text_doc:find("/", 1, true) and "" or "text/") .. e.text_doc
            end
            timing[#timing + 1] = e
        end
    end
    local function readTiming()
        local copy, counted = {}, {}
        for i, e in ipairs(timing) do
            local n = (counted[e.text_doc] or 0) + 1
            counted[e.text_doc] = n
            copy[i] = {elem_path = "body/p/span" .. (n > 1 and "[" .. n .. "]" or ""),
                start_time = e.start_time, end_time = e.end_time, text = S.sentence(e.id),
                text_ref = "../" .. e.text_doc:sub(5) .. "#" .. e.fragment_id, fragment_id = e.fragment_id,
                text_doc = e.text_doc, audio_path = e.audio_path, audio_src = "OPS/audio/" .. base(e.audio_path)}
        end
        return copy
    end
    local settings = otherSettings()
    if opts.device ~= false then
        settings.bt_device_addr, settings.bt_device_name = ADDRESS, Machine.PAIRS[ADDRESS].name
    end
    settings.bt_auto_enable_readalong = opts.reconnect
    for k, v in pairs(opts.settings or {}) do settings[k] = v end
    local s = W.session(book, {settings = settings})
    current = s
    s.processes, s.helpers, s.asked, s.strange = {}, {}, {}, {}
    s.path, s.epub = path, {size = 10, modification = 10} -- the book's file on disk
    s.archive = W.tmp .. "/" .. (opts.archive or "narrated") .. ".epub"
    s.other_kobo = opts.bluetooth == false
    s.places = {data = copyOf(opts.places or {}), flush = function() s.places_on_disk = copyOf(s.places.data) end}
    s.on_disk = opts.on_disk
    s.plugin_cache, s.cache = S.root .. "cache/overlays/" .. key:sub(5), cache
    -- What removes the book's extracted audio, and nothing else.
    s.remove_files = "rm -rf '" .. S.root .. "cache/overlays/" .. key:sub(5) .. "'"
    local form = opts.form or "bottom"
    if form == "minified" then s.settings.player_opens_as = "minified" end
    if form == "one row" then s.settings.classic_player_skips = true end
    Player.speed_modules.playerbar = nil
    if form == "one row" then Player.speed_modules.playerbar = false end
    s.log, s.messages, s.windows, s.writes = {}, {}, {}, 0
    s.page = opts.page or 1
    s.cached = opts.cached ~= false
    -- What the Kobo has: the pairs connected, in order, and how loud each is.
    -- `on`: the pair narration should be heard on. `lost`: the second output
    -- check finds none; `no_answer`: the check itself fails.
    function s:connect(...)
        self.connected = {...}
        Machine.writeInputDevices(Media.INPUT_DEVICES, self.connected)
    end
    s:connect(ADDRESS)
    s.on, s.volumes, s.powered = ADDRESS, {}, true
    for address, pair in pairs(Machine.PAIRS) do s.volumes[address] = pair.volume end
    local t0 = W.now()
    function s:note(what) self.log[#self.log + 1] = {t = W.now() - t0, what = what} end
    -- What the engine does between Play and the command, kept with the stream.
    function s:engineStep(what) if self.steps then self.steps[#self.steps + 1] = what end end
    function s:mark()
        self.log, self.messages, self.refreshes, self.writes = {}, {}, {}, 0
        self.first_stream = #self.streams + 1
    end
    s.first_stream = 1
    package.loaded.kobo_theme = opts.fern ~= false and {} or nil

    -- Windows: the notice, messages, and what closing them does.
    local UI = S.UI
    local show, close, dirty = S.show or UI.show, S.close or UI.close, S.setDirty or UI.setDirty
    S.show, S.close, S.setDirty = show, close, dirty
    local function nameOf(w)
        if w == s.app._audiobook_start_notice or w._is_notice then w._is_notice = true; return "notice" end
        return w.text and "message: " .. w.text
    end
    function UI:show(w, ...)
        local name = nameOf(w)
        if name then s:note(name .. (name == "notice" and " shown: " .. (w.title or w.text) or "")) end
        if w.text and not w._is_notice then s.messages[#s.messages + 1] = w.text end
        s.windows[w] = true
        return show(self, w, ...)
    end
    function UI:close(w, ...)
        if s.windows[w] and nameOf(w) == "notice" then s:note("notice closed") end
        s.windows[w] = nil
        s.page_due = true -- the page under it is painted again
        return close(self, w, ...)
    end
    s.refreshes = {}
    function UI:setDirty(w, mode, ...)
        local region = ...
        local r = {t = W.now() - t0, widget = w, mode = mode, region = region}
        s.refreshes[#s.refreshes + 1] = r
        -- A mode given as a function: the world has no repaint to ask it in.
        if type(mode) == "function" and not S.keep_button_dialog then r.mode, r.region = mode() end
        s:notePlayRefresh(r)
        if w == "all" or w == s.app.ui.dialog then s.page_due = true end
        if r.mode then s.regions[#s.regions + 1] = r.region or "all" end
        return dirty(self, w, mode, ...)
    end
    UI.isWidgetShown = S.isWidgetShown or UI.isWidgetShown or function(_, w) return s.windows[w] == true end
    S.isWidgetShown = UI.isWidgetShown

    -- ButtonDialog as stock's: Cancel and a tap outside go through onClose.
    if not S.keep_button_dialog then
        package.loaded["ui/widget/buttondialog"] = {new = function(_, o)
            o.movable = {dimen = {x = 100, y = 300, w = 400, h = 200}}
            function o:onClose()
                if self.tap_close_callback then self.tap_close_callback() end
                UI:close(self)
                return true
            end
            return o
        end}
    end

    -- main.lua over the world's plugin table: the world's stand-ins go, except
    -- the ones a host cannot run.
    local app = s.app
    for _, name in ipairs{"_cancelOverlayLoad", "_playAudioFile", "_saveCurrentAlignedProgress",
            "_smil_by_file", "_ensureBtMediaControl", "_flushSmilXPointerCache", "notifyAudioPlaying", "notifyAudioPaused",
            "_hideReturnToReadAloudButton", "_showReturnToReadAloudButton",
            "getSetting", "setSetting"} do app[name] = nil end
    setmetatable(app, {__index = Audiobook})
    -- KOReader's settings, with the plugin's own section in them.
    local sections = {audiobook_settings = s.settings}
    G_reader_settings = setmetatable({ -- luacheck: ignore
        readSetting = function(_, name) return sections[name] end,
        saveSetting = function(_, name, value) sections[name] = value end,
        flush = function()
            s.position_on_disk, s.writes = s:savedPosition(), s.writes + 1
            s.settings_on_disk = textOf(s.settings)
        end,
    }, {__index = only("G_reader_settings", "isTrue", noop)})
    app._page_buttons = PageButtons
    app.bt_ui = S.BtUI
    -- A new session has no headphone buttons yet: a start attaches them.
    Media.stop()
    Media._node_names, Media._last_sent_status = {}, nil
    s.opened, UI.event_handlers = {}, {}
    Device.input.opened_devices, Device.input.event_map, Device.input.event_map_adapter = {}, {}, {}
    -- A headphone button, from its key code to whatever is registered for it.
    function s:press(code)
        local input = Device.input
        local name = input.event_map[code]
        local adapter = name and input.event_map_adapter[name]
        local event = adapter and adapter{code = code, value = 1}
        local handler = event and UI.event_handlers[event]
        if handler then handler() end
        return handler ~= nil
    end
    -- The real one, except for the radio's own power-on steps. `asked`: the
    -- headphones each output check is for, and whether only those will do.
    app.bt_manager = setmetatable({
        readAlongPulseSink = function(bt, address, exact)
            s.asked[#s.asked + 1] = tostring(address) .. (exact and ", no others" or "")
            if s.steps then s:engineStep("output checked") else s:note("output checked") end
            return S.BTManager.readAlongPulseSink(bt, address, exact)
        end,
        restoreReadAlongBluetooth = function() s:engineStep("reconnecting"); return true end,
        -- The radio comes up when the test calls s.power(whether it did).
        powerOn = function(_, wait)
            s:note("Bluetooth turned on")
            while s.radio == nil do wait(0.1) end
            return s.radio
        end,
    }, {__index = S.BTManager})
    function s.power(on)
        s.radio, s.powered = on, on
        s:run(0.1)
    end
    if opts.saved then
        local cue = opts.saved.cue and book.cue_by_id[opts.saved.cue]
        s.settings.aligned_positions[key] = {path = path, audio_path = opts.saved.audio,
            position = opts.saved.pos, timestamp = 1790000002, fragment_id = cue and cue.fragment_id,
            text_doc = cue and cue.text_doc, chapter_title = opts.saved.title}
    end
    -- The reading position kept for the next Play, as text, and every one
    -- written since the session began.
    function s:savedPosition()
        local p = (self.settings.aligned_positions or {})[key]
        if not p then return "nothing" end
        local cue = p.fragment_id and book.cueOf(p)
        return string.format("%s at %.3f, %s", p.audio_path, p.position,
            cue and cue.id or p.fragment_id or "no sentence")
    end
    -- All the plugin's settings, every field, against those the session began
    -- with and `changes` (a function that makes the changes expected to a copy
    -- of them): in memory, and on disk once anything was written.
    local given = copyOf(s.settings)
    s.settings_on_disk = textOf(given)
    function s:expectSettings(changes, what)
        local want = copyOf(given)
        if changes then changes(want, key, path) end
        want = textOf(want)
        for where, got in pairs{["in memory"] = textOf(self.settings), ["on disk"] = self.settings_on_disk} do
            local differ = differences(got, want)
            if differ then error(what .. ", the settings " .. where .. ":" .. differ, 2) end
        end
    end
    s.saves = {}
    local setSetting = app.setSetting
    function app:setSetting(name, ...)
        setSetting(self, name, ...)
        if name == "aligned_positions" then
            s.saves[#s.saves + 1] = s:savedPosition()
            s.saved_at = os.time()
        end
    end

    -- The page: one xpointer per cue and one per page, in its content document.
    local doc = app.ui.document
    doc.file = path
    local function docOf(page) return page <= 3 and 1 or book.docs and page > 8 and 3 or 2 end -- book.docs: three
    -- Every sentence is a span of its chapter file's one paragraph.
    local spans, place = {{}, {}, {}}, {}
    for _, e in ipairs(timing) do
        local n = docOf(e.page)
        assert(e.text_doc == spine_paths[n], "the chapter file of page " .. e.page)
        spans[n][#spans[n] + 1] = e
        place[e] = string.format("/body/DocFragment[%d]/body/p/span[%d]", n, #spans[n])
    end
    local function cueAt(xp)
        local n, k = xp:match("^/body/DocFragment%[(%d+)%]/body/p/span%[(%d+)%]")
        return n and spans[tonumber(n)][tonumber(k)]
    end
    local layout = "" -- `reflow`: how often the margins changed
    function doc:getXPointer() return string.format("/body/DocFragment[%d]%s/page/%d", docOf(s.page), layout, s.page) end
    -- KOReader's own note of the place: a reflow keeps it, a page turn moves it.
    app.ui.rolling.xpointer = doc:getXPointer()
    -- The renderer names an identifier with its chapter file's number.
    function doc:getNormalizedXPointer(xp)
        local n, frag = xp:match("^#_doc_fragment_(%d+)_ (.+)$")
        if not n then return cueAt(xp) and xp or false end
        local e = spine_paths[n + 1] and book.cueOf{text_doc = spine_paths[n + 1], fragment_id = frag}
        return e and place[e] or false
    end
    function doc:isXPointerInDocument(xp) return self:getNormalizedXPointer(xp) ~= false end
    function doc:getVisiblePageCount() return 1 end
    function doc:getPageFromXPointer(xp)
        local e = cueAt(self:getNormalizedXPointer(xp) or xp)
        if e then return e.page end
        -- `reflow` "shift": a page's first line moves to the page before.
        local at, n = xp:match("^/body/DocFragment%[%d+%](.*)/page/(%d+)$")
        return at and tonumber(n) - (opts.reflow == "shift" and at ~= layout and 1 or 0)
    end
    function doc:isXPointerInCurrentPage(xp) return self:getPageFromXPointer(xp) == s.page end
    -- Text: a sentence is one run, and the page's is what of each is on it.
    function doc:getNextVisibleChar(xp)
        if not xp:find("/text()", 1, true) then return xp .. "/text().0" end
        local n, k = xp:match("DocFragment%[(%d+)%]/body/p/span%[(%d+)%]")
        local next_one = spans[tonumber(n)][k + 1]
        return next_one and place[next_one] .. "/text().0"
    end
    function doc:getTextFromXPointer(xp) return S.sentence(cueAt(xp).id) end
    function doc:getTextFromXPointers(a, b)
        assert(cueAt(a) == cueAt(b), "text of several sentences")
        return S.sentence(cueAt(a).id)
    end
    function doc:getTextFromPositions()
        local parts = {}
        for i, e in ipairs(s:cuesOn(s.page)) do
            local first, second = textFor(e.id)
            parts[i] = not e.page_to and first .. " " .. second or s.page == e.page and first or second
        end
        return {text = table.concat(parts, " ")}
    end
    function doc:getProps() return {title = "Invented Book"} end
    -- A page turn, the reader's or the app's, paints and refreshes the page.
    local function turned() s.page_due = true; s.regions[#s.regions + 1] = "all" end
    function s:turnTo(page)
        local before = self.page
        self.page = page
        app.ui.rolling.xpointer = doc:getXPointer()
        turned()
        app:onPageUpdate(page, before)
    end
    -- The reader's own page turn (its refresh is the reader's, not held here).
    local function goTo(xp)
        local page = assert(doc:getPageFromXPointer(xp), "no page for " .. tostring(xp))
        if page ~= s.page then s:note("page " .. page); turned(); s.turned_at = W.now() end
        s.page = page
    end
    app.ui.rolling.onGotoXPointer = function(rolling, xp) goTo(xp); rolling.xpointer = xp end
    app.ui.rolling._gotoXPointer = function(_, xp) goTo(xp) end
    -- The margins: the player's space, and the book's own back.
    app.ui.typeset = {unscaled_margins = {15, 15, 15, 15}}
    function doc:setPageMargins(left, top, right, bottom)
        -- The app calls this inside a pcall: an error here would go unseen.
        if left ~= 15 or top ~= 15 or right ~= 15 then
            s.strange[#s.strange + 1] = "margins " .. table.concat({left, top, right}, " ")
        end
        s:note("page margins: bottom " .. bottom)
        if opts.reflow then layout = layout .. "/again" end
    end
    local handle = app.ui.handleEvent -- a page turned by GotoViewRel, by the world
    function app.ui:handleEvent(ev)
        if ev.name == "SetPageMargins" then
            local m = ev.args[1]
            doc:setPageMargins(m[1], m[2], m[3], m[4])
        end
        local page = s.page
        local handled = handle(self, ev)
        if s.page ~= page then
            app.ui.rolling.xpointer = doc:getXPointer() -- as KOReader's onGotoViewRel
            turned()
        end
        return handled
    end
    -- A word of a cue, as the reader hands it to the plugin: double tapped, or
    -- selected. `by_place`: named by its place in the file, as the reader does
    -- it, not by its identifier.
    function s:word(id, tapped, by_place)
        local e = book.cue_by_id[id]
        return {tapped_word = tapped, text = "bravo", pos0 = by_place and place[e] .. "/text().5"
            or string.format("/body/DocFragment[%d]/body/p/span[@id='%s']/text().1", docOf(e.page), e.fragment_id)}
    end
    function s:doubleTap(id)
        self.asked_at = W.now()
        app:startAlignedAudioFromSelection(self:word(id, true))
    end

    -- Saved timing, or none until the worker's result.
    -- `on_disk`: the app's own parser and worker, on a real file.
    if opts.on_disk then s.epub = {size = 4321, modification = 1790000003} end
    s.Parser = opts.on_disk and setmetatable({
        loadFromEpub = function(self, file, dir, ...)
            assert(dir .. "/" == S.root, "the plugin's folder")
            return S.Overlay.loadFromEpub(self, file, W.tmp .. "/plugin", ...)
        end,
        hasTimingCache = function(self, file) return S.Overlay.hasTimingCache(self, file, W.tmp .. "/plugin") end,
    }, {__index = S.Overlay}) or {
        new = function(self) return setmetatable({}, {__index = self}) end,
        hasTimingCache = function() return s.cached end,
        loadFromEpub = function(self, _, _, _, cache_only)
            if not s.cached then
                s:note("no saved timing")
                assert(cache_only, "the book was parsed on the UI thread")
                return nil
            end
            s:note("saved timing read")
            self._spine_hrefs, self._chapter_titles = spine, titles
            self._spine_paths = opts.old_cache ~= true and spine_paths or nil
            return readTiming(), nil, "10:10"
        end,
        _epubFingerprint = function() return s.fingerprint or "10:10" end,
        sameFingerprint = function(a, b) return a == b end,
        _simpleHash = function(_, of) return S.Overlay:_simpleHash(of) end,
    }
    -- The audio parts still in the EPUB only, and the copies the app starts: a
    -- test ends one with copy:finish(), which puts its parts in the cache, or
    -- copy:part() for the next of them. `on_disk`: real files, by themselves.
    -- A part the app copies itself is there at once, or not at all with
    -- s.no_room, and s.taken counts them.
    s.missing, s.copies, s.taken = {}, {}, 0
    for _, part in ipairs(opts.missing or {}) do s.missing[part] = true end
    if not opts.on_disk then
        s.Parser.partReady = function(_, part) return not s.missing[part] end
        s.Parser.copyPart = function(_, part)
            s:note("copied at once: " .. base(part))
            for _, copy in ipairs(s.copies) do assert(copy.cancelled or copy.ended, "two copies at a time") end
            s.taken = s.taken + 1
            s:hold(opts.copy_s or 0)
            if s.no_room then return false end
            s.missing[part] = nil
            return true
        end
    end
    function s:putParts(parser, paths)
        for _, part in ipairs(paths) do
            if not parser:partReady(part) then
                W.execute("mkdir -p '" .. part:match("^(.*)/") .. "'")
                local f = assert(io.open(part, "wb"))
                f:write("invented sound " .. (part == book.parts[1].path and 1 or 2))
                f:close()
            end
        end
    end
    local function copyParts(parser, paths, behind, on_done)
        local names = {}
        for i, part in ipairs(paths) do names[i] = base(part) end
        if not opts.on_disk then s:note((behind and "copying behind: " or "copying first: ") .. table.concat(names, " ")) end
        local copy = {paths = paths, behind = behind}
        function copy:part()
            for _, part in ipairs(paths) do if s.missing[part] then s.missing[part] = nil; return part end end
        end
        function copy:finish()
            while self:part() do end
            self:fail()
        end
        function copy:fail()
            assert(not self.cancelled and not self.ended, "a copy ends once")
            self.ended = true
            if not behind then s.asked_at = W.now() end
            on_done()
            s:frame()
        end
        function copy:cancel() self.cancelled = true; if not opts.on_disk then s:note("copy cancelled") end end
        s.copies[#s.copies + 1] = copy
        if opts.copy_first and not behind then S.UI:scheduleIn(opts.copy_first, function() if not copy.cancelled then copy:finish() end end) end
        if opts.on_disk then
            S.UI:scheduleIn(0.05, function()
                if copy.cancelled then return end
                s:putParts(parser, paths)
                on_done()
            end)
        end
        return copy
    end
    s.readTiming, s.spine, s.spine_paths, s.titles = readTiming, spine, spine_paths, titles
    s.workers = {}
    s.Loader = opts.on_disk and setmetatable({copy = copyParts}, {__index = S.OverlayLoader}) or {
        copy = copyParts,
        available = function() return opts.worker ~= false end,
        start = function(_, _, _, on_progress, on_done)
            s:note("worker started")
            local worker = {}
            local epub_fp = s.fingerprint or "10:10"
            function worker:cancel() self.cancelled = true; s:note("worker cancelled") end
            function worker:progress(i, n) on_progress(i, n) end
            function worker:finish()
                s.asked_at = W.now()
                on_done{timing = readTiming(), spine_hrefs = spine, spine_paths = spine_paths,
                    chapter_titles = titles, epub_fp = epub_fp}
                s:frame()
            end
            function worker:fail(why) on_done(nil, why) end
            s.workers[#s.workers + 1] = worker
            return worker
        end,
    }

    -- MediaSync's own functions: speed-world.lua switches these off.
    local ms, engine = s.ms, s.engine
    for _, name in ipairs{"showPlaybackBar", "_reserveMiniBarSpace", "_releaseMiniBarSpace",
            "_refreshPlaybackTimeUi", "_cacheResolvedXPointer", "_refreshPlaybackBarTitles",
            "_startPositionPoller", "_shouldKeepOverlayBar", "_gotoSmilFragment", "_sentencePageBreakFraction"} do
        ms[name] = nil
    end
    -- And the engine's: how it finds ffmpeg, a file's length and the Kobo's kind.
    for _, name in ipairs{"detectBackend", "probeDuration", "_isKindle", "_kindleNeedsPipelineRestartOnResume",
            "_cleanupIpc", "_stopMtkDiscovery", "backend"} do engine[name] = nil end
    engine._plugin_dir = W.tmp

    -- What the player's play button shows on the display: the icon the player
    -- painted there when a refresh last covered it. A refresh asked for in a
    -- step shows what is painted once the step is over, as KOReader's does.
    -- playRect: where the button is, in the form the player has now.
    function s:playRect()
        local player = self.ms.playback_bar
        if not (player and player.visible) then return end
        if player:isExpanded() then return player:getTallBar():partRect("play")[1] end
        if not player._tiny then return player._mini_play_pause.dimen end
        -- The minified player refreshes only its icon's drawing, which leaves
        -- a sixth of the icon free on each side.
        local button = player._corner_button
        local size = button.image_size
        local edge = math.ceil(size / 6)
        return {x = player:_cornerButtonX() + math.floor((button.width - size) / 2) + edge,
            y = player.dimen.y + math.floor((player.dimen.h - size) / 2) + edge,
            w = size - 2 * edge, h = size - 2 * edge}
    end
    -- The icon the player paints for it now.
    function s:paintedPlay()
        local player = self.ms.playback_bar
        if not (player and player.visible) then return "no player" end
        painted_icons = {}
        Player.paintTo(player, CANVAS, 0, 0)
        local found = {}
        for _, icon in ipairs(painted_icons) do
            local name = PLAY_ICONS[icon.file:match("([^/]+)%.svg$")]
            if name then
                assert(io.open(icon.file), "no such icon: " .. icon.file):close()
                local r = player:isExpanded() and self:playRect()
                assert(not r or (icon.x > r.x and icon.x < r.x + r.w and icon.y > r.y and icon.y < r.y + r.h),
                    "the " .. name .. " icon is not on the play button")
                found[#found + 1] = name
            end
        end
        return #found > 0 and table.concat(found, " and ") or "no icon"
    end
    function s:notePlayRefresh(r)
        local rect = self:playRect()
        if not rect or not r.mode or type(r.mode) == "function" then return end
        local region = r.region
        if not region or (region.x <= rect.x and region.y <= rect.y and region.x + region.w >= rect.x + rect.w
                and region.y + region.h >= rect.y + rect.h) then
            self.play_due = true
        end
    end
    function s:showPlay()
        if self.play_due then self.play_due, self.play_shown = nil, self:paintedPlay() end
    end
    function s:playButton()
        self:showPlay()
        local now = self:paintedPlay()
        return now == self.play_shown and now or now .. ", not refreshed"
    end
    -- What the display shows of the page and its highlight: what the reader
    -- last painted wherever a refresh asked for since then covers it. The
    -- highlight paints as the reader's view has it registered, after the page.
    local modules, painted, shown, seen = {}, {}, {}, nil
    s.regions = {}
    function s:paintPage()
        local rects = {}
        local canvas = setmetatable({}, {__index = function(_, name)
            if not PAINTS[name] then s.strange[#s.strange + 1] = "the page's " .. name; return end
            return function(_, x, y, w, h, strength)
                if name == "lightenRect" then s.dimmed_by = strength end
                rects[#rects + 1] = {x = x, y = y, w = w, h = h, as = PAINTS[name]}
                return 0
            end
        end})
        for _, module in ipairs(modules) do module:paintTo(canvas, 0, 0) end
        for i, p in ipairs(POINTS) do
            local look = ""
            for _, r in ipairs(rects) do if covers(r, p) then look = look .. r.as end end
            painted[i] = {page = self.page, look = look}
        end
    end
    function s:showRegion(r)
        seen = nil
        for i, p in ipairs(POINTS) do if r == "all" or covers(r, p) then shown[i] = painted[i] end end
    end
    -- The sentence that stands out on the display, "none", or what is wrong:
    -- the page's other text is dimmed (with Only ahead, the text after it), or
    -- only this one is marked.
    local function look()
        local page, dimmed, rows = shown[1].page, 0, {}
        for i, p in ipairs(POINTS) do
            local it, row = shown[i], rows[p.row] or {points = 0, clear = 0, marked = 0}
            rows[p.row] = row
            if it.page ~= page then return "parts of pages " .. page .. " and " .. it.page end
            if it.look == "dim" then dimmed = dimmed + 1
            elseif it.look ~= "" and it.look ~= "mark" then return "a page painted twice: " .. it.look end
            if p.inside then
                row.points = row.points + 1
                if it.look == "" then row.clear = row.clear + 1 end
                if it.look == "mark" then row.marked = row.marked + 1 end
            elseif it.look == "mark" then
                return "a mark beside the text"
            end
        end
        local found
        if s.settings.aligned_focus_mode == "ahead" and dimmed > 0 then
            for i, p in ipairs(POINTS) do if p.inside and shown[i].look == "" then found = p.row end end
            for i, p in ipairs(POINTS) do
                local after = p.row > (found or -1)
                    or (p.row == found and p.y >= LINE.y + LINE.step * p.row and p.x >= LINE.x + LINE.w)
                if (shown[i].look == "dim") ~= after then return "dimmed before the end or not after it" end
            end
            local cue = s:cuesOn(page)[(found or 99) + 1]
            return cue and cue.id or "an empty line"
        end
        for row = 0, #rows do
            local r = rows[row]
            local whole = dimmed > 0 and r.clear == r.points
            if whole or r.marked > 0 then
                if found then return "several lines" end
                found = row
            elseif dimmed > 0 and r.clear > 0 then
                return "a part of a line"
            end
        end
        if not found then return dimmed > 0 and "only dimmed text" or "none" end
        if dimmed > 0 and dimmed ~= #POINTS - rows[found].points then return "text left undimmed" end
        local cue = s:cuesOn(page)[found + 1]
        return cue and cue.id or "an empty line"
    end
    function s:shownHighlight() seen = seen or look(); return seen end
    function s:shownPage() return shown[1].page end
    -- One frame: the page is painted if something asked for it, then refreshed.
    function s:showPage()
        local due, regions = self.page_due, self.regions
        self.page_due, self.regions = nil, {}
        if due then self:paintPage() end
        for _, r in ipairs(regions) do self:showRegion(r) end
    end
    -- For each stream: how long after its audio began the display showed the
    -- sentence heard (`lit`), and the longest it did not after that (`dark`).
    function s:watchHighlight()
        local st = s.engine._sim_stream
        if not (st and s.engine.is_playing and not s.engine.is_paused) then return end
        -- The reading position on disk by the end of the frame it began in.
        st.on_disk = st.on_disk or self.position_on_disk or "nothing"
        -- When the player on the display first said that it plays.
        if self.play_shown == "pause" then st.said = st.said or W.now() - st.spawned_at end
        local pos, heard = st.heard_to or st.start, nil
        for _, e in ipairs(book.by_path[st.file].timing) do
            if pos >= e.start_time then heard = e.id end
        end
        if self:shownHighlight() == heard then
            st.lit = st.lit or W.now() - st.spawned_at
            st.wrong_since = nil
        elseif st.lit then
            st.wrong_since = st.wrong_since or W.now()
            st.dark = math.max(st.dark, W.now() - st.wrong_since + 0.01)
        end
    end
    if not S.keep_button_dialog then -- on stock's UIManager the display is the test's
        function s:frame()
            self:showPlay()
            self:showPage()
            self:watchHighlight()
        end
        local run = s.run
        function s:run(seconds)
            for _ = 1, math.floor(seconds / 0.01 + 0.5) do
                run(self, 0.01)
                self:frame()
            end
        end
    end
    -- Seconds into its chapter of the position heard, and the chapter's
    -- length, from the book's own cues. In each audio file a chapter runs from
    -- its first cue to the next chapter's, or to its own last one's end.
    function s:heardInChapter()
        local pos, cue = self:heard()
        local length, at, from = 0, nil, nil
        for i, e in ipairs(timing) do
            local before, after = timing[i - 1], timing[i + 1]
            if not before or before.text_doc ~= e.text_doc or before.audio_path ~= e.audio_path then from = e.start_time end
            if e.text_doc == cue.text_doc then
                if e == cue then at = length + math.max(0, pos - from) end
                if not after or after.audio_path ~= e.audio_path then
                    length = length + e.end_time - from
                elseif after.text_doc ~= e.text_doc then
                    length = length + after.start_time - from
                end
            end
        end
        return at, length
    end

    -- The player: the real one, without the drawing.
    s.bars = {}
    s.Player = {new = function(_, o)
        o = Player:new(o)
        o.paintTo = noop
        o.show = function(self)
            s:note("player shown")
            s.play_due = true
            -- The one row's buttons are where its paint puts them.
            if form == "one row" then
                for i, button in ipairs{self._mini_play_pause, self._mini_back, self._mini_forward} do
                    button.dimen = package.loaded["ui/geometry"]:new{x = 60 * i, y = self:_miniBarY() + 10, w = 24, h = 24}
                end
            end
            return Player.show(self)
        end
        o.hide = function(self) s:note("player hidden"); return Player.hide(self) end
        o.setLoadingText = function(self, text, ...)
            if text ~= self._loading_text then s:note(text and "player says: " .. text or "player text cleared") end
            Player.setLoadingText(self, text, ...)
        end
        s.bars[#s.bars + 1] = o
        return o
    end}

    -- Log the engine and the highlight.
    engine.load = function(self, path, ...)
        s:note("audio file loaded: " .. path)
        return W.MediaEngine.load(self, path, ...)
    end
    local stream, seek = engine._playFfmpegPipe, engine.seek
    engine._playFfmpegPipe = function(self, ...)
        s.steps = {}
        local ok = W.MediaEngine._playFfmpegPipe(self, ...)
        s.steps = nil
        return ok
    end
    engine._spawnPulseWorker = function(self, command, gen)
        if not W.MediaEngine._spawnPulseWorker(self, command, gen) then return false end
        local process = s.processes[self.audio_pid]
        -- The stream is the one its command asks for.
        command = process.command
        local before, _, file, after = command:match('^%("/invented/bin/ffmpeg" (.-)%-i (")([^"]+)"(.*)$')
        local from = tonumber(before:match("%-ss ([%d.]+) ") or 0)
        s:note(string.format("audio starts: %s at %.3f", file, from))
        local clock, errors = self._pulse_clock, self._pulse_error_file
        assert(after:find("|| echo decoder > " .. errors .. ")", 1, true)
            and after:find("|| echo headphones > " .. errors .. ")", 1, true), "how the command says what failed")
        assert(after:find(" 2>" .. clock.path .. " ", 1, true),
            "the command writes the clock the app reads")
        -- The rest of it, as it is today: a longer buffer would be heard late.
        local sound = "/usr/bin/paplay %-%-verbose %-%-latency%-msec=100 %-%-server=unix:/run/pulse/native "
            .. "%-%-device=\"?([%w_.]+)\"? %-%-raw %-%-format=s16le %-%-rate=44100 %-%-channels=2 "
        local output = after:match(sound)
        assert(after:find(" -ar 44100 -ac 2 -f s16le - ", 1, true) and output, "the sound asked for: " .. after)
        stream(self, gen)
        local st = s.streams[#s.streams]
        st.file, st.start, st.process, st.steps, st.dark = file, from, process, table.concat(s.steps, ", "), 0
        st.output, st.speed = output, 1
        for factor in after:gmatch("atempo=([%d.]+)") do st.speed = st.speed * tonumber(factor) end
        st.volume = tonumber(after:match("volume=([%d.]+)") or 1)
        -- The app's own clock, on this stream's file.
        clock.path = st.clock
        self._pulse_clock, self._pulse_error_file = clock, W.tmp .. "/failure"
        return true
    end
    -- What the app would stop after a crash: the last audio process it noted.
    function s:notedProcess()
        local f = io.open(W.MediaEngine.PULSE_WORKER_FILE)
        local pid = f and tonumber(f:read("*l"))
        if f then f:close() end
        return s.processes[pid]
    end
    -- The running command ends: with a word for what failed, as the command
    -- writes it, or only with an exit status (a number).
    function s:audioFails(what)
        local process = engine._sim_stream.process
        if type(what) == "number" then
            process.status = what * 256
        else
            local f = assert(io.open(engine._pulse_error_file, "w"))
            f:write(what, "\n")
            f:close()
        end
        process.ended = true
    end
    -- The headphones' own volume: the app's own code, with its files in W.tmp.
    engine._newDeviceVolume = function(self, sink)
        local dv = W.MediaEngine._newDeviceVolume(self, sink)
        dv.TMP = W.tmp
        return dv
    end
    engine.seek = function(self, to, ...)
        s:note(string.format("seek to %.3f", to))
        return seek(self, to, ...)
    end
    -- The real highlight manager: what it shows is in s:shownHighlight().
    local ui = app.ui
    ui.dialog = ui.dialog or {}
    ui.view = ui.view or {}
    ui.view.view_mode = "page"
    ui.view.footer_visible = false
    function ui.view:registerViewModule(_, module) modules[#modules + 1] = module end
    ui.rolling.current_header_height = 0
    -- The line of a cue on the page shown: the page's cues from the top down.
    function s:cuesOn(page)
        local cues = {}
        for _, e in ipairs(timing) do
            if page >= e.page and page <= (e.page_to or e.page) then cues[#cues + 1] = e end
        end
        return cues
    end
    -- `settles`: seconds after the app turned to it before its lines are known.
    function s:lineOf(id)
        if self.turned_at and W.now() < self.turned_at + (self.settles or 0) - 0.001 then return end
        for row, e in ipairs(self:cuesOn(self.page)) do
            if e.id == id then
                return {x = LINE.x, y = LINE.y + LINE.step * (row - 1), w = LINE.w, h = LINE.h}
            end
        end
    end
    doc.clearSelection = noop
    doc.getScreenBoxesFromPositions = function(_, a, b)
        local e = cueAt(a)
        local line = s:lineOf(e.id)
        -- A place alone is its first word. A sentence, from its beginning to
        -- its last letter, is the whole line.
        if a == b then return {line and {x = line.x, y = line.y, w = 60, h = line.h}} end
        if a ~= place[e] or b ~= a .. "/text()." .. #S.sentence(e.id) then
            s.strange[#s.strange + 1] = "the boxes from " .. a .. " to " .. b
        end
        return {line}
    end
    local hm = HighlightManager:new{ui = ui, plugin = app, style = "underline"}
    hm.highlightSentence = function(self, cue, ...)
        local before = s.painted
        local ok = HighlightManager.highlightSentence(self, cue, ...)
        s.painted = ok and book.cueOf(cue).id or nil
        if ok and s.painted ~= before then s:note("highlight " .. s.painted) end
        return ok
    end
    hm.clearHighlights = function(self, ...)
        if s.painted then s:note("highlight removed") end
        s.painted = nil
        return HighlightManager.clearHighlights(self, ...)
    end
    s.hm, ms.highlight_manager = hm, hm

    -- What the listener and the reader have now.
    function s:events()
        local out = {}
        for i, e in ipairs(self.log) do out[i] = e.what end
        return out
    end
    function s:count(what)
        local n = 0
        for _, e in ipairs(self.log) do if e.what:find(what, 1, true) == 1 then n = n + 1 end end
        return n
    end
    -- asked_at: when the last thing happened that a start waited for, a tap or
    -- the worker's result.
    function s:play() self.asked_at = W.now(); app:startMediaPlayback() end
    -- A finger on the player's "play", "back" or "forward", in the form it
    -- has now, as the reader's screen hands it over.
    function s:tapPlayer(control, kind)
        local player = self.ms.playback_bar
        local x, y
        if player:isExpanded() then
            local at, r = player:getTallBar().dimen, player:getTallBar().L[control]
            x, y = at.x + r.x + math.floor(r.w / 2), at.y + r.y + math.floor(r.h / 2)
        elseif player._tiny then
            local layout = player:_cornerLayout()
            local at, w = layout.play_x, player._corner_button.width
            for _, seg in ipairs(layout.segs) do if seg.id == control then at, w = seg.x, seg.w end end
            x, y = player.dimen.x + at + math.floor(w / 2), player.dimen.y + math.floor(player.dimen.h / 2)
        else
            local d = ({play = player._mini_play_pause, back = player._mini_back,
                forward = player._mini_forward})[control].dimen
            x, y = d.x + d.w / 2, d.y + d.h / 2
        end
        assert(player:handleEvent{handler = "onGesture", args = {{ges = kind or "tap", pos = {x = x, y = y}}}},
            "the player takes the tap on " .. control)
    end
    function s:playTap() self.asked_at = W.now(); return self:tapPlayer("play") end
    function s:cancelNotice() app._audiobook_start_notice.buttons[1][1].callback() end
    function s:loadingText() local bar = self.ms.playback_bar; return bar and bar._loading_text end
    function s:timerErrors() return W.timerErrors() end
    -- Whole-display refreshes asked for since the last mark ("full" only).
    function s:fulls()
        local n = 0
        for _, r in ipairs(self.refreshes) do
            local mode = type(r.mode) == "function" and "function" or r.mode
            if mode == "full" or mode == "flashui" or mode == "flashpartial" then n = n + 1 end
        end
        return n
    end
    -- The book as a real file, in the layout of the ones Storyteller makes.
    if opts.on_disk then
        s.archive = path
        local files = {{"mimetype", "application/epub+zip"}, {"META-INF/container.xml",
            '<container><rootfiles><rootfile full-path="OPS/content.opf"/></rootfiles></container>'}}
        local items, refs, points = {}, {}, {}
        local function spelled(where, name)
            local spell = opts.spell and opts.spell[where]
            return spell and spell(name:sub(5)) or name:sub(5)
        end
        for i, name in ipairs(spine_paths) do
            local pars, text = {}, {}
            for _, e in ipairs(spans[i]) do
                pars[#pars + 1] = string.format('<par id="p%d"><text src="../%s#%s"/><audio src="../audio/%s"'
                    .. ' clipBegin="%.3fs" clipEnd="%.3fs"/></par>', #pars, spelled("text", name), e.fragment_id, base(e.audio_path),
                    e.start_time, e.end_time)
                text[#text + 1] = string.format('<span id="%s">%s</span>', e.fragment_id, S.sentence(e.id))
            end
            local id = "c" .. i
            files[#files + 1] = {name, "<html><body><p>" .. table.concat(text, " ") .. "</p></body></html>"}
            files[#files + 1] = {"OPS/smil/" .. id .. ".smil", "<smil><body><seq>" .. table.concat(pars) .. "</seq></body></smil>"}
            items[#items + 1] = string.format('<item id="%s" href="%s" media-overlay="o%s"'
                .. ' media-type="application/xhtml+xml"/><item id="o%s" href="smil/%s.smil" media-type="application/smil+xml"/>',
                id, spelled("opf", name), id, id, id)
            refs[#refs + 1] = '<itemref idref="' .. id .. '"/>'
            points[#points + 1] = string.format('<navPoint id="n%d"><navLabel><text>%s</text></navLabel>'
                .. '<content src="%s"/></navPoint>', i, titles[name] or titles[base(name)], spelled("toc", name))
        end
        files[#files + 1] = {"OPS/content.opf", "<package><manifest>" .. table.concat(items)
            .. '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/></manifest><spine toc="ncx">'
            .. table.concat(refs) .. "</spine></package>"}
        files[#files + 1] = {"OPS/toc.ncx", "<ncx><navMap>" .. table.concat(points) .. "</navMap></ncx>"}
        for i = 1, 2 do files[#files + 1] = {"OPS/audio/" .. base(book.parts[i].path), "invented sound " .. i} end
        Machine.zip(path, files)
    end
    s:paintPage()
    s:showRegion("all")
    if opts.buttons then app:_ensureBtMediaControl(); s:mark() end
    return s
end

-- Compare the log with the expected steps, in order.
function S.expect(s, want, what)
    local got = s:events()
    if table.concat(got, "\n") ~= table.concat(want, "\n") then
        error((what or "events") .. ":\n    got:\n      " .. table.concat(got, "\n      ")
            .. "\n    want:\n      " .. table.concat(want, "\n      "), 2)
    end
end

return S
