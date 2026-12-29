-- The Wi-Fi popup is a view of the current request. Closing the view
-- leaves an ordinary search running. Off and Cancel still stop the worker.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir .. "FernWindow.lua")
local Actions = dofile(dir .. "FernConnectionActions.lua")
local UI = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local Network = require("ui/network/manager")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template
local M = {}
M.__index = M
local function name(ssid) return util.fixUtf8(ssid, "�") end
local function protected(item) return (item.flags or ""):find("WPA", 1, true) or (item.flags or ""):find("RSN", 1, true) end
local function unit(n) return math.floor(n * math.min(Screen:getWidth(), Screen:getHeight()) / 420 + 0.5) end
local function landscape() return Screen:getWidth() > Screen:getHeight() end
local function saved(ssid) return Network:getAllSavedNetworks():readSetting(ssid) end

-- Native saveNetwork and deleteNetwork both discard the flush result.
-- Observe that one call only. Older writers return just the settings
-- object, so check their serialized bytes without executing the file.
local function writeRecord(item, remove)
    local store = Network:getAllSavedNetworks()
    local old = store:readSetting(item.ssid)
    if old ~= item.record then return false end
    local flush, own, written = store.flush, rawget(store, "flush"), nil
    if flush then
        function store:flush(...)
            local value, success = flush(self, ...)
            written = success
            if success == nil and self.file then
                local file = io.open(self.file, "rb")
                local bytes = file and file:read("*a")
                if file then file:close() end
                written = bytes == "-- " .. self.file .. "\nreturn " .. require("dump")(self.data,nil,true) .. "\n"
            end
            return value, success
        end
    end
    local ok, result = pcall(remove and Network.deleteNetwork or Network.saveNetwork, Network, item)
    store.flush = own
    local actual = store:readSetting(item.ssid)
    if ok and result ~= false and written ~= false and (remove and not actual
            or not remove and actual and actual.password == item.password) then return true end
    -- Do not flush again on failure. The old record still owns the key.
    if old then store:saveSetting(item.ssid, old) else store:delSetting(item.ssid) end
    return false
end

function M.new(api)
    return setmetatable({ api = api, quiet = Network.quietWifi }, M)
end

