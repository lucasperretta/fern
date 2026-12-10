# 🎧 Reader audio dialogs

The double-tap action is the fork's aligned playback action. It carries the selected sentence and book through the route check. If usable stereo is already present, playback starts directly. The picker receives a callback when resuming the specific start is permitted. On the generic reader entry it can instead ask the user to connect, then tap Play. A management reconnect has no queued sentence.

| Situation | Behavior |
| --- | --- |
| Double-tap without a usable stereo route | One opaque rounded dialog over the same reading page with the shared status bar. Paired and discovered headphones use their existing names. Tapping a row starts that exact connection. Scan is a separate secondary action. |
| Waiting for the selected route | Reuse the dialog for one short status line and Cancel. No countdown animation or polling added by the design. Cancel, a newer request, book close, Bluetooth Off or suspend invalidates the outstanding sentence before a late result can start it. |
| Stereo confirmed | Dismiss immediately and start the exact queued sentence once. Generic/manual entry connects and returns to the reader; explicit Play starts narration. |
| Connection failure | The same dialog shows the observed failure ("Stereo audio unavailable", or "Pairing didn't finish" when pairing was refused) with Retry and Choose another pair. The selected sentence is kept for a new, explicit retry only while its original book/action is valid. |
| No known device; discovery; radio power failure | Show Scan, then return to discovered devices, or report failed power-on with Kobo Home guidance. Disable repeated scans while an attempt is active. Distinguish pairing, link, and usable stereo. Device management, held Disconnect/Forget and confirmed unpair stay in Bluetooth settings. |
| Narration speed | See [Narration speed](#-narration-speed). |
| Page buttons while listening | See [Page buttons control audio](#-page-buttons-control-audio). |
| Surrounding text | See [Surrounding text](#-surrounding-text). |
| Existing player controls | Keep the compact player and expanded player working directly. Text-to-speech keeps its speed popup with 0.05 and 0.1 increments, five presets and 0.25–2× bounds. Sleep timer retains hours/minutes and the active-timer cancellation. Chapters opens the audio track list. Saved-position prompts retain Resume, contextual current position and From start. These use the same outside-panel dialog frame; controls invoked within the top panel stay in that panel. |
| Other advisories | Keep no-route Reconnect/Play anyway for its existing advisory context only; do not show Play anyway in a queued original-narration headset picker. Connection notes, active scan confirmation and resume prompts must not stack multiple feedback dialogs for one outcome. |

## ⏩ Narration speed

Approved December 9 in the [playback speed design](speed.html), which replaces the old speed popup for narration. One speed serves every book.

- **Speed button.** It sits on the classic bar (the slot the text-to-speech bar uses for its speed) and on the corner player, as the pill's segment left of the skip pair (a bare label; a dashed line under it while a speed waits). It has been 46 dp wide with a 13 pt label since the December 9 device check. The large bar lists Speed under "Arrange the bar's buttons".
- **Tap** moves to the next faster quick speed and wraps from the fastest to the slowest; from a speed that is not a quick speed it moves to the next faster one.
- **Hold** on the button, on the bar or the corner player, opens the Playback speed dial as a sheet above the player. A hold on the corner Play/Pause still reopens the bar.
- **Dial.** It shows the speed large. − and + step 0.05 (hold steps 0.1). A tappable 0.5–3× scale moves in 0.05 steps; the design's quick-speed triangles were dropped on December 9 because the chips list them. Chips set a speed and keep the sheet open. "Save X as a quick speed" adds the current one. Edit removes chips (two to eight), adds one or resets the defaults (0.8, 0.9, 1, 1.1, 1.3, 1.5 and 2×, always sorted, no duplicates). "Time left at this speed" shows only when the book's length is known. Every gesture on or beside the open dial stays with it (a tap outside closes it), and a rotation lays it out again above the rebuilt player. The old ±0.1 buttons and five presets are gone.
- **Applying.** The label changes at once and the speed applies about 0.7 s after the last change, so several quick taps restart the audio once; the waiting label is marked with a refresh of the button alone. Every speed change keeps read-along in sync: the highlighted sentence and page turns follow the audio, with no sentence played twice or skipped.
- **Panel.** Audio › Speed keeps its inline stepper and stays usable while narration is stopped (the speed is used at the next start). Tapping its name opens a Playback speed page inside the panel with the dial's controls (its scale still marks the quick speeds with triangles) and a "Show on the corner player" switch.
- **Settings.** Narration settings › General settings has the same switch as "Corner player: Speed button", shown by default. Hidden, the pill drops the speed segment and Back, Skip and Play/Pause keep their places.

## 📖 Page buttons control audio

Shipped in Fern 1.0.0. The press and hold selects, sentence steps, the 10-step volume grid and the rotation rule for volume were added later; the physical buttons in every rotation are still to check on the device.

- **Setting.** On by default, with one switch in two places: Audio › **Page buttons control audio** in the panel (volume icon, caption "While the narration player is in front"), and **Page buttons control audio** in Narration settings › General settings (`page_buttons_audio`). It stays the master switch: off, the buttons turn pages, and the two selects under it are disabled and keep their choices. Folding "off" into the selects would allow a press that turns pages with a hold that controls audio, which a press claimed on key-down cannot do cleanly.
- **Two selects.** Audio › **Button press** (tap icon) and **Button hold** (timer icon), each a row showing its current choice that opens a page of choices, as Theme & colors › Battery style does: one radio row per choice, with a caption saying what it does. The same selects are radio submenus in General settings (**Page buttons: press** and **Page buttons: hold**). Saved as `page_buttons_press` and `page_buttons_hold`. The choices are one list per select in the plugin's `pagebuttons.lua` (`PageButtons.selects`), and both menus are built from it, so a new choice is one entry there.

  | Select | Choice | Caption | Default |
  |---|---|---|---|
  | Button press | Volume | The volume-up button up, the other down | ✓ |
  | Button press | Sentence | Next or previous, as the button turns pages | |
  | Button hold | Play/pause, speed | Volume-up button plays or pauses; the other, next speed | ✓ |
  | Button hold | Volume | Keeps changing while you hold | |

- **Older settings.** The Sentence steps switch these selects replace (`page_buttons_sentences`) still counts: on, it reads as Sentence and Volume until a select is changed; changing either select saves both and drops the old key. The defaults reproduce the original behavior.
- **When it applies.** While narration is playing or paused and its player (bar, corner player or full player) is the front window.
- **Which button raises the volume.** The one the reader sees as upper in portrait, upright or flipped, and the one on the right in landscape. KOReader names the keys after inversion and rotation: Kobo codes 193/194 are RPgBack/RPgFwd, swapped by inverted page-turn buttons and by the clockwise and upside-down rotations, so uninverted Back is on top in portrait and on the left in landscape. The plugin undoes the inversion to find the upper (left) button, and takes the other one in landscape.
- **Volume steps.** Ten even steps from silent to full (0, 10, … 100 %), through the player's own volume path, so the player's volume display reacts to every press, also at a limit, where the level stays. A level saved off the grid moves to the next grid value in the pressed direction. The steps are even in gain, as the player's own ♪ buttons are; the audio applies about 0.6 s after the last change.
- **Press Volume.** Volume up or down by one step.
- **Press Sentence.** The button that turns to the next page moves narration to the start of the next sentence, the other one to the previous sentence. With e-ink cue grouping, a step moves by highlighted group, so every step shows on the page. A step crosses into the book's next or previous audio part ("previous" lands on the start of that part's last highlighted group); past the last sentence nothing happens, and before the first one the first sentence restarts. While paused the mark moves and Play starts there; the step counts from the held position, with no playback latency taken off. A book without sentence timing skips back or forward as the corner player's Back and Skip do.
- **Hold Play/pause, speed** (550 ms or more). The volume-up button plays or pauses, the other one moves to the next quick speed, exactly as a tap on the speed button (wrapping past the fastest). It runs on release.
- **Hold Volume.** The volume moves one step at 550 ms and then one step every 0.4 s while the button stays down, and stops at a limit; the release stops it. A hold released before its first step makes one step.
- A hold never also runs the press choice and never turns a page.
- **Press or hold.** Decided on release from the hardware timestamps the page-hold patch adds. A timer started on the press drives the Volume hold's repeats only; if the timestamps say the press was short although the timer already stepped (input can reach the reader late after a repaint), the volume goes back to the exact level from before the press (also one saved off the grid) and the press choice runs.
- **Unchanged.** With the switch off, without a narration session, with text-to-speech (its bar has no volume or speed controls), with a menu or dialog in front, with a modifier key or on the screensaver, the buttons keep their usual page turn and the page-hold jump.
- **Source and tests.** The plugin's `pagebuttons.lua`, installed once around UIManager's input dispatch outside the page-hold patch, using that patch's hardware timestamps when present. Tests: `tests/page-buttons-audio.lua` (with the real page-hold patch, player and MediaSync: every choice and the mixed pairs, the defaults, the older switch and saving a select, the grid, every rotation and inversion, the hold repeat, parts, pause and cue groups) and `tests/kobo-menu-audio-rows.lua` (the panel rows and the select pages). Renders: `tests/menu-render/scene-speed-panel.lua` (`audio-rows-selects-*`, `button-press-page-*`, `button-hold-page-*`).

## 📄 Surrounding text

Shipped in Fern 1.0.0. Replaces "Dim text outside narrated sentence".

- **Panel.** Audio › **Surrounding text**, under Speed (contrast icon). − / + step 10 % in place, and the narrated sentence repaints at once. The caption reads "Visibility around the narrated sentence", or "100% (normal text)" at 100 %.
- **Value.** How visible the text around the sentence is: 100 − the stored dim (`aligned_focus_dim`, unchanged, so a saved 55 shows as 45 %). Unset now means dim 60, shown as 40 % (it was 0, off). 100 % is the old 0: the usual highlight style.
- **Settings.** Narration settings › General settings keeps the same setting as **Surrounding text: N%** (a 5 % spinner, also shown as visibility), as the corner speed switch is in both places.
- **Source and tests.** The plugin's `focusdim.lua`; tests: `tests/kobo-menu-audio-rows.lua` and the plugin's `tests/kobo-focus-dim.lua`.

Sources: audiobook fork main.lua (_startReaderAudiobook, selected-text route and sleep timer), btui.lua (showPlaybackDevicePicker, btQuickConnect, btScanAndShow, _showBtSilentDialog), headphonepicker.lua and headphonedialog.lua (picker states), btmanager.lua (terminal route check) and audiobookplayer.lua (onChapterList, onSpeed, requestSpeed, onSleepTimer), speedprefs.lua and speeddial.lua. Example headset names, page number and passage are preview data. The preview simulates connection outcomes without device or server access.
