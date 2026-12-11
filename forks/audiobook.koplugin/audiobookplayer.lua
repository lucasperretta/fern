--[[--
AudiobookPlayer -- Full-screen overlay widget for standalone audio playback.
Designed for e-ink: large tap targets, minimal refreshes, no images.

Layout:
  [☰]         Title        [spd] [▼] [✕]
  +---------------------------+
  |       Cover art           |
  +---------------------------+
        Chapter / metadata
           3:24 / 12:45
  [======== progress bar =====]
  [⏴30] [⏮] [⏸] [⏭] [30⏵]

Minimized: a small bottom bar with restore + play/pause + title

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
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local ProgressWidget = require("ui/widget/progresswidget")
local RenderText = require("ui/rendertext")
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
    -- Time display mode: "book" = position-in-book, "chapter" = position-in-chapter
    _time_display_mode = "book",
    _current_chapter_start = 0,
    _current_chapter_end = 0,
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
    volume_pct = 100,
    on_sleep_timer_set = nil,
    on_sleep_timer_cancel = nil,
    on_refocus = nil,
    -- TTS read-along: same chrome as aligned overlay, but speed/sleep on the
    -- mini bar instead of SMIL sync-offset nudges, plus a settings picker.
    tts_mode = false,
    on_tts_settings = nil,
    -- Optional player chrome.  large_mini_bar (off by default): a taller
    -- mini bar with bigger tap targets
    -- (_buildLargeMiniBar).  lines_mode (off by default): the full-screen
    -- read-along player shows the narration line by line (previous /
    -- current / next sentence, see setLines) in place of the cover, plus a
    -- sync row.
    large_mini_bar = false,
    lines_mode = false,
    -- TTS read-along only: hide_tts_progress_bar drops the scrubber row from
    -- the full player (the widget still exists for the scrub/seek code).
    show_progress = true,
    -- Reference to the underlying ReaderUI or FileManager widget for event
    -- forwarding when minimized (since UIManager only dispatches to the top
    -- widget, we must manually forward events to the UI below).
    ui_widget = nil,
}

--- The corner player's speed button: width (dp, before scaleBySize) and
--- label size. Wide enough for "1.25×" with room each side.
AudiobookPlayer.CORNER_SPEED_WIDTH = 46
AudiobookPlayer.CORNER_SPEED_FONT = 13
--- The corner player's pill (dp): width of an icon segment (return, skip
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

--- Volume: the grid every change lands on (ten even steps from 0 to 100),
--- how long after the last change the level applies (each apply restarts
--- the audio pipeline), and how long the volume indicator stays up after
--- the last change. The indicator sits this far (dp) above the player.
AudiobookPlayer.VOLUME_STEP = 10
AudiobookPlayer.VOLUME_APPLY_DELAY = 0.6
AudiobookPlayer.VOLUME_INDICATOR_SECONDS = 2
AudiobookPlayer.VOLUME_INDICATOR_GAP = 12

--- speedprefs.lua (quick speeds), speeddial.lua (the speed sheet) and
--- volumeindicator.lua, loaded on first use: a missing file only leaves the
--- narration speed button or the volume indicator out. Tests put stand-ins
--- in AudiobookPlayer.speed_modules.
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

-- Read JPEG width/height from file headers without loading the image.
local function _jpegDimensions(path)
    local f = io.open(path, "rb")
    if not f then return nil, nil end
    local data = f:read(2)
    if data ~= "\xff\xd8" then
        f:close()
        return nil, nil
    end
    while true do
        local marker = f:read(2)
        if not marker then break end
        if marker:byte(1) ~= 0xFF then
            f:close()
            return nil, nil
        end
        local mtype = marker:byte(2)
        while mtype == 0xFF do
            local b = f:read(1)
            if not b then f:close(); return nil, nil end
            mtype = b:byte(1)
        end
        if mtype == 0xD9 then break end -- EOI
        -- markers without payload
        if mtype == 0xD8 or mtype == 0x01 then
            -- continue
        elseif mtype >= 0xD0 and mtype <= 0xD9 then
            -- continue
        else
            local len_b = f:read(2)
            if not len_b or #len_b < 2 then break end
            local len = len_b:byte(1) * 256 + len_b:byte(2)
            -- SOF0 / SOF1 / SOF2 contain dimensions
            if mtype == 0xC0 or mtype == 0xC1 or mtype == 0xC2 then
                local sof = f:read(5)
                if sof and #sof == 5 then
                    local h = sof:byte(2) * 256 + sof:byte(3)
                    local w = sof:byte(4) * 256 + sof:byte(5)
                    f:close()
                    return w, h
                end
                break
            else
                if len > 2 then
                    f:seek("cur", len - 2)
                end
            end
        end
    end
    f:close()
    return nil, nil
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
    -- Do not claim the whole screen / footer while the mini player is up —
    -- otherwise ReaderFooter may skip updates ("lost" status bar).
    self.covers_fullscreen = false
    self.covers_footer = not self:_shouldSitAboveFooter()
    self._return_hint_active = false
    self._tiny = self.start_minimized and not self.tts_mode and self.plugin
        and self.plugin:getSetting("corner_audio_player", false)
    self._rotation_mode = Screen:getRotationMode()
    self:setupUI()
end

function AudiobookPlayer:setupUI()
    local button_size = Screen:scaleBySize(56)
    local spacing = Size.padding.large

    -- ── Top row: chapter list | title | speed | minimize | close ──
    self.chapter_list_button = Button:new{
        text = "☰",
        width = button_size,
        height = button_size,
        text_font_size = 20,
        callback = function() self:onChapterList() end,
        bordersize = 0,
        show_parent = self,
    }

    self.sleep_timer_button = Button:new{
        text = self:_formatSleepTimerText(self._sleep_timer_remaining, self._sleep_timer_active),
        width = button_size,
        height = button_size,
        text_font_size = 20,
        callback = function() self:onSleepTimer() end,
        bordersize = 0,
        show_parent = self,
    }

    self.speed_button = Button:new{
        text = self:_speedText(),
        width = button_size,
        height = button_size,
        text_font_size = 14,
        callback = function() self:onSpeed() end,
        bordersize = 0,
        show_parent = self,
    }

    self.minimize_button = Button:new{
        text = "▼",
        width = button_size,
        height = button_size,
        text_font_size = 20,
        callback = function() self:onMinimize() end,
        bordersize = 0,
        show_parent = self,
    }

    self.close_button = Button:new{
        text = "✕",
        width = button_size,
        height = button_size,
        text_font_size = 22,
        callback = function() self:onClose() end,
        bordersize = 0,
        show_parent = self,
    }

    self.shuffle_button = Button:new{
        text = "⇄",
        width = button_size,
        height = button_size,
        text_font_size = 20,
        callback = function() self:onShuffle() end,
        bordersize = self.shuffle_active and Size.border.default or 0,
        radius = Screen:scaleBySize(4),
        show_parent = self,
    }

    self.loop_button = Button:new{
        text = "⟳",
        width = button_size,
        height = button_size,
        text_font_size = 20,
        callback = function() self:onLoop() end,
        bordersize = self.loop_active and Size.border.default or 0,
        radius = Screen:scaleBySize(4),
        show_parent = self,
    }

    -- Kindle AirPods: reconnect A2DP when the stream goes silent mid-play.
    self.fix_audio_button = Button:new{
        text = _("BT"),
        width = button_size,
        height = button_size,
        text_font_size = 14,
        callback = function() self:onFixAudio() end,
        bordersize = 0,
        show_parent = self,
    }

    -- Count visible buttons for title width calculation
    local visible_buttons = 5 -- chapter_list, sleep_timer, speed, minimize, close
    if self.show_shuffle then visible_buttons = visible_buttons + 1 end
    if self.show_loop then visible_buttons = visible_buttons + 1 end
    if self.show_fix_audio then visible_buttons = visible_buttons + 1 end
    if self.tts_mode then visible_buttons = visible_buttons + 1 end
    self.title_widget = TextWidget:new{
        text = self.title or _("Audiobook"),
        face = Font:getFace("cfont", 18),
        max_width = self.width - button_size * visible_buttons - spacing * visible_buttons,
        truncate_left = true,
    }

    -- Build top row left-to-right explicitly
    local top_row_items = {
        align = "center",
        self.chapter_list_button,
        HorizontalSpan:new{ width = spacing },
        self.sleep_timer_button,
        HorizontalSpan:new{ width = math.floor(spacing / 2) },
    }
    if self.show_shuffle then
        table.insert(top_row_items, self.shuffle_button)
        table.insert(top_row_items, HorizontalSpan:new{ width = math.floor(spacing / 2) })
    end
    if self.show_loop then
        table.insert(top_row_items, self.loop_button)
        table.insert(top_row_items, HorizontalSpan:new{ width = math.floor(spacing / 2) })
    end
    if self.show_fix_audio then
        table.insert(top_row_items, self.fix_audio_button)
        table.insert(top_row_items, HorizontalSpan:new{ width = math.floor(spacing / 2) })
    end
    table.insert(top_row_items, CenterContainer:new{
        dimen = Geom:new{ w = self.title_widget:getSize().w, h = button_size },
        self.title_widget,
    })
    table.insert(top_row_items, HorizontalSpan:new{ width = spacing })
    table.insert(top_row_items, self.speed_button)
    table.insert(top_row_items, HorizontalSpan:new{ width = math.floor(spacing / 2) })
    if self.tts_mode then
        self.settings_button = Button:new{
            text = "⚙",
            width = button_size,
            height = button_size,
            text_font_size = 20,
            callback = function() self:onTtsSettings() end,
            bordersize = 0,
            show_parent = self,
        }
        table.insert(top_row_items, self.settings_button)
        table.insert(top_row_items, HorizontalSpan:new{ width = math.floor(spacing / 2) })
    end
    table.insert(top_row_items, self.minimize_button)
    table.insert(top_row_items, HorizontalSpan:new{ width = math.floor(spacing / 2) })
    table.insert(top_row_items, self.close_button)
    local top_row = HorizontalGroup:new(top_row_items)

    -- ── Cover art placeholder ──
    -- Compute cover frame size dynamically based on the actual image aspect ratio.
    -- The frame is sized to match the image shape, capped at 45% of screen height.
    local padding = Size.padding.small
    local max_cover_h = math.floor(math.min(self.width, self.height) * 0.45)
    local img_w, img_h = nil, nil
    if self.cover_image_path then
        img_w, img_h = _jpegDimensions(self.cover_image_path)
    end
    if img_w and img_h and img_w > 0 and img_h > 0 then
        local avail_w = self.width - padding * 2
        local scale = math.min(avail_w / img_w, max_cover_h / img_h)
        self._cover_width = math.floor(img_w * scale)
        self._cover_height = math.floor(img_h * scale)
    else
        -- Fallback: use a generous square-ish frame when no image is available
        self._cover_width = math.floor(self.width * 0.6)
        self._cover_height = math.min(self._cover_width, max_cover_h)
    end
    if self.lines_mode then
        local is_wide = self.width > self.height
        self._cover_width = self.width - spacing * 4
        -- Portrait also carries the sync row, so leave it room.
        self._cover_height = is_wide and max_cover_h or math.floor(self.height * 0.38)
    else
        self._line_slots = nil
    end

    -- ── Metadata under cover ──
    self.chapter_widget = TextWidget:new{
        text = self.chapter_title or "",
        face = Font:getFace("cfont", 16),
        max_width = self.width - spacing * 4,
        truncate_left = true,
    }

    -- Multi-line filename: wrap into up to 2 lines so long filenames are readable.
    self.output_widget = self:_buildOutputWidget(self.output_name or "")

    -- ── Time display ──
    self.time_widget = TextWidget:new{
        text = self.current_time_str or "0:00 / 0:00",
        face = Font:getFace("cfont", 18),
        max_width = self.width - spacing * 4,
    }

    -- ── Progress bar ──
    local bar_height = Screen:scaleBySize(5)
    local bar_inset = math.max(Screen:scaleBySize(24), math.floor(self.width * 0.1))
    self.progress_bar = ProgressWidget:new{
        width = math.max(1, self.width - 2 * bar_inset),
        height = bar_height,
        percentage = self.progress / 100,
        fillcolor = Blitbuffer.COLOR_BLACK,
        bgcolor = Blitbuffer.COLOR_LIGHT_GRAY,
        bordersize = 0,
        margin_h = 0,
        margin_v = 0,
        radius = math.floor(bar_height / 2),
    }

    self._scrubber_touch_height = Screen:scaleBySize(40)
    self._scrubber_dragging = false
    self._scrubber_drag_pct = nil

    -- ── Playback controls: all same size ──
    self.skip_back_button = Button:new{
        text = "⏴30",
        width = button_size,
        height = button_size,
        text_font_size = 13,
        callback = function() self:onSkipBack() end,
        bordersize = Size.border.thin,
        radius = Screen:scaleBySize(6),
        show_parent = self,
    }

    self.prev_chapter_button = Button:new{
        text = "⏮",
        width = button_size,
        height = button_size,
        text_font_size = 18,
        callback = function() self:onPrevChapter() end,
        bordersize = Size.border.thin,
        radius = Screen:scaleBySize(6),
        show_parent = self,
    }

    self.play_pause_button = Button:new{
        text = self.is_playing and "⏸" or "▶",
        width = button_size,
        height = button_size,
        text_font_size = 28,
        callback = function() self:onPlayPause() end,
        bordersize = Size.border.thin,
        radius = Screen:scaleBySize(6),
        show_parent = self,
    }

    self.next_chapter_button = Button:new{
        text = "⏭",
        width = button_size,
        height = button_size,
        text_font_size = 18,
        callback = function() self:onNextChapter() end,
        bordersize = Size.border.thin,
        radius = Screen:scaleBySize(6),
        show_parent = self,
    }

    self.skip_forward_button = Button:new{
        text = "30⏵",
        width = button_size,
        height = button_size,
        text_font_size = 13,
        callback = function() self:onSkipForward() end,
        bordersize = Size.border.thin,
        radius = Screen:scaleBySize(6),
        show_parent = self,
    }

    -- ── Volume controls (used in both orientations) ──
    self.volume_widget = TextWidget:new{
        text = self:_volumeText(),
        face = Font:getFace("cfont", 16),
    }
    self.vol_minus_button = Button:new{
        text = "−",
        width = button_size,
        height = button_size,
        text_font_size = 24,
        callback = function() self:_applyVolume(-10) end,
        bordersize = Size.border.thin,
        radius = Screen:scaleBySize(6),
        show_parent = self,
    }
    self.vol_plus_button = Button:new{
        text = "+",
        width = button_size,
        height = button_size,
        text_font_size = 24,
        callback = function() self:_applyVolume(10) end,
        bordersize = Size.border.thin,
        radius = Screen:scaleBySize(6),
        show_parent = self,
    }

    local is_landscape = self.width > self.height
    -- Line-by-line view: sync adjusters, same job as the mini bar's − / +.
    local sync_row
    if self.lines_mode and self.on_sync_nudge and not is_landscape then
        self.sync_widget = TextWidget:new{
            text = self:_syncText(),
            face = Font:getFace("cfont", 16),
        }
        local function syncButton(text, delta)
            return Button:new{
                text = text,
                width = button_size,
                height = button_size,
                text_font_size = 24,
                callback = function() self:_nudgeSync(delta) end,
                bordersize = Size.border.thin,
                radius = Screen:scaleBySize(6),
                show_parent = self,
            }
        end
        self.sync_minus_button = syncButton("−", -100)
        self.sync_plus_button = syncButton("+", 100)
        self._sync_label_box = CenterContainer:new{
            dimen = Geom:new{ w = button_size * 3, h = button_size },
            self.sync_widget,
        }
        sync_row = HorizontalGroup:new{
            align = "center",
            self.sync_minus_button,
            HorizontalSpan:new{ width = spacing },
            self._sync_label_box,
            HorizontalSpan:new{ width = spacing },
            self.sync_plus_button,
        }
    else
        self.sync_widget, self.sync_minus_button, self.sync_plus_button = nil, nil, nil
        self._sync_label_box = nil
    end

    local control_row, volume_row
    if is_landscape then
        -- Landscape: single row [-] [<30] [<<] [play] [>>] [30>] [+] [90%]
        -- Transport/volume buttons are centered on the full screen width;
        -- the percentage label sits at the right edge and does not shift the center.
        local inner_span = math.floor(spacing / 2)
        local button_group_w = button_size * 7
            + inner_span * 2
            + spacing * 6
        local vol_w = self.volume_widget:getSize().w
        local right_span = spacing
        local left_span = math.max(0, math.floor((self.width - button_group_w) / 2))
        local mid_span = math.max(0, self.width - left_span - button_group_w - vol_w - right_span)
        control_row = HorizontalGroup:new{
            align = "center",
            HorizontalSpan:new{ width = left_span },
            self.vol_minus_button,
            HorizontalSpan:new{ width = inner_span },
            self.skip_back_button,
            HorizontalSpan:new{ width = spacing },
            self.prev_chapter_button,
            HorizontalSpan:new{ width = spacing * 2 },
            self.play_pause_button,
            HorizontalSpan:new{ width = spacing * 2 },
            self.next_chapter_button,
            HorizontalSpan:new{ width = spacing },
            self.skip_forward_button,
            HorizontalSpan:new{ width = inner_span },
            self.vol_plus_button,
            HorizontalSpan:new{ width = mid_span },
            self.volume_widget,
            HorizontalSpan:new{ width = right_span },
        }
    else
        -- Portrait: separate transport and volume rows
        control_row = HorizontalGroup:new{
            align = "center",
            HorizontalSpan:new{ width = spacing },
            self.skip_back_button,
            HorizontalSpan:new{ width = spacing },
            self.prev_chapter_button,
            HorizontalSpan:new{ width = spacing * 2 },
            self.play_pause_button,
            HorizontalSpan:new{ width = spacing * 2 },
            self.next_chapter_button,
            HorizontalSpan:new{ width = spacing },
            self.skip_forward_button,
            HorizontalSpan:new{ width = spacing },
        }
        volume_row = HorizontalGroup:new{
            align = "center",
            self.vol_minus_button,
            HorizontalSpan:new{ width = spacing * 2 },
            CenterContainer:new{
                dimen = Geom:new{ w = button_size * 2, h = button_size },
                self.volume_widget,
            },
            HorizontalSpan:new{ width = spacing * 2 },
            self.vol_plus_button,
        }
    end

    -- ── Assemble full layout ──
    local cover_container = CenterContainer:new{ dimen = Geom:new{ w = self.width, h = 0 } }
    local content = VerticalGroup:new{
        align = "center",
        VerticalSpan:new{ width = Size.padding.small },
        top_row,
        VerticalSpan:new{ width = self.height * 0.025 },
        cover_container,
        VerticalSpan:new{ width = self.height * 0.015 },
        CenterContainer:new{
            dimen = Geom:new{ w = self.width, h = self.chapter_widget:getSize().h },
            self.chapter_widget,
        },
        VerticalSpan:new{ width = math.floor(self.height * 0.006) },
        CenterContainer:new{
            dimen = Geom:new{ w = self.width, h = self.output_widget:getSize().h },
            self.output_widget,
        },
        VerticalSpan:new{ width = self.height * 0.015 },
        CenterContainer:new{
            dimen = Geom:new{ w = self.width, h = self.time_widget:getSize().h },
            self.time_widget,
        },
    }
    -- In TTS read-along the sentence highlight already shows position, so
    -- hide_tts_progress_bar (show_progress = false) drops the scrubber row.
    -- The widget always exists (scrub/seek code references it); it is simply
    -- not in the visible tree, same convention as PlaybackBar.
    if not (self.tts_mode and self.show_progress == false) then
        table.insert(content, VerticalSpan:new{ width = spacing })
        table.insert(content, CenterContainer:new{
            dimen = Geom:new{ w = self.width, h = bar_height + self._scrubber_touch_height },
            self.progress_bar,
        })
    end
    table.insert(content, VerticalSpan:new{ width = self.height * 0.025 })
    table.insert(content, CenterContainer:new{
        dimen = Geom:new{ w = self.width, h = button_size },
        control_row,
    })
    if not is_landscape then
        table.insert(content,
            VerticalSpan:new{ width = self.height * 0.02 })
        table.insert(content,
            CenterContainer:new{
                dimen = Geom:new{ w = self.width, h = button_size },
                volume_row,
            })
    end
    if sync_row then
        table.insert(content,
            VerticalSpan:new{ width = self.height * 0.02 })
        table.insert(content,
            CenterContainer:new{
                dimen = Geom:new{ w = self.width, h = button_size },
                sync_row,
            })
    end
    table.insert(content, VerticalSpan:new{ width = Size.padding.small })

    -- Keep the scrubber and controls in frame on shorter displays by giving
    -- cover art the height left after the controls and metadata.
    local cover_room = self.height - math.ceil(content:getSize().h)
    local minimum_cover = self.lines_mode and (2 * Size.padding.large + 4) or (2 * padding + 1)
    self._cover_height = math.max(minimum_cover, math.min(cover_room, self._cover_height))
    self.cover_frame = self.lines_mode and self:_buildLinesFrame() or self:_buildCoverFrame()
    cover_container[1] = self.cover_frame
    cover_container.dimen.h = self._cover_height
    content:resetLayout()

    -- Match the reader's configured background color so the player blends with
    -- the user's theme instead of forcing pure white.
    local bg_color = self:_getThemeBackground()
    self[1] = FrameContainer:new{
        width = self.width,
        height = self.height,
        background = bg_color,
        bordersize = 0,
        padding = 0,
        content,
    }

    self.dimen = self[1]:getSize()
    self.dimen.x = 0
    self.dimen.y = 0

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
        -- Corner player: play/pause alone in a circle at the right, the
        -- other controls in one pill to its left, split by thin dividers
        -- (docs/menu-redesign/corner-player.md).
        local size = Screen:scaleBySize(30)
        local seg = Screen:scaleBySize(AudiobookPlayer.CORNER_SEGMENT_WIDTH)
        local bg = self:_getThemeBackground()
        self._corner_button = miniIcon(self._loading_text and "hourglass" or (self.is_playing and "pause" or "play_arrow"),
            size, size, nil, true, bg, AudiobookPlayer.CORNER_PLAY_ICON, math.floor(size / 2))
        self._corner_pad = Screen:scaleBySize(AudiobookPlayer.CORNER_PILL_PAD)
        self._corner_gap = Screen:scaleBySize(AudiobookPlayer.CORNER_GAP)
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

    -- EPUB read-along mode: stay on the book page (highlights + page
    -- follow are the UI) with only the mini bar for transport control,
    -- instead of covering the text with the full-screen player.
    if self.start_minimized then
        self:_applyMinimizedGeometry()
        self:_updateMiniWidgets()
    end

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

--- Bottom inset so the mini player can sit above KOReader's status/progress bar.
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

function AudiobookPlayer:_setTiny(tiny)
    if not self._corner_button or self._tiny == tiny then return end
    local previous = self.dimen:copy()
    self._tiny = tiny
    self.plugin:setSetting("corner_audio_player", tiny, true)
    self:_closeSyncOverlay()
    self:_applyMinimizedGeometry()
    self:_updateMiniWidgets()
    local region = previous:combine(self.dimen)
    UIManager:setDirty("all", function() return "ui", region end)
end

function AudiobookPlayer:onFooterChanged()
    if not (self.visible and self._minimized) then return end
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

--- The corner player's layout, in pixels from its left edge: the pill's
--- segments in order (return, speed, back, forward; each only when shown),
--- the pill's width (0 without segments) and the play/pause circle's x.
--- The pill's end padding belongs to its first and last segments for taps.
function AudiobookPlayer:_cornerLayout()
    local pad = self._corner_pad or 0
    local segs, x = {}, pad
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
    local pill_w = #segs > 0 and x + pad or 0
    local play_x = pill_w > 0 and pill_w + (self._corner_gap or 0) or 0
    return { segs = segs, pill_w = pill_w, play_x = play_x,
        w = play_x + self._corner_button.width }
end

--- The corner control at screen x: "return", "speed", "back", "forward",
--- "play", or nil for the gap between the pill and the circle.
function AudiobookPlayer:_cornerHit(x)
    local layout = self:_cornerLayout()
    local off = x - self.dimen.x
    if off >= layout.play_x then return "play" end
    if off >= layout.pill_w then return nil end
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
    self.covers_footer = not self._tiny and not self:_shouldSitAboveFooter()
    local w = self._tiny and self:_cornerLayout().w or self.width
    local h = self._tiny and self._corner_button.height or self._mini_height
    self.dimen.w, self.dimen.h = w, h
    self:refreshCornerOpacity()
    local inset = self._tiny and Screen:scaleBySize(6) or 0
    self.dimen.x, self.dimen.y = self.width - w - inset, self.height - self:_statusBarInset() - h - inset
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

function AudiobookPlayer:onMinimize()
    self._scrubber_dragging = false
    self._scrubber_drag_pct = nil
    self:_updateMiniWidgets()
    -- Shrink dimen to only cover the mini bar area at the bottom
    -- so touch events pass through to the rest of the screen.
    self:_applyMinimizedGeometry()
    logger.warn("AudiobookPlayer: minimized, dimen=",
        self.dimen.x, self.dimen.y, self.dimen.w, self.dimen.h)
    -- Full refresh to erase the full-screen player image and redraw only the
    -- mini bar, avoiding a ghost of the full player controls on e-ink.
    UIManager:setDirty("all", "full")
    if self.on_minimize then self.on_minimize() end
end

function AudiobookPlayer:_restore()
    -- TTS read-along has no full-screen player: the mini bar is the whole UI.
    if self.tts_mode then return end
    -- The nudge box is positioned relative to the mini bar; drop it instead
    -- of leaving it floating over the expanded player.
    self:_closeSyncOverlay()
    self._minimized = false
    self.alpha = nil
    -- A hold in progress cannot outlive the bar it started on.
    self._hold_on_bar = nil
    self._scrubber_dragging = false
    self._scrubber_drag_pct = nil
    -- Full-screen player covers the book (and status bars) while expanded.
    self.covers_fullscreen = true
    self.covers_footer = true
    -- Restore dimen to full screen so we receive all events again
    self.dimen.w, self.dimen.h = self.width, self.height
    self.dimen.x, self.dimen.y = 0, 0
    UIManager:setDirty("all", "full")
end

function AudiobookPlayer:onChapterList()
    if not self.on_chapter_list then return end
    local cb = self.on_chapter_list
    -- Boox crashes when a second top-level dialog is stacked on the fullscreen
    -- player (covers_fullscreen + OpenGL).  Collapse to the mini bar first,
    -- then open the chapter picker on the next tick.
    if not self._minimized then
        pcall(function() self:onMinimize() end)
    end
    if self._chapter_list_action then UIManager:unschedule(self._chapter_list_action) end
    self._chapter_list_action = function()
        self._chapter_list_action = nil
        if not UIManager:isWidgetShown(self) then return end
        local ok, err = pcall(cb)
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
    -- Narration: the Playback speed dial. Text-to-speech keeps the dialog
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
        _plugin_chrome = true,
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
--- to the slowest. A double tap steps twice.
function AudiobookPlayer:_onSpeedTap(steps)
    local SpeedPrefs = AudiobookPlayer.speedModule("speedprefs")
    if not SpeedPrefs then return end
    local v = self.playback_speed or 1.0
    for _i = 1, steps or 1 do
        v = SpeedPrefs.nextQuick(self.plugin, v)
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
            -- Above the bar or the corner player; the full-screen player
            -- leaves the sheet its own place.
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
    if self.speed_button then self.speed_button:setText(text, self.speed_button.width) end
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
    local region
    if self._minimized and self._tiny then
        region = self:_cornerSpeedRect()
    elseif self._minimized then
        region = self._mini_speed and self._mini_speed.dimen
    else
        region = self.speed_button and self.speed_button.dimen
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
    local txt = self.is_playing and "⏸" or "▶"
    if self.play_pause_button then
        self.play_pause_button:setText(txt, self.play_pause_button.width)
    end
    self:_updateMiniPlayIcon()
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
    else
        self:_dirtyChrome(self.play_pause_button and self.play_pause_button.dimen)
    end
end

--- Refresh a rectangle. Never fall back to the whole mini bar for a clock
--- tick: that full-bar repaint every second is what made e-ink flash the
--- entire chrome (and ghost a second bar over KOReader's footer).
function AudiobookPlayer:_dirtyChrome(region)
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

--- Show a loading line (e.g. "Loading 12 / 73") where the clock sits, so
--- the book stays readable while the audiobook loads. nil clears it.
function AudiobookPlayer:setLoadingText(text)
    if text == self._loading_text then return end
    local loading_changed = (self._loading_text ~= nil) ~= (text ~= nil)
    self._loading_text = text
    self.current_time_str = text or ""
    if self.time_widget then self.time_widget:setText(self.current_time_str) end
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
    UIManager:setDirty(self, self:_isEink() and "fast" or "ui")
end

--- @param scope string|nil  what current/total cover, for the speed dial's
---   time left: "chapter" (read-along), "book" (one audio file), nil (one
---   part of several: no time left is shown)
function AudiobookPlayer:updateTimeDisplay(current_sec, total_sec, force, scope)
    -- Pollers must not overwrite the loading line with 0:00 / 0:00.
    if self._loading_text then return end
    -- Kept for the speed dial's time left (_timeLeftAt).
    self._clock_pos, self._clock_dur, self._clock_scope = current_sec, total_sec, scope
    local text
    if self._time_display_mode == "chapter" and self._current_chapter_end > self._current_chapter_start then
        local chapter_pos = math.max(0, current_sec - self._current_chapter_start)
        local chapter_dur = self._current_chapter_end - self._current_chapter_start
        text = self:_formatTime(chapter_pos) .. " / " .. self:_formatTime(chapter_dur)
    else
        text = self:_formatTime(current_sec) .. " / " .. self:_formatTime(total_sec)
    end
    if text == self.current_time_str and not force then return end
    self.current_time_str = text
    self.time_widget:setText(text)
    if self._mini_time then
        self:_fitMiniTime(text)
    end
    if self._tiny and self._minimized then return end
    if self._minimized then
        self:_dirtyChrome(self:_miniTimeDirtyRegion())
    else
        self:_dirtyChrome(self.time_widget and self.time_widget.dimen)
    end
end

function AudiobookPlayer:updateProgress(progress, force)
    -- Suppress poller updates while user is dragging the scrubber
    if self._scrubber_dragging then return end
    if progress == self.progress and not force then return end
    self.progress = progress
    self.progress_bar:setPercentage(progress / 100)
    -- The mini chrome has no scrubber: the ticking clock IS the progress
    -- display. Dirtying the whole bar here repainted all of it every 1%.
    if self._minimized then return end
    self:_dirtyChrome(self.progress_bar and self.progress_bar.dimen)
end

function AudiobookPlayer:updateChapterTitle(title)
    if title and title ~= self.chapter_title then
        self.chapter_title = title
        if self.chapter_widget then
            self.chapter_widget:setText(title)
        end
        -- Mini bar prefers chapter_title for read-aloud (see _updateMiniWidgets).
        if self._mini_title then
            self:_updateMiniWidgets()
        end
        if self._tiny and self._minimized then return end
        if self._minimized then
            self:_dirtyChrome(self._mini_title and self._mini_title.dimen
                or self:_miniTimeDirtyRegion())
        else
            self:_dirtyChrome(self.chapter_widget and self.chapter_widget.dimen)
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
    if self._sleep_timer_active == was_active or not self.sleep_timer_button then return end

    local button = self.sleep_timer_button
    button:setText(self:_formatSleepTimerText(self._sleep_timer_remaining, self._sleep_timer_active), button.width)
    if not self._minimized and self.visible and not self.suppressed and UIManager:isWidgetShown(self) then
        UIManager:setDirty(self, function()
            return "ui", button.dimen or self.dimen
        end)
    end
end

function AudiobookPlayer:onSleepTimer()
    if self._sleep_timer_active then
        local ConfirmBox = require("ui/widget/confirmbox")
        UIManager:show(ConfirmBox:new{
            text = T(_("Sleep timer active.\nTime remaining: %1\n\nCancel the timer?"), self:_formatSleepTimerRemaining(self._sleep_timer_remaining)),
            ok_text = _("Cancel"),
            cancel_text = _("Keep"),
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
                info_text = _("Select minutes."),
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
    if self.title_widget then
        self.title_widget:setText(self.title)
        UIManager:setDirty(self, function()
            return "ui", self.title_widget.dimen
        end)
    end
end

function AudiobookPlayer:setShuffleActive(active)
    if self.shuffle_button then
        self.shuffle_button.bordersize = active and Size.border.default or 0
        self.shuffle_button:init()
        UIManager:setDirty(self, function()
            return "ui", self.shuffle_button.dimen
        end)
    end
end

function AudiobookPlayer:setLoopActive(active)
    if self.loop_button then
        self.loop_button.bordersize = active and Size.border.default or 0
        self.loop_button:init()
        UIManager:setDirty(self, function()
            return "ui", self.loop_button.dimen
        end)
    end
end

function AudiobookPlayer:_buildOutputWidget(name)
    local max_w = self.width - Size.padding.small * 4
    local face = Font:getFace("cfont", 12)
    -- Simple word-wrap: split into up to 2 lines at word boundaries.
    local lines = {}
    if name and name ~= "" then
        local words = {}
        for w in name:gmatch("%S+") do
            table.insert(words, w)
        end
        local line1, line2 = "", ""
        for i, w in ipairs(words) do
            local test = line1 .. (line1 ~= "" and " " or "") .. w
            local tw = RenderText:sizeUtf8Text(0, max_w, face, test, true).x
            if tw <= max_w then
                line1 = test
            else
                -- remaining words go to line 2
                line2 = table.concat(words, " ", i)
                break
            end
        end
        if line1 ~= "" then table.insert(lines, line1) end
        if line2 ~= "" then
            local tw = RenderText:sizeUtf8Text(0, max_w, face, line2, true).x
            if tw > max_w then
                -- Truncate with ellipsis if still too long
                line2 = line2:sub(1, math.floor(#line2 * 0.8)) .. "…"
            end
            table.insert(lines, line2)
        end
    end
    if #lines == 0 then
        lines = { name or "" }
    end
    local widgets = {}
    for _, line in ipairs(lines) do
        table.insert(widgets, TextWidget:new{
            text = line,
            face = face,
            max_width = max_w,
        })
    end
    local vg = VerticalGroup:new{ align = "center" }
    for _, w in ipairs(widgets) do
        table.insert(vg, w)
    end
    return vg
end

function AudiobookPlayer:updateOutputName(name)
    if name and name ~= self.output_name then
        self.output_name = name
        self.output_widget = self:_buildOutputWidget(name)
        if self._minimized then
            self:_updateMiniWidgets()
            UIManager:setDirty(self, function()
                return "ui", self.dimen
            end)
        else
            UIManager:setDirty(self, function()
                return "ui", self.output_widget and self.output_widget.dimen or self.dimen
            end)
        end
    end
end

function AudiobookPlayer:_buildCoverFrame()
    local cover_height = self._cover_height or math.floor(math.min(self.width, self.height) * 0.32)
    local cover_width = self._cover_width or math.floor(cover_height * 0.75)

    -- Cache cover frames by path + dimensions so rotation does not re-decode and
    -- re-scale the image every time.
    local cache_key = string.format("%s|%dx%d", self.cover_image_path or "", cover_width, cover_height)
    if self._cover_frame_cache and self._cover_frame_cache[cache_key] then
        return self._cover_frame_cache[cache_key]
    end

    local frame
    if self.cover_image_path then
        local padding = Size.padding.small
        local max_w = cover_width - padding * 2
        local max_h = cover_height - padding * 2

        -- Let ImageWidget auto-scale the image to fit inside max_w x max_h
        -- without cropping.  scale_factor = 0 uses math.min so the entire
        -- image is visible, centered with blank space on the shorter side.
        local scale_factor = 0

        local function try_image(path)
            local widget = ImageWidget:new{
                file = path,
                width = max_w,
                height = max_h,
                scale_factor = scale_factor,
            }
            -- Force an early render so image-cache exhaustion is caught here
            -- instead of during the widget paint cycle (which would crash).
            widget:getSize()
            return widget
        end

        local ok, image_widget = pcall(try_image, self.cover_image_path)

        -- If the full-size cover exhausted KOReader's image cache, try a
        -- small thumbnail generated by ffmpeg (fits in ~200 kB vs ~4 MB).
        if not ok or not image_widget then
            local thumb_path = self.cover_image_path .. ".thumb.jpg"
            local ffmpeg_cmd = string.format(
                '"plugins/audiobook.koplugin/bin/ffmpeg" -y -i "%s" -vf "scale=300:-1" -q:v 2 -f image2 -vframes 1 "%s" 2>/dev/null',
                self.cover_image_path:gsub('"', '\\"'),
                thumb_path:gsub('"', '\\"')
            )
            os.execute(ffmpeg_cmd)
            local f = io.open(thumb_path, "r")
            if f then
                f:close()
                ok, image_widget = pcall(try_image, thumb_path)
            end
        end

        if ok and image_widget then
            frame = FrameContainer:new{
                width = cover_width,
                height = cover_height,
                background = self:_getThemeBackground(),
                bordersize = 0,
                padding = 0,
                CenterContainer:new{
                    dimen = Geom:new{ w = cover_width, h = cover_height },
                    image_widget,
                },
            }
        end
    end

    if not frame then
        -- Fallback: placeholder inside a framed box that blends with the theme
        local inner_widget = TextWidget:new{
            text = "♪",
            face = Font:getFace("cfont", 36),
        }
        frame = FrameContainer:new{
            width = cover_width,
            height = cover_height,
            background = self:_getThemeBackground(),
            bordersize = Size.border.thin,
            radius = Screen:scaleBySize(4),
            padding = 0,
            CenterContainer:new{
                dimen = Geom:new{ w = cover_width, h = cover_height },
                inner_widget,
            },
        }
    end

    if not self._cover_frame_cache then self._cover_frame_cache = {} end
    self._cover_frame_cache[cache_key] = frame
    return frame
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
--- list lacks (buttons added in a later version) keep their default side.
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
    UIManager:setDirty(self, function() return "ui", self.dimen end)
end

--- Remember the bar's centre stack (title over clock). It places each line
--- once, from that line's width at the time, so a line whose text changes is
--- drawn from the old place: a clock that started empty ran from the middle
--- and was cut off under the buttons. Place the lines again on a change.
function AudiobookPlayer:_keepMiniCenter(stack)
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
        local by_id = {
            play = self._mini_play_pause,
            chapters = self._mini_chapters,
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

--- Shift the read-along highlight timing by delta_ms.  Minimized: the new
--- value shows in an overlay above the bar.  Full screen (line-by-line
--- view): the label between the sync buttons updates in place.
function AudiobookPlayer:_nudgeSync(delta_ms)
    if not self.on_sync_nudge then return end
    local v = self.on_sync_nudge(delta_ms)
    if not v then return end
    if self.sync_widget then
        self.sync_widget:setText(self:_syncText(v))
    end
    if self._minimized then
        local ok, err = pcall(self._showSyncOverlay, self, v)
        if not ok then logger.err("AudiobookPlayer: sync overlay failed:", err) end
    elseif self._sync_label_box then
        UIManager:setDirty(self, function()
            return "fast", self._sync_label_box.dimen
        end)
    end
end

--- One wrapped, centered line of the line-by-line view.  Text taller than
--- its slot is cut with an ellipsis rather than spilling into its neighbours.
function AudiobookPlayer:_makeLineWidget(i, text)
    local spec = self._line_specs[i]
    local function build(height)
        return TextBoxWidget:new{
            text = text or "",
            face = Font:getFace("cfont", spec.size),
            bold = spec.bold,
            fgcolor = spec.color,
            bgcolor = self:_getThemeBackground(),
            width = self._cover_width,
            alignment = "center",
            height = height,
            height_adjust = height and true or false,
            height_overflow_show_ellipsis = height and true or false,
        }
    end
    local w = build(nil)
    if w:getSize().h > spec.h then
        w:free()
        w = build(spec.h)
    end
    return w
end

--- Line-by-line view: the sentence being narrated, large and bold, with the
--- previous and next sentences in gray above and below it.
function AudiobookPlayer:_buildLinesFrame()
    local h = self._cover_height
    local gap = Size.padding.large
    local side_h = math.floor(h * 0.22)
    self._line_specs = {
        { size = 17, color = Blitbuffer.COLOR_DARK_GRAY, h = side_h },
        { size = 26, bold = true, color = Blitbuffer.COLOR_BLACK, h = h - side_h * 2 - gap * 2 },
        { size = 17, color = Blitbuffer.COLOR_DARK_GRAY, h = side_h },
    }
    local lines = self._lines or {}
    self._line_slots = {}
    local group = VerticalGroup:new{ align = "center" }
    for i = 1, 3 do
        self._line_slots[i] = CenterContainer:new{
            dimen = Geom:new{ w = self._cover_width, h = self._line_specs[i].h },
            self:_makeLineWidget(i, lines[i]),
        }
        if i > 1 then
            table.insert(group, VerticalSpan:new{ width = gap })
        end
        table.insert(group, self._line_slots[i])
    end
    return FrameContainer:new{
        background = self:_getThemeBackground(),
        bordersize = 0,
        padding = 0,
        group,
    }
end

--- Show the narration's previous, current and next sentence (lines_mode).
function AudiobookPlayer:setLines(prev, cur, nxt)
    local lines = { prev or "", cur or "", nxt or "" }
    local old = self._lines
    if old and old[1] == lines[1] and old[2] == lines[2] and old[3] == lines[3] then return end
    self._lines = lines
    if not self._line_slots then return end
    for i = 1, 3 do
        if not old or old[i] ~= lines[i] then
            local slot = self._line_slots[i]
            local stale = slot[1]
            slot[1] = self:_makeLineWidget(i, lines[i])
            if stale and stale.free then stale:free() end
        end
    end
    if self.visible and not self._minimized and not self.suppressed then
        UIManager:setDirty(self, function()
            return "ui", self.cover_frame and self.cover_frame.dimen or nil
        end)
    end
end

function AudiobookPlayer:setCoverImage(path)
    self.cover_image_path = path
    self._cover_frame_cache = nil
    -- Rebuild the cover frame widget
    if self.cover_frame then
        self.cover_frame = self:_buildCoverFrame()
        -- Rebuild the main layout with the new cover frame
        self:setupUI()
        -- Restore other state
        if self.chapter_title and self.chapter_title ~= "" then
            self.chapter_widget:setText(self.chapter_title)
        end
        if self.output_name and self.output_name ~= "" then
            self.output_widget = self:_buildOutputWidget(self.output_name)
        end
        self.time_widget:setText(self.current_time_str or "0:00 / 0:00")
        self.progress_bar:setPercentage((self.progress or 0) / 100)
        self.play_pause_button:setText(self.is_playing and "⏸" or "▶", self.play_pause_button.width)
        self.speed_button:setText(self:_speedText(), self.speed_button.width)
        UIManager:setDirty(self, "ui")
    end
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

function AudiobookPlayer:_volumeText()
    return string.format("♪ %d%%", self.volume_pct or 100)
end

--- The one entry point for a narration volume change: the page buttons
--- (pagebuttons.lua), the player's ♪ buttons and the bar's volume buttons
--- all call it. The level moves by delta percent on the VOLUME_STEP grid
--- (0, 10, ... 100: ten even steps; a level saved off the grid moves to the
--- next grid value in the pressed direction), clamped to 0..100, and the volume
--- indicator shows it every time, also at a limit where nothing changes.
--- Non-Android backends debounce the apply (each apply restarts the audio
--- pipeline): presses closer than VOLUME_APPLY_DELAY apart restart it once,
--- after the last one. Android applies live.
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
        if self.volume_widget then
            self.volume_widget:setText(self:_volumeText())
            if not self._minimized and self.visible and not self.suppressed then
                UIManager:setDirty(self, function()
                    return "ui", self.volume_widget.dimen
                end)
            end
        end
    end
    self:showVolumeIndicator()
    if pct == old then return pct end

    local live = Device.isAndroid and Device:isAndroid()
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
    if self.volume_widget then
        self.volume_widget:setText(self:_volumeText())
        if not self._minimized and self.visible and not self.suppressed then
            UIManager:setDirty(self, function()
                return "ui", self.volume_widget.dimen
            end)
        end
    end
    if changed and not quiet then self:showVolumeIndicator() end
end

--- Where the volume indicator goes: centered, just above the corner player
--- or the bar; on the full-screen player, centered on the cover (else in
--- the upper third).
function AudiobookPlayer:_volumeIndicatorRect()
    local size = self._volume_hud:getSize()
    local x = math.floor((self.width - size.w) / 2)
    local y
    local cover = not self._minimized and self.cover_frame and self.cover_frame.dimen
    if self._minimized then
        y = self.dimen.y - size.h - Screen:scaleBySize(AudiobookPlayer.VOLUME_INDICATOR_GAP)
    elseif cover and cover.x and cover.w and cover.h and cover.w >= size.w and cover.h >= size.h then
        x = cover.x + math.floor((cover.w - size.w) / 2)
        y = cover.y + math.floor((cover.h - size.h) / 2)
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

--- The open book the corner player sits on, when the book is the
--- full-screen window under it. Nil over the full-screen player, Home or
--- another full-screen window, and while a book closes.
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
--- (2-reader-close-refresh.lua). Elsewhere (the full-screen player, Home)
--- only the indicator's box flashes. Each change while it shows keeps its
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

function AudiobookPlayer:_xToPercentage(x, clamp)
    if not self.progress_bar or not self.progress_bar.dimen then return nil end
    local bar_left = self.progress_bar.dimen.x
    local bar_width = self.progress_bar.dimen.w
    if not bar_left or not bar_width or bar_width <= 0 then return nil end
    local pct = (x - bar_left) / bar_width
    if not clamp and (pct < 0 or pct > 1) then return nil end
    return math.max(0, math.min(1, pct))
end

function AudiobookPlayer:_updateScrubberPreview(x)
    local pct = self:_xToPercentage(x, self._scrubber_dragging)
    if not pct then return false end
    self._scrubber_drag_pct = pct
    self.progress_bar:setPercentage(pct)
    -- Use "fast" mode for drag updates: it refreshes the entire widget
    -- region more thoroughly than "ui", which reduces ghosting on e-ink
    -- screens during rapid scrubber movements.
    UIManager:setDirty(self, "fast")
    return true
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
        if self._minimized then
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
-- instead of expanding the full player.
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
    if self._minimized and not self._tiny then
        self:_updateMiniWidgets()
        UIManager:setDirty(self, function()
            return "ui", self.dimen
        end)
    end
end

-- Show / hide
function AudiobookPlayer:show()
    self.visible = true
    -- If setupUI already minimized us (read-along mode), keep it minimized
    -- and avoid a disruptive full-screen flash.
    UIManager:show(self, self._minimized and "ui" or "full")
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
    -- Stop the TTS context cycler so it does not keep a timer alive (and
    -- touch a widget that is being torn down).
    self._tts_info_active = false
    self:_closeSyncOverlay()
    -- Usually after the engine stopped: a speed still waiting is saved for
    -- the next start (see requestSpeed).
    self:flushSpeed()
    self:_closeSpeedDial()
    UIManager:close(self)
    UIManager:setDirty("all", "full")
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
                        -- The gap between the pill and the circle.
                        return self:_dispatchGestureBelow(event)
                    end
                    if hit == "return" then
                        if ges.ges == "hold" then
                            self._hold_on_bar = true
                        elseif ges.ges == "tap" or ges.ges == "double_tap" then
                            local d = self.dimen
                            -- Its whole old target, with the pill's end padding.
                            local area = { x = d.x, y = d.y, h = d.h,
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
                        elseif not self._loading_text and (ges.ges == "tap" or ges.ges == "double_tap") then
                            if hit == "back" then
                                self:onSkipBack(self:_cornerSkipSeconds("back"))
                            else
                                self:onSkipForward(self:_cornerSkipSeconds("forward"))
                            end
                        end
                    elseif ges.ges == "hold" then
                        self._hold_on_bar = true
                        self:_setTiny(false)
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
                    -- While browsing away from the narration page, a tap on
                    -- the unused mini-bar area means "return to read-aloud"
                    -- (same as ○), not "expand full player".
                    if self._return_hint_active and self.on_refocus then
                        logger.warn("ABP: return-hint bar tap -> refocus")
                        self:onRefocus()
                        return true
                    end
                    -- TTS has no full-screen player: a tap on empty bar space
                    -- does nothing.  Audiobook / music expand to the player.
                    if not self.tts_mode then
                        self:_restore()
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

    local arg1 = event.args and event.args[1]
    if event.handler == "onGesture" or (type(arg1) == "table" and arg1.ges) then
        local ges = type(arg1) == "table" and arg1 or nil
        if ges and self.plugin and self.plugin.session_recorder then
            self.plugin.session_recorder:recordGesture(ges, "audiobookplayer")
        end
        if not ges then return false end

        -- DEBUG: log every gesture we receive
        logger.warn("ABP gesture:", ges.ges,
            "pos=", ges.pos and (tostring(ges.pos.x) .. "," .. tostring(ges.pos.y)) or "nil",
            "minimized=", self._minimized,
            "dragging=", self._scrubber_dragging)

        -- Let hold pass through unconditionally.
        -- Swipe is treated as a release when we're in the middle of a drag.
        if ges.ges == "hold" then
            return false
        end
        if ges.ges == "swipe" and self._scrubber_dragging then
            -- Gesture detector sometimes emits swipe instead of pan_release.
            -- Treat it as a release and perform the seek.
            logger.warn("ABP swipe while dragging -> seek")
            self._scrubber_dragging = false
            if self._scrubber_drag_pct and self.on_seek then
                self:onSeek(self._scrubber_drag_pct)
                self._scrubber_drag_pct = nil
            end
            return true
        end

        -- Pan / hold_pan on progress bar: visual drag preview
        -- NOTE: hold_pan is what KOReader emits for press-and-drag on e-ink.
        -- pan is what KOReader emits for quick drags (move > PAN_THRESHOLD while down).
        if (ges.ges == "pan" or ges.ges == "hold_pan") and ges.pos then
            if self.progress_bar and self.progress_bar.dimen then
                local bar_y = self.progress_bar.dimen.y
                local bar_h = self.progress_bar.dimen.h
                local in_zone = ges.pos.y >= bar_y - self._scrubber_touch_height / 2
                    and ges.pos.y <= bar_y + bar_h + self._scrubber_touch_height / 2
                logger.warn("ABP pan/hold_pan bar_y=", bar_y, "bar_h=", bar_h,
                    "touch_h=", self._scrubber_touch_height,
                    "in_zone=", in_zone, "dragging=", self._scrubber_dragging)
                if in_zone and self:_updateScrubberPreview(ges.pos.x) then
                    self._scrubber_dragging = true
                    return true
                end
            else
                logger.warn("ABP pan/hold_pan NO progress_bar.dimen")
            end
        end

        -- Pan release / hold release on progress bar: perform seek
        if (ges.ges == "pan_release" or ges.ges == "hold_release")
            and self._scrubber_dragging then
            self._scrubber_dragging = false
            if self._scrubber_drag_pct and self.on_seek then
                self:onSeek(self._scrubber_drag_pct)
                self._scrubber_drag_pct = nil
            end
            return true
        end

        -- Tap handling
        -- Two quick presses of a sync button arrive as one double_tap.
        if ges.ges == "double_tap" and ges.pos then
            for _i, b in ipairs{ self.sync_minus_button, self.sync_plus_button } do
                if self:_isTapOnWidget(ges.pos, b) then
                    b.callback()
                    b.callback()
                    return true
                end
            end
        end

        if ges.ges == "tap" and ges.pos then
            -- If we were dragging and got a tap instead of pan_release, complete the seek
            -- only if the tap is on or near the progress bar.  Otherwise cancel the drag.
            if self._scrubber_dragging then
                local on_bar = false
                if self.progress_bar and self.progress_bar.dimen then
                    local bar_y = self.progress_bar.dimen.y
                    local bar_h = self.progress_bar.dimen.h
                    on_bar = ges.pos.y >= bar_y - self._scrubber_touch_height
                        and ges.pos.y <= bar_y + bar_h + self._scrubber_touch_height
                end
                if on_bar then
                    self._scrubber_dragging = false
                    local pct = self:_xToPercentage(ges.pos.x, true)
                    if pct and self.on_seek then
                        self:onSeek(pct)
                        self._scrubber_drag_pct = nil
                    end
                    return true
                else
                    -- Cancel the stale drag
                    self._scrubber_dragging = false
                    self._scrubber_drag_pct = nil
                end
            end

            -- Check if tap is inside any button
            local buttons = {
                self.play_pause_button, self.skip_back_button, self.skip_forward_button,
                self.prev_chapter_button, self.next_chapter_button,
                self.speed_button, self.close_button, self.minimize_button,
                self.chapter_list_button, self.sleep_timer_button,
                self.vol_minus_button, self.vol_plus_button,
                self.settings_button,
            }
            if self.sync_minus_button then
                table.insert(buttons, self.sync_minus_button)
                table.insert(buttons, self.sync_plus_button)
            end
            if self.show_shuffle and self.shuffle_button then
                table.insert(buttons, self.shuffle_button)
            end
            if self.show_loop and self.loop_button then
                table.insert(buttons, self.loop_button)
            end
            for _, btn in ipairs(buttons) do
                if self:_isTapOnWidget(ges.pos, btn) then
                    return InputContainer.handleEvent(self, event)
                end
            end

            -- Check time widget tap (toggle book/chapter time display)
            if self.time_widget and self.time_widget.dimen then
                if self:_isTapOnWidget(ges.pos, self.time_widget) then
                    self._time_display_mode = (self._time_display_mode == "book")
                        and "chapter" or "book"
                    -- Force a time refresh on next poller tick by clearing cached string
                    self.current_time_str = nil
                    return true
                end
            end

            -- Check progress bar area (tap to seek)
            if self.progress_bar and self.progress_bar.dimen then
                local bar_y = self.progress_bar.dimen.y
                local bar_h = self.progress_bar.dimen.h
                if ges.pos.y >= bar_y - self._scrubber_touch_height / 2
                    and ges.pos.y <= bar_y + bar_h + self._scrubber_touch_height / 2 then
                    local pct = self:_xToPercentage(ges.pos.x)
                    if pct then
                        self:onSeek(pct)
                        return true
                    end
                end
            end

            -- Tap outside any control: do nothing (only X closes)
            return true
        end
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
    if not widget or not widget.dimen then return false end
    local d = widget.dimen
    return pos.x >= d.x and pos.x <= d.x + d.w
        and pos.y >= d.y and pos.y <= d.y + d.h
end

function AudiobookPlayer:_doRebuild(new_w, new_h)
    -- Preserve state across the rebuild
    local was_minimized = self._minimized
    local was_playing = self.is_playing
    local title = self.title
    local chapter = self.chapter_title
    local output = self.output_name
    local progress = self.progress
    local time_str = self.current_time_str
    local speed = self.playback_speed
    local cover_path = self.cover_image_path
    -- Re-derive dimensions from the (potentially rotated) screen
    self.width = new_w
    self.height = new_h
    self._rotation_mode = Screen:getRotationMode()
    -- Its rectangle belongs to the old geometry; reopen on the next nudge.
    self:_closeSyncOverlay()
    -- Rebuild the UI tree with new dimensions
    self:setupUI()
    -- Restore state into the fresh widgets
    self.is_playing = was_playing
    self.title = title
    self.chapter_title = chapter
    self.output_name = output
    self.progress = progress
    self.current_time_str = time_str
    self.playback_speed = speed
    self.cover_image_path = cover_path
    self.play_pause_button:setText(was_playing and "⏸" or "▶", self.play_pause_button.width)
    if chapter and chapter ~= "" then self.chapter_widget:setText(chapter) end
    if output and output ~= "" then self.output_widget = self:_buildOutputWidget(output) end
    self.time_widget:setText(time_str or "0:00 / 0:00")
    self.progress_bar:setPercentage((progress or 0) / 100)
    self.speed_button:setText(self:_speedText(), self.speed_button.width)
    if self.sleep_timer_button then
        self.sleep_timer_button:setText(
            self:_formatSleepTimerText(self._sleep_timer_remaining, self._sleep_timer_active),
            self.sleep_timer_button.width)
    end
    self:_updateMiniWidgets()
    -- Position at the correct coordinates for the new dimensions
    self.visible = true
    if was_minimized then
        self:_applyMinimizedGeometry()
    else
        self._minimized = false
        self.alpha = nil
        self.covers_fullscreen = true
        self.covers_footer = true
        self.dimen.h = self.height
        self.dimen.y = 0
    end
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
    UIManager:show(self, "ui")
    UIManager:setDirty(self, "ui")
    return true
end

function AudiobookPlayer:onCloseWidget()
    self:_dropReturnSwallow()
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

--- Paint the corner player at (x, y): the pill with its segments and
--- dividers, then the play/pause circle.
function AudiobookPlayer:_paintCorner(bb, x, y)
    local layout = self:_cornerLayout()
    if layout.pill_w > 0 then
        if self._corner_pill then
            self._corner_pill.width = layout.pill_w
            self._corner_pill:paintTo(bb, x, y)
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
    if self._minimized then
        -- Draw only the mini player bar at bottom (optionally above status bar).
        -- UIManager's window.y for this widget is always 0 (set when first shown),
        -- so we must add the bottom offset ourselves.
        x, y = x0 + self.dimen.x, y0 + self.dimen.y
        if not self._tiny then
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
    elseif self[1] and self[1].paintTo then
        self[1]:paintTo(bb, x0, y0)
    end
    -- The volume indicator, opaque over everything the player drew.
    local rect = self._volume_hud_rect
    if rect and self._volume_hud then
        self._volume_hud:paintTo(bb, x0 + rect.x, y0 + rect.y)
    end
end

return AudiobookPlayer
