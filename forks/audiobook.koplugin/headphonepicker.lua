--[[--
State machine for the Choose a device dialog.

Pure Lua: no KOReader widgets are required here, so host tests drive every
transition with stubs. The view (headphonedialog.lua) renders `self.state`
and calls the public actions below; btui.lua supplies the Bluetooth hooks.

States
  choose     list paired and discovered headphones (empty list = "No headphones found")
  scanning   discovery is running; Back returns to choose
  pairing    a discovered device is being paired in the background
  connecting the link and its usable stereo route are being confirmed; only Cancel
  failed     the attempt ended without usable stereo, or pairing was refused
             (failure_kind "pairing"); Retry or Choose another pair
  power      the radio could not be turned on; Close only
  closed     terminal; every late callback is ignored

Every asynchronous callback carries the generation it started under. Any
transition bumps the generation, so a result that arrives after Cancel, a
newer request, Off, suspend or book close can never act.

@module headphonepicker
--]]

local Picker = {}
-- The name shown for a device (a Fern nickname or its own name): btnames.lua.
local BtNames = dofile((debug.getinfo(1, "S").source:match("^@(.*/)[^/]*$") or "./") .. "btnames.lua")
Picker.__index = Picker

--- Create a picker.
-- @tparam table opts
--   queued (bool)          a specific sentence waits for this connection
--   list()                 -> array of {name, address, paired, connected}
--   connect(dev, report, progress)
--                          start one attempt; report(ok, err, kind) at most once,
--                          progress("pairing" | "connecting") as the attempt advances
--   cancel_connect()       abandon the in-flight attempt
--   scan(report)           start discovery; report(ok, err, kind) at most once
--   cancel_scan()          abandon discovery
--   valid()                -> false once the queued sentence is no longer valid
--   on_close(reason)       called exactly once when the picker closes
--   render(picker, prev)   repaint after a state change (optional)
function Picker.new(opts)
    local self = setmetatable({}, Picker)
    self.opts = opts
    self.queued = opts.queued and true or false
    self.generation = 0
    self.state = "choose"
    self.devices = {}
    return self
end

local function call(fn, ...)
    if fn then return fn(...) end
end

function Picker:isOpen()
    return self.state ~= "closed"
end

local ATTEMPT = { pairing = true, connecting = true }

function Picker:busy()
    return ATTEMPT[self.state] or self.state == "scanning" or false
end

function Picker:_bump()
    self.generation = self.generation + 1
    return self.generation
end

-- fields: non-nil values only (pairs skips nil); clear fields explicitly.
function Picker:_set(state, fields)
    local previous = self.state
    self.state = state
    for k, v in pairs(fields or {}) do self[k] = v end
    if state ~= "closed" then call(self.opts.render, self, previous) end
end

local function lower(dev)
    return BtNames.display(dev.address, dev.name):lower()
end

local function flag(v) return v and true or false end

-- Connected first, then paired, then by name (address breaks ties).
local function before(a, b)
    if flag(a.connected) ~= flag(b.connected) then return flag(a.connected) end
    if flag(a.paired) ~= flag(b.paired) then return flag(a.paired) end
    local na, nb = lower(a), lower(b)
    if na ~= nb then return na < nb end
    return (a.address or "") < (b.address or "")
end

function Picker:_refresh()
    local devices = {}
    for i, dev in ipairs(call(self.opts.list) or {}) do devices[i] = dev end
    table.sort(devices, before)
    self.devices = devices
end

function Picker:_queuedValid()
    return not self.queued or call(self.opts.valid) ~= false
end

--- Open in the device list, or directly in the power failure state.
function Picker:open(initial, detail)
    self:_bump()
    if initial == "power" then
        self:_set("power", { failure = detail })
    else
        self:_refresh()
        self:_set("choose")
    end
    return self
end

function Picker:close(reason)
    if self.state == "closed" then return false end
    local was = self.state
    self:_bump()
    if ATTEMPT[was] then call(self.opts.cancel_connect, reason or "cancel") end
    if was == "scanning" then call(self.opts.cancel_scan) end
    self.state = "closed"
    -- The stored reason is the one reported: no reason means a cancel.
    self.close_reason = reason or "cancel"
    call(self.opts.on_close, self.close_reason, was)
    return true
