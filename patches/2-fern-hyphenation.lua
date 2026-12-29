local ok, Typography = pcall(require, "apps/reader/modules/readertypography")
if not ok or type(Typography.onReadSettings) ~= "function" then return end

local readSettings = Typography.onReadSettings
function Typography:onReadSettings(config)
    readSettings(self, config)
    -- Stock has now migrated old settings and resolved book and default
    -- values. Use the same priority as CREngine for both toggles.
    if self.hyph_soft_hyphens_only and self.hyph_force_algorithmic then
        self.hyph_force_algorithmic = false
        self.ui.document:setTextHyphenationForceAlgorithmic(false)
    end
end

local init = Typography.init
if type(init) ~= "function" then return end

local _ = require("gettext")
local MultiConfirmBox = require("ui/widget/multiconfirmbox")
local competingMode = {
    [_("Algorithmic hyphenation")] = "hyph_soft_hyphens_only",
    [_("Soft hyphens only")] = "hyph_force_algorithmic",
}

local function defaultHold(hold, competing)
    return function(...)
        -- Keep the stock dialog and buttons. Extend only its Enable action.
        local ownNew, new = rawget(MultiConfirmBox, "new"), MultiConfirmBox.new
        MultiConfirmBox.new = function(class, spec)
            if class == MultiConfirmBox and type(spec) == "table"
                    and type(spec.choice2_text_func) == "function"
                    and type(spec.choice2_callback) == "function" then
                local enable = spec.choice2_callback
                spec.choice2_callback = function()
                    enable()
                    G_reader_settings:makeFalse(competing)
                end
            end
            return new(class, spec)
        end
        local ok, result = pcall(hold, ...)
        MultiConfirmBox.new = ownNew
        if not ok then error(result, 0) end
        return result
    end
end

function Typography:init(...)
    local result = init(self, ...)
    for _, group in ipairs(self.menu_table or {}) do
        for _, row in ipairs(group.sub_item_table or {}) do
            local competing = competingMode[row.text]
            if competing and row.radio and type(row.hold_callback) == "function" then
                row.hold_callback = defaultHold(row.hold_callback, competing)
            end
        end
    end
    return result
end
