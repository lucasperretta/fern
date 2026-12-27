-- USB and battery feedback use the same status bar as the other system events.
local Device = require("device")
if not Device:isKobo() then return end

local UIManager = require("ui/uimanager")
local _ = require("gettext")

-- Set the fresh-install sleep screen before stock's Sleep screen loads and saves its own.
-- 2-clean-library-grid.lua loads that first, so it does the same; this is for when it is deleted.
-- Previously configured sleep screens and explicit message choices survive.
if G_reader_settings:hasNot("screensaver_type") then
    G_reader_settings:saveSetting("screensaver_type", "cover")
    if G_reader_settings:hasNot("screensaver_show_message") then
        G_reader_settings:makeFalse("screensaver_show_message")
    end
end

if Device:canToggleMassStorage() then
    local MassStorage = require("ui/elements/mass_storage")
    local start, dismiss = MassStorage.start, MassStorage.dismiss

    function MassStorage:start(with_confirmation)
        local sign = package.loaded.kobo_status_sign
        if with_confirmation == nil and self:isEnabled() and self:requireConfirmation()
                and sign and sign.canShow and sign.canShow() then
            sign.show{
                kind = "usb", glyph = "usb-data", text = _("USB sharing ready"), persistent = true,
                on_tap = function()
                    start(self, true)
                    if self.usbms_widget then
                        -- Cancel the native prompt while keeping USB reachable until unplugged.
                        self.usbms_widget.cancel_callback = function() dismiss(self) end
                    end
                end,
            }
            return
        end
        -- Respect explicit starts and the reader's automatic-sharing setting.
        return start(self, with_confirmation)
    end

    function MassStorage:dismiss()
        local sign = package.loaded.kobo_status_sign
        if sign then sign.clear("usb") end
        return dismiss(self)
    end
end

if Device:hasBattery() then
    -- The native toggle removes the alarm key when the user turns it off.
    -- On an existing profile, an absent key may be a previous opt-out.
    if G_reader_settings:hasNot("fern_battery_alarm_initialized") then
        local lfs = require("libs/libkoreader-lfs")
        local file = G_reader_settings.file
        if file and G_reader_settings:hasNot("device_status_battery_alarm")
                and not lfs.attributes(file, "mode") and not lfs.attributes(file .. ".old", "mode") then
            G_reader_settings:saveSetting("device_status_battery_alarm", true)
        end
        G_reader_settings:saveSetting("fern_battery_alarm_initialized", true)
    end
    local Status = require("apps/reader/modules/readerdevicestatus")
    local InfoMessage = require("ui/widget/infomessage")
    local T = require("ffi/util").template
    local power = Device:getPowerDevice()
    local start = Status.startBatteryChecker
    local low_shown = false

    function Status:startBatteryChecker(sync)
        if self.checkLowBatteryLevel and not self._fern_battery_checker then
            self._fern_battery_checker = true
            local check_stock = self.checkLowBatteryLevel
            self.checkLowBatteryLevel = function(aligned)
                if power:isCharging() then
                    low_shown = false
                    return check_stock(aligned)
                end
                local capacity = power:getCapacity()
                local near_empty = capacity <= math.min(self.battery_threshold, 5)
                if near_empty and not low_shown then
                    low_shown = true
                    UIManager:show(InfoMessage:new{ text = T(_("Battery %1 %."), capacity) })
                elseif not near_empty then
                    low_shown = false
                    power:setDismissBatteryStatus(false)
                end
                local offset = aligned and (os.date("%S") - 1) or 0
                UIManager:scheduleIn(self.battery_interval_m * 60 - offset, self.checkLowBatteryLevel)
            end
        end
        return start(self, sync)
    end
end

