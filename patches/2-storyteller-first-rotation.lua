-- Start newly delivered Storyteller EPUBs in the current screen orientation.
local Device = require("device")
if not Device:isKobo() then return end

local ReaderView = require("apps/reader/modules/readerview")
local readSettings = ReaderView.onReadSettings
function ReaderView:onReadSettings(config)
    if config:isTrue("storyteller_first_open") then
        config:delSetting("storyteller_first_open")
        if not self.ui.paging and not config:has("copt_rotation_mode") then
            config:saveSetting("copt_rotation_mode", Device.screen:getRotationMode())
        end
    end
    return readSettings(self, config)
end
