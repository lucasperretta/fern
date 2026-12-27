-- run-host:
-- covers: forks/audiobook.koplugin/speedprefs.lua
-- tier: read-along
-- Quick speeds and the corner speed button setting (speedprefs.lua): defaults,
-- snapping, sorting, duplicates, the 2..8 bounds, damaged stored values, the
-- tap order (next faster, wrap to the slowest, from a speed that is not a
-- quick speed) and the corner switch default.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local section
local function check(ok, what) return T.check(ok, section .. (what and ": " .. what or "")) end

local SpeedPrefs = dofile(T.plugin() .. "/speedprefs.lua")

local function store(initial)
    local s = { data = {}, writes = 0 }
    for k, v in pairs(initial or {}) do s.data[k] = v end
    function s:getSetting(key, default)
        if self.data[key] ~= nil then return self.data[key] end
        return default
    end
    function s:setSetting(key, value)
        self.writes = self.writes + 1
        self.data[key] = value
    end
    return s
end

local function same(list, expected, what)
    check(#list == #expected, (what or "list") .. ": got " .. table.concat(list, ",")
        .. ", expected " .. table.concat(expected, ","))
    for i, v in ipairs(expected) do
        check(math.abs(list[i] - v) < 1e-9, (what or "list") .. ": got " .. table.concat(list, ",")
            .. ", expected " .. table.concat(expected, ","))
    end
end

section = "contract constants"
do
    same(SpeedPrefs.DEFAULT, { 0.8, 0.9, 1, 1.1, 1.3, 1.5, 2 }, "DEFAULT")
    check(SpeedPrefs.MIN_COUNT == 2 and SpeedPrefs.MAX_COUNT == 8)
    check(SpeedPrefs.LOW == 0.5 and SpeedPrefs.HIGH == 3.0 and SpeedPrefs.STEP == 0.05)
end

section = "defaults when nothing is stored, as fresh copies"
do
    local s = store()
    same(SpeedPrefs.list(s), SpeedPrefs.DEFAULT, "fresh install")
    check(s.writes == 0, "reading never writes")
    local l = SpeedPrefs.list(s)
    l[1] = 9
    same(SpeedPrefs.list(s), SpeedPrefs.DEFAULT, "a caller's copy cannot change the list")
    check(SpeedPrefs.DEFAULT[1] == 0.8, "DEFAULT itself is untouched")
    check(SpeedPrefs.isDefault(s))
end

section = "snap clamps to 0.5..3, rounds to 0.05 and to two decimals; nil for non-numbers"
do
    local cases = {
        { 1, 1 }, { 1.1, 1.1 }, { 1.12, 1.1 }, { 1.13, 1.15 }, { 1.149, 1.15 }, { 1.175, 1.2 },
        { 0.1, 0.5 }, { 0.5, 0.5 }, { 0.52, 0.5 }, { 3, 3 }, { 3.04, 3 }, { 7, 3 }, { -2, 0.5 },
        { "1.25", 1.25 }, { 0.8 + 0.05 + 0.05, 0.9 }, { 1.1 + 0.05, 1.15 },
    }
    for _, c in ipairs(cases) do
        local got = SpeedPrefs.snap(c[1])
        check(got == c[2], ("snap(%s) = %s, expected %s"):format(tostring(c[1]), tostring(got), c[2]))
    end
    -- Two decimals exactly: the stored value prints and compares cleanly.
    check(tostring(SpeedPrefs.snap(1.1 + 0.05)) == "1.15")
    check(tostring(SpeedPrefs.snap(0.95 + 0.05 + 0.05 + 0.05)) == "1.1")
    check(SpeedPrefs.snap(nil) == nil and SpeedPrefs.snap("fast") == nil and SpeedPrefs.snap(0 / 0) == nil
        and SpeedPrefs.snap(math.huge) == nil and SpeedPrefs.snap({}) == nil)
end

