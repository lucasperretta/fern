---
name: change-guidance
description: Use when the user corrects how you or another agent worked, even if the fix is quick, or asks why either did something, when they want agents to work differently from now on ("add that to the rules"), before changing lasting instructions for agents (agents file, skill, hook, personal instructions), and for "introspect" or "blind eval".
---

# 🧭 Change Guidance

- **Another agent gave you the job?** Follow its brief and hand open points back, no card. In a planned run, the plan leads.
- **No card, only step 6:** make the change at once when they
  - give its exact words. A file and a subject are not enough;
  - say "just change it" or the like, at any point;
  - correct a slip: a typing mistake or a wrong word, so that the text says what it was meant to say. A new rule is no slip, however short.

  If they gave no place, step 2 does. Search for the same rule elsewhere. Name a clash or a better place in one line; it never holds the change. Ask first only if you can't tell what should change.
- **They ask why an agent did something, or say "introspect":** [references/why.md](references/why.md). Answer first. The question alone changes nothing.
- **They correct an agent:** "After a correction", at the end.
- **"Blind eval", or a text to try out:** [references/blind-trial.md](references/blind-trial.md).
- **Any other change:** the steps below, each as small as the change. Edit nothing before step 5.

## 🎯 1. Settle what is wanted

- What should agents do differently, in which situations, and how far: only here, or in every project? Ask only what they haven't said yet.
- An older answer or plan: if a later decision changed what it rested on, name both and ask.

## 🏠 2. Find where it belongs

- **It helps in any project:** the skill that owns the subject, or a new one.
- **It is about this project alone,** such as its terms or tests: the project's guide.
- **Personal instructions:** only what no skill can hold. The assistant's memory: never.

If they named another place, suggest the right one before you edit. For a text that a tool's updates replace, suggest a version of their own.

## 🔎 3. Check what it touches

Read the lines around the change and every place that speaks of the same thing. Look for:

- a rule or an earlier decision it contradicts: ask first which one holds, and write nothing before the answer
- a side effect, also in an unrelated situation
- a case nobody thought of
- a permission for one case that would become a rule

Before the card, say what else you found, each with its line, and a better way if there is one, with the reason: repairing a skipped safeguard, a check that catches the mistake, or changing the sentence that misled instead of adding one. Nothing found: say nothing.

## 💬 4. Ask which way

One question card says what each way does:

- **Right away:** I change it now, untested, and show you the whole difference afterward.
- **Try it once first:** a few new agents work once with the new text. You see how it went, then decide.
- **Eval loop:** new agents try a copy, what fails is fixed, and new ones try again until it works. Uses more of your quota.
- **Larger workflow** (only if one is running or you have the `workflow-planner` skill): the change joins the running workflow, or I plan a new one.

The one that fits best comes first, its label ending in "(Recommended)", with the reason: how complex the change is and how much guidance it affects. If a running workflow already works on this and the change isn't urgent, that is the one: name the step.

- **They named the way:** no card; what else you found comes with the difference. "Add that" names no way.
- **"You decide"** means the recommended way, for this change only.
- **They didn't ask for the change:** the card also offers to change nothing.

## ✅ 5. Do that way, no more and no less

- **Try it once, eval loop:** follow [references/blind-trial.md](references/blind-trial.md).
- **Larger workflow:** give the running one their words and what you found, or plan one (`workflow-planner` skill, if you have it).
- **A new hook** must work in every agent program in use, and at first only reports, unless they want more. Say so if a program needs their approval.
- **A retired skill** moves to the person's own archive, usually `~/.agents/OLD/<skill>`, and its links go. If the name is taken, add the date. In a project under Git, which keeps it, delete it instead.

## 📣 6. Show it

- Say in one sentence what the new words change for everybody they reach, before any single case they touch today.
- In the last reply, show the whole difference of every file changed for this, also in an earlier turn.

## 🩹 After a correction

The person says that an agent worked wrongly. For a changed mind or wish about the result, only change that.

1. Fix the work first, and answer if they asked why.
2. Keep their words, what happened (for a helper, also which one ran and why) and the likely cause: with the running workflow, otherwise in the project's notes or, without any, in one new file that won't be committed or published. Leave out private details. Say in your reply where it is.
3. A running workflow takes it from there. Without one, go through the steps.
