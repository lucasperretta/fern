# 🌱 Contributing to Fern

## 🐛 Before you open an issue

- Fern is compatible with the **Kobo Libra Colour, firmware 6.0.x**. Name any other model in the title: [docs/compatibility.md](docs/compatibility.md) lists what to expect there.
- Check that the problem also happens after a restart of the Kobo.
- If it also happens in stock KOReader with Fern's patches removed, report it to [KOReader](https://github.com/koreader/koreader/issues) instead.
- **Never post private data.** Remove serial numbers, Wi-Fi names, Bluetooth and server addresses, tokens and private book titles from logs and screenshots.

## 🛠️ Making a change

1. **One behavior per pull request.** Small changes get reviewed; large ones wait.
2. **Say which part you touched:** a KOReader user patch (`patches/`), Audiobook Read-Along (`forks/audiobook.koplugin`), the NickelMenu fork, the launcher (`nickelmenu/`), or the docs.
3. **Run all host tests** on the finished change and include the summary line: `tests/run-host.sh --all --fork`. [docs/development.md](docs/development.md) explains the setup and how to render the menus.
4. **Say what you checked on a real device**, and what you could not check. A passing simulation is not a device test.
5. **Keep a user patch removable** by deleting its file.

## 🔎 How pull requests are reviewed

**An AI agent's review** comes first. It follows [AGENTS.md](AGENTS.md) and the [`fern-review` skill](.claude/skills/fern-review/SKILL.md). It comments and may request changes, but never approves, merges or pushes: the maintainer decides. If a finding doesn't hold, say why in a reply instead of changing the code.

**When the agent review runs.** For a pull request from a fork, the maintainer starts it after a first look. A skipped job is not a review, even when it shows green. The syntax checks (`Lint`) and the host tests (`Tests`) run on every pull request.

## 🤖 Working with your own agent

AI-assisted contributions are welcome. Your agent starts with [AGENTS.md](AGENTS.md). Have a fresh agent review the change with `fern-review` first. You are responsible for what you submit: read it and test it.

## 📏 Ground rules for the code

- Fern follows KOReader's release, currently **v2026.07.1**. Patches that change KOReader's own files go in `patches/` as a diff against that release.
- In `forks/`, change only what the feature needs, so the forks can follow their upstreams.
- "Rules that bite" in the [`fern-dev` skill](.claude/skills/fern-dev/SKILL.md) apply to people too.
- New icons need a license Fern can ship (ISC, MIT, Apache-2.0 or your own work) and a line in the folder's `SOURCE.txt`.

## ⚖️ Licensing

By contributing you agree that your work is licensed under the license of the folder it goes into: AGPL-3.0 for Fern and Audiobook Read-Along, MIT for the NickelMenu fork, GPL-2.0 for the CREngine patches in `renderer/patches/`. See [NOTICE](NOTICE).
