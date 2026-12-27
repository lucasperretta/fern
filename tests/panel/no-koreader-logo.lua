-- run-host:
-- covers: tests/support/stock-plugin.lua patches/FernPlugin.lua
-- covers: patches/2-fern-name.lua patches/kobo-menu-icons/fern-tab-icon.png
-- covers: docs/brand/fern-active.png
-- tier: everyday
-- KOReader's logo in the two places a person can reach through its own plugins: an OPDS page that can't be loaded is a
-- white page with a warning icon, for each way it can fail, and a page that loads is what the server sent. The HTTP
-- inspector's web page has the frond as its tab icon, in every copy of the plugin, and answers all else as before.
-- Stock's own plugins, plugin loader and picture code run here; the network, the pictures' decoder and the socket don't.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local BB = require("ffi/blitbuffer")
local W, H = k.screen:getWidth(), k.screen:getHeight()

T.module("version", { getCurrentRevision = function() return "v" end })
T.module("apps/filemanager/filemanager", {})
for _, name in ipairs({ "buttondialog", "confirmbox", "inputdialog" }) do T.module("ui/widget/" .. name, {}) end
T.module("ui/widget/infomessage", { new = function(_, o) return o end })
require("libs/libkoreader-lfs").currentdir = function() return "/koreader" end
package.loaded["ui/renderimage"] = nil
local RenderImage = require("ui/renderimage")
local decoded, icons, no_icon = {}, 0, false
local function solid(w, h, kind, color)
    local bb = BB.new(w, h, kind)
    bb:fill(color)
    return bb
