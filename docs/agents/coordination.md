# 🤝 Coordination and review

## 🔁 Full loop

The `build-and-review` skill has the steps. Fern adds:

- **Before the brief,** check that it can be done, and show the human the approaches worth comparing, with pros, cons, unknowns and your recommendation.
- **The reviewer brief** also names the approved reference and the `fern-review` skill, whose report form counts.
- **At the end,** commit, install only if a permission covers it, after the install's own check, merge, and say what the human still tests.

## ⏱️ Pace and pauses

- **Pausing for capacity.** Before you put off heavy work, note its owner, branch, evidence, reason and next action in the working file. Reread it when a heavy job ends, capacity returns or you resume; settle each at the end.
- **Large steps.** Set each one's first useful result and how long preparing may take. When that time is up, keep what was learned, then simplify, change course or stop.

## 🚦 Dispatch

The rules of the `build-and-review` skill ([its steps](../../.claude/skills/build-and-review/references/lead.md)) for wide searches (step 1), splitting work (step 3), models and providers (step 4) hold for every delegate, not only in a change.

- Run all ready, authorized work side by side, as far as capacity allows. Only a real dependency, a shared file, decision or cause makes it wait.
- Give a wide search to a read-only delegate, and open the sources that matter yourself.

- A brief names the interfaces its part shares with others; for the panel, the [implementation contracts](../menu-redesign/README.md#-implementation-contracts).
- When an approved plan moves work to another provider, record why and tell the human.

## 📋 Delegate briefs

Every brief, also for a search or a preview, holds every requirement and keeps facts and guesses apart. It asks the delegate to say at once if a source is missing, and at the end what was not checked. It never mentions scoring, tests kept aside or later reviews. Add the lines for the role (a device operator: its session's rules instead of the Kobo line):

```text
Everyone:
- Don't commit, switch branches, stash or reset. Re-read a file right before each edit.
- Never read from or write to a Kobo, over USB or SSH, and never touch a mounted Kobo volume (/Volumes, /media, /run/media or a drive letter).
- Use GLOSSARY.md terms, and run python3 tests/glossary-check.py on your report and added text.
Builder of code:
- Plan how to build your part yourself. Return what your limits don't settle as open questions.
- Run the tests that touch your change and the quick Wi-Fi, Bluetooth and sleep tests, not the full run; render what visibly changed. Name each result and skip.
Designer of a preview or choice page:
- Follow docs/agents/design-reference.md, Previews.
Reviewer:
- Don't edit; read revisions with `git show` or `git archive`. Follow the fern-review skill (path: AGENTS.md, Task files).
```

## 🧭 Changing guidance

The `change-guidance` skill has the steps. In Fern:

- **The yes it needs** (`AGENTS.md`, State file and records). For a line you worded, the full difference stands above the skill's card, and "Right away" says that exactly this goes in. Picking it is the yes, with no second card. "Just change it" is the yes too, for that request only; the difference then comes afterward.
- **Never edit a skill other projects use,** the five shared copies included: write a proposal for its source. The coordinator takes a new version of the five over with `release/shared-skills.py --take` (working repo only).
- A hook is set up for both programs, in `.claude/settings.json` and `.codex/hooks.json`. Remind the human on a card to approve each change.