end

--- Close because something outside the picker invalidated it
-- (newer request, book close, Bluetooth Off, suspend).
function Picker:invalidate(reason)
    return self:close(reason or "invalidated")
end

--- Cancel / × / Close: abandons the attempt and the queued sentence.
function Picker:cancel()
    return self:close("cancel")
end

function Picker:select(dev)
    if self.state ~= "choose" and self.state ~= "failed" then return false end
    if not dev or not dev.address then return false end
    if not self:_queuedValid() then
        self:close("stale")
        return false
    end
    local generation = self:_bump()
    self.failure, self.failure_kind = nil, nil
    -- An unknown pair is paired first; go straight to that state.
    self:_set((dev.paired or dev.connected) and "connecting" or "pairing", { selected = dev })
    local function progress(step)
        if generation ~= self.generation or not ATTEMPT[self.state] or not ATTEMPT[step] then return false end
        if step ~= self.state then self:_set(step) end
        return true
    end
    call(self.opts.connect, dev, function(ok, err, kind)
        if generation ~= self.generation or not ATTEMPT[self.state] then return false end
        if not self:_queuedValid() then
            self:close("stale")
            return false
        end
        if ok then
            -- Dismiss before the caller starts playback, so no stale frame remains.
            local was = self.state
            self:_bump()
            self.state = "closed"
            self.close_reason = "connected"
            call(self.opts.on_close, "connected", was)
            return true
        end
        self:_bump()
        if kind == "power" then
            self:_set("power", { failure = err })
        else
            -- The view words a refused pairing differently from an audio failure.
            self.failure_kind = kind
            self:_set("failed", { failure = err })
        end
        return true
    end, progress)
    return true
end

--- Headphones at `address` became ready for audio outside the dialog (the wake
-- reconnect, or any other source) while a queued sentence waits. Close as a
-- successful pick does, after stopping any scan or attempt; the caller then
-- starts the sentence. Connect on the same pair finishes on its own.
function Picker:ready(address)
    if not self.queued or self.state == "closed" or not address then return false end
    local was = self.state
    local selected = self.selected and self.selected.address
    if was == "connecting" and selected and selected:upper() == address:upper() then return false end
    if not self:_queuedValid() then
        self:close("stale")
        return false
    end
    return self:close("connected")
end

function Picker:retry()
    if self.state ~= "failed" or not self.selected then return false end
    return self:select(self.selected)
end

function Picker:chooseAnother()
    if self.state ~= "failed" then return false end
    self:_bump()
    self:_refresh()
    self.failure, self.failure_kind = nil, nil
    self:_set("choose")
    return true
end

--- Scan is a secondary action, offered only from the list while nothing is in flight.
function Picker:scan()
    if self.state ~= "choose" then return false end
    self.scan_failure = nil
    local generation = self:_bump()
    self:_set("scanning")
    call(self.opts.scan, function(ok, err, kind)
        if generation ~= self.generation or self.state ~= "scanning" then return false end
        self:_bump()
        if not ok and kind == "power" then
            self:_set("power", { failure = err })
            return true
        end
        self:_refresh()
        self.scan_failure = (not ok) and err or nil
        self:_set("choose")
        return true
    end)
    return true
end

--- Back from scanning stops discovery and returns to the list.
function Picker:back()
    if self.state ~= "scanning" then return false end
    self:_bump()
    call(self.opts.cancel_scan)
    self:_refresh()
    self:_set("choose")
    return true
end

-- Compatibility surface for the stock Menu picker that older host tests drive:
-- item_table rows carry `device` or `scan`, and onMenuSelect selects one.
function Picker:itemTable()
    local items = {}
    for _, dev in ipairs(self.devices) do
        items[#items + 1] = { text = BtNames.display(dev.address, dev.name), device = dev }
    end
    items[#items + 1] = { scan = true }
    return items
end

function Picker:onMenuSelect(item)
    if item.scan then return self:scan() end
    return self:select(item.device)
end

return Picker
