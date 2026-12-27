-- Developer tools keep their own providers. Constructing a row, reading help
-- and dismissing a window must never run a command or change a setting.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local ok, W = pcall(function() return package.loaded.fern_window or dofile(dir .. "FernWindow.lua") end)
if not ok or not W or not W.frame then return end
local _ = require("gettext")
local UI = require("ui/uimanager")
local M = {}

local function trim(value)
    return tostring(value):match("^%s*(.-)%s*$")
end

-- Both plugins send their live rows to KeyValuePage. Aliases also closes
-- its page directly before Execute and replaces it after editing a command.
function M.page(o)
    local nav = package.loaded.fern_navigation
    if not nav or not nav.View or type(o.kv_pairs) ~= "table" then return end
    local aliases = o.title == "Aliases (Shortcuts)"
    if not aliases and o.title ~= _("System statistics") then return end
    if aliases and (o.kv_pairs[2] ~= "---" or type(o.close_callback) ~= "function") then return end
    local function list(v, x, w)
        local rows = {}
        if not aliases and #o.kv_pairs > 0 then rows[1] = v:section("Fern", x, w) end
        for i, pair in ipairs(o.kv_pairs) do
            if pair ~= "---" then
                local name, value = trim(pair[1]), tostring(pair[2])
                if not aliases and value == "" then
                    rows[#rows+1] = v:section(name, x, w)
                else
                    if not aliases and name == _("KOReader started at") then name = _("Fern started at") end
                    local below = aliases or #value > 24
                    local detail
                    if below and (v:lines(value, 31, w-16, 4) > 3 or v:lines(name, 38, w-16, 3) > 2) then
                        detail = function()
                            UI:show(require("ui/widget/textviewer"):new{ title = name, text = value })
                        end
                    end
                    local row = { id = "entry"..i, text = name, rule = not pair.separator,
                        run = pair.callback or detail, hold = pair.hold_callback or detail }
                    if below then row.sub = value ~= "" and value or nil else row.value = value end
                    rows[#rows+1] = v:row(row, x, w)
                end
            end
        end
        return rows, { "list", _("No statistics available") }
    end
    local view = nav.View:new{ full = true, spec = { title = aliases and _("Aliases") or o.title,
        list = list, cancel = o.close_callback } }
    function view:onClose() return self:dismiss() end
    return view
end

-- Report a bug has a single optional action. Keep its actual direction
-- and the restart question in the original callback.
function M.confirm(o)
    local other = o.other_buttons
    if o.no_ok_button and o.other_buttons_first and other and #other == 1 and #other[1] == 1 then
        local b = other[1][1]
        if (b.text == _("Enable verbose logging") or b.text == _("Disable verbose logging"))
                and type(b.callback) == "function" and not o.keep_dialog_open then
            return W.frame{ title = _("Report a bug"), body = table.concat({
                b.text == _("Disable verbose logging") and _("1. Verbose logging is on.")
                    or _("1. Turn on verbose logging and restart Fern."),
                _("2. Repeat what failed."),
                _("3. Connect USB and send the file crash.log."),
            }, "\n"), actions = {
                { label = _("Close"), id = "cancel", cancel = true, run = o.cancel_callback },
                W.primary(b.text, b.callback),
            } }
        end
    end
    -- Match only the warning, leaving the parser output and file path intact.
    if o.ok_text == _("Save anyway") and o.cancel_text == _("Do not save") then
        local start, last = o.text:find(_("\n\nKOReader may crash if this is saved.\n"), 1, true)
        if start then
            o.text = o.text:sub(1, start-1) .. "\n\n" .. _("Fern may crash if this is saved.") .. "\n" .. o.text:sub(last+1)
        end
        return
    end
    -- Preserve the non-dismissable save/discard question and its callbacks.
    if o.text == _("KOReader needs to be restarted to apply the new default settings.") then
        o.text = _("Restart Fern to apply the new default settings.")
    elseif o.text == _("Some changes will not work until the next restart. Be careful; the wrong settings might crash KOReader!\nAre you sure you want to continue?") then
        o.text = _("Continue to Advanced settings?\n\nSome changes take effect after a restart. Incorrect settings can crash Fern.")
    elseif o.text == _("Caches cleared. Please restart KOReader.") then
        o.text = _("Caches cleared. Please restart Fern.")
    end
end

-- The shared timed notice omits its title. Keep the reason visible with
-- the instruction, and keep the status timeout and tap dismissal.
function M.notice(o)
    if o.text == _("Couldn’t start local SSH.") and o.fern_close then
        o.fern_title, o.text = _("Couldn’t start local SSH"), _("Restart Fern and try again.")
    elseif o.text == _("No Wi-Fi address. Stop SSH, then start it.") and o.timeout == 4 then
        return W.frame{ title = _("No Wi-Fi address"), body = _("Stop SSH, then start it."),
            timeout = o.timeout, tap_close = true, onClose = o.dismiss_callback }
    elseif o.text == _("Shell is not executable") then
        o.fern_title = _("Terminal emulator")
    end
end

-- Identify the three full-screen editors before stock builds their keys.
-- Keep the terminal's InputText, special keys and Close/Quit
-- question, and the editor's readonly state, navigation and save handling.
function M.header(bar)
    local form, fields = bar.show_parent, package.loaded.fern_fields
    if not fields or not fields.title or type(form) ~= "table" or not form.fullscreen
            or not bar.with_bottom_line or bar.title ~= form.title then return end
    if form.title == _("Terminal emulator") and form.inputtext_class and form.strike_callback then
        local keys = form.buttons and form.buttons[1]
        if not form._fern_terminal_close then
            local close = keys and keys[#keys]
            if not close or close.text ~= "✕" or type(close.callback) ~= "function" then return end
            -- Before InputDialog backs up its buttons, move × to the header.
            -- Rebuilding the keyboard must put the same command there again.
            form._fern_terminal_close = table.remove(keys).callback
        end
        bar.close_callback = form._fern_terminal_close
        bar.title_multilines, bar.title_shrink_font_to_fit = false, true
    else
        -- News downloader has Reset and Save but no file menu. Book style
        -- tweak and Folder defaults build their own bars.
        local file = form.view_pos_callback and form.title_bar_left_icon == "appbar.menu"
        local config = form.condensed and form.allow_newline and form.reset_callback and form.save_callback
        if not form.add_nav_bar or form._fern_style or not (file or config) then return end
    end
    form._fern_editor = true
    fields.title(bar, false)
    if form.add_nav_bar then
        -- A filename gets one line even above the landscape keyboard.
        -- Keep the full string on the bar for a hold and for later redraws.
        bar.title_multilines, bar.title_shrink_font_to_fit = false, false
        bar.title_top_padding, bar.bottom_v_padding = 8, 8
        if fields.face then bar.title_face = fields.face(40, "NotoSerif-Bold.ttf") end
        function bar:onGesture(ev)
            if ev.ges == "hold" and self.dimen and ev.pos:intersectWith(self.dimen) then
                W.notice{ text = self.title }
                return true
            end
        end
    end
end

-- The aliases plugin closes the form and sends commands before opening
-- its output file. Commit the same file first, then let the original action
-- update the session and list. Execute is a separate button.
function M.alias(o)
    if o.title ~= _("Edit alias") or not o.fields or #o.fields ~= 2 then return end
    local keys = o.buttons and o.buttons[1]
    if not keys or #keys ~= 4 or keys[1].text ~= _("Cancel") or keys[2].text ~= _("Delete")
            or keys[3].text ~= _("Save") or keys[4].text ~= _("Execute") then return end
    keys[1].id = "close"
    local a = package.loaded.aliases
    if not a or not a.save or not a.kv_pairs or not a.filename then return end
    local path, old, entries = a.filename, o.fields[1].text, a.kv_pairs
    local function persist(remove)
        local lines = {}
        for i = 3, #entries do
            if entries[i][1] ~= old then lines[#lines+1] = entries[i] end
        end
        if not remove then
            local fields, trimText = o:getFields(), require("util").trim
            local name, value = trimText(fields[1]), trimText(fields[2])
            if name == "" or value == "" then return end
            lines[#lines+1] = { name, value }
            table.sort(lines, function(l, r) return l[1] < r[1] end)
        end
        for i, pair in ipairs(lines) do lines[i] = 'alias '..pair[1]..'="'..pair[2]..'"\n' end
        local file = io.open(path..".new", "w")
        if not file then return false end
        local wrote = file:write("# Aliases generated by terminal emulator\n\n", table.concat(lines))
        local closed = file:close()
        if wrote and closed and os.rename(path..".new", path) then return true end
        os.remove(path..".new")
        return false
    end
    for i = 2, 3 do
        local native = keys[i].callback
        keys[i].callback = function()
            if not UI:isWidgetShown(o) or a.filename ~= path or a.kv_pairs ~= entries then return end
            local saved = persist(i == 2)
            if saved == false then
                W.notice{ text = require("ffi/util").template(_("Terminal emulator: error saving: %1"), path) }
            elseif saved then
                -- Stock removes entries while iterating forward and can skip
                -- adjacent duplicates. Leave it exactly one old name to remove.
                for j = #entries, 4, -1 do
                    if entries[j][1] == old and entries[j-1][1] == old then table.remove(entries, j) end
                end
                local write = a.save
                a.save = function() end
                local ran, err = pcall(native)
                a.save = write
                if not ran then error(err, 0) end
            end
        end
    end
end

local function adapt(name, build)
    local loaded, class = pcall(require, "ui/widget/"..name)
    if not loaded or not class.new or rawget(class, "_fern_maintenance") then return end
    local native = class.new
    class._fern_maintenance = true
    function class:new(o, ...)
        if self == class and type(o) == "table" and not o._plugin_chrome then
            local made, result = pcall(build, o)
            if made and result then return result end
            if not made then require("logger").warn("Fern maintenance:", name, result) end
        end
        return native(self, o, ...)
    end
end
adapt("keyvaluepage", M.page)
adapt("confirmbox", M.confirm)
adapt("infomessage", M.notice)
adapt("titlebar", M.header)
adapt("multiinputdialog", M.alias)
adapt("menu", function(o)
    if o.title == _("Defaults") and o.show_parent and o.show_parent.menu_entries == o.item_table then
        o.title = _("Advanced settings")
        o.fern_list = { page = true }
    end
end)
return M
