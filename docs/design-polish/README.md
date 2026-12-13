# Design polish review

> **Report only.** This page describes a design polish proposal for Fern's menus, sheets, popups and Home screen, and how it was reviewed. No product code changes with it. Each change still needs its own pull request, and every design change needs the maintainer's approval first.

## 📋 Summary

- **Scope:** minor polish inside the approved menu redesign. Nothing structural changes, no setting is added, and no protected item moves: the corner Play/Pause, the footer Sync glyph, the status bar's height and slots, the cover grid and the battery look all stay as they are.
- **Method:** the current screens were scored against 33 written criteria and 7 gates. Proposals were then improved over five rounds, with three versions per round. Each version was built as a prototype, rendered on the host, checked for feasibility and scored by a blind panel of 5 reviewers.
- **Result:** the kept version scored a **mean of 7.1 out of 10**. Its lowest reviewer gave 6.6, and the feasibility check passed. The target was a mean of 9 with every reviewer at 8.5 or more, so it was **not reached**. The review loop stopped when the run's budget ran out.
- **Size:** 69 entries in the proposal and 13 further suggestions from the last review, in one implementation plan sorted by impact.
- **Evidence:** host tests (106 passed, 0 failed, 5 skipped for environmental reasons) and host renders at 1264 × 1680 and 300 ppi. **Nothing was tried on a Kobo.** Color, refresh and ghosting still need the device photo pass described below.

### Panel scores for the kept version

| Focus | Score |
|---|---|
| Color, backgrounds and refresh | 7.7 |
| Menus and panels | 7.6 |
| Home, reader and icons | 6.9 |
| Consistency across features | 6.8 |
| Popups and dialogs | 6.6 |
| **Mean** | **7.1** |

Round 4's best mean was 6.9. Round 5 is the first round since then to gain more than a quarter point.

## 🖼️ Renders

All renders use fixture text and fixture names only. The reading page is an invented passage.

| | |
|---|---|
| ![Playback speed](renders/speed-dial.png) | ![Playback speed in edit mode, Rose palette](renders/speed-dial-edit-rose.png) |
| **Playback speed.** Same frame weight and header rule as the reader sheets; small colored text and chips match the Speed page. | **Playback speed, edit mode, Rose palette.** "Add 1.15×" uses the theme's single primary-fill rule, also used by the Speed page and the Choose headphones dialog. |
| ![Playback speed page](renders/speed-page.png) | ![Sort sheet](renders/home-sort.png) |
| **Playback speed page.** The main button darkens the same way as the dial's. The stepper value has a fixed width, so − doesn't move as the value changes. | **Home Sort sheet.** The selected row shows a check only, in the theme's check tone. Home sheets now have the reader sheets' shadow and line weights. |
| ![Wi-Fi popup](renders/status-wifi-joined.png) | ![Storyteller Sync popup, signed out](renders/status-sync-signed-out.png) |
| **Wi-Fi popup, joined without an address.** Its header rule now matches the sheets' weight. The subtitle wording is still a decision. | **Sync popup with no sign-in.** It shows the sign-in help instead of a sync error. |

## 🔧 What the kept version changes

**Fixes**, which return a screen to the approved design or a written rule:
- **Playback speed and Choose headphones:**
  - a disabled primary looks disabled;
  - presses give feedback in neutral gray, inside the press-tint trial's current reach;
  - one primary-fill rule, which also holds at night with "Keep palette hues";
  - the picker's pager matches the panel's, and its buttons reach about 9 mm.
- **Panel:**
  - stepper values keep a fixed width;
  - accent text reaches a contrast of 5:1 or more on paper and on cards;
  - the Speed row lines up with the other steppers.
- **Status bar:** its divider matches the footer line and stays unbroken under a press and under the Home search field.
- **Errors:** Fern's own error messages stay until tapped. Confirmations still close by themselves.
- **Popups:**
  - row labels with buttons wrap to two lines and then end in "…";
  - a close over reader text uses the sheets' single cleanup refresh;
  - rotation and hand-offs to other dialogs close without a stale flash.
- **Sheets:**
  - icon-less rows line up with iconed rows;
  - Home sheets take the reader sheets' shadow, and their lines follow the theme at night.