end
function RenderImage:renderImageData(data) -- "bad" is no picture
    decoded[#decoded + 1] = data
    if data ~= "bad" then return solid(40, 60, BB.TYPE_BB8, BB.Color8(0x77)) end
end
function RenderImage:renderSVGImageFile(file, w, h)
    if no_icon then return nil end
    if file:find("notice-warning", 1, true) then icons = icons + 1 end
    return solid(w, h, BB.TYPE_BBRGB32, BB.ColorRGB32(0, 0, 0, 0xFF)), true
end
local real_open, asked = io.open, {}
io.open = function(path, ...) -- stock's paths start in its own folder
    asked[#asked + 1] = path
    if path:match("^resources/") then path = T.stock() .. "/" .. path end
    return real_open(path, ...)
end
local function opened(name)
    local seen = false
    for _, path in ipairs(asked) do seen = seen or path:find(name, 1, true) ~= nil end
    asked = {}
    return seen
end
local function gray(bb, x, y) return bb:getPixel(x, y):getColor8().a end
local function bytes(path) local f = assert(real_open(path, "rb")); local s = f:read("*a"); f:close(); return s end

-- The HTTP inspector as Home and a book load it, before Fern's patch wraps the plugin loader.
local PluginLoader = require("pluginloader")
local plugins = T.use("stock-plugin")
local create = PluginLoader.createPluginInstance
T.patch("2-fern-name")
check(PluginLoader.createPluginInstance ~= create, "Fern uses KOReader's own hook for plugins")

-- ── A streamed OPDS page ────────────────────────────────────────────────
local answer = { code = 200, data = "good" }
T.module("socket", { skip = function(n, ...) return select(n + 1, ...) end })
T.module("socket.http", { request = function(request)
    if answer.data then request.sink(answer.data) end
    return 1, answer.code, {}, "status"
end })
T.module("socket.url", { parse = function(address) return { scheme = address:match("^(%a+):") } end })
T.module("ltn12", { sink = { table = function(into) return function(part) into[#into + 1] = part end end } })
T.module("socketutil", { set_timeout = function() end, reset_timeout = function() end })
local viewer
T.module("ui/widget/imageviewer", { new = function(_, o)
    viewer = o
    function o:switchToImageNum() end
    return o
end })
function k.ui.manager:show() end
local OPDS = dofile(T.stock() .. "/plugins/opds.koplugin/opdspse.lua")
local function pages()
    OPDS:streamPages("https://books.example/page/{pageNumber}?w={maxWidth}", 9)
    asked, icons = {}, 0
    return viewer.image
end
local function warned(page, name)
    check(not opened("resources/koreader.png"), name .. ": KOReader's logo is not opened")
    if not check(page and page:getWidth() == W and page:getHeight() == H, name .. ": a page the size of the screen") then return end
    check(gray(page, 0, 0) == 0xFF and gray(page, W - 1, H - 1) == 0xFF and gray(page, W / 2, H / 4) == 0xFF, name .. ": the page is white")
    check(icons == 1 and gray(page, W / 2, H / 2) == 0, name .. ": the warning icon is in the middle")
end
for name, reply in pairs({
    ["the server says no"] = { code = 404, data = "bad" }, ["no connection"] = { code = "timeout" },
    ["no picture came"] = { code = 200, data = "bad" },
}) do
    answer = reply
    warned(pages()[3], name)
end
answer = { code = 200, data = "good" }
warned(pages().cover, "no page number")
local one, two = viewer.image.cover, viewer.image.cover
check(one ~= two, "each failed page is its own picture, because the viewer frees it")
no_icon = true
local plain = pages().cover
check(plain and gray(plain, W / 2, H / 2) == 0xFF and not opened("resources/koreader.png"), "without the icon the page is plain white")
no_icon = false
local good = pages()[1]
check(good:getWidth() == 40 and gray(good, 5, 5) == 0x77 and icons == 0, "a page that loads is what the server sent")

-- The Sleep screen is 2-sleep-screen-plain.lua's: without that patch it is KOReader's own again, logo included.
local Device = require("device")
Device.screen_saver_mode, asked, icons = true, {}, 0
local logo = RenderImage:renderImageFile("resources/koreader.png", false)
check(opened("resources/koreader.png") and logo:getWidth() == 40 and icons == 0, "a Sleep screen without a picture is not the failed page")
Device.screen_saver_mode = false

-- Any other picture is read as before.
decoded = {}
local file = T.repo .. "/docs/brand/fern-active.png"
check(RenderImage:renderImageFile(file, false):getWidth() == 40 and decoded[1] == bytes(file), "another picture is read as before")
check(RenderImage:renderImageFile("/no/such.png") == nil, "a missing picture stays missing")

-- ── The HTTP inspector's tab icon ───────────────────────────────────────
G_reader_settings:saveSetting("httpinspector", { port = 8080 })
local Inspector = plugins.load("httpinspector")
local function inspector(document)
    local plugin = plugins.new(Inspector, { document = document, menu = { registerToMainMenu = function() end } })
    check(plugin.fern_tab_icon, "the plugin starts with the Fern tab icon")
    plugin.http_socket = { send = function(_, response, id) plugin.sent, plugin.id = response, id end }
    return plugin
end
local function ask(plugin, what)
    asked = {}
    local event = plugin:onRequest(what .. " HTTP/1.1\r\nHost: kobo\r\n\r\n", "r7")
    eq(event and event.handler, "onInputEvent", what .. ": a request keeps the Kobo awake as before")
    eq(plugin.id, "r7", what .. ": the answer goes to who asked")
    return plugin.sent:match("^(.-)\r\n"), plugin.sent:match("\r\n\r\n(.*)$"), plugin.sent
end
local frond = bytes(T.repo .. "/docs/brand/fern-active.png")
for _, place in ipairs({ "Home", "a book" }) do
    local plugin = inspector(place == "a book" and {} or nil)
    local status, body, all = ask(plugin, "GET /favicon.ico")
    check(not opened("resources/koreader.png"), place .. ": KOReader's logo is not opened")
    eq(status, "HTTP/1.0 200 OK", place .. ": the tab icon is there")
    check(body == frond, place .. ": the tab icon is the frond")
    check(all:find("Content-Type: image/png\r\n", 1, true), place .. ": as a PNG")
    eq(ask(plugin, "GET /"), "HTTP/1.0 302 Found", place .. ": the start page is where it was")
    eq(ask(plugin, "GET /nothing.html"), "HTTP/1.0 404 Not Found", place .. ": a missing file is still missing")
    eq(ask(plugin, "POST /favicon.ico"), "HTTP/1.0 405 Method Not Allowed", place .. ": only GET, as before")
    status, body = ask(plugin, "GET /koreader/")
    check(status == "HTTP/1.0 200 OK" and body:find("KOReader", 1, true), place .. ": the inspector's page is its own")
end
local name = package.loaded.kobo_fern_name
name.tab_icon = "/no/such.png"
local status = ask(inspector(), "GET /favicon.ico")
check(status == "HTTP/1.0 404 Not Found" and not opened("resources/koreader.png"), "without the frond there is no tab icon")

io.open = real_open
T.finish()
