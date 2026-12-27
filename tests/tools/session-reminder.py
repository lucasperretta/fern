#!/usr/bin/env python3
# run-host:
# covers: release/public/.claude/hooks/session-reminder.py release/public/.claude/hooks/question-card-check.py
# covers: release/public/.claude/settings.json release/public/.codex/hooks.json
# tier: tools
"""Host test for the session reminder (the SessionStart hook for Claude Code and Codex).

Checks the answer for each way a session starts, and that both tools' hook
files point at the scripts that exist.
"""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PUBLIC = next((path for path in (ROOT / "release/public", ROOT) if (path / ".claude/hooks").is_dir()), None)


def answer(stdin):
    result = subprocess.run([sys.executable, "-B", str(PUBLIC / ".claude/hooks/session-reminder.py")],
                            input=stdin, capture_output=True, text=True, timeout=20)
    if result.returncode != 0:
        return None
    output = json.loads(result.stdout)["hookSpecificOutput"]
    return output["additionalContext"] if output["hookEventName"] == "SessionStart" else None


def commands(hooks):
    """Every command in a hook file, by event."""
    found = {}
    for event, groups in hooks.items():
        for group in groups:
            for hook in group["hooks"]:
                found.setdefault(event, []).append(hook["command"])
    return found


def main():
    if PUBLIC is None:
        print("FAIL the hooks were not found")
        return 1
    names, failures = [], []

    def check(name, passed):
        names.append(name)
        if not passed:
            failures.append(name)

    for source in ("startup", "resume", "clear", "fork"):
        text = answer(json.dumps({"hook_event_name": "SessionStart", "source": source})) or ""
        check(f"{source}: names the glossary and the state file",
              "GLOSSARY.md" in text and "STATE.md" in text and "compacted" not in text)
    text = answer(json.dumps({"hook_event_name": "SessionStart", "source": "compact"})) or ""
    check("compact: says to re-read all three",
          "compacted" in text and all(name in text for name in ("AGENTS.md", "GLOSSARY.md", "STATE.md")))
    for source in ("startup", "compact"):
        text = answer(json.dumps({"source": source})) or ""
        delegate, _, coordinator = text.partition("A delegate then follows its brief")[2].partition("oordinator")
        check(f"{source}: a delegate opens the notes only when its brief names them",
              "STATE.md" in delegate and "working file only if the brief names it" in delegate)
        check(f"{source}: a delegate never edits the notes", "never edits them" in delegate)
        check(f"{source}: only the coordinator is sent to the notes",
              "STATE.md" in coordinator and "STATE.md" not in text.partition("A delegate")[0])
    check("compact: only this thread's entries", "this thread added" in text and "already sent one" in text)
    check("compact: the due entries share a card", "due entries" in text and "together on a question card" in text)
    check("compact: whoever writes in unattended mode is not away", "away (whoever writes isn't)" in text)
    for source in ("startup", "compact"):
        check(f"{source}: opens the skill for replies, last", (answer(json.dumps({"source": source})) or "").endswith(
            " Before you reply to the human, open the `assistant-replies` skill."))
    check("that skill is there", (PUBLIC / ".claude/skills/assistant-replies/SKILL.md").is_file())
    check("bad input still answers", "STATE.md" in (answer("not json") or ""))
    check("short enough to cost little", all(
        len(answer(json.dumps({"source": source})) or "") < 650 for source in ("startup", "compact")))

    # Both tools run the same two scripts.
    claude = commands(json.loads((PUBLIC / ".claude/settings.json").read_text())["hooks"])
    codex = commands(json.loads((PUBLIC / ".codex/hooks.json").read_text())["hooks"])
    for tool, found in (("claude", claude), ("codex", codex)):
        for event, script in (("SessionStart", "session-reminder.py"), ("Stop", "question-card-check.py")):
            check(f"{tool}: {event} runs {script}",
                  any(f"/.claude/hooks/{script}" in command for command in found.get(event, [])))
            check(f"{script} exists", (PUBLIC / ".claude/hooks" / script).is_file())

    for name in failures:
        print(f"FAIL {name}")
    print(f"{len(names)} checks, {len(failures)} failures")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
