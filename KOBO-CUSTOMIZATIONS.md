# 📖 Kobo Libra Colour read-along customization record

**Owner:** Lucas · **Updated:** 2026-12-08 · **Model:** Libra Colour, device ID 390 · **Pre-reset firmware:** 6.0.279225.

Lucas reports completing the factory reset. This inventory describes the last verified **pre-reset** installation. The read-only post-reset USB inspection confirmed firmware 6.0.279225 and the absence of the KOReader directory, custom NickelMenu config and test book. NickelMenu initialization and documentation files were present over USB. Lucas separately confirmed on the device that the launcher remains active after the reset. The active plan records the inspection limits. See the active plan (the local project plan, `STATE.md`) for current authorization and acceptance criteria.

## 📦 Pre-reset software inventory

| Component | Baseline and location on the Kobo | Purpose and evidence |
|---|---|---|
| NickelMenu | Nico Verbruggen’s Qt6 fork, fork-v1.5, firmware 6 package `Kobo.tgz` | Adds the home-screen launcher. The existing `.adds/nm/config` entry **Abrir KOReader** was enabled. Launch confirmed by Lucas. [Release](https://github.com/nicoverbruggen/NickelMenu/releases/tag/fork-v1.5) |
| KOReader | Official `koreader-kobov5-v2026.07.1.zip` under `.adds/koreader/` | Stock core. The installer also set Kobo’s library-scanner exclusion for hidden app folders. The customizations below live in the plugin or user settings. [Release](https://github.com/koreader/koreader/releases/tag/v2026.07.1) |
| Audiobook Read-Along | `v0.6.20` release bundle under `.adds/koreader/plugins/audiobook.koplugin/` plus five local file changes | Plays the original narrator from a Storyteller EPUB, highlights its text and follows page changes. Lucas confirmed Bluetooth playback with the test book, *Tides of Verdance*. [Upstream](https://github.com/stradichenko/audiobook.koplugin/releases/tag/v0.6.20) |
| Storyteller Sync | Unmodified commit `ef852ec05e04b62569a83805ba7f54a7a9246d90` under `.adds/koreader/plugins/storytellersync.koplugin/` | Set to the production Storyteller HTTPS origin. Manual sync was selected for the first test to protect the server bookmark. Signed-in handoff in both directions remains unverified in this record. [Pinned source](https://github.com/Sirozha1337/storytellersync.koplugin/tree/ef852ec05e04b62569a83805ba7f54a7a9246d90) |
| Storyteller catalog | KOReader’s bundled OPDS plugin, feed `https://storyteller.example.com/opds/v1` (placeholder; the real address is in the maintainer's private notes, `private/agent/private-details.md`) | Catalog entry installed. The server responded with a Basic challenge and an OAuth description. Authenticated browsing/download is pending. The test EPUB was transferred separately over USB and matched its source by SHA-256. |
| Whole-sentence layout | Global user tweak, `.adds/koreader/styletweaks/Keep_Storyteller_sentences_together.css` | Targets Storyteller narration spans. Last installed with the global default enabled. Lucas reports an unwanted margin effect. [Exact CSS](styles/Keep_Storyteller_sentences_together.css) |

## 🧪 Changes recorded on 2026-12-08

- Configured the scanner exclusion, KOReader, compatible NickelMenu, both plugins and the catalog. Verified the processed *Tides of Verdance* EPUB. [Firmware and launcher](docs/firmware-launcher.md) · [Library sync](docs/library-sync.md)
- Repaired Bluetooth playback with PulseAudio and added stream-clock tracking after Lucas reported variable resume lag. [Audio and Bluetooth](docs/audio-bluetooth.md)
- Added the optional yellow narration highlight and enabled the global Storyteller CSS. [Reading display](docs/display.md)
- Reviewed firmware battery/suspend reports and stock SSH support. The [firmware notes](docs/firmware-launcher.md) cover the battery proposal. The [SSH guide](docs/local-ssh.md) covers the later post-reset trial.

See [recovery and upgrades](docs/recovery-upgrade.md) for the software archive, package and patch checksums, byte-for-byte verification and reversal. Follow [AGENTS.md](AGENTS.md) when updating the inventory or deploying a change. [OpenAI project guidance](https://developers.openai.com/codex/guides/agents-md/) · [Anthropic project guidance](https://code.claude.com/docs/en/memory)
