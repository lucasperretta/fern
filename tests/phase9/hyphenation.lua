-- run-host:
-- covers: patches/2-fern-hyphenation.lua patches/FernTextPage.lua patches/KoboMenuPanel.lua patches/KoboUndo.lua
-- covers: patches/*.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = { eq = T.eq, finish = T.finish, module = T.module, folder = T.folder }

function H.gesture(k, kind, x, y)
    k.ui.manager:handleInputEvent(require("ui/event"):new("Gesture", {
        ges = kind, time = k.clock, pos = require("ui/geometry"):new{ x = x, y = y },
    }))
end

function H.scene()
    local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = false }
    G_reader_settings:saveSetting("kobo_theme_intensity", "medium")
    local widgets = T.use("widgets")
    T.patch("KoboTheme").tintedIcon = function(file, size)
        return widgets.IconWidget:new{ file = file, width = size, height = size }
    end
    local text, panel = T.patch("FernTextPage"), T.patch("KoboMenuPanel")
    return k, text, panel
end

function H.book()
    local book = {
        configurable = { font_size = 22, line_spacing = 100, h_page_margins = {10, 10},
            t_page_margin = 15, b_page_margin = 15, sync_t_b_page_margins = 0 },
        default_font = "Serif",
    }
    local tab = { options = {} }
    local function option(key, event, default)
        tab.options[#tab.options + 1] = {
            name = key, event = event, default_value = default,
        }
    end
    option("font_size", "SetFontSize", 22)
    option("line_spacing", "SetLineSpace", 100)
    option("h_page_margins", "SetPageHorizMargins", {10, 10})
    option("t_page_margin", "SetPageTopMargin", 15)
    option("b_page_margin", "SetPageBottomMargin", 15)
    option("sync_t_b_page_margins", "SyncPageTopBottomMargins", 0)
    local ui = { document = book, config = { options = { prefix = "copt", tab } },
        font = { font_face = "Serif", face_table = {} },
        doc_settings = require("luasettings"):extend{ data = {} } }
    function ui:handleEvent(event)
        if event.handler == "onConfigChange" then
            book.configurable[event.args[1]] = event.args[2]
        end
    end
    return ui
end

function H.panel(k, Text, Kobo, ui, native)
    native = native or function() end
    local tab = Kobo.tab("text", "Layout", "type", "Layout", {})
    tab.mount_text = function(panel) return Text.mount(panel, native, "cre") end
    tab.text_cut = function(edge, width, paint) return Text.cutLine(ui, edge, width, paint) end
    tab.text_strip = function(panel, width)
        return Text.scopeRow({ ui = ui, kind = "cre", native = native, panel = panel, owner = panel.show_parent }, width)
    end
    local panel = Kobo.Panel:new{ host = "reader", ui = ui, top = 129, tab_item_table = {tab} }
    k.ui.manager:show(panel)
    assert(panel.parts.text, "the Layout widget was mounted")
    return panel
end

function H.row(k, panel, label)
    k.ui.tick()
    panel:paintTo(k.screen.bb, 0, 0)
    for _, part in ipairs(panel.parts.rows) do
        local row = part.widget
        local item = row.item
        if item and (item.text or item.text_func and item.text_func()) == label then
            return row
        end
    end
    error("row not shown: " .. label .. " on " .. panel:pageTitle())
end

function H.tapRow(k, panel, label)
    local row = H.row(k, panel, label)
    local x = row.dimen.w / 4
    H.gesture(k, "tap", row.dimen.x + x, row.dimen.y + row.dimen.h / 2)
end

function H.more(k, panel)
    local layout = panel.parts.text
    local control = assert(layout:control("more"))
    H.gesture(k, "tap", layout.dimen.x + control.x + control.w / 2,
        layout.dimen.y + control.y + control.h / 2)
    H.eq(panel:pageTitle(), "More text options", "the Layout control opens More text options")
end

function H.own(k, panel)
    H.tapRow(k, panel, "This book’s settings")
    H.eq(panel:pageTitle(), "This book’s settings", "the panel opens the book's settings")
end

local k, Text, Kobo = H.scene()
local ui = H.book()
local doc = ui.document
local LuaSettings = require("luasettings")
local path = H.folder() .. "/book.lua"
ui.doc_settings = LuaSettings:open(path)
local function noop() end
for _, name in ipairs({ "setTextEmbeddedLangs", "setTextHyphenation", "setTrustSoftHyphens",
    "setHyphLeftHyphenMin", "setHyphRightHyphenMin", "setFloatingPunctuation", "setTextMainLang" }) do
    doc[name] = noop
end
local flags = {}
function doc:setTextHyphenationSoftHyphensOnly(value) flags.soft = value end
function doc:setTextHyphenationForceAlgorithmic(value) flags.algorithmic = value end

G_reader_settings:makeTrue("hyphenation")
G_reader_settings:makeTrue("hyph_force_algorithmic")
ui.menu = { registerToMainMenu = noop }
H.module("apps/filemanager/filemanagerbookinfo", {}) -- The test has no book metadata file.
T.patch("2-fern-hyphenation")
function doc:getTextMainLangDefaultHyphDictionary() return "English_US.pattern" end
ui.userhyph = require("apps/reader/modules/readeruserhyph"):new{ ui = ui }
local Typography = require("apps/reader/modules/readertypography")
local function typography()
    local t = Typography:new{ ui = ui }
    t:onReadSettings(ui.doc_settings)
    return t
end
ui.typography = typography()
local nativeRows = {}
ui.typography:addToMainMenu(nativeRows)
local function choice(label)
    for _, group in ipairs(nativeRows.typography.sub_item_table) do
        for _, row in ipairs(group.sub_item_table or {}) do
            if row.text == label then return row end
        end
    end
    error("missing stock hyphenation choice: " .. label)
end
local panel = H.panel(k, Text, Kobo, ui, function(id) return nativeRows[id] end)
H.more(k, panel)
H.tapRow(k, panel, "Language & hyphenation")
H.tapRow(k, panel, "Soft hyphens only")
H.eq(flags.soft, true, "stock enables soft-hyphens-only")
H.eq(flags.algorithmic, false, "stock clears algorithmic")
panel:paintTo(k.screen.bb, 0, 0)
local back = panel.parts.head[1].widget.dimen
H.gesture(k, "tap", back.x + back.w / 2, back.y + back.h / 2)
H.own(k, panel)
assert(not H.row(k, panel, "Algorithmic hyphenation").item.checked_func(),
    "the per-book Algorithmic hyphenation row starts unchecked")
H.tapRow(k, panel, "Algorithmic hyphenation")
print(("After the tap: algorithmic %s, soft only %s"):format(tostring(flags.algorithmic), tostring(flags.soft)))
H.eq(flags.algorithmic, true, "the tap enables algorithmic hyphenation")
H.eq(flags.soft, false, "the tap clears soft-hyphens-only")
ui.typography:onSaveSettings()
print(("Language & hyphenation selection: Algorithmic %s, Soft hyphens only %s"):
    format(tostring(choice("Algorithmic hyphenation").checked_func()), tostring(choice("Soft hyphens only").checked_func())))
H.eq(choice("Algorithmic hyphenation").checked_func(), true, "Language & hyphenation shows Algorithmic selected")
H.eq(choice("Soft hyphens only").checked_func(), false, "Language & hyphenation clears the Soft hyphens selection")
ui.doc_settings:flush()
ui.doc_settings = LuaSettings:open(path)
local algorithmic = ui.doc_settings:readSetting("hyph_force_algorithmic")
local soft = ui.doc_settings:readSetting("hyph_soft_hyphens_only")
print(("Saved book flags: algorithmic %s, soft only %s"):format(tostring(algorithmic), tostring(soft)))
H.eq(algorithmic, true, "book saves Algorithmic hyphenation")
H.eq(soft, false, "book saves Soft hyphens only as disabled")
ui.typography = typography()
print(("After reload: algorithmic %s, soft only %s"):format(tostring(flags.algorithmic), tostring(flags.soft)))
H.eq(flags.algorithmic, true, "algorithmic remains enabled after reload")
H.eq(flags.soft, false, "soft-hyphens-only remains disabled after reload")
-- Default both toggles the other way so the per-book Soft hyphens only
-- row is now visible and unchecked.
G_reader_settings:makeFalse("hyph_force_algorithmic")
G_reader_settings:makeTrue("hyph_soft_hyphens_only")
nativeRows = {}
ui.typography:addToMainMenu(nativeRows)
panel:configChanged()
H.eq(H.row(k, panel, "Soft hyphens only").item.checked_func(), false)
H.tapRow(k, panel, "Soft hyphens only")
H.eq(flags.soft, true, "the per-book tap enables Soft hyphens only")
H.eq(flags.algorithmic, false, "the per-book tap clears Algorithmic hyphenation")
ui.typography:onSaveSettings()
H.eq(ui.doc_settings:readSetting("hyph_soft_hyphens_only"), true)
H.eq(ui.doc_settings:readSetting("hyph_force_algorithmic"), false)

ui.doc_settings:makeTrue("hyph_force_algorithmic")
ui.doc_settings:flush()
ui.doc_settings = LuaSettings:open(path)
local windows = #k.ui.windows()
ui.typography = typography()
H.eq(flags.soft, true, "a book that saved both modes keeps Soft hyphens only")
H.eq(flags.algorithmic, false, "the old conflicting flag is cleared during settings load")
H.eq(#k.ui.windows(), windows, "opening a book with both flags asks nothing")
ui.typography:onSaveSettings()
ui.doc_settings:flush()
ui.doc_settings = LuaSettings:open(path)
H.eq(ui.doc_settings:readSetting("hyph_soft_hyphens_only"), true)
H.eq(ui.doc_settings:readSetting("hyph_force_algorithmic"), false)
local Undo = T.patch("KoboUndo")
local function setFlags(settings, soft, algorithmic)
    settings:saveSetting("hyph_soft_hyphens_only", soft)
    settings:saveSetting("hyph_force_algorithmic", algorithmic)
end
local function reopen(settings)
    ui.doc_settings = LuaSettings:extend{ data = settings }
    ui.typography = typography()
    ui.typography:addToMainMenu(nativeRows)
    panel:configChanged()
end
local function expect(soft, algorithmic, what)
    H.eq(flags.soft, soft, what .. " (soft hyphens)")
    H.eq(flags.algorithmic, algorithmic, what .. " (algorithmic)")
end
setFlags(G_reader_settings, false, true)
reopen({ hyph_soft_hyphens_only = true })
expect(true, false, "book Soft hyphens only takes precedence over the inherited flag")
H.tapRow(k, panel, "Algorithmic hyphenation")
expect(false, true, "the previously unchecked Algorithmic hyphenation row enables the mode")

reopen({ hyph_alg = "@softhyphens" })
expect(true, false, "stock legacy migration resolves before Fern normalizes the pair")
H.eq(ui.doc_settings:readSetting("text_lang"), "en", "stock still migrates the language")
H.tapRow(k, panel, "Algorithmic hyphenation")
expect(false, true, "the Algorithmic hyphenation row also works after migration")

setFlags(G_reader_settings, true, false)
reopen({ hyph_alg = "@algorithm" })
expect(true, false, "a migrated algorithmic flag still obeys CREngine's soft-hyphen priority")
reopen({ hyph_soft_hyphens_only = false, hyph_alg = "@algorithm" })
expect(false, true, "an explicit false still overrides the soft-hyphen default")

setFlags(G_reader_settings, true, true)
reopen({})
expect(true, false, "a new book uses the effective pair when both defaults are true")
reopen({ hyph_soft_hyphens_only = false, hyph_force_algorithmic = false })
local function reset()
    H.tapRow(k, panel, "Reset the rest…")
    local windows = k.ui.windows()
    windows[#windows]:activate("primary")
end
reset()
expect(true, false, "Reset uses the same effective defaults as opening a book")
Undo.current():runUndo()
expect(false, false, "Undo restores the book's two flags")
reset()
choice("Algorithmic hyphenation").callback()
Undo.current():runUndo()
expect(false, true, "Undo preserves an algorithmic choice made after Reset")

setFlags(G_reader_settings, false, false)
reopen({ hyph_soft_hyphens_only = true })
reset()
expect(false, false, "Reset can switch a book back to dictionary hyphenation")
choice("Algorithmic hyphenation").callback()
Undo.current():runUndo()
expect(false, true, "Undo leaves the later mode selected even when its other flag matches Reset")
-- Saving just the enabled row must switch the effective default even
-- when the other row is unchecked in New books too….
setFlags(G_reader_settings, true, true)
reopen({ hyph_soft_hyphens_only = false, hyph_force_algorithmic = true })
local scope = Text.scopeRow({ ui = ui, kind = "cre", panel = panel }, 1100)
scope:activate("scope")
local stack = k.ui.windows()
local question = stack[#stack]
question:activate("hyph_soft_hyphens_only")
question:activate("primary")
H.eq(G_reader_settings:isTrue("hyph_soft_hyphens_only"), false,
    "saving Algorithmic hyphenation alone disables the competing default")
H.eq(G_reader_settings:isTrue("hyph_force_algorithmic"), true)
Undo.current():runUndo()
H.eq(G_reader_settings:isTrue("hyph_soft_hyphens_only"), true, "Undo restores the old default")
H.eq(G_reader_settings:isTrue("hyph_force_algorithmic"), true, "Undo preserves the old saved value")
scope:free()

-- The stock hold dialog is reachable through the Fern panel.
panel:paintTo(k.screen.bb, 0, 0)
back = panel.parts.head[1].widget.dimen
H.gesture(k, "tap", back.x + back.w / 2, back.y + back.h / 2)
H.tapRow(k, panel, "Language & hyphenation")
local MultiConfirmBox = require("ui/widget/multiconfirmbox")
local function holdChoice(label)
    local row = H.row(k, panel, label)
    local windows = #k.ui.windows()
    H.gesture(k, "hold", row.dimen.x + row.dimen.w / 4, row.dimen.y + row.dimen.h / 2)
    local stack = k.ui.windows()
    H.eq(#stack, windows + 1, "holding the row opens a default question")
    local dialog = stack[#stack]
    assert(getmetatable(dialog).__index == MultiConfirmBox, "the stock default question is shown")
    return dialog
end
setFlags(G_reader_settings, true, false)
local dialog = holdChoice("Algorithmic hyphenation")
H.eq(dialog.choice2_text_func(), "Enable")
dialog.choice2_callback()
k.ui.manager:close(dialog)
H.eq(G_reader_settings:isTrue("hyph_force_algorithmic"), true, "Enable saves Algorithmic hyphenation")
H.eq(G_reader_settings:isTrue("hyph_soft_hyphens_only"), false, "Enable clears the competing mode")
reopen({})
expect(false, true, "a new book uses the Algorithmic hyphenation default")
dialog = holdChoice("Soft hyphens only")
H.eq(dialog.choice2_text_func(), "Enable")
dialog.cancel_callback()
k.ui.manager:close(dialog)
H.eq(G_reader_settings:isTrue("hyph_force_algorithmic"), true, "Cancel preserves the existing default")
dialog = holdChoice("Soft hyphens only")
dialog.choice2_callback()
k.ui.manager:close(dialog)
H.eq(G_reader_settings:isTrue("hyph_soft_hyphens_only"), true, "Enable saves Soft hyphens only")
H.eq(G_reader_settings:isTrue("hyph_force_algorithmic"), false, "Enable clears the competing mode")
reopen({})
expect(true, false, "a new book uses the Soft hyphens only default")
setFlags(G_reader_settings, true, true)
dialog = holdChoice("Soft hyphens only")
dialog.choice1_callback()
k.ui.manager:close(dialog)
H.eq(G_reader_settings:isTrue("hyph_soft_hyphens_only"), false, "Disable clears the selected mode")
H.eq(G_reader_settings:isTrue("hyph_force_algorithmic"), true, "Disable preserves the other default")
H.finish()