-- Stock owns USB storage, power, alarm
-- thresholds, restart, and the startup retry loop. Keep its callbacks and
-- the same widget identity for unplug and repeated alarm dismissal.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local loaded, W = pcall(function() return package.loaded.fern_window or dofile(dir .. "FernWindow.lua") end)
if not loaded then return end
local T = require("ffi/util").template
local power = Device:getPowerDevice()
local has_hook, hooks = pcall(require, "userpatch")
if has_hook and hooks.registerPatchPluginFunc and power.batt_capacity_file and power.is_charging_file then
    hooks.registerPatchPluginFunc("batterystat", function(plugin)
        if type(plugin.stat) ~= "function" then return end
        local stat = plugin:stat()
        if not stat or type(stat.showStatistics) ~= "function" or type(stat.resetAll) ~= "function"
                or stat.fern_statistics then return end
        local loaded, battery = pcall(function()
            return package.loaded.fern_battery_window or dofile(dir .. "FernBatteryWindow.lua")
        end)
        if not loaded or type(battery) ~= "table" or type(battery.open) ~= "function" then return end
        local original = stat.showStatistics
        stat.fern_statistics = true
        -- Observe the native endpoints even with the window closed.
        -- Never correct the plugin's unsigned totals or take a new sample.
        local accumulate = stat.accumulate
        if type(accumulate) == "function" and type(battery.recordCharge) == "function" then
            function stat:accumulate()
                local first = self.was_charging and self.charging_state
                accumulate(self)
                if first then battery.recordCharge(self, first) end
            end
        end

        function stat:showStatistics()
            local ok, window = pcall(function()
                local instance = require("pluginloader"):getPluginInstance("batterystat")
                if not instance or instance:stat() ~= self or instance.ui.batterystat ~= instance then return end
                return battery.open(instance.ui, power, true)
            end)
            if not ok or not window then return original(self) end
        end
    end)
end

local function question(o, title, body, cancel, primary, icon)
    local window
    window = W.frame{ title = title, body = body, icon = icon, actions = {
        { label = cancel or _("Cancel"), id = "cancel", cancel = true, run = function()
            -- A USB sign replaces this callback after start() returns.
            if window.cancel_callback then window.cancel_callback() end
        end },
        W.primary(primary or o.ok_text, o.ok_callback),
    } }
    window.cancel_callback = o.cancel_callback
    return window
end

-- Alarm choices must be explicit. The shared Cancel action normally
-- takes the same route as Back, so keep that route for its button alone.
local function alarm(...)
    local window = question(...)
    local dismiss, activate = window.onBack, window.activate
    function window:onBack() return true end
    function window:activate(id, held)
        if id == "cancel" and not held then return dismiss(self) end
        return activate(self, id, held)
    end
    return window
end

local function amount(text, template)
    local number = text:match("%d+")
    if number and text == T(template, number) then return number end
end

local function confirm(o)
    if type(o.ok_callback) ~= "function" or o.extra_buttons or o.other_buttons then return end
    local text = o.text
    if text == _("Share storage via USB?") and o.ok_text == _("Share") then
        return question(o, text, _("Fern closes and starts again when you finish."))
    elseif text == _("Are you sure you want to power off the device?") and o.ok_text == _("Power off") then
        return question(o, _("Power off the Kobo?"))
    elseif text == _("Are you sure you want to reboot the device?") and o.ok_text == _("Reboot") then
        return question(o, _("Reboot the Kobo?"))
    elseif o.ok_text == _("Dismiss") and o.dismissable == false then
        local n = amount(text, _("High battery level: %1 %\n\nDismiss battery level alert?"))
        if n then
            return alarm(o, T(_("High battery level: %1 %"), n),
                _("Unplug the charger to protect the battery."), _("Remind me later"))
        end
    elseif o.ok_text == _("Restart") and o.dismissable == false then
        local n = amount(text, _("High memory usage: %1 MB\n\nRestart KOReader?"))
        if n then return alarm(o, T(_("High memory usage: %1 MB"), n),
            _("Restarting Fern frees it."), _("Not now"), _("Restart Fern")) end
    elseif o.ok_text == _("Exit") and o.dismissable == false then
        local n = amount(text, _("High memory usage: %1 MB\n\nExit KOReader?"))
        if n then return alarm(o, T(_("High memory usage: %1 MB"), n), _("Exit Fern?"), _("Not now")) end
    elseif o.ok_text == _("Quit") and o.cancel_text == _("Ignore")
            and text == _("KOReader's startup script has been updated. You'll need to completely exit KOReader to finalize the update.") then
        return question(o, _("Fern was updated"), _("Exit and open it again to finish."), o.cancel_text, _("Exit"))
    elseif text == _("Cannot open last file.\nThis could be because it was deleted or because external storage is still being mounted.\nDo you want to retry?") then
        local file = G_reader_settings:readSetting("lastfile") or ""
        return question(o, _("Cannot open last file"), file:match("[^/]+$"), _("Close"), _("Retry"), "book-action-warning")
    end
