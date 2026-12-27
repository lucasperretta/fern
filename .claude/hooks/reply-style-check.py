#!/usr/bin/env python3
"""Stop hook: open the assistant-replies skill before replying to the human.

The global instructions, AGENTS.md and the session-start reminder all ask the
agent to open the `assistant-replies` skill before its first reply and again
after every compaction. A reminder can be ignored. This hook checks that the
skill was opened: in Claude Code with the Skill tool, in Codex by reading its
SKILL.md. When the turn that is ending wrote a reply and the skill hasn't been
opened since the conversation started or was last compacted, the hook blocks
the stop once. The agent then opens the skill and sends the corrected reply.

It stays silent in a delegate's thread, where the reply goes to an agent, and
on any error. It shares the transcript readers of question-card-check.py.
"""
import importlib.util
import json
import os
import sys

SKILL = "assistant-replies"


def load_card_check():
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "question-card-check.py")
    spec = importlib.util.spec_from_file_location("question_card_check", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def opened_since_compaction(entries, codex):
    """Whether a tool call opened the skill after the last compaction."""
    opened = False
    for entry in entries:
        if codex:
            if entry.get("type") == "compacted":
                opened = False
                continue
            payload = entry.get("payload") or {}
            if entry.get("type") == "response_item" and payload.get("type") in (
                    "function_call", "custom_tool_call"):
                text = str(payload.get("arguments") or "") + str(payload.get("input") or "")
                opened = opened or SKILL + "/SKILL.md" in text
        else:
            if entry.get("isCompactSummary"):
                opened = False
                continue
            if entry.get("type") != "assistant" or entry.get("isSidechain"):
                continue
            for block in (entry.get("message") or {}).get("content") or []:
                if not isinstance(block, dict) or block.get("type") != "tool_use":
                    continue
                arguments = block.get("input") if isinstance(block.get("input"), dict) else {}
                # The Skill tool, or reading the file itself. A search that only
                # names the skill doesn't count.
                if (block.get("name") == "Skill"
                        and str(arguments.get("skill", "")).split(":")[-1] == SKILL):
                    opened = True
                elif SKILL + "/SKILL.md" in json.dumps(arguments):
                    opened = True
    return opened


def check(data, card_check):
    if data.get("stop_hook_active") or not data.get("transcript_path"):
        return None
    entries = card_check.read_entries(data["transcript_path"])
    codex = any("payload" in entry for entry in entries)
    if codex:
        events = list(card_check.codex_events(entries, data.get("turn_id")))
    else:
        events = list(card_check.claude_events(entries))
    if card_check.is_delegate(events):
        return None
    start = max((i for i, (kind, _) in enumerate(events) if kind == "turn"), default=0)
    replied = data.get("last_assistant_message") or any(
        kind == "reply" and text.strip() for kind, text in events[start:])
    if not replied or opened_since_compaction(entries, codex):
        return None
    return (
        "You replied to the human without opening the assistant-replies skill, which "
        "every reply needs, also after a compaction. Open it now (Claude: the Skill tool; "
        "Codex: read its SKILL.md). Then check the reply you sent against it. If it "
        "breaks the skill, send the corrected reply in full, starting with one line that "
        "says it replaces the one above. If it already follows the skill, end with one "
        "short sentence that says so."
    )


def main():
    # Any failure lets the turn end: a broken check must never hold an agent.
    try:
        data = json.load(sys.stdin)
        reason = check(data, load_card_check()) if isinstance(data, dict) else None
        if reason:
            json.dump({"decision": "block", "reason": reason}, sys.stdout)
    except Exception:  # noqa: BLE001
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
