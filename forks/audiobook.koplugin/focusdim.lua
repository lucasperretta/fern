--[[--
Surrounding text: how visible the text around the narrated sentence is while
aligned narration plays.

Stored as before in `aligned_focus_dim` (0–100, how much the surrounding
text is dimmed; highlightmanager.lua reads it). The reader sees the
opposite, visibility = 100 − dim, so 40 % means dimmed by 60. An unset key
reads as DEFAULT_DIM (60, shown as 40 %). Dim 0, shown as 100 %, keeps the
usual highlight style ("normal text"). Saved values keep their meaning.

    local FocusDim = dofile(plugin_dir .. "focusdim.lua")
    FocusDim.visible(plugin)          -- 40
    FocusDim.label(plugin)            -- "40%" | "100% (normal text)"
    FocusDim.setVisible(plugin, 70)   -- stores dim 30 and repaints the sentence
    FocusDim.step(plugin, 1)          -- next multiple of STEP up (−1: down)

@module focusdim
--]]

local _ = require("audiobook_gettext")

local FocusDim = {
    KEY = "aligned_focus_dim",
    DEFAULT_DIM = 60,
    STEP = 10,
    selects = {
        mode = {
            key = "aligned_focus_mode",
            choices = {
                { id = "around", text = _("All around"), caption = _("Dim text before and after the spoken sentence") },
                { id = "ahead", text = _("Only ahead"), caption = _("Keep text already read at full strength") },
            },
        },
    },
}

local function clamp(v)
    v = math.floor((tonumber(v) or 0) + 0.5)
    return math.max(0, math.min(100, v))
end

function FocusDim.dim(store)
    return clamp(store:getSetting(FocusDim.KEY, FocusDim.DEFAULT_DIM))
end

function FocusDim.visible(store)
    return 100 - FocusDim.dim(store)
end

function FocusDim.labelFor(visible)
    if visible >= 100 then return _("100% (normal text)") end
    return string.format("%d%%", visible)
end

function FocusDim.label(store)
    return FocusDim.labelFor(FocusDim.visible(store))
end

--- Repaint the narrated sentence with the current value, as the old menu did.
function FocusDim.refresh(plugin)
    local hm = plugin and plugin.highlight_manager
    local cue = hm and hm._aligned_sentence
    if cue then hm:highlightSentence(cue, { sentences = { cue } }) end
end

-- Same select interface as pagebuttons.lua. Unknown values keep the original mask.
function FocusDim.choice(store, name)
    local select = FocusDim.selects[name]
    local id = store:getSetting(select.key)
    for _, choice in ipairs(select.choices) do
        if choice.id == id then return choice end
    end
    return select.choices[1]
end

function FocusDim.setChoice(store, name, id)
    local select = FocusDim.selects[name]
    if not select or not store.setSetting or FocusDim.choice(store, name).id == id then return false end
    for _, choice in ipairs(select.choices) do
        if choice.id == id then
            store:setSetting(select.key, id)
            pcall(FocusDim.refresh, store)
            return true
        end
    end
    return false
end

--- Store a visibility (0–100); returns true when it changed.
function FocusDim.setVisible(store, visible)
    local dim = 100 - clamp(visible)
    if dim == FocusDim.dim(store) and store:getSetting(FocusDim.KEY) ~= nil then return false end
    store:setSetting(FocusDim.KEY, dim)
    pcall(FocusDim.refresh, store)
    return true
end

--- One step of STEP towards more (direction > 0) or less visible text, to the
--- next multiple of STEP. False at a limit.
function FocusDim.step(store, direction)
    local now = FocusDim.visible(store)
    local target
    if direction > 0 then
        target = math.min(100, (math.floor(now / FocusDim.STEP) + 1) * FocusDim.STEP)
    else
        target = math.max(0, (math.ceil(now / FocusDim.STEP) - 1) * FocusDim.STEP)
    end
    if target == now then return false end
    return FocusDim.setVisible(store, target)
end

return FocusDim
