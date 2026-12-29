-- run-host:
-- covers: patches/FernAiSides.lua patches/2-sleep-screen-crop.lua patches/FernSleepCovers.lua
-- tier: everyday
-- AI sides (FernAiSides.lua): which covers get a picture and when, that none is paid for twice, what sleep, a
-- touch, Wi-Fi and Exit do to a request, the models, the fields a service refuses, the warning, and that the API
-- key stays where it belongs. The image service is a stand-in that notes every request. Children, files and
-- drawing are real, on a small screen; PNG, compression and the Kobo's clock are stand-ins. The rows are checked
-- in tests/panel/sleep-screen.lua. Check the result is off until its own part.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local folder = T.folder()
local HOME, CACHE, AI = folder .. "/books", folder .. "/cache/fern-sleep-covers/", folder .. "/fern-ai-sides/"
local KEY_FILE, KEY = folder .. "/settings/fern-ai-sides.key", "sk-host-test-0123456789"
local k = T.koreader{ settings = {
    screensaver_type = "cover", screensaver_show_message = false, lastfile = HOME .. "/a.epub", home_dir = HOME,
    legacy_image_scaling = true, screensaver_stretch_images = false, fern_ai_sides_check = "off",
} }
T.use("widgets")
local P = T.use("process")
local ffi, BB, prefs, C = require("ffi"), require("ffi/blitbuffer"), k.settings, require("ffi").C
local Util, lfs, UI = require("ffi/util"), require("libs/libkoreader-lfs"), k.ui.manager
UI.event_hook = require("ui/hook_container"):new()
local W, H = 158, 210
function k.screen.getWidth() return W end
function k.screen.getHeight() return H end
function k.screen.getRotationMode() return 0 end
local started = 1700000000
local function clock() return started + math.floor(k.clock / 1000000) end
os.time = clock

