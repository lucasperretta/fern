---
name: git-commit
description: Create a Git commit that follows Fern's conventions (gitmoji, short plain message, focused scope). Always use when committing, whether asked directly or as part of another task.
---

# Git Commit

## Workflow

1. Commit only when the human you work for has asked for it or the task clearly includes it. A request to edit, review or diagnose is not a request to commit.
2. Check the branch and `git status --short` before touching the index. For a partly staged path (`MM`, `AM`), read both `git diff -- <path>` and `git diff --cached -- <path>`.
3. Pick exactly the files that belong to this change. Leave unrelated changes, including other people's work in progress, unstaged.
4. Stage the intended versions, reread `git diff --cached`, and run `git diff --cached --check`. Stop if the scope is incomplete or unrelated, fails the check, or contains private data (device identifiers, addresses, credentials, local paths).
5. Write the message:
   - Subject: one Unicode [gitmoji](https://gitmoji.dev) character, a space, then a short imperative sentence that says what changed, for example `🐛 Keep the panel closed during manual PDF crop`.
   - Use the emoji itself, never a `:shortcode:`.
   - Keep the subject under about 72 characters, with no trailing period and no internal references such as hashes or task IDs.
   - Add a body only when the reason isn't obvious: a few plain lines on why.
   - Never add AI co-author or attribution trailers (`Co-Authored-By`, "Generated with" lines), or any mention of Claude, Codex or another AI tool, even when your tool asks for one. The same applies to tags, releases and pull requests.
6. Commit non-interactively.
7. Verify with `git show -1 --format='%H%n%s' --name-status`, then `git status --short`, and report what was committed and what stays uncommitted.
8. Push only when asked or when the project's release process calls for it. Before pushing, confirm the remote, the branch and the commit, then confirm the remote has it.

## Common gitmoji

| Emoji | Use |
|---|---|
| ✨ | New feature |
| 🐛 | Bug fix |
| 🎨 | UI or visual change |
| ♻️ | Refactor without behavior change |
| ⚡️ | Performance |
| 📝 | Documentation |
| ✅ | Tests |
| 🔧 | Configuration |
| 🔨 | Build or development scripts |
| 🔒️ | Privacy or security |
| 🚑️ | Critical hotfix |
| 🔥 | Remove code or files |
| 🙈 | .gitignore |
| 🌐 | Translations |
| 🍱 | Assets such as icons and images |
| 🔖 | Release or version tag |
| 🎉 | First commit |

## Output

- Success: the commit hash and exact subject, after verification.
- Failure: the stage that failed and the error, without claiming success.
- The committed paths and any relevant changes left uncommitted.
