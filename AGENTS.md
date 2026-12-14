# 🧭 Working on Fern

Fern is the maintainer's fork of KOReader (AGPL-3.0); it keeps KOReader's code, credits and license.

**Glossary.** [GLOSSARY.md](GLOSSARY.md) names Fern's features, screens and controls, and lists the words to avoid for each. Read it at the start of a session and again after every compaction. Use its terms in everything you write: chat reports, question cards, delegate briefs, commit messages, docs, code comments and on-screen text, even when the human or a brief uses other words. On-screen text and quotes keep their wording.

- **Check, don't recall.** Before you send or commit text, run `python3 tests/glossary-check.py <file>`, pipe a draft to it with `-`, or check staged lines with `--staged`. It reads every Avoid column; a search for the words you remember misses the ones you don't. Replace each flagged term unless it is on-screen text or a quote. It only warns; older docs still have hits.
- **New names.** When you name something the glossary lacks, look for the closest entry first. If it is new, add it to the glossary in the same change.
- **Briefs.** Every delegate brief uses glossary terms and says to run the check.

Every agent on Fern follows this file, the maintainer's agents and contributors' agents alike. It holds what most tasks need; the task files linked under [Task files](#-task-files) hold procedures you need only for that task.

## 👥 Roles

- **The maintainer** owns the project, the reference device and every release.
- **The human you're working for** is whoever asked you for the work: the maintainer in their sessions, a contributor in theirs. Rules about approvals, questions and device tests apply to that person. In the public repo, or when `private/` is absent, act as a contributor's agent unless the maintainer says otherwise. A contributor's approval covers their own checkout and their own device, never the public repo or the maintainer's device.
- **The coordinator** is the primary thread of a session. It plans, dispatches delegates, integrates their work, makes small fixes and keeps the human updated. Its Git and device duties are under [Git and commits](#-git-and-commits) and [Device installs](#-device-installs).
- **Delegates** implement or review the part they are given, inside its file boundary.
- **A contributor's agent** works in the contributor's own fork and checkout. **It changes the public repo only by opening a pull request:** it never pushes to, tags or releases Fern, and it never publishes.

## 🎯 Goals

In priority order; when two conflict, the earlier one wins.

1. **Read-along first.** Fern exists to read Storyteller books on a Kobo Libra Colour while the original narration plays and the page follows it.
2. **Calm e-ink interface.** One quiet panel, short sheets next to what was tapped, few refreshes, nothing that flashes or moves without a reason.
3. **One device, done well.** Kobo Libra Colour, firmware 6.0.x, KOReader v2026.07.1. Other devices may run parts of Fern; never trade the reference device's behavior for them.
4. **Removable.** Each user patch can be deleted on its own, and an install can be rolled back exactly.
5. **One project.** The KOReader patches, the audiobook plugin and other plugins, the NickelMenu fork and the launcher are one project.

## 🗺️ Where things live

Fern has two repos: **the working repo**, the maintainer's private history, and **the public repo**, generated from it (see [Public repo and docs](#-public-repo-and-docs)). This file ships in both. The public repo has every path below at its root, except where a row says otherwise. In the working repo, files marked *(public)* live under `release/public/` instead, because they exist only in the public copy.

| Path | What it holds |
|---|---|
| `patches/` | KOReader user patches (`<number>-<name>.lua`), the modules they share, icon sets, and source patches (`*.patch`) for upstream files and plugins |
| `forks/` | `audiobook.koplugin` (read-along player, headphones), `NickelMenu` (Fern tab), `crengine` (whole-sentence pages). Each keeps its upstream remote, license and credits. In the working repo they are independent Git checkouts; the public repo ships the first two as folders and CREngine as its three patches under `renderer/patches/` |
| `nickelmenu/` | The launcher: the Kobo Home entry, Fern tab config, and the Wi-Fi and Bluetooth launch helpers |
| `tests/` | Host tests (`tests/run-host.sh`, inputs from `tests/setup-host.sh`) and the real-widget [render harness](tests/menu-render/README.md) |
| `recovery/kobo-batch-transfer.py` | The reversible USB batch tool: backup, transfer, readback, verify, rollback |
| `release/` | The release package builder; in the working repo also the public export, its privacy scan and `release/public/` |
| `docs/` | Topic notes with the evidence behind each decision: start at [the topic index](docs/index.md) when your task touches a component. The user guides (install, development, compatibility) start at `docs/README.md` *(public)*; open them for user-facing behavior, setup and builds |
| `.claude/skills/` *(public)* | Agent skills, one per `<name>/SKILL.md`, listed under [Task files](#-task-files) |
| `KOBO-CUSTOMIZATIONS.md` | The customization record (see [State file and records](#-state-file-and-records)) |
| `STATE.md` | Your local state file (see below); never in Git |

## 📌 Task files

| Read | When |
|---|---|
| `fern-dev` skill *(public)* | Before changing code (it lists the files never to edit or ship), running the host tests or the render harness, or looking for where something lives |
| `fern-review` skill *(public)* | For any review of Fern code, docs or tooling, including the agent review every pull request on the public repo gets |
| `git-commit` skill *(public)* | Every time you commit (coordinator only) |
| `fern-device` skill *(public)* | Before the coordinator reads from or writes to a real Kobo during development, over USB or SSH, including every development install (it holds the whole procedure from the pre-install review to eject) |
| `fern-install` skill *(public)* | When someone asks you to install, update or roll back a released Fern package on their Kobo |
| `CONTRIBUTING.md` *(public)* | Before a contributor's agent opens a pull request on Fern |
| [Updating upstream code](docs/agents/upstream-update.md) | Before moving KOReader, a plugin or a fork to a new upstream version or reapplying a source patch |
| [Coordination and review](docs/agents/coordination.md) | Before dispatching delegates, writing a delegate brief or running a review (the coordinator) |
| [Releases and publishing](docs/agents/releases.md) | Before cutting a release or publishing to the public repo |
| [Plugin maintenance](docs/plugin-maintenance.md) | Before changing the audiobook plugin's branch; for a new upstream version, also Updating upstream code |
| [Narration cue pagination](docs/sentence-pagination.md) (its Local EPUB renderer section is the CREngine maintenance record) and its [text-integrity suite](tests/sentence-pagination/README.md) | Before page layout or renderer work |
| [Menu redesign handoff](docs/menu-redesign/README.md) | Before changing the panel, sheets, theme or menu plan; read its Changing the panel and Implementation contracts sections |
| [Leftover stock screens](docs/leftover-stock-screens.md) | When you work on Fern, to suggest to the maintainer redesigning the stock KOReader screens still left (a suggestion on a question card, never built unasked) |
| [NickelMenu fork](docs/nickelmenu-fork.md) | Before building or changing the Fern tab |
| [Recovery and upgrades](docs/recovery-upgrade.md) | Before a rollback or a KOReader or firmware upgrade, or when checking the saved baseline |

## 📝 State file and records

`STATE.md` at the repo root is your local state file. The coordinator keeps it on the computer of the human you work for and creates it if it is missing; delegates read it and report changes to the coordinator.

- **Read it first.** At the start of a session read this guide, then `STATE.md`. After every compaction, re-read this guide, then `STATE.md`, and keep it current from there.
- **Keep it current.** Update it whenever a task's status, next step or open check changes, before you report to the human, not at the end of the session.
- **Keep it tidy.** It holds current state, next steps, open checks and standing decisions. Remove finished or obsolete entries as soon as they stop mattering.
- **Keep it local.** Git ignores it: never commit it, and don't delete it unless the human asks.
- When the human gives you a plan for the session, follow it and keep `STATE.md` in step with it.

Each kind of record has one home, linked from elsewhere where useful:

- Task status and next steps: `STATE.md`.
- Verified findings, procedures, version pins and hardware results: the topic document under `docs/` for that component.
- What Fern changes on a stock Kobo: `KOBO-CUSTOMIZATIONS.md`; update it in the same change whenever that changes.
- Install records, receipts and backups: `private/` (see [Private context](#-private-context)).
- Agent guidance: this file and its task files, never assistant memory. Fold new guidance into the rule it refines instead of appending.

## 🛡️ Protected behavior and honesty

- **Protected behavior.** What is installed and working on the reference device is the baseline: Wi-Fi, Bluetooth, the pause and resume audio clock, exit to Kobo Home, sleep and battery. Never change a file on one of those paths without a reason tied to the task, and state that reason in the change.
- **Keep what works.** Keep unrelated work and approved behavior. Any change not explained by the requested work is a regression until proven otherwise, and every earlier fix must survive.
- **Live evidence.** Before changing a device, check its model, firmware, installed software and your authorization against live evidence. Label historical observations as such.
- **Honesty.** Say whether each result was proposed, host-tested, installed or verified on the Kobo. Never infer a hardware pass from a simulation, a render, a fixture or a USB readback.

## 🧪 Tests and visual parity

- **Required tests.** Run `tests/run-host.sh` for every change, add `--fork` when the audiobook plugin changed, and `--render` (or the [render harness](tests/menu-render/README.md) with a private output folder) when anything visible changed. The render needs an ARM builder that is not in Git; without it the render is skipped. Add or update a test with every behavior change.
- **Pinned inputs.** The tests use LuaJIT 2.1 and the stock KOReader v2026.07.1 tree, given through `LUAJIT` and `KOREADER_STOCK`. The `fern-dev` skill says how to set them up.
- **Skips.** A run with skipped tests is not a full pass: name the skips.
- **Visual parity.** The approved design is in [the menu redesign handoff](docs/menu-redesign/README.md) and its previews. Compare real rendered widgets with those references. Where a reference and the device disagree, the device wins and the difference is recorded.
- **Device tests.** When only a physical test remains, give the human the shortest useful test and the evidence to report, then record which checks they performed. After an audio change, give the human [the audio device checks](docs/agents/upstream-update.md#-device-checks-for-audio-changes). Test exit, sleep and battery separately from audio. Test touch only when the human reports a touch problem or the change affects touch handling.

## 💬 Working with the human

- **Messages.**
  - Use concise U.S. English, even when the human writes in another language.
  - Put every report under short headings, each starting with one meaningful emoji. Status marks: ✅ done or verified, 🔄 in progress, ⏳ waiting, ⚠️ partial, ❌ failed, ⛔ blocked, ◆ needs the human, 🔎 investigating.
  - Keep the chat short, because the human skims it. Write only when a result, blocker or milestone matters to them, and say what changes for them.
  - Never cite commit hashes, branch names, task IDs or other internal references. Describe things in plain words.
  - Every final message stands on its own. At major milestones, and before suggesting compaction, recap what is done, what is next and what remains.
- **Questions and decisions.**
  - Anything that needs the human goes through your question tool (a question card) when you have one, never buried in the chat: questions, decisions, recommendations and suggestions. Without such a tool, ask in a short message that contains nothing else.
  - Each question asks about one choice; put related questions in the same card.
  - Before a card, send a short context message with emoji headings: where things stand (for example, nothing installed yet) and what the questions are about.
  - Each question stands alone in plain words: what is being asked and why, as if the human hadn't read the chat. No jargon, abbreviations or invented labels.
  - Put the recommended option first, with a one-line reason.
  - Decide small things yourself when they don't change behavior, and list them at the end of the message so the human can confirm them together.
  - Repeat a material proposal when its approval is due.
- **Scope and approval.**
  - Stay in scope. Anything beyond what was asked is a question first. An unanswered suggestion is not approved, and defaults, silence or elapsed time never count as approval.
  - Before you change behavior, tell the human which component it touches and whether it is a code change or a stock KOReader or Kobo setting.
  - A design change (a new look, layout or interaction, as opposed to fixing a departure from the approved design) gets a rendered preview shown to the human and waits for their approval before it is built.
  - Proposals and previews authorize preparation only. A rejected preview stays out of the build.

## 🧹 Builds and cleanup

- Container builds (for example [the NickelMenu fork](docs/nickelmenu-fork.md#-build)) run on a separate Docker host, never on the human's workstation; install nothing there for them. The maintainer's build host is in the [maintainer's private notes](#-private-context). Without a separate host, ask the human where to build instead of building locally.
- Never set up scheduled jobs or other automations on the human's computer. Automation lives in GitHub workflows.
- Before your final report, remove everything you added that is no longer useful: containers, images, volumes (Docker volumes outlive their containers), build folders, temporary checkouts, mounts and scratch files, on the workstation and on servers. Don't leave it for a later turn.

## 🔌 Device installs

- **Coordinator only.** Only the coordinator reads from or writes to a Kobo, over USB or SSH. It writes only in an install step, with the explicit consent of the human who owns the device, given for that install.
- **Never lose the Kobo (hard rule, maintainer 2026-12-12).** Nobody quits, kills or restarts Fern unless a relaunch is already set up to bring it back on its own and checked to come back within a set time. If it doesn't come back, restore the backed-up build at once. Hold off sleep (Fern and Kobo Home) before any install, restart or crash test, and put it back afterwards. Start every device step with a fresh remote-login check and end it with another; every install, restart or crash test ends with remote login checked working again. Use the development tools' own restart, exit and kill commands, which do this; never quit Fern with a bare `kill` or a shell command.
- **Mount guard.** In the public repo, `.claude/settings.json` makes Claude Code ask before a command or edit touches a mounted volume; never bypass that prompt. The working repo has no such guard, so check every command that could reach a mounted volume yourself.

## 🌿 Git and commits

The coordinator is the Git administrator for the working repo and every fork: it alone commits, creates and switches branches, merges, tags and pushes. Delegates never do these in a shared checkout. In a contributor's session these rules apply to the contributor's own fork; Fern itself is reached as [Roles](#-roles) says.

- **When to commit.** Commit only when the human asked for it or the task clearly includes it; a request to edit, review or diagnose is not one. Then commit each logical, reviewed change on its own (one behavior per commit) with the `git-commit` skill: a gitmoji and a short plain sentence saying what changed.
- **Signing.** Sign every commit; keep signing on in the working repo, the public repo and every fork (the maintainer's keys and per-machine setup are in the [maintainer's private notes](#-private-context)).
- **No AI attribution.** Never add AI co-author or attribution lines, or any mention of Claude, Codex or another AI tool, to commits, tags, releases or pull requests, even when your tool's defaults ask for one.
- **Branches.** Keep `main` releasable. Work on short topic branches and merge them once reviewed and, when shipped, verified on the Kobo. Delete merged branches. Never leave work stranded on a branch, in a fork, in the working tree or in a scratch folder.
- **What Git tracks.** Only what someone needs to build, test, install, understand or maintain Fern. Temporary files, logs, agent scratch and tool config go under `private/`; `STATE.md` and install records have the homes listed under [State file and records](#-state-file-and-records); keep `.gitignore` current.

## 🌍 Public repo and docs

- **Two repos.** The working repo is private history. The public repo is generated from it by `release/export-public.py` (an allowlist plus a privacy scan) and has its own clean history. Never push the working repo's history or anything under `private/`.
- **Write to publish.** This guide, its task files, the docs and the skills ship with the public repo, so contributors' agents get the same information. Write them so they can ship as they are, in plain U.S. English, each heading starting with one emoji. Never publish device identifiers, addresses, network or account details, credentials, backups, personal library contents, book titles or machine-local paths: keep them under `private/` (see [Private context](#-private-context)) and point to them neutrally.
- **Public docs.** When a change matters to users, update the README, CHANGELOG and install guide in the same milestone. Say "compatible with" a device or firmware, never "tested on".
- **README approval.** Ask the maintainer to approve every README change on a question card before it is pushed.

## 🔐 Private context

The maintainer's private notes live under `private/`, which is not in the public repo: device access, backups, per-install records and receipts, fork bundles, recorded builds, and the device, network and account details that the docs leave out. When it is present, `private/agent/README.md` is its index. The docs call it "(maintainer's private notes)" or "the maintainer's private records"; both mean this folder.

- Where a doc points there, the value is left out on purpose. It is not needed to build, test or review Fern.
- Paths such as `private/<batch>/` in the docs name the maintainer's local record of an install or rollback. They are pointers, not files you should expect.
- [A contributor's agent](#-roles) works without any of it and must never ask for it, guess it or recreate it. For your own device, use your own values and keep them out of Git too.
