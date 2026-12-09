-- Style only the stock opening notice. The reader keeps its normal load and error handling.
local Font = require("ui/font")
local IconWidget = require("ui/widget/iconwidget")
local InfoMessage = require("ui/widget/infomessage")
local RenderText = require("ui/rendertext")
local Screen = require("device").screen
local ReaderUI = require("apps/reader/readerui")
local _ = require("gettext")

local showReaderCoroutine = ReaderUI.showReaderCoroutine
function ReaderUI:showReaderCoroutine(file, provider, seamless)
    if seamless then return showReaderCoroutine(self, file, provider, seamless) end

    local original = rawget(InfoMessage, "new")
    local new = InfoMessage.new
    InfoMessage.new = function(class, notice)
        -- The pinned reader constructs the opening notice before yielding to the loader.
        InfoMessage.new = original
        if notice.timeout == 0.0 and not notice.invisible then
            notice.icon = "lucide-fine/hourglass"
            notice.text = _("Opening book…")
            notice.face = Font:getFace("infofont")
            local text_width = RenderText:sizeUtf8Text(0, false, notice.face, notice.text, true).x
            -- InfoMessage subtracts the icon width from its text budget.
            notice.width = math.min(math.floor(Screen:getWidth() * .8),
                text_width + IconWidget.width + Screen:scaleBySize(8))
            notice.force_one_line = true
        end
        return new(class, notice)
    end
    local ok, failure = pcall(showReaderCoroutine, self, file, provider, seamless)
    InfoMessage.new = original
    if not ok then error(failure, 0) end
end