function M:known()
    local list = {}
    for key, record in pairs(Network:getAllSavedNetworks().data or {}) do
        if type(key) == "string" and type(record) == "table" and record.ssid == key then
            list[#list+1] = { id = key, ssid = key, name = name(key), record = record, flags = record.flags }
        end
    end
    table.sort(list, function(a,b) return a.id < b.id end)
    return list
end

-- During an offline search the worker owns both success and failure
-- callbacks. Between its result and the reader's selection the list owns
-- them, even if it has to be reopened first.
function M:takeWaiting(abandon)
    local job = self.waiting
    if not job then return end
    self.waiting = nil
    if self.unpark then self.unpark(); self.unpark = nil end
    if not abandon then return job end
    for _, fail in ipairs(job.failures or {}) do pcall(fail) end
end

function M:park(job)
    if #job.callbacks == 0 and #job.failures == 0 then return end
    self.waiting = job
    local q = self.quiet
    local cancel, own = q.cancel, rawget(q, "cancel")
    local function abandon()
        if self.waiting == job then self:takeWaiting(true) end
    end
    local function stop(...)
        abandon()
        return cancel(...)
    end
    q.cancel = stop
    self.unpark = function()
        UI:unschedule(abandon)
        if q.cancel == stop then q.cancel = own end
    end
    UI:scheduleIn(45, abandon)
end

-- Start SSH can arrive after the first tap has already opened the list.
-- A second scan would treat borrowed power as the reader's and leave Wi-Fi
-- draining the battery if the list closed before that scan was canceled.
function M:waitForChoice(callback, cancel)
    if not callback or not self.borrowed or not self:current() or Network:isConnected() then return false end
    local job = self.waiting or { callbacks = {}, failures = {} }
    job.seen = job.seen or {}
    if job.seen[callback] then return true end
    job.seen[callback] = true
    table.insert(job.callbacks, callback)
    if cancel then table.insert(job.failures, cancel) end
    if not self.waiting then self:park(job) end
    return true
end

function M:reset()
    self:takeWaiting(true)
    self.generation, self.addressDismissed = self.quiet.generation, nil
    self.request, self.problem, self.nearby, self.page, self.waiting = nil, nil, nil, nil, nil
    self.borrowed, self.ready, self.onDisconnect, self.selection = nil, nil, nil, nil
    if self.child then self.child:close(); self.child = nil end
end

function M:changed()
    self.api.update()
end

function M:current()
    return self.generation == self.quiet.generation and not self.quiet.suspended and not Device.screen_saver_mode
end

function M:fail(code, text, retry)
    self.problem = { code = code, text = text, retry = retry }
    self:changed()
end

function M:receive(list, ready, borrowed, disconnect)
    self:reset()
    self.nearby, self.ready, self.borrowed, self.onDisconnect = list, ready, borrowed, disconnect
    if not Network.pending_connectivity_check and not self.quiet.connection then
        local job = self.quiet.manual_callbacks
        self.quiet.manual_callbacks = nil
        if job and job.failures then self:park(job) else self.waiting = job end
        Network.pending_connection = false
    end
    self:changed()
end

function M:closed()
    local was_open = self.window
    self.window, self.page, self.selection, self.child = nil, nil, nil, nil
    if self.request then return end
    if was_open then self.nearby, self.problem, self.addressDismissed = nil, nil, nil end
    if self.problem and self.problem.draft then
        -- Keep the failure visible on reopen, without retaining a draft
        -- through the retry closure after its editor was dismissed.
        self.problem.retry = nil
    end
    if was_open or self.borrowed then self:takeWaiting(true) end
    local borrowed = self.borrowed
    self.borrowed, self.ready, self.onDisconnect = nil, nil, nil
    if borrowed then
        self.nearby = nil
        local generation = self.generation
        UI:nextTick(function()
            if generation ~= self.quiet.generation or self.quiet.suspended or self.request or
                self.quiet.connection or Network.pending_connection or Network.pending_connectivity_check
                or Network:isConnected() then return end
            borrowed()
        end)
    end
end

function M:cancel()
    local notice = self.quiet.fern_scan
    if self.request and self.request.began_off and Network.pending_connection then
        self.api.cancel()
    elseif notice then notice.fern_cancel()
    elseif Network.pending_connection then self.api.cancel() end
end

function M:power()
    if Network:isWifiOn() or Network.pending_connection or self.request then
        self:reset()
        self.api.off()
    elseif self:current() then
        -- The switch saves On even when no saved network joins.
        Network:setWifiTurnedOffByUser(false)
        self:start(false)
    end
end

-- A request owns the result, including a draft, until completion. A new
-- popup may observe it, but an old completion cannot own a later attempt.
function M:start(browse, target, draft)
    local q = self.quiet
    if not self:current() or self.request or q.fern_scan or Network.pending_connection or q.disabling then return end
    if target and (q.connection or not Network:isWifiOn()) then
        if draft and self.window then self:password(target,draft,"failed")
        else self:fail("changed",name(target.ssid)) end
        return
    end
    if target and saved(target.ssid) ~= target.record then
        return self:fail("changed", name(target.ssid))
    end
    local prior
    local req = { began_off = not Network:isWifiOn(),
        label = target and name(target.ssid), status = target and (draft and _("Signing in…")
            or target.record and not target.open_namesake and _("Reconnecting…") or _("Connecting…"))
            or not Network:isWifiOn() and _("Turning on Wi-Fi…")
            or browse and _("Searching for networks…") or _("Connecting…") }
    self.request, self.problem, self.page, self.selection = req, nil, nil, nil
    local generation = self.generation
    local function active() return self:current() and self.request == req and self.generation == generation end
    local function retry()
        if draft then self:password(target, draft) else self:start(browse, target) end
    end
    local options = { silent = true, detached = true, report_empty = true, current = active,
        external = function() if self.request == req then self:reset() end end,
        reveal = function() if active() and not self.window then self.api.open() end end }
    options.waiting = self:takeWaiting(false)
    options.park = function(job) self:park(job) end
    if target then
        options.prepare = function(powered)
            if not active() or not powered or saved(target.ssid) ~= target.record then return false end
            prior = Network:getCurrentNetwork(true)
            options.switching = prior ~= nil
            return not prior or prior.id ~= nil
        end
        options.work = function(progress) return Actions.join(Network, target, prior, progress) end
        options.address = function()
            if active() then req.status = _("Getting an address…"); self:changed() end
        end
        options.accept = function(result)
            local actual = Network:getCurrentNetwork(true)
            return actual and actual.ssid == target.ssid and actual.id == result.id and Network:isConnected()
                and saved(target.ssid) == target.record
        end
        options.restore = function(id) return Actions.restore(Network, prior, id) end
        options.restored = function(ok)
            if self.generation ~= generation or not (self.quiet.exiting or self:current()) then return end
            Network.lease_ssid = ok and prior and prior.ssid or nil
            Network:queryNetworkState()
            if not self.quiet.exiting then self:changed() end
        end
    end
    local ready = self.ready
    local function done(reason, result)
        if reason == "connected" then
            if self:current() and self.generation == generation and req.joined and ready then
                req.joined = false
                ready()
            end
            self:changed()
            return
        end
        if not active() then return end
        self.request = nil
        if result and result.joined then
            req.joined = true
            if target then
                self.open_link = target.open_namesake and { ssid = result.joined, id = result.id, bssid = target.bssid }
            end
            self.borrowed, self.nearby, self.ready = nil, result.list, nil
            if target and prior then Network:disconnectNetwork{ wpa_supplicant_id = prior.id, ssid = prior.ssid } end
            if target and (draft or not target.record) then
                if not writeRecord(target, false) then
                    self:fail("save", req.label, retry)
                end
            end
        elseif result and result.list then
            self.nearby = result.list
        elseif reason ~= "cancelled" then
            if self.window and target and reason == "password" then
                self:password(target, draft, reason)
            else
                self:fail(reason == "failed" and (browse and "scan" or not target and "power" or "failed") or reason,
                    req.label, retry)
            end
        end
        if self.problem and draft then self.problem.draft = true end
        if not self.window then self:closed() end
        self:changed()
    end
    self.api.scan(browse, true, done, options)
    self:changed()
end

function M:join(item, draft)
    local record = saved(item.ssid)
    if item.record ~= record then return self:fail("changed", name(item.ssid)) end
    if (item.flags or ""):find("WEP", 1, true) then
        return self:fail("wep", name(item.ssid), function() self:start(true) end)
    end
    -- Nearby rows identify the access point. A saved namesake still owns
    -- its record, but neither its password nor its key belongs on an open link.
    local open = (item.bssid or item.nearby) and not protected(item)
    local password = open and "" or draft or record and record.password
    if protected(item) and (not password or password == "") then return self:password(item, draft) end
    self:start(false, { ssid = item.ssid, bssid = item.bssid, flags = item.flags, record = record,
        open_namesake = open and record and (protected(record) or record.psk ~= nil or (record.password or "") ~= ""),
        password = password or "", psk = not open and not draft and record and record.psk or nil }, draft)
end

function M:forget(item, cancel)
    local owner = self.window
    local function confirm()
        if not self:current() or owner.closed then return end
        self.child = nil
        local function retry() self:forget(item) end
        if item.record and writeRecord(item, true) then
            self.selection, self.page, self.problem = nil, nil, nil
            return self:changed()
        end
        self:fail("forget", name(item.ssid), retry)
    end
    self.child = Actions.forget(W, owner, name(item.ssid), confirm, cancel)
end

function M:more(id)
    Actions.resolve(function() return self:known() end, id, function(_, select)
        self.page, self.select = "which", select
        self:changed()
    end, function(item)
        self.page, self.selection = "more", item
        self:changed()
    end, function() self:fail("changed", name(id or "")) end)
end

-- Return the active network first. Saved records are keyed by raw SSID.
-- Nearby rows retain their own access point even with identical names.
function M:view()
    if self.generation ~= self.quiet.generation then self:reset() end
    local q = self.quiet
    local powered = Network:isWifiOn()
    local v = { powered = powered, rows = {}, page = self.page }
    if q:radioFault() then v.problem, v.page = {code="fault"}, nil; return v end
    if self.request then v.wait, v.page = self.request, nil; return v end
    if (Network.pending_connection and not self.nearby) or q.fern_scan then
        v.page = nil
        v.wait = { status = powered and _("Connecting…") or _("Turning on Wi-Fi…") }
        return v
    end
    v.problem = self.problem or self.api.failure()
    if not powered or v.problem and not v.problem.keep then v.page = nil; return v end
    local active = self.api.network(self.window)
    local ssid = active and active.ssid
    -- A confirmed open connection can share its name with a saved
    -- protected network. Only the live profile owns Connected.
    local open = self.open_link
    if open and not (active and active.pending) and (open.ssid ~= ssid or open.id ~= active.id or
            open.bssid and open.bssid ~= "any" and open.bssid ~= active.bssid) then
        self.open_link = nil
    end
    local saved_ssid = not self.open_link and ssid
    if not ssid or Network:isConnected() then
        self.addressDismissed = nil
    elseif not self.nearby and not self.page and not v.problem and self.addressDismissed ~= ssid then
        v.problem = { code="address", text=name(ssid), retry=function() self:start(false) end,
            dismiss=function() self.addressDismissed = ssid end }
        return v
    end
    if self.page == "more" then
        v.item, v.active = self.selection, saved_ssid == self.selection.ssid
    elseif self.page == "which" then
        v.rows = self:known()
    elseif self.nearby then
        v.nearby = true
        for i, item in ipairs(self.nearby) do
            local key = item.ssid
            if key and key ~= "" then
                local quality = item.signal_quality or 0
                local status = (item.flags or ""):find("WEP",1,true) and _("WEP") or protected(item) and _("Password") or _("Open")
                local signal = quality > 55 and _("Strong signal") or quality > 30 and _("Fair signal") or _("Weak signal")
                v.rows[#v.rows+1] = { id = i, nearby = true, ssid = key, name = name(key), flags = item.flags, bssid = item.bssid,
                    record = saved(key), detail = T(_("%1 · %2"), status, signal), active = item.connected and ssid == key }
            end
        end
    else
        if ssid then
            v.active = true
            local record = saved_ssid and saved(saved_ssid)
            v.rows[1] = { id = ssid, name = name(ssid), ssid = ssid, record = record, active = true,
                detail = Network:isConnected() and _("Connected") or _("No network address. Check the router.") }
        end
        for _, item in ipairs(self:known()) do if item.id ~= saved_ssid then v.rows[#v.rows+1] = item end end
    end
    return v
end

local function label(win, text, size, width, bold, fg, align)
    return win:box(text, unit(size), width, { bold = bold, fg = fg, align = align })
end
local function center(win, box, x, y, h)
    win:place(box, x, y+(h-box:getSize().h)/2)
end
local function drawSwitch(win, left, y, h, on)
    local top = y+(h-unit(25))/2
    win:rect(left+unit(4), top, unit(44), unit(25), on and "accent" or "muted",
        unit(12), not on and unit(2) or nil)
    win:rect(left+unit(on and 27 or 8), top+unit(4), unit(17), unit(17), on and "paper" or "muted", unit(8))
end
local function header(win, x, y, w, title, power, toggle)
    local land = win.field and landscape()
    local box = label(win, title, land and 16 or 18, w-unit(power ~= nil and 150 or 87), true)
    local h = math.max(unit(land and 42 or 55), box:getSize().h+unit(8))
    win:icon("wifi", unit(23), x, y+(h-unit(23))/2, "accent")
    center(win, box, x+unit(33), y, h)
    local right = x+w-unit(44)
    win:icon("x", unit(18), right+unit(13), y+(h-unit(18))/2, "ink")
    win:target("close", right, y, unit(44), h, function() win:onBack() end)
    if power ~= nil then
        local left = right-unit(63)
        drawSwitch(win,left,y,h,power)
        win:target("power", left, y+(h-unit(44))/2, unit(53), unit(44), toggle)
    end
    win:rect(x, y+h-unit(1), w, unit(1), "rule")
    return h
end

local function message(win, x, y, w, title, detail)
    local top = y
    y = y+unit(11)
    if title then
        local text = label(win, title, 17, w, true)
        win:place(text, x, y)
        y = y+text:getSize().h+unit(5)
    end
    if detail then
        local text = label(win, detail, 15, w)
        win:place(text, x, y)
        y = y+text:getSize().h
    end
    return y-top+unit(11)
end

local function link(win, id, text, icon, x, y, w, run, right)
    local pad = icon and unit(26) or 0
    -- A text box paints its entire background. Reserve the icon outside
    -- that box even when a short label is aligned to the right.
    local start, width = x, w-pad
    if icon and right then
        local face = require("ui/font"):getFace("tfont", math.floor(unit(14)*100/Screen:scaleBySize(100)+0.5))
        local measure = require("ui/widget/textwidget"):new{ text=text, face=face }
        width = math.min(width,measure:getSize().w+unit(2))
        measure:free()
        start = x+w-pad-width
    end
    local box = label(win, text, 14, width, true, "accent", right and "right" or "left")
    local h = math.max(unit(win.field and landscape() and 44 or 51), box:getSize().h+unit(6))
    if icon then win:icon(icon, unit(18), start, y+(h-unit(18))/2, "accent") end
    center(win, box, start+pad, y, h)
    win:target(id, x, y, w, h, run)
    return h
end

function M:footer(win, v, x, y, w)
    if v.page then return 0 end
    local gap = unit(8)
    local left = math.floor(w*0.43)
    local first = not v.wait and (not v.problem or v.problem.keep)
    local h = 0
    win:rect(x, y, w, unit(1), "rule")
    if v.nearby then
        left = math.floor((w-gap)/2)
        h = link(win, "saved", _("Saved networks"), nil, x,y,left, function()
            self.nearby = nil
            win.first = 1
            self:changed()
        end)
        return math.max(h, link(win, "scan", _("Scan again"), nil, x+left+gap,y,w-left-gap,
            function() self:start(true) end, true))
    end
    if first then
        h = link(win, "scan", v.powered and _("Scan") or _("Choose network…"),
            v.powered and dir.."kobo-menu-icons/ink/refresh.svg" or nil, x,y,left, function() self:start(true) end)
    end
    local skip = first and left+gap or 0
    return math.max(h, link(win, "settings", _("Network settings"), "settings", x+skip,y,w-skip,
        function() self.api.settings(win) end, first))
end

local function row(win, item, x, y, w, limit, i, model, view)
    local dots = item.record and not view.nearby and not view.page
    local action = item.active and _("Disconnect") or view.nearby and _("Join")
    local dx = dots and unit(52) or 0
    local aw = action and math.min(unit(115), math.max(unit(44),win:textWidth(action,unit(14))+unit(8))) or 0
    local left = view.page and 0 or unit(29)
    local width = w-left-dx-(action and aw+unit(8) or 0)
    local title = label(win, item.name, item.active and 16 or 15, width, item.active, item.active and "accent" or "ink")
    local detail = item.detail and label(win, item.detail, 13, width, false, "muted")
    local act = action and label(win, action, 14, aw, true, "accent", "right")
    local th = title:getSize().h+(detail and detail:getSize().h or 0)
    local h = math.max(unit(57), math.max(th,act and act:getSize().h or 0)+unit(12))
    if h > limit then
        title:free()
        if detail then detail:free() end
        if act then act:free() end
        return
    end
    if i > 1 then win:rect(x,y,w,unit(1),"rule") end
    if not view.page then
        win:icon(item.active and "book-action-check" or "wifi", unit(21),x,y+(h-unit(21))/2,"accent")
    end
    win:place(title,x+left,y+(h-th)/2)
    if detail then win:place(detail,x+left,y+(h-th)/2+title:getSize().h) end
    local function select()
        if view.page then model.select(item.id)
        elseif item.active then
            if item.record then model:more(item.ssid) end
        else model:join(item) end
    end
    if not item.active or item.record then
        win:target("name"..i,x,y,w-dx-aw,h,select)
    end
    if act then
        local ax = x+w-dx-aw
        center(win,act,ax,y,h)
        win:target("action"..i,ax,y,aw,h,item.active and function() model:disconnect(item) end or select)
    end
    if dots then
        win:icon("book-action-more",unit(20),x+w-unit(32),y+(h-unit(20))/2,"ink")
        win:target("more"..i,x+w-unit(44),y,unit(44),h,function() model:more(item.ssid) end)
    end
    return h
end

function M:disconnect(item)
    local current = Network:getCurrentNetwork(true)
    if not current or current.ssid ~= item.ssid then return self:fail("changed", item.name) end
    self.api.clear()
    self.page, self.selection = nil, nil
    local request = { status = _("Disconnecting…"), label = item.name, disconnecting = true }
    self.request = request
    self:changed()
    UI:nextTick(function()
        if self.request ~= request or not self:current() then return end
        self.request = nil
        local actual = Network:getCurrentNetwork(true)
        if actual and actual.id == current.id and actual.ssid == current.ssid then
            self.api.disconnect()
            if self.onDisconnect and not Network:isConnected() then self.onDisconnect() end
        end
        self:changed()
    end)
end

local function advice(p)
    local messages = {
        failed = {p.text or _("Couldn’t connect to Wi-Fi."), _("Couldn’t connect. Check the signal and password.")},
        scan = {_("Couldn’t search."), _("Move closer to the router.")},
        empty = {_("No networks found"), _("Move closer to the router.")},
        fault = {_("Wi-Fi isn’t responding."), _("Restart the Kobo to fix it.")},
        power = {_("Couldn’t turn on Wi-Fi."), _("Check that the radio is available.")},
        address = {p.text, _("No network address. Check the router.")},
        wep = {p.text, _("WEP isn’t supported. Choose another network.")},
        forget = {p.text, _("Couldn’t forget it. Check that it is still saved.")},
        save = {p.text, _("Couldn’t save this network.")},
        changed = {p.text, _("The network changed. Choose it again.")},
        disconnect = {_("Couldn’t disconnect."), _("Still connected. Try again.")},
        off = {_("Couldn’t turn off Wi-Fi."), Network:isConnected() and _("Still connected. Try again.") or _("Try again.")},
    }
    local msg = messages[p.code] or {p.text or _("Couldn’t connect to Wi-Fi."), _("Check the signal and password.")}
    return msg[1], msg[2]
end

function M:dismiss()
    self.problem, self.page, self.selection = nil, nil, nil
    self.api.clear()
    self:changed()
end

function M:body(win, v, x, y, w)
    local start = y
    x, w = x+unit(2), w-unit(4)
    local title = v.item and v.item.name or v.page and _("Which network?") or _("Wi-Fi")
    local power
    if not v.page then power = v.powered or v.wait ~= nil end
    y = y+header(win,x,y,w,title,power,function() self:power() end)+unit(8)
    local function say(a,b) y = y+message(win,x,y,w,a,b) end
    if v.problem then
        say(advice(v.problem))
        if v.problem.keep then y = y+link(win,"dismiss",_("Dismiss"),nil,x,y,w,function() self:dismiss() end) end
    end
    if v.wait then
        if v.wait.label then say(v.wait.label, v.wait.status) else say(v.wait.status) end
    elseif v.problem and not v.problem.keep then
        -- The shared frame supplies the action buttons.
    elseif not v.powered then
        say(_("Wi-Fi is off"), _("Turn it on to join a saved network."))
    elseif v.item then
        local item, first = v.item, true
        local function action(id, text, icon, run)
            if not first then win:rect(x,y,w,unit(1),"rule") end
            first = false
            y = y+link(win,id,text,icon,x,y,w,run)
        end
        if v.active then action("disconnect",_("Disconnect"),"wifi",function() self:disconnect(item) end) end
        action("edit",_("Edit…"),dir.."kobo-menu-icons/ink/pen.svg",function() self:password(item) end)
        action("forget",_("Forget network…"),"book-action-trash",function() self:forget(item) end)
        action("back",_("Cancel"),nil,function() win:onBack() end)
    else
        if v.nearby then say(_("Nearby networks"))
        elseif not v.active and not v.page then
            if #v.rows == 0 then say(_("No saved networks"))
            else
                local text = label(win,_("Not connected"),15,math.floor(w*0.64),true)
                center(win,text,x,y,unit(51))
                y = y+link(win,"connect",_("Connect"),nil,x+math.floor(w*0.64),y,math.floor(w*0.36),
                    function() self:start(false) end,true)
            end
        end
        local limit = start+unit(landscape() and 392 or 516)-unit(4+8+51)
        local first = math.max(1,math.min(win.first or 1,#v.rows))
        local last = first-1
        for i=first,#v.rows do
            local h = row(win,v.rows[i],x,y,w,limit-y,i,self,v)
            if not h then break end
            last, y = i,y+h
        end
        win.first, win.last, win.count = first, last, #v.rows
        if first > 1 or last < #v.rows then
            local h = math.max(unit(12),math.floor((y-start-unit(63))*(last-first+1)/#v.rows))
            local top = start+unit(63)+math.floor((y-start-unit(63)-h)*(first-1)/math.max(1,#v.rows-(last-first+1)))
            win:rect(x+w+unit(5),top,unit(2),h,"muted",unit(1))
        end
        if v.page then y = y+link(win,"back",_("Cancel"),nil,x,y,w,function() win:onBack() end) end
    end
    y = y+unit(8)
    win.footerY = math.floor(y)
    return y-start+self:footer(win,v,x,y,w)
end

function M:make(context, closed)
    local model = self
    local spec = {kind="status", width=unit(372), onClose=function()
        self:closed()
        closed()
    end}
    local view = self:view()
    local function configure(v)
        spec.actions = {}
        if v.wait and not v.wait.disconnecting then
            local request, notice = model.request, model.quiet.fern_scan
            spec.actions = { { id="stop", label=_("Cancel"), run=function()
                if request ~= model.request or notice ~= model.quiet.fern_scan then return end
                model:cancel()
            end } }
        elseif v.problem and not v.problem.keep and v.problem.code ~= "fault" then
            local p = v.problem
            spec.actions = { {id="dismiss",label=_("Dismiss"),run=function()
                    if p.dismiss then p.dismiss() end
                    model:dismiss()
                end},
                W.primary(p.code == "wep" and _("Choose network…") or _("Retry"), function()
                    model:dismiss()
                    if p.retry then p.retry() else model:start(p.code ~= nil and p.code ~= "power") end
                end) }
        end
    end
    configure(view)
    spec.buildBody = function(win,x,y,w) return self:body(win,view,x,y,w) end
    local win = W.frame(spec)
    self.window = win
    win.kind, win.context = "wifi", context
    local build, back, gesture = win.build, win.onBack, win.onGesture
    local function bind()
        -- Only a real choice blocks background network requests.
        win.is_network_picker = view.nearby or model.borrowed ~= nil
        -- These actions change the current view in place.
        for _, action in ipairs(spec.actions) do win:control(action.id or "primary").run = action.run end
        -- Keep the shared action row above the fixed settings link. Move
        -- the hit areas together with the labels and rules.
        if #spec.actions > 0 then
            local settings = win:control("settings")
            local buttons = win:control(spec.actions[1].id)
            local function place(part)
                if part.y >= win.footerY+settings.h then part.y = part.y-settings.h
                elseif part.y >= win.footerY then part.y = part.y+buttons.h+unit(27) end
            end
            for _, part in ipairs(win.items) do place(part) end
            for _, part in ipairs(win.controls) do place(part) end
        end
    end
    bind()
    function win:build()
        view = model:view()
        self.first, self.last, self.count = self.first or 1, 0, 0
        configure(view)
        local w,h = build(self)
        bind()
        return w,h
    end
    function win:bounds() return self.dimen end
    function win:handOff() self.hand_off = true; self:close() end
    function win:refreshSoon()
        if self.closed or self.pending then return end
        self.pending = true
        UI:nextTick(function()
            self.pending = nil
            if not self.closed then self:refresh() end
        end)
    end
    function win:onBack()
        if model.page then model.page, model.selection = nil,nil; self.first = 1; self:refresh(); return true end
        return back(self)
    end
    function win:onPageForward()
        if self.last and self.last < self.count then self.first = self.last+1; self.focus = nil; self:refresh() end
        return true
    end
    function win:onPageBack()
        if self.first and self.first > 1 then
            self.first = math.max(1,self.first-math.max(1,self.last-self.first+1))
            self.focus = nil
            self:refresh()
        end
        return true
    end
    function win:onGesture(ev)
        if ev.ges == "swipe" then
            if ev.direction == "north" then return self:onPageForward() end
            if ev.direction == "south" then return self:onPageBack() end
        end
        return gesture(self,ev)
    end
    function win:onSuspend() self:close() end
    win.onNetworkConnecting, win.onNetworkConnected = win.refreshSoon, win.refreshSoon
    win.onNetworkDisconnecting, win.onNetworkDisconnected = win.refreshSoon, win.refreshSoon
    return win
end

-- Use the native password field and keyboard. Keep the text local to this
-- editor, including input errors and a canceled Forget question.
function M:password(item, draft, error_code)
    local Input = require("ui/widget/inputtext")
    local owner, model = self.window, self
    local field, editor
    local text = draft or item.record and item.record.password or ""
    local function live() return not owner.closed and model:current() and editor and not editor.closed end
    local function submit()
        if not live() then return end
        local value = field:getText()
        if protected(item) and value == "" then
            error_code = "empty"
            editor:refresh()
            return
        end
        editor:close()
        self:join(item, value)
    end
    local function ask()
        if not live() then return end
        local value = field:getText()
        editor:close()
        self:forget(item, function()
            if not owner.closed and self:current() then self:password(item, value, error_code) end
        end)
    end
    -- In landscape the shared action row fits the right column. Reserve
    -- the same width on the left for the label, Show password and Forget.
    local land = landscape()
    local full = unit(land and 505 or 372)
    local m = W.metrics("status")
    local offset = land and math.floor((full-2*(m.edge+m.inset)+unit(12))/2) or 0
    local function body(win,x,y,fw)
        local top = y
        local w = fw+offset
        if not field then
            field = Input:new{ parent = win, text = text, input_type = "text", text_type = "password",
                show_password_toggle = false, width = fw-unit(14), padding = unit(5),
                margin = 0, bordersize = unit(1), enter_callback = submit }
            -- Stock reveals the last character on each keystroke. Only
            -- Show password should reveal any of this field.
            local init = field.initTextBox
            function field:initTextBox(value) return init(self, value) end
            -- A long saved value must scroll like a typed one, leaving
            -- room for the switch and the keyboard in either orientation.
            if field.height and field.height > field:getLineHeight() then
                field.height = field:getLineHeight()
                field:initTextBox(text)
            end
            win[1], win.field = field, field
        end
        y = y+header(win,x,y,w,name(item.ssid))+unit(4)
        local message_text = error_code == "empty" and _("Enter a password.")
            or error_code == "password" and _("Wrong password. Check the letters and try again.")
            or error_code and _("Couldn’t connect. Check the signal and password.") or _("Password")
        local box = label(win,message_text,land and 13 or 15,fw,true)
        local height = box:getSize().h
        win:place(box,x,y)
        local fy = land and y or y+height+unit(6)
        win:place(field,x+w-fw,fy)
        local right = fy+field:getSize().h
        y = land and y+height or right
        local visible = field.text_type == "text"
        local caption = label(win,_("Show password"),14,fw-unit(59))
        local h = math.max(unit(44),caption:getSize().h+unit(6))
        center(win,caption,x,y,h)
        drawSwitch(win,x+fw-unit(53),y,h,visible)
        win:target("show_password",x,y,fw,h,function()
            if not live() then return end
            field.text_type = visible and "password" or "text"
            field:initTextBox(field:getText())
            win:refresh()
        end)
        y = y+h
        if item.record then y = y+link(win,"forget",_("Forget network…"),nil,x,y,fw,ask) end
        win.footerStart = #win.items
        return math.max(right,land and y-m.height-m.top or y)-top
    end
    local spec = { parent = owner, kind = "status", width = full-offset, buildBody = body,
        actions = { { label = _("Cancel"), cancel = true }, W.primary(_("Connect"),submit) } }
    editor = W.frame(spec)
    local layout, free = editor.layout, editor.free
    local function adjust()
        local d = editor.dimen
        if land then
            d.x, d.w = math.floor((Screen:getWidth()-full)/2), full
            -- The shared frame prepends the paper and its outline. Keep
            -- their height, and move only the shared actions and targets.
            editor.items[1].w, editor.items[2].w = full, full
            for i=editor.footerStart+3,#editor.items do
                local part = editor.items[i]
                part.x = part.x+offset
            end
            for _,id in ipairs({"action1","primary"}) do
                local button = editor:control(id)
                button.x = button.x+offset
            end
        end
        d.y = math.max(0,math.floor((Screen:getHeight()-field:getKeyboardDimen().h-d.h)/2))
        editor:control("primary").run = submit
    end
    function editor:layout()
        -- Rotation may reach the reader only. The shared frame also
        -- calls layout on the first paint at the new dimensions.
        if self.screen_w ~= Screen:getWidth() or self.screen_h ~= Screen:getHeight() then
            land = landscape()
            full = unit(land and 505 or 372)
            m = W.metrics("status")
            offset = land and math.floor((full-2*(m.edge+m.inset)+unit(12))/2) or 0
            spec.width = full-offset
            field.width = spec.width-2*(m.edge+m.inset)-unit(14)
            if field.initTextBox then field:initTextBox() end
            if field.keyboard and field.keyboard.init then field.keyboard:init() end
        end
        layout(self)
        adjust()
    end
    local handle = editor.handleEvent
    function editor:handleEvent(event)
        -- Close the keyboard before its input field frees it.
        if event.handler == "onCloseWidget" then return self:onCloseWidget() end
        return handle(self,event)
    end
    function editor:free()
        if self.closed then return end
        field:onCloseKeyboard()
        self:clearItems()
        self[1] = nil
        field:onCloseWidget()
        free(self)
    end
    function editor:onSetDimensions()
        if not live() then return end
        self:refresh()
    end
    function editor:onSuspend() self:close() end
    editor.onCloseDialog = editor.onBack
    adjust()
    model.child = editor
    W.routeKeyboardGestures(field)
    UI:show(editor)
    field:onShowKeyboard()
    return editor
end

-- Read the same interface data as the native report, before it has
-- been flattened into translated paragraphs for several interfaces.
local function wirelessInfo()
    local reader = require("ffi/netinfo"):new()
    local ok, interfaces = pcall(reader.retrieve, reader)
    reader:free()
    if not ok then return end
    for _i, iface in ipairs(interfaces or {}) do
        if iface.wireless and (not Network.interface or Network.interface == iface.name) then
            local gateway = iface.ipv4 and Device:getDefaultRoute(iface.name)
            local ping
            if gateway then
                local up, time = Device:ping4(gateway)
                ping = up and (time and string.format("%.1f ms",time/1000) or _("Successful")) or _("Failed")
            end
            return { network=iface.ssid, ipv4=iface.ipv4, gateway=gateway, mac=iface.mac, ping=ping }
        end
    end
end

function M.networkInfo()
    local ok, info = pcall(wirelessInfo)
    if not ok or not info then
        return W.frame{title=_("Could not retrieve network info"), body=_("Check that Wi-Fi is on.")}
    end
    local missing = _("Unavailable")
    local rows = {
        {_("Network"), info.network and name(info.network)}, {_("IPv4"), info.ipv4},
        {_("Default gateway"), info.gateway}, {_("MAC"), info.mac}, {_("Gateway ping"), info.ping},
    }
    return W.frame{title=_("Network info"), buildBody=function(win,x,y,w)
        local start = y
        local left = math.floor(w*0.43)
        for i,pair in ipairs(rows) do
            local key = label(win,pair[1],13,left,true)
            local value = label(win,pair[2] or missing,13,w-left-unit(8),false,"muted","right")
            local h = math.max(unit(44),math.max(key:getSize().h,value:getSize().h)+unit(8))
            if i>1 then win:rect(x,y,w,unit(1),"rule") end
            center(win,key,x,y,h)
            center(win,value,x+left+unit(8),y,h)
            y = y+h
        end
        if not info.network or not info.ipv4 or not info.gateway or not info.mac or info.ping == _("Failed") then
            local tip = not info.network and _("Check that Wi-Fi is on.") or _("Check the router and try again.")
            y = y+message(win,x,y,w,nil,tip)
        end
        return y-start
    end}
end

function M.scanFailure(empty, retry)
    local help = Network:isWifiOn() and _("Wi-Fi is on. Wait a moment, then tap Retry.")
        or _("Wait a moment, then tap Retry.")
    return W.frame{ width=960, title=empty and _("No networks found") or _("Couldn’t scan for networks."),
        body=help, actions={{label=_("Close"),cancel=true}, W.primary(_("Retry"),retry)} }
end

-- Network settings and gestures enter through these same native methods.
-- Keep the callbacks and power choices on the manager. Only replace the
-- pinned prompts, leaving unfamiliar backends and plugin overrides alone.
local function native(fn, source)
    return type(fn) == "function" and debug.getinfo(fn, "S").source:sub(-#source) == source
end
function M.installPrompts()
    local manager = "ui/network/manager.lua"
    local wait = Network.turnOnWifiAndWaitForConnection
    if native(wait, manager) then
        function Network:turnOnWifiAndWaitForConnection(callback)
            local scan = self.quietWifi.fern_scan
            if scan and scan.fern_wait and scan.fern_wait(callback, self.fern_wifi_wait_cancel) then return true end
            return wait(self, callback)
        end
    end
    local function prompt(on)
        return function(self, done)
            if on and self.pending_connection then return end
            local generation = self.quietWifi.generation
            local question = W.question{ kind="status", icon="wifi",
                title=on and _("Turn on Wi-Fi?") or _("Turn off Wi-Fi?"),
                consequence=on and _("This needs a network.") or _("The connection will end."),
                primary=W.primary(on and _("Turn on") or _("Turn off"),function()
                    if generation ~= self.quietWifi.generation or self.quietWifi.suspended then return end
                    if on then self:toggleWifiOn(done) else self:toggleWifiOff(done) end
                end) }
            question.onSuspend = question.close
        end
    end
    if native(Network.promptWifiOn, manager) then Network.promptWifiOn = prompt(true) end
    if native(Network.promptWifiOff, manager) then Network.promptWifiOff = prompt(false) end
    if native(Network.promptWifi, manager) then
        function Network:promptWifi(done, long, interactive)
            local generation = self.quietWifi.generation
            local function current() return generation == self.quietWifi.generation and not self.quietWifi.suspended end
            local dialog = W.frame{ kind="status", icon="wifi", title=_("Wi-Fi is on"),
                body=self.pending_connection and _("Connecting…") or _("Not connected"),
                actions={
                    { label=_("Dismiss"), cancel=true },
                    { label=_("Turn Wi-Fi off"), run=function()
                        if current() then self:toggleWifiOff(done,interactive) end
                    end },
                    W.primary(_("Connect"),function()
                        if current() and not self.pending_connection then self:toggleWifiOn(done,long,interactive) end
                    end,not self.pending_connection),
                } }
            dialog.onSuspend = dialog.close
            UI:show(dialog)
        end
    end
    local ok, listener = pcall(require,"ui/network/networklistener")
    if ok and native(listener.onShowNetworkInfo,"ui/network/networklistener.lua") then
        function listener:onShowNetworkInfo()
            UI:show(M.networkInfo())
        end
    end
end

return M
