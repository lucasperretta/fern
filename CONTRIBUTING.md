# 🌱 Contributing to Fern

Contributions are open. Fern is a small personal project built around one device, so the most useful ones are careful bug reports and small, focused changes.

## 🐛 Before you open an issue

- Fern is compatible with the **Kobo Libra Colour, firmware 6.0.x**. Reports from other models are welcome, but say so in the title. [docs/compatibility.md](docs/compatibility.md) lists what to expect elsewhere.
- Check that the problem also happens after a restart of the Kobo.
- If it also happens in stock KOReader with Fern's patches removed, report it to [KOReader](https://github.com/koreader/koreader/issues) instead.
- **Never post private data.** Remove serial numbers, Wi-Fi names, Bluetooth addresses, server addresses, tokens and book titles you would rather keep to yourself from logs and screenshots.

## 🛠️ Making a change

1. **One behavior per pull request.** Small changes get reviewed; large ones wait.
2. **Say which part you touched:** a KOReader user patch (`patches/`), the audiobook plugin (`forks/audiobook.koplugin`), the NickelMenu fork, the launcher (`nickelmenu/`), or the docs.
3. **Run the host tests** and include the summary line:

   ```sh
   tests/run-host.sh          # project tests
   tests/run-host.sh --fork   # also the audiobook plugin tests
   ```

   [docs/development.md](docs/development.md) explains what the tests need and how to render the menus without a device.
4. **Say what you checked on a real device**, and what you could not check. A passing simulation is not a device test.
5. **Keep rollback simple.** A user patch should stay removable by deleting its file.

The pull request template repeats this as a checklist.

## 🔎 How pull requests are reviewed

Every pull request gets two reviews: first an AI agent, then the maintainer.

**The agent review.** An agent reads the change against [AGENTS.md](AGENTS.md) and the [`fern-review` skill](.claude/skills/fern-review/SKILL.md), the same guidance the maintainer's own agents work under. It checks:

- **Correctness:** the code does what the change says, on every path, and patches fail closed.
- **Safety:** Wi-Fi, Bluetooth, the audio clock, exit and sleep keep working; nothing writes to a device outside the backup-and-rollback tool; rollback stays simple.
- **Scope and goals:** one behavior, and it fits Fern: read-along with Storyteller, a calm e-ink interface, the Kobo Libra Colour.
- **Tests:** new behavior has a test, and the host tests were run.
- **Visual parity:** visible changes match the approved design.
- **Privacy:** no serial numbers, addresses, network names, tokens or local paths.
- **Honesty and docs:** no device result claimed from a simulation; user-visible changes are documented.

It posts one summary comment and inline comments, each finding with a file and line, a concrete scenario and a severity. It may request changes for serious problems. It never approves, merges or pushes.

**The maintainer's review.** The maintainer reads the change and the agent's findings, and decides. Nothing merges without the maintainer's approval.

**If your pull request comes from a fork**, the agent review does not start by itself: GitHub gives workflow runs from forks no access to the repository's secrets, and Fern does not work around that. The maintainer starts the review after a first look at your change. The syntax checks (`Lint`) and the host tests (`Tests`) run on every pull request.

The agent can be wrong. If a finding doesn't hold, say why in a reply; you don't have to change code to satisfy it.

## 🤖 Working with your own agent

AI-assisted contributions are welcome; Fern itself was built with a lot of help from AI coding assistants. The repository ships the same agent guidance, skills and project documentation the maintainer's agents use, so yours can work with full context:

- [AGENTS.md](AGENTS.md) is the guidance: goals, protected behavior, device safety, required tests, privacy, how to report. Claude Code, Codex and similar tools read it on their own ([CLAUDE.md](CLAUDE.md) points to it).
- [`.claude/skills/`](.claude/skills/) holds the skills: `fern-dev` (set up, test, render), `fern-review` (review a change the way the project does), `fern-install` (install a release on a Kobo), `fern-device` (reach a device for development) and `git-commit`.
- [`docs/`](docs/README.md) holds the guides, the project's topic notes and the design references.

A good routine: let your agent build the change with `fern-dev`, then have a fresh agent review it with `fern-review` before you open the pull request. That is the review it will get here.

You are responsible for what you submit: read it, test it, and say in the pull request how it was checked.

## 📏 Ground rules for the code

- Fern follows KOReader's release, currently **v2026.07.1**. Patches that change KOReader's own files go in `patches/` as a diff against that release.
- Keep upstream code recognizable. In `forks/`, change only what the feature needs, so the forks can follow their upstreams.
- Don't edit `patches/kobo-menu-plan.lua` by hand; it is generated.
- The audiobook fork's `btmanager.lua` is never shipped as it is. The release carries a pinned build of that file; see [docs/development.md](docs/development.md#-release-package).
- New icons need a license Fern can ship (ISC, MIT, Apache-2.0 or your own work) and a line in the folder's `SOURCE.txt`.

## ⚖️ Licensing

By contributing you agree that your work is licensed under the license of the folder it goes into: AGPL-3.0 for Fern and the audiobook plugin, MIT for the NickelMenu fork, GPL-2.0 for the CREngine patches in `renderer/patches/`. See [NOTICE](NOTICE).
