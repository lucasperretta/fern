-- run-host:
-- covers: patches/2-kobo-reader-sheets.lua patches/2-fern-reading-lookup.lua
-- covers: patches/2-fern-reading-highlight-pickers.lua patches/KoboActionSheet.lua
-- covers: patches/KoboPressFeedback.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/FernStatistics.lua patches/FernVocabulary.lua patches/FernWindow.lua
-- covers: patches/FernPlugin.lua
-- tier: everyday
-- The reading patches loaded together, with the real sheet, on stock's own ReaderHighlight, ReaderDictionary
-- and dictionary window: a held word's Dictionary opens the result on the Selected word sheet, Full entry
-- opens the dictionary window as Fern's sheet and Back returns; Style and Color are pages of the Saved highlight sheet. The
-- other tests use a stand-in for one side of each of these, so only this one notices when the two sides or
-- stock stop fitting together.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader{ ui = "stock", settings = { kobo_theme_intensity = "medium", disable_lookup_history = true } }
local UIManager, Geom = k.ui.manager, require("ui/geometry")
T.module("ffi/archiver", {}) -- C libraries the dictionary module loads and a lookup does not use
T.module("ffi/utf8proc", {})
T.module("ui/network/manager", { isConnected = function() return true end })
local W = T.use("highlights")
T.use("registry") -- the lookup patch loads userpatch
local ReaderHighlight = require("apps/reader/modules/readerhighlight")
local ReaderDictionary = require("apps/reader/modules/readerdictionary")
local DictQuickLookup = require("ui/widget/dictquicklookup")
local searched = {} -- the dictionary program, which gives two results for every word
local search_seconds, blocked = 0, false
function k.device.input:inhibitInputUntil(enabled) blocked = enabled end
function ReaderDictionary:startSdcv(word)
    searched[#searched + 1] = word
    k.ui.advance(search_seconds)
    return { { dict = "Oxford", word = word, definition = "The land along a sea." },
        { dict = "Collins", word = word, definition = "The land by water." } }
end
-- Every selection button as stock registers it, before any patch.
local stock = setmetatable({ view = { highlight = {} }, document = { info = { has_pages = false } },
    ui = { registerPostInitCallback = function() end } }, { __index = ReaderHighlight })
stock:init()

T.patch("KoboActionSheet")
local Theme = T.patch("KoboTheme") -- a tinted icon is drawn by C code
Theme.tintedIcon = function(file, size) return require("ui/widget/iconwidget"):new{ file = file, width = size, height = size } end
local R = T.patch("2-kobo-reader-sheets")
T.patch("2-fern-reading-highlight-pickers")
T.patch("2-fern-reading-lookup")

local function top() return UIManager:getTopmostVisibleWidget() end
local function targets(sheet)
    local ids = {}
    for _, target in ipairs(sheet.targets) do ids[target.id] = target end
    return ids
end
local function tap(id)
    local sheet = top()
    local at = assert(targets(sheet)[id], "no " .. id .. " on the sheet").screen
    local x, y = at.x + math.floor(at.w / 2), at.y + math.floor(at.h / 2)
    sheet:onTapSheet(nil, { pos = Geom:new{ x = x, y = y, w = 0, h = 0 } })
    k.ui.tick()
end

-- ── The names Fern looks for are stock's ────────────────────────────────
for key, factory in pairs(stock._highlight_buttons) do
    local known = R.KNOWN[key]
    check(known, "stock's selection button " .. key .. " has a place on Fern's sheets")
    if known and known.native then
        eq(factory(stock).text, known.native, key .. ": the label Fern replaces is stock's")
    end
end

-- ── A word: Dictionary, Full entry, Back ────────────────────────
local function holdWord()
    k.ui.reset()
    UIManager:show(require("ui/widget/widget"):new{ name = "ReaderUI" })
    local hl = W.highlight{ text = "shore" }
    hl._highlight_buttons["06_dictionary"] = stock._highlight_buttons["06_dictionary"]
    function hl.highlightFromHoldPos() end
    function hl.view.pageToScreenTransform(_, _, box) return box end
    hl.ui.menu = { registerToMainMenu = function() end }
    hl.ui.dictionary = ReaderDictionary:new{ ui = hl.ui }
    hl.ui.dictionary.enabled_dict_names = { "Oxford", "Collins" } -- none is on the disk here
    W.release(hl, true)
    return hl
end
local hl = holdWord()
local sheet = top()
eq(sheet.kind, "word", "holding a word opens the Selected word sheet")
tap("06_dictionary")
eq(table.concat(searched, ","), "shore", "Dictionary looks the held word up once")
eq(#DictQuickLookup.window_list, 0, "the result needs no dictionary window")
eq(top():page().title, "shore", "the result is a page of the sheet")
eq(top():page().quote, "The land along a sea.", "the result's definition")
tap("back")
eq(top().kind, "word", "Back returns to the Selected word sheet")
check(targets(top())["06_dictionary"], "with its rows")
tap("06_dictionary")
k.ui.advance(4)
tap("full")
check(not blocked, "Full entry accepts input after four seconds spent reading the definition")
local window = top()
eq(DictQuickLookup.window_list[1], window, "Full entry opens the dictionary window")
local canvas = window._fern and window._fern.canvas
check(canvas and canvas:control("back"), "drawn as Fern's sheet, with Back")
canvas:activate("back")
k.ui.tick()
eq(#DictQuickLookup.window_list, 0, "Back closes the window")
eq(top().kind, "word", "Back shows the Selected word sheet again")
eq(hl.selected_text.text, "shore", "the word is still selected")

-- A result arriving through the native route after a slow search still
-- blocks the tap that was meant for the search window.
hl = holdWord()
search_seconds = 4
blocked = false
hl.ui.dictionary:stardictLookup("shore", { "Oxford" }, true)
check(blocked, "a genuinely slow lookup still blocks pending input")

-- ── Style and Color on the Saved highlight sheet ────────────────────────
k.ui.reset()
hl = W.highlight()
hl.highlight_colors = { { "Yellow", "yellow" }, { "Gray", "gray" } }
R.showHighlight(hl, 1)
local item = hl.ui.annotation.annotations[1]
item.color = "yellow"
sheet = top()
tap("style")
eq(top(), sheet, "Style opens on the same sheet")
tap("drawer:underscore")
eq(item.drawer, "underscore", "a style is applied")
eq(top(), sheet, "the sheet stays open after a choice")
tap("back")
tap("color")
tap("color:gray")
eq(item.color, "gray", "a color is applied")
tap("back")
check(targets(sheet).style and targets(sheet).color, "Back returns to the Saved highlight sheet")
local opened = {}
for _, entry in ipairs(W.log) do opened[entry] = true end
check(not opened["style:1"] and not opened["color:1"], "stock's selectors are not shown")
T.finish()
