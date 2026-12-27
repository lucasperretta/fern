# 🏗️ Lead a change

You are the lead, even alone (no helper can be started). A risky change isn't done until someone who knows that area has looked, at your fixes too. The project's own guide wins where it differs, and the person's word over both.

Unfinished work? Check the notes against the files, pick the size and go on at the first open step; saved findings start at step 7.

## 🧭 1. Settle the change

1. Look up how it works today, what was decided and what the change could break. A read-only scout can search widely; open its sources yourself.
2. Write down the goal, today's and the wanted behavior, the limits and what counts as done. Keep the person's own words. Later answers replace what they change.
3. You and the builder decide routine details. A material choice (it changes what the person gets or is hard to undo) stays theirs: ask before building on it, as the `align` skill says. If it is all open, agree on the goal and must-haves.
4. Person away? Note it for them; only what depends on it waits.

## ⚖️ 2. Pick the size

**Unrelated changes? Step 3 first.** The first row that fits wins.

| Change | How |
|---|---|
| Risky, even one line | Full loop, with a reviewer who knows that area |
| Text only | You change it and read it again |
| Small, isolated, low risk | Short loop |
| Anything else | Full loop |

Risky is what `SKILL.md` names. **Saved data with no other copy:** change a copy; the reviewer compares both before the original goes. Ask about the size only if the risk is unclear; if the person wants less or more, do that.

**Short loop**

1. You or one builder makes the change.
2. You check it (step 5).
3. Once it passes, one fresh, focused review (step 6).
4. Real findings: step 7.

A large or risky fix takes the full loop.

**Full loop** (a helper builds; alone, you do, no brief)

1. You write the brief (step 4).
2. The builder makes, tests and hands over the change.
3. You check it (step 5).
4. Once it passes, a fresh review (step 6).
5. Real findings: step 7.

**Tests:** focused ones (step 5) per change; the full suite once, after step 7, when all changes are combined and no finding is open; again only after a correction.

**Either loop ends** when the suite has run, every fix is checked and any real problem left waits for the person.

## ✂️ 3. Split only unrelated work, even alone

- One coherent change, even a big one, goes to one builder: parts that share a file, decision or cause stay together.
- **Never mix unrelated changes in one edit: build and check one (step 5), then the next.** Helpers: separate builders, in parallel if their files don't overlap. Each gets its own size, focused tests and review.
- Then combine them. Parts built apart get one more review together, where they meet.

## 📝 4. Write the brief

- Start each builder, fixer and reviewer fresh, not a copy of this conversation, with its brief from [briefs.md](briefs.md).
- Don't tell a builder or fixer how the work will be checked beyond "Done when". If you find a failure another way, describe it, with a way to see it.
- Fit model, effort and number of helpers to the job; what the person named stays. Ask before moving work to another provider, unless approved.

## 🔍 5. Check it yourself first

1. Read the actual change and run its focused tests: **search the whole project for all that cover it or show its output, not just the changed file's.**
2. The builder's report is not evidence: look at what was really run, refused and skipped. What you can't see is unchecked. If a test fails, see whether it also fails without the change.
3. Check every requirement against the person's words in step 1: done, missing, different or more than asked. Missing or faulty work: step 7.

## 👀 6. Get a fresh review

- Use a reviewer who took no part in the work and changes nothing outside a scratch copy.
- Give them only the reviewer brief and exact versions they can open, never the builder's report or choices, an opinion or earlier findings, except a fixed fault as a plain fact. If one saw the builder's conclusions or another review's findings, use a fresh one.
- For a major change or a release, use several, each with a goal of its own.
- Look at what they opened and ran; the rest is not reviewed.
- None available? Say that nobody else checked it. That is enough for a low-risk change or fix; for a risky one, ask if it is, unless they already said so.

## 🔁 7. Fix what is real

1. Check each finding against the work. You decide which ones count, whether or not the reviewer agrees. Turn down what is wrong, intended, out of scope, a matter of taste or not worth its cost, with a one-line reason. A confirmed failure against what was agreed stays open until fixed or the person puts it off.
2. Fix a fault everywhere it appears, records included. Who fixes: missing work, its builder (a new one if they're gone); a trivial correction (a line or two, nothing risky), you; any other, from the first on, a fresh fixer with the fix brief. Alone, you make them all.
3. Who checks: never whoever made the fix, also for saved findings, unless you're alone. You check a helper's (step 5); a reviewer checks yours (step 6). In the full loop, a fix that changed behavior gets a fresh review, with what it can break.
4. No fixed number of rounds. If a problem comes back, change the approach. Ask before fixes make the change much bigger, even if only internally.

## 🏁 8. Finish

Check your last message against every line:

- **Change:** what, by whom, where it differs from what was asked or expected and why, and what else changes with it
- **Checks:** who checked what, or that only you did; what was skipped or unchecked
- **Known limits**
- **Findings turned down:** each and why, minor and saved ones too

On long work, name the first useful result and how long preparing may take; after that, simplify or stop, and say why. Keep the settled change, open choices, all findings, unchecked fixes and next step in the project's notes, with one plain line: "This change uses the Build and Review skill." After a compaction, reread this file.
