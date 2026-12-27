# 🎧 Minified player and volume indicator

The minified player and volume indicator are drawn by `audiobookplayer.lua` and `volumeindicator.lua`. The bottom player uses `playerbar.lua` and shows the volume inline. Run [the minified player scene](../../tests/menu-render/scene-corner-player.lua) with `tests/menu-render/run-corner-player.sh`.

## 💊 Minified player

- **Shape.** Play/Pause stands alone in a circle at the right. At the left, the up-chevron button has the same size, thin outline and translucent background as Play/Pause. It sits 6 dp from the pill. The other controls share one pill between them: Return to narration (only while the visible page is not the narrated one), the speed label (only while Corner player: Speed button is on), Back and Skip. Thin vertical dividers separate the controls and stop short of the pill's top and bottom edges.
- **Sizes** (dp): both are 30 high; the pill's ends are fully round, with 4 of padding inside each end. Icon segments are 32 wide with 21 dp icons, the speed label 46 (13 pt bold), and the circle sits 6 from the pill. The Play/Pause glyph is 18, a little smaller than the pill's icons, so it keeps the same air inside the round frame. Dividers are a thin line in dark gray, inset 8 from the top and bottom. The player keeps its 6 inset from the screen corner.
- **Outlines.** The pill and the circle share the same thin border. The circle is drawn row by row, so its outline stays continuous at every size, opacity and in night mode.
- **Taps.** Each segment, with the pill's rounded end next to it, is one control: Return to narration returns the view; speed taps step to the next quick speed and a hold opens **Playback speed** above the player; Back and Skip seek by their 15 or 30 seconds; Play/Pause plays or pauses and a hold opens the bottom player (`playerbar.lua`). Tap ⌄ to return to the minified player. Tap or hold the up-chevron button to open the bottom player. The 6 dp gaps between the up-chevron button, the pill and the circle, and everything outside the player, go to the page.
- **Changes in place.** Play/Pause and the circle keep their coordinates when controls come and go: the pill grows or shrinks to the left, and the old and new bounds repaint together. Play/Pause refreshes only its glyph. A speed waiting to apply draws a dashed line under the label (the label has no frame of its own to dash).
- **Opacity.** Corner player opacity (default 40%) applies to the up-chevron button, the pill and the circle together: the page shows through all three alike.
- **Night mode.** The screen inverts the player with the page.

## 🔊 Volume indicator

- **What it shows.** The speaker uses the Accent color beside a bold percentage. It shows a cross at 0%, one wave up to 50% and two above.
- **When.** On every narration volume change: the page buttons, the player's ♪ − and + buttons and the bar's volume buttons. It also shows at 0% and at the maximum, where a press changes nothing, so a press is never silent. A level set elsewhere (another control calling `updateVolume`) shows it too; the player's own apply, which reports the same level back, does not show it twice, and a caller that confirms the level itself (the speech volume picker) passes `quiet` so the screen shows one readout.
- **Where.** Centered, 12 dp above the minified player or classic bar. The bottom player shows the level directly in its Volume control. It is not a window: the player paints it, so the page buttons keep changing the volume while it shows and closing it is not a window close.
- **Refresh.** Each change refreshes only the indicator's box, with a fast partial refresh on e-ink (`ui` elsewhere); a burst of changes never flashes. Two seconds after the last change it hides with one flashing refresh that clears its ghost. In a book, that is the whole page's full refresh, joined to the frame that repaints the page, the same refresh as after a menu closes over the book ([Clean page after menus](../display.md#-clean-page-after-menus)). Over Home only the indicator's box flashes. A change before the hide moves the hide, so the flash comes once, after the last change. When the player closes or rotates, the indicator goes with it and its box repaints without a flash of its own, because the player's close owns the screen's refresh. When the device goes to sleep while it shows, it is dropped without a repaint: the sleep screen covers it and the wake redraws the page, so nothing flashes over the sleep screen.
- **Size.** The indicator is 126 px high on the Kobo Libra Colour. It reserves the width of 100% so repeated changes keep the same bounds.

## 🎚️ Volume steps

- Every change goes through one entry point, `AudiobookPlayer:_applyVolume(delta)`: page buttons, ♪ buttons and bar buttons alike. It returns the new level.
- The level moves on a grid of ten even steps (0, 10, … 100%), clamped to 0..100. A level saved off the grid moves to the next grid value in the pressed direction. On Kobo the level is PulseAudio's volume percentage for the output device.
- On Kobo the level applies live through `pactl`, with no restart, and is read back, so the indicator shows the real level; a change from headset buttons or another app shows too. If `pactl` fails twice, the plugin sets the stream's volume instead, and after two more failures falls back to a gain in the audio pipeline, which restarts the audio 0.6 s after the last change.
- Elsewhere the level is a linear gain in the audio pipeline (live on Android).

## 🔍 Device checks

- Minified player: tap each control at 40% opacity (up-chevron button, Return to narration, Speed button, Back, Skip, Play/Pause) and the gap before the circle; check the dividers and the circle's outline on e-ink.
- With the minified player visible, change the volume from the page buttons and from the player, including at 0% and at the maximum (it reads 100%); it appears each time without a flash, and quick presses in a row never flash. About 2 s after the last press it hides with one full flash of the page in a book (only its box over Home), and leaves no ghost where it was. At 0% check the crossed speaker. Press Power within 2 s of a change: the sleep screen shows no flash or box.
