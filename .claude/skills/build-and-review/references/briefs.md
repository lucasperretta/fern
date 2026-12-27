# 📝 Briefs

Leave out what doesn't apply. Helpers get only their brief, not this file.

## 🔨 Builder

```text
Goal: <what the person wants, and why>
Today: <how it behaves now, with the files that matter>
Wanted: <how it should behave, every requirement and limit>
Done when: <checks anyone could repeat, with a test that fails without the change>
Files: <what you may change; what to leave alone, such as anything undecided>
Facts: <what was looked up, and where; hold only what depends on a missing source, and say so at once>
Guesses: <what nobody has confirmed; check before relying on it>
Working rules: <the project's own; in a shared copy, no commits or branch switches, and reread a file right before you edit it>
Return: what you changed, each requirement with its evidence, the checks you ran and their results, anything refused or skipped, open questions, and what you did not check
```

## 👀 Reviewer

```text
Request: <the current goal, requirements and limits as agreed, with the person's own words>
Open, for you to judge: <questions the request leaves; never the maker's choice>
Before: <exact version or copy>
After: <exact version or copy>
Done when: <the request's checks>
Walk through: <concrete uses, also where this change could break>
Fixed fault: <what goes wrong, and when>
Find its cause in Before, then read After. In a scratch copy, show that a new test fails on Before because of it.
Otherwise change nothing. Report under these headings: Request (compare After with the person's words, each point done, missing, different or more than asked, with evidence), Findings (place, failing case, how serious), Hunches, Checked, Not checked. Finding nothing is fine.
```

Name uses, faults and versions neutrally: no source, opinion, suspicion, verdict or round number.

## 🔧 Fix

```text
Problem: <what goes wrong, in which case>
Expected: <what should happen>
Keep: <the full current request: goal, requirements and limits>
Files: <what you may change; what to leave alone>
Done when: <how to see it fail now and pass after; the request's checks still pass>
Working rules, Return: <the builder brief's lines, copied in full, plus the result before and after>
```

## 💡 Example: a builder brief

```text
Goal: Cooks want a recipe's shopping list at the store.
Today: The recipe page can't save its ingredients.
Wanted: A "Save list" button downloads the ingredients as text, one per line, for the chosen servings.
Done when: For 2 and 6 servings, the file matches the page. Without ingredients, no button.
Files: The recipe page and its tests, not the servings calculator.
Guesses: Names may contain line breaks.
Working rules, Return: <copied in full>
```
