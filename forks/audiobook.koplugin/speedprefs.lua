--[[--
Quick speeds and the corner speed button setting for narration playback.

One list of quick speeds for all books, kept sorted and without duplicates in
the plugin settings (`quick_speeds`). A missing, damaged or out-of-bounds list
reads as the defaults; nothing is written until the reader changes the list.

    local SpeedPrefs = dofile(plugin_dir .. "speedprefs.lua")
    SpeedPrefs.list(plugin)                -- { 0.8, 0.9, 1, 1.1, 1.3, 1.5, 2 }
    SpeedPrefs.add(plugin, 1.25)           -- true | false, "duplicate" | "full" | "invalid"
    SpeedPrefs.remove(plugin, 1.25)        -- true | false, "minimum" | "missing" | "invalid"
    SpeedPrefs.restore(plugin, before)     -- puts a saved SpeedPrefs.list back (Undo); true | false
    SpeedPrefs.nextQuick(plugin, 1.15)     -- 1.3 (next faster; past the fastest, the slowest)
    SpeedPrefs.prevQuick(plugin, 1.15)     -- 1.1 (next slower; past the slowest, the fastest)

`store` is the plugin object: getSetting(key, default) / setSetting(key, value).

@module speedprefs
--]]

local SpeedPrefs = {
    DEFAULT = { 0.8, 0.9, 1, 1.1, 1.3, 1.5, 2 },
    MIN_COUNT = 2,
    MAX_COUNT = 8,
    LOW = 0.5,
    HIGH = 3.0,
    STEP = 0.05,
    KEY = "quick_speeds",
    CORNER_KEY = "corner_speed_button",
}

-- Two speeds within this are the same speed (every snapped value is a
-- multiple of 0.05, so any smaller tolerance works).
local EPSILON = 0.001

local function round2(v)
    return math.floor(v * 100 + 0.5) / 100
end

--- Clamp to LOW..HIGH and round to the 0.05 grid (and to 2 decimals, so
--- 1.1 stays 1.1 and compares equal to a stored 1.1). nil for a non-number.
function SpeedPrefs.snap(v)
    v = tonumber(v)
    if not v or v ~= v or v == math.huge or v == -math.huge then return nil end
    v = math.floor(v / SpeedPrefs.STEP + 0.5) * SpeedPrefs.STEP
    v = math.max(SpeedPrefs.LOW, math.min(SpeedPrefs.HIGH, v))
    return round2(v)
end

function SpeedPrefs.same(a, b)
    return a ~= nil and b ~= nil and math.abs(a - b) < EPSILON
end

--- Label as the player shows it: 1×, 1.1×, 1.25×, 2×.
function SpeedPrefs.format(v)
    v = round2(tonumber(v) or 1)
    local text = string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", "")
    return text .. "×"
end

local function copy(list)
    local out = {}
    for i, v in ipairs(list) do out[i] = v end
    return out
end

