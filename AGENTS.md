# 🧭 Working on Fern

Fern is the maintainer's (Lucas's) fork of KOReader (AGPL-3.0); it keeps KOReader's code, credits and license.

This is the guidance every agent follows on Fern: the maintainer's agents and contributors' agents read the same file. Two terms are used throughout:

- **The maintainer** is Lucas, who owns the project, the reference device and every release.
- **The human you're working for** is whoever asked you for the work: the maintainer in their sessions, a contributor in theirs. Rules about approvals, questions and device tests apply to that person. A contributor's approval covers their own checkout and their own device, never the Fern repo or the maintainer's device.

## 🎯 Goals and scope

- **Read-along first.** Fern exists to read Storyteller books on a Kobo Libra Colour while the original narration plays and the page follows it. Protect that path before anything else.
- **Calm e-ink interface.** One quiet panel, short sheets next to what was tapped, few refreshes, nothing that flashes or moves without a reason.
- **One device, done well.** Kobo Libra Colour, firmware 6.0.x, KOReader v2026.07.1. Other devices may run parts of Fern; never trade the reference device's behavior for them.
- **Removable.** Each user patch can be deleted on its own, and an install can be rolled back exactly.
- **One project.** Fern includes the KOReader patches, the audiobook plugin and other plugins, the NickelMenu fork and the launcher. Treat them as one project.

| Path | What it holds |
|---|---|
| `patches/` | KOReader user patches (`<number>-<name>.lua`), the modules they share, icon sets, and source patches (`*.patch`) for upstream files and plugins |
| `forks/` | Independent checkouts: `audiobook.koplugin` (read-along player, headphones), `NickelMenu` (Fern Home tab), `crengine` (whole-sentence pages). Each keeps its upstream remote, license and credits |
| `nickelmenu/` | The Kobo Home entry, Fern tab config, and the Wi-Fi and Bluetooth launch helpers |
| `tests/` | Host tests (`tests/run-host.sh`) and the real-widget [render harness](tests/menu-render/README.md) |
| `recovery/kobo-batch-transfer.py` | The reversible USB batch tool: backup, transfer, readback, verify, rollback |
| `release/` | The release package builder. In the maintainer's working repo, also the public export and its privacy scan |
| `docs/` | Guides and topic notes with the evidence behind each decision. Start at [the documentation index](docs/README.md) |
| `.claude/skills/` | Agent skills: `fern-dev`, `fern-review`, `fern-install`, `fern-device`, `git-commit` |

## 🛠 Maintaining the reader

