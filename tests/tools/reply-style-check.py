#!/usr/bin/env python3
# run-host:
# covers: release/public/.claude/hooks/reply-style-check.py release/public/.claude/hooks/question-card-check.py
# covers: release/public/.claude/settings.json release/public/.codex/hooks.json
# tier: tools
"""Host test for the reply style check (a Stop hook for Claude Code and Codex).

Feeds the hook a fake transcript of each provider and checks that it blocks a
reply sent before the assistant-replies skill was opened, or after a compaction
without opening it again, and stays silent otherwise.
"""
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HOOK = next(
    (path for path in (
        ROOT / "release/public/.claude/hooks/reply-style-check.py",  # working repo
        ROOT / ".claude/hooks/reply-style-check.py",                  # public repo
    ) if path.is_file()),
    None,
)

HUMAN = {"type": "user", "message": {"content": "where are we?"}}
REPLY = {"type": "assistant", "message": {"content": [{"type": "text", "text": "Done."}]}}
SKILL = {"type": "assistant", "message": {"content": [
    {"type": "tool_use", "name": "Skill", "input": {"skill": "assistant-replies"}}]}}
SCOPED_SKILL = {"type": "assistant", "message": {"content": [
    {"type": "tool_use", "name": "Skill", "input": {"skill": "release/public:assistant-replies"}}]}}
READ = {"type": "assistant", "message": {"content": [
    {"type": "tool_use", "name": "Read", "input": {"file_path": "/x/assistant-replies/SKILL.md"}}]}}
GREP = {"type": "assistant", "message": {"content": [
    {"type": "tool_use", "name": "Bash", "input": {"command": "grep -r assistant-replies ."}}]}}
COMPACTED = {"type": "user", "isCompactSummary": True, "message": {"content": "summary"}}
BRIEF = {"type": "user", "message": {"content":
         "[T3 Code: the agent in T3 thread abc]\nAct as the reviewer for this task."}}


def codex(*items):
    lines = [{"type": "session_meta", "payload": {"source": "vscode"}}]
    for item in items:
        if item == "human":
            lines.append({"type": "event_msg", "payload": {"type": "task_started", "turn_id": "t"}})
            lines.append({"type": "response_item", "payload": {
                "type": "message", "role": "user",
                "content": [{"type": "input_text", "text": "where are we?"}]}})
        elif item == "open":
            lines.append({"type": "response_item", "payload": {
                "type": "custom_tool_call",
                "input": "tools.exec({cmd: 'cat .claude/skills/assistant-replies/SKILL.md'})"}})
        elif item == "compacted":
            lines.append({"type": "compacted", "payload": {"message": ""}})
        elif item == "reply":
            lines.append({"type": "response_item", "payload": {
                "type": "message", "role": "assistant",
                "content": [{"type": "output_text", "text": "Done."}]}})
    return lines


def blocks(lines, **fields):
    with tempfile.NamedTemporaryFile("w", suffix=".jsonl", delete=False) as handle:
        handle.write("\n".join(json.dumps(line) for line in lines) + "\n")
    try:
        data = {"transcript_path": handle.name, "last_assistant_message": "Done.", **fields}
        out = subprocess.run([sys.executable, str(HOOK)], input=json.dumps(data),
                             capture_output=True, text=True, timeout=10, check=True).stdout
        return bool(out.strip()) and json.loads(out).get("decision") == "block"
    finally:
        os.unlink(handle.name)


CASES = [
    ("claude, never opened", [HUMAN, REPLY], {}, True),
    ("claude, opened with the Skill tool", [HUMAN, SKILL, REPLY], {}, False),
    ("claude, opened as a scoped skill", [HUMAN, SCOPED_SKILL, REPLY], {}, False),
    ("claude, read the file", [HUMAN, READ, REPLY], {}, False),
    ("claude, a search only names it", [HUMAN, GREP, REPLY], {}, True),
    ("claude, compacted after opening", [HUMAN, SKILL, REPLY, COMPACTED, HUMAN, REPLY], {}, True),
    ("claude, reopened after compaction", [HUMAN, SKILL, COMPACTED, HUMAN, SKILL, REPLY], {}, False),
    ("claude, delegate thread", [BRIEF, REPLY], {}, False),
    ("claude, second stop in a row", [HUMAN, REPLY], {"stop_hook_active": True}, False),
    ("codex, never opened", codex("human", "reply"), {}, True),
    ("codex, opened", codex("human", "open", "reply"), {}, False),
    ("codex, compacted after opening", codex("human", "open", "compacted", "human", "reply"), {}, True),
    ("codex, reopened after compaction", codex("human", "open", "compacted", "human", "open", "reply"), {}, False),
]


def main():
    if HOOK is None:
        print("SKIP: reply-style-check.py not found")
        return 0
    failures = 0
    for name, lines, fields, want in CASES:
        got = blocks(lines, **fields)
        if got != want:
            failures += 1
            print(f"FAIL: {name}: blocked={got}, expected {want}")
    # A missing transcript must let the turn end.
    out = subprocess.run([sys.executable, str(HOOK)], input='{"transcript_path": "/nonexistent"}',
                         capture_output=True, text=True, timeout=10).stdout
    if out.strip():
        failures += 1
        print("FAIL: missing transcript blocked the stop")
    print(f"{len(CASES) + 1} checks, {failures} failures")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
