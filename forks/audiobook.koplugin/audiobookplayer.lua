--[[--
AudiobookPlayer -- the audio player docked at the bottom of the screen.
Designed for e-ink: large tap targets, minimal refreshes.

In a book, Player opens as offers Bottom player, Minified player,
No player and Last used. The full-screen player is obsolete.

Tap the minified player's up-chevron button or hold Play/Pause to open
the bottom player. Both circles share the pill's opacity. With No player,
Open the player shows the bottom player on demand. The down chevron
returns to the minified player or to No player.

The listening lock screen always shows the bottom player with no down
chevron. Lock disables its touch controls. See setLockScreenMode and
setControlsLocked.

Outside a book, tapping the classic bar's title opens the bottom player.
Text-to-speech keeps its classic bar or Large player bar.

@module koplugin.audiobook.audiobookplayer
--]]

local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Screen = Device.screen
local logger = require("logger")
local _ = require("audiobook_gettext")
local T = require("ffi/util").template

-- One shell word, single-quoted: the shell expands nothing in it (W1).
local function shq(s)
    return "'" .. (tostring(s):gsub("'", "'\\''")) .. "'"
end

local plugin_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local miniIcon = dofile(plugin_dir .. "miniicon.lua")

-- A speed picked on the narration speed button applies this long after the
-- last change: each change restarts the audio pipeline on the Kobo, so
-- several quick taps make one restart.
local SPEED_APPLY_DELAY = 0.7

--- Narration speed button: the speed label in a frame. While a new speed
--- waits to apply, the frame's straight edges are drawn dashed; without a
--- frame (a corner pill segment), a dashed line runs under the label.
local SpeedPill = FrameContainer:extend{
    padding = 0,
    pending = false,
}

function SpeedPill:init()
    local border = self.bordersize * 2
    self._label = TextWidget:new{
        text = self.text or "",
        face = Font:getFace("cfont", self.font_size or 13),
        bold = true,
        max_width = math.max(1, self.width - border - Screen:scaleBySize(4)),
    }
    self[1] = CenterContainer:new{
        dimen = Geom:new{ w = self.width - border, h = self.height - border },
        self._label,
    }
end

--- Same call shape as Button:setText(text, width); the width is fixed.
function SpeedPill:setText(text)
    if text == self.text then return false end
    self.text = text
    self._label:setText(text)
    return true
end

function SpeedPill:setPending(pending)
    pending = pending and true or false
    if pending == self.pending then return false end
    self.pending = pending
    return true
end

function SpeedPill:paintTo(bb, x, y)
    FrameContainer.paintTo(self, bb, x, y)
    local bw = self.bordersize or 0
    if not self.pending or not bb.paintRect then return end
    if bw <= 0 then
        -- Dashes under the label, as wide as the text.
        local size = self._label.getSize and self._label:getSize()
        local tw = size and size.w or self.width
        local th = size and size.h or self.height
        local line = math.max(1, Screen:scaleBySize(1))
        local left = x + math.floor((self.width - tw) / 2)
        local ly = y + math.floor((self.height + th) / 2) - line - Screen:scaleBySize(3)
        local dash, gap = Screen:scaleBySize(3), Screen:scaleBySize(2)
        local pos = left
        while pos < left + tw do
            bb:paintRect(pos, ly, math.min(dash, left + tw - pos), line, Blitbuffer.COLOR_BLACK)
            pos = pos + dash + gap
        end
        return
    end
    -- Cut gaps into the straight parts of the border; the rounded corners
    -- stay whole.
    local bg = self.background or Blitbuffer.COLOR_WHITE
    local w, h = self.width, self.height
    local r = math.min(self.radius or 0, math.floor(h / 2), math.floor(w / 2))
    local dash, gap = Screen:scaleBySize(4), Screen:scaleBySize(3)
    local pos = x + r + dash
    while pos < x + w - r - dash do
        local gw = math.min(gap, x + w - r - pos)
        bb:paintRect(pos, y, gw, bw, bg)
        bb:paintRect(pos, y + h - bw, gw, bw, bg)
        pos = pos + gap + dash
    end
    pos = y + r + dash
    while pos < y + h - r - dash do
        local gh = math.min(gap, y + h - r - pos)
        bb:paintRect(x, pos, bw, gh, bg)
        bb:paintRect(x + w - bw, pos, bw, gh, bg)
        pos = pos + gap + dash
    end
end

local AudiobookPlayer = InputContainer:extend{
    plugin = nil,
    is_playing = true,
    progress = 0,
    current_time_str = "0:00 / 0:00",
    title = "",
    chapter_title = "",
    output_name = "",
    cover_image_path = nil,
    playback_speed = 1.0,
    -- Plugin chrome: the TTS PlaybackBar:_isOverlayActive must not treat this
    -- mini bar as a menu/dialog (and vice versa).
    _plugin_chrome = true,
    _current_chapter_start = 0,
    _current_chapter_end = 0,
    -- The clock's scope, switched by a tap on the bottom player's times:
    -- "book" (position in the file) or "chapter". Kept for this player, as
    -- the obsolete full-screen player kept it.
    _time_display_mode = "book",
    _sleep_timer_remaining = 0,
    _sleep_timer_active = false,
    -- Callbacks
    on_play_pause = nil,
    on_skip_back = nil,
    on_skip_forward = nil,
    on_fix_audio = nil,
    show_fix_audio = false,
    -- When true, mini bar sits above KOReader's bottom status bar.
    keep_reader_status_bars = false,
    on_prev_chapter = nil,
    on_next_chapter = nil,
    on_seek = nil,
    on_close = nil,
    on_minimize = nil,
    on_chapter_list = nil,
    on_speed = nil,
    on_shuffle = nil,
    show_shuffle = false,
    shuffle_active = false,
    on_loop = nil,
    show_loop = false,
    loop_active = false,
    on_volume = nil,
    -- Optional function: true when a volume change is heard at once (device
    -- volume, Android), so it applies without the delay.
    volume_live = nil,
    volume_pct = 100,
    on_sleep_timer_set = nil,
    on_sleep_timer_cancel = nil,
    on_refocus = nil,
    -- TTS read-along: same chrome as aligned overlay, but speed/sleep on the
    -- mini bar instead of SMIL sync-offset nudges, plus a settings picker.
    tts_mode = false,
    on_tts_settings = nil,
    -- Optional player chrome.  large_mini_bar (off by default): a taller
    -- classic bar with bigger tap targets (_buildLargeMiniBar), for
    -- text-to-speech and for playback outside a book.
    large_mini_bar = false,
    -- Optional function returning the current chapter's number and the
    -- chapter count ("8 of 31" on the bottom player's title row).
    chapter_position = nil,
    -- Optional event for the listening lock screen: called with true or false
    -- when the bottom player's controls lock or unlock.
    on_controls_lock = nil,
    -- Reference to the underlying ReaderUI or FileManager widget for event
    -- forwarding when minimized (since UIManager only dispatches to the top
    -- widget, we must manually forward events to the UI below).
    ui_widget = nil,
}

--- The minified player's Speed button: width (dp, before scaleBySize) and
--- label size. Wide enough for "1.25×" with room each side.
AudiobookPlayer.CORNER_SPEED_WIDTH = 46
AudiobookPlayer.CORNER_SPEED_FONT = 13
--- The minified player's pill (dp): width of an icon segment (return, skip
--- back, skip forward), the padding inside each rounded end, the gap to the
--- play/pause circle, and how far the dividers stop short of the pill's top
--- and bottom edges.
AudiobookPlayer.CORNER_SEGMENT_WIDTH = 32
AudiobookPlayer.CORNER_PILL_PAD = 4
AudiobookPlayer.CORNER_GAP = 6
AudiobookPlayer.CORNER_DIVIDER_INSET = 8
--- The play/pause glyph in its circle, a little smaller than the pill's
--- 21 dp icons so it sits with the same air inside the round frame.
AudiobookPlayer.CORNER_PLAY_ICON = 18
--- The corner's open button (R79): an up chevron in its own circle at the
--- left, drawn as the play/pause circle is (R85: the same thin outline,
--- theme background, ink glyph and size, blended with the rest of the
--- corner at its opacity). Its glyph (dp).
AudiobookPlayer.CORNER_OPEN_ICON = 18

--- "Player opens as" (R79, setting `player_opens_as`): the form narration's
--- player starts in, in a book. "bottom": the bottom player; "minified": the
--- minified player; "none": nothing on screen (the page stays full); "last":
--- the form it was last left in (`corner_audio_player`, true = minified).
AudiobookPlayer.OPEN_FORMS = { bottom = true, minified = true, none = true, last = true }

--- The setting, checked: an unknown value counts as the default, "bottom".
function AudiobookPlayer.openSetting(plugin)
    local mode = plugin and plugin.getSetting and plugin:getSetting("player_opens_as", "bottom")
    if not AudiobookPlayer.OPEN_FORMS[mode] then mode = "bottom" end
    return mode
end

--- The form to start in: "bottom", "minified" or "none" ("last" resolved).
function AudiobookPlayer.openForm(plugin)
    local mode = AudiobookPlayer.openSetting(plugin)
    if mode == "last" then
        return plugin:getSetting("corner_audio_player", false) and "minified" or "bottom"
    end
    return mode
end

--- Volume: the grid every change lands on (ten even steps from 0 to 100),
--- how long after the last change the level applies (each apply restarts
--- the audio pipeline), and how long the volume indicator stays up after
--- the last change. The indicator sits this far (dp) above the player.
AudiobookPlayer.VOLUME_STEP = 10
AudiobookPlayer.VOLUME_APPLY_DELAY = 0.6
AudiobookPlayer.VOLUME_INDICATOR_SECONDS = 2
AudiobookPlayer.VOLUME_INDICATOR_GAP = 12

--- speedprefs.lua (quick speeds), speeddial.lua (the speed sheet),
--- volumeindicator.lua and playerbar.lua (the bottom player), loaded on first
--- use: a missing file only leaves the narration speed button, the volume
--- indicator or the bottom player out. Tests put stand-ins in
--- AudiobookPlayer.speed_modules.
AudiobookPlayer.speed_modules = {}

function AudiobookPlayer.speedModule(name)
    local mods = AudiobookPlayer.speed_modules
    if mods[name] == nil then
        local ok, mod = pcall(dofile, plugin_dir .. name .. ".lua")
        if not ok then logger.warn("AudiobookPlayer: cannot load", name, mod) end
        mods[name] = ok and mod or false
    end
    return mods[name] or nil
end

function AudiobookPlayer:_isEink()
    return Device.hasEinkScreen and Device:hasEinkScreen()
end

--- Sit above KOReader's footer when the user asked to keep it, or when the
--- footer is a real page chrome (Overlap status bar off). Otherwise the mini
--- player paints on top of the progress bar and e-ink ghosts a second bar.
function AudiobookPlayer:_shouldSitAboveFooter()
    if self.keep_reader_status_bars then return true end
    local ui = self.ui_widget or (self.plugin and self.plugin.ui)
    local view = ui and ui.view
    if not (view and view.footer_visible and view.footer) then return false end
    return not view.footer.reclaim_height
end

function AudiobookPlayer:init()
    self.width = Screen:getWidth()
    self.height = Screen:getHeight()
    self.dimen = Geom:new{ w = self.width, h = self.height }
    self._minimized = false
    self.alpha = nil
    -- Do not claim the whole screen / footer while playback controls are visible —
    -- otherwise ReaderFooter may skip updates ("lost" status bar).
    self.covers_fullscreen = false
    self.covers_footer = not self:_shouldSitAboveFooter()
    self._return_hint_active = false
    -- Narration in a book starts in the form "Player opens as" asks for.
    local form = self.start_minimized and not self.tts_mode and self.plugin
        and AudiobookPlayer.openForm(self.plugin)
    self._tiny = form == "minified"
    -- No player: the window stays in the stack (page keys, the listening lock screen
    -- and every caller find the player as before) but draws nothing, takes
    -- no touch and asks for no refresh. expand() opens the bottom player.
    self._none = form == "none" or nil
    self._rotation_mode = Screen:getRotationMode()
    self:setupUI()
end

