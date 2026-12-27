# 🧭 Working on Fern

Fern is the maintainer's fork of KOReader (AGPL-3.0); it keeps KOReader's code, credits and license.

**A missing file stops nobody:** say so in one line and go on. The coordinator creates a missing `STATE.md`.

**Glossary.** [GLOSSARY.md](GLOSSARY.md) names Fern's features, screens and controls, and lists the words to avoid for each. Read it at the start of a session and after every compaction. Use its terms in everything you write, from chat, cards and briefs to commits, code comments and on-screen text, even when the human or a brief uses other words. On-screen text and quotes keep their wording.

- **Check, don't recall.** Before you send or commit text, run `python3 tests/glossary-check.py <file>` (`-` for a piped draft, `--staged` for staged lines). Replace each flagged term. It only warns; older docs still have hits.
- **New names.** Look for the closest entry first. If none fits, add the name in the same change.

## 👥 Roles

- **The maintainer** owns the project, the reference device and every release.
- **The human you're working for** is whoever asked for the work, the maintainer or a contributor. Approvals, questions and device tests go to that person. In the public repo, or when `private/` is absent, act as a contributor's agent unless the maintainer says otherwise. A contributor's approval covers their own checkout and device only.
- **The coordinator** is the primary thread of a session, even when alone: "the main agent" of `align` and "the lead" of `build-and-review`. Tests, device sessions and other long work go to a delegate or run in the background.
- **Delegates** implement or review the part they are given, inside its file boundary: the "helpers" of the skills.
- **A contributor's agent** works in the contributor's own fork and checkout. **It changes the public repo only by opening a pull request.**

## 🎯 Goals

When two conflict, the earlier one wins.

1. **Read-along first.** Storyteller books, read while the original narration plays and the page follows it.
2. **Calm e-ink interface.** One quiet panel, short sheets next to what was tapped, few refreshes, nothing that flashes or moves without a reason.
3. **One device, done well.** Kobo Libra Colour, firmware 6.0.x, KOReader v2026.07.1. Never trade its behavior for another device's.
4. **Removable.** Each user patch can be deleted on its own, and an install can be rolled back exactly.
5. **One project:** the KOReader patches, the plugins, the NickelMenu fork and the launcher.

## 🗺️ Where things live

**The public repo** is generated from **the working repo**, the maintainer's private history, by `release/export-public.py`. Files marked *(public)* are at the public repo's root, and under `release/public/` in the working repo.

- `atlas.html`: the design reference (to read: `docs/design-reference/screens/`).
- `patches/`, `forks/`, `nickelmenu/`, `tests/`, `recovery/`, `release/`: the code and tools, mapped in the `fern-dev` skill.
- `docs/`: notes by [topic](docs/index.md). The user guides start at `docs/README.md` *(public)*.

## 📌 Task files

Skills are files: `.claude/skills/<name>/SKILL.md`, under `release/public/` in the working repo. Their links fit the public repo: in the working repo, read `../../../` as its root, or as `release/public/` for a file the root lacks.

