--[[
AI sides: the space beside the Sleep screen's book cover, painted by an image
service that the reader set up with an API key of their own.

2-sleep-screen-crop.lua loads this file, offers AI sides in Around the cover and
draws the real cover over the painted picture. FernSleepCovers.lua then keeps the
finished Sleep screen as for any other fill. Without this file, or until a cover
has its picture, Blurred cover shows.

  Sides.stamp(file, cover)       the picture in use, as text, for the key of a
                                 prepared cover. Memory only: sleep asks for it
  Sides.picture(ui, file, W, H)  that picture as a new bitmap. At sleep only
                                 when no prepared cover is ready
  Sides.sleep()                  the Kobo goes to sleep: end the work under way
  the rest                       the Sleep screen cover and AI setup pages

AI whole cover is the second kind: the service redraws the complete cover to fill the
screen, and its picture shows as it is. All here holds for both, but each kind has its
own pictures, counts and instructions for a cover (Crop.whole() tells the kind in use).

A service may refuse a cover for what it shows. AI sides then tries once more with the
middle of the cover hidden, which the real cover on top hides again (`hidden` below).
A cover refused as a whole shows its AI sides instead (kindFor).

Each picture costs money, so one is asked for once and Fern never deletes it:
fern-ai-sides/ in KOReader's data folder holds the last two of each kind for each
cover, also for covers no book has anymore, and state.lua what is known about them.
A cover is told by its looks, not by its file's name or date: a coarse look in color, then
a fine one that tells the volumes of a series apart.

The work runs in a child process, one at a time: after IDLE seconds without a
touch, by the rules of FernSleepCovers.lua, and only while Wi-Fi is connected.
Nothing here turns Wi-Fi on or holds off sleep. A touch ends a child that still
prepares, but not one whose request is under way. Sleep, Exit and Wi-Fi off end
both. The answer is saved as it comes, and another child looks at it when the Kobo
is idle again: a picture that moved the cover is never used.

With Check the result on, a model then looks at the finished Sleep screen. The
picture is in use meanwhile. If its sides don't fit, it is painted again with the
problem in the instructions: once, or until it fits, PICTURES at most.

By itself for the open or last book, for books downloaded in the last days, and for a
book whose cover changed after it had AI sides. No other book. A download that was
not opened since costs nothing: Fern only looks whether its cover has a picture.

The API key has a file of its own. It never goes into a log or a message.
]]
local BB = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local Device = require("device")
local FFIUtil = require("ffi/util")
local UIManager = require("ui/uimanager")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local time = require("ui/time")
local _ = require("gettext")
local C = ffi.C
local abs, ceil, floor, max, min = math.abs, math.ceil, math.floor, math.max, math.min

local IDLE, BUSY, STEP, WATCH = 10, 15, 2, 1 -- seconds, as in FernSleepCovers.lua
local RECENT = 7 * 24 * 3600 -- a download this new, once opened, gets its sides by itself
local DAY = 24 * 3600
local REQUEST = 180 -- the longest one request may take
local RUN = 420 -- the longest a child may take
local FREE = 500 * 1024 * 1024 -- with less free storage than this none is asked for
local CUTS = 3 -- requests for one cover that came to nothing until the reader asks again, or checks of one picture
local PICTURES = 5 -- what one cover may cost until then, with those requests
local TRIES = 2 -- a cover that ends the child this often is left alone
local AWAY = { 300, 600, 1200, 2400, 3600 } -- seconds, after each try in a row that found no way to the service
local WAIT = { limited = 600, failed = 1800, full = 3600, broken = 8 * 3600 }
local MIN_BAR = 16 -- narrower bars, in pixels, are not worth a picture

local ADDRESS = "https://api.openai.com/v1"
local INSTRUCTIONS = "Extend this book cover so that it fills the whole picture. The middle is the finished cover: "
    .. "keep it exactly as it is, in the same place and at the same size. Repaint only the blurred strips beside it. "
    .. "Continue what touches the cover's edge: the same background, light, colors, texture and art style, with lines "
    .. "and shapes running on naturally, so that no seam shows. If the edge is plain, keep the strip plain. Add no "
    .. "text, letters, logos, labels, frames, people or new objects."

-- What the checking model is asked. The words found every spoiled picture and passed every good one of a trial.
local JUDGE = "This is a book cover on a screen. The middle, from %.1f%% to %.1f%% of the %s, is the original cover. "
    .. "Only the two strips %s it were painted to extend it. Judge only the strips and where they meet the cover. "
    .. "Problems are: a visible seam or a jump in color, lines or shapes; a doubled border or repeated detail beside "
    .. "the seam; text, logos or objects that the painter added; a style that doesn't match. Things already in the "
    .. "original cover are no problem, and small imperfections nobody would notice at a glance are fine."
-- For a cover whose middle is hidden, with the words for where the strips are. Shorter ones gave better seams there.
local HIDDEN_INSTRUCTIONS = "Extend this picture into the empty strips at the %s. Continue the same background, light, "
    .. "colors and style, with no visible seam. Keep the middle unchanged. Add no text or objects."
local HIDDEN_NOTE = " The middle is blurred on purpose: leave it as it is."
local SHARP = 0.155 -- how much of such a cover stays sharp at each edge that is painted against
local WHOLE_INSTRUCTIONS = "Redraw this book cover as one finished picture that fills the whole frame, edge to edge. Keep it "
    .. "recognizable as the same edition: the same title, author name and other words, spelled exactly the "
    .. "same and in the same lettering, the same characters and objects, the same colors, light and art "
    .. "style. The frame has another shape than the cover: don't stretch anything or cut it off. Let the "
    .. "scene and the background run on to the new edges, and place the words so that they sit well in the "
    .. "new shape. If the cover has a border, draw it once, around the whole picture; if it has none, add "
    .. "none. Add no other words, logos, people or objects."
local WHOLE_JUDGE = "The first picture is a book cover. The second is the same cover redrawn to fill a screen of another "
    .. "shape. Judge only the second, against the first. Problems are: a word, name or number that is "
    .. "misspelled, garbled, missing or added; a person or an important object that is missing, added or "
    .. "clearly different; stretched or cut-off words or figures; a border or frame that the first doesn't "
    .. "have; another style or other colors. A changed place or size of words and things, more background "
    .. "and small differences in detail are fine."
local CHECKER = "sol" -- the type of model that checks, where there is one and the reader chose none

pcall(ffi.cdef, "int chmod(const char *path, unsigned int mode);")

return function(Crop, Saved)

local Sides = {}
local dir = DataStorage:getDataDir() .. "/fern-ai-sides/"
local key_file = DataStorage:getSettingsDir() .. "/fern-ai-sides.key"

local function exists(path) return lfs.attributes(path, "mode") == "file" end

local function read(path)
    local file = io.open(path, "rb")
    if not file then return end
    local text = file:read("*a")
    file:close()
    return text
end

-- The old file or the whole new one, on storage before it gets its name.
local function write(path, text, private)
    local file = io.open(path .. ".new", "wb")
    if not file then return false end
    if private then pcall(function() C.chmod(path .. ".new", 384) end) end -- 0600
    local ok = file:write(text) and file:flush() and FFIUtil.fsyncOpenedFile(file) ~= false
    ok = file:close() and ok
    if ok and os.rename(path .. ".new", path) then
        FFIUtil.fsyncDirectory(path)
        return true
    end
    os.remove(path .. ".new")
    return false
end

-- ── What is known ───────────────────────────────────────────────────────
-- books: file → { mark, id, sure, had, redo, old, none, early }. `mark` tells the cover's
--   file, `id` the cover. `sure`: told by its fine look, which earlier versions didn't know. whole: the same for AI whole cover. `had`: it got sides or a refusal once, so a new cover
--   (`redo`) is made too, wherever the book is; `old` is the cover before.
-- covers: id → { look, ratio, frame, whole, slot, n, a, b, answer, again, moved, stopped, used,
--   made, round, check, problem, unsure, odd, later }. `slot` names the file in use, <id>.a or
--   <id>.b; `a` and `b` hold their sizes. `made` counts the pictures since the reader
--   last asked, and `round` is the slot they go to. `check`: the picture waits for its
--   check. `problem`: what the check found, so it
--   is painted again. `hidden`: it was refused, so only a cover with a hidden middle is sent. `unsure`: the slot of a picture that may not fit.
--   `odd`: how often the service turned the request down without a reason Fern knows, `later` when to try again.
-- <id>.look: the cover's fine look. A cover noted by an earlier version gets it when it is seen again.
-- <id>.sent, written by the child: the requests for the next picture that brought no
--   answer, the pictures that came, the slot of the last one once it is there, how often its
--   check was tried, and after a + the requests for the pictures before that brought none.
-- service: { at, list, bad, dropped, using, wanted }: the models, and what they refused;
--   for the check { judges, blind, api, judging, judge_wanted, nocheck }.
-- problem, fails, next: what is wrong, the failures in a row, when to try again.
-- check_next: when to try a check again, `check_away` after one that found no way there.
-- away: how many tries in a row, for a picture or a check, found no way to the service.
local state
do
    local ok, saved = pcall(dofile, dir .. "state.lua")
    state = ok and type(saved) == "table" and saved or {}
    for _i, name in ipairs{ "books", "whole", "covers" } do
        if type(state[name]) ~= "table" then state[name] = {} end
    end
end

local function remember()
    require("util").makePath(dir)
    local saved = write(dir .. "state.lua", "return " .. require("dump")(state) .. "\n")
    if not saved then logger.warn("AI sides: could not save what is known") end
    return saved
end

local function changed()
    state.rev = (state.rev or 0) + 1
    local saved = remember()
    Saved.soon()
    return saved
end

local function tell()
    if Sides.listener then pcall(Sides.listener) end
end

