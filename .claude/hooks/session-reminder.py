#!/usr/bin/env python3
"""SessionStart hook: remind the agent what to read, at the start and after a compaction.

The agent's tool loads AGENTS.md by itself. The glossary and the state file
are only read when the agent follows AGENTS.md (Glossary; State file and
records), and that step is skipped most often after a compaction. This hook
adds a reminder to the agent's context at both moments. Delegates get
the same text, so it keeps them from the coordinator's notes.

It runs in Claude Code (.claude/settings.json) and in Codex
(.codex/hooks.json). Both send `source` on stdin and take the same answer.
"""
import json
import sys

START = (
    "Fern: AGENTS.md is loaded. Before your first action, read GLOSSARY.md. A "
    "delegate then follows its brief: it opens STATE.md or a thread's working file "
    "only if the brief names it, and never edits them. A coordinator also reads "
    "STATE.md and its working file, if it has one, in the main checkout (first in "
    "`git worktree list`; AGENTS.md: State file and records). It keeps the list under "
    "\"Waiting for the human\" in STATE.md current: add each request to the human "
    "when it comes up, and remove it when it is answered. Before you reply to the "
    "human, open the `assistant-replies` skill."
)
COMPACTED = (
    "Fern: the conversation was just compacted. Before you continue, re-read "
    "AGENTS.md and GLOSSARY.md. A delegate then follows its brief: it opens STATE.md "
    "or a thread's working file only if the brief names it, never edits them, and "
    "sends no card. A coordinator re-reads STATE.md and its working file "
    "(private/agent/threads/) in the main checkout (first in `git worktree list`), "
    "then puts the due entries this thread added under \"Waiting for the human\" "
    "together on a question card, unless it already sent one or the human is away "
    "(whoever writes isn't); other threads own the rest. Before you "
    "reply to the human, open the `assistant-replies` skill."
)


def main():
    try:
        data = json.load(sys.stdin)
    except ValueError:
        data = {}
    source = data.get("source") if isinstance(data, dict) else None
    json.dump({
        "hookSpecificOutput": {
            "hookEventName": "SessionStart",
            "additionalContext": COMPACTED if source == "compact" else START,
        },
    }, sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main())
