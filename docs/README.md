# 📖 Fern documentation

| Guide | For |
|---|---|
| [Install](install.md) | Putting Fern on a Kobo Libra Colour, checking it, and undoing it |
| [Agent install](agent-install.md) | The same, written for an AI coding agent |
| [Storyteller setup](storyteller.md) | Connecting Fern to your Storyteller server |
| [Using Fern](features.md) | The panel, read-along, sheets, Home, theme |
| [Compatibility](compatibility.md) | What to expect on other Kobos and on other KOReader devices |
| [Screenshots](screenshots.md) | Why there are none yet, and how to contribute device photos |
| [Development](development.md) | Tests, the render harness, builds, the release package |

Also in the repository: [SAFETY.md](../SAFETY.md) (what an install changes and what can go wrong), [CONTRIBUTING.md](../CONTRIBUTING.md), [CHANGELOG.md](../CHANGELOG.md), [NOTICE](../NOTICE) (credits and licenses), and [forks/README.md](../forks/README.md).

**Compatible with:** Kobo Libra Colour, firmware 6.0.x. Details: [compatibility](compatibility.md).

## 🧭 Project notes

These are the maintainer's working notes, published so that contributors and their agents have the same context. They record what was tried, what was installed and how to undo it, in the order it happened. Where a note says "(maintainer's private notes)" or names a path under `private/`, the value or record is kept out of the repository on purpose; [AGENTS.md](../AGENTS.md#-private-context) explains why.

| Note | Covers |
|---|---|
| [USB access and the batch transfer tool](usb.md) | Mounting, safe eject, each USB install with its rollback, and the manifest format of `recovery/kobo-batch-transfer.py` |
| [Recovery and upgrades](recovery-upgrade.md) | Verifying the saved baseline, rollback, moving to a new upstream version |
| [Home repair and launch trace](home-launch-follow-up.md) | The short-filename Home fallback, rounded presses, reading the Wi-Fi launch trace |
| [Popup, Wi-Fi and narration refresh](popup-wifi-focus.md) | One install batch: what changed, how it was verified, how to restore |
| [Menu redesign handoff](menu-redesign/README.md) | The approved design, the decisions to preserve, the shared contracts between patches |
| [Theme notes](menu-redesign/theme-notes.md) | Palettes, color math, where colors apply, the battery indicator |
| [Context actions](menu-redesign/actions-map.md) · [audio dialogs](menu-redesign/audio-dialogs.md) | The callbacks and state transitions behind the sheets and the headphone picker |

Design references, in [`menu-redesign/`](menu-redesign/): [Theme & colors](menu-redesign/theme.html), [battery indicator](menu-redesign/battery.html) and [headphone picker](menu-redesign/headphones.html) previews, the menu inventory (`inventory.json`, `nested.json`, `supplement.json`, `format-choices.json`, `headphones.json`) and the tools that generate the panel plan. They are browser mock-ups, not device captures; where they differ from the device, the device is the reference.

More notes (audio and Bluetooth, display, library sync, the launcher, the NickelMenu fork, sentence pagination, SSH, the project plan and the full panel previews) are being prepared for publication and will appear here.

- [`brand/`](brand/): the frond mark and the Home tab icons.
