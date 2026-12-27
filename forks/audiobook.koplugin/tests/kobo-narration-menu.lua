-- run-host:
-- covers: forks/audiobook.koplugin/_meta.lua forks/audiobook.koplugin/audiobook_gettext.lua
-- covers: forks/audiobook.koplugin/l10n/cs/koreader.po forks/audiobook.koplugin/l10n/es/koreader.po
-- covers: forks/audiobook.koplugin/l10n/fr/koreader.po forks/audiobook.koplugin/l10n/sk/koreader.po
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/pagebuttons.lua
-- tier: read-along
-- The plugin's rows in KOReader's menu, its buttons in the Dictionary and what a saved play gesture does: no row
-- starts or shapes text-to-speech, and no gesture that existed before starts it. Play from the Dictionary waits until
-- the selection has closed; a sleep in that moment cancels it. The switches only text-to-speech read are not offered
-- either, in General settings or in the plugin's description, in any language.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
T.koreader()
T.module("audiobook_gettext", function(s) return s end)
local Audiobook = dofile(T.plugin() .. "/main.lua")
local bind = T.upvalue

bind(Audiobook.addToMainMenu, "MenuBuilder", {})
local selected
local modern, legacy = {}, {}
local selection = {pos0 = "start", pos1 = "end"}
local lookup = {word = "chapter", highlight = {selected_text = selection}}
local waiting, played = {}, {}
bind(Audiobook._registerDictButtons, "UIManager", {
    close = function(_, widget) check(widget == lookup) end,
    scheduleIn = function(_, _, fn) waiting[#waiting + 1] = fn end,
    unschedule = function() end,
})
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
    startAlignedAudioFromSelection = function(_, passage) played[#played + 1] = passage end,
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
    check(not find(rows, label), label)
end
for _, label in ipairs({"Play unaligned audiobook", "Audiobookshelf", "General settings"}) do
    check(find(rows, label), label)
end
check(find(rows, "Play unaligned audiobook").fern_unaligned_audiobook)
do
    -- Four switches only text-to-speech read are gone; their neighbors keep their order.
    local labels = {}
    for _, item in ipairs(find(rows, "General settings").sub_item_table) do
        labels[#labels + 1] = item.text or "(value)"
    end
    -- "(value)": a row whose label holds its setting, such as Highlight style.
    T.eq(table.concat(labels, " | "), "Session recorder settings | (value) | Allow speaker playback without Bluetooth | "
        .. "Keep playing when lid is closed | (value) | (value) | "
        .. "(value) | Keep player space | (value) | "
        .. "(value) | (value) | Corner player: Speed button | Page buttons control audio | Page buttons: press | "
        .. "Page buttons: act on button down | Page buttons: hold | Headphone buttons | Group short cues (e-ink) | "
        .. "Double tap a word to play its narration | Follow narration page (aligned) | Keep the audiobook bar | "
        .. "Lock Fern page margins | Keep status bars during read-aloud | Sleep timer | "
        .. "Put device to sleep when timer ends | (value) | Back and Skip on the classic bar", "General settings")
    for _, label in ipairs({ "Highlight sentences", "Auto-advance pages", "Highlight words",
            "Pause reading when a menu opens" }) do check(not find(rows, label), label) end
end
-- Page buttons: act on button down, on by default, disables the hold below it, which keeps its saved choice.
do
    local buttons, saved = dofile(T.plugin() .. "/pagebuttons.lua"), { page_buttons_hold = "sentence" }
    local owner = setmetatable({ _init_ok = true, _page_buttons = buttons,
        getSetting = function(_, key, default) if saved[key] ~= nil then return saved[key] end return default end,
        setSetting = function(_, key, value) saved[key] = value end }, { __index = Audiobook })
    local list = {}
    owner:addToMainMenu(list)
    local general, at = find(list.audiobook.sub_item_table, "General settings").sub_item_table, nil
    for i, item in ipairs(general) do if item.text == "Page buttons: act on button down" then at = i end end
    local down, press, hold = general[at], general[at - 1], general[at + 1]
    local function state(what, on, hold_on, press_on)
        check(down.enabled_func == nil and down.checked_func() == on, what .. ": the switch")
        check(hold.enabled_func() == hold_on and press.enabled_func() == press_on, what .. ": press and hold")
        T.eq(hold.text_func(), "Page buttons: hold (Sentence)", what .. ": the hold's saved choice")
    end
    state("nothing saved for it", true, false, true)
    down.callback()
    check(saved.page_buttons_on_down == false, "saved off")
    state("off", false, true, true)
    saved.page_buttons_audio = false
    state("off, page buttons off", false, false, false)
    down.callback()
    state("on, page buttons off", true, false, false)
end
-- The four switches of the narration refresh and the two rows of the Large player bar are gone, and so is
-- Change speed without a pause with its lead: a saved "on" is dropped without a word. What was saved for them goes once, and nothing else does.
do
    local before, saved, writes = G_reader_settings, nil, 0
    G_reader_settings = {
        readSetting = function(_, key) if key == "audiobook_settings" then return saved end end,
        saveSetting = function(_, key, value) T.eq(key, "audiobook_settings", "the setting saved"); saved, writes = value, writes + 1 end,
    }
    local function drop(values)
        saved, writes = values, 0
        Audiobook:_dropRemovedSettings()
        return writes
    end
    T.eq(drop{ aligned_focus_day_du_trial = true, aligned_focus_day_gl16_trial = false, aligned_focus_day_waveform_trial = true,
        skip_repeated_cue_refresh_trial = false, large_mini_bar = true, bar_button_order = { "title", "play" },
        live_speed_player = true, live_speed_lead_ms = 2000,
        classic_player_skips = true, aligned_focus_dim = 60, highlight_group_cues = false }, 8, "each is taken out")
    local left = {}
    for key, value in pairs(saved) do left[#left + 1] = key .. "=" .. tostring(value) end
    table.sort(left)
    T.eq(table.concat(left, " "), "aligned_focus_dim=60 classic_player_skips=true highlight_group_cues=false",
        "the others stay")
    T.eq(drop(saved), 0, "the next start writes nothing")
    T.eq(drop(nil), 0, "nor does a new install")
    T.eq(saved, nil, "which gets no settings from it")
    G_reader_settings = before
end
local bluetooth = menu.audiobook_bluetooth.sub_item_table_func
local kindle = false
bind(bluetooth, "Device", { isKindle = function() return kindle end, isAndroid = function() return false end })
bind(bluetooth, "BtUI", { buildBluetoothMenu = function() return { { text = "Bluetooth" } } end })
local controls = bluetooth()
check(not find(controls, "Reconnect BT on track change"))
check(find(controls, "Headset media buttons"))
kindle = true
function plugin:toggleSetting(key)
    check(key == "kindle_bt_reconnect_on_track")
    selected = key
end
find(bluetooth(), "Reconnect BT on track change").callback()
check(selected == "kindle_bt_reconnect_on_track")
check(rows[1].text_func() == "Play aligned/enriched audiobook")
rows[1].callback()
check(selected == "play")

plugin:_registerDictButtons()
plugin:onDictButtonsReady(lookup, legacy)
check(#modern == 1 and modern[1].id == "audiobook_play_aligned")
check(#legacy == 1 and legacy[1][1].id == "audiobook_play_aligned")
for name, tap in pairs({
    ["the Dictionary's button"] = function() modern[1].callback(lookup) end,
    ["the older Dictionary's button"] = function() legacy[1][1].callback() end,
}) do
    for _, sleep in ipairs({false, true}) do
        waiting, played = {}, {}
        tap()
        check(#played == 0 and #waiting == 1, name .. " waits until the selection has closed")
        local fire = waiting[1]
        if sleep then
            plugin:onSuspend()
            plugin._bt_suspended = nil      -- and awake again before the wait is over
        end
        fire()
        if sleep then
            check(#played == 0, name .. ": Play tapped before a sleep starts after the wake")
        else
            check(#played == 1 and played[1] == selection, name .. " plays the selected passage")
        end
    end
end

check(plugin:onAudiobookToggle())
local paused, resumed = false, false
plugin.media_sync = { state = "playing", isPlaying = function() return true end }
function plugin:pauseReadAlong() paused = true end
function plugin:resumeReadAlong() resumed = true end
check(plugin:onAudiobookToggle() and paused and not resumed)
plugin.media_sync = { state = "paused", isPlaying = function() return false end, isPaused = function() return true end }
check(plugin:onAudiobookToggle() and resumed)

-- The description in KOReader's plugin list: the whole text of each language, without the two lines.
for lang, gone in pairs({
    C = { "• Sentence highlighting option", "• Auto-advance pages" },
    es = { "• Opción de resaltado de oraciones", "• Avance automático de páginas" },
    fr = { "• Option de surlignage des phrases", "• Avance automatique des pages" },
    cs = { "• Volitelné zvýrazňování vět", "• Automatické otáčení stránek" },
    sk = { "• Voliteľné zvýrazňovanie viet", "• Automatické otáčanie strán" },
}) do
    T.module("gettext", { current_lang = lang })
    local real, whole = dofile(T.plugin() .. "/audiobook_gettext.lua"), nil
    T.module("audiobook_gettext", function(text)
        local translated = real(text)
        if text:find("\n", 1, true) then whole = translated end
        return translated
    end)
    local description = dofile(T.plugin() .. "/_meta.lua").description
    for _, line in ipairs(gone) do
        check(not whole:find(line, 1, true), lang .. ": no obsolete switch")
    end
    check(description == whole, lang .. ": " .. description)
    check(lang == "C" or not whole:find("Text-to-Speech with", 1, true), lang .. ": localized description")
end
T.finish()
