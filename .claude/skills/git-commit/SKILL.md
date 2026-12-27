---
name: git-commit
description: Create a Git commit that follows Fern's conventions. Always use when committing.
---

# 🗂️ Git commit

## 🔁 Workflow

1. Check that `AGENTS.md` (Working loop; Git and commits) allows this commit.
2. Check the branch and `git status --short` first. For a partly staged path (`MM`, `AM`), read both `git diff -- <path>` and `git diff --cached -- <path>`.
3. Pick exactly the files that belong to this change. Leave everything else as it was, staged or not.
4. Stage the intended versions, reread `git diff --cached`, run `git diff --cached --check`, and run `python3 tests/glossary-check.py --staged` (it only warns). Stop if the scope is wrong, a check fails, or it contains private data (`AGENTS.md`, Write to publish).
5. Write the message:
   - Subject: one Unicode [gitmoji](https://gitmoji.dev), a space, then a short imperative sentence, for example `🐛 Keep the panel closed during manual PDF crop`. In Fern, 🎨 marks a visual change.
   - Never a `:shortcode:`, a trailing period, a hash or a task ID. Stay under about 72 characters.
   - Add a short body only when the reason isn't obvious.
   - No `Co-Authored-By` or "Generated with" trailers (`AGENTS.md`, No AI attribution).
6. Commit non-interactively.
7. Verify with `git show -1 --format='%H%n%s' --name-status`, then `git status --short`.
8. Push to a private remote when the work needs it; anything public waits (`AGENTS.md`, Publishing). Confirm the remote, branch and commit before a push, and that the remote has it afterwards.

## 📤 Output

Don't report the commit unless the human asks, then without the hash. Do report a failure and what stays uncommitted, and why.