-- What a cover's file and the screen make of it.
local function markOf(cover)
    local values = { cover, min(Device.screen:getWidth(), Device.screen:getHeight()),
        max(Device.screen:getWidth(), Device.screen:getHeight()) }
    for _i, name in ipairs{ "screensaver_stretch_images", "screensaver_stretch_limit_percentage",
            "screensaver_rotate_auto_for_best_fit" } do
        values[#values + 1] = tostring(G_reader_settings:readSetting(name))
    end
    return table.concat(values, "\n")
end

-- The books of one kind of picture; without `whole`, of the kind in use.
local function books(whole)
    if whole == nil then whole = Crop.whole() end
    return whole and state.whole or state.books
end

-- The kind of picture a book shows: the one in use, but AI sides for a cover that was refused as a whole.
local function kindFor(file, mark)
    if not Crop.whole() then return false end
    local book = file and state.whole[file]
    local one = book and book.mark == mark and state.covers[book.id]
    return not (one and one.stopped == "refused" and not one.slot)
end

-- A cover refused before Fern could hide its middle: that try is still to come.
local function reopened(one)
    return one and one.stopped == "refused" and not (one.hidden or one.slot or one.whole) or false
end

-- A cover the service turned down for no clear reason is not asked for again at once.
local function waits(one)
    local left = (one.later or 0) - os.time()
    return left > 0 and left <= DAY
end

local function known(file, mark)
    local book = file and books(kindFor(file, mark))[file]
    if book and book.mark == mark then return state.covers[book.id], book end
end

function Sides.stamp(file, cover)
    if not cover then return tostring(state.rev or 0) end
    local one, book = known(file, markOf(cover))
    return one and one.slot and table.concat({ book.id, one.slot, one.n }, ".") or "0"
end

local function lastFile()
    local file = G_reader_settings:readSetting("lastfile")
    if file and not require("document/documentregistry"):isImageFile(file) then return file end
end

local function lookUp(ui, file)
    local cover, path = Saved.cover(ui, file)
    if cover then return markOf(cover), path end
end

-- Also returns whether it is a whole cover. False when there is a picture that can't be read.
function Sides.picture(ui, file, W, H)
    file = file or lastFile()
    local mark = file and lookUp(ui, file)
    local one, book = known(file, mark)
    if not (one and one.slot) then return end
    local RenderImage = require("ui/renderimage")
    local bb = RenderImage:renderImageFile(dir .. book.id .. "." .. one.slot, false, W, H)
    if bb and (bb:getWidth() ~= W or bb:getHeight() ~= H) then
        bb = RenderImage:scaleBlitBuffer(bb, W, H, true)
    end
    return bb or false, kindFor(file, mark)
end

-- ── The choices ─────────────────────────────────────────────────────────

local function hasKey() return (lfs.attributes(key_file, "size") or 0) > 0 end
Sides.hasKey = hasKey

-- Another service or key: nothing learned about the last one holds.
local era = 0
local function newService()
    era = era + 1
    state.service, state.problem, state.fails, state.next, state.worked, state.last = nil, nil, nil, nil, nil, nil
    state.check_next, state.check_away, state.away = nil, nil, nil
    remember()
end

-- Nothing, or why it is not saved.
function Sides.setKey(text)
    text = (text or ""):match("^%s*(.-)%s*$")
    if text:find("[%s%c]") then return _("An API key has no spaces.") end
    if text == "" then
        os.remove(key_file)
    elseif not write(key_file, text, true) then
        return _("The API key could not be saved.")
    end
    newService()
    if text ~= "" then Sides.try() end
end

local function isLocal(host)
    host = host:lower()
    local a, b = host:match("^(%d+)%.(%d+)%.%d+%.%d+$")
    a, b = tonumber(a), tonumber(b)
    if a then return a == 127 or a == 10 or a == 192 and b == 168 or a == 172 and b >= 16 and b <= 31 end
    return host == "localhost" or not host:find(".", 1, true) or host:sub(-6) == ".local"
end

-- The parts of an address: HTTPS, or a plain one inside the home network.
local function endpoint(address)
    local scheme, host, port, path = address:match("^(%a+)://([%w.%-]+):?(%d*)(.*)$")
    if not scheme or path ~= "" and not path:find("^[/?]") or address:find("[%s%c#]") then return end
    scheme = scheme:lower()
    if scheme ~= "https" and not (scheme == "http" and isLocal(host)) then return end
    if path:sub(1, 1) ~= "/" then path = "/" .. path end
    return { scheme = scheme, host = host, port = tonumber(port) or scheme == "https" and 443 or 80, path = path }
end

function Sides.address() return G_reader_settings:readSetting("fern_ai_sides_address") or ADDRESS end

function Sides.setAddress(text)
    text = (text or ""):gsub("%s+", ""):gsub("/+$", "")
    if text == "" then text = ADDRESS end
    local url = endpoint(text)
    if not url or text:find("?", 1, true) then
        return _("The address has to start with https://. Only one in your own network may start with http://.")
    end
    if text == Sides.address() then return end
    if text == ADDRESS then G_reader_settings:delSetting("fern_ai_sides_address")
    else G_reader_settings:saveSetting("fern_ai_sides_address", text) end
    newService()
    if hasKey() then Sides.try() end
end

Sides.QUALITIES = { { "low", _("Low") }, { "medium", _("Medium") }, { "high", _("High") } }
function Sides.quality()
    local value = G_reader_settings:readSetting("fern_ai_sides_quality")
    return (value == "low" or value == "high") and value or "medium"
end
function Sides.setQuality(value) G_reader_settings:saveSetting("fern_ai_sides_quality", value) end

-- Each kind of picture has its own.
local function instructionsKey() return Crop.whole() and "fern_ai_whole_instructions" or "fern_ai_sides_instructions" end
function Sides.defaultInstructions() return Crop.whole() and WHOLE_INSTRUCTIONS or INSTRUCTIONS end
function Sides.instructions() return G_reader_settings:readSetting(instructionsKey()) or Sides.defaultInstructions() end

-- What goes with a request. `side`: the strips are left and right.
local function promptFor(whole, hidden, side)
    local own = G_reader_settings:readSetting(whole and "fern_ai_whole_instructions" or "fern_ai_sides_instructions")
    if whole then return own or WHOLE_INSTRUCTIONS end
    if not hidden then return own or INSTRUCTIONS end
    return own and own .. HIDDEN_NOTE or HIDDEN_INSTRUCTIONS:format(side and "left and right" or "top and bottom")
end

function Sides.ownInstructions() return Sides.instructions() ~= Sides.defaultInstructions() end
function Sides.setInstructions(text)
    text = (text or ""):match("^%s*(.-)%s*$")
    if text == "" or text == Sides.defaultInstructions() then G_reader_settings:delSetting(instructionsKey())
    else G_reader_settings:saveSetting(instructionsKey(), text) end
end

Sides.CHECKS = { { "off", _("Off") }, { "once", _("Once") }, { "loop", _("Until it fits") } }
function Sides.check()
    local value = G_reader_settings:readSetting("fern_ai_sides_check")
    return (value == "off" or value == "loop") and value or "once"
end
function Sides.setCheck(value) G_reader_settings:saveSetting("fern_ai_sides_check", value) end

-- ── Models ──────────────────────────────────────────────────────────────
-- No model is named here. The service's own list says which there are, and each id
-- is read as family, version and type.

local function newer(a, b)
    for i = 1, max(#a, #b) do
        local x, y = a[i] or -1, b[i] or -1
        if x ~= y then return x > y end
    end
end

local function byVersion(a, b)
    local first = newer(a.version, b.version)
    if first ~= nil then return first end
    if a.dated ~= b.dated then return b.dated end
    if a.created ~= b.created then return a.created > b.created end
    return a.id < b.id
end

local function numbers(version)
    local parts = {}
    for number in version:gmatch("%d+") do parts[#parts + 1] = tonumber(number) end
    return parts
end

-- The image models of a service's list, the newest first: { id, type, version }.
function Sides.models(entries)
    local ids, list = {}, {}
    for _i, entry in ipairs(entries) do
        local id = type(entry) == "table" and (entry.id or entry.name) or entry
        if type(id) == "string" and id:lower():find("image", 1, true) and not id:find("[%c%s]") then
            ids[id] = type(entry) == "table" and tonumber(entry.created) or 0
        end
    end
    for id, created in pairs(ids) do
        local plain = id:gsub("%-%d%d%d%d%-?%d%d%-?%d%d$", "")
        if plain == id or not ids[plain] then
            local family, version, kind = plain:match("^(.-)%-v?(%d[%d.]*)%-(.+)$")
            if not family then family, version = plain:match("^(.-)%-v?(%d[%d.]*)$") end
            local parts = {}
            if family and family:lower():find("image", 1, true) then
                parts = numbers(version)
                kind = kind and kind:lower() or "standard"
            else
                kind = plain -- not of that form: a type of its own
            end
            list[#list + 1] = { id = id, type = kind, version = parts, dated = plain ~= id, created = created }
        end
    end
    table.sort(list, byVersion)
    return list
end

-- The models that may look at a picture and answer in words, the newest first. Only ids
-- of family, version and a type of one word. Whether one can see shows when it is asked.
local OTHER_WORK = { "image", "audio", "live", "realtime", "search", "transcribe", "tts", "embed", "moderation" }
function Sides.judges(entries)
    local list, seen = {}, {}
    for _i, entry in ipairs(entries) do
        local id = type(entry) == "table" and (entry.id or entry.name) or entry
        local version, kind
        if type(id) == "string" and not id:find("[%c%s]") then version, kind = id:match("^.-%-v?(%d[%d.]*)%-(%a+)$") end
        for _j, word in ipairs(OTHER_WORK) do
            if kind and id:lower():find(word, 1, true) then kind = nil end
        end
        if kind and not seen[id] then
            seen[id] = true
            list[#list + 1] = { id = id, type = kind:lower(), version = numbers(version), dated = false,
                created = type(entry) == "table" and tonumber(entry.created) or 0 }
        end
    end
    table.sort(list, byVersion)
    return list
end

local function typeName(kind)
    if kind == "standard" then return _("Standard") end
    kind = kind:gsub("[-_]+", " ")
    return kind:sub(1, 1):upper() .. kind:sub(2)
end

function Sides.type() return G_reader_settings:readSetting("fern_ai_sides_type") or "auto" end
function Sides.setType(kind) G_reader_settings:saveSetting("fern_ai_sides_type", kind) end

-- Automatic, the types there are, and the chosen one even while it is gone.
local function typesOf(list, chosen)
    local choices, seen = { { "auto", _("Automatic") } }, { auto = true }
    local function add(kind)
        if not seen[kind] then
            seen[kind] = true
            choices[#choices + 1] = { kind, typeName(kind) }
        end
    end
    for _i, model in ipairs(list or {}) do add(model.type) end
    add(chosen)
    return choices
end
function Sides.types() return typesOf(state.service and state.service.list, Sides.type()) end

-- The type in use, when it is not the chosen one.
local function insteadOf(chosen, using, wanted)
    return using and chosen ~= "auto" and using ~= chosen and wanted == chosen and typeName(using) or nil
end
function Sides.instead()
    local service = state.service or {}
    return insteadOf(Sides.type(), service.using, service.wanted)
end

-- The same for the model that checks.
function Sides.checker()
    local chosen = G_reader_settings:readSetting("fern_ai_sides_checker")
    if chosen then return chosen end
    for _i, model in ipairs(state.service and state.service.judges or {}) do
        if model.type == CHECKER then return CHECKER end
    end
    return "auto"
end
function Sides.setChecker(kind) G_reader_settings:saveSetting("fern_ai_sides_checker", kind) end
function Sides.checkers() return typesOf(state.service and state.service.judges, Sides.checker()) end
function Sides.checkerInstead()
    local service = state.service or {}
    return insteadOf(Sides.checker(), service.judging, service.judge_wanted)
end

-- The newest model of the wanted type that works, else the newest of any.
local function pick(list, bad, wanted)
    local other
    for _i, model in ipairs(list) do
        if not bad[model.id] then
            if model.type == wanted then return model end
            other = other or model
        end
    end
    return other
end

-- ── The service ─────────────────────────────────────────────────────────

-- As in StorytellerHomeTransport.lua: LuaSec checks the chain, not the name.
local function certificateMatches(connection, host)
    local certificate = connection:getpeercertificate()
    local extensions = certificate and certificate:extensions()
    local names = extensions and extensions["2.5.29.17"]
    if not names then return false end
    host = host:lower()
    for _i, ip in ipairs(names.iPAddress or {}) do
        if ip == host then return true end
    end
    if host:match("^%d+%.%d+%.%d+%.%d+$") then return false end
    local parent = host:match("^[^.]+%.(.+)$")
    for _i, name in ipairs(names.dNSName or {}) do
        name = name:lower()
        if name == host or parent and name == "*." .. parent then return true end
    end
    return false
end

-- One request, in a child: the status and the body, or nil and whether the service
-- was reached at all. Another certificate, as of a Wi-Fi sign-in page, is not the
-- service. A redirect is an answer like any other and never followed. `before` is called
-- once the service is there and nothing was sent; nothing is if it says no ("unsaved").
-- With `probe` nothing is sent at all: this only tells whether the service is there.
function Sides.request(ask)
    local http, socket, ltn12 = require("socket.http"), require("socket"), require("ltn12")
    local url = endpoint(ask.url)
    if not url then return nil, true end
    local create, reached, unsaved
    if url.scheme == "https" then
        local https = require("ssl.https")
        https.TIMEOUT = 20
        local open = https.tcp{ protocol = "any", verify = "peer", cafile = "data/ca-bundle.crt",
            options = { "all", "no_sslv2", "no_sslv3", "no_tlsv1", "no_tlsv1_1" } }
        create = function()
            local connection = open()
            local connect = connection.connect
            function connection:connect(host, port)
                local ok, err = connect(self, host, port)
                if not ok then return nil, err end
                if not certificateMatches(self, host) then
                    self:close()
                    return nil, "another certificate"
                end
                return ok
            end
            return connection
        end
    else
        create = socket.tcp
    end
    http.TIMEOUT = 20
    local started, connection, pieces, size = socket.gettime(), nil, {}, 0
    local ok, status, headers = pcall(function()
        connection = http.open(url.host, url.port, create)
        reached = true
        if ask.probe then return 0 end
        connection.c:settimeout(REQUEST)
        if ask.before and not ask.before() then
            unsaved = true
            error("not sent", 0)
        end
        local standard = url.port == (url.scheme == "https" and 443 or 80)
        local sent = { host = url.host .. (standard and "" or ":" .. url.port), connection = "close",
            accept = "*/*", ["accept-encoding"] = "identity", ["user-agent"] = "Fern",
            ["content-length"] = ask.body and #ask.body or nil, ["content-type"] = ask.type }
        for name, value in pairs(ask.headers or {}) do sent[name] = value end
        connection:sendrequestline(ask.body and "POST" or "GET", url.path)
        connection:sendheaders(sent)
        if ask.body then connection:sendbody(sent, ltn12.source.string(ask.body)) end
        local code, got = connection:receivestatusline(), nil
        while code == 100 do
            connection:receiveheaders()
            code = connection:receivestatusline()
        end
        if not code or code == 408 then return 408 end -- also LuaSocket's own word for no answer in time
        got = connection:receiveheaders()
        connection:receivebody(got, function(chunk, err)
            if not chunk then return err == nil and 1 or nil, err end
            size = size + #chunk
            if size > 48 * 1024 * 1024 or socket.gettime() - started > REQUEST then return nil, "too much" end
            pieces[#pieces + 1] = chunk
            return 1
        end)
        return code, got
    end)
    if connection then pcall(connection.close, connection) end
    if not ok then return nil, reached or false, unsaved and "unsaved" or nil end
    return status, table.concat(pieces), headers
end

local function decode(body)
    local ok, value = pcall(require("json").decode, body or "")
    return ok and type(value) == "table" and value or {}
end

-- The fields a service may not know. Each is left out once an answer names it.
local OPTIONAL = { "quality", "complexity", "output_format", "moderation" }

-- The codes and types, without what is between their words, that say a cover is refused.
local REFUSED = { moderationblocked = true, contentpolicyviolation = true, contentfilter = true, contentfiltered = true,
    contentmoderation = true, contentblocked = true, prohibitedcontent = true, imagesafety = true }

-- What an answer without a picture means: "refused" (this cover), "quota", "limited",
-- "key", "model" (with "words" when that is in doubt), "field" with its name, or "failed".
-- A sentence never makes a cover refused: the same words are said of a field, an account or a
-- fault, and then every book would seem refused.
function Sides.reason(status, body, sent)
    local value = decode(body)
    if type(value[1]) == "table" then value = value[1] end
    -- A page of HTML comes from something on the way, not from the service.
    local err = value.error or value.detail or value.message
        or not next(value) and not (body or ""):find("^%s*<") and body
    if type(err) == "table" and err[1] then err = err[1] end
    if type(err) ~= "table" then err = { message = err } end
    local function lower(value) return type(value) == "string" and value:lower() or "" end
    local code, kind, text = lower(err.code), lower(err.type), lower(err.message or err.msg)
    local field = lower(err.param or type(err.loc) == "table" and err.loc[#err.loc])
    if REFUSED[code:gsub("%A", "")] or REFUSED[kind:gsub("%A", "")] then return "refused" end
    if status == 402 or code == "insufficient_quota" or kind == "insufficient_quota" or code:find("billing", 1, true) then
        return "quota"
    end
    if status == 429 then return "limited" end
    if status == 401 then return "key" end
    if status < 400 or status >= 500 or status == 408 then return "failed" end
    local unread = status == 400 or status == 422 -- what was sent, not who sent it or where to
    for _i, name in ipairs(unread and sent and OPTIONAL or {}) do
        if sent[name] and (field == name or field == "" and text:find("%f[%w_]" .. name .. "%f[^%w_]")) then return "field", name end
    end
    if field == "model" or code:find("model", 1, true) then return "model" end
    -- Another model may cost another picture, so none is tried when it could be about the cover.
    if not (unread and (text:find("safety") or text:find("moderation") or text:find("polic") or text:find("flagged"))) then
        if text:find("model", 1, true) then return "model", unread and "words" or nil end
        if unread and (field == "size" or field == "image" or field == "mask") then return "model" end
    end
    return (status == 403 or status == 400 and text:find("api.?key")) and "key" or "failed"
end

local function multipart(fields, files)
    local mark = "fern" .. require("ffi/sha2").md5(files[1][2]):sub(1, 24)
    local parts = {}
    for _i, field in ipairs(fields) do
        parts[#parts + 1] = "--" .. mark .. '\r\nContent-Disposition: form-data; name="' .. field[1] .. '"\r\n\r\n'
            .. field[2] .. "\r\n"
    end
    for _i, file in ipairs(files) do
        parts[#parts + 1] = "--" .. mark .. '\r\nContent-Disposition: form-data; name="' .. file[1] .. '"; filename="'
            .. file[1] .. '.png"\r\nContent-Type: image/png\r\n\r\n'
        parts[#parts + 1] = file[2]
        parts[#parts + 1] = "\r\n"
    end
    parts[#parts + 1] = "--" .. mark .. "--\r\n"
    return table.concat(parts), "multipart/form-data; boundary=" .. mark
end

local function unbase64(text)
    text = text:gsub("[^%w+/=]", "")
    local ok, mime = pcall(require, "mime")
    if ok and mime.unb64 then
        local bytes, rest = mime.unb64(text)
        return (bytes or "") .. (mime.unb64(rest or "", nil) or "")
    end
    return require("ffi/sha2").base64_to_bin(text)
end

local function base64(bytes)
    local ok, mime = pcall(require, "mime")
    if ok and mime.b64 then return (mime.b64(bytes)) end
    return require("ffi/sha2").bin_to_base64(bytes)
end

-- The picture in an answer: usually inside it, else at an address it names, which
-- is asked for without the key.
local function pictureIn(body)
    local packed = body:match('"b64_json"%s*:%s*"([^"]+)"')
    if packed then return unbase64(packed) end
    local data = decode(body).data
    local address = type(data) == "table" and type(data[1]) == "table" and data[1].url
    if type(address) ~= "string" then return end
    local status, bytes = Sides.request{ url = address }
    return status == 200 and bytes or nil
end

-- What painting and checking share, in a child: `send` with the key, and `list` for the
-- models, which gives what went wrong or nothing.
local function session(ask, service)
    local s = { service = service or {} }
    local headers = { authorization = "Bearer " .. ask.key }
    -- A refused key is asked about twice.
    function s.send(request)
        request.headers = headers
        local status, body, got = Sides.request(request)
        if status == 401 or status == 403 and Sides.reason(status, body) == "key" then
            FFIUtil.sleep(2)
            status, body, got = Sides.request(request)
        end
        return status, body, got
    end
    function s.list(keep)
        s.listed = true
        local status, body = s.send{ url = ask.address .. "/models" }
        if not status then return body and "failed" or "offline" end
        if status ~= 200 then
            local why = Sides.reason(status, body)
            return (why == "model" or why == "refused") and "failed" or why
        end
        local value, old = decode(body), s.service
        local found = value.data or value.models or value
        s.service = { at = os.time(), list = Sides.models(found), judges = Sides.judges(found),
            bad = keep and old.bad or {}, dropped = keep and old.dropped or {}, using = old.using, wanted = old.wanted,
            blind = keep and old.blind or {}, api = keep and old.api or nil, nocheck = keep and old.nocheck or nil,
            judging = old.judging, judge_wanted = old.judge_wanted }
    end
    -- Whether the service is there: asked before a picture is made ready for it.
    function s.near() return s.listed or Sides.request{ url = ask.address .. "/models", probe = true } ~= nil end
    function s.old()
        local age = os.time() - (s.service.at or 0)
        return not s.service.list or age < 0 or age > DAY
    end
    return s
end

-- An error may come from a gateway that did not wait for a picture that was painted, so
-- the request counts unless the service clearly did nothing.
local function unpaid(status, headers)
    if status >= 500 then return status == 501 or status == 503 and headers and headers["retry-after"] ~= nil end
    return status ~= 408
end

-- One use of the service, in a child. `ask` holds the address, key, wanted type and,
-- for a picture, its fields and what makes its files; `about` is called before and after a request
-- that may cost money, and must have noted it before one is sent. Returns what came of
-- it ("works" for the list alone, "answer" with the picture, "unclear" for a request turned
-- down without a reason to act on), what was learned about the service, and the picture or
-- the seconds the service asks to wait.
function Sides.use(ask, service, about)
    local s = session(ask, service)
    if ask.check or s.old() then
        local why = s.list()
        if why then return why, s.service end
    end
    if ask.check then return pick(s.service.list, s.service.bad, ask.wanted) and "works" or "model", s.service end
    local files, size
    local doubted = {} -- models that only the words of an answer speak against
    local left_out = {} -- by model, the fields that an answer named; they were the reason once it goes without them
    for _i = 1, 24 do
        service = s.service
        local model = pick(service.list, service.bad, ask.wanted)
        if not model then
            if s.listed and next(doubted) then
                -- No model takes it, so the words were about this cover.
                for id in pairs(doubted) do service.bad[id] = nil end
                return "unclear", service
            end
            if s.listed then return "model", service end
            local why = s.list()
            if why then return why, s.service end
        else
            if not files then
                if not s.near() then return "offline", service end
                files, size = ask.files()
            end
            local dropped, named, sent = service.dropped[model.id] or {}, left_out[model.id] or {}, {}
            local fields = { { "model", model.id }, { "prompt", ask.prompt }, { "size", size } }
            for _j, name in ipairs(OPTIONAL) do
                if ask[name] and not dropped[name] and not named[name] then
                    fields[#fields + 1], sent[name] = { name, ask[name] }, true
                end
            end
            local body, kind = multipart(fields, files)
            local status, answer, got = s.send{ url = ask.address .. "/images/edits", body = body, type = kind,
                before = function() return about(true) end }
            if not status then return got == "unsaved" and "full" or answer and "failed" or "offline", service end
            if status == 200 then
                for name in pairs(named) do dropped[name], service.dropped[model.id] = true, dropped end
                local bytes = pictureIn(answer)
                service.using, service.wanted = model.type, ask.wanted
                return bytes and #bytes > 0 and "answer" or "failed", service, bytes
            end
            local why, name = Sides.reason(status, answer, sent)
            -- A refused one may have been painted first, so it stays counted.
            if why ~= "refused" and unpaid(status, got) then about(false) end
            if why == "field" then
                named[name] = true
                left_out[model.id] = named
            elseif why == "model" then
                service.bad[model.id], doubted[model.id] = true, name
                if not s.listed then
                    why = s.list(true)
                    if why then return why, s.service end
                end
            else
                if why == "failed" and (status == 400 or status == 422) then why = "unclear" end
                return why, service, why == "limited" and got and tonumber(got["retry-after"]) or nil
            end
        end
    end
    return "failed", s.service
end

-- ── The check ───────────────────────────────────────────────────────────

local ANSWER = { type = "object", properties = { problem = { type = "string" }, fits = { type = "boolean" } },
    required = { "problem", "fits" }, additionalProperties = false }

-- The two ways to ask a model about pictures: the path, the body, and the text of an answer.
local APIS = {
    responses = { path = "/responses", body = function(model, text, pictures)
        local content = { { type = "input_text", text = text } }
        for i, picture in ipairs(pictures) do content[i + 1] = { type = "input_image", image_url = picture } end
        return { model = model, input = { { role = "user", content = content } },
            text = { format = { type = "json_schema", name = "check", strict = true, schema = ANSWER } } }
    end, text = function(value)
        for _i, part in ipairs(value.output) do
            if part.type == "message" then
                for _j, piece in ipairs(part.content) do
                    if piece.text then return piece.text end
                end
            end
        end
    end },
    chat = { path = "/chat/completions", body = function(model, text, pictures)
        local content = { { type = "text", text = text } }
        for i, picture in ipairs(pictures) do content[i + 1] = { type = "image_url", image_url = { url = picture } } end
        return { model = model, messages = { { role = "user", content = content } },
            response_format = { type = "json_schema",
                json_schema = { name = "check", strict = true, schema = ANSWER } } }
    end, text = function(value) return value.choices[1].message.content end },
}

-- Whether a painted picture fits (`ask.pictures` makes what the model sees, with the question), in a child: "fits", "misfit" with the
-- problem, "unchecked" when the service has no way to tell, or "later" with why and the
-- seconds to wait. `before` is called before a request that costs money, as `about` above.
function Sides.judge(ask, service, before)
    local s = session(ask, service)
    if s.old() or not s.service.judges then
        local why = s.list()
        if why then return "later", s.service, why end
    end
    local pictures, question, tried = nil, nil, 0
    for _i = 1, 12 do
        service = s.service
        if service.nocheck then break end
        local api, model = service.api or "responses", tried < 4 and pick(service.judges, service.blind, ask.checker)
        local no_api = not model
        if model then
            if not pictures then
                if not s.near() then return "later", service, "offline" end
                pictures, question = ask.pictures()
                for i, jpeg in ipairs(pictures) do pictures[i] = "data:image/jpeg;base64," .. base64(jpeg) end
            end
            local way = APIS[api]
            local status, answer, got = s.send{ url = ask.address .. way.path, type = "application/json",
                body = require("json").encode(way.body(model.id, question, pictures)), before = before }
            if not status then
                return "later", service, got == "unsaved" and "full" or answer and "failed" or "offline"
            end
            if status == 200 then
                service.judging, service.judge_wanted = model.type, ask.checker
                local ok, text = pcall(way.text, decode(answer))
                local verdict = decode(ok and type(text) == "string" and text:match("{.*}") or "")
                if type(verdict.fits) ~= "boolean" then return "later", service, "failed" end
                local problem = type(verdict.problem) == "string" and verdict.problem:gsub("[%c%s]+", " ") or ""
                problem = require("util").fixUtf8(problem:sub(1, 400), ""):match("^%s*(.-)[%s.]*$")
                return verdict.fits and "fits" or "misfit", service,
                    problem ~= "" and problem or "it doesn't match the cover"
            end
            local why = Sides.reason(status, answer)
            if why == "refused" then return "unchecked", service end
            if why == "key" or why == "quota" or why == "limited" or status == 408 or status >= 500 and status ~= 501 then
                return "later", service, why, got and tonumber(got["retry-after"]) or nil
            end
            no_api = why == "failed" and (status == 404 or status == 405 or status == 501)
            if not no_api then
                -- Gone, or it can't look at pictures.
                tried, service.blind[model.id] = tried + 1, true
                if why == "model" and not s.listed then
                    why = s.list(true)
                    if why then return "later", s.service, why end
                end
            end
        end
        if no_api then
            if api == "responses" and #service.judges > 0 then service.api, service.blind, tried = "chat", {}, 0
            else service.nocheck = true end
        end
    end
    return "unchecked", s.service
end

-- ── The cover's looks ───────────────────────────────────────────────────

-- The mean color of cols × rows cells of a part of a bitmap, from up to `most`
-- points along each side of a cell. A point outside takes the nearest pixel.
local function sampler(bb)
    local w, h = bb:getWidth(), bb:getHeight()
    local copy = BB.new(w, h, BB.TYPE_BBRGB32)
    copy:blitFrom(bb, 0, 0, 0, 0, w, h)
    local px, stride = ffi.cast("const uint8_t*", copy.data), tonumber(copy.stride)
    local function cells(x, y, width, height, cols, rows, most)
        local out, at = ffi.new("float[?]", cols * rows * 3), 0
        local cw, ch = width / cols, height / rows
        local nx, ny = max(1, min(most, ceil(cw))), max(1, min(most, ceil(ch)))
        for row = 0, rows - 1 do
            for col = 0, cols - 1 do
                local r, g, b = 0, 0, 0
                for j = 0, ny - 1 do
                    local line = max(0, min(h - 1, floor(y + (row + (j + 0.5) / ny) * ch))) * stride
                    for i = 0, nx - 1 do
                        local p = line + max(0, min(w - 1, floor(x + (col + (i + 0.5) / nx) * cw))) * 4
                        r, g, b = r + px[p], g + px[p + 1], b + px[p + 2]
                    end
                end
                local n = nx * ny
                out[at], out[at + 1], out[at + 2] = r / n, g / n, b / n
                at = at + 3
            end
        end
        return out
    end
    return cells, function() copy:free() end
end

local COLS, ROWS = 12, 16
local function look(source)
    local cells, done = sampler(source)
    local mean, text = cells(0, 0, source:getWidth(), source:getHeight(), COLS, ROWS, 128), {}
    done()
    for i = 0, COLS * ROWS * 3 - 1 do text[i + 1] = ("%02x"):format(floor(mean[i] + 0.5)) end
    return table.concat(text)
end

-- The cover in colors, as its width and three bytes for each cell: the exact mean, in whole
-- numbers up to its last step, so that every child gets the same.
local FINE_COLS, FINE_ROWS = 128, 192
local FINE = FINE_COLS * FINE_ROWS
local function fineLook(source)
    local w, h = source:getWidth(), source:getHeight()
    local copy = BB.new(w, h, BB.TYPE_BBRGB32)
    copy:blitFrom(source, 0, 0, 0, 0, w, h)
    local px, stride = ffi.cast("const uint8_t*", copy.data), tonumber(copy.stride)
    local line, sums = ffi.new("double[?]", FINE_COLS * 3), ffi.new("double[?]", FINE * 3)
    -- Adds a pixel's colors to the cells it lies in, each by its share.
    for y = 0, h - 1 do
        ffi.fill(line, ffi.sizeof(line))
        for x = 0, w - 1 do
            local p, from, to = y * stride + x * 4, x * FINE_COLS, (x + 1) * FINE_COLS
            for cell = floor(from / w), floor((to - 1) / w) do
                local share, at = min(to, (cell + 1) * w) - max(from, cell * w), cell * 3
                line[at] = line[at] + px[p] * share
                line[at + 1] = line[at + 1] + px[p + 1] * share
                line[at + 2] = line[at + 2] + px[p + 2] * share
            end
        end
        local from, to = y * FINE_ROWS, (y + 1) * FINE_ROWS
        for row = floor(from / h), floor((to - 1) / h) do
            local share, at = min(to, (row + 1) * h) - max(from, row * h), row * FINE_COLS * 3
            for i = 0, FINE_COLS * 3 - 1 do sums[at + i] = sums[at + i] + line[i] * share end
        end
    end
    copy:free()
    local bytes = ffi.new("uint8_t[?]", FINE * 3)
    for i = 0, FINE * 3 - 1 do bytes[i] = floor(sums[i] / (w * h) + 0.5) end
    return w .. "\n" .. ffi.string(bytes, FINE * 3)
end

-- A fine look as layers: its gray, and how far red and blue are from that. JPEG keeps colors at
-- half the size, so these two are softened.
local function layers(text)
    local wide = tonumber(text:match("^%d+"))
    text = text:sub(-FINE * 3)
    if not wide or #text ~= FINE * 3 then return end
    local px = ffi.cast("const uint8_t*", text)
    local gray, red, blue = ffi.new("double[?]", FINE), ffi.new("double[?]", FINE), ffi.new("double[?]", FINE)
    for i = 0, FINE - 1 do
        local r, g, b = px[i * 3], px[i * 3 + 1], px[i * 3 + 2]
        gray[i] = 0.299 * r + 0.587 * g + 0.114 * b
        red[i], blue[i] = r - gray[i], b - gray[i]
    end
    local function soft(layer)
        local out = ffi.new("double[?]", FINE)
        for row = 0, FINE_ROWS - 1 do
            for col = 0, FINE_COLS - 1 do
                local sum = 0
                for y = -1, 1 do
                    local line = max(0, min(FINE_ROWS - 1, row + y)) * FINE_COLS
                    for x = -1, 1 do
                        sum = sum + layer[line + max(0, min(FINE_COLS - 1, col + x))] * (2 - abs(y)) * (2 - abs(x))
                    end
                end
                out[row * FINE_COLS + col] = sum / 16
            end
        end
        return out
    end
    return { gray, soft(red), soft(blue) }, wide
end

-- How far two fine looks are apart: up to 1 for the same cover at another size or quality. That
-- moves the edges of letters a little, so a part of the contrast around a cell is allowed for,
-- more with a small cover. What is left counts where four cells share it. Tried with invented
-- covers 250 to 1000 pixels wide: a digit in another color of the same brightness is told apart
-- from 3% of the height on, also where only the colors differ, and a small cover saved with
-- strong compression may count as another one.
local function apart(a, b)
    local wide_a, wide_b
    a, wide_a = layers(a)
    b, wide_b = layers(b)
    if not (a and b) then return math.huge end
    local small = min(wide_a, wide_b) < 500
    local slack, limit, worst = small and 0.2 or 0.1, small and 3 or 2.5, 0
    for i = 1, 3 do
        local p, q, off, most = a[i], b[i], ffi.new("double[?]", FINE), 0
        for row = 0, FINE_ROWS - 1 do
            for col = 0, FINE_COLS - 1 do
                local at = row * FINE_COLS + col
                local low_a, high_a, low_b, high_b = 255, -255, 255, -255
                for y = max(0, row - 1), min(FINE_ROWS - 1, row + 1) do
                    for x = max(0, col - 1), min(FINE_COLS - 1, col + 1) do
                        local one, other = p[y * FINE_COLS + x], q[y * FINE_COLS + x]
                        low_a, high_a = min(low_a, one), max(high_a, one)
                        low_b, high_b = min(low_b, other), max(high_b, other)
                    end
                end
                off[at] = max(0, abs(p[at] - q[at]) - slack * max(high_a - low_a, high_b - low_b))
                if row > 0 and col > 0 then
                    most = max(most, off[at] + off[at - 1] + off[at - FINE_COLS] + off[at - FINE_COLS - 1])
                end
            end
        end
        -- Compression changes the colors more than the gray.
        worst = max(worst, most / 4 / limit / (i > 1 and 2.5 or 1))
    end
    return worst
end

-- Whether two coarse looks are alike, as those of the volumes of a series are.
local function alike(a, b)
    if #a ~= #b then return false end
    local sum = 0
    for i = 1, #a, 2 do
        local difference = abs(tonumber(a:sub(i, i + 1), 16) - tonumber(b:sub(i, i + 1), 16))
        if difference > 16 then return false end
        sum = sum + difference
    end
    return sum / (#a / 2) <= 3
end

-- Whether a cover noted by an earlier version, by its coarse look alone, is the one of this file.
-- The volumes of a series shared such a note. Then it goes to the one book whose coarse look is
-- exactly the noted one, or in doubt, as when a cover can't be read, to none. This is settled
-- for all of them at once, by the fine look that is written: the first one seen leaves with a
-- note of its own, so a later one couldn't tell any more.
local function owns(ui, file, id, seen, whole)
    local list = books(whole or false)
    local function has(book) return book and (book.id == id or book.old == id) end
    if not has(list[file]) then return false end
    local note, shared = state.covers[id].look, false
    local fine = seen.look == note and seen.fine
    for other, book in pairs(list) do
        if other ~= file and has(book) then
            shared = true
            local mark, path = lookUp(ui, other)
            local cover = mark and Saved.read(ui, other, path)
            local theirs = cover and look(cover) == note and fineLook(cover)
            if cover then cover:free() end
            if not cover or theirs and fine then
                fine = false
                break
            end
            fine = fine or theirs
        end
    end
    if not shared then return true end
    write(dir .. id .. ".look", fine or "nobody's")
    return fine == seen.fine
end

-- The cover of one kind that looks the same.
local function find(ui, file, seen, whole)
    local best, least, old
    for id, one in pairs(state.covers) do
        if one.whole == (whole or nil) and one.frame == seen.frame and abs(one.ratio / seen.ratio - 1) < 0.015
                and alike(one.look, seen.look) then
            local fine = read(dir .. id .. ".look")
            if fine then
                local distance = apart(fine, seen.fine)
                if distance <= (least or 1) then best, least = id, distance end
            elseif not old and owns(ui, file, id, seen, whole) then
                old = id
            end
        end
    end
    return best or old
end

-- Which cover this is, for one kind of picture: one that is known, or a new one. Also returns
-- whether its fine look is kept: without it, the next cover that is alike could take its place.
local function identify(ui, file, source, W, H, whole)
    local seen = { look = look(source), fine = fineLook(source), ratio = source:getWidth() / source:getHeight(),
        frame = W .. "x" .. H, whole = whole or nil }
    local md5, rest = require("ffi/sha2").md5, " " .. seen.frame .. (whole and " whole" or "")
    local id = find(ui, file, seen, whole)
    if not id then
        id = md5(seen.look .. rest)
        -- An earlier version's files, when what they hold was never noted or its notes are lost.
        local fine, base = read(dir .. id .. ".look"), dir .. id
        if state.covers[id] or not (exists(base .. ".answer") or exists(base .. ".sent") or exists(base .. ".a"))
                or fine and apart(fine, seen.fine) > 1 then
            id = md5(seen.fine .. rest)
        end
    end
    return id, seen, exists(dir .. id .. ".look") or write(dir .. id .. ".look", seen.fine)
end

-- A picture's sides are multiples of 16 for the service.
local function rounded(side) return ceil(side / 16) * 16 end

-- Whether a painted picture has another shape than was asked for.
local function misshapen(painted, W, H)
    local pw, ph = painted:getWidth(), painted:getHeight()
    return min(pw, ph) < 64 or abs((pw / ph) / (rounded(W) / rounded(H)) - 1) > 0.02
end

-- Whether the painted picture holds the cover elsewhere, or not at all: some other
-- place or size fits it better than its own.
local PLACES = {}
for _i, scale in ipairs{ 0.97, 0.94, 0.91, 0.88, 0.84, 0.8, 0.75 } do PLACES[#PLACES + 1] = { scale, scale, 0, 0 } end
for _i, scale in ipairs{ 0.97, 0.94, 0.9, 1.04, 1.08 } do
    PLACES[#PLACES + 1], PLACES[#PLACES + 2] = { scale, 1, 0, 0 }, { 1, scale, 0, 0 }
end
for _i, shift in ipairs{ 0.01, 0.02, 0.04 } do
    for _j, way in ipairs{ -shift, shift } do
        PLACES[#PLACES + 1], PLACES[#PLACES + 2] = { 1, 1, way, 0 }, { 1, 1, 0, way }
    end
end
function Sides.moved(painted, source, W, H, box)
    local pw, ph = painted:getWidth(), painted:getHeight()
    if misshapen(painted, W, H) then return true end
    local real, real_done = sampler(source)
    local want = real(0, 0, source:getWidth(), source:getHeight(), 24, 32, 16)
    real_done()
    local cells, done = sampler(painted)
    local sx, sy = pw / W, ph / H
    local function off(place)
        local w, h = box.w * place[1], box.h * place[2]
        local got = cells((box.x + (box.w - w) / 2 + place[3] * box.w) * sx,
            (box.y + (box.h - h) / 2 + place[4] * box.h) * sy, w * sx, h * sy, 24, 32, 16)
        local sum = 0
        for i = 0, 24 * 32 * 3 - 1 do sum = sum + abs(got[i] - want[i]) end
        return sum / (24 * 32 * 3)
    end
    local here, best = off{ 1, 1, 0, 0 }, math.huge
    if here > 3 then
        for _i, place in ipairs(PLACES) do best = min(best, off(place)) end
    end
    done()
    return here > 40 or best < here * 0.9
end

-- ── In the child ────────────────────────────────────────────────────────

-- The picture for the service as PNG files: the cover between Stretched edges, and
-- the mask, clear where the service paints. Sides are multiples of 16.
function Sides.png(bb, path) bb:writePNG(path) end
function Sides.maskPng(bb, path)
    assert(require("ffi/png").encodeToFile(path, ffi.cast("const unsigned char*", bb.data), bb:getWidth(),
        bb:getHeight(), 4))
end

function Sides.jpeg(bb, path) assert(bb:writeToFile(path, "jpg", 88)) end

-- The cover alone at a size.
local function plain(source, w, h)
    local bb, scaled = BB.new(w, h, BB.TYPE_BBRGB32), nil
    if source:getWidth() ~= w or source:getHeight() ~= h then
        scaled = require("ui/renderimage"):scaleBlitBuffer(source, w, h, false)
    end
    bb:blitFrom(scaled or source, 0, 0, 0, 0, w, h)
    if scaled then scaled:free() end
    return bb
end

-- Hide the middle of the cover that lies at x, y in an RGB32 bitmap: a strip stays sharp at
-- each edge that is painted against, and what is between becomes a few smooth colors.
local function hideMiddle(bb, x, y, w, h, side)
    local keep = floor((side and w or h) * SHARP + 0.5)
    if side then x, w = x + keep, w - 2 * keep else y, h = y + keep, h - 2 * keep end
    local cols, rows = side and 12 or 24, side and 24 or 12
    local cells, done = sampler(bb)
    local grid = cells(x, y, w, h, cols, rows, 128)
    done()
    local px, stride = ffi.cast("uint8_t*", bb.data), tonumber(bb.stride)
    for row = 0, h - 1 do
        local v = max(0, min(rows - 1, (row + 0.5) * rows / h - 0.5))
        local top = min(rows - 2, floor(v))
        v = v - top
        for column = 0, w - 1 do
            local u = max(0, min(cols - 1, (column + 0.5) * cols / w - 0.5))
            local left = min(cols - 2, floor(u))
            u = u - left
            local a, p = (top * cols + left) * 3, (y + row) * stride + (x + column) * 4
            local b = a + cols * 3
            for c = 0, 2 do
                px[p + c] = floor((grid[a + c] * (1 - u) + grid[a + 3 + c] * u) * (1 - v)
                    + (grid[b + c] * (1 - u) + grid[b + 3 + c] * u) * v + 0.5)
            end
        end
    end
end

-- Whether an answer moved the cover, against the cover as it was sent.
local function movedFrom(hidden, painted, source, W, H, box)
    if not hidden then return Sides.moved(painted, source, W, H, box) end
    local sent = plain(source, box.w, box.h)
    hideMiddle(sent, 0, 0, box.w, box.h, box.w < W)
    local moved = Sides.moved(painted, sent, W, H, box)
    sent:free()
    return moved
end

local function jpegOf(bb, path)
    Sides.jpeg(bb, path)
    bb:free()
    local bytes = read(path)
    os.remove(path)
    return bytes
end

-- For AI whole cover: the real cover and the redrawn one, large enough to read.
local WIDE = 840
local function wholeQuestionFor(ui, task, source, W, H, box)
    local small, large = min(1, WIDE / box.w), min(1, WIDE / W)
    local cover = jpegOf(plain(source, max(1, floor(box.w * small)), max(1, floor(box.h * small))), task.scratch)
    local drawn = assert(Sides.picture(ui, task.file, floor(W * large), floor(H * large)))
    return { cover, jpegOf(drawn, task.scratch) }, WHOLE_JUDGE
end

-- What the checking model gets for AI sides: the Sleep screen as this picture makes it, at half its
-- size, and the question.
local function questionFor(ui, task, source, W, H, box)
    local bb = assert(Crop.compose(ui, task.file, source))
    bb = require("ui/renderimage"):scaleBlitBuffer(bb, floor(W / 2), floor(H / 2), true)
    local side = box.w < W
    local from, size, whole_side = side and box.x or box.y, side and box.w or box.h, side and W or H
    return { jpegOf(bb, task.scratch) }, JUDGE:format(from / whole_side * 100, (from + size) / whole_side * 100, side and "width" or "height",
        side and "outside" or "above and below")
end

local function filesFor(source, W, H, box, scratch, whole, hidden)
    local w, h = rounded(W), rounded(H)
    if whole then
        local cover = plain(source, box.w, box.h)
        Sides.png(cover, scratch)
        cover:free()
        local image = read(scratch)
        os.remove(scratch)
        return { { "image", image } }, w .. "x" .. h
    end
    local guide = Crop.guide(source, W, H)
    if w ~= W or h ~= H then guide = require("ui/renderimage"):scaleBlitBuffer(guide, w, h, true) end
    if hidden then
        local copy = plain(guide, w, h)
        guide:free()
        guide = copy
        local x, y = floor(box.x * w / W + 0.5), floor(box.y * h / H + 0.5)
        hideMiddle(guide, x, y, min(w - x, floor(box.w * w / W + 0.5)), min(h - y, floor(box.h * h / H + 0.5)), box.w < W)
    end
    Sides.png(guide, scratch)
    guide:free()
    local image = read(scratch)
    local mask = BB.new(w, h, BB.TYPE_BBRGB32)
    ffi.fill(mask.data, tonumber(mask.stride) * h, 0)
    -- The seam is the service's to paint, so the kept part begins just inside it.
    local side = box.w < W
    local x0, x1 = floor(box.x * w / W) + (side and 4 or 0), ceil((box.x + box.w) * w / W) - (side and 4 or 0)
    local y0, y1 = floor(box.y * h / H) + (side and 0 or 4), ceil((box.y + box.h) * h / H) - (side and 0 or 4)
    local px, stride = ffi.cast("uint8_t*", mask.data), tonumber(mask.stride)
    for y = max(0, y0), min(h, y1) - 1 do ffi.fill(px + y * stride + max(0, x0) * 4, (min(w, x1) - max(0, x0)) * 4, 255) end
    Sides.maskPng(mask, scratch)
    mask:free()
    local clear = read(scratch)
    os.remove(scratch)
    return { { "image", image }, { "mask", clear } }, w .. "x" .. h
end

-- What one child does for a book. Returns a table for settle(), below.
local function work(ui, task, note)
    local ask = { address = Sides.address(), wanted = Sides.type(), quality = Sides.quality(), complexity = "low",
        output_format = "jpeg", moderation = "low", check = task.check }
    -- A file copied over USB may end in a line break.
    if task.online then ask.key = (read(key_file) or ""):gsub("[^\33-\126]", "") end
    if task.check then
        local result, service = Sides.use(ask, state.service)
        return { result = result, service = service }
    end
    local source = Saved.read(ui, task.file, task.path)
    if not source then return { result = "none" } end
    local W, H, box = Crop.frame(source)
    if not W or max(W - box.w, H - box.h) < 2 * MIN_BAR then
        source:free()
        return { result = "none" }
    end
    local id, seen, kept = identify(ui, task.file, source, W, H, task.whole)
    local out = { id = id, seen = seen }
    local function finish(result)
        source:free()
        out.result = result
        return out
    end
    local one, base = state.covers[id] or {}, dir .. id
    -- What the service refused, as AI sides or as a whole, it gets with a hidden middle from then on.
    local refused_whole = not task.whole and state.covers[find(ui, task.file, seen, true) or ""]
    seen.fine = nil -- it has a file of its own
    if not kept then return finish("full") end
    local hidden = not task.whole and (one.hidden or one.stopped == "refused"
        or refused_whole and (refused_whole.hidden or refused_whole.stopped == "refused")) or false
    local answered = one.answer
    if task.online then os.remove(base .. ".answer.new") end
    if task.first then
        -- An answer nobody has seen yet was paid for: it is the other picture asked for.
        one = { slot = one.slot, again = true }
        os.remove(base .. ".sent")
    end
    local counted_so_far = read(base .. ".sent") or ""
    local cuts, came, placed, looks = counted_so_far:match("^(%d+) ?(%d*) ?(%a?) ?(%d*)")
    cuts, came, looks = tonumber(cuts) or 0, tonumber(came) or 0, tonumber(looks) or 0
    local before = tonumber(counted_so_far:match("%+(%d+)")) or 0 -- cut requests for the pictures that came
    out.spent_on = before + cuts + came
    local function count(cut, pictures, slot, checks)
        if cut + pictures + before == 0 then
            os.remove(base .. ".sent")
            return true
        end
        return write(base .. ".sent", cut .. " " .. pictures .. (slot and " " .. slot .. (checks and " " .. checks or "") or "")
            .. (before > 0 and " +" .. before or ""))
    end
    -- An answer that waits to be looked at.
    if exists(base .. ".answer") then
        -- If the picture ends this child, Fern has to know which one it was.
        note("look " .. id)
        if cuts > 0 or came == 0 then -- it came, but that was not noted
            before, came = before + max(0, cuts - 1), came + 1
        end
        out.made = max(came, (one.made or 0) + 1)
        out.spent_on = before + out.made
        local painted = require("ui/renderimage"):renderImageFile(base .. ".answer", false)
        local moved
        if not painted then moved = true
        elseif task.whole then moved = misshapen(painted, W, H)
        elseif answered then moved = movedFrom(answered == "hidden", painted, source, W, H, box)
        else
            -- Fern ended before it noted which one was sent.
            moved = movedFrom(hidden, painted, source, W, H, box) and movedFrom(not hidden, painted, source, W, H, box)
        end
        if painted then painted:free() end
        if moved then
            count(0, out.made)
            os.remove(base .. ".answer")
            return finish("moved")
        end
        -- A better one takes the place of the picture it improves, not of the previous version.
        out.slot = one.round and one.round == one.slot and one.slot or one.slot == "a" and "b" or "a"
        out.size = lfs.attributes(base .. ".answer", "size")
        count(0, out.made, out.slot)
        if not os.rename(base .. ".answer", base .. "." .. out.slot) then return finish("full") end
        FFIUtil.fsyncDirectory(base .. "." .. out.slot)
        return finish("picture")
    end
    -- A picture that was paid for and looked at, but not noted before Fern ended.
    if came > (one.made or 0) or not one.slot and not one.stopped and exists(base .. ".a") then
        out.made = max(came, 1)
        if came <= (one.made or 0) then placed = "a" end
        if placed == "" or not exists(base .. "." .. placed) then return finish("moved") end
        out.slot, out.size = placed, lfs.attributes(base .. "." .. placed, "size")
        return finish("picture")
    end
    local checked = Sides.check() ~= "off" and one.slot and not one.again
    local better = checked and one.problem
    if not task.online then return finish("known") end
    if checked and one.check and not better then
        if looks >= CUTS then
            out.verdict = "unchecked"
            return finish("check")
        end
        local counted
        local function look()
            counted = count(0, max(came, one.made or 1), one.slot, looks + 1)
            return counted
        end
        ask.checker = Sides.checker()
        function ask.pictures()
            return (task.whole and wholeQuestionFor or questionFor)(ui, task, source, W, H, box)
        end
        out.verdict, out.service, out.why, out.wait = Sides.judge(ask, state.service, function()
            if not look() then return false end
            note("sent check")
            return true
        end)
        -- One that failed before anything was sent counts too, unless there was no way there.
        if out.verdict == "later" and out.why ~= "offline" and not counted then look() end
        out.spent = counted and looks + 1 >= CUTS
        return finish("check")
    end
    if not (one.again or better) and (one.slot or one.stopped and not reopened(one)) or waits(one) then return finish("known") end
    came = max(came, one.made or 0)
    if before + cuts >= CUTS or before + cuts + came >= PICTURES then return finish("cut") end
    local _all, free = FFIUtil.df(dir)
    if free < FREE then return finish("full") end
    out.hidden = hidden or nil
    ask.prompt = promptFor(task.whole, hidden, box.w < W)
    if better then
        ask.prompt = ask.prompt .. " A first attempt had this problem: " .. one.problem .. ". Avoid it."
    end
    function ask.files() return filesFor(source, W, H, box, task.scratch, task.whole, hidden) end
    local bytes
    out.result, out.service, bytes = Sides.use(ask, state.service, function(open)
        -- Whatever ends this child now, the request may have cost its price.
        if not open then return count(cuts, came) end
        if not count(cuts + 1, came) then return false end
        note("sent")
        return true
    end)
    if out.result == "answer" then
        -- An answer that can't be kept was paid for all the same, so it stays counted.
        if write(base .. ".answer", bytes) then
            before = before + cuts
            count(0, came + 1)
        else
            out.result = "full"
        end
    elseif out.result == "limited" then
        out.wait = bytes
    end
    return finish(out.result)
end

-- ── What came of it ─────────────────────────────────────────────────────

-- `asked`: { file, whole }, what the reader asked for, and `hurry` the same while it is under way.
local running, ending, asked, hurry
local touched, due, seen_changes, looked = time.now(), nil, nil, nil
local report, scratch
local waited = {} -- books whose full-size cover was waited for
local tick, watch

local function schedule(seconds)
    due = time.now() + time.s(seconds)
    UIManager:unschedule(tick)
    UIManager:schedule(due, tick)
end

-- A book's cover has its answer, for good or not. The pictures of the cover before it
-- stay: they were paid for, and that cover may return.
local function closed(book) book.had, book.redo, book.old = true, nil, nil end

-- What the reader asked for in one kind of picture doesn't go on in the other.
local function follow()
    local whole = Crop.whole()
    if asked and asked.file and asked.whole ~= whole then asked = nil end
    if hurry and hurry.whole ~= whole then hurry = nil end
end

-- Whether a child works on the picture this book shows.
local function busyWith(file)
    if not (running and file and running.task.file == file) then return false end
    return running.task.whole == kindFor(file, (lookUp(Saved.instance(), file)))
end

-- The reader asks for another picture, so counting starts anew.
local function newRound(one)
    if one.stopped == "refused" then one.hidden = true end
    one.again = one.slot ~= nil or nil
    one.answer, one.stopped, one.moved, one.made, one.round, one.check, one.problem = nil, nil, nil, nil, nil, nil, nil
    one.odd, one.later = nil, nil
end

local BROKEN = { key = true, quota = true, model = true }
local function serviceWorks()
    state.problem, state.fails, state.next, state.last, state.away = nil, nil, nil, nil, nil
end

-- The wait after a try that found no way to the service: longer each time in a row.
local function away()
    state.away = min((state.away or 0) + 1, #AWAY)
    return AWAY[state.away]
end

-- Returns the cover that needs its count of requests no more, once this is saved. `text` is
-- the last a child noted that ended by itself.
local function settle(task, got, text)
    local now, result = os.time(), got and got.result
    local stale = task.era ~= era -- the key or the address changed meanwhile
    if got and got.service and got.service.list and not stale then state.service = got.service end
    local all = books(task.whole or false)
    local book = task.file and all[task.file]
    if task.file and not result then -- the child ended by itself
        if not book or book.mark ~= task.mark then
            book = { mark = task.mark, id = "", had = book and book.had, old = book and (book.old or book.id) }
            all[task.file] = book
        end
        book.early = (book.early or 0) + 1
        logger.warn("AI sides: a try ended early")
        if book.early >= TRIES then
            hurry = nil
            -- An answer that ends every child would end the next one the reader asks for, too.
            local id = (text or ""):match("^look (%x+)$")
            if id then
                os.remove(dir .. id .. ".answer")
                if state.covers[id] then state.covers[id].answer = nil end
            end
        end
        return
    end
    local one
    if task.file and result == "none" then
        all[task.file] = { mark = task.mark, id = "", none = true, had = book and book.had,
            old = book and (book.old or book.id) }
        hurry = nil
    elseif got and got.id then
        if not book or book.mark ~= task.mark or book.id ~= got.id then
            local before = book
            book = { mark = task.mark, id = got.id, had = before and before.had }
            if before and before.had and before.id ~= got.id and before.old ~= got.id then
                book.redo, book.old = true, before.old or before.id
            elseif before then
                book.redo, book.old = before.redo, before.old
            end
            if book.old == got.id then book.redo, book.old = nil, nil end
            all[task.file] = book
        end
        book.early, book.sure = nil, true
        one = state.covers[got.id]
        if not one then
            one = got.seen
            state.covers[got.id] = one
        end
        if task.first then newRound(one) end
    end
    local done
    -- `kept`: the picture in use stays, though it may not fit.
    local function finished(kept)
        if kept then one.unsure = one.slot end
        one.check, one.problem, one.answer, hurry, done = nil, nil, nil, nil, got.id
    end
    local improving = one and one.slot and not one.again and one.problem
    local spent = got and got.spent_on or 0
    if result == "unclear" and not stale then
        state.away, one.odd = nil, (one.odd or 0) + 1
        if one.odd >= CUTS then result, state.last = "cut", nil end
    end
    if result == "works" then
        -- This was free, so it says nothing about the credit.
        if state.problem then state.worked = nil end
        serviceWorks()
    elseif result == "answer" then
        serviceWorks()
        state.worked, one.answer = true, got.hidden and "hidden" or true
        one.hidden = one.hidden or got.hidden
    elseif result == "picture" then
        one[got.slot], one.slot, one.n, one.used = got.size or 0, got.slot, (one.n or 0) + 1, now
        one.answer, one.again, one.moved, one.stopped, one.problem, one.unsure = nil, nil, nil, nil, nil, nil
        one.made, one.round = got.made, got.slot
        closed(book)
        local how = Sides.check()
        if how == "off" or how == "once" and improving then finished() else one.check = true end
        state.rev = (state.rev or 0) + 1
        Saved.soon()
    elseif result == "check" then
        state.check_away = got.why == "offline" or nil
        if not state.check_away then state.away = nil end
        if one.check then
            if got.verdict == "later" then
                if got.spent then finished() end
                state.check_next = now + (state.check_away and away() or got.wait and max(got.wait, 60)
                    or WAIT[got.why] or WAIT.failed)
                hurry = nil
            elseif got.verdict ~= "misfit" then
                finished()
            elseif max(one.made or 1, spent) >= PICTURES then
                finished(true)
            else
                one.check, one.problem = nil, got.why
            end
        end
    elseif result == "moved" then
        one.answer, one.moved, one.made = nil, (one.moved or 0) + 1, got.made
        if max(one.made, spent) >= PICTURES or Sides.check() ~= "loop" and (one.moved >= 2 or improving) then
            if improving then
                finished(true)
            else
                finished()
                one.stopped, one.again, one.moved = "moved", nil, nil
                closed(book)
            end
        end
    elseif result == "refused" or result == "cut" then
        if result == "refused" then
            serviceWorks()
            state.worked = true
        end
        if result == "refused" and not task.whole and not got.hidden then
            -- One more try, with the middle hidden. This one stays counted as a request.
            one.hidden, one.stopped = true, nil
        elseif improving then
            finished(true)
        else
            local still = hurry
            finished()
            one.stopped, one.again = result, nil
            closed(book)
            if result == "refused" then
                one.hidden = true
                if task.whole and not one.slot then
                    -- Its AI sides show instead, and are made now if there are none.
                    hurry, state.rev = still, (state.rev or 0) + 1
                    Saved.soon()
                end
            end
        end
    elseif result == "unclear" then
        -- It says nothing about the other books, so only this cover waits.
        one.answer, one.again, hurry = nil, nil, nil
        if not stale then one.later, state.last = now + WAIT.failed, "failed" end
    elseif result == "known" then
        one.answer = nil
        if one.slot then
            closed(book)
            one.used = now
        end
        state.rev = (state.rev or 0) + 1 -- the cover is known again under its new name or date
        Saved.soon()
        if not task.online or not one.again then hurry = nil end
    elseif result and result ~= "none" then
        if one then
            one.answer = nil
            if result ~= "offline" and result ~= "limited" then one.again = nil end
        end
        hurry = nil
        logger.info("AI sides: no picture:", result)
        if stale then return done end
        if result == "failed" then
            local fails = state.fails or { count = 0, first = now }
            if fails.first > now then fails.first = now end
            fails.count = fails.count + 1
            state.fails = fails
            if fails.count >= 3 and now - fails.first >= 3600 then state.problem = "failed" end
        elseif BROKEN[result] then
            state.problem = result
        end
        if result ~= "offline" and result ~= "full" then state.away = nil end
        state.next = now + (state.problem and WAIT.broken or result == "offline" and away()
            or got.wait and max(got.wait, 60) or WAIT[result] or WAIT.failed)
        state.last = result
    end
    return done
end

-- ── When ────────────────────────────────────────────────────────────────

local function online()
    local NetworkMgr = require("ui/network/manager")
    return NetworkMgr:isWifiOn() and NetworkMgr:isConnected() and true or false
end

-- Whether a request may be sent by itself now.
local function mayAsk()
    if not hasKey() then return false end
    local left = (state.next or 0) - os.time()
    return left <= 0 or left > DAY
end

-- Whether a picture in use still waits for its check, or for a better one.
local function pending(one)
    if not one or not one.slot or one.again or Sides.check() == "off" then return end
    if one.problem then return "ask" end
    if one.check then return "check" end
end

-- What a book still needs: "look" at its cover, which costs nothing, "ask" for a
-- picture, or "check" the one it has.
local function needs(file, mark, whole)
    local book = books(whole)[file]
    local current = book and book.mark == mark
    if current and (book.none or (book.early or 0) >= TRIES) then return end
    if not current or not book.sure then return next(state.covers) and "look" or "ask" end
    local one = state.covers[book.id]
    if not one then return "ask" end
    if one.answer then return "look" end
    local need = (one.again or not one.slot and not one.stopped or reopened(one)) and "ask" or pending(one)
    if need ~= "ask" or not waits(one) then return need end
end

-- With `ready`, a request may be sent; a look also goes without.
local function taskFor(ui, file, ready, only_changed)
    if not exists(file) or Crop.modeFor(ui, file) == "always" then return end
    local mark, path = lookUp(ui, file)
    if not mark then return end
    local whole = kindFor(file, mark)
    -- A refusal noted by an earlier version may be another volume's.
    if Crop.whole() and not whole and not state.whole[file].sure then whole = true end
    local book = books(whole)[file]
    local one = book and state.covers[book.id]
    if only_changed and book and book.mark == mark and book.sure and not book.redo and not pending(one) and not reopened(one)
            and not (one and one.hidden and not one.slot) and whole == Crop.whole() then return end
    local need = needs(file, mark, whole)
    if need == "check" then
        local left = (state.check_next or 0) - os.time()
        if left > 0 and left <= DAY then return end
    end
    if need == "look" or need and ready then
        return { file = file, mark = mark, path = path, online = ready, whole = whole }
    end
end

-- The downloads that were not opened since, by the times in Recently opened. A date in the
-- future came before the clock was set back, so any opening counts for that one.
local function notOpened(ui, list)
    local times, found = {}, {}
    for _i, item in ipairs(require("readhistory").hist or {}) do times[item.file] = item.time end
    for _i, download in ipairs(list) do
        local at = times[download.path]
        found[download.path] = not at or at < download.added and download.added <= os.time()
    end
    if ui.document then found[ui.document.file] = nil end
    return found
end

local function nextTask(ui)
    follow()
    if Crop.fill() ~= "ai" or G_reader_settings:readSetting("screensaver_type") ~= "cover" then
        if not (asked and asked.check) then
            asked, hurry = nil, nil
            return
        end
    end
    if asked then
        if not hasKey() then asked = nil return end
        if not online() then
            if asked.check then asked = nil end
            return
        end
        local one = asked
        if one.check then return { check = true, online = true, asked = one } end
        local mark, path = lookUp(ui, one.file)
        if mark and Crop.modeFor(ui, one.file) ~= "always" then
            return { file = one.file, mark = mark, path = path, online = true, first = true, asked = one,
                whole = kindFor(one.file, mark) }
        end
        asked, hurry = nil, nil
    end
    local ready = (hurry and hasKey() or mayAsk()) and online()
    if not ready and not next(state.covers) then return end
    local Storyteller = package.loaded.fern_storyteller_cover
    local list, stamp = {}, ""
    if Storyteller and Storyteller.downloads then list, stamp = Storyteller.downloads() end
    local unopened = notOpened(ui, list)
    -- A book that was removed and downloaded again can be the last one without a new opening.
    local last = lastFile()
    local found = last and taskFor(ui, last, ready and (hurry ~= nil or not unopened[last]))
    if found then return found end
    hurry = nil
    for _i, download in ipairs(list) do
        -- One from the future came before the clock was set back, nobody knows when.
        if download.added >= os.time() - RECENT and download.added <= os.time() then
            found = taskFor(ui, download.path, ready and not unopened[download.path])
            if found then return found end
        end
    end
    -- The other books with sides: only after something that can bring a new cover, and
    -- once an hour for a cover changed in the book or by hand.
    stamp = stamp .. tostring(ready) .. tostring(last) .. tostring(Crop.whole())
    if seen_changes == stamp and looked and time.to_s(time.now() - looked) < 3600 then return end
    for file, book in pairs(books()) do
        if book.had then
            found = taskFor(ui, file, ready and not unopened[file], true)
            if found then return found end
        end
    end
    seen_changes, looked = stamp, time.now()
end

local function paying()
    if not running.sent and running.task.online then
        local text = read(report) or ""
        running.sent, running.judging = text:sub(1, 4) == "sent", text == "sent check"
    end
    return running.sent
end

local function stop()
    if not running then return end
    local pid = running.pid
    -- What the reader asked for starts again, unless it may have been paid for.
    if not paying() then asked = asked or running.task.asked end
    running = nil
    UIManager:unschedule(watch)
    FFIUtil.terminateSubProcess(pid)
    if not FFIUtil.isSubProcessDone(pid) then
        -- A child that has only just started is not a process group yet.
        C.kill(pid, 9)
        ending = pid
    end
end

watch = function()
    if not running then return end
    if FFIUtil.isSubProcessDone(running.pid) then
        local task, got = running.task, nil
        local make = loadfile(report)
        if make then
            local ok, value = pcall(setfenv(make, {}))
            got = ok and type(value) == "table" and value or nil
        end
        running = nil
        local ok, done = pcall(settle, task, got, read(report))
        if not ok then logger.warn("AI sides: could not note what a try gave") end
        if remember() and ok and done then os.remove(dir .. done .. ".sent") end
        tell()
        return schedule(STEP)
    end
    local ui, over = Saved.instance(), time.to_s(time.now() - running.at) > RUN
    local wait = running.task.online and not online()
    if not wait and not paying() then
        local ok, is_busy = pcall(Saved.busy, ui or {})
        wait = not ui or not ok or is_busy
    end
    if wait or over then
        local task, judging = running.task, running.judging
        stop()
        if over and judging then
            state.check_next = os.time() + WAIT.failed
            remember()
        elseif over then
            settle({ era = task.era }, { result = "failed" })
            remember()
        end
        tell()
        return schedule(BUSY)
    end
    UIManager:scheduleIn(WATCH, watch)
end

local function start(ui, task)
    report, scratch = report or os.tmpname(), scratch or os.tmpname()
    task.scratch, task.era = scratch, era
    require("util").makePath(dir)
    write(report, "")
    local parent = C.getpid()
    local pid = FFIUtil.runInSubProcess(function()
        if not Saved.standBack(parent) then return end
        local function note(text)
            local file = assert(io.open(report, "wb"))
            file:write(text)
            file:close()
        end
        -- The error's own text could hold what was sent, so only its place is logged.
        local ok, got = pcall(work, ui, task, note)
        if ok then return note("return " .. require("dump")(got)) end
        logger.warn("AI sides: error at", tostring(got):match("^[^:]*:%d+") or "an unknown place")
    end)
    if not pid then return schedule(60) end
    if task.asked then asked = nil end
    if task.first then
        -- From here on it goes on by itself if something ends it.
        local one, book = known(task.file, task.mark)
        if one and book.sure then
            newRound(one)
            remember()
        end
    end
    running = { pid = pid, task = task, at = time.now() }
    UIManager:scheduleIn(WATCH, watch)
    tell()
end

tick = function()
    due = nil
    if Device.screen_saver_mode or running then return end
    if ending then
        if not FFIUtil.isSubProcessDone(ending) then return schedule(STEP) end
        ending = nil
    end
    local quiet = time.to_s(time.now() - touched)
    if quiet < IDLE and not asked and not hurry then return schedule(IDLE - quiet) end
    local ok, err = pcall(function()
        local ui = Saved.instance()
        if not ui then return end
        local task = nextTask(ui)
        if not task then
            -- A cover on its way, or a download, may finish without a touch.
            local home = package.loaded.storyteller_home_working
            if Crop.fill() ~= "ai" then return end
            if home and home() then return schedule(BUSY) end
            -- The way to the service may come back without a touch, and so may its check.
            local left = max(state.last == "offline" and state.next or 0, state.check_next or 0) - os.time()
            if left > 0 and left <= DAY and online() then schedule(left + 1) end
            return
        end
        if Saved.busy(ui) then return schedule(BUSY) end
        -- A Storyteller cover comes small first. Its full-size copy makes a better
        -- picture, so ask Home for it and give it a moment, once.
        local Storyteller = task.online and task.path and package.loaded.fern_storyteller_cover
        if Storyteller and not waited[task.file] and not Storyteller.fullPathFor(task.file) then
            waited[task.file] = true
            Storyteller.wantFull(task.file)
            return schedule(BUSY)
        end
        if Saved.working() and not task.asked and not hurry then return schedule(STEP) end
        start(ui, task)
    end)
    if not ok then logger.warn("AI sides: could not start", err) end
end

function Sides.sleep()
    stop()
    UIManager:unschedule(tick)
    due = nil
end

UIManager.event_hook:register("InputEvent", function()
    if Device.screen_saver_mode then return end
    touched = time.now()
    if running and not hurry and not running.task.asked and not paying() then stop() end
    if not running and (not due or due < touched - time.s(STEP) or due > touched + time.s(BUSY)) then schedule(IDLE) end
end)
schedule(IDLE)

-- Another network, or the same one again: the way may be there now, so no long wait goes on.
local listener_ok, NetworkListener = pcall(require, "ui/network/networklistener")
if listener_ok then
    local onNetworkConnected = NetworkListener.onNetworkConnected
    function NetworkListener:onNetworkConnected(...)
        local soon = os.time() + AWAY[1]
        state.away = nil
        if state.last == "offline" and not state.problem then state.next = min(state.next or 0, soon) end
        if state.check_away then state.check_next = min(state.check_next or 0, soon) end
        if not Device.screen_saver_mode and not running and Crop.fill() == "ai" then schedule(IDLE) end
        if onNetworkConnected then return onNetworkConnected(self, ...) end
    end
end

-- ── For the pages ───────────────────────────────────────────────────────

local function shown()
    local ui, file = Saved.instance(), lastFile()
    if not (ui and file) then return end
    local mark = lookUp(ui, file)
    follow()
    local one, book = known(file, mark)
    local entry = books(kindFor(file, mark))[file]
    return one, book or mark and entry and entry.mark == mark and entry, file, Crop.whole() and not kindFor(file, mark)
end

-- Make the last book's picture now, also when it has one: of the kind it shows, so the
-- sides again for a cover that was refused as a whole.
function Sides.again()
    local _one, _book, file = shown()
    if not file or busyWith(file) then return end
    if running and not paying() then stop() end
    asked, state.away = { file = file, whole = Crop.whole() }, nil
    hurry = asked
    if not running then schedule(0) end
end

function Sides.hasPicture()
    local one = shown()
    return one and one.slot and true or false
end

function Sides.hasPrevious()
    local one = shown()
    return one and one.slot and one.a and one.b and true or false
end

-- Not while a picture of this cover is made, checked or waits to be looked at: it was
-- paid for, and would take the place of the reader's choice.
function Sides.canPrevious()
    local one, book, file = shown()
    if not Sides.hasPrevious() or busyWith(file) then return false end
    return not (one.answer or exists(dir .. book.id .. ".answer"))
end

function Sides.previous()
    if not Sides.canPrevious() then return end
    local one, book, file = shown()
    -- Nothing that was still to come does: a request that waits, a check, a better picture.
    if asked and asked.file == file then asked = nil end
    hurry, one.again = nil, nil
    one.slot, one.n = one.slot == "a" and "b" or "a", (one.n or 0) + 1
    one.check, one.problem, one.round = nil, nil, nil -- the reader has chosen
    if changed() then os.remove(dir .. book.id .. ".sent") end
end

-- Whether the reader can ask for this book's picture now.
function Sides.canMake()
    local file = lastFile()
    if not (hasKey() and file) or Crop.modeFor(Saved.instance(), file) == "always" then return false end
    follow()
    return not busyWith(file) and not (asked and asked.file)
end

-- What is being done for a cover.
local function doing(one)
    if one and one.slot and not one.again and Sides.check() ~= "off" then
        if one.problem then return _("Being improved…") end
        if one.check then return _("Being checked…") end
    end
    return _("Being made…")
end

-- A few words about this book's picture, or nil when there is nothing to say.
function Sides.note()
    local one, book, file, instead = shown()
    if not file then return end
    if Crop.modeFor(Saved.instance(), file) == "always" then return _("Not used while the cover is cropped") end
    if busyWith(file) then return doing(one) end
    if not hasKey() then return _("Needs AI setup") end
    if asked and not asked.check or hurry then
        if not online() then return _("Waits for Wi-Fi") end
        return hurry and pending(one) and doing(one) or _("Starts soon")
    end
    if book and book.none then return _("Not needed for this cover") end
    if one and one.stopped == "refused" and not reopened(one) then return _("The service refused this cover") end
    if one and one.stopped == "moved" then return _("The result didn’t fit") end
    if one and one.stopped then return _("Could not be made") end
    if one and one.slot and instead then return _("Refused as a whole, uses AI sides") end
    if one and one.slot then return one.unsure == one.slot and _("It may not fit the cover") or nil end
    if book and (book.early or 0) >= TRIES then return _("Could not be made") end
    if state.problem then return _("Not working, see AI setup") end
    if not online() then return _("Waits for Wi-Fi") end
    if (state.next or 0) > os.time() or one and waits(one) then
        return state.last == "full" and _("Too little free storage") or _("Tries again later")
    end
    return _("Made while the Kobo is idle")
end

-- Ask the service again now: for the last book if it needs sides, else only its models.
function Sides.try()
    if not hasKey() then return end
    state.next, state.check_next, state.away = nil, nil, nil
    local one = shown()
    if one then one.later = nil end
    asked = { check = true }
    if not running then schedule(0) end
end

-- Opening AI setup: the list of models, if it is missing or old.
function Sides.refresh()
    local at = state.service and state.service.at
    if hasKey() and not running and online() and not state.problem
            and not (at and os.time() - at < DAY and state.service.judges) then
        Sides.try()
    end
end

function Sides.checking() return running and running.task.check or asked and asked.check and online() or false end

Sides.PROBLEMS = {
    key = _("The service no longer accepts the API key."),
    quota = _("The credit of this API key is used up."),
    model = _("The service offers no image model that works."),
    failed = _("The service has not worked for over an hour."),
}

-- What is wrong, in plain words, once it needs the reader. Only while AI sides are in use.
function Sides.warning()
    if Crop.fill() == "ai" and hasKey() and state.problem then return Sides.PROBLEMS[state.problem] end
end

-- What the last try met, while it is no reason for a warning.
function Sides.detail()
    if state.problem or not hasKey() then return end
    if state.last == "offline" then return _("The service could not be reached. Fern tries again later.") end
    if state.last == "limited" then return _("The service is busy. Fern tries again later.") end
    if state.last == "full" then return _("There is too little free storage. Fern tries again later.") end
    if state.last == "failed" then return _("The last try failed. Fern tries again later.") end
    if Sides.check() ~= "off" and state.service and state.service.nocheck then
        return _("This service can’t check pictures. They are used unchecked.")
    end
end

function Sides.status()
    if not hasKey() then return _("Not set up") end
    if state.problem then return _("Not working") end
    return state.worked and _("Working") or _("Set up")
end

return Sides
end
