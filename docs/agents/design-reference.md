# 🖼️ Design reference

`atlas.html` (pictures: `atlas-pictures/`) shows only the screens Fern has today, with no approval marks or locks.

## 🔍 Use

Open the screen's entry and its shared parts. One file to share: `reference.py single`.

- **The page and the code disagree:** the code says what Fern does today, or evidence from a Kobo, if any. Use that and tell the human. Git history and decision notes show which to correct.
- **The page doesn't cover it:** tell the human, also for a question or a new look. Take the value from the code or call it unknown.

## 🔄 Update

In the change that alters a screen, with the [commands](../design-reference/README.md):

1. Edit the data, never the built page, for every screen showing the changed part.
2. Put in new pictures (`picture`). If you can't, mark the old one outdated and tell the human. Nothing private: look at each picture, then list it. Draw book pages in Noto Serif.
3. Build, then check. Reviewers do too, and compare with the code and a render.

## 🎨 Previews

The `show-options` skill has the steps, the page and its receiver. In Fern:

- A new look is a separate offline file showing the screen's real size, shape and words, everything asked for, and anything uncertain.
- Every amount behind what the human judges can be changed on it, by slider or typing.
- On a page in the thread, `--main` is Fern's green, `sage` in `patches/KoboTheme.lua`, under white text. The picked option, the recommended tag and Submit are filled with it, not only outlined as the sample's pick is.
- A report page that sends something back follows the same rules.
