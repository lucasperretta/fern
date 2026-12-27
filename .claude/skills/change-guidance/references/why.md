# 🔎 Why an agent did that

- **A question about one act** ("why did you skip the tests?"): parts 1 and 2.
- **"Introspect", or a whole run to look back on:** all four parts.

Until the person says yes, this changes no file.

## 🧾 1. Look at what happened

- Take the latest run, unless they mean another. If it could be several, ask which.
- Go through its record: the request, the plan as it was told to them, the yes they gave, the actions, results, errors, repeats and times, and what they said. What you remember of your own reasons is no evidence. What the record doesn't show is unknown.
- Read in full the guidance that applied, as it was then: agents files (the more specific one wins), the project's context file, the skills. If a text has changed since, say so.
- Find the first decision that went wrong and what it rested on. If something was done without their yes, compare the request, the plan, the yes and the change, and name what they weren't told.

## 💬 2. Answer

Say the cause first, then what shows it, with the line, and what is only a guess. It is usually one of these:

- the rule is missing, unclear, or clashes with another
- the rule was not loaded, or not in view when the decision fell
- the rule was there and wasn't followed
- it wasn't the guidance: the task, a tool, the surroundings or the request

If the record doesn't show the cause, say what would. If they only asked why, stop here; if a change of guidance would prevent it, offer that with part 4.

## 📋 3. Look back on the whole run

Give each of these a verdict, also when it is "no change". A good result doesn't prove that the way there was good.

- **The skill that ran:** what worked and stays. Then faults, unclear places, needless or repeated work, slow ways, shaky assumptions, missing checks, and what would make it quicker, cheaper, safer or usable in more places. If none ran, was there one that should have?
- **The agents files:** only the lines that applied to this run, each one followed, broken or unclear, with what shows it. For a broken one, find out whether it was unclear, out of view, or simply not followed.
- **The project's context file,** such as `CONTEXT.md`, if there is one:
  - Loaded and used: which rule changed which decision.
  - Loaded for nothing: it opens too widely, or its text is in the wrong file. Reading it because the task was about it is fine.
  - Not loaded, and missed: which rule, and what would have come out differently. The fault is first that it wasn't loaded.
  - Not loaded, rightly: one line.
  - Unknown: nothing in the record shows it. A result that happens to fit is no proof.

  If it wasn't loaded or that is unknown, read the parts about this subject now and compare them with the result.

## 🛠️ 4. Propose

- Order the proposals by where they belong (`SKILL.md`, step 2): the skill, then the context file, then the agents file. For each: file and line, the old and the new words, what shows the need, which decision it changes, how to check it, what it brings and what it costs. Another order of steps or an automatic check may do more than words.
- **An agents file is read every time,** so propose a line there only if the problem came up more than once and in more than one skill's work, nothing else can hold it, and an agent can follow it and others can check it. Rather tighten a line than add one, and say how many lines it gains or loses. A line is removed for the same kind of reasons: it never applies, it is enforced elsewhere, or it is always ignored.
- If nothing needs to change, say so and why. Never make up a proposal to have one.
- If a file says that agents may not edit it, and they didn't name it, ask or hand over the difference.
- With several proposals, ask first which ones they want. Then go on with `SKILL.md`, step 3.
- After an approved change, read the place again: links and names still work, and nothing is said twice.
- Keep passwords and private details out of all of this.
