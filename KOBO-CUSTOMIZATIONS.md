# 📖 Fern customizations

What Fern adds to a stock Kobo Libra Colour (firmware 6.0.x). The pinned inputs and how the package installs each component are in the development guide (`docs/development.md` in the public repository, section *Release package*). The public `README.md` covers features and installation.

| Component | Base | What Fern changes |
|---|---|---|
| KOReader | Official kobov5 release v2026.07.1, under `.adds/koreader/` | Core patches applied to hash-verified stock files, plus Fern's user patches, modules, icons, Home backgrounds and menu order (`patches/`, `icons/`, `assets/`, `settings/`). The book card shows saved reading progress. When the Wi-Fi radio is stuck as Fern opens, Fern restarts the Kobo once by itself and leaves a loop guard (`.adds/koreader/fern-wifi-restart.guard`) and a one-shot open flag (`.adds/kobo-launch/open-fern-once`); see [Wi-Fi radio](docs/wifi-radio.md#-automatic-restart-at-opening). It saves a radio log to `.adds/fern-tools` when it first records a radio fault, and switches Bluetooth off before every sleep and at exit to Kobo Home ([Bluetooth hand-off](docs/wifi-radio.md#-bluetooth-off-before-sleep-and-at-exit)) |
| Audiobook Read-Along | [audiobook.koplugin](https://github.com/stradichenko/audiobook.koplugin) v0.6.20 | The listening lock screen includes a frontlight toggle and uses Home’s cover corners. The fork's changed files (`packaging/audiobook-overlay.txt`, written into the public export by `release/export-public.py`) and a pinned `btmanager.lua` |
| Storyteller Sync | [storytellersync.koplugin](https://github.com/Sirozha1337/storytellersync.koplugin) at a pinned commit | Fern's patches (`patches/storyteller-*.patch`) |
| Storyteller on Home | Fern's own module | The Storyteller catalog on Home (`patches/storyteller-home/`). Downloads retry once on a transient connection failure before the first byte arrives |
| NickelMenu | [Qt6 fork](https://github.com/nicoverbruggen/NickelMenu) fork-v1.5, as `.kobo/Kobo.tgz` | The Fern tab and entry, and the Wi-Fi and Bluetooth launch helpers (`nickelmenu/`). The entry carries [Kobo Home's rotation](docs/firmware-launcher.md#-startup-rotation) to Fern |
| EPUB renderer | KOReader's CREngine module | Three renderer patches, built reproducibly (`renderer/`), and the style tweak that uses them, *Keep narrated sentences on one page* (`styles/`) |
| SSH on demand | Optional, not in the install package | Key-only SSH server started from the menu (`ssh/`, `patches/2-local-ssh.lua`) |

To change or deploy a customization, follow [AGENTS.md](AGENTS.md). Backups, checksums and rollback are in [recovery and upgrades](docs/recovery-upgrade.md).
