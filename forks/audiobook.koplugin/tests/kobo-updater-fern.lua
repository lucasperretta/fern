-- run-host:
-- covers: forks/audiobook.koplugin/_meta.lua forks/audiobook.koplugin/main.lua
-- covers: forks/audiobook.koplugin/updater.lua
-- tier: read-along
-- The plugin updates with Fern. A release of the plugin Fern's copy was made from would replace that copy and leave no
-- backup, so the menu has no "Check for updates", and the updater neither asks for a release nor installs one.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local Children = T.use("children")
T.module("audiobook_gettext", function(text) return text end)
local root = T.plugin()
local shown = {}
k.ui.manager.show = function(_, window) shown[#shown + 1] = window end
for kind, name in pairs({ info = "ui/widget/infomessage", confirm = "ui/widget/confirmbox" }) do
    T.module(name, { new = function(_, window) window.kind = kind; return window end })
end
T.module("ui/network/manager", { isConnected = function() return true end })

-- An updater on a network where the original plugin has a newer release.
local release = { tag = "v99.0.0", version = "99.0.0", zip_url = "https://example.invalid/upstream.zip" }
local asked = 0
local function updaterOf(folder)
    local updater = dofile(folder .. "/updater.lua")
    T.upvalue(updater.checkForUpdate, "fetchLatestRelease", function() asked = asked + 1; return release end)
    return updater
end

local Updater = updaterOf(root)
check(dofile(root .. "/_meta.lua").fern == true, "_meta.lua marks Fern's fork")
check(Updater.isFernFork(), "the updater sees Fern's fork")
Updater._performUpdate({}, release)
check(#shown == 1 and shown[1].text == "This plugin updates with Fern.", "_performUpdate refuses in Fern's fork")
local performed = false
Updater._performUpdate = function() performed = true end
shown = {}
Updater.checkForUpdate({})
eq(asked, 0, "no release is asked for")
check(#shown == 1 and shown[1].kind == "info" and shown[1].text == "This plugin updates with Fern.",
    "the check says where updates come from, and offers nothing")
check(not performed, "nothing is installed")

-- The same updater beside a _meta.lua without Fern's mark offers that release: the checks above can tell.
local original = T.folder()
Children.write(original .. "/updater.lua", Children.read(root .. "/updater.lua"))
Children.write(original .. "/_meta.lua", 'return { name = "audiobook", version = "0.6.20" }\n')
shown = {}
updaterOf(original).checkForUpdate({})
check(asked == 1 and shown[#shown].kind == "confirm", "without the mark, the release is offered")

-- The menu, with Fern's theme and without it.
local function labels(theme)
    T.module("kobo_theme", theme)
    local App, menu, found = dofile(root .. "/main.lua"), {}, {}
    T.upvalue(App.addToMainMenu, "MenuBuilder", {}) -- init() fills these two
    T.upvalue(App._isFernFork, "PLUGIN_PATH", root .. "/")
    setmetatable({ _init_ok = true, ui = { document = {} } }, { __index = App }):addToMainMenu(menu)
    for _, row in ipairs(menu.audiobook.sub_item_table) do if row.text then found[row.text] = true end end
    return found
end
for name, theme in pairs({ ["with Fern's theme"] = {}, ["without it"] = false }) do
    local rows = labels(theme or nil)
    check(rows["Generate bug report"] and rows["About / Debug info"], name .. ": the rows around it are there")
    check(not rows["Check for updates"], name .. ": no row looks for updates")
end

T.finish()