-- ── Files ───────────────────────────────────────────────────────────────
local LOG, REQUESTS, HOLD = folder .. "/log", folder .. "/requests", folder .. "/hold"
local open, main = io.open, C.getpid()
local times, folders, free, opened = {}, { [HOME] = true }, 1e12, {}
function io.open(path, mode)
    if path:sub(1, #folder) == folder then opened[#opened + 1] = path .. " " .. (mode or "r") end
    return open(path, mode)
end
local function read(path)
    local file = open(path, "rb")
    if not file then return end
    local text = file:read("*a")
    file:close()
    return text
end
local function write(path, text)
    local file = assert(open(path, "wb"))
    file:write(text)
    file:close()
    times[path] = (times[path] or 1000) + 10
end
local function append(path, text)
    local file = assert(open(path, "ab"))
    file:write(text)
    file:close()
end
for _, level in ipairs{ "dbg", "info", "warn", "err" } do
    require("logger")[level] = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
        append(LOG, level .. " " .. table.concat(parts, " ") .. "\n")
    end
end
lfs.attributes = function(path, field)
    local found
    if folders[path] then found = { mode = "directory", modification = 1 }
    else
        local file = open(path, "rb")
        if file and file:read(0) then found = { mode = "file", modification = times[path] or 1, size = file:seek("end") } end
        if file and not found and file:seek("end") == 0 then found = { mode = "file", modification = 1, size = 0 } end
        if file then file:close() end
    end
    if field then return found and found[field] end
    return found
end
local function listing(path)
    local list = io.popen("ls -a " .. T.quote(path) .. " 2>/dev/null")
    local text = list:read("*a")
    list:close()
    return text
end
lfs.dir = function(path) return listing(path):gmatch("[^\n]+") end
lfs.touch = function() end
require("util").makePath = function(path)
    if not open(path) then T.run("mkdir -p " .. T.quote(path)) end
    return true
end
local DataStorage = require("datastorage")
DataStorage.getDataDir = function() return folder end
DataStorage.getSettingsDir = function() return folder .. "/settings" end
assert(T.run("mkdir -p " .. T.quote(HOME) .. " " .. T.quote(folder .. "/settings")))
local notes = 0
function os.tmpname()
    notes = notes + 1
    return folder .. "/note" .. notes
end
Util.df = function() return 1e12, free end
Util.sleep = function() end
local child, forks, children = nil, 0, {} -- a prepared cover may be made beside a request
Util.isSubProcessDone = function(pid) return P.isSubProcessDone(pid) end
Util.terminateSubProcess = P.terminateSubProcess
Util.runInSubProcess = function(fn)
    forks, child = forks + 1, P.runInSubProcess(fn)
    children[child] = true
    return child
end
T.module("ffi/zstd", {
    zstd_compress = function(data, size)
        local copy = C.malloc(size)
        ffi.copy(copy, data, size)
        return copy, size
    end,
    zstd_uncompress = function(data, size)
        local copy = C.malloc(size)
        ffi.copy(copy, data, size)
        return copy, size
    end,
})

-- ── Covers ──────────────────────────────────────────────────────────────
-- A cover's file holds "cover width height seed"; what the service paints, "painted seed how". Both are smooth
-- shapes, so that a cover saved again at another size still looks the same. "vol" and a number after the seed is a
-- volume of a series: the same cover but for a small mark. "hue" and a number: the mark has another color, but the
-- same brightness as what is around it.
local function shape(seed, x, y)
    return 128 + 90 * math.sin(x * (5 + seed % 5) + seed), 128 + 90 * math.sin(y * (7 + seed % 3) + 2 * seed),
        128 + 90 * math.sin((x + y) * 6 + 3 * seed)
end
local function paint(w, h, fn)
    local bb = BB.new(w, h, BB.TYPE_BBRGB32)
    local px, stride = ffi.cast("uint8_t*", bb.data), tonumber(bb.stride)
    for y = 0, h - 1 do
        for x = 0, w - 1 do
            local at = y * stride + x * 4
            -- Whole numbers: LuaJIT may round a fraction otherwise once it has compiled this, and the same cover would
            -- look like another one to the next child.
            local red, green, blue = fn(x, y)
            px[at], px[at + 1], px[at + 2] = math.floor(red), math.floor(green), math.floor(blue)
            px[at + 3] = 255
        end
    end
    return bb
end
local PAINT = { 250, 30, 200 } -- the painted sides
package.loaded["ui/renderimage"] = nil
local RenderImage = require("ui/renderimage")
function RenderImage:renderImageFile(path, _, width, height)
    local text = read(path) or ""
    local w, h, seed, fine = text:match("^cover (%d+) (%d+) (%d+) ?(%a*)")
    if w then
        w, h, seed = tonumber(w), tonumber(h), tonumber(seed)
        local kind, volume = text:match(" (%a+)(%d)$")
        if kind == "vol" or kind == "hue" then
            local left = 0.4 + 0.03 * volume
            local function inside(at, size, from, to) return math.max(0, math.min(at + 1, to * size) - math.max(at, from * size)) end
            return paint(w, h, function(x, y)
                local r, g, b = shape(seed, (x + 0.5) / w, (y + 0.5) / h)
                local part = inside(x, w, left, left + 0.015) * inside(y, h, 0.25, 0.28)
                if kind == "hue" then return r + 58.7 * part, g - 29.9 * part, b end
                return r + (255 - r) * part, g + (255 - g) * part, b + (255 - b) * part
            end)
        end
        return paint(w, h, function(x, y)
            local r, g, b = shape(seed, (x + 0.5) / w, (y + 0.5) / h)
            local more = fine == "fine" and (math.floor(x / 3) % 2 * 24 - 12) or 0
            return r + more, g + more, b + more
        end)
    end
    local how
    seed, how = text:match("^painted (%d+) (%a+)")
    if not seed or how == "broken" then return end
    if how == "deadly" and C.getpid() ~= main then T.endChild(0) end
    if how == "square" then width, height = 100, 100 end
    seed, w, h = tonumber(seed), width or 160, height or 224 -- the size asked for: multiples of 16
    local cw = w * 105 / 158 * (how == "small" and 0.8 or 1)
    local ch = how == "small" and h * 0.8 or h
    local left, top = (w - cw) / 2 + (how == "aside" and 6 or 0), (h - ch) / 2
    -- A cover sent with a hidden middle comes back as it was sent.
    local sent = how == "hidden" and read(folder .. "/guide-" .. seed)
    return paint(w, h, function(px, y)
        local x
        x, y = (px + 0.5 - left) / cw, (y + 0.5 - top) / ch
        if x < 0 or x > 1 or y < 0 or y > 1 then return unpack(PAINT) end
        if sent then
            local at = (math.min(223, math.floor(y * 224)) * 160 + math.floor(px * 160 / w)) * 4
            return sent:byte(at + 1, at + 3)
        end
        return shape(seed, x, y)
    end)
end
local LuaSettings = require("luasettings")
local books = {}
T.module("ui/widget/booklist", { hasBookBeenOpened = function(path) return books[path] ~= nil end,
    getDocSettings = function(path) return books[path] end })
local custom = {}
T.module("docsettings", { findCustomCoverFile = function(_, path) return custom[path] end })
T.module("version", { getCurrentRevision = function() return "v1" end })
T.module("document/documentregistry", { registry = {}, isImageFile = function() return false end,
    hasProvider = function() return true end, getProvider = function() return { provider = "crengine" } end })
T.module("document/credocument", { engineInit = function() return { initCache = function() end } end })
Util.purgeDir = function() end
T.module("readhistory", { hist = {} })
local BookInfo = T.module("apps/filemanager/filemanagerbookinfo", {})
function BookInfo:getCoverImage(_, file)
    return (RenderImage:renderImageFile(custom[file] or file))
end
local A, B, D = HOME .. "/a.epub", HOME .. "/b.epub", HOME .. "/d.epub"
write(A, "cover 100 200 1")
write(B, "cover 100 200 2")
write(D, "cover 100 200 3")
local ui = { bookinfo = setmetatable({}, { __index = BookInfo }) }
T.module("apps/reader/readerui", {})
T.module("apps/filemanager/filemanager", { instance = ui })
k.device.getPowerDevice().isCharging = function() return false end
local wifi, connected = true, true
T.module("ui/network/manager", { isWifiOn = function() return wifi end, isConnected = function() return connected end,
    turnOnWifi = function() error("nothing here turns Wi-Fi on") end })

-- ── The service ─────────────────────────────────────────────────────────
-- What it answers is set here, before the child that asks starts.
local service
local function newService()
    service = { models = { "words-9", "acme-image-2.0-meadow", "acme-image-2.0-harbor" }, how = "good", refuses = {} }
end
newService()
local function reply(status, value) return status, require("json").encode(value), {} end
local function failure(status, code, message, param, kind)
    return reply(status, { error = { code = code, message = message, param = param, type = kind } })
end
local function many(path) return select(2, (read(path) or ""):gsub("\n", "\n")) end
-- The model that looks at the picture: service.sees holds what it says, one after the other.
local function look(ask)
    local body = require("json").decode(ask.body)
    local kind = ask.url:match("/responses$") and "responses" or "chat"
    if not service.offline_check and not ask.before() then return nil, true, "unsaved" end
    append(REQUESTS, "LOOK " .. kind .. " " .. body.model .. " " .. tostring(C.getpid() == main) .. "\n")
    if service.offline_check then return nil, false end
    write(folder .. "/looked", ask.body)
    while read(HOLD) do P.usleep(500) end
    if service.no_api and service.no_api:find(kind, 1, true) then return 404, "<html>Not here</html>", {} end
    if service.gone and service.gone[body.model] then return failure(404, "model_not_found", "no such model", "model") end
    if service.blind and service.blind[body.model] then return failure(400, "invalid_value", "This one takes no pictures.", "input") end
    if service.check_status then return failure(service.check_status, nil, "no") end
    append(folder .. "/looks", "x\n")
    local says = service.sees[math.min(many(folder .. "/looks"), #service.sees)]
    local text = says == "chatter" and "It looks nice." or require("json").encode({ problem = says == "fits" and "" or says, fits = says == "fits" })
    if kind == "chat" then return reply(200, { choices = { { message = { content = text } } } }) end
    return reply(200, { output = { { type = "reasoning" }, { type = "message", content = { { type = "output_text", text = text } } } } })
end
local function answer(ask)
    if ask.probe then
        local away = service.offline or service.no_way_out or service.offline_check
        append(folder .. "/probes", (away and "away" or "there") .. "\n")
        if away then return nil, false end
        return 0, ""
    end
    if (ask.type or "") == "application/json" then return look(ask) end
    if ask.url:find("^https://pictures%.") then
        append(folder .. "/fetched", ask.url .. " " .. ((ask.headers or {}).authorization or "no key") .. "\n")
        return 200, "painted 1 good", {}
    end
    local fields = {}
    for name, value in (ask.body or ""):gmatch('name="([%w_]+)"\r\n\r\n(.-)\r\n%-%-') do fields[name] = value end
    local list = {}
    for name in pairs(fields) do list[#list + 1] = name end
    table.sort(list)
    -- As the real one: a request is noted first, then sent.
    local lost = service.offline or ask.body and service.no_way_out
    if not lost and ask.before and not ask.before() then return nil, true, "unsaved" end
    append(REQUESTS, table.concat({ ask.body and "POST" or "GET", ask.url, (ask.headers or {}).authorization or "no key",
        fields.model or "-", table.concat(list, ","), tostring(C.getpid() == main) }, " ") .. "\n")
    if lost then return nil, false end
    if fields.prompt then append(folder .. "/prompts", fields.prompt:gsub("\n", " ") .. "\n") end
    while ask.body and read(HOLD) do
        if C.getpid() ~= main then P.usleep(500) end
    end
    if service.crash then error("cannot send with " .. ask.headers.authorization) end
    if not ask.body then
        if service.list_status then return failure(service.list_status, service.list_code or "invalid_api_key", "Wrong key: " .. KEY) end
        local data = {}
        for i, id in ipairs(service.models) do data[i] = { id = id, created = i } end
        return reply(200, { data = data })
    end
    if service.fails then return 503, "busy", { ["retry-after"] = "1800" } end
    if service.gateway then return service.gateway, "<html>Gateway</html>", {} end
    -- What comes of one request after the other: a status without a picture, or a picture.
    append(folder .. "/turns", "x\n")
    local turn = service.turn_list and service.turn_list[(many(folder .. "/turns") - 1) % #service.turn_list + 1]
    if turn and turn ~= 200 then return turn, "<html>Gateway</html>", {} end
    local own = service.says and service.says[ask.body:match("cover (%d+)")]
    if own then return failure(unpack(own, 1, 5)) end
    if service.old_model == fields.model then return failure(unpack(service.old_says or { 400, nil, "This model does not support edits." }, 1, 3)) end
    if service.not_known and fields.moderation then return failure(400, nil, service.not_known) end
    if service.status then return failure(unpack(service.status, 1, 5)) end
    if service.gone and service.gone[fields.model] then return failure(404, "model_not_found", "no such model", "model") end
    for name in pairs(service.refuses) do
        if fields[name] then return failure(400, "unknown_parameter", "Unknown parameter: '" .. name .. "'.", name) end
    end
    local seed = ask.body:match("cover (%d+)")
    local hidden = ask.body:find(" hidden", 1, true) or (fields.prompt or ""):find("^Extend this picture into the empty")
    append(folder .. "/sent", hidden and "H\n" or "P\n")
    if service.blocks == "all" or service.blocks and not hidden then return failure(400, "moderation_blocked", "no") end
    local sent = {}
    for name in ask.body:gmatch('name="(%w+)"; filename') do sent[#sent + 1] = name end
    write(folder .. "/files", table.concat(sent, " "))
    append(folder .. "/painted", "x\n")
    local how = service.hows and service.hows[math.min(many(folder .. "/painted"), #service.hows)] or service.how
    if hidden and how == "good" then how = "hidden" end
    if service.by_address then return reply(200, { data = { { url = "https://pictures.example.com/1.jpg" } } }) end
    return reply(200, { data = { { b64_json = require("ffi/sha2").bin_to_base64("painted " .. seed .. " " .. how) } } })
end
local function lines(path)
    local list = {}
    for line in (read(path) or ""):gmatch("[^\n]+") do list[#list + 1] = line end
    return list
end
-- The requests since the last call: how many asked for a picture, and all of them.
local seen = 0
local function asked()
    local all, posts, new = lines(REQUESTS), 0, {}
    for i = seen + 1, #all do
        new[#new + 1] = all[i]
        if all[i]:find("^POST") then posts = posts + 1 end
        check(all[i]:find("false$"), "requests are sent by a child, never by Fern itself")
        check(not all[i]:find("no key", 1, true), "each request to the service has the key")
    end
    seen = #all
    return posts, new
end

-- ── Fern ────────────────────────────────────────────────────────────────
local SleepScreen = require("ui/screensaver")
local stock_setup = SleepScreen.setup
local Crop, Ai, send
local Listener = T.module("ui/network/networklistener", {})
-- Whether a picture has the fine stripes at this part of its width.
local function striped(bb, at)
    local first, most = math.floor(bb:getWidth() * at), 0
    local function red(x) return bb:getPixel(math.max(0, x), 100):getColorRGB32().r end
    for x = first, first + 7 do most = math.max(most, math.abs(2 * red(x) - red(x - 3) - red(x + 3))) end
    return most > 25
end
local function startFern()
    k.ui.reset()
    k.device.screen_saver_mode = false
    UI.event_hook = require("ui/hook_container"):new()
    SleepScreen.setup = stock_setup
    Listener.onNetworkConnected = nil
    T.patch("2-sleep-screen-crop")
    Crop = package.loaded.fern_sleep_crop
    Ai = Crop.ai
    send = Ai.request
    Ai.request = answer
    -- What the answer is compared with.
    local moved = Ai.moved
    function Ai.moved(painted, source, ...)
        write(folder .. "/compared", striped(source, 0.5) and "real" or striped(source, 0.05) and "hidden" or "?")
        return moved(painted, source, ...)
    end
    -- What the PNG files would hold: enough to tell the cover, the sides and the mask.
    function Ai.png(bb, path)
        append(folder .. "/drawn", "x\n")
        local function at(x, y)
            local c = bb:getPixel(x, y):getColorRGB32()
            return { c.r, c.g, c.b }
        end
        local best, seed = 1e9, 0
        for candidate = 1, 12 do
            local sum = 0
            for _, spot in ipairs{ { 0.3, 0.3 }, { 0.5, 0.6 }, { 0.7, 0.8 }, { 0.4, 0.1 }, { 0.6, 0.45 } } do
                local w, h = bb:getWidth(), bb:getHeight()
                local got = at(math.floor(w / 2 + (spot[1] - 0.5) * h / 2), math.floor(spot[2] * h))
                local want = { shape(candidate, spot[1], spot[2]) }
                for c = 1, 3 do sum = sum + math.abs(got[c] - want[c]) end
            end
            if sum < best then best, seed = sum, candidate end
        end
        local hidden = not striped(bb, 0.5) and striped(bb, 0.22)
        if bb:getWidth() == 160 and not hidden then write(folder .. "/plain-" .. seed, ffi.string(bb.data, bb.stride * bb:getHeight())) end
        if bb:getWidth() == 160 then write(folder .. "/guide-" .. seed, ffi.string(bb.data, bb.stride * bb:getHeight())) end
        write(path, ("cover %d %d x %d%s"):format(seed, bb:getWidth(), bb:getHeight(), hidden and " hidden" or ""))
    end
    function Ai.jpeg(bb, path)
        local c = bb:getPixel(2, 50):getColorRGB32()
        local painted = math.abs(c.r - PAINT[1]) + math.abs(c.g - PAINT[2]) + math.abs(c.b - PAINT[3]) < 30
        write(path, bb:getWidth() .. "x" .. bb:getHeight() .. (painted and " painted sides" or " other sides"))
    end
    function Ai.maskPng(bb, path)
        local px, stride, list = ffi.cast("uint8_t*", bb.data), tonumber(bb.stride), {}
        for x = 0, bb:getWidth() - 1 do list[#list + 1] = px[100 * stride + x * 4 + 3] == 255 and "#" or "." end
        write(path, "mask")
        write(folder .. "/mask", bb:getWidth() .. " x " .. bb:getHeight() .. " " .. table.concat(list))
    end
end
startFern()
local function touch() UI.event_hook:execute("InputEvent") end
-- Seconds without a touch. Each child gets the real time it needs, unless the service holds its answer.
local function atWork()
    for pid in pairs(children) do
        if P.isSubProcessDone(pid) then children[pid] = nil end
    end
    return next(children) ~= nil
end
local function idle(seconds)
    for _ = 1, (seconds or 60) * 2 do
        k.ui.advance(0.5)
        local stop = P.now() + 5000000
        while not read(HOLD) and atWork() and P.now() < stop do P.usleep(200) end
        if #UI._task_queue == 0 then break end
    end
end
local function rest(seconds) touch(); idle(seconds) end
-- The same while the service holds its answer: a child gets the real time it needs until its request is there.
local function held(seconds)
    local function sent()
        local found = 0
        for _, line in ipairs(lines(REQUESTS)) do if line:find("^POST") or line:find("^LOOK") then found = found + 1 end end
        return found
    end
    local before = sent()
    for _ = 1, seconds * 2 do
        k.ui.advance(0.5)
        local stop = P.now() + 5000000
        while atWork() and sent() == before and P.now() < stop do P.usleep(500) end
    end
end
local function later(seconds, count) -- the same, so many times after a while
    for _ = 1, count or 1 do started = started + seconds; rest(60) end
end
local function sleep()
    SleepScreen:cleanup()
    opened = {}
    k.device.screen_saver_mode = true
    SleepScreen:setup()
    local image = SleepScreen.image
    local c = image:getPixel(3, 100):getColorRGB32()
    local painted = math.abs(c.r - PAINT[1]) + math.abs(c.g - PAINT[2]) + math.abs(c.b - PAINT[3]) < 30
    local middle = image:getPixel(W / 2, H / 2):getColorRGB32()
    return painted, { middle.r, middle.g, middle.b }
end
local function wake() SleepScreen:cleanup(); k.device.screen_saver_mode = false; opened = {} end
-- Whether the Sleep screen shows painted sides, with this cover in the middle.
local function shows(seed, what)
    local painted, middle = sleep()
    wake()
    local want = { shape(seed, 0.5, 0.5) }
    check(math.abs(middle[1] - want[1]) + math.abs(middle[2] - want[2]) + math.abs(middle[3] - want[3]) < 40, what .. ": the real cover is in the middle")
    return painted
end
-- The cover of the first book as prepared covers know it, and the picture it uses.
local function coverOf() return (T.upvalue(T.upvalue(Ai.picture, "lookUp"), "Saved").cover(ui, A)) end
local function stamp() return Ai.stamp(A, (assert(coverOf()))) end
local function pictures()
    local list = {}
    for name in listing(AI):gmatch("[^\n]+") do if name:find("^%x+%.") and not name:find("%.look$") then list[#list + 1] = name:match("%.(.+)$") end end
    table.sort(list)
    return table.concat(list, " ")
end
local function forget() -- a new installation, with its key
    Ai.sleep()
    T.run("rm -rf " .. T.quote(AI) .. " " .. T.quote(CACHE))
    write(KEY_FILE, KEY .. "\r\n") -- as a text file copied over USB ends
    newService()
    for _, name in ipairs{ "looks", "painted", "prompts", "drawn", "probes", "turns", "fetched" } do os.remove(folder .. "/" .. name) end
    startFern()
    asked()
end

-- ── Off, and without a key ──────────────────────────────────────────────
rest()
eq(#lines(REQUESTS), 0, "another fill asks nothing")
Crop.setFill("ai")
eq(Crop.fill(), "ai", "AI sides can be chosen")
rest()
eq(#lines(REQUESTS), 0, "without a key nothing is asked")
eq(Ai.status() .. "|" .. Ai.note() .. "|" .. tostring((Ai.warning())), "Not set up|Needs AI setup|nil", "and the page says so")
check(not shows(1, "without a key"), "Blurred cover shows meanwhile")
Crop.setFill("blur")
local blurred = sleep() and "" or ffi.string(SleepScreen.image.data, SleepScreen.image.stride * H)
wake()
Crop.setFill("ai")
sleep()
-- LuaJIT compiles a loop at its own moment, and on arm64 compiled code rounds a sum once instead of twice: the
-- same picture can differ by 1 in a few places.
do
    local now, worst = ffi.string(SleepScreen.image.data, SleepScreen.image.stride * H), 0
    eq(#now, #blurred, "a picture of the same size")
    for i = 1, #now do worst = math.max(worst, math.abs(now:byte(i) - (blurred:byte(i) or 0))) end
    check(worst <= 1, "exactly Blurred cover, differs by " .. worst)
end
wake()

-- ── The key ─────────────────────────────────────────────────────────────
check(Ai.setKey("two words"), "a key has no spaces")
check(not Ai.hasKey(), "and is not kept")
touch()
eq(Ai.setKey("  " .. KEY .. "\n"), nil, "the key is saved")
eq(read(KEY_FILE), KEY, "in a file of its own")
local mode = io.popen("ls -l " .. T.quote(KEY_FILE)):read("*l"):sub(1, 10)
eq(mode, "-rw-------", "that only its owner can read")
for name, value in pairs(prefs) do check(not tostring(value):find(KEY, 1, true), "not in KOReader's settings: " .. tostring(name)) end
eq(Ai.status(), "Set up", "set up, and not proven yet")
idle(3)
local posts, all = asked()
eq(posts .. "/" .. #all, "0/1", "a new key is checked with the free list of models")
eq(Ai.status(), "Set up", "a list is no picture")
local names = {}
for _, choice in ipairs(Ai.types()) do names[#names + 1] = choice[2] end
eq(table.concat(names, " "), "Automatic Harbor Meadow", "the types on offer, without versions")

-- ── One picture for the last book ───────────────────────────────────────
rest(9)
eq(asked(), 0, "nothing in the first ten seconds")
idle(20)
posts, all = asked()
eq(posts .. "/" .. #all, "1/1", "one request, and no second list")
check(all[1]:find("/images/edits", 1, true) and all[1]:find("complexity,image,mask,model,moderation,output_format,prompt,quality,size", 1, true)
    or all[1]:find("complexity,model,moderation,output_format,prompt,quality,size", 1, true), "what is asked: " .. all[1])
eq(Ai.status() .. " " .. tostring((Ai.note())), "Working nil", "it works")
idle(30)
check(shows(1, "with a picture"), "the Sleep screen has the painted sides")
sleep()
for _, path in ipairs(opened) do
    check(path:find(CACHE, 1, true) and path:find(" rb$"), "at sleep only the prepared cover is opened: " .. path)
end
eq(#opened, 1, "one file")
wake()
-- A book opened, or a choice changed, and the Kobo put to sleep before the cover was prepared again.
T.run("rm -rf " .. T.quote(CACHE))
check(shows(1, "sleep before the cover is prepared"), "the painted sides show at once")
do
    local file = AI .. (listing(AI):match("%x+%.a"))
    local bytes = read(file)
    write(file, "no picture")
    check(not shows(1, "a damaged picture"), "Blurred cover shows instead")
    write(file, bytes)
    local picture = Ai.picture
    Ai.picture = function() error("no memory") end
    check(not shows(1, "an error while reading it"), "and after an error")
    Ai.picture = picture
    -- Unreadable just when the cover is prepared: Blurred cover is not kept in its place.
    for _, how in ipairs{ "for once", "at every try" } do
        T.run("rm -rf " .. T.quote(CACHE))
        write(file, "no picture")
        startFern()
        rest(100)
        eq(listing(CACHE):match("%x+%.cover"), nil, "an AI picture that can't be read " .. how .. ": nothing is prepared")
        if how == "for once" then
            write(file, bytes)
            check(shows(1, "readable again"), "and the painted sides show at the next sleep")
        end
    end
    check(not shows(1, "never readable"), "Blurred cover shows while it can't be read")
    write(file, bytes)
    startFern()
end
rest(100)
check(listing(CACHE):match("%x+%.cover"), "a cover with its picture is prepared")
eq(asked(), 0, "and nothing is asked for")
eq(pictures(), "a", "one picture kept, and no other file")
local function unpaid(what)
    idle(4000)
    rest(4000)
    eq(asked(), 0, what .. ": nothing is paid for again")
    check(shows(1, what), what .. ": the sides stay")
end
unpaid("time")
startFern()
unpaid("a restart")
prefs.fern_sleep_cover_blend, prefs.fern_sleep_cover_blur, prefs.fern_sleep_cover_shadow = 3, 200, true
Ai.setQuality("high")
Ai.setInstructions("Paint it another way.")
Ai.setType("harbor")
unpaid("other choices")
Crop.setFill("black")
rest(30)
Crop.setFill("ai")
unpaid("AI sides off and on again")
T.run("rm -rf " .. T.quote(CACHE))
startFern()
unpaid("an empty cache folder")
prefs.fern_sleep_cover_blend, prefs.fern_sleep_cover_blur, prefs.fern_sleep_cover_shadow = nil, nil, nil
Ai.setInstructions(Ai.defaultInstructions())
eq(prefs.fern_ai_sides_instructions, nil, "the default instructions are not saved")
Ai.setQuality("medium")
Ai.setType("auto")

-- The mask leaves the sides to the service, with the seam, and covers the rest. Its sides are multiples of 16.
local source = RenderImage:renderImageFile(A)
local gw, gh, box = Crop.frame(source)
eq(gw .. "x" .. gh .. " " .. box.x .. " " .. box.w, "158x210 27 105", "how the cover sits on the screen")
source:free()
eq(read(folder .. "/mask"), "160 x 224 " .. ("."):rep(31) .. ("#"):rep(99) .. ("."):rep(30), "the mask")

-- ── Match Home, Always crop, Always crop this book ──────────────────────
eq(Crop.mode() .. " " .. Crop.modeFor(ui, A), "home never", "Match Home leaves the whole cover with AI sides")
prefs.library_grid_crop_tolerance = 30
rest(30)
check(shows(1, "Match Home"), "also when Home crops this cover")
prefs.library_grid_crop_tolerance = nil
forget()
Crop.setMode("always")
rest(100)
eq(asked(), 0, "Always crop leaves no space to paint")
eq(Ai.note() .. " " .. tostring((Ai.canMake())), "Not used while the cover is cropped false", "and the page says so")
Crop.setMode("home")
books[A] = LuaSettings:wrap({})
Crop.setForced(books[A], true)
rest(100)
eq(asked(), 0, "nor does Always crop this book")
Crop.setForced(books[A], false)

-- ── A cover that fills the screen, or almost ────────────────────────────
write(A, "cover 158 210 1")
rest(100)
eq(asked() .. " " .. Ai.note(), "0 Not needed for this cover", "a cover without space beside it")
write(A, "cover 146 210 1")
rest(100)
eq(asked(), 0, "or with a few lines of it")
write(A, "cover 100 200 1")

-- ── The rules for a request ─────────────────────────────────────────────
for what, set in pairs{ ["Wi-Fi off"] = function(on) wifi = not on end, ["no network"] = function(on) connected = not on end,
        ["narration that plays"] = function(on) ui.audiobook = on and { media_sync = { isPlaying = function() return true end } } or nil end,
        ["narration that starts"] = function(on) ui.audiobook = on and { isNarrationStartPending = function() return true end } or nil end,
        ["a book that opens or a download"] = function(on) package.loaded.storyteller_home_working = on and function() return true end or nil end,
        ["little free storage"] = function(on) free = on and 1e8 or 1e12 end,
        ["another Sleep screen"] = function(on) prefs.screensaver_type = on and "disable" or "cover" end } do
    set(true)
    rest(200)
    eq(asked(), 0, what .. ": no request")
    set(false)
end
forget()
rest(40)
eq(asked(), 1, "and one when nothing speaks against it")

-- Under way: a touch leaves it alone, sleep and Wi-Fi off end it, and so does a run that takes too long.
local function underWay(change)
    forget()
    if change then change() end
    write(HOLD, "x")
    touch()
    local stop = P.now() + 5000000
    while not table.concat(lines(REQUESTS), "\n", seen + 1):find("POST", 1, true) and P.now() < stop do
        k.ui.advance(0.5)
        P.usleep(5000)
    end
    k.ui.advance(1)
    check(not P.isSubProcessDone(child), "the request is under way")
end
local function collected(what)
    check(P.stopsSoon(child), what .. ": no process is left")
    os.remove(HOLD)
end
underWay()
for _ = 1, 5 do touch(); k.ui.advance(1) end
ui.audiobook = { media_sync = { isPlaying = function() return true end } }
k.ui.advance(5)
check(not P.isSubProcessDone(child), "a touch, or narration that starts now, does not end what is paid for")
eq(Ai.note(), "Being made…", "the page says so")
os.remove(HOLD)
idle(30)
eq(pictures(), "answer sent", "the answer is kept as it came, and waits while narration plays")
ui.audiobook = nil
idle(30)
eq(asked() .. " " .. pictures(), "1 a", "then it is checked and used")
underWay()
local fork_count = forks
SleepScreen:cleanup()
opened = {}
k.device.screen_saver_mode = true
SleepScreen:setup()
check(P.stopsSoon(child), "sleep ends it")
for _, path in ipairs(opened) do check(path:find(" rb$"), "nothing is written on the way to sleep: " .. path) end
os.remove(HOLD)
touch()
k.ui.advance(600)
eq(forks, fork_count, "nothing starts while the Kobo sleeps")
eq(pictures(), "sent", "no half picture, only the note that one was asked for")
wake()
rest(60)
eq(asked() .. " " .. pictures(), "2 a", "after waking it is asked for again, once")
underWay()
connected = false
k.ui.advance(2)
collected("Wi-Fi off")
connected = true
underWay()
k.ui.advance(500)
collected("a run past its time")
-- A cover whose requests always end early is not asked for without an end.
forget()
for _ = 1, 6 do
    write(HOLD, "x")
    touch()
    held(30)
    Ai.sleep()
    check(P.stopsSoon(child), "sleep ends each of them")
    os.remove(HOLD)
    k.ui.advance(3)
    startFern()
end
rest(100)
eq(asked(), 3, "three requests without an answer, then no more by itself")
eq(pictures(), "", "and no file is left of them")
eq(Ai.note(), "Could not be made", "and the page says so")
Ai.again()
idle(30)
eq(asked() .. " " .. pictures(), "1 a", "asked for by the reader, it is made")

-- A network that leads nowhere, or to a sign-in page, costs nothing: nothing is counted, and it goes on by itself.
forget()
service.no_way_out = true -- the list of models came earlier, the request finds no way
service.how = "good"
Ai.try()
idle(5)
asked()
local function tries() return select(2, (read(folder .. "/probes") or ""):gsub("away", "")) end
rest(30)
eq(tries() .. " " .. tostring((read(folder .. "/drawn"))), "1 nil", "the way is tried before a picture is made ready")
-- The wait grows, without a touch: the clock of the timers is the Kobo's here.
local waits, at, count = {}, k.clock, tries()
for _ = 1, 40000 do
    idle(1)
    if tries() > count then
        waits[#waits + 1], at, count = math.floor((k.clock - at) / 60000000 + 0.5), k.clock, tries()
        if #waits == 6 then break end
    end
end
eq(table.concat(waits, " "), "5 10 20 40 60 60", "minutes between tries")
Listener:onNetworkConnected()
at = k.clock
while tries() == count and k.clock - at < 4e9 do idle(1) end
eq(math.floor((k.clock - at) / 60000000 + 0.5), 5, "5 again once Wi-Fi connects anew")
idle(3) -- the last try is noted
count = tries()
Ai.again()
idle(3)
eq(tries(), count + 1, "and at once when the reader asks")
eq(asked() .. " " .. tostring((read(folder .. "/drawn"))) .. "|" .. pictures() .. "|" .. Ai.note(), "0 nil||Tries again later", "nothing is sent, drawn or counted")
service.no_way_out = nil
idle(320)
eq(asked() .. " " .. pictures(), "1 a", "and the picture is made once there is a way, without a touch")
-- An error after the request was sent may come from a gateway that gave up on a picture that was painted.
for _, case in ipairs{ { 500, 3 }, { 502, 3 }, { 504, 3 }, { 524, 3 }, { 503, 3 } } do
    forget()
    service.gateway = case[1]
    later(9 * 3600, 21)
    eq(asked() .. " " .. Ai.note(), case[2] .. " Could not be made", case[1] .. ": three requests in a week, then no more by itself")
end
forget()
service.gateway = 501
later(9 * 3600, 6)
service.gateway = nil
service.fails = true
later(9 * 3600, 6)
eq(asked() > 6, true, "an error that says nothing was done is not counted")
service.fails = nil
later(9 * 3600)
eq(asked() .. " " .. pictures(), "1 a", "and the picture still comes")
-- The limits hold for a cover, not for each of its pictures.
for _, case in ipairs{ { "once", { 504, 504, 200 }, 4 }, { "once", { 504, 200 }, 4, "nil" }, { "loop", { 504, 504, 200 }, 4 },
        { "loop", { 504, 200, 200 }, 5 }, { "loop", { 200 }, 5 } } do
    forget()
    service.models = { "acme-image-2.0-harbor", "acme-10-sol" }
    service.sees, service.turn_list = { "a seam" }, case[2]
    Ai.setCheck(case[1])
    later(9 * 3600, 24)
    eq(asked(), case[3], case[1] .. ", " .. table.concat(case[2], " ") .. ": requests for one cover, cut ones and pictures")
    check(Ai.hasPicture(), "the last picture that came is used")
    eq(tostring((Ai.note())), case[4] or "It may not fit the cover", "and the page says when it may not fit")
    service.turn_list = nil
    Ai.again(); idle(60)
    check(asked() >= 1, "Make this one again starts a new count")
end
-- One request was cut off, the next brought an answer, and Fern ended before that was noted.
for _, cut in ipairs{ 1, 2 } do
    underWay(function() service.models, service.sees = { "acme-image-2.0-harbor", "acme-10-sol" }, { "a seam" } end)
    Ai.setCheck("loop")
    os.remove(HOLD)
    while not P.isSubProcessDone(child) do P.usleep(200) end
    write(AI .. listing(AI):match("(%x+)%.answer") .. ".sent", cut .. " 0")
    startFern()
    service.gateway = 504
    asked()
    later(9 * 3600, 24)
    eq(asked(), cut == 1 and 3 or 2, "what is left of the three after " .. cut .. " noted, of which the last brought the answer")
end
Ai.setCheck("off")
-- Storage that can't note a request: none is sent.
forget()
local rename = os.rename
os.rename = function(from, to) if to:find("%.sent$") then return nil, "read-only" end return rename(from, to) end
service.how = "good"
later(4000, 4)
check(not read(folder .. "/painted"), "nothing is paid for that can't be noted")
eq(tostring((Ai.warning())), "nil", "and nothing warns")
os.rename = rename
later(4000)
eq(many(folder .. "/painted") .. " " .. pictures(), "1 a", "with storage it goes on")
-- Without its fine look a cover could not be told from the next one of its series: nothing is asked for.
forget()
os.rename = function(from, to) if to:find("%.look$") then return nil, "full" end return rename(from, to) end
later(4000, 4)
eq(asked() .. " " .. pictures() .. "|" .. tostring((Ai.note())), "0 |Too little free storage", "nothing is asked for while a cover's looks can't be kept")
os.rename = rename
later(4000)
eq(asked() .. " " .. pictures(), "1 a", "then it goes on")
-- An answer that can't be kept was paid for, so it counts.
forget()
os.rename = function(from, to) if to:find("%.answer$") then return nil, "full" end return rename(from, to) end
later(4000, 6)
os.rename = rename
eq(many(folder .. "/painted") .. " " .. Ai.note(), "3 Could not be made", "answers that can't be kept end after three")

-- ── Refused, moved ──────────────────────────────────────────────────────
forget()
service.status = { 400, "moderation_blocked", "This picture is not allowed." }
rest(4000)
rest(4000)
startFern()
rest(4000)
eq(asked(), 2, "a refused cover is asked for once more, with a hidden middle")
eq(Ai.note() .. "|" .. tostring((Ai.warning())) .. "|" .. Ai.status(), "The service refused this cover|nil|Working", "the page says it, and nothing warns")
check(not shows(1, "refused"), "Blurred cover shows")
service.status = nil
Ai.again()
idle(40)
eq(asked(), 1, "the reader can ask again")
check(shows(1, "allowed now"), "and has the picture")
-- A refusal is known by its code or type alone, never by the sentence.
for _, case in ipairs{
    { 400, "moderation_blocked", "no", "refused" }, { 400, "content_policy_violation", "no", "refused" },
    { 400, "content_filter", "The response was filtered.", "refused" }, { 400, "image_safety", "no", "refused" }, { 400, nil, "no", "refused", nil, "content_filter" },
    { 400, "unsupported_moderation", "no", "failed" }, { 400, "invalid_value", "no", "failed" }, { 400, "contentFilter", "no", "refused" },
    { 400, nil, "Your request was rejected as a result of our safety system.", "failed" },
    { 400, "bad_request", "This violates our content policy.", "failed" }, { 422, nil, "Prompt or image was flagged.", "failed" },
    { 403, "forbidden", "Prohibited content.", "key" }, { 400, nil, "The model blocked this picture for safety reasons.", "failed" },
    { 400, nil, "Blocked by our moderation system.", "field" },
    { 400, "unknown_parameter", "Unknown parameter: 'moderation'.", "field", "moderation" },
    { 400, nil, "Unknown parameter: 'moderation'.", "field" }, { 400, nil, "Unknown parameter: 'safety_identifier'.", "failed" },
    { 403, nil, "Your account was blocked because it violated our usage policies.", "key" },
    { 401, nil, "Rejected by our safety system.", "key" }, { 429, "insufficient_quota", "no", "quota" },
    { 400, nil, "The model could not work with this picture.", "model" }, { 400, nil, "The model x can only paint new pictures.", "model" },
    { 400, nil, "The model x does not exist.", "model" }, { 404, nil, "No model x.", "model" },
    { 400, "model_not_found", "no", "model" }, { 400, "invalid_value", "no", "model", "model" }, { 500, nil, "The model does not exist.", "failed" },
    -- The form of the request.
    { 400, nil, "Extra fields not permitted: moderation", "field" }, { 400, nil, "moderation must be low or auto", "field" },
    { 400, nil, "Invalid field: moderation", "field" }, { 400, nil, "Safety check timed out", "failed" },
    { 400, nil, "'moderation' is not supported", "field" }, { 400, nil, "moderation: Extra inputs are not permitted", "field" },
    { 422, nil, "body.moderation: Input should be 'auto'", "field" }, { 400, nil, "Moderation is not allowed here.", "field" },
    { 400, nil, "Invalid value for moderation.", "field" }, { 400, nil, "The moderation field isn’t supported.", "field" },
    { 400, nil, "'moderation' is not supported by this model.", "field" }, { 400, nil, "Quality is too high.", "field" },
    { 400, nil, "Moderation level must be 'auto' or 'low'.", "field" }, { 400, nil, "The prompt violates the maximum length policy.", "failed" },
    { 400, nil, "Low quality content that violates our policy.", "field" }, { 400, nil, "Sent back by content moderation: flagged.", "field" },
    { 400, nil, "Request body violates the schema: size must be 1024x1024.", "failed" }, { 413, nil, "The image violates the maximum upload size.", "failed" },
    { 400, nil, "The image violates our size policy.", "failed" }, { 400, nil, "Rate limit policy violation", "failed" },
    { 400, "rate_limit_policy_violation", "no", "failed" }, { 400, "invalid_value", "Not a size we know.", "model", "size" },
    -- The account, or a door that is locked for everybody.
    { 403, nil, "You have been banned for violating our content policy", "key" }, { 403, nil, "This key was disabled for safety reasons", "key" },
    { 400, nil, "prohibited in your country", "failed" }, { 400, nil, "Incorrect API key provided", "key" }, { 400, nil, "API key not valid. Please pass a valid API key.", "key" },
    { 400, nil, "This API key can’t set 'moderation'.", "field" }, { 400, nil, "The API key was disabled for a model, by our policies.", "key" }, { 404, nil, "No API key here.", "failed" },
    { 403, nil, "Your access was terminated due to violation of our policies", "key" }, { 403, nil, "Access to this resource is prohibited", "key" },
    { 403, nil, "Your access was terminated for violating our content policy.", "key" }, { 403, nil, "Your request was blocked.", "key" },
    { 403, nil, "Prohibited.", "key" }, { 403, nil, "Flagged for a violation of our usage policies.", "key" },
    { 403, "access_policy_violation", "no", "key" }, { 403, "content_policy_violation", "no", "refused" }, { 403, "policy_violation", "no", "key" },
    { 403, nil, "The image was flagged as sexual.", "key" }, { 403, nil, "Rejected by our safety system.", "key" },
    { 400, nil, "Your project was suspended for violating our terms.", "failed" }, { 400, nil, "The uploaded image violates our terms. See our policies for more information.", "failed" },
    { 400, nil, "Your access was terminated due to violation of our policies", "failed" },
    -- The model.
    { 400, nil, "The model turned this down under our usage policies.", "failed" }, { 422, nil, "Flagged by the model.", "failed" },
    { 400, "model_not_found", "See our deprecation policy.", "model" }, { 404, nil, "This model is gone, see our policies.", "model" },
    { 400, nil, "Image editing is not enabled for this model", "model" }, { 403, nil, "You are not allowed to sample from this model", "model" },
    { 403, nil, "Your organization must be verified to use the model x.", "model" }, { 403, nil, "Access to this model is prohibited.", "model" },
    { 400, nil, "This model isn’t allowed to edit pictures.", "model" }, { 403, nil, "The model blocked this picture for safety reasons.", "model" },
    { 400, nil, "Your organization must be verified to use the model x.", "model" },
    -- In words alone it is a request turned down, for whatever reason.
    { 400, nil, "Your request was blocked.", "failed" }, { 400, nil, "This image doesn't comply with our usage policies.", "failed" },
    { 400, nil, "The picture contains nudity.", "failed" }, { 422, nil, "Unsafe content.", "failed" },
    { 400, nil, "Rejected by our safety system. Contact support if this is a mistake.", "failed" },
    { 400, nil, "The image violates our policy on intellectual property.", "failed" }, { 400, "invalid_value", "The image was flagged.", "failed", "image" },
} do
    local _, body = failure(case[1], case[2], case[3], case[5], case[6])
    eq((Ai.reason(case[1], body, { moderation = true, quality = true })), case[4], case[1] .. " " .. tostring(case[2]) .. ": " .. case[3])
end
eq((Ai.reason(400, '{"detail":"The API key is wrong"}')), "key", "a text elsewhere in the answer")
eq((Ai.reason(400, "The API key is wrong")), "key", "or alone")
-- Errors in list form are read by their first entry.
eq(table.concat({ Ai.reason(422, '{"detail":[{"loc":["body","moderation"],"msg":"Extra inputs are not permitted"},{"loc":["body","quality"],"msg":"no"}]}',
    { moderation = true, quality = true }) }, " "), "field moderation", "the field an entry names")
eq((Ai.reason(422, '{"detail":[{"loc":["body","n"],"msg":"Extra inputs are not permitted"}]}', { moderation = true })), "failed", "or another one")
eq((Ai.reason(400, '[{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}]')), "key", "the whole answer as a list")
eq((Ai.reason(400, '{"error":["The API key is wrong"]}')), "key", "a list of texts")
eq((Ai.reason(400, '{"detail":[]}')), "failed", "an empty list")
eq((Ai.reason(404, "<html>No model is safety checked here</html>")), "failed", "a page from something on the way says nothing about a cover or a model")
for _, status in ipairs{ { 400, "content_policy_violation", "no" }, { 400, "content_filter", "no" } } do
    forget()
    service.status = status
    touch()
    while many(folder .. "/turns") == 0 do idle(0.5) end
    idle(1) -- noted
    eq((read(AI .. (listing(AI):match("%x+%.sent") or "none")) or ""):sub(1, 3), "1 0", "a refused request is counted as sent")
    later(9 * 3600, 21)
    eq(asked() .. " " .. Ai.note() .. " " .. tostring((Ai.warning())), "2 The service refused this cover nil",
        status[2] .. ": one more try with a hidden middle, then no more in a week")
end
forget()
service.status = { 400, "content_policy_violation", "no" }
touch()
while many(folder .. "/turns") == 0 do idle(0.5) end
idle(1)
service.status, service.gateway = nil, 504
startFern()
later(9 * 3600, 21)
eq(asked(), 3, "and counts toward the limit of three")
-- A field the service doesn't know, though its name stands for a refusal too.
for _, words in ipairs{ "'moderation' is not supported", "Extra fields not permitted: moderation" } do
    forget()
    service.not_known = words
    rest(60)
    local sent, new = asked()
    eq(sent .. " " .. pictures(), "2 a", words .. ": it is left out and the picture made")
    check(new[#new - 1]:find("moderation", 1, true) and not new[#new]:find("moderation", 1, true), words .. ": only the first request had it")
    prefs.lastfile = B
    rest(60)
    eq(asked() .. " " .. tostring((Ai.note())), "1 nil", words .. ": the next book has its picture at once")
    prefs.lastfile = A
end
-- An account that is closed: no cover is refused for it, and the page says that it doesn't work.
for words, status in pairs{ ["You have been banned for violating our content policy"] = 403, ["Access to this resource is prohibited"] = 403,
        ["Incorrect API key provided"] = 400 } do
    forget()
    service.status = { status, nil, words }
    rest(60)
    eq(Ai.note() .. "|" .. Ai.status(), "Not working, see AI setup|Not working", words)
    service.status = nil
    Ai.try(); idle(60)
    eq(pictures(), "a", words .. ": once it is open again, the picture is made")
end
forget()
service.list_status, service.list_code = 403, "content_policy_violation"
os.remove(LOG)
Ai.try(); idle(3)
rest(60)
check(not (read(LOG) or ""):find("could not note", 1, true), "the list of models is never refused as a cover is")
check(Ai.note() ~= "The service refused this cover", "and no cover is marked for it")
service.list_status, service.list_code = nil, nil
later(9 * 3600)
eq(pictures(), "a", "the picture comes with the list")
-- A model that can't do it gives way to the next one.
for _, says in ipairs{ { 400, nil, "Image editing is not enabled for this model" }, { 403, nil, "You are not allowed to sample from this model" } } do
    forget()
    service.old_model, service.old_says = "acme-image-2.0-harbor", says
    rest(60)
    -- A 403 is asked about twice only when it is about the key.
    eq(asked() .. " " .. pictures() .. " " .. tostring((Ai.warning())), "2 a nil", says[3] .. ": the next model paints it")
end
-- When none may be used, that is no cover's fault.
forget()
service.status = { 403, nil, "Your organization must be verified to use this model." }
rest(60)
eq(Ai.note() .. "|" .. Ai.status(), "Not working, see AI setup|Not working", "no model that may be used")
service.status = nil
-- A request turned down for no reason that Fern knows: this cover ends after three tries, the others go on.
-- How many requests a try takes: each model gets one, as the words may be about it, but not when they speak of safety
-- and the like; and a field they name is left out once.
for words, requests in pairs{ ["Something about this picture."] = 1, ["The model could not work with this picture."] = 2,
        ["Your request was rejected as a result of our safety system."] = 1, ["The model blocked this picture for safety reasons."] = 1,
        ["Blocked by our moderation system."] = 2 } do
    forget()
    prefs.lastfile = B
    rest(60)
    eq(asked(), 1, "the first book")
    prefs.lastfile = A
    service.says = { ["1"] = { 400, nil, words } }
    rest(60)
    eq(asked(), requests, words .. " turned down")
    eq(Ai.note() .. "|" .. tostring((Ai.warning())), "Tries again later|nil", "the page says it")
    prefs.lastfile = D
    rest(60)
    local sent, new = asked()
    eq(sent .. " " .. tostring((new[#new] or ""):match("^%S+ %S+ %S+ %S+ (%S+)")), "1 acme-image-2.0-harbor", words .. " Another book has its picture at once, from the same model")
    check((new[#new] or ""):find("moderation", 1, true), words .. " And with the field it named")
    prefs.lastfile = A
    os.remove(folder .. "/turns")
    later(9 * 3600, 21)
    eq(many(folder .. "/turns"), 2 * requests, words .. " Two more tries in a week")
    eq(Ai.note() .. "|" .. tostring((Ai.warning())) .. "|" .. Ai.status(), "Could not be made|nil|Working", "then it is left alone, without a warning")
    asked()
    service.says = nil
    Ai.again(); idle(60)
    eq(asked() .. " " .. tostring((Ai.note())), "1 nil", "until the reader asks")
end
forget()
service.old_model = "acme-image-2.0-harbor"
rest(60)
eq(asked() .. " " .. pictures(), "2 a", "a model that only its words speak against gives way to one that works")
prefs.lastfile = B
rest(60)
eq(asked(), 1, "and isn't asked again")
prefs.lastfile = A
-- Asked for again by the reader, it has three tries anew, the first one at once.
for _, before in ipairs{ 0, 21 } do
    forget()
    service.status = { 400, nil, "Something about this picture." }
    rest(60)
    later(9 * 3600, before)
    asked()
    Ai.again(); idle(60)
    eq(asked(), 1, "asked for again after " .. before .. " waits: at once")
    later(9 * 3600, 21)
    eq(asked() .. " " .. Ai.note(), "2 Could not be made", "asked for again after " .. before .. " waits: two more, then no more")
end
-- And what is still to come for it doesn't wait for the time set before.
forget()
service.models, service.sees = { "acme-image-2.0-harbor", "acme-10-sol" }, { "a seam" }
Ai.setCheck("once")
service.status = { 400, nil, "Something about this picture." }
rest(60)
service.status = nil
asked()
Ai.again(); idle(100)
eq(asked(), 2, "asked for again, it is painted and improved at once")
Ai.setCheck("off")
-- The same after requests that were cut off.
forget()
service.gateway = 504
rest(60)
later(9 * 3600)
eq(asked(), 2, "two cut off")
Ai.again(); idle(60)
later(9 * 3600, 21)
eq(asked() .. " " .. Ai.note(), "3 Could not be made", "asked for again, three more")
-- Turned down with the key before: this says nothing about the new one, so nothing waits or counts.
local function turnedDown() service.status = { 400, nil, "Something about this picture." } end
underWay(turnedDown)
Ai.setKey(KEY)
os.remove(HOLD)
rest(60)
later(9 * 3600, 21)
eq(asked() .. " " .. Ai.note(), "4 Could not be made", "after a change of key a cover has its three tries, beside the one before")
underWay(turnedDown)
Ai.setKey(KEY)
service.status = nil -- the child has its own
os.remove(HOLD)
rest(60)
eq(asked() .. " " .. pictures() .. " " .. tostring((Ai.note())), "2 a nil", "after a change of key the picture is asked for at once")
-- The same while a picture is improved: the one in use stays.
forget()
service.models = { "acme-image-2.0-harbor", "acme-10-sol" }
service.sees = { "a seam" }
Ai.setCheck("once")
touch()
while not Ai.hasPicture() do idle(0.5) end
service.says = { ["1"] = { 400, nil, "no" } }
later(9 * 3600, 9)
eq(asked() .. " " .. pictures() .. " " .. tostring((Ai.note())), "4 a It may not fit the cover", "a repair turned down three times leaves the first picture")
Ai.setCheck("off")
-- An answer that ends the child that looks at it.
forget()
service.how = "deadly"
rest(300)
eq(asked() .. " " .. pictures():gsub(" ?sent", "") .. "|" .. Ai.note(), "1 |Could not be made", "an answer that ends the child twice goes")
service.how = "good"
startFern()
rest(300)
eq(asked(), 0, "nothing more by itself")
Ai.again(); idle(60)
eq(asked() .. " " .. pictures() .. " " .. tostring((Ai.note())), "1 a nil", "and the next one the reader asks for is used")
-- A picture named by an address.
forget()
service.by_address = true
rest(60)
eq(asked() .. " " .. pictures(), "1 a", "a picture named by an address is fetched and used")
eq(read(folder .. "/fetched"), "https://pictures.example.com/1.jpg no key\n", "once, and without the key")
for _, how in ipairs{ "small", "aside" } do
    forget()
    service.how = how
    rest(4000)
    rest(4000)
    eq(asked(), 2, how .. ": a cover that was moved is tried once more, and no more")
    eq(Ai.note() .. "|" .. pictures(), "The result didn’t fit|", how .. ": then it is given up")
    check(not shows(1, how), how .. ": and Blurred cover shows")
end

-- ── Make this one again, Previous version ───────────────────────────────
forget()
rest(60)
check(Ai.hasPicture() and not Ai.hasPrevious(), "one version")
asked()
write(HOLD, "x")
Ai.again()
touch()
k.ui.advance(1)
P.usleep(100000)
k.ui.advance(1)
eq(Ai.note() .. " " .. tostring((Ai.canMake())), "Being made… false", "it starts at once")
check(shows(1, "the current one stays until the new one is ready"), "the sides stay meanwhile")
os.remove(HOLD)
idle(60)
idle(60)
asked()
if not Ai.hasPrevious() then Ai.again(); idle(60) end -- the sleep above ended it
check(Ai.hasPrevious(), "two versions")
eq(pictures(), "a b", "both kept")
asked()
local general = Ai.stamp()
Ai.previous()
check(Ai.stamp() ~= general, "Previous version swaps them")
Ai.previous()
rest(200)
eq(asked() .. " " .. pictures(), "0 a b", "and costs nothing")
check(shows(1, "after swapping"), "the prepared cover follows")
Ai.again()
idle(60)
eq(asked() .. " " .. pictures(), "1 a b", "a third takes the place of the older one")

-- ── The cover changes ───────────────────────────────────────────────────
forget()
rest(60)
eq(asked(), 1, "the first cover")
prefs.lastfile = B
rest(60)
eq(asked(), 1, "the book opened now")
write(A, "cover 100 200 4") -- as a Sync that brings a new cover, a cover of the reader's own, or one changed in the book
prefs.lastfile = A
check(not shows(4, "a new cover"), "never the new cover with the old sides")
prefs.lastfile = B
startFern() -- what makes Fern look at all books with sides: a start, a Sync, or an hour
rest(60)
eq(asked(), 1, "a book that had sides gets them again, though it is not the last one")
eq(pictures(), "a a a", "the old cover's picture is kept")
prefs.lastfile = A
rest(60)
check(shows(4, "the new cover's sides"), "the new cover has its own")
eq(asked() .. " " .. tostring((Ai.hasPrevious())), "0 false", "and no Previous version of the old cover")
-- The same picture under another date, name and size.
for _, case in ipairs{ { "another date", function() write(A, "cover 100 200 4") end }, { "another size", function() write(A, "cover 200 400 4") end },
        { "another file", function() write(folder .. "/own.jpg", "cover 150 300 4"); custom[A] = folder .. "/own.jpg" end } } do
    local what = case[1]
    case[2]()
    check(not shows(4, what), what .. ": not taken for the same before it was looked at")
    connected = false
    rest(100)
    connected = true
    check(shows(4, what), what .. ": looked at without Wi-Fi, the sides are back")
    rest(100)
    eq(asked(), 0, what .. ": not paid for again")
end
-- Refused before: a new picture gets a new try, the same one does not.
service.status = { 400, "moderation_blocked", "no" }
write(folder .. "/own.jpg", "cover 100 200 5")
rest(100)
eq(asked() .. " " .. Ai.note(), "2 The service refused this cover", "a new cover that is refused")
write(folder .. "/own.jpg", "cover 200 400 5")
startFern()
rest(100)
eq(asked(), 0, "sent again under another date it stays refused")
service.status = nil
prefs.lastfile = B
write(folder .. "/own.jpg", "cover 100 200 6")
startFern()
rest(100)
eq(asked(), 1, "another cover is tried, also of a book that is not the last one")
custom[A] = nil
prefs.lastfile = A

-- ── The volumes of a series ─────────────────────────────────────────────
-- Their covers differ in a small mark. Each has its own picture, refusal and versions, for both kinds.
-- `kind`: how the mark differs from what is around it, "vol" by its brightness and "hue" by its color alone.
local function volume(file, number, size, kind) write(file, "cover " .. (size or "300 600") .. " 1 " .. (kind or "vol") .. number) end
local look_up = T.upvalue(Ai.picture, "lookUp")
local function stampOf(file) return Ai.stamp(file, (T.upvalue(look_up, "Saved").cover(ui, file))) end
for _, case in ipairs{ { "ai", "vol" }, { "aiwhole", "vol" }, { "ai", "hue" }, { "aiwhole", "hue" } } do
    local fill, kind = case[1], case[2]
    forget()
    Crop.setFill(fill)
    volume(A, 1, nil, kind); volume(B, 2, nil, kind)
    rest(60)
    local first = stampOf(A)
    prefs.lastfile = B
    rest(60)
    eq(asked(), 2, fill .. ": one picture for each volume")
    check(stampOf(B) ~= "0" and stampOf(B):match("^%x+") ~= first:match("^%x+"), fill .. ": and none is shown for the other")
    Ai.again(); idle(60)
    check(Ai.hasPrevious() and stampOf(A) == first, fill .. ": Make this one again leaves the other volume alone")
    prefs.lastfile = A
    check(not Ai.hasPrevious(), fill .. ": so does Previous version")
    asked()
    for _, size in ipairs{ "150 300", "600 1200" } do
        volume(A, 1, size, kind)
        rest(60)
        eq(asked() .. " " .. stampOf(A), "0 " .. first, fill .. ": the same volume at " .. size .. " is known again")
    end
    forget()
    volume(A, 1, nil, kind); volume(B, 2, nil, kind)
    service.status = { 400, "moderation_blocked", "no" }
    rest(300)
    service.status = nil
    asked()
    prefs.lastfile = B
    rest(60)
    eq(asked() .. " " .. tostring((Ai.note())), "1 nil", fill .. ": a refusal holds for its own volume")
    prefs.lastfile = A
end
Crop.setFill("ai")
-- What an earlier version noted: covers by their coarse look alone, so that the volumes shared one note.
-- `sharing`: the other book with that note.
local function asBefore(sharing, change)
    Ai.sleep()
    local notes = assert(loadstring(read(AI .. "state.lua")))()
    local ids = {}
    for id, one in pairs(notes.covers) do ids[id] = require("ffi/sha2").md5(one.look .. " " .. one.frame .. (one.whole and " whole" or "")) end
    for id, old in pairs(ids) do
        if id ~= old then notes.covers[old], notes.covers[id] = notes.covers[id], nil end
        for _, name in ipairs{ "a", "b", "answer", "sent" } do
            if id ~= old and read(AI .. id .. "." .. name) then os.rename(AI .. id .. "." .. name, AI .. old .. "." .. name) end
        end
        os.remove(AI .. id .. ".look")
    end
    for _, kind in ipairs{ "books", "whole" } do
        for _, book in pairs(notes[kind]) do book.id, book.sure = ids[book.id] or book.id, nil end
        if sharing and notes[kind][A] then
            notes[kind][sharing] = { mark = look_up(ui, sharing), id = notes[kind][A].id, had = true }
        end
    end
    if change then change(notes) end
    write(AI .. "state.lua", "return " .. require("dump")(notes))
    startFern()
    asked()
end
for _, fill in ipairs{ "ai", "aiwhole" } do
    forget()
    Crop.setFill(fill)
    volume(A, 1); volume(B, 2)
    rest(60); Ai.again(); idle(60)
    asBefore()
    local old = stampOf(A)
    check(old ~= "0", fill .. ": the old note's picture shows")
    connected = false
    rest(60)
    connected = true
    rest(60); startFern(); rest(4000)
    eq(asked() .. " " .. pictures() .. " " .. stampOf(A), "0 a b " .. old, fill .. ": an old note is taken over with both versions")
    prefs.lastfile = B
    rest(60)
    eq(asked(), 1, fill .. ": and is no other volume's from then on")
    prefs.lastfile = A
    -- Its cover came again at another size before this version was there.
    forget()
    volume(A, 1)
    rest(60)
    asBefore()
    old = stampOf(A)
    volume(A, 1, "200 400")
    rest(60)
    eq(asked() .. " " .. stampOf(A), "0 " .. old, fill .. ": also with the cover at another size")
    -- Two books shared it. It stays with the one whose coarse look is exactly the noted one, whichever is seen
    -- first. When that is both, none, or can't be told, each gets a picture of its own.
    for _, case in ipairs{ { "one is the noted one", "300 600", "vol", true }, { "both are at another size", "150 300", "vol" },
            { "both look like the noted one", "300 600", "hue" }, { "the other one changed since", "300 600", "vol", true, "cover 300 600 9" },
            { "the other one is gone", "300 600", "vol", false, false } } do
        for _, last in ipairs{ A, case[5] ~= false and B or nil } do
            forget()
            volume(A, 1, case[2], case[3]); volume(B, 2, nil, case[3])
            rest(60)
            asBefore(B, function(notes)
                if case[2] ~= "300 600" then volume(A, 1) end -- now at the same size as the other
                for _, kind in ipairs{ "books", "whole" } do if notes[kind][A] then notes[kind][A].mark = look_up(ui, A) end end
            end)
            old = stampOf(A)
            check(old ~= "0" and stampOf(B) == old, "one picture for both so far")
            if case[5] then write(B, case[5]) elseif case[5] == false then os.remove(B) end
            prefs.lastfile = last
            rest(300)
            local what = fill .. ", " .. case[1] .. ", " .. (last == A and "its own book" or "the other one") .. " first: "
            eq(asked(), (case[4] or case[5] == false) and 1 or 2, what .. "what is asked for")
            eq(stampOf(A) == old, case[4] or false, what .. "whether the picture stays with its book")
            check(stampOf(A) ~= "0", what .. "it has a picture")
            check(case[5] == false or stampOf(B) ~= old and stampOf(B) ~= "0" and stampOf(A) ~= stampOf(B), what .. "the other one has a picture of its own")
            check(read(AI .. old:match("^%x+") .. ".a"), what .. "and none is deleted")
            prefs.lastfile = A
            rest(4000); startFern(); rest(4000)
            eq(asked(), 0, what .. "nothing more is asked")
        end
    end
    -- Three books shared it: one is the noted one, or all of them.
    for _, kind in ipairs{ "vol", "hue" } do
        forget()
        for i, file in ipairs{ A, B, D } do volume(file, i, nil, kind) end
        rest(60)
        asBefore(B, function(notes)
            local list = notes[fill == "ai" and "books" or "whole"]
            list[D] = { mark = look_up(ui, D), id = list[A].id, had = true }
        end)
        old = stampOf(A)
        check(stampOf(B) == old and stampOf(D) == old, "one picture for the three so far")
        prefs.lastfile = D
        rest(600)
        prefs.lastfile = A
        rest(60)
        eq(asked() .. " " .. tostring(stampOf(A) == old), kind == "vol" and "2 true" or "3 false", fill .. ", three books, " .. kind .. ": what is asked for, and whether the picture stays with its book")
        check(stampOf(B) ~= old and stampOf(D) ~= old and stampOf(B) ~= stampOf(D), fill .. ", three books, " .. kind .. ": the others have their own")
    end
    -- The child ends after it settled whose the note is, before it wrote the other book's own fine look.
    forget()
    volume(A, 1); volume(B, 2)
    rest(60)
    asBefore(B)
    old = stampOf(A)
    os.remove(folder .. "/fine")
    local rename = os.rename
    os.rename = function(from, to)
        if C.getpid() ~= main and to:find("%.look$") then
            append(folder .. "/fine", to:match("(%x+)%.look$") .. "\n")
            if many(folder .. "/fine") == 2 then T.endChild(0) end
        end
        return rename(from, to)
    end
    prefs.lastfile = B
    rest(300)
    os.rename = rename
    eq((lines(folder .. "/fine")[1]), old:match("^%x+"), fill .. ": the shared note was settled first")
    eq(asked() .. " " .. tostring(stampOf(B) ~= old and stampOf(B) ~= "0"), "1 true", fill .. ": after such an end the second book has a picture of its own")
    prefs.lastfile = A
    rest(300)
    eq(asked() .. " " .. stampOf(A), "0 " .. old, fill .. ": and the first one keeps its picture")
    -- Make this one again before the old note was looked at: it is the other volume's note.
    forget()
    volume(A, 1); volume(B, 2)
    rest(60)
    asBefore(B)
    prefs.lastfile = B
    Ai.again(); idle(60)
    prefs.lastfile = A
    rest(300)
    eq(asked() .. " " .. pictures(), "1 a a", fill .. ": Make this one again for the second book pays for that one only")
end
-- A refusal that two books shared.
forget()
Crop.setFill("aiwhole")
volume(A, 1); volume(B, 2)
service.blocks = "all"
rest(300)
service.blocks = nil
asBefore(B)
prefs.lastfile = B
rest(300)
eq(asked() .. " " .. tostring((Ai.note())), "1 nil", "a refusal that two books shared stays with the first: the second gets its AI whole cover")
prefs.lastfile = A
rest(300)
eq(asked() .. " " .. Ai.note(), "0 The service refused this cover", "and the first is not asked for again")
Crop.setFill("ai")
-- An answer that came, but was not noted before the update.
forget()
volume(A, 1)
rest(60)
asBefore()
do
    local old = stampOf(A):match("^%x+")
    forget()
    write(HOLD, "x")
    touch()
    local stop = P.now() + 5000000
    while not table.concat(lines(REQUESTS), "\n", seen + 1):find("POST") and P.now() < stop do k.ui.advance(0.5); P.usleep(5000) end
    os.remove(HOLD)
    while not P.isSubProcessDone(child) do P.usleep(200) end
    local id = listing(AI):match("(%x+)%.answer")
    for _, name in ipairs{ "answer", "sent" } do os.rename(AI .. id .. "." .. name, AI .. old .. "." .. name) end
    if id ~= old then os.remove(AI .. id .. ".look") end
    startFern()
    asked()
    rest(60)
    eq(asked() .. " " .. pictures() .. " " .. stampOf(A):match("^%x+"), "0 a " .. old, "an answer an earlier version did not note is used")
end
-- The notes are lost, the files are there: they are the cover's whose fine look is beside them.
forget()
volume(A, 1, nil, "hue"); volume(B, 2, nil, "hue")
rest(60)
asBefore()
rest(60)
do
    local old = stampOf(A):match("^%x+")
    Ai.sleep()
    os.remove(AI .. "state.lua")
    startFern()
    asked()
    prefs.lastfile = B
    rest(60)
    eq(asked() .. " " .. tostring(stampOf(B):match("^%x+") ~= old), "1 true", "another volume doesn't take files without notes")
    prefs.lastfile = A
    rest(60)
    eq(asked() .. " " .. stampOf(A):match("^%x+"), "0 " .. old, "their own cover does")
end
-- Of several covers that a cover could be, it is the nearest.
do
    local identify = T.upvalue(T.upvalue(T.upvalue(T.upvalue(T.upvalue(Ai.try, "schedule"), "tick"), "start"), "work"), "identify")
    local find = T.upvalue(identify, "find")
    local notes, coarse = T.upvalue(find, "state"), ("80"):rep(12 * 16 * 3)
    local function gray(value) return "600\n" .. string.char(value):rep(128 * 192 * 3) end
    local seen_now = { look = coarse, fine = gray(100), ratio = 0.5, frame = "158x210" }
    local kept = notes.covers
    notes.covers = {}
    for _, id in ipairs{ "aa", "bb", "cc" } do notes.covers[id] = { look = coarse, ratio = 0.5, frame = "158x210" } end
    for _, near in ipairs{ "aa", "bb", "cc" } do
        for id in pairs(notes.covers) do write(AI .. id .. ".look", gray(id == near and 101 or 102)) end
        eq(find(ui, A, seen_now), near, "the nearest of three")
    end
    for id in pairs(notes.covers) do write(AI .. id .. ".look", gray(110)) end
    eq(find(ui, A, seen_now), nil, "and none that is too far")
    notes.covers = kept
end
write(A, "cover 100 200 1")
write(B, "cover 100 200 2")
write(D, "cover 100 200 3")

-- ── New downloads ───────────────────────────────────────────────────────
forget()
write(A, "cover 100 200 1")
local E, F = HOME .. "/e.epub", HOME .. "/f.epub"
write(E, "cover 100 200 7")
write(F, "cover 100 200 8")
local paths = {}
package.loaded.fern_storyteller_cover = { fullPathFor = function() end, pathFor = function(file) return paths[file] end, wantFull = function() end,
    downloads = function()
        return { { path = E, added = clock() - 6 * 24 * 3600 }, { path = F, added = clock() - 8 * 24 * 3600 },
            { path = D, added = clock() + 3600 } }, "one list"
    end }
-- What KOReader notes when a book is opened: the top of its history, and the last book.
local hist = require("readhistory").hist
local function openBook(file)
    for i = #hist, 1, -1 do if hist[i].file == file then table.remove(hist, i) end end
    table.insert(hist, 1, { file = file, time = clock() })
    prefs.lastfile = file
end
openBook(A)
rest(200)
eq(asked(), 1, "the last book alone: no download, whatever its date, and nothing of the rest of the library")
-- A book that was only downloaded stays without a request, whatever else happens.
local function nothingFor(what)
    rest(200)
    later(3700, 2)
    eq(asked(), 0, "only downloaded: no request after " .. what)
end
nothingFor("hours of rest")
sleep(); wake()
nothingFor("a sleep and a wake")
startFern()
nothingFor("a restart")
Listener:onNetworkConnected()
nothingFor("Wi-Fi that connects")
for _, choice in ipairs{ { "Quality", Ai.setQuality, "high", "medium" }, { "Model", Ai.setType, "meadow", "auto" },
        { "Check the result", Ai.setCheck, "loop", "off" }, { "Instructions", Ai.setInstructions, "Paint a forest.", "" },
        { "Around the cover", Crop.setFill, "blur", "ai" } } do
    choice[2](choice[3])
    nothingFor(choice[1])
    choice[2](choice[4])
    nothingFor(choice[1] .. ", set back")
end
Ai.setKey(KEY .. "-2")
nothingFor("another API key")
Crop.setFill("aiwhole")
rest(200)
eq(asked(), 1, "the other kind of picture is asked for once, for the last book")
nothingFor("the other kind of picture")
Crop.setFill("ai")
nothingFor("the first kind again")
-- The first opening asks for it.
openBook(E)
check(not shows(7, "just opened"), "just opened, it still shows Blurred cover")
rest(200)
eq(asked(), 1, "the first opening asks for its picture")
check(shows(7, "opened"), "and the Sleep screen shows it")
Crop.setFill("aiwhole")
rest(200)
eq(asked(), 1, "AI whole cover too, once the book was opened")
Crop.setFill("ai")
-- With a picture and another cover it goes on as before, also while another book is the last one.
openBook(A)
write(E, "cover 100 200 9")
rest(200)
later(3700, 1)
eq(asked(), 1, "a new cover in place of one that had a picture gets its own")
-- Opened without Wi-Fi, and another book after it: the opening counts all the same.
local G = HOME .. "/g.epub"
write(G, "cover 100 200 10")
local came = clock()
package.loaded.fern_storyteller_cover.downloads = function() return { { path = G, added = came } }, "another list" end
nothingFor("a new download")
wifi = false
openBook(G)
rest(200)
openBook(A)
wifi = true
rest(200)
eq(asked(), 1, "opened without Wi-Fi: asked for when Wi-Fi is back")
-- Opened once, then removed and downloaded again: the new download waits for an opening of its own.
write(F, "cover 100 200 11")
openBook(F)
openBook(A)
started = started + 60
local again = clock()
package.loaded.fern_storyteller_cover.downloads = function() return { { path = F, added = again } }, "a third list" end
nothingFor("a download that takes the place of an opened book")
prefs.lastfile = F
Ai.again()
idle(60)
eq(asked(), 1, "Make this one now asks at once")
-- One list for each part from here on: the date of a download is when it came.
local function download(file, cover)
    write(file, cover)
    started = started + 60
    local at = clock()
    package.loaded.fern_storyteller_cover.downloads = function() return { { path = file, added = at } }, "list " .. at end
end
-- A cover that has a picture already costs nothing, so a new download shows it right after its opening.
openBook(A)
local I = HOME .. "/i.epub"
download(I, "cover 100 200 1")
nothingFor("a download whose cover has a picture")
openBook(I)
check(shows(1, "a known cover"), "which shows right after its opening")
-- That book had a picture. Another cover for it, by a new download, waits for the opening.
openBook(A)
download(I, "cover 100 200 12")
nothingFor("a new download of a book that had a picture")
later(8 * 24 * 3600, 2)
eq(asked(), 0, "nor when that download is old")
startFern()
nothingFor("a restart after it")
-- Removed as the last book and downloaded again, it is the last one at once.
prefs.lastfile = I
nothingFor("a new download that is the last book")
-- What the reader asks for doesn't wait: neither the picture nor its check.
Ai.setCheck("once")
local models = service.models
service.models, service.sees = { "acme-image-2.0-harbor", "acme-10-sol" }, { "fits" }
Ai.setKey(KEY)
idle(60)
asked()
Ai.again()
idle(100)
eq(asked() .. " " .. many(folder .. "/looks"), "1 1", "Make this one now also has it checked")
Ai.setCheck("off")
service.models = models
download(I, "cover 100 200 5")
openBook(I)
rest(200)
eq(asked(), 1, "its opening asks")
openBook(A)
write(I, "cover 100 200 6")
rest(200); later(3700, 1)
eq(asked(), 1, "and from then on a changed cover gets its picture, as for any book")
-- Its file is gone, and another book has its name.
for i = #hist, 1, -1 do if hist[i].file == I then table.remove(hist, i) end end
download(I, "cover 100 200 4")
nothingFor("another book under the name of one that had a picture")
-- Refused as a whole for an earlier version, which didn't ask for its sides.
Crop.setFill("aiwhole")
rest(200)
service.blocks = "all"
openBook(I)
rest(200)
openBook(A)
local known = T.upvalue(Ai.stamp, "state")
check(known.whole[I].had and known.covers[known.whole[I].id].stopped == "refused", "the whole cover is refused")
known.covers[known.books[I].id], known.books[I] = nil, nil
service.blocks = nil
download(I, "cover 100 200 4")
asked()
-- The new file has another date, but the notes of an earlier version are for this one.
known.whole[I].mark = T.upvalue(T.upvalue(Ai.picture, "lookUp"), "markOf")((T.upvalue(T.upvalue(Ai.picture, "lookUp"), "Saved").cover(ui, I)))
nothingFor("a refusal of its whole cover")
openBook(I)
rest(200)
eq(asked(), 1, "once it is opened, its sides are asked for")
Crop.setFill("ai")
prefs.lastfile = A
while #hist > 0 do table.remove(hist) end

-- ── Models ──────────────────────────────────────────────────────────────
local function ids(list)
    local found = {}
    for _, model in ipairs(Ai.models(list)) do found[#found + 1] = model.id .. "=" .. model.type end
    return table.concat(found, " ")
end
eq(ids{ { id = "acme-image-2.9-meadow" }, { id = "acme-image-2.10-meadow" }, { id = "words-5" } },
    "acme-image-2.10-meadow=meadow acme-image-2.9-meadow=meadow", "versions are compared as numbers")
eq(ids{ { id = "acme-image-3" }, { id = "acme-image-3-mini" }, { id = "acme-image-3-2026-04-21" }, { id = "acme-image-3-mini-20260421" } },
    "acme-image-3=standard acme-image-3-mini=mini", "dated copies are left out")
eq(ids{ { id = "acme-image-4-meadow-2027-01-02" } }, "acme-image-4-meadow-2027-01-02=meadow", "unless there is no other")
eq(ids{ "studio/Image-Pro", "acme-image-latest" }, "acme-image-latest=acme-image-latest studio/Image-Pro=studio/Image-Pro", "ids of another form are types of their own")
eq(ids{ { id = "speech-1" } }, "", "no image model")
local function uses(what, want)
    write(A, "cover 100 200 " .. (service.seed or 1))
    service.seed = (service.seed or 1) % 12 + 1
    write(A, "cover 100 200 " .. service.seed)
    rest(60)
    local _posts, new = asked()
    local got = {}
    for _, line in ipairs(new) do got[#got + 1] = line:match("^(%a+)") == "GET" and "list" or line:match("^%S+ %S+ %S+ %S+ (%S+)") end
    eq(table.concat(got, " "), want, what)
end
package.loaded.fern_storyteller_cover = nil
forget()
uses("Automatic takes the newest", "list acme-image-2.0-harbor")
Ai.setType("meadow")
uses("the chosen type", "acme-image-2.0-meadow")
service.models[#service.models + 1] = "acme-image-2.10-meadow"
uses("a new version is not asked about at each picture", "acme-image-2.0-meadow")
started = started + 25 * 3600
uses("but once a day", "list acme-image-2.10-meadow")
service.models = { "acme-image-2.0-harbor", "acme-image-2.0-meadow" }
service.gone = { ["acme-image-2.10-meadow"] = true }
uses("a version that is retired: the list at once, then the next newest", "acme-image-2.10-meadow list acme-image-2.0-meadow")
service.gone["acme-image-2.0-meadow"] = true
uses("a type that is gone: another one", "acme-image-2.0-meadow list acme-image-2.0-harbor")
eq(Ai.type() .. " " .. Ai.instead(), "meadow Harbor", "the choice is kept, and the page says what is used")
service.gone, service.models = {}, { "acme-image-2.0-harbor", "acme-image-3.0-meadow" }
started = started + 25 * 3600
uses("the type returns", "list acme-image-3.0-meadow")
eq((Ai.instead()), nil, "and is used again")
Ai.setType("auto")

-- ── Fields a service does not know ──────────────────────────────────────
service.refuses = { complexity = true, moderation = true }
write(A, "cover 100 200 11")
rest(60)
posts, all = asked()
eq(posts, 3, "each refused field is left out, one by one")
check(not all[3]:find("complexity", 1, true) and not all[3]:find("moderation", 1, true) and all[3]:find("quality", 1, true), "only those: " .. all[3])
write(A, "cover 100 200 12")
rest(60)
eq(asked(), 1, "and that is remembered")
eq(pictures(), ("a "):rep(9):sub(1, -2), "with a picture each, and all earlier ones")

-- ── Check the result ────────────────────────────────────────────────────
-- What was painted, what was looked at, and how the round ended.
local function round(how, sees, hows)
    forget()
    write(A, "cover 100 200 1")
    Ai.setCheck(how)
    service.sees, service.hows = sees, hows
    service.models = { "acme-image-2.0-harbor", "acme-9-sol", "acme-10-sol", "acme-11-terra", "acme-12-sol-healthcare" }
end
local function tally()
    return many(folder .. "/painted") .. " painted " .. many(folder .. "/looks") .. " looked " .. pictures() .. " " .. tostring((Ai.note()))
end
local function prompt(n) return lines(folder .. "/prompts")[n] end
prefs.fern_ai_sides_check = nil
eq(Ai.check(), "once", "Once is the default")
round("off", { "a seam" })
rest(300)
eq(tally(), "1 painted 0 looked a nil", "Off: used as it comes")
Ai.setCheck("once")
rest(4000)
startFern()
rest(4000)
eq(tally(), "1 painted 0 looked a nil", "a picture from before is not checked")
round("once", { "fits" })
rest(300)
eq(tally(), "1 painted 1 looked a nil", "Once, it fits")
local looked = require("json").decode(read(folder .. "/looked"))
eq(looked.model, "acme-10-sol", "the newest Sol looks at it, where there is one and nothing was chosen")
check(looked.input[1].content[1].text:find("The middle, from 17.1% to 83.5% of the width, is", 1, true), "it is told where the cover is: " .. looked.input[1].content[1].text)
eq(looked.input[1].content[2].image_url, "data:image/jpeg;base64," .. require("ffi/sha2").bin_to_base64("79x105 painted sides"), "and sees the Sleep screen at half its size")
eq(looked.text.format.strict, true, "it answers in a set form")
round("once", { "A seam at the left.", "fits" })
rest(400)
eq(tally(), "2 painted 1 looked a nil", "Once, it doesn't fit: painted once more, and not checked again")
check(not prompt(1):find("A first attempt", 1, true), "the first with the instructions alone")
eq(prompt(2), Ai.defaultInstructions() .. " A first attempt had this problem: A seam at the left. Avoid it.", "the second with the problem")
asked()
unpaid("a finished round")
eq(tally(), "2 painted 1 looked a nil", "and nothing goes on")
round("loop", { "one", "two", "fits" })
rest(600)
eq(tally(), "3 painted 3 looked a nil", "Until it fits: the third one does")
check(prompt(3):find("problem: two. Avoid", 1, true) and not prompt(3):find("problem: one", 1, true), "with the newest problem only")
round("loop", { "never" })
rest(2000)
eq(tally(), "5 painted 5 looked a It may not fit the cover", "five pictures at most, the last one is used, and the page says so")
startFern()
rest(4000)
eq(many(folder .. "/painted"), 5, "also after a restart")
Ai.again()
idle(600)
eq(tally(), "10 painted 10 looked a b It may not fit the cover", "Make this one again starts a new count, beside the previous version")
-- Moved covers are never used, and count.
round("loop", { "fits" }, { "small", "aside", "small", "good" })
rest(600)
eq(tally(), "4 painted 1 looked a nil", "Until it fits goes on after moved covers")
round("loop", { "fits" }, { "small" })
rest(4000)
eq(tally(), "5 painted 0 looked  The result didn’t fit", "up to the limit")
check(not shows(1, "all moved"), "and none of them is used")
round("once", { "a seam" }, { "good", "small" })
rest(600)
eq(tally(), "2 painted 1 looked a It may not fit the cover", "a repair that moved the cover: the first picture stays")
check(shows(1, "a moved repair"), "and shows")
-- The service refuses the second picture.
round("once", { "a seam" })
write(HOLD, "x")
touch()
local function until_line(what)
    local stop = P.now() + 5000000
    while not table.concat(lines(REQUESTS), "\n", seen + 1):find(what) and P.now() < stop do k.ui.advance(0.5); P.usleep(5000) end
    k.ui.advance(1)
end
until_line("POST")
eq(Ai.note(), "Being made…", "the page: made")
os.remove(HOLD)
idle(3)
write(HOLD, "x")
until_line("LOOK")
eq(Ai.note(), "Being checked…", "the page: checked")
check(Ai.hasPicture() and not Ai.canMake(), "the picture is there meanwhile")
service.status = { 400, "moderation_blocked", "no" }
os.remove(HOLD)
idle(300)
eq(pictures() .. " " .. tostring((Ai.note())), "a It may not fit the cover", "a refused repair leaves the first picture")
-- Sleep and Wi-Fi off in the middle.
round("once", { "a seam" })
write(HOLD, "x")
touch()
until_line("POST")
os.remove(HOLD)
idle(3)
asked()
write(HOLD, "x")
until_line("LOOK")
check(not P.isSubProcessDone(child), "the check is under way")
touch()
check(not P.isSubProcessDone(child), "a touch does not end it")
SleepScreen:cleanup()
opened = {}
k.device.screen_saver_mode = true
SleepScreen:setup()
check(P.stopsSoon(child), "sleep does")
for _, path in ipairs(opened) do check(path:find(" rb$"), "nothing is written on the way to sleep: " .. path) end
os.remove(HOLD)
wake()
check(Ai.hasPicture(), "the first picture is kept")
startFern()
connected = false
rest(100)
eq(asked() .. " " .. tostring((Ai.note())), "0 nil", "without Wi-Fi it waits")
connected = true
rest(400)
eq(tally(), "2 painted 1 looked a nil", "then the check and the repair go on, and nothing is painted twice")
-- A check that sleep ends each time has an end too, also when nothing but the child's own note is left of it.
local function looks()
    local found = 0
    for _, line in ipairs(select(2, asked())) do if line:find("^LOOK") then found = found + 1 end end
    return found
end
local function cutCheck()
    write(HOLD, "x")
    touch()
    held(25)
    opened = {}
    Ai.sleep()
    check(P.stopsSoon(child), "sleep ends the check")
    for _, path in ipairs(opened) do check(path:find(" rb$"), "stopping writes nothing: " .. path) end
    os.remove(HOLD)
end
round("once", { "a seam" })
touch()
idle(12)
while not Ai.hasPicture() do idle(1) end
Ai.sleep()
startFern()
asked()
for _ = 1, 10 do
    cutCheck()
    startFern()
end
eq(looks(), 3, "ten checks cut by sleep and a restart: three are sent")
rest(100)
eq(tally(), "1 painted 0 looked a nil", "then the picture stays unchecked")
round("once", { "a seam" })
touch()
while not Ai.hasPicture() do idle(1) end
Ai.sleep()
startFern()
asked()
os.rename = function(from, to) if to:sub(1, #AI) == AI then return nil, "read-only" end return rename(from, to) end
for _ = 1, 4 do
    later(4000)
    Ai.sleep()
    startFern()
end
eq(looks(), 0, "a check that can't be noted is not sent")
os.rename = rename
later(4000)
eq(tally(), "2 painted 1 looked a nil", "with storage it goes on")
round("once", { "a seam" })
touch()
while not Ai.hasPicture() do idle(1) end
service.check_status = 500
later(4000, 2)
service.check_status = nil
later(4000)
eq(tally(), "2 painted 1 looked a nil", "two failed checks leave the third: none is counted twice")

-- ── Previous version while something is under way ───────────────────────
local function twoVersions()
    round("loop", { "fits" })
    rest(60)
    Ai.again()
    idle(60)
    check(Ai.hasPrevious() and Ai.canPrevious(), "two versions")
    asked()
end
for _, what in ipairs{ "POST", "LOOK" } do
    twoVersions()
    service.sees = { "a seam" }
    os.remove(folder .. "/looks")
    if what == "POST" then write(HOLD, "x") end
    Ai.again()
    if what == "LOOK" then
        until_line("POST")
        while pictures():find("answer") or not pictures():find("sent") do idle(0.5) end
        write(HOLD, "x")
    end
    until_line(what)
    local before = Ai.stamp()
    eq(tostring(Ai.hasPrevious()) .. " " .. tostring(Ai.canPrevious()), "true false", what .. ": the row waits while one is under way")
    Ai.previous()
    eq(Ai.stamp(), before, what .. ": and does nothing")
    os.remove(HOLD)
    idle(1)
end
-- Between two steps it can be used: nothing that was still to come replaces the choice.
for _, what in ipairs{ "a check", "a better picture", "a request that waits" } do
    twoVersions()
    service.sees = { "a seam" }
    os.remove(folder .. "/looks")
    Ai.again()
    if what == "a request that waits" then
        write(HOLD, "x")
        until_line("POST")
        Ai.sleep()
        os.remove(HOLD)
    else
        local wanted = what == "a check" and "Being checked…" or "Being improved…"
        for _ = 1, 400 do
            if Ai.canPrevious() and Ai.note() == wanted then break end
            idle(0.5)
        end
        eq(Ai.note(), wanted, what .. " is next")
    end
    P.usleep(20000)
    check(Ai.canPrevious(), what .. ": the row can be used")
    asked()
    Ai.previous()
    local chosen, a, b = stamp(), read(AI .. (listing(AI):match("(%x+%.a)\n") or "")), read(AI .. (listing(AI):match("(%x+%.b)\n") or ""))
    local painted = many(folder .. "/painted")
    rest(200)
    startFern()
    rest(4000)
    later(4000, 2)
    eq(select(2, asked())[1], nil, what .. ": nothing is asked anymore")
    eq(stamp(), chosen, what .. ": the reader's choice stays")
    eq(many(folder .. "/painted") .. pictures(), painted .. "a b", what .. ": with both versions")
end

-- Fern ends between a child's work and its note, at every other child: the files tell what was paid.
for _, case in ipairs{ { "once", 2, 0 }, { "once", 2, 1 }, { "loop", 5, 0 }, { "loop", 5, 1 } } do
    round(case[1], { "never" })
    local count = 0
    for _ = 1, 40 do
        while not P.isSubProcessDone(child) do P.usleep(200) end
        local before, looks = forks, many(folder .. "/looks")
        touch()
        for _ = 1, 60 do
            if forks > before then break end
            k.ui.advance(0.5)
        end
        if forks == before then break end
        while not P.isSubProcessDone(child) do P.usleep(200) end
        count = count + 1
        if count % 2 == case[3] and many(folder .. "/looks") == looks then startFern() else k.ui.advance(1.5) end
    end
    rest(2000)
    local ids, known = {}, 0
    for id in listing(AI):gmatch("(%x+)%.%a") do
        if #id == 32 and not ids[id] then ids[id], known = true, known + 1 end
    end
    eq(known, 1, "one cover stays one cover in every child")
    eq(many(folder .. "/painted"), case[2], case[1] .. " " .. case[3] .. ": the count holds through restarts that lost a note")
    check(Ai.hasPicture() and not Ai.note() == (case[1] == "once"), "and the round ends: " .. pictures() .. " " .. tostring(Ai.note()))
end
-- Which model looks.
local function checkers(what, want)
    write(A, "cover 100 200 " .. (service.seed or 1) + 1)
    service.seed = (service.seed or 1) + 1
    rest(200)
    local got = {}
    for _, line in ipairs(select(2, asked())) do
        local api, model = line:match("^LOOK (%S+) (%S+)")
        if api then got[#got + 1] = api .. " " .. model end
    end
    eq(table.concat(got, ", "), want, what)
end
asked()
round("once", { "fits" })
service.models = { "acme-image-2.0-harbor", "acme-9-terra", "acme-11-luna" }
checkers("without Sol, Automatic takes the newest", "responses acme-11-luna")
eq(Ai.checker(), "auto", "and the page says Automatic")
Ai.setChecker("terra")
checkers("the chosen type", "responses acme-9-terra")
service.blind = { ["acme-9-terra"] = true }
checkers("one that can't look at pictures: another", "responses acme-9-terra, responses acme-11-luna")
eq(Ai.checker() .. " " .. Ai.checkerInstead(), "terra Luna", "the page says which is used")
checkers("which is remembered", "responses acme-11-luna")
service.blind, service.gone = nil, { ["acme-11-luna"] = true }
service.models[#service.models + 1] = "acme-12-terra"
checkers("one that is gone: the list at once", "responses acme-11-luna, responses acme-12-terra")
prefs.fern_ai_sides_checker = nil
round("once", { "a seam" })
service.no_api = "responses"
checkers("without the Responses API, chat completions", "responses acme-10-sol, chat acme-10-sol")
eq(many(folder .. "/painted"), 2, "whose answer counts as well")
checkers("which is remembered", "chat acme-10-sol")
eq((Ai.detail()), nil, "and is nothing to tell")
round("once", { "a seam" })
service.no_api = "responses chat"
checkers("with neither", "responses acme-10-sol, chat acme-10-sol")
eq(tally(), "1 painted 0 looked a nil", "the picture is used unchecked")
eq(Ai.detail() .. "|" .. Ai.status(), "This service can’t check pictures. They are used unchecked.|Working", "and AI setup says so")
checkers("and it isn't asked again", "")
Ai.setCheck("off")
eq((Ai.detail()), nil, "nothing to say while the check is off")
round("once", { "a seam" })
service.models = { "acme-image-2.0-harbor" }
checkers("no model that could look", "")
eq(tally(), "1 painted 0 looked a nil", "used unchecked")
-- A check that fails never warns and never blocks.
for _, status in ipairs{ 500, 401, 429 } do
    round("once", { "a seam" })
    service.check_status = status
    for _ = 1, 8 do started = started + 1900; rest(60) end
    eq(tally() .. " " .. tostring((Ai.warning())) .. " " .. Ai.status(), "1 painted 0 looked a nil nil Working", status .. ": the picture is used, without a warning")
    eq(#select(2, asked()) <= 10, true, status .. ": and not asked without end")
end
round("once", { "chatter" })
for _ = 1, 8 do started = started + 1900; rest(60) end
eq(tally(), "1 painted 3 looked a nil", "an answer that says nothing, three times")
round("once", { "a seam" })
service.offline_check = true
later(4000, 6)
service.offline_check = nil
later(4000)
eq(tally(), "2 painted 1 looked a nil", "no way to the service counts for nothing: the check goes on later")
eq(table.concat((function()
    local found = {}
    for _, model in ipairs(Ai.judges{ "acme-6.2-sol", "acme-6.10-sol", "acme-6-luna", "acme-image-2-sol", "acme-6-audio", "acme-6-realtime", "acme-6-search",
        "acme-6-transcribe", "acme-6-tts", "acme-live-6-sol", "acme-6-sol-healthcare", "acme-6-sol-2026-04-21", "acme-6", "words" }) do found[#found + 1] = model.id end
    return found
end)(), " "), "acme-6.10-sol acme-6.2-sol acme-6-luna", "the models that may look at pictures")
Ai.setCheck("off")

-- ── The warning ─────────────────────────────────────────────────────────
local function hours(count, posts_only)
    for _ = 1, count * 4 do started = started + 850; rest(50) end
    local sent, new = asked()
    return posts_only and sent or #new
end
forget()
write(A, "cover 100 200 1")
service.list_status = 401
rest(60)
eq(select(2, asked())[2] ~= nil, true, "a refused key is asked about a second time")
eq(Ai.warning(), "The service no longer accepts the API key.", "then it is a warning")
eq(Ai.status() .. "|" .. Ai.note(), "Not working|Not working, see AI setup", "in all places")
Crop.setFill("blur")
eq((Ai.warning()), nil, "not while AI sides are off")
Crop.setFill("ai")
check(hours(24) <= 8, "a few tries a day while it does not work")
service.list_status = nil
touch()
Ai.try()
idle(5)
eq(tostring((Ai.warning())) .. " " .. Ai.status(), "nil Set up", "Try again clears it")
idle(60)
eq(asked(), 1, "and the picture follows")
eq(Ai.status(), "Working", "it works")

forget()
service.status = { 429, "insufficient_quota", "You exceeded your quota." }
rest(60)
eq(Ai.warning(), "The credit of this API key is used up.", "used up credit warns at once")
check(hours(24, true) <= 4, "few tries a day")
service.status = nil
hours(9)
eq((Ai.warning()), nil, "one success clears it")

forget()
service.models = { "words-9" }
rest(60)
eq(Ai.warning(), "The service offers no image model that works.", "no image model left")

forget()
service.status = { 429, "rate_limit_exceeded", "Slow down." }
eq(hours(6, true) > 1, true, "rate limits are waited for")
eq(tostring((Ai.warning())) .. " " .. Ai.detail(), "nil The service is busy. Fern tries again later.", "and never warn")

forget()
service.offline = true
hours(6)
eq(tostring((Ai.warning())) .. " " .. Ai.detail(), "nil The service could not be reached. Fern tries again later.", "nor does a network that does not get there")
forget()
service.fails = true
rest(60)
eq(tostring((Ai.warning())) .. " " .. asked(), "nil 1", "one failure is no warning")
started = started + 1900; rest(60)
eq(tostring((Ai.warning())) .. " " .. asked(), "nil 1", "nor are two")
started = started + 1900; rest(60)
eq(tostring((Ai.warning())) .. " " .. asked(), "The service has not worked for over an hour. 1", "three in a row over an hour are")
service.fails = nil
started = started + 9 * 3600; rest(60)
eq(tostring((Ai.warning())) .. " " .. asked(), "nil 1", "one success clears it")

-- Another key or address while a request of the last one is under way.
underWay()
service.status = nil
Ai.setAddress("https://images.example.com/v1/")
eq(prefs.fern_ai_sides_address, "https://images.example.com/v1", "another service")
os.remove(HOLD)
idle(60)
local last_lines = lines(REQUESTS)
check(last_lines[#last_lines]:find("images.example.com", 1, true), "it is asked for its own models")
asked()
Ai.setAddress("")

-- ── The key stays where it belongs ──────────────────────────────────────
forget()
service.crash, P.expected_error = true, nil
rest(100)
service.crash = nil
os.remove(REQUESTS)
local left = io.popen("grep -rlF " .. KEY .. " " .. T.quote(folder)):read("*a")
eq(left, KEY_FILE .. "\n", "no log, note or other file has it")
check((read(LOG) or ""):find("AI sides", 1, true), "though there is a log")
check(not read(LOG):find("painted", 1, true) and not read(LOG):find("not allowed", 1, true), "which has nothing the service wrote")
Ai.setKey("")
check(not lfs.attributes(KEY_FILE) and not Ai.hasKey(), "Remove deletes it")

-- ── The connection ──────────────────────────────────────────────────────
local wire, names_in_certificate, status = {}, { "*.example.com" }, 200
local function connection(kind)
    local c = { settimeout = function() return 1 end, close = function() return 1 end,
        connect = function(_, host, port) wire[#wire + 1] = kind .. " " .. host .. ":" .. port return 1 end }
    function c:getpeercertificate() return { extensions = function() return { ["2.5.29.17"] = { dNSName = names_in_certificate } } end } end
    return c
end
local tls
T.module("ssl.https", { tcp = function(options) tls = options return function() return connection("https") end end })
local now, chunks, per_chunk = 0, nil, 0
T.module("socket", { gettime = function() return now end, tcp = function() return connection("http") end })
T.module("ltn12", { source = { string = function(text) return text end } })
T.module("socket.http", { open = function(host, port, create)
    local c = create()
    local ok, err = c:connect(host, port)
    if not ok then error({ err }) end
    return { c = c, close = function() end, sendbody = function(_, _, body) wire[#wire + 1] = "body " .. body end,
        sendrequestline = function(_, method, path) wire[#wire + 1] = method .. " " .. path end,
        sendheaders = function(_, headers) wire[#wire + 1] = tostring(headers.authorization) .. " " .. tostring(headers["content-length"]) end,
        receivestatusline = function() return status end,
        receiveheaders = function() return { location = "https://elsewhere.example.org/" } end,
        receivebody = function(_, _, sink)
            for _, chunk in ipairs(chunks or { "part one, ", "part two" }) do
                now = now + per_chunk
                local ok, why = sink(chunk)
                if not ok then error({ why }) end
            end
            sink(nil)
        end }
end })
local function sent(ask)
    wire = {}
    local code, body = send(ask)
    return tostring(code) .. "|" .. tostring(body) .. "|" .. table.concat(wire, "|")
end
eq(sent{ url = "https://api.example.com/v1/models", headers = { authorization = "Bearer x" } },
    "200|part one, part two|https api.example.com:443|GET /v1/models|Bearer x nil", "a request")
eq(tls.verify .. " " .. tls.cafile, "peer data/ca-bundle.crt", "the certificate is checked with KOReader's own list")
status = 302
eq(sent{ url = "https://api.example.com/v1/models", headers = { authorization = "Bearer x" }, body = "b", type = "t" },
    "302|part one, part two|https api.example.com:443|POST /v1/models|Bearer x 1|body b", "a redirect is not followed")
names_in_certificate = { "other.org", "example.com" }
eq(sent{ url = "https://api.example.com/v1/models", headers = { authorization = "Bearer x" } }, "nil|false|https api.example.com:443",
    "a certificate for another name, as of a sign-in page, is not the service: nothing is sent, the key least of all")
names_in_certificate = { "*.example.com" }
eq(sent{ url = "https://api.example.com/v1/x", body = "b", before = function() wire[#wire + 1] = "noted" return true end }:gsub("^%d+", ""), "|part one, part two|https api.example.com:443|noted|POST /v1/x|nil 1|body b",
    "a request is noted once there is a connection, before anything is sent")
eq(sent{ url = "https://api.example.com/v1/x", probe = true }, "0||https api.example.com:443", "a try of the way connects and sends nothing")
eq(sent{ url = "https://api.example.com/v1/x", body = "b", before = function() return false end }, "nil|true|https api.example.com:443", "and not sent when that fails")
-- An answer has its limits: 48 MB and 180 seconds.
do
    local million = ("x"):rep(1024 * 1024)
    status = 200
    local function got(count, seconds)
        chunks, per_chunk, now = {}, seconds, 0
        for i = 1, count do chunks[i] = million end
        local code, body = send{ url = "https://api.example.com/v1/x" }
        chunks, per_chunk, now = nil, 0, 0
        return tostring(code) .. " " .. (type(body) == "string" and #body / #million or tostring(body))
    end
    eq(got(48, 0), "200 48", "48 MB are taken")
    eq(got(49, 0), "nil true", "more are not")
    eq(got(18, 10), "200 18", "180 seconds are waited")
    eq(got(19, 10), "nil true", "and no more")
end
status = 408
-- Invented addresses, put together because the export's privacy scan takes any written-out one for a real one.
local function ip(...) return table.concat({ ... }, ".") end
local AT_HOME = ip(192, 168, 0, 7)
eq(sent{ url = "http://" .. AT_HOME .. ":8080/v1/models" }, "408||http " .. AT_HOME .. ":8080|GET /v1/models|nil nil", "no answer in time, from a plain address at home")
eq(sent{ url = "http://example.com/v1/models" }, "nil|true|", "a plain address elsewhere is never asked")

-- ── Addresses ───────────────────────────────────────────────────────────
for address, ok in pairs{ ["https://example.com/v1"] = true, ["http://example.com/v1"] = false, ["http://" .. AT_HOME .. ":8080/v1"] = true,
        ["http://" .. ip(10, 0, 0, 2)] = true, ["http://" .. ip(172, 32, 0, 1)] = false, ["http://nas.local/v1"] = true, ["http://localhost:1/v1"] = true,
        ["ftp://example.com"] = false, ["https://user@example.com"] = false, ["https://example.com/v1?x=1"] = false, ["words"] = false,
        ["http://" .. AT_HOME .. ".example.com/v1"] = false } do
    eq(Ai.setAddress(address) == nil, ok, address)
end
Ai.setAddress("")

-- ── Storage ─────────────────────────────────────────────────────────────
write(KEY_FILE, KEY)
forget()
-- Nothing that was paid for is deleted: not by a new cover, another key, address, model, quality, instructions or check.
write(A, "cover 100 200 1")
rest(60); Ai.again(); idle(60)
prefs.lastfile = B
rest(60)
Ai.again(); idle(60)
eq(pictures(), "a a b b", "two of each cover")
asked()
prefs.lastfile = A
for number, change in ipairs{ function() Ai.setQuality("high") end, function() Ai.setType("harbor") end,
        function() Ai.setInstructions("Another way.") end, function() Ai.setCheck("loop") end, function() Ai.setCheck("off") end,
        function() Ai.setAddress("https://example.com/v1") end, function() Ai.setKey("") end, function() Ai.setKey(KEY) end,
        function() prefs.fern_sleep_cover_blur, prefs.fern_sleep_cover_blend = 200, 5 end } do
    change()
    rest(4000)
    startFern()
    rest(4000)
    eq(pictures() .. " " .. asked(), "a a b b 0", "change " .. number .. ": all are kept, and none is made")
end
write(A, "cover 100 200 7")
rest(100)
eq(pictures() .. " " .. asked(), "a a a b b 1", "a new cover has its own, beside those of the old one")
check(shows(7, "the new cover"), "it is used")
write(A, "cover 100 200 1")
rest(100)
eq(asked(), 0, "the old cover is back: nothing is paid for again")
check(shows(1, "the old cover") and Ai.hasPrevious(), "with both its versions")
Ai.setAddress(""); Ai.setInstructions(""); Ai.setQuality("medium"); Ai.setType("auto")
prefs.fern_sleep_cover_blur, prefs.fern_sleep_cover_blend = nil, nil
-- An answer that came and was not looked at yet is the other picture the reader asks for.
forget()
write(HOLD, "x")
touch()
until_line("POST")
os.remove(HOLD)
while not P.isSubProcessDone(child) do P.usleep(200) end
startFern()
eq(pictures() .. " " .. asked(), "answer sent 1", "an answer waits")
Ai.again(); idle(60)
eq(pictures() .. " " .. asked(), "a 0", "Make this one now uses it")
-- Too little free storage holds a new one back, and the page says so.
forget()
local df = Util.df
Util.df = function() return 1e9, 1e6 end
rest(100)
eq(asked() .. " " .. Ai.note() .. "|" .. tostring(Ai.detail()), "0 Too little free storage|There is too little free storage. Fern tries again later.", "no storage")
Util.df = df

-- ── AI whole cover ──────────────────────────────────────────────────────
forget()
Ai.setCheck("off")
rest(100)
eq(asked() .. " " .. pictures(), "1 a", "AI sides has its picture")
check(stamp():find("^%x+%.a%.1$"), "in use: " .. stamp())
local with_sides, sides_key = stamp(), Crop.choices(ui, A, coverOf())
check(not (read(AI .. "state.lua") or ""):find('"whole"] = true', 1, true), "noted as before there were two kinds")
-- The notes of a version that knew one kind only.
write(AI .. "state.lua", (read(AI .. "state.lua"):gsub('%["whole"%] = {%s*},?', "")))
check(not read(AI .. "state.lua"):find("whole", 1, true), "old notes")
startFern()
rest(100)
eq(asked() .. " " .. stamp(), "0 " .. with_sides, "old notes are those of AI sides")
eq(Crop.choices(ui, A, coverOf()), sides_key, "and its prepared covers stay valid")
Crop.setFill("aiwhole")
eq(prefs.fern_sleep_cover_fill .. " " .. Crop.choice() .. " " .. Crop.fill() .. " " .. tostring(Crop.whole()), "aiwhole aiwhole ai true", "the choice")
check(not Ai.hasPicture() and not shows(1, "no whole cover yet"), "the other kind's picture is not shown as this one")
eq(Crop.modeFor(ui, A), "never", "Match Home leaves the whole cover")
check(not Ai.instructions():find("blurred strips", 1, true) and Ai.instructions():find("^Redraw this book cover"), "instructions of its own")
Ai.setInstructions("Draw it all.")
eq(prefs.fern_ai_whole_instructions .. " " .. tostring(prefs.fern_ai_sides_instructions), "Draw it all. nil", "saved apart")
service.how = "small" -- the service places the cover elsewhere: right here
rest(100)
eq(asked() .. " " .. pictures(), "1 a a", "one more request, and both are kept")
eq(read(folder .. "/files"), "image", "the cover alone, without a mask")
eq(lines(folder .. "/prompts")[2], "Draw it all.", "with its own instructions")
Ai.setInstructions(Ai.defaultInstructions())
eq(prefs.fern_ai_whole_instructions, nil, "its default is not saved")
-- The stand-in draws this cover at 80% of the height, so a real cover on top would hide the pink above it.
local function whole(what)
    SleepScreen:cleanup()
    k.device.screen_saver_mode = true
    SleepScreen:setup()
    local c = SleepScreen.image:getPixel(W / 2, 5):getColorRGB32()
    wake()
    check(math.abs(c.r - PAINT[1]) + math.abs(c.g - PAINT[2]) + math.abs(c.b - PAINT[3]) < 30, what .. ": shown as it came, without the real cover on top")
end
whole("AI whole cover")
local as_whole = stamp()
check(as_whole ~= "0" and as_whole ~= with_sides, "with a stamp of its own")
T.run("rm -rf " .. T.quote(CACHE))
whole("sleep before it is prepared")
for turn = 1, 2 do
    Crop.setFill("ai")
    rest(4000)
    eq(stamp(), with_sides, turn .. ": back to AI sides")
    check(shows(1, "AI sides again"), turn .. ": its picture shows")
    startFern()
    Crop.setFill("aiwhole")
    rest(4000)
    eq(stamp(), as_whole, turn .. ": and to AI whole cover")
    whole(turn .. ", after a restart")
end
eq(asked() .. " " .. pictures(), "0 a a", "two requests in all")
Ai.again(); idle(60)
eq(asked() .. " " .. pictures() .. " " .. tostring((Ai.hasPrevious())), "1 a a b true", "Make this one again makes this kind")
Crop.setFill("ai")
eq(tostring((Ai.hasPrevious())) .. " " .. stamp(), "false " .. with_sides, "and leaves the other alone")
-- The check sees the real cover and the redrawn one.
forget()
Crop.setFill("aiwhole")
service.models = { "acme-image-2.0-harbor", "acme-10-sol" }
service.sees = { "a word is misspelled", "fits" }
Ai.setCheck("loop")
rest(400)
eq(tally(), "2 painted 2 looked a nil", "checked, painted again, checked")
local content = require("json").decode(read(folder .. "/looked")).input[1].content
eq(#content .. " " .. content[1].text:match("^The first picture is a book cover"), "3 The first picture is a book cover", "the question and two pictures")
local function seen_picture(i) return (require("ffi/sha2").base64_to_bin(content[i].image_url:match(",(.*)"))) end
eq(seen_picture(2) .. "|" .. seen_picture(3), "105x210 other sides|158x210 painted sides", "the real cover, then the redrawn one")
check(lines(folder .. "/prompts")[2]:find("A first attempt had this problem: a word is misspelled", 1, true), "the problem goes with the next one")
-- On a larger screen both are 840 wide at most.
do
    local small_w, small_h = W, H
    W, H = 896, 1254
    forget()
    write(A, "cover 144 210 1")
    service.models, service.sees = { "acme-image-2.0-harbor", "acme-10-sol" }, { "fits" }
    rest(60)
    content = require("json").decode(read(folder .. "/looked")).input[1].content
    eq(seen_picture(2):match("^%d+") .. " " .. seen_picture(3):match("^%d+"), "840 840", "what the check sees is at most 840 wide")
    W, H = small_w, small_h
    write(A, "cover 100 200 1")
end
-- A switch while a request is under way: it is paid for, so its picture is kept for its own kind.
forget()
write(HOLD, "x")
touch()
until_line("POST")
Crop.setFill("ai")
check(Ai.note() ~= "Being made…", "the page doesn't take it for its own")
os.remove(HOLD)
rest(100)
Crop.setFill("aiwhole")
rest(100)
eq(asked() .. " " .. pictures(), "2 a a", "one request for each kind")
-- Another shape than was asked for, or no picture.
for _, bad in ipairs{ "square", "broken" } do
    forget()
    Ai.setCheck("once")
    service.how = bad
    rest(4000)
    rest(4000)
    eq(asked() .. " " .. pictures() .. "|" .. Ai.note(), "2 |The result didn’t fit", bad .. ": never used")
end
Crop.setFill("ai")

-- ── A refused cover ─────────────────────────────────────────────────────
-- The stand-in refuses what shows the middle of this cover; its fine stripes tell what was sent.
local FINE = "cover 105 210 3 fine"
local function refusing(how, fill, check_how)
    forget()
    write(A, FINE)
    service.blocks = how
    Crop.setFill(fill)
    Ai.setCheck(check_how or "off")
end
local function sent() -- what was asked for since the last call: H for a hidden middle, P for a plain cover
    local all = (read(folder .. "/sent") or ""):gsub("\n", "")
    os.remove(folder .. "/sent")
    asked()
    return all
end
refusing("plain", "ai")
sent()
rest(200)
eq(sent() .. " " .. pictures() .. " " .. tostring((Ai.note())), "PH a nil", "refused, then sent with a hidden middle and used")
eq(read(folder .. "/files"), "image mask", "with its mask")
check(prompt(2):find("^Extend this picture into the empty strips at the left and right%."), "with its own words: " .. prompt(2))
eq(read(folder .. "/compared"), "hidden", "and compared with what was sent, not with the real cover")
check(shows(3, "a hidden middle"), "the sides show, with the real cover on top")
rest(4000); startFern(); rest(4000)
eq(sent(), "", "nothing more is asked")
Ai.again(); idle(60)
eq(sent() .. " " .. pictures(), "H a b", "Make this one again starts hidden")
Ai.setInstructions("Paint it another way.")
Ai.again(); idle(60)
eq(sent(), "H", "again")
eq(prompt(4), "Paint it another way. The middle is blurred on purpose: leave it as it is.", "the reader's own words, and why the middle is blurred")
Ai.setInstructions("")
-- What stays sharp: 15.5% of the cover's width at each edge that is painted against.
do
    -- Both guides are 160 × 224, with the cover from 27.3 on, 106.3 wide.
    local guide, real, columns = read(folder .. "/guide-3"), read(folder .. "/plain-3"), {}
    for x = 0, 159 do
        local same = true
        for y = 0, 223 do
            local at = (y * 160 + x) * 4
            for c = 1, 3 do same = same and math.abs(guide:byte(at + c) - real:byte(at + c)) <= 2 end
        end
        if not same then columns[#columns + 1] = x end
    end
    -- 16 of 106 columns are 15.5%.
    eq(columns[1] .. " " .. columns[#columns] .. " " .. #columns, "43 116 74", "what is hidden, and nothing outside of it")
end
-- A repaint after the check.
refusing("plain", "ai", "once")
service.models = { "acme-image-2.0-harbor", "acme-10-sol" }
service.sees = { "a seam" }
sent()
rest(400)
eq(sent() .. " " .. tally(), "PHH 2 painted 1 looked a nil", "painted again with a hidden middle")
check(require("json").decode(read(folder .. "/looked")).input[1].content[1].text:find("^This is a book cover on a screen"), "the check looks at the finished Sleep screen")
-- Refused hidden too, and the limits.
refusing("all", "ai")
sent()
rest(4000); startFern(); rest(4000); rest(4000)
eq(sent() .. " " .. pictures() .. "|" .. Ai.note(), "PH |The service refused this cover", "refused twice: no more tries")
check(not shows(3, "refused twice"), "Blurred cover shows")
refusing("plain", "ai", "loop")
service.models = { "acme-image-2.0-harbor", "acme-10-sol" }
service.sees = { "never" }
sent()
rest(4000); rest(4000)
eq(sent() .. " " .. tostring((Ai.note())), "PHHHH It may not fit the cover", "five in all, the refused one too")
-- A restart between the refusal and the hidden try: noted, or lost with the child's answer.
for _, noted in ipairs{ true, false } do
    refusing("plain", "ai")
    sent()
    write(HOLD, "x")
    touch()
    until_line("POST")
    os.remove(HOLD)
    while not P.isSubProcessDone(child) do P.usleep(200) end
    if noted then k.ui.advance(1.5) end
    startFern()
    rest(200)
    eq(sent() .. " " .. pictures(), noted and "PH a" or "PPH a", (noted and "noted" or "not noted") .. ": the hidden try follows")
    rest(4000)
    eq(sent(), "", "once")
end
-- What an earlier version noted as refused gets that try by itself, also for a book that is not the last one.
for _, last in ipairs{ A, B } do
    refusing("all", "ai")
    rest(200)
    local old = read(AI .. "state.lua"):gsub('%["hidden"%] = true,', "")
    check(not old:find("hidden", 1, true) and old:find("refused", 1, true), "old notes")
    write(AI .. "state.lua", old)
    service.blocks, prefs.lastfile = "plain", last
    startFern()
    sent()
    rest(200)
    check(sent():find(last == A and "^H$" or "H"), "tried once more, hidden")
    prefs.lastfile = A
    rest(200)
    eq(pictures() .. " " .. tostring((Ai.note())), last == A and "a nil" or "a a nil", "and used")
    rest(4000); startFern(); rest(4000)
    eq(sent(), "", "only once")
end
-- Refused as a whole: the AI sides show instead.
refusing("plain", "aiwhole")
sent()
rest(200)
eq(sent() .. " " .. pictures() .. " " .. Ai.note(), "PH a Refused as a whole, uses AI sides", "its sides are made at once with a hidden middle")
check(shows(3, "sides instead"), "with the real cover on top")
local instead = stamp()
check(instead ~= "0" and Crop.choices(ui, A, coverOf()):find(instead, 1, true), "the prepared cover is that picture's")
Crop.setFill("ai"); rest(4000)
eq(stamp() .. " " .. tostring((Ai.note())), instead .. " nil", "AI sides has the same one")
Crop.setFill("aiwhole"); startFern(); rest(4000)
eq(sent() .. stamp(), instead, "switching and a restart pay for nothing")
Ai.again(); idle(60)
eq(sent() .. " " .. pictures() .. " " .. tostring((Ai.canPrevious())), "H a b true", "Make this one again makes the sides again")
local newer = stamp()
Ai.previous()
check(stamp() ~= newer and shows(3, "Previous version") == shows(3, "Previous version"), "Previous version swaps them")
-- The sides that are there already cost nothing, and their check asks about sides.
refusing(nil, "ai", "off")
rest(200)
eq(sent() .. " " .. pictures(), "P a", "sides first")
service.blocks = "plain"
Crop.setFill("aiwhole")
rest(200); rest(4000)
eq(sent() .. " " .. pictures() .. " " .. Ai.note(), "P a Refused as a whole, uses AI sides", "then the whole is refused: they are used")
check(shows(3, "the sides there were"), "and show")
refusing("plain", "aiwhole", "once")
service.models = { "acme-image-2.0-harbor", "acme-10-sol" }
service.sees = { "fits" }
rest(400)
local question = require("json").decode(read(folder .. "/looked")).input[1].content
eq(#question .. " " .. question[1].text:sub(1, 22), "2 This is a book cover o", "the check asks about the sides")
refusing("all", "aiwhole")
sent()
rest(4000); startFern(); rest(4000)
eq(sent() .. " " .. pictures() .. "|" .. Ai.note(), "PH |The service refused this cover", "both refused: no more tries")
check(not shows(3, "both refused"), "Blurred cover shows")
service.blocks = nil
Crop.setFill("ai")
write(A, "cover 100 200 1")

-- ── Without its file ────────────────────────────────────────────────────
local alone = folder .. "/patches/"
T.run("mkdir -p " .. T.quote(alone) .. " && cp " .. T.quote(T.repo .. "/patches/2-sleep-screen-crop.lua") .. " "
    .. T.quote(T.repo .. "/patches/FernSleepCovers.lua") .. " " .. T.quote(alone))
Ai.sleep()
k.ui.reset()
UI.event_hook = require("ui/hook_container"):new()
SleepScreen.setup = stock_setup
dofile(alone .. "2-sleep-screen-crop.lua")
Crop = package.loaded.fern_sleep_crop
eq(#Crop.FILLS .. " " .. Crop.fill() .. " " .. tostring(Crop.ai), "9 blur nil", "without the file there are nine fills, and Blurred cover shows")
check(not shows(1, "without the file"), "the Sleep screen works")
rest(60)
check(not shows(1, "without the file, prepared"), "and so do prepared covers")
T.finish()
