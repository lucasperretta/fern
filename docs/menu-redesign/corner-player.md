# 🎧 Corner player and volume indicator

The corner player (the collapsed narration player, General settings › Corner player) and the volume indicator that every narration volume change shows. Both are drawn by the audiobook plugin's `audiobookplayer.lua`; the indicator's look is in `volumeindicator.lua`. Renders: [the corner player scene](../../tests/menu-render/scene-corner-player.lua), run with `tests/menu-render/run-corner-player.sh`.

## 💊 Corner player

- **Shape.** Play/Pause stands alone in a circle at the right. The other controls share one pill to its left: Return to narration (only while the visible page is not the narrated one), the speed label (only while Corner player: Speed button is on), Back and Skip. Thin vertical dividers separate the controls and stop short of the pill's top and bottom edges.
- **Sizes** (dp): both are 30 high; the pill's ends are fully round, with 4 of padding inside each end. Icon segments are 32 wide with 21 dp icons, the speed label 46 (13 pt bold), and the circle sits 6 from the pill. The Play/Pause glyph is 18, a little smaller than the pill's icons, so it keeps the same air inside the round frame. Dividers are a thin line in dark gray, inset 8 from the top and bottom. The player keeps its 6 inset from the screen corner.
- **Outlines.** The pill and the circle share the same thin border. The circle is drawn row by row, so its outline stays continuous at every size, opacity and in night mode.
- **Taps.** Each segment, with the pill's rounded end next to it, is one control: Return to narration returns the view; speed taps step to the next quick speed and a hold opens the speed dial above the player; Back and Skip seek by their 15 or 30 seconds; Play/Pause plays or pauses and a hold reopens the bar. The 6 dp gap between the pill and the circle, and everything outside the player, goes to the page.
- **Changes in place.** Play/Pause and the circle keep their coordinates when controls come and go: the pill grows or shrinks to the left, and the old and new bounds repaint together. Play/Pause refreshes only its glyph. A speed waiting to apply draws a dashed line under the label (the label has no frame of its own to dash).
- **Opacity.** Corner player opacity (default 40%) applies to the whole group, pill and circle together, as before.
- **Night mode.** The screen inverts the player with the page.

## 🔊 Volume indicator

- **What it shows.** A capsule with the speaker icon (crossed out at 0%, one wave up to 50%, two above), a rounded bar filled to the level, and the level as text, from 0% to 100%. Black on white only, so the fast e-ink refresh draws it cleanly; the screen inverts it in night mode.
- **When.** On every narration volume change: the page buttons, the player's ♪ − and + buttons and the bar's volume buttons. It also shows at 0% and at the maximum, where a press changes nothing, so a press is never silent. A level set elsewhere (another control calling `updateVolume`) shows it too; the player's own apply, which reports the same level back, does not show it twice, and a caller that confirms the level itself (the speech volume picker) passes `quiet` so the screen shows one readout.
- **Where.** Centered, 12 dp above the corner player or the bar; over the full-screen player, centered on the cover. It is not a window: the player paints it, so the page buttons keep changing the volume while it shows and closing it is not a window close.
- **Refresh.** Each change refreshes only the indicator's box, with a fast partial refresh on e-ink (`ui` elsewhere); a burst of changes never flashes. Two seconds after the last change it hides with one flashing refresh that clears its ghost. In a book, that is the whole page's full refresh, joined to the frame that repaints the page, the same refresh as after a menu closes over the book ([Clean page after menus](../display.md#-clean-page-after-menus)). Over the full-screen player or Home only the indicator's box flashes. A change before the hide moves the hide, so the flash comes once, after the last change. When the player closes or rotates, the indicator goes with it and its box repaints without a flash of its own, because the player's close owns the screen's refresh. When the device goes to sleep while it shows, it is dropped without a repaint: the sleep screen covers it and the wake redraws the page, so nothing flashes over the sleep screen.
- **Size** (dp): 48 high with round ends and the corner pill's thin border, so the two read as one family; 16 padding at each end, a 34 icon, a 132 × 12 bar with a thick (2 dp) outline so the empty bar at 0% still reads after a fast refresh, and the label in 16 pt bold, right-aligned in a box as wide as the widest label so the capsule never changes size and its two ends stay balanced (the widest is "100%"). About 265 wide.

## 🎚️ Volume steps

- Every change goes through one entry point, `AudiobookPlayer:_applyVolume(delta)`: page buttons, ♪ buttons and bar buttons alike. It returns the new level.
- The level moves on a grid of ten even steps (0, 10, … 100%), clamped to 0..100. A level saved off the grid moves to the next grid value in the pressed direction. The steps are even in gain, not in loudness: the plugin applies the level as a linear digital gain in the audio pipeline, which can only attenuate.
- Applying a level restarts the audio pipeline at the audible position. Changes closer than 0.6 s apart restart it once, 0.6 s after the last one; a press at a limit restarts nothing. Holding a button to repeat the volume is therefore cheap: each repeat only redraws the indicator.

## 🔍 Device checks

- Corner player: tap each segment at 40% opacity (Return, speed, Back, Skip, Play/Pause) and the gap before the circle; check the dividers and the circle's outline on e-ink.
- Indicator: change the volume from the page buttons and from the player, including at 0% and at the maximum (it reads 100%); it appears each time without a flash, and quick presses in a row never flash. About 2 s after the last press it hides with one full flash of the page in a book (only its box over the full-screen player), and leaves no ghost where it was. At 0% the empty bar's outline stays solid. Press Power within 2 s of a change: the sleep screen shows no flash or box.