end

local function notice(o)
    if o.timeout or o.dismiss_callback or o.show_delay then return end
    local text = o.text
    if text == _("High memory usage!\n\nKOReader is restarting…") then
        return W.frame{ title = _("High memory usage!"), body = _("Fern is restarting…") }
    elseif text:sub(1,22) == "Error applying patch:\n" then
        return W.frame{ title = _("A customization did not load"), icon = "book-action-warning",
            body = _("The rest of Fern works.").."\n"..(text:match("[^/]+$") or text),
            actions = {{label = _("Close"), cancel = true}} }
    end
    local n = amount(text, _("Battery %1 %."))
    if n then return W.frame{ title = T(_("Battery %1 %"), n), body = _("Charge the Kobo soon.") } end
end

local function past(o)
    if o.title ~= _("Past notifications") or o.justified ~= false or o.buttons_table then return end
    local entries = require("ui/widget/notification"):getPastMessages()
    if not entries or #entries == 0 then
        if o.text == _("No notifications available.") then
            return W.frame{ title = _("No notifications available"), body = _("Notices of this session appear here.") }
        end
        return
    end
    if table.concat(entries, "\n") ~= o.text then return end
    local rows, lines = {}, {}
    for i, entry in ipairs(entries) do
        local hour, minute, text = entry:match("^(%d%d?):(%d%d):%d%d: (.*)$")
        local stamp = ""
        if hour then
            stamp = require("datetime").secondsToHour(os.time{ year=2000, month=1, day=1,
                hour=tonumber(hour), min=tonumber(minute) }, G_reader_settings:isTrue("twelve_hour_clock"))
        end
        local brand = package.loaded.fern_brand_text
        text = brand and brand.text(text or entry) or (text or entry):gsub(_("KOReader"), "Fern")
        rows[i] = {text, stamp}
        lines[i] = text.."  "..stamp
    end
    -- Keep a full, paged transcript when a long message cannot fit in a row.
    local win = W.frame{ title = o.title, buildBody = function(w, x, y, width, m)
        local top = y
        for i, row in ipairs(rows) do
            local label = w:box(row[1], m.text, width-250)
            local clock = w:box(row[2], m.text, 230, {align="right",fg="muted"})
            local h = math.max(109, label:getSize().h+32, clock:getSize().h+32)
            if i > 1 then w:rect(x, y, width, m.line, "rule") end
            w:place(label, x, y+(h-label:getSize().h)/2)
            w:place(clock, x+width-230, y+(h-clock:getSize().h)/2)
            y = y+h
        end
        return y-top
    end }
    if win.dimen.h <= math.min(Device.screen:getHeight(), Device.screen:getWidth())-40 then return win end
    win:free()
    return W.frame{ title = o.title, body = table.concat(lines, "\n") }
end

-- Match only the pinned native forms. Unknown callers and changed forms
-- retain their original widgets, including custom power questions.
local function adapt(module, make)
    local ok, class = pcall(require, module)
    if not ok or not class.new or class.fern_notices then return end
    local new = class.new
    class.fern_notices = true
    function class:new(o, ...)
        if self == class and o and type(o.text) == "string" then
            local made, window = pcall(make, o)
            if made and window then return window end
        end
        return new(self, o, ...)
    end
end
adapt("ui/widget/confirmbox", confirm)
adapt("ui/widget/infomessage", notice)
adapt("ui/widget/textviewer", past)