section = "format matches the player's label (1×, 1.1×, 1.25×, 2×)"
do
    local cases = { { 1, "1×" }, { 1.1, "1.1×" }, { 1.25, "1.25×" }, { 2, "2×" }, { 0.5, "0.5×" }, { 3, "3×" },
        { 1.15, "1.15×" }, { 1.0000001, "1×" } }
    for _, c in ipairs(cases) do
        check(SpeedPrefs.format(c[1]) == c[2], "format " .. c[1] .. " = " .. SpeedPrefs.format(c[1]))
    end
end

section = "add keeps the list sorted, snapped and unique; refuses duplicates and a ninth speed"
do
    local s = store()
    check(SpeedPrefs.add(s, 1.25) == true)
    same(SpeedPrefs.list(s), { 0.8, 0.9, 1, 1.1, 1.25, 1.3, 1.5, 2 }, "sorted insert")
    same(s.data.quick_speeds, { 0.8, 0.9, 1, 1.1, 1.25, 1.3, 1.5, 2 }, "persisted sorted")
    local ok, why = SpeedPrefs.add(s, 2.5)
    check(ok == false and why == "full", "ninth speed refused as full")
    ok, why = SpeedPrefs.add(s, 1.1)
    check(ok == false and why == "duplicate", "duplicate reported before full")
    ok, why = SpeedPrefs.add(s, "x")
    check(ok == false and why == "invalid")
    s = store()
    ok, why = SpeedPrefs.add(s, 1.0999)
    check(ok == false and why == "duplicate", "snapped value equal to a quick speed is a duplicate")
    check(SpeedPrefs.add(s, 0.62) == true)
    same(SpeedPrefs.list(s), { 0.6, 0.8, 0.9, 1, 1.1, 1.3, 1.5, 2 }, "snapped then inserted first")
    s = store()
    check(SpeedPrefs.add(s, 9) == true)
    same(SpeedPrefs.list(s), { 0.8, 0.9, 1, 1.1, 1.3, 1.5, 2, 3 }, "clamped to 3")
end

section = "remove stops at two speeds and reports a missing one"
do
    local s = store()
    check(SpeedPrefs.remove(s, 1.3) == true)
    same(SpeedPrefs.list(s), { 0.8, 0.9, 1, 1.1, 1.5, 2 })
    local ok, why = SpeedPrefs.remove(s, 1.3)
    check(ok == false and why == "missing")
    for _, v in ipairs({ 0.8, 0.9, 1, 1.1 }) do check(SpeedPrefs.remove(s, v)) end
    same(SpeedPrefs.list(s), { 1.5, 2 }, "two left")
    ok, why = SpeedPrefs.remove(s, 2)
    check(ok == false and why == "minimum", "the last two stay")
    same(SpeedPrefs.list(s), { 1.5, 2 })
    ok, why = SpeedPrefs.remove(s, nil)
    check(ok == false and why == "invalid")
end

section = "reset restores the defaults"
do
    local s = store()
    SpeedPrefs.add(s, 1.25)
    SpeedPrefs.remove(s, 0.8)
    check(not SpeedPrefs.isDefault(s))
    check(SpeedPrefs.reset(s) == true)
    same(SpeedPrefs.list(s), SpeedPrefs.DEFAULT, "after reset")
    check(s.data.quick_speeds == nil, "reset clears the stored list")
end

section = "damaged stored lists read as the defaults; untidy ones are cleaned"
do
    local damaged = {
        "1,1.5,2", 42, true, {}, { 1 }, { 1, 1 }, { 1, "fast" }, { 1, 0 / 0 }, { 1, 5 }, { 0.2, 1 },
        { 0.5, 0.6, 0.7, 0.8, 0.9, 1, 1.1, 1.2, 1.3 }, { [1] = 1, [3] = 2 }, { a = 1, b = 2 }, { 1, 2, x = 3 },
    }
    for i, value in ipairs(damaged) do
        local s = store{ quick_speeds = value }
        same(SpeedPrefs.list(s), SpeedPrefs.DEFAULT, "damaged #" .. i)
        check(SpeedPrefs.nextQuick(s, 1) == 1.1, "damaged #" .. i .. " still steps")
    end
    -- Usable but untidy: unsorted, duplicated, off the grid.
    local s = store{ quick_speeds = { 2, 1, 1.12, 1.1, 1 } }
    same(SpeedPrefs.list(s), { 1, 1.1, 2 }, "cleaned")
    -- Adding to a damaged list starts from the defaults.
    s = store{ quick_speeds = { "broken" } }
    check(SpeedPrefs.add(s, 1.25))
    same(SpeedPrefs.list(s), { 0.8, 0.9, 1, 1.1, 1.25, 1.3, 1.5, 2 })