function AudiobookPlayer:setupUI()
    local spacing = Size.padding.large
    -- No full-screen layout any more (R75): the window is only the docked
    -- bar it paints (paintTo).
    self[1] = nil

    -- ── Mini-player bar (shown when minimized) ──
    self._mini_height = Screen:scaleBySize(44)
    local mini_btn_size = self._mini_height - 20  -- keep clear of the mini bar border

    self._mini_play_pause = miniIcon(self.is_playing and "pause" or "play_arrow", mini_btn_size, mini_btn_size,
        function() self:onPlayPause() end)

    self._mini_close = miniIcon("close", mini_btn_size, mini_btn_size,
        function() self:onClose() end)

    local refocus_group = {}
    if self.on_refocus then
        self._mini_refocus = miniIcon(self:_miniCornerActionIcon(), mini_btn_size, mini_btn_size,
            function() self:_onMiniCornerAction() end)
        refocus_group = {
            self._mini_refocus,
            HorizontalSpan:new{ width = math.floor(spacing / 2) },
        }
    end

    -- Center: title + time stacked and centered.
    -- Width is reduced as optional side button groups are added; the actual
    -- TextWidgets are created after center_max_width is final.
    local center_max_width = self.width - mini_btn_size * 2 - spacing * 4
    if self.on_refocus then
        center_max_width = center_max_width - mini_btn_size - spacing
    end

    -- Read-along: live sync-offset nudge buttons.  The sync loop reads the
    -- setting every tick, so each press shifts the highlight immediately;
    -- the new value flashes in the mini time display until the next
    -- regular time update overwrites it.
    -- TTS: this slot holds the speed button and the settings gear.  TTS has no
    -- full-screen player, so the gear is the way into voice, speed, pauses,
    -- volume and the sleep timer.
    local nudge_group = {}
    if self.tts_mode then
        self._mini_speed = Button:new{
            text = self:_speedText(),
            width = mini_btn_size,
            height = mini_btn_size,
            text_font_size = 11,
            callback = function() self:onSpeed() end,
            bordersize = 0,
            show_parent = self,
        }
        self._mini_settings = miniIcon("settings", mini_btn_size, mini_btn_size,
            function() self:onTtsSettings() end)
        center_max_width = center_max_width - (mini_btn_size + spacing) * 2
        nudge_group = {
            self._mini_speed,
            HorizontalSpan:new{ width = spacing },
            self._mini_settings,
            HorizontalSpan:new{ width = spacing },
        }
    elseif self.on_sync_nudge then
        local function nudge(delta_ms)
            self:_nudgeSync(delta_ms)
        end
        self._mini_sync_minus = miniIcon("remove", mini_btn_size, mini_btn_size,
            function() nudge(-100) end)
        self._mini_sync_plus = miniIcon("add", mini_btn_size, mini_btn_size,
            function() nudge(100) end)
        center_max_width = center_max_width - (mini_btn_size + spacing) * 2
        nudge_group = {
            self._mini_sync_minus,
            HorizontalSpan:new{ width = spacing },
            self._mini_sync_plus,
            HorizontalSpan:new{ width = spacing },
        }
    end

    -- Narration: the speed button, after the sync buttons in the slot TTS
    -- uses for its own speed button. Tap: next quick speed; hold: the dial.
    local speed_group = {}
    if self:_hasNarrationSpeed() then
        self._mini_speed = self:_newSpeedPill(Screen:scaleBySize(52),
            math.min(mini_btn_size, Screen:scaleBySize(28)), 13, true)
        center_max_width = center_max_width - self._mini_speed.width - spacing
        speed_group = {
            self._mini_speed,
            HorizontalSpan:new{ width = spacing },
        }
    end

    -- Volume controls.  These belong to audiobook and music
    -- playback; TTS reaches volume from its settings gear instead, so its
    -- mini bar stays uncluttered.
    local vol_group = {}
    if not self.tts_mode and self.on_volume then
        self._mini_vol_minus = miniIcon("volume_down", mini_btn_size, mini_btn_size,
            function() self:_applyVolume(-10) end)
        self._mini_vol_plus = miniIcon("volume_up", mini_btn_size, mini_btn_size,
            function() self:_applyVolume(10) end)
        center_max_width = center_max_width - (mini_btn_size + spacing) * 2
        vol_group = {
            self._mini_vol_minus,
            HorizontalSpan:new{ width = spacing },
            self._mini_vol_plus,
            HorizontalSpan:new{ width = spacing },
        }
    end

    -- Chapter list on the mini bar (overlay): avoids expanding the fullscreen
    -- player just to tap ☰, which was crashing on Boox.
    local chapter_group = {}
    if self.on_chapter_list then
        self._mini_chapters = miniIcon("playlist_play", mini_btn_size, mini_btn_size,
            function() self:onChapterList() end)
        center_max_width = center_max_width - mini_btn_size - spacing
        chapter_group = {
            self._mini_chapters,
            HorizontalSpan:new{ width = spacing },
        }
    end

    local skip_group = {}
    self._mini_back, self._mini_forward = nil, nil
    if self:_showMiniSkips() then
        self._mini_back = miniIcon("seek-back-" .. self:_cornerSkipSeconds("back"), mini_btn_size, mini_btn_size,
            function() self:onSkipBack(self:_cornerSkipSeconds("back")) end)
        self._mini_forward = miniIcon("seek-forward-" .. self:_cornerSkipSeconds("forward"), mini_btn_size, mini_btn_size,
            function() self:onSkipForward(self:_cornerSkipSeconds("forward")) end)
        center_max_width = math.max(0, center_max_width - (mini_btn_size + spacing) * 2)
        skip_group = { self._mini_back, self._mini_forward }
    end

    -- Create the centered title stack now that side buttons have reserved
    -- their full width, so the text cannot overlap the volume/sync buttons.
    -- TTS carries no time on the bar: read-along has no meaningful clock
    -- (there is no audio timeline, only sentences), so the line is dropped.
    self._mini_title = TextWidget:new{
        text = self:_miniTitleText(),
        face = Font:getFace("cfont", 13),
        max_width = center_max_width,
        truncate_left = false,
    }
    local mini_center
    if self.tts_mode then
        self._mini_time = nil
        mini_center = VerticalGroup:new{
            align = "center",
            self._mini_title,
        }
    else
        self._mini_time = TextWidget:new{
            text = self.current_time_str or "",
            face = Font:getFace("cfont", 11),
            max_width = center_max_width,
        }
        mini_center = VerticalGroup:new{
            align = "center",
            self._mini_title,
            self._mini_time,
        }
    end

    local mini_row = HorizontalGroup:new{
        align = "center",
        HorizontalSpan:new{ width = spacing },
        self._mini_play_pause,
        HorizontalSpan:new{ width = spacing },
        chapter_group[1] or HorizontalSpan:new{ width = 0 },
        chapter_group[2] or HorizontalSpan:new{ width = 0 },
        vol_group[1] or HorizontalSpan:new{ width = 0 },
        vol_group[2] or HorizontalSpan:new{ width = 0 },
        vol_group[3] or HorizontalSpan:new{ width = 0 },
        vol_group[4] or HorizontalSpan:new{ width = 0 },
        CenterContainer:new{
            dimen = Geom:new{ w = center_max_width, h = self._mini_height },
            self:_keepMiniCenter(mini_center),
        },
        nudge_group[1] or HorizontalSpan:new{ width = 0 },
        nudge_group[2] or HorizontalSpan:new{ width = 0 },
        nudge_group[3] or HorizontalSpan:new{ width = 0 },
        nudge_group[4] or HorizontalSpan:new{ width = 0 },
        speed_group[1] or HorizontalSpan:new{ width = 0 },
        speed_group[2] or HorizontalSpan:new{ width = 0 },
        HorizontalSpan:new{ width = spacing },
        refocus_group[1] or HorizontalSpan:new{ width = 0 },
        refocus_group[2] or HorizontalSpan:new{ width = 0 },
        self._mini_close,
        HorizontalSpan:new{ width = spacing },
    }
    for i = #skip_group, 1, -1 do
        table.insert(mini_row, 6, HorizontalSpan:new{ width = spacing })
        table.insert(mini_row, 6, skip_group[i])
    end
    self._mini_bar = FrameContainer:new{
        width = self.width,
        height = self._mini_height,
        background = self:_getThemeBackground(),
        bordersize = Size.border.thin,
        padding = 0,
        CenterContainer:new{
            dimen = Geom:new{ w = self.width, h = self._mini_height - Size.border.thin * 2 },
            mini_row,
        },
    }

    -- Optional large bar: replaces the widgets built above.
    if self.large_mini_bar then
        self:_buildLargeMiniBar()
    end

    if self.start_minimized and not self.tts_mode then
        -- Minified player: play/pause alone in a circle at the right, the
        -- other controls in one pill to its left, split by thin dividers
        -- (docs/menu-redesign/corner-player.md).
        local size = Screen:scaleBySize(30)
        local seg = Screen:scaleBySize(AudiobookPlayer.CORNER_SEGMENT_WIDTH)
        local bg = self:_getThemeBackground()
        self._corner_button = miniIcon(self._loading_text and "hourglass" or (self.is_playing and "pause" or "play_arrow"),
            size, size, nil, true, bg, AudiobookPlayer.CORNER_PLAY_ICON, math.floor(size / 2))
        self._corner_pad = Screen:scaleBySize(AudiobookPlayer.CORNER_PILL_PAD)
        self._corner_gap = Screen:scaleBySize(AudiobookPlayer.CORNER_GAP)
        -- The open button: a circle like play/pause (laid out only while
        -- the bottom player it opens is there, _cornerOpenWidth).
        self._corner_open_size = size
        if self._corner_open then self._corner_open:free() end
        self._corner_open = miniIcon("expand_less", size, size, nil, true, bg,
            AudiobookPlayer.CORNER_OPEN_ICON, math.floor(size / 2))
        if self._corner_pill then self._corner_pill:free() end
        self._corner_pill = FrameContainer:new{
            padding = 0, bordersize = Size.border.thin, radius = math.floor(size / 2),
            background = bg, width = size, height = size,
            HorizontalSpan:new{ width = 0 },
        }
        local inset = Screen:scaleBySize(AudiobookPlayer.CORNER_DIVIDER_INSET)
        self._corner_divider = LineWidget:new{
            dimen = Geom:new{ w = Size.line.thin or Size.border.thin, h = math.max(1, size - 2 * inset) },
            background = Blitbuffer.COLOR_DARK_GRAY,
        }
        self._corner_divider_inset = inset
        if self.on_skip_back and self.on_skip_forward then
            if self._corner_seek then self._corner_seek:free() end
            local back = miniIcon("seek-back-15", seg, size, nil, false, nil, 21)
            local forward = miniIcon("seek-forward-15", seg, size, nil, false, nil, 21)
            self._corner_seek = FrameContainer:new{
                padding = 0, bordersize = 0,
                HorizontalGroup:new{ allow_mirroring = false, back, forward },
            }
            self._corner_seek_width = seg * 2
            self:refreshCornerSkipIcons()
        end
        -- Leading Return to narration control. It is only laid out while the
        -- visible page differs from the narrated one (setReturnHint).
        if self.on_refocus then
            if self._corner_return then self._corner_return:free() end
            self._corner_return = miniIcon("my_location", seg, size, nil, false, nil, 21)
        end
        -- Speed label left of the skip pair. Laid out only while General
        -- settings > Corner player: Speed button is on (_cornerSpeedWidth).
        if self:_hasNarrationSpeed() then
            if self._corner_speed then self._corner_speed:free() end
            self._corner_speed = self:_newSpeedPill(Screen:scaleBySize(AudiobookPlayer.CORNER_SPEED_WIDTH), size,
                AudiobookPlayer.CORNER_SPEED_FONT, false, true)
        end
        self:_readCornerSpeedShown()
    end

    -- The bottom player (narration). It opens at start unless the corner
    -- player was chosen; without the corner (standalone playback, which
    -- used to open the full-screen player) it opens too.
    self:_buildTallBar()
    if self._tall == nil then self._tall = not self._tiny end
    if not self._tall_bar then self._tall = false end
    -- Always docked at the bottom: the book (or the file browser) stays in
    -- view and takes every gesture outside the player.
    self:_applyMinimizedGeometry()
    self:_updateMiniWidgets()

    -- TTS: seed the center line with the first context item.  The cycler
    -- itself starts in show(), once the widget is visible.
    if self.tts_mode then
        local lines = self:_ttsInfoLines()
        if #lines > 0 then
            self._tts_info_idx = 1
            if self._mini_title then
                self:_fitMiniTitle(lines[1])
            end
        end
    end
end

--- Bottom inset so the player can sit above KOReader's status/progress bar.
--- MediaSync also reflows page margins by this chrome height + mini bar so
--- book text never renders underneath the player.
function AudiobookPlayer:_statusBarInset()
    if not self:_shouldSitAboveFooter() then return 0 end
    local ui = self.ui_widget or (self.plugin and self.plugin.ui)
    local view = ui and ui.view
    if not view or not view.footer_visible or not view.footer then return 0 end
    local ok, h = pcall(function() return view.footer:getHeight() end)
    if ok and type(h) == "number" and h > 0 then return h end
    ok, h = pcall(function()
        local d = view.footer.dimen
        return d and d.h or 0
    end)
    if ok and type(h) == "number" and h > 0 then return h end
    -- Last resort: typical status+progress stack on PW11-class screens.
    return Screen:scaleBySize(36)
end

function AudiobookPlayer:_miniBarY()
    return self.height - self._mini_height - self:_statusBarInset()
end

--- The reader's status bar was shown or hidden: sit above it, or drop to
--- the very bottom. Without this the bar kept the place it was built in,
--- covering the status bar or leaving a gap under itself.
function AudiobookPlayer:_miniCornerActionIcon()
    if self.start_minimized and not self.tts_mode and not self._return_hint_active then
        return "expand_more"
    end
    return "my_location"
end

function AudiobookPlayer:_onMiniCornerAction()
    if self:_miniCornerActionIcon() == "expand_more" then
        self:_setTiny(true)
    else
        self:onRefocus()
    end
end

--- Switch between the minified player and the bottom player or classic bar.
--- Save the choice for Last used unless `no_save`.
function AudiobookPlayer:_setTiny(tiny, no_save)
    -- The bar opened from No player goes back to No player.
    if tiny and self._none_open then return self:_toNone() end
    if not self._corner_button or self._tiny == tiny then return end
    self:_changeForm(function()
        self._tiny = tiny
        if not tiny and self._tall_bar then self._tall = true end
        if not no_save then self.plugin:setSetting("corner_audio_player", tiny, true) end
    end)
end

--- Change the docked form (`change` sets _tiny/_tall), lay out again and
--- repaint the old and new rectangles together, once, in "ui".
function AudiobookPlayer:_changeForm(change)
    local previous = self.dimen:copy()
    local hud = self:_dropVolumeIndicator()
    if self._tall_bar then
        self._tall_bar:cancelHold(true)
        self._tall_bar._scrubbing, self._tall_bar._scrub_pct = nil, nil
    end
    change()
    self:_closeSyncOverlay()
    self:_applyMinimizedGeometry()
    self:_updateMiniWidgets()
    if not (self.visible and not self.suppressed) then return end
    -- No player's rectangle is empty: it adds nothing (stock combine would
    -- stretch the region to its corner).
    local region
    if previous.w == 0 or previous.h == 0 then
        region = self.dimen:copy()
    elseif self.dimen.w == 0 or self.dimen.h == 0 then
        region = previous
    else
        region = previous:combine(self.dimen)
    end
    if hud then region = region:combine(hud) end
    UIManager:setDirty("all", function() return "ui", region end)
end

-- ── The bottom player (playerbar.lua) ──────────────────────────────────────
-- The bottom player serves the book and the listening lock screen.
-- Text-to-speech uses its own controls. See the API in playerbar.lua.

function AudiobookPlayer:_buildTallBar()
    if self._tall_bar then
        self._tall_bar:free()
        self._tall_bar = nil
    end
    if self.tts_mode then return end
    local PlayerBar = AudiobookPlayer.speedModule("playerbar")
    if not (PlayerBar and PlayerBar.new) then return end
    local ok, bar = pcall(PlayerBar.new, PlayerBar, {
        player = self, width = self.width, lock_screen = self._lock_screen,
        dirty = function(mode, rect) self:_tallDirty(mode, rect) end,
    })
    if ok then
        self._tall_bar = bar
    else
        logger.warn("AudiobookPlayer: cannot build the player bar", bar)
    end
end

--- True while the bottom player is the form on screen.
function AudiobookPlayer:isExpanded()
    return (self._minimized and not self._none and not self._tiny and self._tall
        and self._tall_bar ~= nil) and true or false
end

--- True while the player is in the No player form (R79): nothing on screen.
function AudiobookPlayer:isNoPlayer()
    return self._none and true or false
end

--- Back to No player (from the bar it opened, or the setting changed).
function AudiobookPlayer:_toNone()
    if self._none then return true end
    if not self._corner_button then return false end
    self:_changeForm(function()
        self._none, self._none_open = true, nil
        self._tiny, self._tall = false, true
    end)
    return true
end

--- "Player opens as" changed while narration runs: show that form now.
--- `form`: "bottom", "minified" or "none" ("last" keeps the current form).
--- Narration in a book only, never on the listening lock screen. Nothing is saved.
function AudiobookPlayer:applyOpenForm(form)
    if self.tts_mode or not self._corner_button or self._lock_screen then return false end
    if form == "none" then return self:_toNone() end
    if form ~= "minified" and form ~= "bottom" then return false end
    local tiny = form == "minified"
    if not self._none and self._tiny == tiny and (tiny or self._tall) then
        self._none_open = nil
        return true
    end
    self:_changeForm(function()
        self._none, self._none_open = nil, nil
        self._tiny = tiny
        if not tiny then self._tall = self._tall_bar ~= nil end
    end)
    return true
end

function AudiobookPlayer:getTallBar()
    return self._tall_bar
end

--- The bottom player's screen rectangle while it shows, else nil.
function AudiobookPlayer:tallBarRect()
    return self:isExpanded() and self.dimen:copy() or nil
end

function AudiobookPlayer:_tallDirty(mode, rect)
    if not (self.visible and not self.suppressed and self:isExpanded()) then return end
    UIManager:setDirty(self, function() return mode, rect end)
end

--- Repaint one part of the bottom player (PlayerBar:refresh), here and in any
--- bar another screen attached (attachTallBar).
function AudiobookPlayer:_tallRefresh(part)
    if self:isExpanded() then self._tall_bar:refresh(part) end
    if self._tall_hosts then
        for bar in pairs(self._tall_hosts) do bar:refresh(part) end
    end
end

--- A PlayerBar another screen builds and shows for this player gets the
--- same part refreshes as the player's own bar.
function AudiobookPlayer:attachTallBar(bar)
    self._tall_hosts = self._tall_hosts or {}
    self._tall_hosts[bar] = true
end

function AudiobookPlayer:detachTallBar(bar)
    if self._tall_hosts then self._tall_hosts[bar] = nil end
end