- **Tests and renders:** a host test now checks that each glyph keeps one meaning. A new render scene covers the status popups, and real night renders now cover the dial and the Home sheets.

**Design changes**, each built as a preview that needs approval:
- the sheet-weight frame on the dial and the picker;
- one press-chip shape behind × and Back;
- the panel's arrows on sheets;
- glyph reassignments: `sync` on syncing panel rows, `language` for the dictionary, `pen` for highlights and others;
- the "···" tone;
- the check-only selected row;
- wider panel pager targets;
- the popup header rule's color.

## 🗳️ Decisions for the maintainer

The proposal lists 45 numbered decisions, each with options and a recommendation. These have the largest effect:

| Decision | Question | Recommendation |
|---|---|---|
| Night rule | With "Keep palette hues" off, should every family go gray at night? Today the panel, sheets and dial invert to lavender and pink, while Home sheets and popups go gray. | One gray night rule (option A), previewed first. |
| Popup frame and type | Should status popups take the sheets' outline, shadow, title and row sizes? | Yes, previewed on the new popup render scene. |
| Press-tint trial | Keep the trial's reach as it is, with the dial and picker in gray, or extend the tint to them? | Keep the reach unchanged. |
| Glyph reassignments | Approve the new glyphs, including `sync` for syncing rows? Today's `sync` and `refresh` drawings look almost the same at row size. | Approve, and give restore a clearly different glyph. |
| End-stop caption | Should the Speed page's end stops say "min"/"max", "slowest"/"fastest" or nothing? "min" can read as minutes. | "slowest"/"fastest", after a fit check at 1.6× text. |
| Plugin strings | Adopt one set of audiobook player strings (sleep timer, picker pager)? | Yes; the baseline wording ships if declined. |
| Wi-Fi joined-state words | Which words should describe a network that is joined but has no address? | Plain words, without "local network". |
| Messages that close themselves | Use one timing for confirmations (about 2 s), and should plugin errors also stay until tapped? | Yes to both, plugin errors with the plugin string set. |

## 📈 Implementation plan, top items

| Change | Status | Effort | Impact |
|---|---|---|---|
| Popup frame and type match the sheets | not built (decision) | M | high |
| One gray night rule when hues are off | not built (decision) | M | high |
| Dial and picker press feedback in gray | built (fix) | S | high |
| Dial labels, chips and badges match the Speed page | built (fix) | S | high |
| One primary-fill rule in the theme | built (fix) | S | high |
| Fern's own errors stay until tapped | built (fix) | S | high |
| Picker gets the sheets' shadow | not built | S | medium |
| One `shadow` theme token for every sheet family | not built | S | medium |
| One Bluetooth power-failure sentence in popup, picker and plugin | not built | S | medium |
| Wi-Fi row says "Retry" only after a failed connect | not built | S | medium |
| Large-text renders of the speed screens and steppers | not built | S | medium |
| Glyphs for the icon-less Library settings rows | not built (decision) | S | medium |

Suggested order:
1. Settle the design-change decisions, because several fixes touch the same lines.
2. Ship the built fixes with their tests.
3. Run the device photo pass.
4. Take the small new suggestions.

## 📷 Device checks still needed

There is one photo pass at 10–30% front light, first in color, then in gray mode, then at night. It is grouped by screen: top panel, Speed page, Playback speed, reader sheets, Home sheets, popups and picker, night, battery and refresh. These are the main open questions:
- **Labels:** do darkened Vivid labels still read as color?
- **Press:** does the gray press read clearly beside the tinted panel press?
- **Ghosting:** do the new close refreshes over reader text leave any?
- **Night:** does the primary fill keep readable text at night?
- **Glyphs:** do the new glyphs hold their inner detail at row size?

## ⚠️ Limits

- **Feasibility:** checked from code by a separate reviewer. The host tests were run by the orchestrator only.
- **Color renders:** the Kaleido simulations are approximate and were never used to approve a color.
- **Battery:** the outline style at 40% and above still fails 101 "fill touches a digit" checks, as it did at baseline. That look is protected, so the finding stays open until a device photo.
- **Not rendered:** some states have no render yet: Home search, a held status icon, the players at night and long labels at 1.6× text. They are covered by code review and device checks.