-- A stored list is usable when every entry is a number inside LOW..HIGH and,
-- once snapped, sorted and deduplicated, MIN_COUNT..MAX_COUNT remain.
-- Anything else (not a table, a string entry, NaN, 5×, one entry, twenty
-- entries) is damage: the defaults stand in for it.
local function clean(stored)
    if type(stored) ~= "table" then return nil end
    local n = 0
    for _ in pairs(stored) do n = n + 1 end
    if n ~= #stored or n == 0 then return nil end
    local out = {}
    for _, v in ipairs(stored) do
        if type(v) ~= "number" or v ~= v
            or v < SpeedPrefs.LOW - EPSILON or v > SpeedPrefs.HIGH + EPSILON then
            return nil
        end
        local s = SpeedPrefs.snap(v)
        local dup = false
        for _, have in ipairs(out) do
            if SpeedPrefs.same(have, s) then dup = true; break end
        end
        if not dup then out[#out + 1] = s end
    end
    table.sort(out)
    if #out < SpeedPrefs.MIN_COUNT or #out > SpeedPrefs.MAX_COUNT then return nil end
    return out
end

--- The quick speeds, sorted ascending; a fresh table the caller may keep.
function SpeedPrefs.list(store)
    local stored = store and store.getSetting and store:getSetting(SpeedPrefs.KEY, nil)
    return clean(stored) or copy(SpeedPrefs.DEFAULT)
end

function SpeedPrefs.isDefault(store)
    local list = SpeedPrefs.list(store)
    if #list ~= #SpeedPrefs.DEFAULT then return false end
    for i, v in ipairs(list) do
        if not SpeedPrefs.same(v, SpeedPrefs.DEFAULT[i]) then return false end
    end
    return true
end

function SpeedPrefs.contains(store, v)
    v = SpeedPrefs.snap(v)
    if not v then return false end
    for _, q in ipairs(SpeedPrefs.list(store)) do
        if SpeedPrefs.same(q, v) then return true end
    end
    return false
end

local function save(store, list)
    store:setSetting(SpeedPrefs.KEY, copy(list))
end

--- Add a speed (snapped). Returns true, or false and "invalid", "duplicate"
--- or "full". A duplicate is reported before a full list.
function SpeedPrefs.add(store, v)
    v = SpeedPrefs.snap(v)
    if not v then return false, "invalid" end
    local list = SpeedPrefs.list(store)
    for _, q in ipairs(list) do
        if SpeedPrefs.same(q, v) then return false, "duplicate" end
    end
    if #list >= SpeedPrefs.MAX_COUNT then return false, "full" end
    list[#list + 1] = v
    table.sort(list)
    save(store, list)
    return true
end

--- Remove a speed. Returns true, or false and "invalid", "missing" or
--- "minimum" (MIN_COUNT speeds always stay).
function SpeedPrefs.remove(store, v)
    v = SpeedPrefs.snap(v)
    if not v then return false, "invalid" end
    local list = SpeedPrefs.list(store)
    local index
    for i, q in ipairs(list) do
        if SpeedPrefs.same(q, v) then index = i; break end
    end
    if not index then return false, "missing" end
    if #list <= SpeedPrefs.MIN_COUNT then return false, "minimum" end
    table.remove(list, index)
    save(store, list)
    return true
end

--- Back to the defaults (the stored list is cleared).
function SpeedPrefs.reset(store)
    store:setSetting(SpeedPrefs.KEY, nil)
    return true
end

--- Put a list from SpeedPrefs.list back (the Undo after a remove or a
--- reset). The defaults clear the stored list, as reset does; a damaged
--- list is refused. Returns true or false.
function SpeedPrefs.restore(store, list)
    local cleaned = clean(list)
    if not cleaned then return false end
    local default = #cleaned == #SpeedPrefs.DEFAULT
    if default then
        for i, v in ipairs(cleaned) do
            if not SpeedPrefs.same(v, SpeedPrefs.DEFAULT[i]) then default = false; break end
        end
    end
    if default then store:setSetting(SpeedPrefs.KEY, nil) else save(store, cleaned) end
    return true
end

--- The next faster quick speed after `current`; past the fastest, the
--- slowest. From a speed that is not a quick speed (1.15×), the next faster
--- one (1.3×). A missing current speed counts as 1×.
function SpeedPrefs.nextQuick(store, current)
    local list = SpeedPrefs.list(store)
    current = tonumber(current) or 1
    for _, q in ipairs(list) do
        if q > current + EPSILON then return q end
    end
    return list[1]
end

--- The next slower quick speed before `current`; past the slowest, the
--- fastest. A missing current speed counts as 1×.
function SpeedPrefs.prevQuick(store, current)
    local list = SpeedPrefs.list(store)
    current = tonumber(current) or 1
    for i = #list, 1, -1 do
        if list[i] < current - EPSILON then return list[i] end
    end
    return list[#list]
end

--- The speed button on the corner (minimized) player. Default: shown.
function SpeedPrefs.cornerShown(store)
    return not (store and store.getSetting) or store:getSetting(SpeedPrefs.CORNER_KEY, true) ~= false
end

function SpeedPrefs.setCornerShown(store, shown)
    store:setSetting(SpeedPrefs.CORNER_KEY, shown and true or false)
end

return SpeedPrefs
