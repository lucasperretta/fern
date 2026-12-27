-- run-host:
-- covers: forks/audiobook.koplugin/focusdim.lua forks/audiobook.koplugin/highlightmanager.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/mediaengine.lua
-- covers: forks/audiobook.koplugin/mediasync.lua forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- Four saved switches of text-to-speech, highlight_sentences, auto_advance, highlight_words and pause_on_menu, mean
-- nothing to narration. General settings no longer offers them, so a reader could not change a saved one again: with
-- all off, narration highlights each sentence and turns the pages as it does with all on, asks for none of them, and
-- leaves what was saved alone. Only an opening menu reads one, pause_on_menu, and it pauses text-to-speech alone:
-- narration plays on, and what the closing menu resumes is not narration either. MediaSync, HighlightManager and main.lua's page turn handler are the plugin's own
-- (support/reader.lua).
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local W = T.use("speed-world")
local Reader = T.use("reader")(W)
local check, case = W.check, W.case
local SWITCHES = { "highlight_sentences", "auto_advance", "highlight_words", "pause_on_menu" }

-- What a listener sees from the start, through a pause, a font change's relayout and four pages.
local function narrate(value)
    local saved = {}
    for _, key in ipairs(SWITCHES) do saved[key] = value end
    local s = Reader.session(W.sampleBook(), { main = true, settings = saved })
    local asked, get = {}, s.app.getSetting
    function s.app.getSetting(app, key, ...)
        asked[key] = true
        return get(app, key, ...)
    end
    s.mark()
    s:runTo(s.cue("a3").start_time + 0.5)
    s.ms:pause()
    s:run(1)
    s.ms:resume()
    s:runTo(s.cue("a7").start_time + 0.5)
    s.rotate()
    s:runTo(s.cue("a10").start_time + 0.5)
    local seen = {}
    for _, frame in ipairs(s.frames) do
        seen[#seen + 1] = ("%.2f p%d %s"):format(frame.t - s.frames[1].t, frame.page, tostring(frame.focus))
    end
    check(#s.violations == 0, table.concat(s.violations, "\n"))
    check(s.painted == "a10" and s.page == s.cue("a10").page, "narration reached a10 and its page")
    return table.concat(seen, "\n"), Reader.painted(s), asked, s
end

case("narration with the switches saved off, as with them on", function()
    local on, order = narrate(true)
    local off, _, asked, s = narrate(false)
    check(on == off, "with the switches off:\n" .. off .. "\nwith them on:\n" .. on)
    for _, id in ipairs({ "a4", "a5", "a7", "a10" }) do check(order:find(id, 1, true), id .. " was highlighted: " .. order) end
    check(asked.media_follow_page_turn, "the page turn asks for Follow narration page")
    for _, key in ipairs(SWITCHES) do
        check(not asked[key], "narration asked for " .. key)
        check(s.settings[key] == false, key .. " stays saved as it was")
    end
end)

-- KOReader's menu in a book, then its bottom menu, each opened in one sentence and closed in a later one. With `menus`
-- false the same time passes without them. Text-to-speech stands by and tells what main.lua asks of it.
local function throughMenus(value, menus)
    local s = Reader.session(W.sampleBook(), { main = true, settings = { pause_on_menu = value } })
    local app, asked, speech, speaking = s.app, 0, {}, false
    app._init_ok = true
    app.sync_controller = {
        isPlaying = function() return speaking end,
        isPaused = function() return speech[#speech] == "pause" end,
        pause = function() speech[#speech + 1] = "pause" end,
        resume = function() speech[#speech + 1] = "resume" end,
    }
    local get = app.getSetting
    function app.getSetting(self, key, ...)
        if key == "pause_on_menu" then asked = asked + 1 end
        return get(self, key, ...)
    end
    s.mark()
    local function playing(when)
        check(s.ms.state == s.ms.STATE.PLAYING, ("narration plays %s, pause_on_menu %s"):format(when, tostring(value)))
    end
    local function through(menu, from, to)
        s:runTo(s.cue(from).start_time + 0.5)
        if menus then app["onShow" .. menu](app) end
        playing("once " .. menu .. " opens")
        s:runTo(s.cue(to).start_time + 0.5)
        playing("behind " .. menu)
        check(s.painted == to, to .. " is highlighted behind " .. menu .. ": " .. tostring(s.painted))
        if menus then app["onClose" .. menu](app) end
        playing("once " .. menu .. " closes")
    end
    through("ReaderMenu", "a2", "a5") -- over a page turn
    through("ConfigMenu", "a6", "a7")
    s:runTo(s.cue("a10").start_time + 0.5)
    playing("after the menus")
    check(#s.violations == 0, table.concat(s.violations, "\n"))
    check(#speech == 0, "text-to-speech was not playing, so nothing paused or resumed it: " .. table.concat(speech, ", "))
    local seen = {}
    for _, frame in ipairs(s.frames) do
        seen[#seen + 1] = ("%.2f p%d %s"):format(frame.t - s.frames[1].t, frame.page, tostring(frame.focus))
    end
    -- The same handlers do pause text-to-speech while it plays, or this case would show nothing.
    speaking = true
    if menus then
        app:onShowReaderMenu()
        app:onCloseReaderMenu()
    end
    return table.concat(seen, "\n"), asked, table.concat(speech, ", ")
end

case("a menu opened and closed during narration, which plays on", function()
    local without = throughMenus(true, false)
    for _, value in ipairs({ true, false }) do
        local seen, asked, speech = throughMenus(value, true)
        check(asked >= 2, "both menus read pause_on_menu: " .. asked)
        check(seen == without, ("pause_on_menu %s, with the menus:\n%s\nwithout them:\n%s"):format(tostring(value), seen, without))
        check(speech == (value and "pause, resume" or ""), "text-to-speech, when it plays, does obey the switch: " .. speech)
    end
end)
T.finish()
