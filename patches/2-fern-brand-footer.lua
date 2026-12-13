-- ReaderFooter's built-in custom label is a literal, outside gettext.
-- Keep custom text the reader saved, even if it matches the old default.
local Footer = require("apps/reader/modules/readerfooter")
local init = Footer.init
if not init or Footer._fern_brand then return end
Footer._fern_brand = true

function Footer:init(...)
    local result = init(self, ...)
    if self.custom_text == "KOReader" and not G_reader_settings:has("reader_footer_custom_text") then
        self.custom_text = "Fern"
    end
    return result
end