end

section = "nextQuick: next faster, wrap to the slowest, from a non-quick speed"
do
    local s = store()
    local order = {}
    local v = 0.8
    for _ = 1, 8 do v = SpeedPrefs.nextQuick(s, v); order[#order + 1] = v end
    same(order, { 0.9, 1, 1.1, 1.3, 1.5, 2, 0.8, 0.9 }, "cycle")
    check(SpeedPrefs.nextQuick(s, 2) == 0.8, "past the fastest wraps to the slowest")
    check(SpeedPrefs.nextQuick(s, 3) == 0.8, "above every quick speed wraps")
    check(SpeedPrefs.nextQuick(s, 1.15) == 1.3, "non-quick start goes to the next faster")
    check(SpeedPrefs.nextQuick(s, 0.5) == 0.8, "below every quick speed: the slowest")
    check(SpeedPrefs.nextQuick(s, 1.0999) == 1.3, "a float a hair under 1.1 counts as 1.1")
    check(SpeedPrefs.nextQuick(s, 1.1 + 1e-6) == 1.3)
    check(SpeedPrefs.nextQuick(s, nil) == 1.1, "missing current counts as 1×")
    SpeedPrefs.add(s, 1.25)
    check(SpeedPrefs.nextQuick(s, 1.1) == 1.25, "a saved speed joins the tap order")
end

section = "prevQuick: next slower, wrap to the fastest"
do
    local s = store()
    local order = {}
    local v = 1.1
    for _ = 1, 5 do v = SpeedPrefs.prevQuick(s, v); order[#order + 1] = v end
    same(order, { 1, 0.9, 0.8, 2, 1.5 }, "cycle down")
    check(SpeedPrefs.prevQuick(s, 1.15) == 1.1, "non-quick start goes to the next slower")
    check(SpeedPrefs.prevQuick(s, 0.5) == 2, "below every quick speed wraps to the fastest")
    check(SpeedPrefs.prevQuick(s, nil) == 0.9, "missing current counts as 1×")
end

section = "restore puts a saved list back; defaults clear the setting; damage refused"
do
    local s = store()
    local before = SpeedPrefs.list(s)
    SpeedPrefs.remove(s, 1.3)
    check(SpeedPrefs.restore(s, before) and SpeedPrefs.isDefault(s), "restored")
    check(s.data.quick_speeds == nil, "the defaults clear the stored list, as reset does")
    local custom = store{ quick_speeds = { 1, 1.25, 2 } }
    before = SpeedPrefs.list(custom)
    SpeedPrefs.reset(custom)
    check(SpeedPrefs.restore(custom, before))
    same(SpeedPrefs.list(custom), { 1, 1.25, 2 }, "custom list back after reset")
    before[1] = nil
    check(not SpeedPrefs.restore(custom, { 1 }) and not SpeedPrefs.restore(custom, "x"), "a damaged list is refused")
    same(SpeedPrefs.list(custom), { 1, 1.25, 2 }, "refused restore writes nothing")
end

section = "corner speed button: shown by default, one stored boolean"
do
    local s = store()
    check(SpeedPrefs.cornerShown(s) == true, "default shown")
    SpeedPrefs.setCornerShown(s, false)
    check(s.data.corner_speed_button == false and SpeedPrefs.cornerShown(s) == false)
    SpeedPrefs.setCornerShown(s, true)
    check(s.data.corner_speed_button == true and SpeedPrefs.cornerShown(s) == true)
    SpeedPrefs.setCornerShown(s, nil)
    check(SpeedPrefs.cornerShown(s) == false, "nil means hide (a boolean is stored)")
    check(SpeedPrefs.cornerShown(store{ corner_speed_button = "yes" }) == true, "only false hides")
end

T.finish()
