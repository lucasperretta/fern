# 🎧 Reader audio dialogs

The double-tap action is the fork's aligned playback action. It carries the selected sentence and book through the route check. If usable stereo is already present, playback starts directly. Play and double-tap keep the requested start while **Choose a device** is open. Opening the dialog to manage headphones never queues narration.

| Situation | Behavior |
| --- | --- |
| Double-tap without a usable stereo route | One opaque rounded dialog over the same reading page with the shared status bar. Paired and discovered headphones use their existing names. Tapping a row starts that exact connection. Scan is a separate secondary action. |
| Waiting for the selected route | Reuse the dialog for one short status line and Cancel. Check for a ready stereo output once a second while a start is pending. Cancel, a newer request, book close, Bluetooth Off or suspend invalidates the outstanding sentence before a late result can start it. |
| Stereo confirmed | If any headphones become ready, stop any other scan or pairing, dismiss the dialog and start the requested narration once. A manual connection without a waiting start returns to the reader. |
| Connection failure | The same dialog shows the observed failure ("Stereo audio unavailable", or "Pairing didn't finish" when pairing was refused) with Retry and Choose another pair. The sentence stays queued while the request is valid. A late stereo connection can still start it. |
| No known device; discovery; radio power failure | Show Scan, then return to discovered devices, or report failed power-on with Kobo Home guidance. Disable repeated scans while an attempt is active. Distinguish pairing, link, and usable stereo. Device management, held Disconnect/Forget and confirmation for Forget device… stay in Bluetooth settings. |
| Narration speed | See [Narration speed](#-narration-speed). |
| Page buttons while listening | See [Page buttons control audio](#-page-buttons-control-audio). |
| Surrounding text and Dim text | See [Surrounding text](#-surrounding-text). |
| Existing player controls | Keep the minified player and bottom player usable directly. Text-to-speech keeps its speed popup with 0.05 and 0.1 increments, five presets and 0.25–2× bounds. Sleep timer has its own window: six lengths, − and + in steps of 5 minutes and the hour narration pauses, or, while a timer runs, the time left with +5 min, +15 min and Stop timer. Chapters opens the audio track list. Saved-position prompts retain Resume, contextual current position and From start. These use the same outside-panel dialog frame; controls invoked within the panel stay in that panel. |
| Other advisories | Keep no-route Reconnect/Play anyway for its existing advisory context only; do not show Play anyway in **Choose a device** for a queued sentence. Connection notes, active scan confirmation and resume prompts must not stack multiple feedback dialogs for one outcome. |

## 🎧 Bluetooth settings

✅ Built for version 0.2 and checked on the host. The Bluetooth popup opens the same panel page as **Settings › Connections › Bluetooth settings**, on Home and in a book. Like Wi-Fi, it keeps quick actions in the popup and opens the panel for settings. Back returns to Connections. The stock menu remains available if the panel is disabled or cannot open.

The panel uses the plugin's own rows. Device names and connection states occupy separate columns. Tap a device to connect or disconnect. Hold it to see its address below the name, a Connect or Disconnect pill and, for paired devices, a Forget device row. The × cancels. Hold a setting for its help. Power, automatic Bluetooth for read-along, scan, headset controls, the Kindle-only reconnect option and the four disconnect alert choices keep their native callbacks.

Bluetooth settings and the Bluetooth popup share the same style. Power and scan notices last two seconds. The scan continues in the background for eight seconds. **Scan complete** lists each device with its state for six seconds. Connect shows the device name above **Verifying audio…**. Dismissing a notice leaves the operation running. The missing-headphones advisory shows Reconnect beside the saved device when available and keeps Play anyway on a separate row.

The Bluetooth popup offers **Pair new device…**, then **Pair** beside each result. **Cancel** stops a scan or pairing attempt. **Rename device** stays modal, centered above the keyboard. The Bluetooth popup stays open but hidden until the dialog closes. **Save** changes only the nickname in Fern. **Reset to original name** removes it.

Host coverage lives in [Bluetooth settings](../../tests/panel/bluetooth-settings.lua) and [Rename and pairing](../../tests/panel/bluetooth-rename.lua). The [render scene](../../tests/menu-render/scene-bluetooth.lua) uses made-up devices in day, night and grayscale.

## ⏩ Narration speed

Approved December 9 in the [playback speed design](speed.html), which replaces the old speed popup for narration. One speed serves every book.

- **Speed button.** It appears on the bottom player, on the classic bar (the slot the text-to-speech bar uses for its speed) and on the minified player, as the pill's segment left of the skip pair (a bare label; a dashed line under it while a speed waits). It has been 46 dp wide with a 13 pt label since the December 9 device check.
- **Tap** moves to the next faster quick speed and wraps from the fastest to the slowest; from a speed that is not a quick speed it moves to the next faster one.
- **Hold** the Speed button to open the **Playback speed** sheet above the player. Hold Play/Pause on the minified player to open the bottom player.
- **Playback speed.** It shows the speed large. − and + step 0.05 (hold steps 0.1). A tappable 0.5–3× scale moves in 0.05 steps; the design's quick-speed triangles were dropped on December 9 because the chips list them. Chips set a speed and keep the sheet open. **Add** followed by the current speed saves it in **Quick speeds**. Edit removes chips (two to eight), adds one or resets the defaults (0.8, 0.9, 1, 1.1, 1.3, 1.5 and 2×, always sorted, no duplicates). "Time left at this speed" shows only when the book's length is known. Every gesture on or beside the open dial stays with it (a tap outside closes it), and a rotation lays it out again above the rebuilt player. The old ±0.1 buttons and five presets are gone.
- **Applying.** The label changes immediately. Quick taps are grouped into a single restart of the stream, so there is one speed gap.
- **Panel.** Audio › Speed keeps its inline stepper and stays usable while narration is stopped (the speed is used at the next start). Tapping its name opens the Playback speed page inside the panel with the sheet’s controls (its scale still marks the quick speeds with triangles) and a "Show on the minified player" switch.
- **Settings.** Narration settings › General settings has the same switch as "Corner player: Speed button", shown by default. Hidden, the pill drops the speed segment and Back, Skip and Play/Pause keep their places.

## 📖 Page buttons control audio

Shipped in Fern 0.1. The press and hold selects, sentence steps, the 10-step volume grid and the rotation rule for volume were added later; the physical buttons in every rotation are still to check on the device.

- **Setting.** On by default, with one switch in two places: Audio › **Page buttons control audio** in the panel (volume icon, caption "While the narration player is in front"), and **Page buttons control audio** in Narration settings › General settings (`page_buttons_audio`). It stays the master switch: off, the buttons turn pages, and the two selects under it are disabled and keep their choices. Folding "off" into the selects would allow a press that turns pages with a hold that controls audio, which a press claimed on key-down cannot do cleanly.
- **Act on button down.** On by default, also with older saved values. A page button then acts once, the moment it goes down; its repeats, the time it stays down and its release do nothing. That holds for the **Button press** choice while the narration player is in front, for the page turn while narration is paused, and for page turns in a book and on Home without narration. Nothing happens on a hold: no jump to the start or end, no hold choice, no volume steps. The switch stands directly above the hold in both places: Audio › **Act on button down** in the panel (page-button icon, caption "When on, holding a button does nothing") and **Page buttons: act on button down** in General settings. While it is on, **Button hold** is gray and keeps its choice. It stays usable while Page buttons control audio is off, because it also governs page turns; Button hold is then gray for either reason. It counts at the next press, without a restart. The Audio page stays on one page upright: the panel may be 2 design px taller there (`kobo_stretch`), which its eleven rows need. Sideways it has two pages. Saved as `page_buttons_on_down` among the plugin's settings (`audiobook_settings`), where the page-hold patch reads it too.
- **Without one of the two.** Without the page-hold patch, narration still follows the switch; page turns are KOReader's own, which act on button down and go on turning while the button is held, whatever the switch says. Without the plugin, the page-hold patch follows the saved value, on when nothing was saved, and no menu has the switch.
- **Two selects.** Audio › **Button press** (tap icon) and **Button hold** (timer icon), each a row showing its current choice that opens a page of choices, as Theme & colors › Battery style does: one radio row per choice, with a caption saying what it does. The same selects are radio submenus in General settings (**Page buttons: press** and **Page buttons: hold**). Saved as `page_buttons_press` and `page_buttons_hold`. The choices are one list per select in the plugin's `pagebuttons.lua` (`PageButtons.selects`), and both menus are built from it, so a new choice is one entry there.

  | Select | Choice | Caption | Default |
  |---|---|---|---|
  | Button press | Sentence | Next or previous, as the button turns pages | ✓ |
  | Button press | Volume | One button turns the volume up, the other down | |
  | Button hold | Volume | Keeps changing while you hold | ✓ |
  | Button hold | Play/pause, speed | Volume-up button: play or pause. The other: next speed | |
  | Button hold | Sentence | Next or previous, as the button turns pages | |
  | Both | Skip 15 s, Skip 30 s | Forward or back, as the button turns pages | |
  | Both | Chapter | Next or previous, as the button turns pages | |
  | Both | Play/pause | | |
  | Both | Speed | Volume-up button: faster. The other: slower | |
  | Both | Sleep timer | | |
  | Both | Bookmark sentence | | |
  | Both | Back to narration | | |

- **Defaults.** Nothing saved reads as the first choice of each select; a saved choice is kept, and one that no longer exists reads as the default.
- **When it applies.** While narration is playing or paused and the narration player is the front window. With **No player** it still receives page button presses even though the page fills the screen.
- **Which button raises the volume.** The one the reader sees as upper in portrait, upright or flipped, and the one on the right in landscape. KOReader names the keys after inversion and rotation: Kobo codes 193/194 are RPgBack/RPgFwd, swapped by inverted page-turn buttons and by the clockwise and upside-down rotations, so uninverted Back is on top in portrait and on the left in landscape. The plugin undoes the inversion to find the upper (left) button, and takes the other one in landscape.
- **Volume steps.** Ten even steps from silent to full (0, 10, … 100 %), through the player's own volume path, so the player's volume display reacts to every press, also at a limit, where the level stays. A level saved off the grid moves to the next grid value in the pressed direction. On Kobo the level is the device's PulseAudio volume, applied live and read back, so the volume display shows the real level, also after headset buttons change it.
- **Press Volume.** Volume up or down by one step.
- **Press Sentence.** The button that turns to the next page moves narration to the start of the next sentence, the other one to the previous sentence. With e-ink cue grouping, a step moves by highlighted group, so every step shows on the page. A step crosses into the book's next or previous audio part ("previous" lands on the start of that part's last highlighted group); past the last sentence nothing happens, and before the first one the first sentence restarts. While paused the mark moves and Play starts there; the step counts from the held position, with no playback latency taken off. A book without sentence timing skips back or forward as the minified player's Back and Skip do.
- **Holds.** The points below about a hold, and about press or hold, apply with Act on button down off.
- **Hold Play/pause, speed** (550 ms or more). The volume-up button plays or pauses, the other one moves to the next quick speed, exactly as a tap on the speed button (wrapping past the fastest). It runs on release.
- **Shared choices.** Skip moves 15 or 30 s, Chapter to the next or previous chapter, Speed one quick speed up or down. Bookmark sentence adds a KOReader bookmark at the narrated sentence. Back to narration returns the page to the narrated sentence.
- **Hold Volume.** The volume moves one step at 550 ms and then one step every 0.4 s while the button stays down, and stops at a limit; the release stops it. A hold released before its first step makes one step.
- A hold never also runs the press choice and never turns a page.
- **Press or hold.** Decided on release from the hardware timestamps the page-hold patch adds. A timer started on the press drives the Volume hold's repeats only; if the timestamps say the press was short although the timer already stepped (input can reach the reader late after a repaint), the volume goes back to the exact level from before the press (also one saved off the grid) and the press choice runs.
- **Unchanged.** With the switch off, without a narration session, with text-to-speech (its bar has no volume or speed controls), with a menu or dialog in front, with a modifier key or on the Sleep screen, the buttons keep their usual page turn, and the page-hold jump with Act on button down off. A page button that closes **Playback speed** still does nothing else until it is let go.
- **Source and tests.** The plugin's `pagebuttons.lua`, installed once around UIManager's input dispatch outside the page-hold patch, using that patch's hardware timestamps when present. Tests: `tests/reading/page-buttons-audio.lua` (with the real page-hold patch, player and MediaSync: every choice and the mixed pairs, the defaults and saving a select, the shared choices, live changes in Volume, the grid, every rotation and inversion, the hold repeat, parts, pause and cue groups, and Act on button down, also without the page-hold patch) and `tests/panel/audio.lua` (the panel rows and the select pages). Renders: `tests/menu-render/scene-speed-panel.lua` (`audio-rows-selects-*`, `audio-rows-down-off-*`, `button-press-page-*`, `button-hold-page-*`).

## 📄 Surrounding text

Shipped in Fern 0.1. Replaces "Dim text outside narrated sentence".

- **Panel.** Audio › **Surrounding text**, under Speed (contrast icon). − / + step 10 % in place, and the narrated sentence repaints at once. The caption reads "Visibility around the narrated sentence", or "100% (normal text)" at 100 %.
- **Dim text.** The next row uses the same contrast icon and opens a choice of **All around** (default) or **Only ahead**. The latter keeps text already read at full strength. The choice takes effect immediately and is saved separately as `aligned_focus_mode` (`around` or `ahead`). At 100% visibility neither mode dims text.
- **Value.** How visible the text around the sentence is: 100 − the stored dim (`aligned_focus_dim`, unchanged, so a saved 55 shows as 45 %). Unset now means dim 60, shown as 40 % (it was 0, off). 100 % is the old 0: the usual highlight style.
- **Settings.** Narration settings › General settings keeps the same setting as **Surrounding text: N%** (a 5 % spinner, also shown as visibility), as the corner speed switch is in both places.
- **Source and tests.** The plugin's `focusdim.lua`; tests: `tests/panel/audio.lua` and the plugin's `tests/kobo-aligned-focus.lua`.

Sources: audiobook fork main.lua (_startReaderAudiobook, selected-text route and sleep timer), btui.lua (showPlaybackDevicePicker, btQuickConnect, btScanAndShow, _showBtSilentDialog), headphonepicker.lua and headphonedialog.lua (picker states), btmanager.lua (terminal route check) and audiobookplayer.lua (onChapterList, onSpeed, requestSpeed, onSleepTimer), speedprefs.lua and speeddial.lua. Example headset names, page number and passage are preview data. The preview simulates connection outcomes without device or server access.
