local root = assert(arg[1]) .. "/"
local noop = function() end
package.loaded.audiobook_gettext = function(text) return text end
package.loaded.logger = { dbg = noop, warn = noop }
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, options) return options end }

local Audiobook = dofile(root .. "main.lua")
local function bind(method, name, value)
    for index = 1, debug.getinfo(method, "u").nups do
        local current = debug.getupvalue(method, index)
        if current == name then
            debug.setupvalue(method, index, value)
            return
        end
    end
    error("Missing fixture binding: " .. name)
end

bind(Audiobook.addToMainMenu, "MenuBuilder", {})
local selected
local modern, legacy = {}, {}
local selection = {pos0 = "start", pos1 = "end"}
local lookup = {word = "chapter", highlight = {selected_text = selection}}
local scheduled_selection
bind(Audiobook._registerDictButtons, "UIManager", {close = function(_, widget) assert(widget == lookup) end})
local plugin = setmetatable({
    _init_ok = true,
    ui = { document = {}, dictionary = { addToDictButtons = function(_, item)
        modern[#modern + 1] = item
    end } },
    _narrationPlayer = function() return nil end,
    openNarrationPlayer = function() return false end,
    startMediaPlayback = function() selected = "play" end,
    sync_controller = {isPlaying = function() return false end, isPaused = function() return false end},
    _snapshotSelectedText = function(_, passage) return passage end,
    _playAfterSelectionCloses = function(_, passage) scheduled_selection = passage end,
    startReadAlong = function() error("An existing gesture started synthesized speech") end,
}, {__index = Audiobook})

local menu = {}
plugin:addToMainMenu(menu)
local function find(menu_items, label)
    for _, item in ipairs(menu_items) do
        if item.text == label then return item end
        if item.sub_item_table then
            local found = find(item.sub_item_table, label)
            if found then return found end
        end
    end
end
local rows = menu.audiobook.sub_item_table
for _, label in ipairs({
    "Start Text-to-Speech from current page",
    "Run device benchmark",
    "Hide control bar while playing (experimental)",
    "Hide progress bar during read-along",
}) do
    assert(not find(rows, label), label)
end
for _, label in ipairs({"Play unaligned audiobook", "Audiobookshelf", "General settings"}) do
    assert(find(rows, label), label)
end
assert(find(rows, "Play unaligned audiobook").fern_unaligned_audiobook)
local bluetooth = menu.audiobook_bluetooth.sub_item_table_func
local kindle = false
bind(bluetooth, "Device", { isKindle = function() return kindle end })
bind(bluetooth, "BtUI", { buildBluetoothMenu = function() return { { text = "Bluetooth" } } end })
local controls = bluetooth()
assert(not find(controls, "Reconnect BT on track change"))
assert(find(controls, "Headset media buttons"))
kindle = true
function plugin:toggleSetting(key)
    assert(key == "kindle_bt_reconnect_on_track")
    selected = key
end
find(bluetooth(), "Reconnect BT on track change").callback()
assert(selected == "kindle_bt_reconnect_on_track")
assert(rows[1].text_func() == "Play aligned/enriched audiobook")
rows[1].callback()
assert(selected == "play")

plugin:_registerDictButtons()
plugin:onDictButtonsReady(lookup, legacy)
assert(#modern == 1 and modern[1].id == "audiobook_play_aligned")
assert(#legacy == 1 and legacy[1][1].id == "audiobook_play_aligned")
modern[1].callback(lookup)
assert(scheduled_selection == selection)
scheduled_selection = nil
legacy[1][1].callback()
assert(scheduled_selection == selection)

assert(plugin:onAudiobookToggle())
local paused, resumed = false, false
plugin.media_sync = { state = "playing", isPlaying = function() return true end }
function plugin:pauseReadAlong() paused = true end
function plugin:resumeReadAlong() resumed = true end
assert(plugin:onAudiobookToggle() and paused and not resumed)
plugin.media_sync = { state = "paused", isPlaying = function() return false end, isPaused = function() return true end }
assert(plugin:onAudiobookToggle() and resumed)
print("Narration menus, dictionary actions, and saved playback gestures passed.")
