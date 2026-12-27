--[[--
Fern-only Bluetooth nicknames: the name shown for a device, by its address.

A nickname lives only in the reader's own settings (G_reader_settings, key
`bluetooth_nicknames`, a table keyed by the upper-case Bluetooth address). It
is never written to BlueZ (no Alias) or to the system's Bluetooth store, so
other apps and Kobo Home keep the device's own name. Forgetting a device
leaves its nickname, so pairing the same device again brings it back.

Every place the plugin or Fern names a device calls `BtNames.display`. Code
that matches a device by its real name (the AVRCP input node, the saved
`bt_device_name` setting) keeps the original name.

@module btnames
--]]

local BtNames = { KEY = "bluetooth_nicknames" }

local function store()
    local settings = rawget(_G, "G_reader_settings")
    if type(settings) == "table" and settings.readSetting and settings.saveSetting then return settings end
end

local function key(address)
    if type(address) == "string" and address ~= "" then return address:upper() end
end

--- The device's own name, or its address when it reports none.
function BtNames.original(address, name)
    if type(name) == "string" and name ~= "" then return name end
    return address or ""
end

--- The saved nickname for an address, or nil.
function BtNames.nickname(address)
    local settings, id = store(), key(address)
    if not (settings and id) then return nil end
    local all = settings:readSetting(BtNames.KEY)
    local name = type(all) == "table" and all[id]
    if type(name) == "string" and name ~= "" then return name end
end

--- The name to show for a device: its nickname, else its own name, else its address.
function BtNames.display(address, name)
    return BtNames.nickname(address) or BtNames.original(address, name)
end

--- Save a nickname typed for a device. Spaces are collapsed and trimmed; an empty
-- name, or the device's own name, removes the nickname. Returns the name now shown,
-- or nil when saving fails.
function BtNames.set(address, text, original)
    local settings, id = store(), key(address)
    if not (settings and id) then return nil end
    local name = type(text) == "string" and text:gsub("%s+", " "):match("^ ?(.-) ?$") or ""
    if name == original then name = "" end
    local all = {}
    local saved = settings:readSetting(BtNames.KEY)
    if type(saved) == "table" then
        for k, v in pairs(saved) do all[k] = v end
    end
    all[id] = name ~= "" and name or nil
    -- The settings writer returns the storage result separately from its
    -- chainable settings object. Never let a rejected edit become a later save.
    local function put(value)
        if value == nil and settings.delSetting then return settings:delSetting(BtNames.KEY) end
        return settings:saveSetting(BtNames.KEY, value)
    end
    local function write()
        if put(next(all) and all or nil) == false then return false end
        if settings.flush then
            local result, stored = settings:flush()
            if result == false or stored == false or (not result and stored) then return false end
        end
        return BtNames.nickname(address) == all[id]
    end
    local ok, written = pcall(write)
    if not ok or not written then
        pcall(put, saved)
        return nil
    end
    return BtNames.display(address, original)
end

--- Remove a device's nickname, so its own name shows again.
function BtNames.reset(address, original)
    return BtNames.set(address, "", original)
end

return BtNames
