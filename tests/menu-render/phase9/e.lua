-- KOBO_RENDER_SCRIPT=phase9/e.lua. The page before an export, its windows and the results, over an exporter plugin
-- that only answers.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
step("env")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
fakeDevice.screen = screen
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
    isCharged = function() return false end, getBatterySymbol = function() return "" end }
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    canUseWAL = true, isKobo = true, hasGSensor = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {} } end
    if k == "getPowerDevice" then return function() return power end end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
step("device"); require("document/canvascontext"):init(fakeDevice)
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local Font = require("ui/font")
local fonts = Font.fontmap
for name, font in pairs(fonts) do if not font:find("Noto") then fonts[name] = fonts.cfont end end
for i, name in pairs(Font.fallbacks) do
    if name == "nerdfonts/symbols.ttf" or name:match("^freefont/") then
        Font.fallbacks[i] = "../icons/" .. name:match("[^/]+$")
    end
end
local UIManager = require("ui/uimanager")
local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local s = ""
        for j = 3, 0, -1 do
            local idx = math.floor(n / 64 ^ j) % 64
            s = s .. b64chars:sub(idx + 1, idx + 1)
        end
        if not b then s = s:sub(1, 2) .. "==" elseif not c then s = s:sub(1, 3) .. "=" end
        out[#out + 1] = s
    end
    return table.concat(out)
end
local function emit(name, bb)
    local path = "/tmp/" .. name .. ".png"
    (bb or screen.bb):writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end
local Theme = dofile("/patches/KoboTheme.lua")
G_reader_settings:saveSetting("home_dir", "/tmp/books")
G_reader_settings:saveSetting("lastdir", "/tmp/books")
step("reader"); require("apps/filemanager/filemanager").instance = {}
for _, name in ipairs{ "2-fern-dialogs-quiet", "2-fern-dialogs-shared" } do dofile("/patches/" .. name .. ".lua") end
local F = dofile("/patches/FernFileActions.lua").install()
local Export = dofile("/patches/2-fern-export-forms.lua")
local shown = {}
UIManager.show = function(_, widget) if widget then shown[#shown + 1] = widget end end
UIManager.close = function(_, widget)
    for i = #shown, 1, -1 do if shown[i] == widget then table.remove(shown, i) end end
end
UIManager.setDirty = function() end
UIManager.isSubwidgetShown = function() return false end
local function draw(name, widget)
    widget = widget or shown[#shown]
    screen.bb:fill(BB.COLOR_WHITE)
    if widget == shown[1] and #shown > 1 then
        for _, layer in ipairs(shown) do layer:paintTo(screen.bb, 0, 0) end
    else
        widget:paintTo(screen.bb, 0, 0)
    end
    local canvas = widget.items and widget or widget[1]
    for _, c in ipairs(canvas.controls or {}) do
        assert(c.x >= 0 and c.y >= 0 and c.x + c.w <= canvas.dimen.w and c.y + c.h <= canvas.dimen.h, name .. ": a target leaves the window: " .. c.id)
    end
    assert(not canvas.dimen or canvas.dimen.w <= W and canvas.dimen.h <= H, name .. " exceeds the screen")
    screen.bb:setInverse(0)
    emit(name)
    screen.bb:setInverse(screen.night_mode and 1 or 0)
    shown = {}
end
local function noop() end
local function target(name, text, remote)
    return { name = name, is_remote = remote, settings = {}, isEnabled = function(self) return self.enabled end, export = function() return true end,
        getMenuTable = function(self) return { text = text, checked_func = function() return self.enabled end, callback = noop,
            sub_item_table = remote and { { text = "Set authorization token", callback = noop }, { text = "Export to " .. text, checked_func = function() return self.enabled end, callback = noop },
                { text = "Help", callback = noop } } or nil } end }
end
local plugins = dofile("/icons/stock-plugin.lua")()
package.loaded.clip = { new = noop }
package.loaded.provider = { size = function() return 0 end }
package.loaded.dispatcher = { registerAction = noop }
local labels = { html = "Html", json = "Json", markdown = "Markdown", my_clippings = "My clippings",
    readwise = "Readwise", joplin = "Joplin", nextcloud = "Nextcloud Notes", text = "Text", xmnote = "XMNote" }
local remote = { readwise = true, joplin = true, nextcloud = true, xmnote = true }
for name, label in pairs(labels) do package.loaded["target/" .. name] = target(name, label, remote[name]) end
local Exporter = plugins.load("exporter", "/icons")
local function exporter(on)
    local instance = plugins.new(Exporter, { menu = { registerToMainMenu = noop },
        folder_shortcuts = { registerShortcut = noop }, bookinfo = { expandString = noop } })
    instance.default_clipping_dir = "/tmp/books/clippings"
    for name, dest in pairs(instance.targets) do
        assert(dest._fern_forms)
        dest.enabled = on and (name == "markdown" or name == "readwise")
    end
    return instance
end
local InfoMessage = require("ui/widget/infomessage")
local book = { ["/tmp/books/The Quiet Harbor and Other Letters from the Last Lighthouse on the Northern Coast.epub"] = true }
local function row(label)
    local win = shown[#shown]
    for _, item in ipairs(win.items) do
        if item.widget and item.widget.text == label then
            for _, c in ipairs(win.controls) do if item.y >= c.y and item.y < c.y + c.h then return win:activate(c.id) end end
        end
    end
    error("no row " .. label)
end
local scenes = {
    { "page", function() Export.open(exporter(true), book) end },
    { "page-none", function() Export.open(exporter(false), { a = true, b = true, c = true }) end },
    { "formats", function() Export.open(exporter(true), book); row("Formats and services") end },
    { "service", function() Export.open(exporter(true), book); row("Formats and services"); row("Readwise") end },
    { "style", function()
        local one = exporter(true)
        one.settings.filter = { style = { lighten = true, underscore = true } }
        Export.open(one, book); row("Highlight style")
    end },
    { "color", function() Export.open(exporter(true), book); row("Highlight color") end },
    { "filename", function()
        exporter(true):setFilename()
        assert(shown[1].title == "Export filename")
        return shown[1]
    end },
    { "running", function() return InfoMessage:new{ text = "Exporting may take several seconds…" } end },
    { "done", function() return InfoMessage:new{ text = "markdown: Exported to /tmp/books/clippings/highlights.md.\nhtml: Exported to /tmp/books/clippings/highlights.html." } end },
    { "failed", function()
        exporter(true):exportClippings({})
        return InfoMessage:new{ text = "markdown: Exported to /tmp/books/clippings/2026-04-03 Mara Quill - The Quiet Harbor and Other Letters from the Last Lighthouse.md.\nreadwise: Failed to export." }
    end },
    { "nothing", function() return InfoMessage:new{ text = "No highlights to export" } end },
    { "spanish", function() return Export.menuWindow("Formatos y servicios para exportar los subrayados", {
        { text = "Exportar los enlaces de vuelta al libro en cada uno de los subrayados y notas", checked_func = function() return true end, callback = noop },
        { text = "Cambiar el formato de los subrayados según su estilo", callback = noop } }) end },
}
for _, land in ipairs({ false, true }) do
    W, H = land and 1680 or 1264, land and 1264 or 1680
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    for _, night in ipairs({ false, true }) do
        screen.night_mode = night
        screen.bb:setInverse(night and 1 or 0)
        Theme.set("palette", "oak")
        Theme.invalidate()
        local prefix = (land and "land-" or "up-") .. (night and "night-" or "light-")
        for _, scene in ipairs(scenes) do
            F.ctx = {}
            shown = {}
            step(prefix .. scene[1])
            draw(prefix .. scene[1], scene[2]())
            collectgarbage()
        end
    end
end
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