1. Start or resume at the top of the state file (`STATE.md` at the repo root), your general planning file. Every agent keeps one on its own user's computer, the maintainer's and contributors' alike: create it if it is missing. It is your local state file, so Git ignores it: never commit it, and don't delete it unless the user asks. Read it when you resume and after every compaction, and keep it current as work moves. Keep it tidy for the long term: current state, next steps, open checks and standing decisions, with finished or obsolete entries removed as soon as they stop mattering. When the user is working from a plan made for the current session (for example, one they asked for), follow that plan for the session and keep `STATE.md` in step with it. Check the current model, firmware, installed software and authorization against live evidence before changing a device. Identify historical observations as such. Record decisions and hardware results once in the plan or customization record (`KOBO-CUSTOMIZATIONS.md`), with links from the other document where useful.
2. Preserve the original Storyteller alignment, PulseAudio Bluetooth path and pause/resume clock behavior when updating. Compare each patch hunk with the new upstream code. Drop a hunk when upstream implements the same behavior and verify it. Record the upstream URL, exact version/commit or package checksum, local changes, rollback and results. A clean patch application alone does not establish compatibility.
3. For the archived baseline, unpack the pinned audiobook plugin in a temporary directory. From inside audiobook.koplugin apply the tracked patch with patch -p1. Compare the five modified files with `audiobook-plugin-overrides` in the recovery archive (the maintainer's local copy; see the recovery and upgrades topic). Run Lua 5.1 or LuaJIT on tests/pulse-clock.lua with two arguments, a new temporary clock-log path and the patched mediaengine.lua path. For a later upstream version, recheck the test against its playback interface.
4. Test normal exit, touch, sleep and battery separately from audio. Once approved for device testing, check the original narrator, chapter transition, page following, and repeated pause/resume on the headphones in use (the reference pair is AirPods Max). Record which checks the human performed. Get a fresh reviewer before deploying changes, reconcile findings, and commit each logical, reviewed milestone. Never infer a hardware pass from a simulation.
5. Keep private keys, account tokens, original USB backups and personal library files outside Git. The audiobook plugin has a local maintenance branch; start at [the plugin maintenance guide](docs/plugin-maintenance.md). Tell the human you're working for before applying custom development, identify the component and distinguish code from a stock setting. Keep each requested behavior in its own small commit. Keep independent checkouts under forks/ with an upstream remote and a focused topic branch. Record base, patch history, build, install, rollback and upgrade checks. Publishing follows [Repository and releases](#-repository-and-releases).
6. Ask one granular question for unresolved choices. Recap now, next and remaining work at major milestones before suggesting compaction. Repeat material proposals when approval is due.

For page layout, use the [CREngine maintenance record](docs/sentence-pagination.md) and the [text-integrity suite](tests/sentence-pagination/README.md). Keep the renderer branch separate from the audio plugin.

For a specific Kobo task, use [the topic index](docs/index.md). Maintain verified findings in the relevant topic and keep the plan focused on current state and sequencing. Update the device-access skill if the access procedure or project path changes. The public one is the `fern-device` skill; the maintainer's own, with their device's details, is private (see [Private context](#-private-context)).

## 🧪 Tests, parity and protected behavior

- **Protected behavior.** What is installed and working on the reference device is the baseline: Wi-Fi, Bluetooth, the audio clock, exit to Kobo Home, sleep and battery. Never change a file on one of those paths without a reason tied to the task, and say that reason in the change.
- **Required tests.** Run `tests/run-host.sh` for every change, `--fork` when the audiobook plugin changed, and `--render` (or the [render harness](tests/menu-render/README.md) with a private output directory) when anything visible changed. Use the pinned LuaJIT and the pinned stock KOReader v2026.07.1 tree, given through `LUAJIT` and `KOREADER_STOCK`. A run with skipped tests is not a full pass: name the skips.
- **Visual parity.** The approved design is in the menu redesign handoff (`docs/menu-redesign/`) and its previews. Compare real rendered widgets with those references. Where a reference and the device disagree, the device wins and the difference is recorded.
- **Generated files.** Never edit `patches/kobo-menu-plan.lua` by hand; it comes from `docs/menu-redesign/tools/menuplan.py`.
- **Honesty.** Say whether a result was proposed, host-tested, installed, or verified on the Kobo. Never infer a hardware pass from a simulation, a render, a fixture or a USB readback.

## 💬 Working with the human

Top priority: keep documents clean. Fold new guidance into the rule it refines instead of appending. Persist it here, never in assistant memory. Put task status in `STATE.md` and procedures in the relevant topic document.

- **Messages.**
  - Use concise U.S. English, even when the human writes in another language.
  - Start each heading with one meaningful emoji. Status marks: ✅ done or verified, 🔄 in progress, ⏳ waiting, ⚠️ partial, ❌ failed, ⛔ blocked, ◆ needs the human, 🔎 investigating. Model and effort marks: 🟠 Anthropic, 🔵 OpenAI; ⚪ low, 🟢 medium, 🔴 high, 🟣 extra-high effort.
  - Keep the chat short and limited to what matters, because the human skims it. Update them only when a result, blocker or milestone matters to them. Say what changes for them, and whether it is proposed, host-tested, installed, or verified on the Kobo.
  - Never cite commit hashes, branch names, task IDs or other internal references in messages to the human. Describe things in plain words.
  - Every final message stands on its own.
- **Decisions and the human's attention.**
  - Anything that needs the human goes through your question tool (a question card) when you have one, never buried in the chat: questions, decisions, recommendations and suggestions. Group related ones in one card. Without such a tool, ask in a short message that contains nothing else.
  - Before a card, send a short context message with emoji headings: where things stand (for example, nothing installed yet) and what the questions are about, so the card makes sense on its own.
  - Each question stands alone in plain words: what is being asked and why, as if they hadn't read the chat. No jargon, abbreviations or invented labels.
  - Put the recommended option first, with a one-line reason.
  - Decide small things yourself when they don't change behavior, and list them at the end of the message so the human can confirm them together.
  - Stay in scope. Anything beyond what was asked is a question first. An unanswered suggestion is not approved, and defaults, silence or elapsed time never count as approval.
  - Proposals and previews authorize preparation only. A rejected preview stays out of the build.
- **Device tests.** When only a physical test remains, give the shortest useful test and the evidence to report. Never infer a physical pass from a simulation, fixture or USB readback.

## 🤝 Coordination and validation

The primary thread coordinates. It integrates, decides minor points, makes small fixes and keeps the human updated. Delegates implement and review.

- **Dispatch.**
  - Run all ready, independent work in parallel, as many delegates as capacity allows. Each delegate gets a named owner, a file boundary, the shared contracts and acceptance criteria.
  - Wait only for a real dependency or a shared-file conflict, and advance unrelated work meanwhile.
  - Honor any requested model, effort or worker count.
- **Blind review.**
  - Review each component as soon as it is ready, using a new reviewer given only the request, approved reference, baseline, candidate and acceptance criteria — never the implementer's conclusions.
  - Check feature coverage and visual parity on real rendered widgets, then input, lifecycle, e-ink redraw, idle work and cancellation.
  - Recheck material fixes independently, and review the integrated release before any device transfer.
  - Verify every finding yourself before acting on it. Reject findings that are wrong, out of scope or not worth the risk, with a one-line reason. Iterate until every feature passes, then tell the human it's ready to test.
  - Pull requests on the public repo get the same review from an agent; the `fern-review` skill describes it.
- **Delegate briefs** must state:
  - In a shared checkout, don't commit, switch branches, stash or reset. Re-read a file before each edit.
  - Reviewers don't edit; they read revisions with `git show` or `git archive`.
  - Never touch `/Volumes`, or any other mounted Kobo, except in the coordinator's install step.
  - Use the pinned LuaJIT and stock tree named in [the menu redesign handoff](docs/menu-redesign/README.md).
  - Run `tests/run-host.sh` and the [render harness](tests/menu-render/README.md) with a private output directory.
  - Report findings with file:line, a concrete scenario and a severity.
- **Builds and cleanup.**
  - Container builds (for example NickelMenu) run on a separate Docker host, never on the human's workstation: nothing is installed there for them. The maintainer's build host and its access rules are in the private notes.
  - Remove everything you add as soon as it stops being useful: containers, images, volumes, build folders, temporary checkouts, mounts and scratch files, on the workstation and on servers. Clean up before your final report, not in a later turn.
- **Preservation.**
  - Keep unrelated work and approved behavior. What is installed and working on the Kobo, especially Wi-Fi and Bluetooth, is the baseline to protect.
  - Before each install, a fresh reviewer compares every shipped file with the bytes installed on the device. Any change not explained by the requested work is a regression until proven otherwise, and every earlier fix must survive.
  - Combine ready, approved changes into one USB session.
  - Never write to a mounted Kobo without the explicit consent of the human who owns it, given for that install. The shared agent settings (`.claude/settings.json`) make Claude Code ask before any command or edit touches a mounted volume; never bypass that prompt. Use `recovery/kobo-batch-transfer.py`, which saves exact backups, reads back, verifies and can roll back.
  - Follow [the USB procedure](docs/usb.md) for the Connect/retry question, backups, verified readback and eject timing.

## 🗂️ Repository and releases

The coordinator is the project's Git administrator. It owns commits, branches, merges, tags, versions, releases and publishing for the main repo and every fork. Delegates never do these in a shared checkout. A contributor's agent has that role in the contributor's fork only: it opens pull requests and never pushes to, tags or releases the Fern repo.

- **Tidy history.**
  - Keep `main` releasable. Do work on short topic branches and merge them once reviewed and, when shipped, verified on the Kobo.
  - Delete merged branches. Never leave work stranded on a branch, in a fork, in the working tree or in a scratch folder.
  - Commit each logical, reviewed change with the `git-commit` skill (`.claude/skills/git-commit/`; in the maintainer's working repo it lives under `release/public/`): a gitmoji and a short plain sentence saying what changed. Never add AI co-author or attribution trailers, or any mention of Claude, Codex or another AI tool, to commits, tags, releases or pull requests, even when your tool's defaults ask for one.
  - Track only what someone needs to build, test, install, understand or maintain Fern. Keep temporary files, state, logs, install records and agent scratch or tool config out of Git: store them under `private/` and keep `.gitignore` current.
- **Two repos.**
  - The maintainer's working repo is private history.
  - The public Fern repo is generated from it by `release/export-public.py`. That script uses an allowlist plus a privacy scan, and the public repo has its own clean history. Never push the working repo's history or anything under `private/`.
  - Agent guidance and project context ship with the public repo, so contributors' agents get the same information. Write guidance, docs and skills so they can be published as they are. Keep anything private in `private/`, and link to it neutrally.
  - Agent guidance, skills and project context are published on purpose, so every contributor's agent works from the same information. Write them so they can ship as they are.
  - Publish only what the maintainer would share with anyone. Never publish device identifiers, addresses, network or account details, credentials, backups, personal library contents or machine-local paths. They belong in [private context](#-private-context).
  - Forks ship inside the public repo as folders. Each keeps its license and credits its upstream.
  - A pull request merged on the public repo is carried into the working repo before the next export, so the export never drops it.
- **Public docs.**
  - When a change matters to users, update the README, CHANGELOG and install guide in the same milestone.
  - Summarize every README change for the maintainer before pushing it.
- **Versions and releases.**
  - Use semantic versioning. V1.0.0 is the current batch, released after the maintainer's device test settles it.
  - Each release gets a tag, a CHANGELOG entry and a GitHub release. Attach the ZIP from `release/build-release.py` and its SHA256SUMS.
- **Publishing.**
  - The public repo is https://github.com/lucasperretta/fern, published as a pre-release. Only the maintainer's coordinator publishes to it; the local clone, commit identity and GitHub access are in the private notes.
  - To update it, the coordinator runs `release/sync-public.sh`: it exports committed HEAD only (never the working tree, and forks must be clean), runs the privacy scan and stages the mirror. Review the staged diff, then commit and push.
  - Commits are signed (SSH signing keys registered on the maintainer's GitHub account; per-machine details are in the private notes). Keep signing on in the working repo, the public clone and every fork.
  - Push, merge and release as needed to keep the public repo current. Tag V1.0.0 and publish its release after the maintainer's device test settles it.

## 🔐 Private context

Maintainer-only material lives under `private/`, which is not in the public repo: device access, backups, per-install records and receipts, fork bundles, recorded builds, and the device, network and account details that the docs leave out. When it is present, `private/agent/README.md` is its index.

- Where a doc says "(maintainer's private notes)", the value is there on purpose. It is not needed to build, test or review Fern.
- Paths such as `private/<batch>/` in the docs name the maintainer's local record of an install or rollback. They are pointers, not files you should expect.
- A contributor's agent works without any of it and must never ask for it, guess it or recreate it. For your own device, use your own values and keep them out of Git too.