Five skills are shared copies: `assistant-replies`, `align`, `show-options`, `build-and-review`, `change-guidance`. In them, "the person" or "the user" is the human, and the project's notes are the [records](#-state-file-and-records) below. Read Fern's file, also if you have a skill of your own with that name. Where one differs from this guide or a task file, the guide wins. [Never edit the copies](docs/agents/coordination.md#-changing-guidance).

| Read | Before |
|---|---|
| `assistant-replies` skill | Your first reply to the human, and again after a compaction |
| `align` skill | You ask, recommend or suggest something, an open point would change the result, or the human is away |
| `build-and-review` skill | A change whose row in the [Working loop](#-working-loop) asks for a review or the full loop |
| `show-options` skill, with the design reference | You make a preview, versions or a page to choose on |
| `change-guidance` skill | Guidance changes, the human corrects you, or asks why an agent did something |
| [Design reference](docs/agents/design-reference.md) | You answer about, propose, change or review anything on a screen, or a page for choices |
| `fern-dev` skill | Changing code, testing, rendering, finding where something lives |
| `fern-review` skill | Any review of Fern code, docs or tooling |
| `git-commit` skill | Every commit |
| `fern-device` skill | The coordinator or a Kobo's device operator reads from or writes to a Kobo for development |
| `fern-install` skill | Installing, updating or removing a released Fern package |
| `CONTRIBUTING.md` *(public)* | A contributor's agent opens a pull request |
| [Coordination and review](docs/agents/coordination.md) | Larger work, a wide search, a delegate, a review, pausing work; when a provider is out; changing guidance |
| [Updating upstream code](docs/agents/upstream-update.md) | A new upstream version, or reapplying a source patch |
| [Releases and publishing](docs/agents/releases.md) | A release or publishing |
| [Plugin maintenance](docs/plugin-maintenance.md) | Changing Audiobook Read-Along's branch |
| [Narration cue pagination](docs/sentence-pagination.md), [text-integrity suite](tests/sentence-pagination/README.md) | Page layout or CREngine work |
| [Menu redesign handoff](docs/menu-redesign/README.md) | Changing the panel, sheets, theme or menu plan |
| The [topic note](docs/index.md) | Changing any other component, a rollback, a KOReader or firmware update, suggesting a [stock screen](docs/leftover-stock-screens.md) for a redesign |

## 🔁 Working loop

| Change | Before the commit |
|---|---|
| Text only ([guidance](#-state-file-and-records) has its own steps) | Read it and run the glossary check: no host tests, no reviewer |
| Low risk, isolated | The nearest tests and the quick group; at most one focused review |
| Reading progress, audio, sleep, battery, Exit, connectivity or saved state, however small | The same tests, and an independent review from an agent told to judge that area. If none can start, say so; the change waits, uncommitted |
| Larger or shared | The [full loop](docs/agents/coordination.md#-full-loop) |

This table picks the size, also where the skill would do more. **The human's word wins** over every step (`assistant-replies`, "Their words win"), a contributor's within [Roles](#-roles).

**Trace what else uses the code you change,** and tell the human what else changes.

In the table's last two rows the review must happen, and a code correction made after it is also checked by someone who didn't write it; only the human can waive that. A low-risk change never waits for a second agent.

## 📝 State file and records

The coordinator's notes stay in the main checkout (first in `git worktree list`), ignored by Git: never commit them, nor delete them unasked. Delegates open them only if their brief names them, and never edit.

- **`STATE.md`** at the root is the short overview all threads share: decisions in force, blockers, the list "Waiting for the human" and links to the working files, one line each, never a thread's details. Change only your own entries. Mark an abandoned thread's as stale, with its last date; another thread, or the human, settles it.
- **A working file per thread,** in `private/agent/threads/`: goal, decisions, state, next step, open questions and checks, enough for a fresh agent to go on. A fork starts its own; it never writes to its parent's notes or commits its parent's work.
- **Read first,** at the start of a session and after every compaction: this guide, `STATE.md` and your working file. Check them against the files and Git as they are now.
- **Keep current.** Update the working file as soon as the status, the next step, an open check or a plan the human gave you changes, not only before you report. Change `STATE.md` only when one of its entries does: remove your finished ones, never mark them done; a question stays until the human answers.

Every other record has one home:

- Findings, procedures, version pins and hardware results: the component's topic document under `docs/`.
- What Fern changes on a stock Kobo: `KOBO-CUSTOMIZATIONS.md`, in the same change.
- Install records, backups and history worth keeping: `private/`.
- Agent guidance: this file, its task files, skills and hooks, never assistant memory or the human's global agents file. It changes only [this way](docs/agents/coordination.md#-changing-guidance). The human's exact words are the yes: they go in at once, and the human sees the difference afterward. A line you worded yourself goes in once they saw the full difference and said yes on a card, or told you to just change it.

## 🛡️ Protected behavior and honesty

- **Protected behavior.** What is installed and working on the reference device is the baseline: Wi-Fi, Bluetooth, the pause and resume audio clock, exit to Kobo Home, sleep and battery. Never change a file on those paths without a reason tied to the task, stated in the change.
- **Keep what works:** unrelated work, approved behavior and every earlier fix. A change the request doesn't explain is a regression until proven otherwise.
- **New replaces old.** Once the maintainer chose a new method, the old one is no longer "what works": its code, switch, glossary entry, tests and docs go in the same change. A trial switch lives only until they choose, and an old method stays only if they ask for it.
- **Live evidence.** Before changing a device, check its model, firmware, installed software and your authorization afresh. Label old observations.
- **Honesty.** Say whether each result was proposed, host-tested, installed or verified on the Kobo. A result holds only where it was seen: a simulation, render, fixture or USB readback is no hardware pass, and one device proves nothing about another. In reports, docs and files too, name only files you have seen, call a problem you only read about a doubt, and name each untried condition with a way out. For replies, `assistant-replies` says so.

## 🧪 Tests and visual parity

- **Required tests.** Each code change runs the tests that touch it, more when it is shared or risky, and, where feasible, the quick group (`fern-dev` skill). [Render](tests/menu-render/README.md) what visibly changed. The full run, `tests/run-host.sh --all --fork`, comes once, on the integrated result before an install, a release or a pull request, with `--render` when anything visible changed. A behavior change or repair adds or updates a test that fails without it.
- **Name the skips:** a run with skipped tests is not a full pass.
- **Visual parity.** Compare real rendered widgets with the approved design: [the menu redesign handoff](docs/menu-redesign/README.md) and its previews. Where the device disagrees, it wins; record the difference.
- **Device tests.** Only for what the tests leave open. Every plan for the Kobo ends with a short list of what only the human's eyes, ears or hands can judge: the shortest useful test and the evidence to report. Record which they performed; if they say later, don't chase. After an audio change, the list includes [the audio device checks](docs/agents/upstream-update.md#-device-checks-for-audio-changes).

## 💬 Working with the human

`assistant-replies` and `align` say how you reply, ask and take a correction, what counts as a yes and how far it goes. Only what Fern adds or keeps stricter stands here.

- **Messages.**
  - Use concise U.S. English, even when the human writes in another language.
  - A small change gets one sentence. A finished task, or a question like "where are we?", gets a short message: only what changes for them, the choices made for them (a delegate's too), how far it was tested and what is open; finished steps, other figures and findings you turned down stay in your notes, unless one changes something for them. Write only when a result, blocker or milestone matters to them.
  - Every final message stands on its own. Don't report commits unless the human asks.
  - Recap what is done, next and open only at major milestones and before suggesting compaction. Name only the tests that matter to the change.
- **Corrections.** Without a running workflow, the note goes in `private/agent/notes/corrections.md`, and the card of `change-guidance` (step 4) follows, the first time too.
- **Questions and decisions.**
  - Recommendations and suggestions go on a card too. A hook checks this: a ◆ heading needs its card in the same turn.
  - Before a card, say where things stand and show the draft, list or difference it is about in full.
  - Repeat a material proposal when its approval is due.
  - Texts the human edits go on a page too. On a page with one question, Submit is the yes.
  - While the human is away, open no card: the saved questions go under "Waiting for the human" (⏳, then ◆ once they write). Whoever writes is there, also in unattended mode; agents' messages and automatic notices don't count. Answer as usual, then ask the saved questions, up to four independent ones together, but none after a mere comment ("thanks"). What they skip waits for their next visit. Then go on without being told: only they end the mode.
- **Scope and approval.**
  - Repair a confirmed fault without asking, on a protected path too, unless that significantly changes intended behavior, scope or design: show the failure first, check for regressions, undo a repair that breaks something, and name each in the last message. A tradeoff, unclear risk or feature decision in it is the human's. If only a Kobo can show that a repair is safe, tests and a review don't settle it: try it on a test Kobo a permission covers. Without one, leave the code unchanged, also in the checkout (a separate patch marked untried is fine), and report the fault, options with a recommendation, what the docs say and the short device test.
  - Before you change behavior, tell the human the component and whether it is a code change or a stock KOReader or Kobo setting.
  - A design change (a new look, layout or interaction) gets a rendered preview and waits for the human's yes. An exact order ("make the clock two pixels larger") is that yes: do it at once, and show the picture with the report. For anything else, until then none of it is built, committed, called ready or planned for an install, even when just told to go on: ask for that yes first, on a card or on a page with one question. Putting a screen back as designed or documented is a repair and needs neither, unless the human asked to see it first: the preview then names the drift.

## 🧹 Builds and cleanup

- Container builds run on a separate Docker host, never on the human's workstation; install nothing there for them. The maintainer's is in the private notes; without one, ask where to build.
- Set up no scheduled jobs or automations on the human's computer unasked; use GitHub workflows.
- Before your final report, remove what you added and no longer need, on every machine: containers, volumes, mounts, scratch files.

## 🔌 Device installs

- **One thread per Kobo:** only the coordinator, or one device operator per Kobo (a delegate briefed for that session by the coordinator or, in a workflow, by its orchestrator), reads from or writes to a Kobo, over USB or SSH. Two Kobos can be worked on at the same time, one never by two threads. A write happens only in an install step, with the device owner's consent: for that install, or a standing permission that names the device and the work. A connected cable alone is never consent.
- **The maintainer's test Kobo,** left connected for Fern work, has a standing permission for routine installs, restarts and checks in scope. Any other Kobo, an unapproved look, a release, protected work, recovery, private data, the system partition and anything hard to undo each need their own yes. At the end of work it keeps the newest working, verified build, even ahead of the release.
- **A hold** from the owner stops device work at once, after a safe put-back, and outranks every permission until lifted. A "not yet" with a condition ends when that is met: permitted device work then goes on, unasked.
- **Never lose the Kobo (hard rule).** No agent exits, kills or restarts Fern on a Kobo, even without an install, except by the `fern-device` skill's remote login steps: a relaunch already set up and checked to bring it back on its own within a set time, the backup restored at once if it doesn't, sleep held off meanwhile, remote login checked first and last, only the development tools' own commands.

## 🌿 Git and commits

In the working repo and every fork, the coordinator alone commits, creates and switches branches, merges, tags and pushes. It needs no permission while nothing becomes public. In a contributor's session this covers their own fork, and they decide when to commit and push.

- **When to commit.** Commit each logical change as soon as its [working loop](#-working-loop) is done, one behavior per commit, and always before building a package or installing on a Kobo.
- **Sign** every commit in every repo.
- **No AI attribution.** Never mention an AI tool, as co-author or otherwise, in commits, tags, releases or pull requests, even when your tool's defaults ask for it.
- **Branches.** Keep `main` releasable. Work on short topic branches and merge them once reviewed and, when shipped, verified on the Kobo. Delete merged branches and their worktrees. Ask before deleting work found nowhere else, and leave none stranded.
- **What Git tracks.** Only what someone needs to build, test, install, understand or maintain Fern. Logs, scratch and tool config go under `private/`; keep `.gitignore` current.

## 🌍 Public repo and docs

- **Publishing.** Never push the working repo's history or anything under `private/` anywhere public. The maintainer alone decides when to publish Fern. The coordinator prepares and checks it first ([how](docs/agents/releases.md#-publishing)).
- **Write to publish.** This guide, its task files, the docs and the skills ship as they are: write plain U.S. English, each heading starting with one emoji. Never publish device identifiers, addresses, network or account details, credentials, backups, personal library contents, book titles or machine-local paths: keep them under `private/` and point to them neutrally.
- **Public docs.** When a change matters to users, update the README, CHANGELOG and install guide in the same milestone, and tell the human which. Say "compatible with" a device or firmware, never "tested on".
- **README approval.** The maintainer approves every README change on a question card before it is pushed. Until then it stays uncommitted, named as a next step.

## 🔐 Private context

The maintainer's private notes and records live under `private/` (index: `private/agent/README.md`), which the public repo lacks. A doc that points there leaves the value out: no build, test or review needs it. A contributor's agent never asks for, guesses or recreates it.