--- Open the bottom player (from the minified player or the classic bar).
--- Without it (playerbar.lua missing) the minified player opens the classic bar.
function AudiobookPlayer:expand()
    if self:isExpanded() then return true end
    if self._none then
        -- No player: the bottom player on demand (the plugin menu's Open
        -- the player); its ⌄ and the corner's form go back to No player.
        -- Nothing is saved: the setting keeps No player.
        -- Its controls open unlocked: a lock set on the bar before it went
        -- (the setting changed, the listening lock screen's unlock) would leave the
        -- way to pause two steps away from a screen that showed nothing.
        if self._controls_locked then self:setControlsLocked(false) end
        self:_changeForm(function()
            self._none, self._none_open = nil, true
            self._tiny, self._tall = false, self._tall_bar ~= nil
        end)
        return true
    end
    if self._tiny then
        self:_setTiny(false, self._lock_screen)
    elseif self._tall_bar then
        self:_changeForm(function() self._tall = true end)
    else
        return false
    end
    return true
end

--- ⌄: back to the minified player, No player or the classic bar. Refused on
--- the listening lock screen, where the bar stays open.
function AudiobookPlayer:collapse()
    if self._lock_screen or not self:isExpanded() then return false end
    if self._none_open then
        self:_toNone()
    elseif self._corner_button then
        self:_setTiny(true)
    else
        self:_changeForm(function() self._tall = false end)
    end
    return true
end

--- Lock-screen mode (R75 12.3): the bar opens and stays open, without ⌄;
--- nothing else changes. Off puts back the form it had before, and the
--- corner setting is never saved by it.
function AudiobookPlayer:setLockScreenMode(on)
    on = on and true or false
    if (self._lock_screen or false) == on then return end
    if on then
        self._lock_form = { tiny = self._tiny, tall = self._tall,
            none = self._none, none_open = self._none_open }
    end
    local form = not on and self._lock_form or nil
    self._lock_screen = on
    if self._tall_bar then self._tall_bar:setLockScreenMode(on) end
    self:_changeForm(function()
        if on then
            -- No player too: the listening lock screen always shows the bottom player.
            self._tiny, self._tall = false, true
            self._none, self._none_open = nil, nil
        elseif form then
            self._tiny, self._tall = form.tiny, form.tall
            self._none, self._none_open = form.none, form.none_open
        end
    end)
    if not on then self._lock_form = nil end
end

function AudiobookPlayer:isLockScreenMode()
    return self._lock_screen and true or false
end

--- The Lock chip: only the bar's controls lock; the page buttons and the
--- speaker's buttons keep working. on_controls_lock(locked) is told.
function AudiobookPlayer:setControlsLocked(on)
    on = on and true or false
    if (self._controls_locked or false) == on then return end
    self._controls_locked = on
    if self._tall_bar then
        self._tall_bar:cancelHold(true)
        self._tall_bar._scrubbing, self._tall_bar._scrub_pct = nil, nil
    end
    self:_tallRefresh("all")
    if self.on_controls_lock then
        local ok, err = pcall(self.on_controls_lock, on)
        if not ok then logger.warn("AudiobookPlayer: on_controls_lock failed", err) end
    end
end

function AudiobookPlayer:isControlsLocked()
    return self._controls_locked and true or false
end

function AudiobookPlayer:onFooterChanged()
    if not (self.visible and self._minimized) then return end
    if self._none then return self:_applyMinimizedGeometry() end
    local old = self.dimen:copy()
    self:_applyMinimizedGeometry()
    if old.y == self.dimen.y then return end
    local region = old:combine(self.dimen)
    UIManager:setDirty("all", function() return "ui", region end)
end

function AudiobookPlayer:refreshCornerOpacity()
    -- UIManager repaints the page under translucent top-level widgets before blending.
    local percent = self._tiny and self._minimized and self.plugin:getSetting("corner_player_opacity", 40)
    self.alpha = percent and math.max(10, math.min(100, tonumber(percent) or 40)) / 100 or nil
end

function AudiobookPlayer:_cornerSkipSeconds(direction)
    return self.plugin:getSetting("corner_skip_" .. direction, 15) == 30 and 30 or 15
end

function AudiobookPlayer:refreshCornerSkipIcons()
    if self._mini_back then self._mini_back:setSymbol("seek-back-" .. self:_cornerSkipSeconds("back")) end
    if self._mini_forward then self._mini_forward:setSymbol("seek-forward-" .. self:_cornerSkipSeconds("forward")) end
    if not self._corner_seek then return end
    local icons = self._corner_seek[1]
    icons[1]:setSymbol("seek-back-" .. self:_cornerSkipSeconds("back"))
    icons[2]:setSymbol("seek-forward-" .. self:_cornerSkipSeconds("forward"))
end

function AudiobookPlayer:_cornerButtonX()
    return self.dimen.x + self.dimen.w - self._corner_button.width
end

--- Width of the leading Return to narration segment in the corner pill; 0
--- while the visible page shows the narration.
function AudiobookPlayer:_cornerReturnWidth()
    if not (self._tiny and self._return_hint_active and self._corner_return) then return 0 end
    return self._corner_return.width
end

--- Width of the corner pill's speed segment; 0 while the setting hides it.
function AudiobookPlayer:_cornerSpeedWidth()
    if not (self._tiny and self._corner_speed and self._corner_speed_shown) then return 0 end
    return self._corner_speed.width
end

--- Width of the up-chevron button. Zero when the bottom player is unavailable.
function AudiobookPlayer:_cornerOpenWidth()
    if not (self._tiny and self._tall_bar and self._corner_open_size) then return 0 end
    return self._corner_open_size
end

--- The minified player's layout, in pixels from its left edge: the up-chevron
--- button's width (its bubble starts at 0), the pill's x, its segments in
--- order (return, speed, back, forward; each only when shown, x from the
--- corner's left edge), the pill's width (0 without segments) and the
--- play/pause circle's x. The pill's end padding belongs to its first and
--- last segments for taps.
function AudiobookPlayer:_cornerLayout()
    local pad = self._corner_pad or 0
    local open_w = self:_cornerOpenWidth()
    local pill_x = open_w > 0 and open_w + (self._corner_gap or 0) or 0
    local segs, x = {}, pill_x + pad
    local function add(id, w)
        segs[#segs + 1] = { id = id, x = x, w = w }
        x = x + w
    end
    local ret_w = self:_cornerReturnWidth()
    if ret_w > 0 then add("return", ret_w) end
    local speed_w = self:_cornerSpeedWidth()
    if speed_w > 0 then add("speed", speed_w) end
    if self._corner_seek then
        local half = math.floor(self._corner_seek_width / 2)
        add("back", half)
        add("forward", self._corner_seek_width - half)
    end
    local pill_w = #segs > 0 and x + pad - pill_x or 0
    local play_x = pill_w > 0 and pill_x + pill_w + (self._corner_gap or 0) or pill_x
    return { segs = segs, open_w = open_w, pill_x = pill_x, pill_w = pill_w, play_x = play_x,
        w = play_x + self._corner_button.width }
end

--- The corner control at screen x: "open", "return", "speed", "back",
--- "forward", "play", or nil for a gap between them.
function AudiobookPlayer:_cornerHit(x)
    local layout = self:_cornerLayout()
    local off = x - self.dimen.x
    if off >= layout.play_x then return "play" end
    if layout.open_w > 0 and off < layout.open_w then return "open" end
    if off < layout.pill_x or off >= layout.pill_x + layout.pill_w then return nil end
    local segs = layout.segs
    for i, seg in ipairs(segs) do
        if off < seg.x + seg.w or i == #segs then return seg.id end
    end
end

function AudiobookPlayer:_readCornerSpeedShown()
    local SpeedPrefs = self._corner_speed and AudiobookPlayer.speedModule("speedprefs")
    self._corner_speed_shown = SpeedPrefs and SpeedPrefs.cornerShown(self.plugin) and true or false
end

--- Screen rectangle of the corner speed segment; nil while it is hidden.
function AudiobookPlayer:_cornerSpeedRect()
    if self:_cornerSpeedWidth() == 0 then return nil end
    for _i, seg in ipairs(self:_cornerLayout().segs) do
        if seg.id == "speed" then
            return Geom:new{
                x = self.dimen.x + seg.x, y = self.dimen.y,
                w = seg.w, h = self._corner_speed.height,
            }
        end
    end
end

--- General settings > Corner player: Speed button changed: lay the corner
--- out again at once. The group grows or shrinks leftward; play/pause and
--- the skip pair keep their coordinates.
function AudiobookPlayer:refreshCornerSpeed()
    local was = self._corner_speed_shown
    self:_readCornerSpeedShown()
    if was == self._corner_speed_shown or not (self._tiny and self._minimized) then return end
    local old = self.dimen:copy()
    self:_applyMinimizedGeometry()
    if self.visible and not self.suppressed then
        local region = old:combine(self.dimen)
        UIManager:setDirty("all", function() return "ui", region end)
    end
end

function AudiobookPlayer:_applyMinimizedGeometry()
    self._minimized = true
    self.covers_fullscreen = false
    if self._none then
        -- No player: an empty rectangle at the bottom right (the volume
        -- indicator sits just above it, as above the corner).
        self.covers_footer = false
        self.alpha = nil
        self.dimen.w, self.dimen.h = 0, 0
        self.dimen.x, self.dimen.y = self.width, self.height - self:_statusBarInset()
        return
    end
    self.covers_footer = not self._tiny and not self:_shouldSitAboveFooter()
    local tall = not self._tiny and self._tall and self._tall_bar
    local w = self._tiny and self:_cornerLayout().w or self.width
    local h = self._tiny and self._corner_button.height
        or (tall and self._tall_bar:getSize().h) or self._mini_height
    self.dimen.w, self.dimen.h = w, h
    self:refreshCornerOpacity()
    local inset = self._tiny and Screen:scaleBySize(6) or 0
    self.dimen.x, self.dimen.y = self.width - w - inset, self.height - self:_statusBarInset() - h - inset
    -- The bar hit-tests by the rectangle it was painted at; give it this one
    -- now so a tap before the first paint finds it.
    if tall then self._tall_bar.dimen = self.dimen:copy() end
end

-- Callback handlers
function AudiobookPlayer:onPlayPause()
    -- A speed still waiting applies without an extra pipeline restart:
    -- before a resume, so playback restarts at it; after a pause, when the
    -- engine only stores it for the resume.
    if self._pending_speed and not self.is_playing then self:flushSpeed() end
    if self.on_play_pause then self.on_play_pause() end
    if self._pending_speed then self:flushSpeed() end
end

function AudiobookPlayer:onSkipBack(seconds)
    if self.on_skip_back then self.on_skip_back(seconds) end
end

function AudiobookPlayer:onSkipForward(seconds)
    if self.on_skip_forward then self.on_skip_forward(seconds) end
end

function AudiobookPlayer:onPrevChapter()
    if self.on_prev_chapter then self.on_prev_chapter() end
end

function AudiobookPlayer:onNextChapter()
    if self.on_next_chapter then self.on_next_chapter() end
end

function AudiobookPlayer:onClose()
    if self.on_close then self.on_close() end
    -- Playback has stopped: a speed still waiting is only saved for the
    -- next start (usually already done when the close hid this bar).
    if self._pending_speed then self:flushSpeed() end
end

--- Older callers' name for ⌄ (there is no full-screen player to leave).
function AudiobookPlayer:onMinimize()
    self:collapse()
    if self.on_minimize then self.on_minimize() end
end

--- The classic bar's title or clock: open the bottom player (it replaced the
--- full-screen player). Text-to-speech has none.
function AudiobookPlayer:_restore()
    if self.tts_mode then return end
    self:expand()
end

function AudiobookPlayer:onChapterList(opts)
    if not self.on_chapter_list then return end
    local cb = self.on_chapter_list
    -- Opened on the next tick, after the tap's own refresh.
    if self._chapter_list_action then UIManager:unschedule(self._chapter_list_action) end
    self._chapter_list_action = function()
        self._chapter_list_action = nil
        if not UIManager:isWidgetShown(self) then return end
        local ok, err = pcall(cb, opts)
        if not ok then
            logger.err("AudiobookPlayer: chapter list failed:", err)
            local DL = package.loaded["audiobook_debuglog"]
            if DL and DL.log then
                pcall(DL.log, DL, "player: onChapterList failed:", tostring(err))
            end
            UIManager:show(require("ui/widget/infomessage"):new{
                text = _("Could not open chapter list.") .. "\n" .. tostring(err),
                timeout = 6,
            })
        end
    end
    UIManager:scheduleIn(0.25, self._chapter_list_action)
end

function AudiobookPlayer:onShuffle()
    if self.on_shuffle then self.on_shuffle() end
end

function AudiobookPlayer:onLoop()
    if self.on_loop then self.on_loop() end
end

function AudiobookPlayer:onFixAudio()
    if self.on_fix_audio then self.on_fix_audio() end
end

function AudiobookPlayer:onSeek(pct)
    if self.on_seek then self.on_seek(pct) end
end

function AudiobookPlayer:onSpeed()
    -- Narration: the Playback speed sheet. Text-to-speech keeps the dialog
    -- below, which narration also falls back to if the dial cannot load.
    if not self.tts_mode then
        if self:_openSpeedDial() then return end
        self:flushSpeed()
    end
    local ButtonDialog = require("ui/widget/buttondialog")
    local min_speed = self.tts_mode and 0.25 or 0.5
    local max_speed = self.tts_mode and 2.0 or 3.0
    local presets = { 0.8, 1.0, 1.25, 1.5, 2.0 }
    local player = self
    local current = self.playback_speed or 1.0

    local function closeDialog()
        if player._speed_dialog then
            UIManager:close(player._speed_dialog)
            player._speed_dialog = nil
        end
    end

    local function refreshDialog()
        local dialog = player._speed_dialog
        if not dialog then return end
        local value = dialog:getButtonById("speed_value")
        if value then value:setText(player:_speedText(), value.width) end
        local slower_10 = dialog:getButtonById("speed_slower_10")
        if slower_10 then
            slower_10:enableDisable(current >= min_speed + 0.1 - 0.001)
        end
        local slower_05 = dialog:getButtonById("speed_slower_05")
        if slower_05 then
            slower_05:enableDisable(current >= min_speed + 0.05 - 0.001)
        end
        local faster_05 = dialog:getButtonById("speed_faster_05")
        if faster_05 then
            faster_05:enableDisable(current <= max_speed - 0.05 + 0.001)
        end
        local faster_10 = dialog:getButtonById("speed_faster_10")
        if faster_10 then
            faster_10:enableDisable(current <= max_speed - 0.1 + 0.001)
        end
        for _, preset in ipairs(presets) do
            local button = dialog:getButtonById("speed_preset_" .. tostring(preset))
            if button then
                local text = (math.abs(current - preset) < 0.01 and "✓ " or "")
                    .. string.format("%g×", preset)
                button:setText(text, button.width)
            end
        end
        UIManager:setDirty(dialog, "ui")
    end

    local function applySpeed(speed, keep_open)
        speed = math.max(min_speed, math.min(max_speed,
            tonumber(speed) or 1.0))
        speed = math.floor(speed * 100 + 0.5) / 100
        if not keep_open then closeDialog() end
        current = speed
        if player.on_speed then player.on_speed(speed) end
        if keep_open then refreshDialog() end
    end

    local function adjustSpeed(delta)
        applySpeed(current + delta, true)
    end

    local preset_buttons = {}
    for _, speed in ipairs(presets) do
        local preset_speed = speed
        table.insert(preset_buttons, {
            id = "speed_preset_" .. tostring(preset_speed),
            text = (math.abs(current - preset_speed) < 0.01 and "✓ " or "")
                .. string.format("%g×", preset_speed),
            callback = function() applySpeed(preset_speed, false) end,
        })
    end

    self._speed_dialog = ButtonDialog:new{
        title = _("Playback speed"),
        _plugin_chrome = not self.tts_mode,
        tap_close_callback = function() player._speed_dialog = nil end,
        buttons = {
            {
                {
                    id = "speed_slower_10",
                    text = "− 0.1",
                    enabled = current >= min_speed + 0.1 - 0.001,
                    callback = function()
                        adjustSpeed(-0.1)
                    end,
                },
                {
                    id = "speed_slower_05",
                    text = "− 0.05",
                    enabled = current >= min_speed + 0.05 - 0.001,
                    callback = function()
                        adjustSpeed(-0.05)
                    end,
                },
                { id = "speed_value", text = self:_speedText(), enabled = false },
                {
                    id = "speed_faster_05",
                    text = "+ 0.05",
                    enabled = current <= max_speed - 0.05 + 0.001,
                    callback = function()
                        adjustSpeed(0.05)
                    end,
                },
                {
                    id = "speed_faster_10",
                    text = "+ 0.1",
                    enabled = current <= max_speed - 0.1 + 0.001,
                    callback = function()
                        adjustSpeed(0.1)
                    end,
                },
            },
            preset_buttons,
            {
                {
                    text = _("Close"),
                    callback = closeDialog,
                },
            },
        },
    }
    self._speed_dialog._plugin_chrome = true
    UIManager:show(self._speed_dialog)
end

function AudiobookPlayer:onTtsSettings()
    if self.on_tts_settings then self.on_tts_settings() end
end

-- ── Narration speed: button, dial and delayed apply ─────────────────
-- requestSpeed shows a speed at once and applies it SPEED_APPLY_DELAY
-- after the last change, through on_speed (MediaSync:setSpeed, the same
-- path as every other speed change). A speed still waiting is applied,
-- never dropped, when playback pauses or resumes from this bar (around the
-- play/pause call, so the engine restarts at most once), when ✕ stops
-- playback, and when this bar closes (stop, end of book, book change,
-- exit, rotation); with playback stopped the engine only saves it for the
-- next start. A speed set elsewhere in the meantime (updateSpeed) replaces
-- it. No timer outlives the bar.

--- Narration bars carry the speed button: they apply a speed through
--- on_speed and the quick speeds are available.
function AudiobookPlayer:_hasNarrationSpeed()
    return not self.tts_mode and self.on_speed ~= nil
        and AudiobookPlayer.speedModule("speedprefs") ~= nil
end

--- unframed: a bare label, a segment of the corner pill (which paints the
--- frame and background around it).
function AudiobookPlayer:_newSpeedPill(width, height, font_size, round, unframed)
    return SpeedPill:new{
        width = width, height = height, font_size = font_size,
        text = self:_speedText(),
        bordersize = unframed and 0 or Size.border.thin,
        radius = not unframed and (round and math.floor(height / 2) or Screen:scaleBySize(6)) or nil,
        background = not unframed and self:_getThemeBackground() or nil,
        pending = self._pending_speed ~= nil,
    }
end

--- A speed on this bar's scale: 0.05 steps within 0.5–3× for narration,
--- 0.01 within 0.25–2× for text-to-speech.
function AudiobookPlayer:_snapSpeed(v)
    v = tonumber(v)
    if not v or v ~= v then return nil end
    if self.tts_mode then
        return math.floor(math.max(0.25, math.min(2.0, v)) * 100 + 0.5) / 100
    end
    local SpeedPrefs = AudiobookPlayer.speedModule("speedprefs")
    if SpeedPrefs then return SpeedPrefs.snap(v) end
    return math.floor(math.max(0.5, math.min(3.0, v)) * 100 + 0.5) / 100
end

function AudiobookPlayer:requestSpeed(v)
    v = self:_snapSpeed(v)
    if not v then return end
    local current = self.playback_speed or 1.0
    if not self._pending_speed then
        if math.abs(v - current) < 0.001 then return end
        self._applied_speed = current
    elseif math.abs(v - (self._applied_speed or current)) < 0.001 then
        -- Stepped back to the speed playing now: nothing to restart.
        self:cancelPendingSpeed()
        return
    end
    self._pending_speed = v
    self.playback_speed = v
    self:_showSpeed()
    if self._speed_timer then UIManager:unschedule(self._speed_timer) end
    self._speed_timer = function()
        self._speed_timer = nil
        self:flushSpeed()
    end
    UIManager:scheduleIn(SPEED_APPLY_DELAY, self._speed_timer)
end

--- Apply a speed still waiting now. Returns true when there was one.
function AudiobookPlayer:flushSpeed()
    if self._speed_timer then
        UIManager:unschedule(self._speed_timer)
        self._speed_timer = nil
    end
    local v = self._pending_speed
    if not v then return false end
    self._pending_speed = nil
    self._speed_updated = false
    if self.on_speed then
        local ok, err = pcall(self.on_speed, v)
        if not ok then logger.warn("AudiobookPlayer: speed change failed:", err) end
    end
    -- on_speed normally comes back through updateSpeed, which redraws.
    if not self._speed_updated then
        self._applied_speed = v
        self:_showSpeed()
    end
    return true
end

--- Drop a speed still waiting; the label goes back to the speed in effect.
function AudiobookPlayer:cancelPendingSpeed()
    if self._speed_timer then
        UIManager:unschedule(self._speed_timer)
        self._speed_timer = nil
    end
    if not self._pending_speed then return false end
    self._pending_speed = nil
    self.playback_speed = self._applied_speed or self.playback_speed
    self:_showSpeed()
    return true
end

--- Tap on a narration speed button: the next faster quick speed, wrapping
--- to the slowest. A double tap steps twice; negative steps go slower
--- (wrapping to the fastest).
function AudiobookPlayer:_onSpeedTap(steps)
    local SpeedPrefs = AudiobookPlayer.speedModule("speedprefs")
    if not SpeedPrefs then return end
    steps = steps or 1
    local step = steps < 0 and (SpeedPrefs.prevQuick or SpeedPrefs.nextQuick) or SpeedPrefs.nextQuick
    local v = self.playback_speed or 1.0
    for _i = 1, math.abs(steps) do
        v = step(self.plugin, v)
    end
    self:requestSpeed(v)
end

--- Hold on a narration speed button (or onSpeed): the Playback speed sheet.
-- @return true when the sheet is open
function AudiobookPlayer:_openSpeedDial()
    if self._speed_dial then return true end
    local SpeedDial = AudiobookPlayer.speedModule("speeddial")
    if not (SpeedDial and SpeedDial.new) then return false end
    local player = self
    local dial
    local ok, err = pcall(function()
        dial = SpeedDial:new{
            store = player.plugin,
            speed = player.playback_speed or 1.0,
            on_change = function(v) player:requestSpeed(v) end,
            on_close = function()
                if player._speed_dial == dial then player._speed_dial = nil end
            end,
            time_left_func = function(speed) return player:_timeLeftAt(speed) end,
            -- Above the docked player (minified player, classic bar or bottom player).
            bottom = function()
                if player._minimized then return player.dimen.y end
            end,
        }
    end)
    if not ok or not dial then
        logger.warn("AudiobookPlayer: speed dial failed:", err)
        return false
    end
    self._speed_dial = dial
    return true
end

--- Seconds left at `speed` of what the bar's clock covers, and what that is:
--- "chapter" (read-along) or "book" (a single audio file). nil while the
--- length is unknown, and for one part of a book split into several files.
function AudiobookPlayer:_timeLeftAt(speed)
    local pos, dur = tonumber(self._clock_pos), tonumber(self._clock_dur)
    local scope = self._clock_scope
    speed = tonumber(speed) or self.playback_speed or 1.0
    if not (scope == "chapter" or scope == "book") then return nil end
    if not (pos and dur and dur > 0 and pos <= dur and speed > 0) then return nil end
    return (dur - pos) / speed, scope
end

--- The time-left line for the panel's Playback speed page, worded as the
--- dial's; nil when the length is unknown.
function AudiobookPlayer:speedTimeLeftText(speed)
    local SpeedDial = AudiobookPlayer.speedModule("speeddial")
    if not (SpeedDial and SpeedDial.timeLeftLine) then return nil end
    local player = self
    return SpeedDial.timeLeftLine(tonumber(speed) or self.playback_speed or 1.0,
        function(v) return player:_timeLeftAt(v) end)
end

--- Put the current speed and its waiting state on every speed control, and
--- redraw only the visible button.
function AudiobookPlayer:_showSpeed()
    local text = self:_speedText()
    local pending = self._pending_speed ~= nil
    for _i, b in pairs{ self._mini_speed, self._corner_speed } do
        b:setText(text, b.width)
        if b.setPending then b:setPending(pending) end
    end
    -- An open dial follows a speed set elsewhere (no-op for its own).
    if self._speed_dial and self._speed_dial.setSpeed then
        pcall(self._speed_dial.setSpeed, self._speed_dial, self.playback_speed)
    end
    self:_refreshSpeedButton()
end

function AudiobookPlayer:_refreshSpeedButton()
    if self._quiet_speed or not self.visible or self.suppressed then return end
    if self._minimized and self.tts_mode then
        -- Text-to-speech bar: as before, its whole bar.
        UIManager:setDirty(self, function() return "ui", self.dimen end)
        return
    end
    if self:isExpanded() then
        self:_tallRefresh("speed")
        return
    end
    local region
    if self._minimized and self._tiny then
        region = self:_cornerSpeedRect()
    elseif self._minimized then
        region = self._mini_speed and self._mini_speed.dimen
    end
    if region and region.w and region.w > 0 then
        self:_dirtyChrome(Geom:new{ x = region.x, y = region.y, w = region.w, h = region.h })
    end
end

-- UI update helpers
function AudiobookPlayer:_updateMiniPlayIcon()
    local symbol = self.is_playing and "pause" or "play_arrow"
    if self._mini_play_pause then self._mini_play_pause:setSymbol(symbol) end
    if self._corner_button then self._corner_button:setSymbol(self._loading_text and "hourglass" or symbol) end
end

function AudiobookPlayer:setPlaying(is_playing)
    -- Always push the icon/text even when the boolean is unchanged: on Boox
    -- the mini-bar dirty region sometimes misses the first toggle.
    local changed = self.is_playing ~= (is_playing and true or false)
    self.is_playing = is_playing and true or false
    self:_updateMiniPlayIcon()
    -- The bottom player: only its play pill.
    if changed then self:_tallRefresh("play") end
    if self:isExpanded() then return end
    if self._tiny and self._minimized then
        if changed then
            -- Both Material transport glyphs fit inside the central 16/24 of
            -- their SVG. Leave their fixed frame and background off the panel
            -- refresh; allow one pixel on each side for antialiasing.
            local size = self._corner_button.image_size
            local inset = math.max(0, math.floor(size / 6) - 1)
            local side = size - inset * 2
            self:_dirtyChrome(Geom:new{
                x = self:_cornerButtonX() + math.floor((self._corner_button.width - size) / 2) + inset,
                y = self.dimen.y + math.floor((self.dimen.h - size) / 2) + inset,
                w = side, h = side,
            })
        end
    elseif self._minimized then
        self:_dirtyChrome(self._mini_play_pause and self._mini_play_pause.dimen)
    end
end

--- Refresh a rectangle. Never fall back to the whole mini bar for a clock
--- tick: that full-bar repaint every second is what made e-ink flash the
--- entire chrome (and ghost a second bar over KOReader's footer).
function AudiobookPlayer:_dirtyChrome(region)
    -- No player: nothing on screen to refresh.
    if self._none then return end
    local mode = self:_isEink() and not (self.alpha and self.alpha < 1) and "fast" or "ui"
    if not (region and region.w and region.h and region.w > 0 and region.h > 0) then
        if self._minimized then
            region = self:_miniTimeDirtyRegion()
        else
            UIManager:setDirty(self, mode)
            return
        end
    end
    UIManager:setDirty(self, function()
        return mode, region
    end)
end

--- Tight screen rect around the elapsed/total label (the only 1 Hz change).
function AudiobookPlayer:_miniTimeDirtyRegion()
    local t = self._mini_time
    if t and t.dimen and t.dimen.w and t.dimen.w > 0 then
        local d = t.dimen
        local pad = 2
        -- Large bar: the clock's row across the whole centre box, so a
        -- longer time is never clipped to the previous text's width.
        local box = self.large_mini_bar and self._mini_center_box
            and self._mini_center_box.dimen
        if box and box.w and box.w > 0 and box.x then
            return Geom:new{
                x = math.max(0, box.x),
                y = math.max(0, d.y - pad),
                w = box.w,
                h = d.h + pad * 2,
            }
        end
        return Geom:new{
            x = math.max(0, d.x - pad),
            y = math.max(0, d.y - pad),
            w = d.w + pad * 2,
            h = d.h + pad * 2,
        }
    end
    local y = self:_miniBarY()
    local h = math.max(12, math.floor(self._mini_height * 0.42))
    local w = math.min(Screen:scaleBySize(180), self.width)
    return Geom:new{
        x = math.floor((self.width - w) / 2),
        y = y + self._mini_height - h - 2,
        w = w,
        h = h,
    }
end

--- Fern's in-book loading bar (R72, package.loaded.fern_loading_bar) follows
--- the loading line: determinate from `current` / `total` (or the line's own
--- "12 / 73"), else sliding; it leaves with the line. Absent: nothing.
function AudiobookPlayer:_syncLoadingBar(text, current, total)
    local bar = package.loaded.fern_loading_bar
    if type(bar) ~= "table" then return end
    if text == nil then
        pcall(bar.stop, "audiobook")
        return
    end
    current, total = tonumber(current), tonumber(total)
    if not (current and total) then
        local c, t = tostring(text):match("(%d+)%s*/%s*(%d+)")
        current, total = tonumber(c), tonumber(t)
    end
    local value = current and total and total > 0 and current / total or nil
    pcall(bar.set, "audiobook", value)
end

--- Show a loading line (e.g. "Loading 12 / 73") where the clock sits, so
--- the book stays readable while the audiobook loads. nil clears it.
--- `current`, `total` (optional): how far the load is, for the loading bar.
function AudiobookPlayer:setLoadingText(text, current, total)
    self:_syncLoadingBar(text, current, total)
    -- Kept so a rebuild (rotation) can put the loading bar back (R72).
    self._loading_current, self._loading_total = current, total
    if text == self._loading_text then return end
    local loading_changed = (self._loading_text ~= nil) ~= (text ~= nil)
    self._loading_text = text
    self.current_time_str = text or ""
    -- The bottom player: the loading line in the progress row, the hourglass
    -- in the play pill when loading starts or ends.
    self:_tallRefresh("loading")
    if loading_changed then self:_tallRefresh("play") end
    if self:isExpanded() then
        if self._mini_time then self:_fitMiniTime(self.current_time_str) end
        self:_updateMiniPlayIcon()
        return
    end
    if self._mini_time then
        -- The loading line is wider than the clock it replaces: fit it with
        -- the same helper so the large bar shrinks it instead of clipping.
        self:_fitMiniTime(self.current_time_str)
    else
        self:_miniTextChanged()
    end
    if loading_changed then self:_updateMiniPlayIcon() end
    if self._tiny and self._minimized then
        if loading_changed then
            local size = self._corner_button.image_size
            self:_dirtyChrome(Geom:new{
                x = self:_cornerButtonX() + math.floor((self._corner_button.width - size) / 2),
                y = self.dimen.y + math.floor((self.dimen.h - size) / 2),
                w = size, h = size,
            })
        end
        return
    end
    -- The text changes width: repaint the whole bar, not the old clock rect.
    if self._none then return end
    UIManager:setDirty(self, self:_isEink() and "fast" or "ui")
end

--- @param scope string|nil  what current/total cover, for the Playback speed sheet's
---   time left: "chapter" (read-along), "book" (one audio file), nil (one
---   part of several: no time left is shown)
function AudiobookPlayer:updateTimeDisplay(current_sec, total_sec, force, scope)
    -- Pollers must not overwrite the loading line with 0:00 / 0:00.
    if self._loading_text then return end
    -- Kept for the Playback speed sheet's time left (_timeLeftAt).
    self._clock_pos, self._clock_dur, self._clock_scope = current_sec, total_sec, scope
    local text = self:_clockText()
    if text == self.current_time_str and not force then return end
    self.current_time_str = text
    if self._mini_time then
        self:_fitMiniTime(text)
    end
    -- The bottom player: only its two clock labels.
    self:_tallRefresh("time")
    if self:isExpanded() then return end
    if self._tiny and self._minimized then return end
    if self._minimized then
        self:_dirtyChrome(self:_miniTimeDirtyRegion())
    end
end

--- The chapter's elapsed and length when the clock can show them: a clock
--- over the whole file ("book" scope or a single part) with the current
--- chapter's bounds around the position. Read-along's clock is already the
--- chapter's. nil otherwise.
function AudiobookPlayer:_chapterClock()
    if self._clock_scope == "chapter" then return nil end
    local start, stop = tonumber(self._current_chapter_start) or 0, tonumber(self._current_chapter_end) or 0
    local pos = tonumber(self._clock_pos)
    if not pos or stop <= start or pos < start or pos > stop + 1 then return nil end
    return math.max(0, pos - start), stop - start
end

--- "elapsed / total" in the chosen scope (the book's when the chapter's
--- can't be shown).
function AudiobookPlayer:_clockText()
    local pos, dur = tonumber(self._clock_pos) or 0, tonumber(self._clock_dur) or 0
    if self._time_display_mode == "chapter" then
        local cpos, cdur = self:_chapterClock()
        if cpos then pos, dur = cpos, cdur end
    end
    return self:_formatTime(pos) .. " / " .. self:_formatTime(dur)
end

--- A tap on the bottom player's times: switch between the book's and the
--- chapter's elapsed and total, where the chapter's can be shown. Only the
--- two labels repaint ("ui"). Returns true when it switched.
function AudiobookPlayer:toggleTimeDisplay()
    if self._loading_text or not self._clock_pos then return false end
    if not self:_chapterClock() then return false end
    self._time_display_mode = self._time_display_mode == "chapter" and "book" or "chapter"
    local text = self:_clockText()
    if text == self.current_time_str then return true end
    self.current_time_str = text
    if self._mini_time then self:_fitMiniTime(text) end
    if self:isExpanded() then self._tall_bar:refresh("time", "ui") end
    if self._tall_hosts then
        for bar in pairs(self._tall_hosts) do bar:refresh("time", "ui") end
    end
    return true
end

function AudiobookPlayer:updateProgress(progress, force)
    progress = tonumber(progress) or 0
    -- Poller updates wait while the reader drags the bottom player's progress pill.
    local bar = self._tall_bar
    if bar and bar._scrubbing then return end
    if progress == self.progress and not force then return end
    local old = self.progress
    self.progress = progress
    -- The small bars have no progress pill (the clock shows it). The
    -- bottom player repaints its pill only when the fill moves by a pixel.
    if bar and not force and bar:fillWidth(old) == bar:fillWidth(progress) then return end
    self:_tallRefresh("progress")
end

function AudiobookPlayer:updateChapterTitle(title)
    if title and title ~= self.chapter_title then
        self.chapter_title = title
        -- Mini bar prefers chapter_title for read-aloud (see _updateMiniWidgets).
        if self._mini_title then
            self:_updateMiniWidgets()
        end
        -- The bottom player: its title row (the title and "n of m").
        self:_tallRefresh("title")
        if self:isExpanded() then return end
        if self._tiny and self._minimized then return end
        if self._minimized then
            self:_dirtyChrome(self._mini_title and self._mini_title.dimen
                or self:_miniTimeDirtyRegion())
        end
    end
end

function AudiobookPlayer:_formatSleepTimerText(remaining_seconds, active)
    if not active or remaining_seconds <= 0 then
        return "⏲"
    end
    return "⏲✓"
end

function AudiobookPlayer:_formatSleepTimerRemaining(remaining_seconds)
    local m = math.floor(remaining_seconds / 60)
    local s = remaining_seconds % 60
    if m >= 60 then
        local h = math.floor(m / 60)
        m = m % 60
        return T(_("%1 h %2 min %3 s"), h, m, s)
    end
    return T(_("%1 min %2 s"), m, s)
end

function AudiobookPlayer:updateSleepTimer(remaining_seconds, active)
    self._sleep_timer_remaining = remaining_seconds or 0
    local was_active = self._sleep_timer_active
    self._sleep_timer_active = active and self._sleep_timer_remaining > 0 or false
    -- The bottom player's sleep chip shows whole minutes left: repaint it when
    -- the shown minute (or the running state) changes, not every tick.
    local shown = self._sleep_timer_active and math.max(1, math.ceil(self._sleep_timer_remaining / 60)) or false
    if shown == self._sleep_shown and self._sleep_timer_active == was_active then return end
    self._sleep_shown = shown
    self:_tallRefresh("sleep")
end

-- R18 U1: with Fern's shared Undo installed, a tap on the running timer
-- stops it at once and the Undo puts it back with the same end time; the
-- Undo's text carries the time left, which the button doesn't show.
-- Without the Undo the question below stays (audio-dialogs.md).
function AudiobookPlayer:_stopSleepTimerWithUndo()
    local Undo = package.loaded.kobo_undo
    local plugin = self.plugin
    if not (Undo and Undo.show and plugin and plugin._resumeSleepTimer and plugin._sleep_timer_end) then
        return false
    end
    local end_time = plugin._sleep_timer_end
    local remaining = math.max(0, end_time - os.time())
    if self.on_sleep_timer_cancel then self.on_sleep_timer_cancel() end
    self:updateSleepTimer(0, false)
    local d = self.dimen
    local Screen = require("device").screen
    Undo.show{
        text = T(_("Timer stopped · %1 left"), self:_formatSleepTimerLeft(remaining)),
        -- Over a bar at the bottom, the Undo sits above it.
        above = d and d.h and d.h < Screen:getHeight() / 2 and d.y or nil,
        undo = function()
            plugin:_resumeSleepTimer(end_time)
        end,
    }
    return true
end

-- "12 min", "1 h 5 min"; under a minute, "1 min".
function AudiobookPlayer:_formatSleepTimerLeft(remaining_seconds)
    local m = math.max(1, math.ceil((remaining_seconds or 0) / 60))
    if m >= 60 then
        return T(_("%1 h %2 min"), math.floor(m / 60), m % 60)
    end
    return T(_("%1 min"), m)
end

function AudiobookPlayer:onSleepTimer()
    if self._sleep_timer_active and self:_stopSleepTimerWithUndo() then
        return
    end
    if self._sleep_timer_active then
        local ConfirmBox = require("ui/widget/confirmbox")
        UIManager:show(ConfirmBox:new{
            -- The time left is the one thing the timer button doesn't show.
            text = T(_("Time remaining: %1\n\nStop the timer?"), self:_formatSleepTimerRemaining(self._sleep_timer_remaining)),
            -- Named for what each button does: the confirm stops the timer.
            ok_text = _("Stop timer"),
            cancel_text = _("Keep timer"),
            ok_callback = function()
                if self.on_sleep_timer_cancel then
                    self.on_sleep_timer_cancel()
                end
                self:updateSleepTimer(0, false)
            end,
        })
    else
        -- Let the plugin show a single hours+minutes picker (DateTimeWidget
        -- when available, sequential SpinWidget fallback).
        if self.plugin and self.plugin._showSleepTimerDialog then
            self.plugin:_showSleepTimerDialog(nil, function(total_minutes)
                if total_minutes and total_minutes > 0 and self.on_sleep_timer_set then
                    self.on_sleep_timer_set(total_minutes)
                    self:updateSleepTimer(total_minutes * 60, true)
                end
            end)
        else
            -- Fallback for unusual plugin states: use a single SpinWidget in minutes.
            local SpinWidget = require("ui/widget/spinwidget")
            UIManager:show(SpinWidget:new{
                title_text = _("Sleep timer"),
                value = 15,
                value_min = 1,
                value_max = 180,
                value_step = 5,
                value_hold_step = 15,
                ok_text = _("Set"),
                callback = function(spin)
                    local total = spin.value
                    if total > 0 and self.on_sleep_timer_set then
                        self.on_sleep_timer_set(total)
                        self:updateSleepTimer(total * 60, true)
                    end
                end,
            })
        end
    end
end

function AudiobookPlayer:onRefocus()
    logger.warn("ABP: onRefocus called, on_refocus=", self.on_refocus and "set" or "nil")
    if self.on_refocus then
        self.on_refocus()
    end
    return true
end

function AudiobookPlayer:setCurrentChapter(chapter)
    if chapter then
        self._current_chapter_start = chapter.start_time or 0
        self._current_chapter_end = chapter.end_time or 0
    else
        self._current_chapter_start = 0
        self._current_chapter_end = 0
    end
end

function AudiobookPlayer:setTitle(title)
    self.title = title or _("Audiobook")
    if not (self.chapter_title and self.chapter_title ~= "") then self:_tallRefresh("title") end
end

--- Playlist shuffle and loop: state only. Their switches live in the
--- playlist (MediaSync:showPlaylist) since the full-screen player went.
function AudiobookPlayer:setShuffleActive(active)
    self.shuffle_active = active and true or false
end

function AudiobookPlayer:setLoopActive(active)
    self.loop_active = active and true or false
end

function AudiobookPlayer:updateOutputName(name)
    if name and name ~= self.output_name then
        self.output_name = name
        self:_updateMiniWidgets()
        if self:isExpanded() then
            self:_tallRefresh("title")
        elseif self._minimized and not self._tiny and not self._none then
            UIManager:setDirty(self, function()
                return "ui", self.dimen
            end)
        end
    end
end

-- ── Arrangeable large bar ───────────────────────────────────────────
-- Default order, left to right. "title" stands for the title and clock:
-- buttons before it sit on its left, buttons after it on its right. ✕
-- always stays last. Each bar shows only the buttons that apply to it
-- (sync for read-along, settings for TTS, speed for both). Labels are for
-- the arrange list.
AudiobookPlayer.BAR_ITEMS = {
    { id = "play",       label = function() return _("Play / pause") end },
    { id = "chapters",   label = function() return _("Chapters") end },
    { id = "back",       label = function() return _("Back") end },
    { id = "forward",    label = function() return _("Skip") end },
    { id = "vol_down",   label = function() return _("Volume down") end },
    { id = "vol_up",     label = function() return _("Volume up") end },
    { id = "title",      label = function() return _("— Title and time —") end },
    { id = "sync_minus", label = function() return _("Sync earlier") end },
    { id = "sync_plus",  label = function() return _("Sync later") end },
    { id = "speed",      label = function() return _("Speed") end },
    { id = "settings",   label = function() return _("Settings (text-to-speech)") end },
    { id = "refocus",    label = function() return _("Collapse player or return to narration") end },
}

--- The saved bar order (ids), with every known id present. Ids the saved
function AudiobookPlayer.barOrder(saved)
    local items = AudiobookPlayer.BAR_ITEMS
    local seq, seen, known = {}, {}, {}
    for _i, it in ipairs(items) do known[it.id] = true end
    if type(saved) == "table" then
        for _i, id in ipairs(saved) do
            if known[id] and not seen[id] then
                table.insert(seq, id)
                seen[id] = true
            end
        end
    end
    local title_pos
    for i, id in ipairs(seq) do if id == "title" then title_pos = i end end
    local before_title = true
    for _i, it in ipairs(items) do
        if it.id == "title" then before_title = false end
        if not seen[it.id] then
            if before_title and title_pos then
                table.insert(seq, title_pos, it.id)
                title_pos = title_pos + 1
            else
                table.insert(seq, it.id)
                if it.id == "title" then title_pos = #seq end
            end
            seen[it.id] = true
        end
    end
    return seq
end

function AudiobookPlayer:_barOrder()
    local p = self.plugin
    return AudiobookPlayer.barOrder(p and p.getSetting and p:getSetting("bar_button_order", nil))
end

--- Split the buttons present (by id) into the lists left and right of the
--- title, in the saved order.
function AudiobookPlayer:_orderBar(by_id)
    local left, right = {}, {}
    local side = left
    for _i, id in ipairs(self:_barOrder()) do
        if id == "title" then
            side = right
        elseif by_id[id] then
            table.insert(side, by_id[id])
        end
    end
    return left, right
end

--- Lay the large bar out again after its order changed.
function AudiobookPlayer:refreshLayout()
    if not self.large_mini_bar then return end
    local ok, err = pcall(self._buildLargeMiniBar, self)
    if not ok then
        logger.warn("AudiobookPlayer: bar rebuild failed:", err)
        return
    end
    self:_updateMiniWidgets()
    if self._none then return end
    UIManager:setDirty(self, function() return "ui", self.dimen end)
end

--- Remember the bar's centre stack (title over clock). It places each line
--- once, from that line's width at the time, so a line whose text changes is
--- drawn from the old place: a clock that started empty ran from the middle
--- and was cut off under the buttons. Place the lines again on a change.
function AudiobookPlayer:_keepMiniCenter(stack)
    -- Stock TextWidget does not retain its painted position. Record the
    -- tap bounds separately so the clock and title keep their refresh regions.
    for _, widget in ipairs{ self._mini_title, self._mini_time } do
        local paint = widget.paintTo
        widget.paintTo = function(label, bb, x, y)
            local size = label:getSize()
            label._tap_dimen = Geom:new{ x = x, y = y, w = size.w, h = size.h }
            paint(label, bb, x, y)
        end
    end
    self._mini_center_stack = stack
    return stack
end

function AudiobookPlayer:_miniTextChanged()
    local stack = self._mini_center_stack
    if stack and stack.resetLayout then stack:resetLayout() end
end

-- ── Large bar text that always fits ─────────────────────────────────
-- Font sizes tried, largest first. The title wraps onto two lines at the
-- smallest size before anything is cut; the clock line only shrinks.
local MINI_TITLE_SIZES = { 15, 14, 13, 12 }
local MINI_TIME_SIZES = { 12, 11, 10 }

--- Largest size in `sizes` at which `text` fits `max_w` on one line.
-- @return size, fits
local function fitSize(text, sizes, max_w)
    for _i, size in ipairs(sizes) do
        local probe = TextWidget:new{ text = text, face = Font:getFace("cfont", size) }
        local w = probe:getSize().w
        probe:free()
        if w <= max_w then return size, true end
    end
    return sizes[#sizes], false
end

--- The bar's title line: chapter, else track or book, else the return cue.
function AudiobookPlayer:_miniTitleText()
    if self._return_hint_active then
        return _("Return to read-aloud")
    end
    local track = self.chapter_title
    if self.start_minimized and not self.tts_mode and not self.large_mini_bar
            and track and track:lower():match("%.x?html?$") then
        return ""
    end
    if not track or track == "" then
        track = self.output_name
    end
    if not track or track == "" then
        track = self.title or _("Audiobook")
    end
    return track
end

--- Title widget for the large bar: one line at the largest size that fits,
--- else two lines at the smallest (ellipsis only past two lines).
function AudiobookPlayer:_fittedMiniTitle(text, max_w)
    local size, fits = fitSize(text, MINI_TITLE_SIZES, max_w)
    if fits or self.tts_mode then
        -- TTS cycles short info lines through this widget: stay one line.
        return TextWidget:new{
            text = text,
            face = Font:getFace("cfont", size),
            max_width = max_w,
            truncate_left = false,
        }
    end
    local face = Font:getFace("cfont", size)
    local box = TextBoxWidget:new{
        text = text, face = face, width = max_w, alignment = "center",
    }
    local lh = box.line_height_px
    if lh and box:getSize().h > lh * 2 then
        box:free()
        box = TextBoxWidget:new{
            text = text, face = face, width = max_w, alignment = "center",
            height = lh * 2, height_overflow_show_ellipsis = true,
        }
    end
    return box
end

--- Set a one-line title (TTS info, or a title that fitted on one line) so
--- it still fits: shrink the font for longer text.
function AudiobookPlayer:_fitMiniTitle(text)
    local t = self._mini_title
    if not t then return end
    text = text or ""
    local max_w = self.large_mini_bar and self._mini_center_w
    if max_w and not t.line_height_px and self._mini_title_fit_text ~= text then
        self._mini_title_fit_text = text
        t.face = Font:getFace("cfont", (fitSize(text, MINI_TITLE_SIZES, max_w)))
    end
    t:setText(text)
    self:_miniTextChanged()
end

--- Set the clock line so it always fits. Re-fitted only when the text's
--- length changes, so the ticking clock is not measured every second.
function AudiobookPlayer:_fitMiniTime(text)
    local t = self._mini_time
    if not t then return end
    text = text or ""
    local max_w = self.large_mini_bar and self._mini_center_w
    if max_w and self._mini_time_fit_key ~= #text then
        self._mini_time_fit_key = #text
        t.face = Font:getFace("cfont", (fitSize(text, MINI_TIME_SIZES, max_w)))
    end
    t:setText(text)
    self:_miniTextChanged()
end

function AudiobookPlayer:_showMiniSkips()
    local p = self.plugin
    return not self.tts_mode and p and p.getSetting and p:getSetting("classic_player_skips", false)
        and self.on_skip_back and self.on_skip_forward
end

--- Optional large mini bar (large_mini_bar).  Sized for fingers on e-ink:
--- a tall strip, buttons that answer to their whole column
--- (_isTapOnMiniButton), a wide outlined play/pause as the anchor, and a
--- single rule on top instead of a boxed frame.  Carries the same buttons
--- as the classic bar and sets the same self._mini_* fields; keep the button
--- set in sync with the classic builder in setupUI when either changes.
function AudiobookPlayer:_buildLargeMiniBar()
    self._mini_height = Screen:scaleBySize(64)
    local rule_h = Size.line.thick
    local inner_h = self._mini_height - rule_h
    local gap = Size.padding.large
    self._mini_hit_slop = math.floor(gap / 2)

    -- Count the buttons this bar will carry so they can shrink together on
    -- narrow screens instead of squeezing the title to nothing.
    local n_buttons = 1 -- close
    if self.on_refocus then n_buttons = n_buttons + 1 end
    if self.on_chapter_list then n_buttons = n_buttons + 1 end
    if self.tts_mode or self.on_sync_nudge then n_buttons = n_buttons + 2 end
    if not self.tts_mode and self.on_volume then n_buttons = n_buttons + 2 end
    local show_skips = self:_showMiniSkips()
    if show_skips then n_buttons = n_buttons + 2 end
    local narration_speed = self:_hasNarrationSpeed()
    if narration_speed then n_buttons = n_buttons + 1 end
    local play_ratio = 1.5
    local n_gaps = n_buttons + 4 -- between items, around the title and separator
    -- Keep the title readable: sizing the buttons from 84% of the width left
    -- only about 175 px for it on a 1072-px screen, so long chapter names
    -- truncated hard. Reserve a minimum title width first and size the
    -- buttons from what remains.
    local min_title_w = math.max(Screen:scaleBySize(150), math.floor(self.width * 0.26))
    local budget = self.width - min_title_w - Size.line.medium - gap * n_gaps
    local mini_btn_size = math.max(Screen:scaleBySize(28), math.min(
        inner_h - Screen:scaleBySize(8),
        math.floor(budget / (n_buttons + play_ratio))))
    local play_w = math.floor(mini_btn_size * play_ratio)

    local function miniButton(text, font_size, callback)
        return Button:new{
            text = text,
            width = mini_btn_size,
            height = mini_btn_size,
            text_font_size = font_size,
            callback = callback,
            bordersize = 0,
            show_parent = self,
        }
    end

    local function iconButton(symbol, callback)
        return miniIcon(symbol, mini_btn_size, mini_btn_size, callback)
    end
    self._mini_play_pause = miniIcon(self.is_playing and "pause" or "play_arrow", play_w,
        mini_btn_size, function() self:onPlayPause() end, true)
    self._mini_close = iconButton("close", function() self:onClose() end)

    if self.on_refocus then
        self._mini_refocus = iconButton(self:_miniCornerActionIcon(), function() self:_onMiniCornerAction() end)
    end

    -- Chapter list on the mini bar (overlay): avoids expanding the fullscreen
    -- player just to tap ☰, which was crashing on Boox.
    if self.on_chapter_list then
        self._mini_chapters = iconButton("playlist_play", function() self:onChapterList() end)
    end

    -- Read-along: sync-offset nudges.  TTS: speed and the settings gear.
    local right_buttons = {}
    if self.tts_mode then
        self._mini_speed = miniButton(self:_speedText(), 15, function() self:onSpeed() end)
        self._mini_settings = iconButton("settings", function() self:onTtsSettings() end)
        right_buttons = { self._mini_speed, self._mini_settings }
    elseif self.on_sync_nudge then
        self._mini_sync_minus = iconButton("remove", function() self:_nudgeSync(-100) end)
        self._mini_sync_plus = iconButton("add", function() self:_nudgeSync(100) end)
        right_buttons = { self._mini_sync_minus, self._mini_sync_plus }
    end
    -- Narration: the speed button (tap: next quick speed; hold: the dial),
    -- wide enough for "1.25×".
    if narration_speed then
        self._mini_speed = self:_newSpeedPill(math.max(mini_btn_size, Screen:scaleBySize(48)),
            math.min(mini_btn_size, Screen:scaleBySize(32)), 15, true)
        table.insert(right_buttons, self._mini_speed)
    end
    if self._mini_refocus then
        table.insert(right_buttons, self._mini_refocus)
    end

    -- Volume controls.  These belong to audiobook and music
    -- playback; TTS reaches volume from its settings gear instead, so its
    -- mini bar stays uncluttered.
    local left_buttons = { self._mini_play_pause }
    if self._mini_chapters then
        table.insert(left_buttons, self._mini_chapters)
    end
    self._mini_back, self._mini_forward = nil, nil
    if show_skips then
        self._mini_back = iconButton("seek-back-" .. self:_cornerSkipSeconds("back"),
            function() self:onSkipBack(self:_cornerSkipSeconds("back")) end)
        self._mini_forward = iconButton("seek-forward-" .. self:_cornerSkipSeconds("forward"),
            function() self:onSkipForward(self:_cornerSkipSeconds("forward")) end)
    end
    if not self.tts_mode and self.on_volume then
        self._mini_vol_minus = iconButton("volume_down", function() self:_applyVolume(-10) end)
        self._mini_vol_plus = iconButton("volume_up", function() self:_applyVolume(10) end)
        table.insert(left_buttons, self._mini_vol_minus)
        table.insert(left_buttons, self._mini_vol_plus)
    end

    -- The saved order (General settings > Arrange the bar's buttons): which
    -- side of the title each button sits on, and in what order. Only the
    -- buttons this bar carries take part.
    do
        if show_skips then
            table.insert(left_buttons, self._mini_back)
            table.insert(left_buttons, self._mini_forward)
        end
        local by_id = {
            play = self._mini_play_pause,
            chapters = self._mini_chapters,
            back = self._mini_back,
            forward = self._mini_forward,
            vol_down = self._mini_vol_minus,
            vol_up = self._mini_vol_plus,
            sync_minus = self._mini_sync_minus,
            sync_plus = self._mini_sync_plus,
            speed = self._mini_speed,
            settings = self._mini_settings,
            refocus = self._mini_refocus,
        }
        local shown = {}
        for _i, b in ipairs(left_buttons) do shown[b] = true end
        for _i, b in ipairs(right_buttons) do shown[b] = true end
        for id, w in pairs(by_id) do
            if not shown[w] then by_id[id] = nil end
        end
        left_buttons, right_buttons = self:_orderBar(by_id)
    end

    -- Whatever width the buttons leave goes to the centered title stack.
    -- Measured from the buttons as built, so it stays right whatever they
    -- carry.
    local function width_of(w) return w and w:getSize().w or 0 end
    local used = gap * n_gaps + Size.line.medium + width_of(self._mini_close)
    for _i, b in ipairs(left_buttons) do used = used + width_of(b) end
    for _i, b in ipairs(right_buttons) do used = used + width_of(b) end
    local center_max_width = math.max(0, self.width - used)
    -- Later text on the bar (clock, chapter changes) is fitted to this.
    self._mini_center_w = center_max_width

    -- Create the centered title stack now that side buttons have reserved
    -- their full width, so the text cannot overlap the volume/sync buttons.
    -- TTS carries no time on the bar: read-along has no meaningful clock
    -- (there is no audio timeline, only sentences), so the line is dropped.
    -- Title and clock are sized to fit instead of being cut off.
    local title_text = self:_miniTitleText()
    self._mini_title_built_text = title_text
    self._mini_title_fit_text = title_text
    self._mini_time_fit_key = nil
    self._mini_title = self:_fittedMiniTitle(title_text, center_max_width)
    local mini_center
    if self.tts_mode then
        self._mini_time = nil
        mini_center = VerticalGroup:new{
            align = "center",
            self._mini_title,
        }
    else
        -- Sized for the clock's shape ("88:88 / 88:88", with hours when the
        -- current text has them), so ticking never needs a bigger font box.
        local shape = self.current_time_str and self.current_time_str ~= ""
            and (self.current_time_str:gsub("%d", "8")) or ""
        if #shape < #"88:88 / 88:88" then shape = "88:88 / 88:88" end
        self._mini_time = TextWidget:new{
            text = self.current_time_str or "",
            face = Font:getFace("cfont", (fitSize(shape, MINI_TIME_SIZES, center_max_width))),
            max_width = center_max_width,
        }
        self._mini_time_fit_key = #(self.current_time_str or "")
        mini_center = VerticalGroup:new{
            align = "center",
            self._mini_title,
            VerticalSpan:new{ width = Size.span.vertical_default },
            self._mini_time,
        }
    end

    local row_items = { align = "center", HorizontalSpan:new{ width = gap } }
    local function add(w)
        table.insert(row_items, w)
        table.insert(row_items, HorizontalSpan:new{ width = gap })
    end
    for _i, b in ipairs(left_buttons) do add(b) end
    -- Kept so the clock's repaint covers the whole centre width (see
    -- _miniTimeDirtyRegion).
    self._mini_center_box = CenterContainer:new{
        dimen = Geom:new{ w = center_max_width, h = inner_h },
        self:_keepMiniCenter(mini_center),
    }
    add(self._mini_center_box)
    for _i, b in ipairs(right_buttons) do add(b) end
    -- A short divider keeps ✕ apart from the buttons used while listening.
    add(LineWidget:new{
        dimen = Geom:new{ w = Size.line.medium, h = math.floor(mini_btn_size * 0.6) },
        background = Blitbuffer.COLOR_GRAY,
    })
    add(self._mini_close)
    local mini_row = HorizontalGroup:new(row_items)

    self._mini_bar = FrameContainer:new{
        width = self.width,
        height = self._mini_height,
        background = self:_getThemeBackground(),
        bordersize = 0,
        padding = 0,
        VerticalGroup:new{
            LineWidget:new{
                dimen = Geom:new{ w = self.width, h = rule_h },
                background = Blitbuffer.COLOR_BLACK,
            },
            CenterContainer:new{
                dimen = Geom:new{ w = self.width, h = inner_h },
                mini_row,
            },
        },
    }
end

--- Large mini bar: buttons answer to their whole column.  The caller has
--- already checked the tap is on the bar, so any x within the button (plus
--- half the gap beside it) counts, even when the finger lands above or below.
function AudiobookPlayer:_isTapOnMiniButton(pos, widget)
    if not self.large_mini_bar then
        return self:_isTapOnWidget(pos, widget)
    end
    if not widget or not widget.dimen then return false end
    local d = widget.dimen
    local slop = self._mini_hit_slop or 0
    return pos.x >= d.x - slop and pos.x <= d.x + d.w + slop
end

--- Narration speed button on the classic or large bar: its whole column
--- counts (the caller has checked the tap is on the bar), since the framed
--- label is shorter than the bar's other buttons.
function AudiobookPlayer:_isTapOnMiniSpeed(pos)
    local d = self._mini_speed and self._mini_speed.dimen
    if not d then return false end
    local slop = self.large_mini_bar and (self._mini_hit_slop or 0) or 0
    return pos.x >= d.x - slop and pos.x <= d.x + d.w + slop
end

function AudiobookPlayer:_syncText(offset_ms)
    if not offset_ms then
        local p = self.plugin
        offset_ms = (p and p.getSetting and p:getSetting("smil_sync_offset_ms", 0)) or 0
    end
    return string.format("Sync %+.1f s", offset_ms / 1000)
end

--- Shift the read-along highlight timing by delta_ms; the new value shows
--- in an overlay above the bar.
function AudiobookPlayer:_nudgeSync(delta_ms)
    if not self.on_sync_nudge then return end
    local v = self.on_sync_nudge(delta_ms)
    if not v then return end
    local ok, err = pcall(self._showSyncOverlay, self, v)
    if not ok then logger.err("AudiobookPlayer: sync overlay failed:", err) end
end

--- The line-by-line view went with the full-screen player (R75): the
--- page shows the sentence. Kept so older callers do no harm.
function AudiobookPlayer:setLines(prev, cur, nxt)
    self._lines = { prev or "", cur or "", nxt or "" }
end

--- Keep the cover path for the listening lock screen.
function AudiobookPlayer:setCoverImage(path)
    self.cover_image_path = path
end

--- The speed in effect changed (MediaSync:setSpeed). It replaces a speed
--- still waiting on this bar.
function AudiobookPlayer:updateSpeed(speed)
    speed = tonumber(speed) or 1.0
    if self._speed_timer then
        UIManager:unschedule(self._speed_timer)
        self._speed_timer = nil
    end
    self._pending_speed = nil
    self._applied_speed = speed
    self._speed_updated = true
    self.playback_speed = speed
    self:_showSpeed()
end

-- "vol 50%": the one volume format (AU1). ♪ stays the cover placeholder's.
function AudiobookPlayer:_volumeText()
    return _("vol") .. string.format(" %d%%", self.volume_pct or 100)
end

--- The one entry point for a narration volume change: the page buttons
--- (pagebuttons.lua), the player's ♪ buttons and the bar's volume buttons
--- all call it. The level moves by delta percent on the VOLUME_STEP grid
--- (0, 10, ... 100: ten even steps; a level saved off the grid moves to the
--- next grid value in the pressed direction), clamped to 0..100, and the volume
--- indicator shows it every time, also at a limit where nothing changes.
--- Where a change restarts the audio pipeline (the decoder gain), presses
--- closer than VOLUME_APPLY_DELAY apart apply once, after the last one.
--- Where it is heard at once (volume_live: the Kobo device volume, Android),
--- every press applies at once.
-- @treturn number the new level
function AudiobookPlayer:_applyVolume(delta)
    local step = AudiobookPlayer.VOLUME_STEP
    local old = tonumber(self.volume_pct) or 100
    delta = tonumber(delta) or 0
    local pct
    if old % step ~= 0 and delta ~= 0 then
        -- A level saved off the grid moves to the next grid value in the
        -- pressed direction.
        pct = (delta > 0 and math.ceil(old / step) or math.floor(old / step)) * step
    else
        pct = math.floor((old + delta) / step + 0.5) * step
    end
    pct = math.max(0, math.min(100, pct))
    if pct ~= old then
        self.volume_pct = pct
        -- The bottom player's volume chip shows the level.
        self:_tallRefresh("volume")
    end
    self:showVolumeIndicator()
    if pct == old then return pct end

    local live = (Device.isAndroid and Device:isAndroid())
        or (self.volume_live and self.volume_live())
    if live then
        self:_cancelVolumeApply()
        if self.on_volume then self.on_volume(self.volume_pct) end
        return pct
    end

    -- The closure is the timer's handle: UIManager:scheduleIn returns
    -- nothing, so unschedule needs the function itself. A stale run (one
    -- that slipped past unschedule) does nothing.
    self:_cancelVolumeApply()
    local apply
    apply = function()
        if self._vol_apply_timer ~= apply then return end
        self._vol_apply_timer = nil
        if self.on_volume then self.on_volume(self.volume_pct) end
    end
    self._vol_apply_timer = apply
    UIManager:scheduleIn(AudiobookPlayer.VOLUME_APPLY_DELAY, apply)
    return pct
end

function AudiobookPlayer:_cancelVolumeApply()
    if self._vol_apply_timer then
        UIManager:unschedule(self._vol_apply_timer)
        self._vol_apply_timer = nil
    end
end

--- External sync of the displayed volume (e.g. when restored from settings).
--- A level that differs from the one shown also shows the indicator; the
--- player's own apply (MediaSync:setVolume after _applyVolume) does not
--- show it a second time.
-- @int pct the level in percent
-- @bool quiet update the readouts only, never the indicator (for a caller
-- that confirms the level itself, such as the speech volume picker)
function AudiobookPlayer:updateVolume(pct, quiet)
    pct = tonumber(pct)
    if not pct then return end
    local changed = pct ~= self.volume_pct
    self.volume_pct = pct
    if changed then self:_tallRefresh("volume") end
    if changed and not quiet then self:showVolumeIndicator() end
end

--- Where the volume indicator goes: centered, just above the minified player
--- or the bar (else in the upper third).
function AudiobookPlayer:_volumeIndicatorRect()
    local size = self._volume_hud:getSize()
    local x = math.floor((self.width - size.w) / 2)
    local y
    if self._minimized then
        y = self.dimen.y - size.h - Screen:scaleBySize(AudiobookPlayer.VOLUME_INDICATOR_GAP)
    else
        y = math.floor(self.height * 0.3 - size.h / 2)
    end
    y = math.max(0, math.min(self.height - size.h, y))
    return Geom:new{ x = x, y = y, w = size.w, h = size.h }
end

--- Show the volume indicator at the current level (or update it while it
--- shows) and restart its hide timer. Only the indicator's box refreshes,
--- with a fast partial refresh on e-ink; a burst of changes never flashes,
--- only the hide does (hideVolumeIndicator). Nothing shows while the player is
--- hidden or suppressed, or when the indicator cannot load.
function AudiobookPlayer:showVolumeIndicator()
    if not self.visible or self.suppressed then return false end
    -- The bottom player's volume chip already shows the level: no box over the
    -- page (and no flash when it would hide).
    if self:isExpanded() then return false end
    local VolumeIndicator = AudiobookPlayer.speedModule("volumeindicator")
    if not (VolumeIndicator and VolumeIndicator.new) then return false end
    local pct = tonumber(self.volume_pct) or 100
    local ok, err = pcall(function()
        if self._volume_hud then
            self._volume_hud:setLevel(pct)
        else
            self._volume_hud = VolumeIndicator:new(pct)
        end
    end)
    if not ok then
        logger.warn("AudiobookPlayer: volume indicator failed:", err)
        self._volume_hud = nil
        return false
    end
    local old = self._volume_hud_rect
    local rect = self:_volumeIndicatorRect()
    self._volume_hud_rect = rect
    if old and (old.x ~= rect.x or old.y ~= rect.y) then
        -- The player changed shape under a showing indicator: uncover the
        -- old place first.
        local was = old
        UIManager:setDirty("all", function() return "ui", was end)
    end
    local mode = self:_isEink() and "fast" or "ui"
    UIManager:setDirty(self, function() return mode, rect end)
    if self._volume_hud_timer then UIManager:unschedule(self._volume_hud_timer) end
    local hide
    hide = function()
        if self._volume_hud_timer ~= hide then return end
        self._volume_hud_timer = nil
        self:hideVolumeIndicator()
    end
    self._volume_hud_timer = hide
    UIManager:scheduleIn(AudiobookPlayer.VOLUME_INDICATOR_SECONDS, hide)
    return true
end

-- Drop the indicator and its hide timer; returns the box it covered.
function AudiobookPlayer:_dropVolumeIndicator()
    if self._volume_hud_timer then
        UIManager:unschedule(self._volume_hud_timer)
        self._volume_hud_timer = nil
    end
    local rect = self._volume_hud_rect
    self._volume_hud_rect = nil
    return rect
end

--- The open book the minified player sits on, when the book is the
--- full-screen window under it. Nil over Home or another full-screen
--- window, and while a book closes.
function AudiobookPlayer:_bookUnder()
    if not self._minimized or type(UIManager.topdown_widgets_iter) ~= "function" then return nil end
    for window in UIManager:topdown_widgets_iter() do
        if window ~= self and window.covers_fullscreen then
            if window.name == "ReaderUI" and window.document ~= nil and not window.tearing_down then
                return window
            end
            return nil
        end
    end
    return nil
end

--- Hide the volume indicator with one flashing refresh that clears its
--- ghost. In a book, the whole page gets a "full" refresh in the frame that
--- repaints it, the same refresh as after a menu closes over the book
--- (2-reader-close-refresh.lua). Elsewhere (Home, the listening lock screen) only
--- the indicator's box flashes. Each change while it shows keeps its
--- fast partial refresh; only the hide flashes, once, after the last change.
-- @bool quiet drop it without a repaint (the screen is redrawn anyway)
function AudiobookPlayer:hideVolumeIndicator(quiet)
    local rect = self:_dropVolumeIndicator()
    if not rect or quiet then return end
    if not self:_isEink() then
        UIManager:setDirty("all", function() return "ui", rect end)
        return
    end
    local book = self:_bookUnder()
    if book then
        -- Repaints the book and every window above it, then flashes the
        -- whole screen.
        UIManager:setDirty(book, function() return "full" end)
    else
        UIManager:setDirty("all", function() return "full", rect end)
    end
end

function AudiobookPlayer:isVolumeIndicatorShown()
    return self._volume_hud_rect ~= nil
end

function AudiobookPlayer:_speedText()
    local s = self.playback_speed or 1.0
    if s == 1.0 then return "1×" end
    if s == math.floor(s) then return string.format("%d×", s) end
    return string.format("%.2f×", s):gsub("0×", "×"):gsub("%.(%d)0×", ".%1×")
end

function AudiobookPlayer:_formatTime(seconds)
    seconds = math.floor(seconds or 0)
    local mins = math.floor(seconds / 60)
    local secs = seconds % 60
    if mins >= 60 then
        local hours = math.floor(mins / 60)
        mins = mins % 60
        return string.format("%d:%02d:%02d", hours, mins, secs)
    end
    return string.format("%d:%02d", mins, secs)
end

-- Return the reader's configured background color so the overlay matches the
-- user's theme (white, sepia, dark, etc.) instead of forcing pure white.
-- KOReader widgets must manually invert for night mode; the framebuffer does
-- not do it automatically.
function AudiobookPlayer:_getThemeBackground()
    local bg_color

    -- Try ReaderUI's current page background first
    if self.plugin and self.plugin.ui and self.plugin.ui.view then
        local view = self.plugin.ui.view
        if view.page_bgcolor then
            bg_color = view.page_bgcolor
        end
    end

    if not bg_color then
        local ok, defaults = pcall(require, "defaults")
        if ok and defaults and defaults.readSetting then
            local bg_val = defaults:readSetting("DBACKGROUND_COLOR")
            if bg_val then
                bg_color = Blitbuffer.gray(bg_val * (1 / 15))
            end
        end
    end

    if not bg_color then
        bg_color = Blitbuffer.COLOR_WHITE
    end

    -- Night mode: invert the grayscale value so white becomes black.
    -- KOReader uses 8-bit e-ink colors where 0x00 = white and 0xFF = black.
    if Screen.night_mode then
        local gray_val = (type(bg_color) == "number") and bg_color or (bg_color.a or 0)
        bg_color = Blitbuffer.gray(0xFF - gray_val)
    end

    return bg_color
end

function AudiobookPlayer:_updateMiniWidgets()
    -- Read-aloud: show the live SMIL chapter title. Fall back to output_name
    -- (track/book) when no chapter is known yet.
    -- When browsing away from the audio page, the title becomes a clear
    -- "Return to read-aloud" cue (tapping the bar centers on the sentence).
    local track = self:_miniTitleText()
    -- Large bar: its title is sized (one or two lines) when built, so new
    -- text means building it again. Chapter changes are rare; the clock
    -- does not come through here.
    if self.large_mini_bar and not self.tts_mode and self._mini_title
            and self._mini_title_built_text ~= track and not self._rebuilding_mini then
        self._rebuilding_mini = true
        local ok, err = pcall(self._buildLargeMiniBar, self)
        self._rebuilding_mini = nil
        if not ok then logger.warn("AudiobookPlayer: bar rebuild failed:", err) end
        if self._minimized and not self._none then
            UIManager:setDirty(self, function() return "ui", self.dimen end)
        end
    end
    -- TTS owns its center line through the context cycler (see
    -- _scheduleTtsInfo); do not clobber it with the chapter/track name.
    if self._mini_title and not self.tts_mode and self._mini_title_built_text ~= track then
        self:_fitMiniTitle(track)
    end
    if self._mini_time then
        self:_fitMiniTime(self.current_time_str or "")
    end
    self:_updateMiniPlayIcon()
    if self._mini_speed then
        self._mini_speed:setText(self:_speedText(), self._mini_speed.width)
    end
    if self._mini_refocus then
        self._mini_refocus:setSymbol(self:_miniCornerActionIcon())
    end
end

--- TTS context lines for the mini bar center, shown one at a time.
-- Read-along has no clock and no meaningful track title, so the center line
-- carries what is actually in effect: engine, voice, speed, volume.
function AudiobookPlayer:_ttsInfoLines()
    local p = self.plugin
    if not p or not p.getSetting then return {} end
    local lines = {}
    local engine = p.tts_engine
    local backend = engine and engine.backend or nil
    local engine_names = {
        espeak = "espeak-ng",
        piper = "Piper",
        sanotts = "sanoTTS",
        ["sanotts-jp"] = "sanoTTS-jp",
        pico = "Pico TTS",
        flite = "Flite",
        festival = "Festival",
        android = _("System TTS"),
        ["platform-native"] = _("Native voice"),
    }
    if backend then
        lines[#lines + 1] = engine_names[backend] or backend
    end

    local voice
    if backend == "piper" then
        voice = p:getSetting("piper_model_label", "")
    elseif backend == "android" then
        voice = p:getSetting("android_tts_voice_label", "")
    elseif backend == "sanotts" then
        -- The sanoTTS voice is chosen by name; tts_voice_label belongs to the
        -- espeak backend and would name an unrelated language here.  Prefer
        -- the live engine state, then the persisted setting, and map the name
        -- to its display label.
        local name = (engine and engine.sanotts_voice_name)
            or p:getSetting("sanotts_voice", nil) or "amy"
        voice = name
        if engine and engine.listSanottsVoices then
            local ok, voices = pcall(function() return engine:listSanottsVoices() end)
            if ok and voices then
                for _, v in ipairs(voices) do
                    if v.name == name then
                        -- The full label carries a size and a comment
                        -- ("kristin (English light, less accurate)") that the
                        -- narrow bar would clip; the name alone identifies it.
                        voice = (v.label or name):match("^([^%(]+)") or name
                        voice = voice:gsub("%s+$", "")
                        break
                    end
                end
            end
        end
    elseif backend == "sanotts-jp" then
        -- Single bring-your-own-weights voice: there is no espeak label to
        -- show, and printing one would be wrong.
        voice = nil
    elseif backend == "espeak" and p:getSetting("tts_mbrola_voice", "") ~= "" then
        -- MBROLA rides on the espeak backend, but tts_voice_label names the
        -- last plain espeak voice (stale and unrelated here); the MBROLA
        -- picker stores its own label.
        voice = p:getSetting("tts_mbrola_voice_label", "")
    else
        voice = p:getSetting("tts_voice_label", "")
    end
    if voice and voice ~= "" then
        lines[#lines + 1] = voice
    end

    lines[#lines + 1] = string.format("%s %sx", _("Speed"),
        tostring(p:getSetting("speech_rate", 1.0)))
    lines[#lines + 1] = string.format("%s %d%%", _("Volume"),
        math.floor((p:getSetting("speech_volume", 1.0) or 1.0) * 100))
    return lines
end

--- Advance the TTS center line to the next context item, on a timer.
-- The bar is narrow, so the items cycle instead of being clipped.
function AudiobookPlayer:_scheduleTtsInfo()
    if not (self.tts_mode and self._tts_info_active and self.visible) then return end
    UIManager:scheduleIn(3.5, function()
        if not (self.tts_mode and self._tts_info_active and self.visible) then return end
        local lines = self:_ttsInfoLines()
        if #lines == 0 then
            self:_scheduleTtsInfo()
            return
        end
        self._tts_info_idx = ((self._tts_info_idx or 0) % #lines) + 1
        if self._mini_title then
            self:_fitMiniTitle(lines[self._tts_info_idx])
        end
        UIManager:setDirty(self, function()
            return "ui", self._minimized and self.dimen or nil
        end)
        self:_scheduleTtsInfo()
    end)
end

--- Toggle Readest-style "return to read-aloud" cue on the mini bar.
-- When active, tapping the mini bar (outside transport buttons) refocuses
-- instead of opening the bottom player.
-- Keep the vacated Return to narration area for a moment after its tap.
function AudiobookPlayer:_dropReturnSwallow()
    if self._clear_return_swallow then UIManager:unschedule(self._clear_return_swallow) end
    self._clear_return_swallow = nil
    self._return_swallow = nil
end

function AudiobookPlayer:_swallowReturnTaps(area)
    self:_dropReturnSwallow()
    self._return_swallow = area
    self._clear_return_swallow = function()
        self._return_swallow = nil
        self._clear_return_swallow = nil
    end
    UIManager:scheduleIn(0.7, self._clear_return_swallow)
end

function AudiobookPlayer:setReturnHint(active)
    active = not not active
    if self._return_hint_active == active then return end
    self._return_hint_active = active
    if self._minimized and self._tiny then
        -- The corner group grows or shrinks leftward; the transport buttons
        -- keep their coordinates. Repaint the union so the page underneath
        -- covers a removed button. A page turn that caused the change
        -- already refreshes this area, and UIManager merges the overlap.
        local old = self.dimen:copy()
        self:_applyMinimizedGeometry()
        if old.x ~= self.dimen.x and self.visible and not self.suppressed then
            local region = old:combine(self.dimen)
            UIManager:setDirty("all", function() return "ui", region end)
        end
        return
    end
    if self:isExpanded() then
        -- Only ⌄ turns into the return target (in the title row).
        self:_updateMiniWidgets()
        self:_tallRefresh("title")
        return
    end
    if self._minimized and not self._tiny and not self._none then
        self:_updateMiniWidgets()
        UIManager:setDirty(self, function()
            return "ui", self.dimen
        end)
    end
end

-- Show / hide
function AudiobookPlayer:show()
    self.visible = true
    -- Shown again after a hide(): dock again (there is no full-screen form).
    if not self._minimized then self:_applyMinimizedGeometry() end
    -- No player: in the stack, nothing drawn, so nothing to refresh.
    UIManager:show(self, not self._none and "ui" or nil)
    if self.tts_mode then
        self._tts_info_active = true
        self:_scheduleTtsInfo()
    end
end

function AudiobookPlayer:hide()
    self.visible = false
    self._minimized = false
    self.alpha = nil
    self._hold_on_bar = nil
    if self._tall_bar then self._tall_bar:cancelHold(true) end
    -- Stop the TTS context cycler so it does not keep a timer alive (and
    -- touch a widget that is being torn down).
    self._tts_info_active = false
    self:_closeSyncOverlay()
    -- Usually after the engine stopped: a speed still waiting is saved for
    -- the next start (see requestSpeed).
    self:flushSpeed()
    self:_closeSpeedDial()
    UIManager:close(self)
    -- No player left nothing on screen to clear: no flash.
    if not self._none then UIManager:setDirty("all", "full") end
end

function AudiobookPlayer:isVisible()
    return self.visible
end

-- Event handling
function AudiobookPlayer:handleEvent(event)
    -- Rotation support: KOReader dispatches SetRotationMode first, then
    -- SetDimensions.  On Kobo the framebuffer size never changes, so we
    -- track rotation mode and swap width/height ourselves.
    -- Rotation handling: UIManager:sendEvent only reaches the top widget.
    -- We must let ReaderUI handle rotation FIRST (it checks old Screen mode),
    -- then rotate Screen, then rebuild ourselves.  Order is critical:
    -- 1) ReaderUI sees old mode -> does full re-layout
    -- 2) Screen rotates atomically
    -- 3) Our widget rebuilds for the new orientation
    -- Sleep: drop the volume indicator without a repaint. The sleep screen
    -- already covers it and the wake redraws the page, so its hide timer
    -- must not flash a box over the sleep screen. The event goes on as usual
    -- (the minimized player passes it through, so no onSuspend method here).
    if event.handler == "onSuspend" then
        self:hideVolumeIndicator(true)
    end
    if event.handler == "onSetRotationMode" then
        local new_mode = event.args and event.args[1]
        logger.warn("ABP onSetRotationMode event, mode=", new_mode,
            "current=", self._rotation_mode)
        -- Hide our widget before the underlying UI rotates so the user never
        -- sees the old layout stretched into the new orientation.
        -- Old-orientation tap guards no longer match the layout.
        self:_dropReturnSwallow()
        if self.visible then
            UIManager:close(self)
        end
        -- Let ReaderUI/FileManager do its rotation handling while Screen
        -- still reports the old mode (ReaderUI compares old vs new).
        if self.ui_widget then
            self.ui_widget:handleEvent(event)
        end
        -- Rotate the display atomically
        Screen:setRotationMode(new_mode)
        UIManager:onRotation()
        -- Rebuild and show for the new orientation now that Screen is updated.
        if self.visible then
            self:onSetDimensions(nil, new_mode)
        end
        return false
    end
    if event.handler == "onSetDimensions" then
        local size = event.args and event.args[1]
        return self:onSetDimensions(size)
    end

    -- UIManager sends keys to its top window; returning false alone skips
    -- the covered ReaderUI. Reuse its normal page mappings and honor any
    -- dialog between the bar and the book.
    if self._minimized and (event.handler == "onKeyPress" or event.handler == "onKeyRepeat"
            or event.handler == "onKeyRelease") then
        local key = event.args[1]
        if key.RPgFwd or key.RPgBack or key.LPgFwd or key.LPgBack then
            local stack = UIManager._window_stack
            for i = #stack, 2, -1 do
                if stack[i].widget == self then
                    local covered = stack[i - 1].widget
                    if not covered.is_always_active then
                        return covered:handleEvent(event)
                    end
                    break -- UIManager delivers it to this widget itself.
                end
            end
        end
        return false
    end

    -- Suppressed (TTS paused_only mode while playing): the bar renders
    -- nothing, so it must never dispatch taps to invisible buttons.  Mirror
    -- PlaybackBar's suppressed behavior: any tap is a tap-to-pause, every
    -- other gesture goes to the underlying UI.
    if self.suppressed then
        local arg1 = event.args and event.args[1]
        local ges = type(arg1) == "table" and arg1 or nil
        if ges and ges.ges == "tap" then
            self:onPlayPause()
            return true
        end
        if self._minimized and ges then
            return self:_dispatchGestureBelow(event)
        end
        return false
    end

    -- When minimized, handle taps on the mini bar; forward ALL other gestures
    -- to the underlying UI widget (ReaderUI/FileManager) so the user can
    -- interact with menus, swipe pages, pull down the top bar, etc.
    if self._minimized then
        local arg1 = event.args and event.args[1]
        local is_gesture = event.handler == "onGesture" or (type(arg1) == "table" and arg1.ges)
        if is_gesture then
            local ges = type(arg1) == "table" and arg1 or nil
            if ges and self.plugin and self.plugin.session_recorder then
                self.plugin.session_recorder:recordGesture(ges, "audiobookplayer")
            end
            -- A hold that started on the bar is ours up to the lift, even if
            -- the finger drifts off it: passed below, the hold selected the
            -- nearest word and the lift opened a dictionary lookup.
            if ges and self._hold_on_bar
                    and (ges.ges == "hold_pan" or ges.ges == "hold_release") then
                if ges.ges == "hold_release" then self._hold_on_bar = nil end
                return true
            end
            if ges and ges.pos then
                -- No player: every touch is the page's.
                if self._none then return self:_dispatchGestureBelow(event) end
                -- The bottom player takes what lands on it (and the rest of a
                -- touch that began on it); the rest goes below.
                if self:isExpanded() then
                    if self._tall_bar:onGesture(ges) then return true end
                    return self:_dispatchGestureBelow(event)
                end
                if self._tiny then
                    -- A tap on Return to narration hides it at once; a quick
                    -- second tap there must not fall through as a page turn.
                    local swallow = self._return_swallow
                    if swallow and self:_cornerReturnWidth() == 0
                            and (ges.ges == "tap" or ges.ges == "double_tap")
                            and ges.pos.x >= swallow.x and ges.pos.x < swallow.x + swallow.w
                            and ges.pos.y >= swallow.y and ges.pos.y < swallow.y + swallow.h then
                        return true
                    end
                    if not self:_isTapOnWidget(ges.pos, self) then
                        return self:_dispatchGestureBelow(event)
                    end
                    local hit = self:_cornerHit(ges.pos.x)
                    if not hit then
                        -- A gap between the bubble, the pill and the circle.
                        return self:_dispatchGestureBelow(event)
                    end
                    if hit == "open" then
                        -- The up-chevron button: a tap or hold opens the bottom player.
                        if ges.ges == "hold" then
                            self._hold_on_bar = true
                            self:expand()
                        elseif ges.ges == "tap" or ges.ges == "double_tap" then
                            self:expand()
                        end
                        return true
                    end
                    if hit == "return" then
                        if ges.ges == "hold" then
                            self._hold_on_bar = true
                        elseif ges.ges == "tap" or ges.ges == "double_tap" then
                            local d = self.dimen
                            -- Its whole old target, with the pill's end padding.
                            local area = { x = d.x + self:_cornerLayout().pill_x, y = d.y, h = d.h,
                                w = (self._corner_pad or 0) + self:_cornerReturnWidth() }
                            self:onRefocus()
                            -- Guard only when the return actually hid the control.
                            if self:_cornerReturnWidth() == 0 then self:_swallowReturnTaps(area) end
                        end
                        return true
                    end
                    if hit == "speed" then
                        if ges.ges == "hold" then
                            self._hold_on_bar = true
                            self:_openSpeedDial()
                        elseif ges.ges == "tap" or ges.ges == "double_tap" then
                            self:_onSpeedTap(ges.ges == "double_tap" and 2 or 1)
                        end
                        return true
                    end
                    if hit == "back" or hit == "forward" then
                        if ges.ges == "hold" then
                            self._hold_on_bar = true
                            if hit == "back" then self:onChapterList() else self:onSleepTimer() end
                        elseif not self._loading_text and (ges.ges == "tap" or ges.ges == "double_tap") then
                            if hit == "back" then
                                self:onSkipBack(self:_cornerSkipSeconds("back"))
                            else
                                self:onSkipForward(self:_cornerSkipSeconds("forward"))
                            end
                        end
                    elseif ges.ges == "hold" then
                        self._hold_on_bar = true
                        self:expand()
                    elseif ges.ges == "tap" or ges.ges == "double_tap" then
                        self:onPlayPause()
                    end
                    return true
                end
                local mini_y = self:_miniBarY()
                local on_bar = ges.pos.y >= mini_y
                    and ges.pos.y < mini_y + self._mini_height
                if ges.ges == "hold" then
                    self._hold_on_bar = on_bar or nil
                end
                -- With double tap enabled in the reader, two quick taps arrive
                -- as one double_tap; count it as two presses of a sync
                -- button and as one press of anything else, never as a
                -- gesture for the book underneath.
                local is_double = ges.ges == "double_tap"
                if on_bar and is_double then
                    for _i, b in ipairs{ self._mini_sync_minus, self._mini_sync_plus } do
                        if self:_isTapOnMiniButton(ges.pos, b) then
                            b.callback()
                            b.callback()
                            return true
                        end
                    end
                end
                if on_bar and (ges.ges == "tap" or is_double) then
                    -- Tap on play/pause button?
                    if self:_isTapOnMiniButton(ges.pos, self._mini_play_pause) then
                        self:onPlayPause()
                        return true
                    end
                    -- Tap on chapter list (mini ☰)?
                    if self._mini_chapters
                        and self:_isTapOnMiniButton(ges.pos, self._mini_chapters) then
                        if self._mini_chapters.callback then
                            self._mini_chapters.callback()
                        end
                        return true
                    end
                    for _, button in ipairs{ self._mini_back, self._mini_forward } do
                        if self:_isTapOnMiniButton(ges.pos, button) then
                            if not self._loading_text then button.callback() end
                            return true
                        end
                    end
                    -- Tap on close button?
                    if self:_isTapOnMiniButton(ges.pos, self._mini_close) then
                        self:onClose()
                        return true
                    end
                    -- Tap on the read-along sync-nudge buttons?  These only
                    -- exist on the mini bar (read-along is always minimized),
                    -- so without handling them here the tap would fall through
                    -- to _restore() and the buttons would appear dead.  Invoke
                    -- the same callback the Button carries.
                    if self._mini_sync_minus
                        and self:_isTapOnMiniButton(ges.pos, self._mini_sync_minus) then
                        if self._mini_sync_minus.callback then
                            self._mini_sync_minus.callback()
                        end
                        return true
                    end
                    if self._mini_sync_plus
                        and self:_isTapOnMiniButton(ges.pos, self._mini_sync_plus) then
                        if self._mini_sync_plus.callback then
                            self._mini_sync_plus.callback()
                        end
                        return true
                    end
                    -- Volume buttons (audiobook / music mini bar).
                    if self._mini_vol_minus
                        and self:_isTapOnMiniButton(ges.pos, self._mini_vol_minus) then
                        if self._mini_vol_minus.callback then
                            self._mini_vol_minus.callback()
                        end
                        return true
                    end
                    if self._mini_vol_plus
                        and self:_isTapOnMiniButton(ges.pos, self._mini_vol_plus) then
                        if self._mini_vol_plus.callback then
                            self._mini_vol_plus.callback()
                        end
                        return true
                    end
                    -- TTS mini bar: speed and settings occupy the sync-nudge
                    -- slot (TTS has no sync offset).
                    if self.tts_mode and self._mini_speed
                        and self:_isTapOnMiniButton(ges.pos, self._mini_speed) then
                        self:onSpeed()
                        return true
                    end
                    -- Narration speed button: next quick speed (a double
                    -- tap steps twice).
                    if not self.tts_mode and self:_isTapOnMiniSpeed(ges.pos) then
                        self:_onSpeedTap(is_double and 2 or 1)
                        return true
                    end
                    if self._mini_settings
                        and self:_isTapOnMiniButton(ges.pos, self._mini_settings) then
                        self:onTtsSettings()
                        return true
                    end
                    -- Tap on the refocus button?
                    if self._mini_refocus
                        and self:_isTapOnMiniButton(ges.pos, self._mini_refocus) then
                        logger.warn("ABP: refocus button tapped")
                        if self._mini_refocus.callback then
                            logger.warn("ABP: invoking refocus callback")
                            self._mini_refocus.callback()
                        else
                            logger.warn("ABP: refocus button has no callback")
                        end
                        return true
                    end
                    if not self.tts_mode then
                        local title_tapped = self:_isTapOnWidget(ges.pos, self._mini_title)
                        if title_tapped and self._return_hint_active then
                            self:onRefocus()
                        elseif title_tapped or self:_isTapOnWidget(ges.pos, self._mini_time) then
                            self:_restore()
                        end
                    end
                    return true
                end
                -- A hold on the narration speed button opens the dial.
                if on_bar and ges.ges == "hold" and not self.tts_mode
                        and self:_isTapOnMiniSpeed(ges.pos) then
                    self:_openSpeedDial()
                    return true
                end
                -- Any other hold on the bar stops here: below the bar it
                -- would select a word of the book.
                if on_bar and ges.ges == "hold" then return true end
                -- Gesture outside mini bar (or non-tap on bar) -> deliver
                -- below the bar, interleaved widgets first (see helper).
                return self:_dispatchGestureBelow(event)
            end
        end
        -- Non-gesture events pass through
        return false
    end

    return InputContainer.handleEvent(self, event)
end

-- Deliver a gesture the bar did not consume: first to any widgets stacked
-- between this bar and the reader (a ButtonDialog shown at read-aloud
-- start, say), then to the reader.  KOReader's own dispatcher only hands
-- unconsumed gestures to *active* sub-widgets of lower widgets, so without
-- this pass a plain dialog between us and ReaderUI would never see a tap.
-- The first such window (toasts aside) is the one KOReader would treat as
-- the top window without the bar: it gets the gesture and it stops there,
-- used or not, as on a stock screen. Only with nothing in between does the
-- reader get it. (The bar re-shows itself on rotation, above a sheet that
-- was open: a swipe or double tap on that sheet turned the page.)
function AudiobookPlayer:_dispatchGestureBelow(event)
    local UIManager = require("ui/uimanager")
    local stack = UIManager._window_stack
    local below = {}
    local seen_self = false
    for j = #stack, 1, -1 do
        local w = stack[j].widget
        if seen_self then
            if w == self.ui_widget then break end
            below[#below + 1] = w
        elseif w == self then
            seen_self = true
        end
    end
    for _, w in ipairs(below) do
        if w.handleEvent and w:handleEvent(event) then
            return true
        end
        if not w.toast then return true end
    end
    if self.ui_widget then
        return self.ui_widget:handleEvent(event)
    end
    return false
end

function AudiobookPlayer:_isTapOnWidget(pos, widget)
    local d = widget and (widget._tap_dimen or widget.dimen)
    if not d or d.w <= 0 or d.h <= 0 then return false end
    return pos.x >= d.x and pos.x <= d.x + d.w
        and pos.y >= d.y and pos.y <= d.y + d.h
end

function AudiobookPlayer:_doRebuild(new_w, new_h)
    -- The player's state lives in fields setupUI does not touch (title,
    -- times, progress, speed, sleep, volume, the loading line, the form).
    self.width = new_w
    self.height = new_h
    self._rotation_mode = Screen:getRotationMode()
    -- Its rectangle belongs to the old geometry; reopen on the next nudge.
    self:_closeSyncOverlay()
    if self._tall_bar then self._tall_bar:cancelHold(true) end
    self:setupUI()
    self.visible = true
end

-- Handle rotation mode change.  On Kobo the framebuffer size is fixed
-- (1264x1680) and the hardware rotates the display; we must rebuild
-- with the SAME dimensions so the framebuffer content is rotated
-- Handle screen dimension changes (e.g. after device rotation).
-- We close and re-show the widget so UIManager registers the new
-- x, y coordinates, matching how PlaybackBar handles rotation.
function AudiobookPlayer:onSetDimensions(size, rotation_mode)
    if not self.visible then return end
    -- Kobo framebuffer is fixed at 1264x1680.  Standalone widgets never see
    -- updated Screen dimensions after rotation, so we derive logical size
    -- from the rotation mode passed in (or from the event that triggered us).
    local rot = rotation_mode or Screen:getRotationMode()
    local new_w, new_h
    if size and size.w and size.h then
        new_w = size.w
        new_h = size.h
    elseif rot == 1 or rot == 3 then
        new_w = 1680
        new_h = 1264
    else
        new_w = 1264
        new_h = 1680
    end
    logger.warn("AudiobookPlayer: onSetDimensions, size=",
        size and (size.w .. "x" .. size.h) or "nil",
        "rot=", rot, "using=", new_w, "x", new_h,
        "screen=", Screen:getWidth(), "x", Screen:getHeight())
    -- Remove from UIManager so old coordinates are discarded
    self:_dropReturnSwallow()
    UIManager:close(self)
    self:_doRebuild(new_w, new_h)
    -- Re-show at the correct position — this registers the new x,y with
    -- UIManager so paintTo receives the right coordinates.
    if self._none then
        UIManager:show(self)
    else
        UIManager:show(self, "ui")
        UIManager:setDirty(self, "ui")
    end
    -- The close above stopped the shared loading bar (onCloseWidget); a
    -- loading line still shown puts it back at the same value (R72).
    if self._loading_text ~= nil then
        self:_syncLoadingBar(self._loading_text, self._loading_current, self._loading_total)
    end
    return true
end

function AudiobookPlayer:onCloseWidget()
    self:_dropReturnSwallow()
    -- The loading bar leaves with the loading line it follows.
    if self._loading_text ~= nil then self:_syncLoadingBar(nil) end
    -- The indicator goes with the player: its box is repainted from the
    -- windows left below, without a flash of its own (the player's close
    -- owns the screen's refresh). A volume still waiting to apply still applies.
    local hud_rect = self:_dropVolumeIndicator()
    if hud_rect then
        UIManager:setDirty("all", function() return "ui", hud_rect end)
    end
    if self._volume_hud then
        self._volume_hud:free()
        self._volume_hud = nil
    end
    if self._chapter_list_action then
        UIManager:unschedule(self._chapter_list_action)
        self._chapter_list_action = nil
    end
    -- Dismiss the speed picker if the player is closed while it is open.
    if self._speed_dialog then
        UIManager:close(self._speed_dialog)
        self._speed_dialog = nil
    end
    self:_closeSpeedDial()
    -- Apply a speed still waiting (this bar may only be rebuilding for a
    -- rotation); the bar is off screen, so draw nothing.
    self._quiet_speed = true
    self:flushSpeed()
    self._quiet_speed = nil
    self:_closeSyncOverlay()
end

function AudiobookPlayer:_closeSpeedDial()
    local dial = self._speed_dial
    if not dial then return end
    self._speed_dial = nil
    if dial.close then dial:close() else UIManager:close(dial) end
end

--- Read-along sync nudges: show the new offset in a box just above the mini
--- bar for a couple of seconds.  The time line under the title only held it
--- until the next clock tick, too brief to read on e-ink.  The box is a toast,
--- so taps (including further nudges) pass straight through it.
local SYNC_OVERLAY_SECONDS = 2.5

function AudiobookPlayer:_showSyncOverlay(offset_ms)
    local text = string.format("Sync %+.1f s", offset_ms / 1000)
    if self._sync_overlay then
        self._sync_overlay_text:setText(text)
        UIManager:setDirty(self._sync_overlay, function()
            return "fast", self._sync_overlay_rect
        end)
    else
        local face = Font:getFace("cfont", 22)
        self._sync_overlay_text = TextWidget:new{ text = text, face = face }
        -- Fixed width from a label wide enough for offsets past 100 s, so
        -- updates repaint in place without spilling out of the box.
        local w = TextWidget:new{ text = "Sync +000.0 s", face = face }:getSize().w
        local frame = FrameContainer:new{
            toast = true,
            _plugin_chrome = true,
            background = Blitbuffer.COLOR_WHITE,
            bordersize = Size.border.thick,
            radius = Screen:scaleBySize(10),
            padding = Size.padding.large,
            padding_left = Size.padding.large * 2,
            padding_right = Size.padding.large * 2,
            CenterContainer:new{
                dimen = Geom:new{ w = w, h = self._sync_overlay_text:getSize().h },
                self._sync_overlay_text,
            },
        }
        local size = frame:getSize()
        local x = math.floor((self.width - size.w) / 2)
        local y = math.max(0, self:_miniBarY() - size.h - Screen:scaleBySize(12))
        self._sync_overlay = frame
        self._sync_overlay_rect = Geom:new{ x = x, y = y, w = size.w, h = size.h }
        UIManager:show(frame, "fast", self._sync_overlay_rect, x, y)
    end
    if self._sync_overlay_timer then
        UIManager:unschedule(self._sync_overlay_timer)
    end
    self._sync_overlay_timer = function() self:_closeSyncOverlay() end
    UIManager:scheduleIn(SYNC_OVERLAY_SECONDS, self._sync_overlay_timer)
end

function AudiobookPlayer:_closeSyncOverlay()
    if self._sync_overlay_timer then
        UIManager:unschedule(self._sync_overlay_timer)
        self._sync_overlay_timer = nil
    end
    if self._sync_overlay then
        UIManager:close(self._sync_overlay, "ui", self._sync_overlay_rect)
        self._sync_overlay = nil
        self._sync_overlay_text = nil
    end
end

-- Compatibility with SyncController's PlaybackBar API.
function AudiobookPlayer:updatePlayState(is_playing)
    self:setPlaying(is_playing)
end

function AudiobookPlayer:updateCurrentWord(word)
    -- TTS shows a cycling context line (engine, voice, speed, volume) in the
    -- mini bar rather than the word being spoken: the highlight already shows
    -- the word on the page, and overwriting the bar with each word was noise.
    if self.tts_mode then return end
    if word and word ~= "" then
        self:updateChapterTitle(word)
    end
end

function AudiobookPlayer:setSuppressed(suppressed)
    suppressed = suppressed and true or false
    if self.suppressed == suppressed then return end
    self.suppressed = suppressed
    UIManager:setDirty("all", "ui")
end

function AudiobookPlayer:isSuppressed()
    return self.suppressed and true or false
end

--- Extra window-stack widgets (menus/dialogs) besides this chrome.
function AudiobookPlayer:_isOverlayActive()
    local stack = UIManager._window_stack
    if not stack then return false end
    local non_toast = 0
    for i = 1, #stack do
        local w = stack[i].widget
        if w ~= self and not w.toast and not w._plugin_chrome then
            non_toast = non_toast + 1
            if non_toast > 1 then
                return true
            end
        end
    end
    return false
end

--- Paint the minified player at (x, y): the pill with its segments and
--- dividers, then the play/pause circle.
function AudiobookPlayer:_paintCorner(bb, x, y)
    local layout = self:_cornerLayout()
    -- The open button (R79), drawn like the play/pause circle (R85).
    if layout.open_w > 0 and self._corner_open then self._corner_open:paintTo(bb, x, y) end
    if layout.pill_w > 0 then
        if self._corner_pill then
            self._corner_pill.width = layout.pill_w
            self._corner_pill:paintTo(bb, x + layout.pill_x, y)
        end
        for i, seg in ipairs(layout.segs) do
            if seg.id == "return" then
                self._corner_return:paintTo(bb, x + seg.x, y)
            elseif seg.id == "speed" then
                self._corner_speed:paintTo(bb, x + seg.x, y)
            elseif seg.id == "back" then
                self._corner_seek:paintTo(bb, x + seg.x, y)
            end
            -- A thin divider before every segment but the first, stopping
            -- short of the pill's top and bottom edges.
            if i > 1 and self._corner_divider then
                local line = self._corner_divider
                local lw = line.dimen and line.dimen.w or 1
                line:paintTo(bb, x + seg.x - math.floor(lw / 2), y + (self._corner_divider_inset or 0))
            end
        end
    end
    self._corner_button:paintTo(bb, x + layout.play_x, y)
end

function AudiobookPlayer:paintTo(bb, x, y)
    if not self.visible or self.suppressed then return end
    local x0, y0 = x or 0, y or 0
    if self._minimized and not self._none then
        -- Draw only the docked controls at the bottom (optionally above status bar).
        -- UIManager's window.y for this widget is always 0 (set when first shown),
        -- so we must add the bottom offset ourselves.
        x, y = x0 + self.dimen.x, y0 + self.dimen.y
        if self:isExpanded() then
            self._tall_bar:paintTo(bb, x, y)
        elseif not self._tiny then
            self._mini_bar:paintTo(bb, x, y)
        elseif self.alpha and self.alpha < 1 then
            -- Copy just the hit box so the rounded corners retain the actual page pixels.
            local w, h = self.dimen.w, self.dimen.h
            local layer = Blitbuffer.new(w, h, bb:getType())
            layer:setInverse(bb:getInverse())
            layer:blitFrom(bb, 0, 0, x, y, w, h)
            self:_paintCorner(layer, 0, 0)
            bb:addblitFrom(layer, x, y, 0, 0, w, h, self.alpha)
            layer:free()
        else
            self:_paintCorner(bb, x, y)
        end
    end
    -- The volume indicator, opaque over everything the player drew.
    local rect = self._volume_hud_rect
    if rect and self._volume_hud then
        self._volume_hud:paintTo(bb, x0 + rect.x, y0 + rect.y)
    end
end

return AudiobookPlayer
