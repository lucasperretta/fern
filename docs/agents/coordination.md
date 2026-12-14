# 🤝 Coordination and review

Read this before dispatching delegates, writing a delegate brief or running a review. It is for the coordinator, the primary thread of a session.

## 🚦 Dispatch

- Run all ready, independent work in parallel, as many delegates as capacity allows. Each delegate gets a named owner, a file boundary, the interfaces it shares with other delegates (for the menu panel, the [implementation contracts](../menu-redesign/README.md#-implementation-contracts)) and acceptance criteria.
- Wait only for a real dependency or a shared-file conflict, and advance unrelated work meanwhile.
- Choose each delegate's model and effort to fit its task, unless the human named them. Honor any requested worker count.
- When a message to the human names a delegate's model and effort, mark them: 🟠 Anthropic, 🔵 OpenAI; ⚪ low, 🟢 medium, 🔴 high, 🟣 extra-high effort.

## 📋 Delegate briefs

Paste this block into every brief as it is:

```text
- In a shared checkout, don't commit, switch branches, stash or reset. Re-read a file right before each edit.
- Reviewers don't edit; they read revisions with `git show` or `git archive`.
- Never read from or write to a Kobo, over USB or SSH, and never touch a mounted Kobo volume (/Volumes, /media, /run/media or a drive letter).
- Run tests/run-host.sh with the pinned LuaJIT and stock KOReader tree given through LUAJIT and KOREADER_STOCK (both from tests/setup-host.sh), and, when anything visible changed, the render harness (tests/menu-render/README.md) with a private output folder.
- Report findings with file:line, a concrete scenario and a severity.
- Use GLOSSARY.md terms in everything you write, and run python3 tests/glossary-check.py on your report and any text you add.
```

## 🔎 Blind review

- Review each component as soon as it is ready, with a fresh reviewer given only the request, approved reference, baseline, candidate and acceptance criteria, never the implementer's conclusions. The `fern-review` skill says what to check and how to report. Without a delegate tool, say the review was a self-review and ask the human before installing.
- Verify every finding yourself before acting on it. Reject findings that are wrong, out of scope or not worth the risk, with a one-line reason.
- Recheck material fixes independently, and review the integrated result before any device transfer.
- Iterate until every feature passes, then tell the human it's ready to test.
