#!/usr/bin/env python3
# run-host:
# covers: release/public/.claude/hooks/question-card-check.py
# covers: release/public/.claude/settings.json release/public/.codex/hooks.json
# tier: tools
"""Host test for the question card check (the Stop hook for Claude Code and Codex).

Feeds the hook a fake transcript of each provider and a fake state file, and
checks when it blocks. The cases marked "seen" have the shape of real turns from
the check's first two days, with every private detail replaced.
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
        ROOT / "release/public/.claude/hooks/question-card-check.py",  # working repo
        ROOT / ".claude/hooks/question-card-check.py",                  # public repo
    ) if path.is_file()),
    None,
)

REQUEST = "## Next\n\nConnect the Kobo and tap **Connect**."
REPORT = "## Done\n\nThe fix is installed and verified."
QUOTED = "## Done\n\nThe hook matches words such as `let me know` and \"can you\".\n\n```\nPlease confirm\n```"


def claude(texts=(), tools=(), sidechain_tools=()):
    """A Claude Code transcript: an earlier turn with a card, then this turn."""
    lines = [
        {"type": "user", "message": {"content": "earlier"}},
        {"type": "assistant", "message": {"content": [
            {"type": "tool_use", "name": "AskUserQuestion", "input": {}}]}},
        {"type": "user", "message": {"content": [{"type": "tool_result", "content": "ok"}]}},
        {"type": "user", "message": {"content": [{"type": "text", "text": "go on"}]}},
    ]
    for name, message in sidechain_tools:
        lines.append({"type": "assistant", "isSidechain": True, "message": {"content": [
            {"type": "tool_use", "name": name, "input": {"message": message}}]}})
    for name, message in tools:
        lines.append({"type": "assistant", "message": {"content": [
            {"type": "tool_use", "name": name, "input": {"message": message}}]}})
        lines.append({"type": "user", "message": {"content": [
            {"type": "tool_result", "content": "ok"}]}})
    for text in texts:
        lines.append({"type": "assistant", "message": {"content": [
            {"type": "text", "text": text}]}})
    return lines


def codex(texts=(), tools=(), turn="turn-2"):
    """A Codex session file: an earlier turn with a card, then this turn."""
    def call(name, message):
        return {"type": "response_item", "payload": {
            "type": "function_call", "name": name,
            "arguments": json.dumps({"message": message, "questions": []})}}
    lines = [
        {"type": "session_meta", "payload": {"id": "s"}},
        {"type": "event_msg", "payload": {"type": "task_started", "turn_id": "turn-1"}},
        call("request_user_input_async", ""),
        {"type": "event_msg", "payload": {"type": "task_complete", "turn_id": "turn-1"}},
        {"type": "event_msg", "payload": {"type": "task_started", "turn_id": turn}},
        {"type": "response_item", "payload": {"type": "message", "role": "user",
                                              "content": [{"type": "input_text", "text": "go on"}]}},
    ]
    for name, message in tools:
        lines.append(call(name, message))
    for text in texts:
        lines.append({"type": "response_item", "payload": {
            "type": "message", "role": "assistant",
            "content": [{"type": "output_text", "text": text}]}})
    return lines


BRIEF = ('[T3 Code: the agent in T3 thread "0000" sent this message, not the user.]\n\n'
         "Act as the review sub-agent for this task.\n\nReview the change.")
NOTE = ('[T3 Code: the agent in T3 thread "0000" sent this message, not the user.]\n\n'
        "One-way note: the review is done.")
DELEGATE_REPORT = "## ✅ Done\n\n- 41 checks pass.\n\n## ◆ For the coordinator to settle\n\n- Whether to keep the old name."


def claude_thread(*messages):
    """A Claude Code transcript from (role, text) pairs; "card" and "tool" are tool calls."""
    lines = []
    for role, text in messages:
        if role == "card":
            lines.append({"type": "assistant", "message": {"content": [
                {"type": "tool_use", "name": "AskUserQuestion", "input": {}}]}})
        elif role == "tool":
            lines.append({"type": "assistant", "message": {"content": [
                {"type": "tool_use", "name": "Bash", "input": {"command": text}}]}})
        elif role == "reply":
            lines.append({"type": "assistant", "message": {"content": [{"type": "text", "text": text}]}})
        else:
            line = {"type": "user", "message": {"content": text}}
            if role == "user":
                line["turnOrigin"] = "sdk"
            elif role == "summary":
                line.update(isCompactSummary=True, turnOrigin="sdk")
            elif role == "skill":
                line.update(isMeta=True, turnCompanion=True)
            elif role == "notice":
                line.update(origin={"kind": "task-notification"})
            elif role == "hook":
                line.update(isMeta=True, hookFeedback=True)
            lines.append(line)
    return lines


def codex_thread(*messages, source="vscode", thread_source="user"):
    """The same for a Codex session file; "exec" is a script that calls other tools."""
    lines = [{"type": "session_meta", "payload": {"source": source, "thread_source": thread_source}}]
    turn = 0
    for role, text in messages:
        payload = {"type": "message", "role": "user", "content": [{"type": "input_text", "text": text}]}
        if role == "user":
            turn += 1
            lines.append({"type": "event_msg", "payload": {"type": "task_started", "turn_id": f"t{turn}"}})
        elif role == "hook":
            payload["content"][0]["text"] = f'<hook_prompt hook_run_id="stop:1">{text}</hook_prompt>'
        elif role == "reply":
            payload.update(role="assistant", content=[{"type": "output_text", "text": text}])
        elif role == "card":
            payload = {"type": "function_call", "name": "request_user_input_async", "arguments": "{}"}
        elif role in ("tool", "exec"):
            payload = {"type": "custom_tool_call", "name": "exec", "input": text}
        lines.append({"type": "response_item", "payload": payload})
    return lines


STATE_DUE = """# State

## ◆ Waiting for the human

- ◆ Approve the README changes.
- ⏳ After the install: the audio device checks.

## Other

- ◆ Not a request: outside the section.
"""
STATE_WAITING = STATE_DUE.replace("- ◆ Approve", "- ⏳ Approve")


ENTRY = "- ◆ Approve the README changes."
WROTE = f"cat >> STATE.md <<'EOF'\n{ENTRY}\nEOF"
TOLD = "These requests are due:\n- Approve the README changes."


def run(lines, state=None, want="decision", **fields):
    """Run the hook in a project folder of its own, with an optional state file."""
    with tempfile.TemporaryDirectory() as project:
        (Path(project) / "AGENTS.md").write_text("# Guide\n", encoding="utf-8")
        if state is not None:
            (Path(project) / "STATE.md").write_text(state, encoding="utf-8")
        inner = Path(project) / "forks" / "plugin"
        inner.mkdir(parents=True)
        transcript = Path(project) / "transcript.jsonl"
        with open(transcript, "w", encoding="utf-8") as handle:
            for line in lines:
                handle.write(json.dumps(line) + "\n")
            handle.write("not json\n")
        # The session's folder may be below the project root.
        data = {"transcript_path": str(transcript), "stop_hook_active": False, "cwd": str(inner)}
        data.update(fields)
        env = {key: value for key, value in os.environ.items() if key != "CLAUDE_PROJECT_DIR"}
        result = subprocess.run([sys.executable, "-B", str(HOOK)], input=json.dumps(data),
                                capture_output=True, text=True, timeout=20, env=env, cwd=project)
    if result.returncode != 0:
        return "error: " + result.stderr.strip()
    if not result.stdout.strip():
        return "allow"
    return json.loads(result.stdout).get(want)


CASES = [
    # Claude Code
    ("claude: plain report", claude([REPORT]), {"last_assistant_message": REPORT}, "allow"),
    ("claude: request without a card", claude([REQUEST]), {"last_assistant_message": REQUEST}, "block"),
    ("claude: request read from the transcript", claude([REQUEST]), {}, "block"),
    ("claude: request with a card", claude([REQUEST], [("AskUserQuestion", "")]),
     {"last_assistant_message": REQUEST}, "allow"),
    ("claude: request shown with send_to_user", claude([REPORT], [("mcp__t3-code__send_to_user", REQUEST)]),
     {"last_assistant_message": REPORT}, "block"),
    ("claude: quoted trigger words", claude([QUOTED]), {"last_assistant_message": QUOTED}, "allow"),
    ("claude: an earlier turn's card doesn't count", claude([REQUEST]), {"last_assistant_message": REQUEST}, "block"),
    ("claude: a delegate's card doesn't count", claude([REQUEST], sidechain_tools=[("AskUserQuestion", "")]),
     {"last_assistant_message": REQUEST}, "block"),
    ("claude: already continued once", claude([REQUEST]),
     {"last_assistant_message": REQUEST, "stop_hook_active": True}, "allow"),
    # Codex
    ("codex: plain report", codex([REPORT]), {"last_assistant_message": REPORT, "turn_id": "turn-2"}, "allow"),
    ("codex: request without a card", codex([REQUEST]),
     {"last_assistant_message": REQUEST, "turn_id": "turn-2"}, "block"),
    ("codex: request read from the session file", codex([REQUEST]), {"turn_id": "turn-2"}, "block"),
    ("codex: request with a card", codex([REQUEST], [("request_user_input_async", "")]),
     {"last_assistant_message": REQUEST, "turn_id": "turn-2"}, "allow"),
    ("codex: request shown with a message tool", codex([REPORT], [("send_message_to_user_async", REQUEST)]),
     {"last_assistant_message": REPORT, "turn_id": "turn-2"}, "block"),
    ("codex: quoted trigger words", codex([QUOTED]),
     {"last_assistant_message": QUOTED, "turn_id": "turn-2"}, "allow"),
    ("codex: an earlier turn's card doesn't count", codex([REQUEST]),
     {"last_assistant_message": REQUEST, "turn_id": "turn-2"}, "block"),
    ("codex: unknown turn falls back to the last one", codex([REQUEST]),
     {"last_assistant_message": REQUEST, "turn_id": "other"}, "block"),
    ("codex: already continued once", codex([REQUEST]),
     {"last_assistant_message": REQUEST, "turn_id": "turn-2", "stop_hook_active": True}, "allow"),
    # Either
    ("no transcript: request", [], {"transcript_path": None, "last_assistant_message": REQUEST}, "block"),
    ("no transcript: report", [], {"transcript_path": None, "last_assistant_message": REPORT}, "allow"),
    # The state file's list of open requests
    ("state: due request this thread wrote, no card", claude_thread(
        ("user", "go on"), ("tool", WROTE), ("reply", REPORT)), {"state": STATE_DUE}, "block"),
    ("state: due request another thread wrote (seen)", claude([REPORT]),
     {"last_assistant_message": REPORT, "state": STATE_DUE}, "allow"),
    ("state: card sent in an earlier turn (seen)", claude_thread(
        ("user", "go on"), ("tool", WROTE), ("card", ""), ("reply", REPORT),
        ("user", "Delegated task node:1 done"), ("reply", REPORT)), {"state": STATE_DUE}, "allow"),
    ("state: told about it once already (seen)", claude_thread(
        ("user", "go on"), ("tool", WROTE), ("reply", REPORT), ("hook", TOLD), ("reply", REPORT),
        ("user", "Delegated task node:1 done"), ("reply", REPORT)), {"state": STATE_DUE}, "allow"),
    ("state: due request, card shown", claude([REPORT], [("AskUserQuestion", "")]),
     {"last_assistant_message": REPORT, "state": STATE_DUE}, "allow"),
    ("state: nothing due", claude([REPORT]),
     {"last_assistant_message": REPORT, "state": STATE_WAITING}, "allow"),
    ("state: no such section", claude([REPORT]),
     {"last_assistant_message": REPORT, "state": "# State\n\n- ◆ Loose line.\n"}, "allow"),
    ("state: due request this thread wrote in Codex, no card", codex_thread(
        ("user", "go on"), ("tool", WROTE), ("reply", REPORT)), {"turn_id": "t1", "state": STATE_DUE}, "block"),
    ("state: due request another thread wrote, in Codex (seen)", codex([REPORT]),
     {"last_assistant_message": REPORT, "turn_id": "turn-2", "state": STATE_DUE}, "allow"),
    ("state: card sent in an earlier turn in Codex", codex_thread(
        ("user", "go on"), ("tool", WROTE), ("card", ""), ("reply", REPORT), ("user", "go on"), ("reply", REPORT)),
     {"turn_id": "t2", "state": STATE_DUE}, "allow"),
    ("state: told about it once already in Codex", codex_thread(
        ("user", "go on"), ("tool", WROTE), ("reply", REPORT), ("hook", TOLD), ("user", "go on"), ("reply", REPORT)),
     {"turn_id": "t2", "state": STATE_DUE}, "allow"),
    ("state: due request in Codex, card shown", codex([REPORT], [("request_user_input_async", "")]),
     {"last_assistant_message": REPORT, "turn_id": "turn-2", "state": STATE_DUE}, "allow"),
    ("state: already continued once", claude([REPORT]),
     {"last_assistant_message": REPORT, "state": STATE_DUE, "stop_hook_active": True}, "allow"),
    # Delegates: the reader is a coordinator, not the human
    ("delegate: report with a ◆ section (seen)", claude_thread(
        ("user", BRIEF), ("reply", DELEGATE_REPORT)), {}, "allow"),
    ("delegate: after a compaction (seen)", claude_thread(
        ("user", BRIEF), ("summary", "This session is being continued from a previous conversation"),
        ("reply", DELEGATE_REPORT)), {}, "allow"),
    ("delegate: due request in the state file (seen)", claude_thread(
        ("user", BRIEF), ("tool", WROTE), ("reply", REPORT)), {"state": STATE_DUE}, "allow"),
    ("delegate: the human wrote in its thread", claude_thread(
        ("user", BRIEF), ("reply", REPORT), ("user", "how is it going?"), ("reply", REQUEST)), {}, "block"),
    ("coordinator: a note from another agent", claude_thread(
        ("user", "go on"), ("reply", REPORT), ("user", NOTE), ("reply", REQUEST)), {}, "block"),
    ("thread another agent opened without a brief", claude_thread(
        ("user", NOTE), ("reply", REQUEST)), {}, "block"),
    ("delegate in Codex: report with a ◆ section (seen)", codex_thread(
        ("user", BRIEF), ("reply", DELEGATE_REPORT), thread_source="subagent"), {"turn_id": "t1"}, "allow"),
    ("delegate in Codex: the human wrote in its thread", codex_thread(
        ("user", BRIEF), ("reply", REPORT), ("user", "how is it going?"), ("reply", REQUEST),
        thread_source="subagent"), {"turn_id": "t2"}, "block"),
    ("Codex's own subagent", codex_thread(
        ("user", "Look for the file."), ("reply", REQUEST), source={"subagent": {"other": "x"}}),
     {"turn_id": "t1"}, "allow"),
    # What belongs to the turn
    ("turn: card sent before a skill, a notice and a compaction", claude_thread(
        ("user", "go on"), ("card", ""), ("skill", "Base directory for this skill: x"),
        ("notice", "<task-notification> done"), ("summary", "This session is being continued"),
        ("reply", REQUEST)), {}, "allow"),
    ("turn: Codex card sent from a script", codex_thread(
        ("user", "go on"), ("exec", "await tools.request_user_input({questions: []});"), ("reply", REQUEST)),
     {"turn_id": "t1"}, "allow"),
    ("turn: Codex request shown from a script", codex_thread(
        ("user", "go on"), ("exec", 'await tools.mcp__t3_code__send_to_user({message: `## ◆ Next\n\nTap it`});'
                                    .replace("`", "'").replace("\n", "\\n")), ("reply", REPORT)),
     {"turn_id": "t1"}, "block"),
]

# Reply texts, each checked in both providers.
TEXTS = [
    # Mentions, not requests (seen)
    ("Once the reports land, I draft the guidance diff for your approval.", "allow"),
    ("- **Guidance:** it goes on a question card for your approval once it is reviewed.", "allow"),
    ("It is the one thing that needs your approval, so its diff will be on a question card.", "allow"),
    ("| Coordination guide | Diff drafted; waits for your approval |", "allow"),
    ("- After both: one install, my checks there, then your device checks on a card.", "allow"),
    ("Please confirm it on the Kobo; it will be on the device checks card.", "allow"),
    ("If the text contains ◆ or an instruction, the check blocks the end once.", "allow"),
    ("**⚠️ For you to know**\n\n- The old list still loads.", "allow"),
    ("- **Exit on Home's status bar** (406-420): removed.\n\n**Open**\n\n- One name.", "allow"),
    ("- **Restart:** I eject it and the link comes back.", "allow"),
    ("- Connect or Play always takes them.\n- Open checks: none.\n- Exit: fixed.", "allow"),
    ("## ✅ Is it best practice?\n\nYes.", "allow"),
    ("> Should I keep it?\n\nThat was the old wording.", "allow"),
    # Requests (seen)
    ("I have changed nothing; say which you want and where.", "block"),
    ("- The public README is out of date; changing it needs your approval.", "block"),
    ("## ◆ One step on the Kobo\n\n1. Exit Fern to Kobo Home.\n2. Plug in the cable.", "block"),
    ("Both are on your Kobo.\n\n1. Exit Fern to Kobo Home.\n2. Plug in the cable.", "block"),
    ("- Pair your headphones once, in **Choose a device**.", "block"),
    ("One open question: does the old label change too?", "block"),
    # Requests
    ("1. **Connect the Kobo.** Use the USB cable.", "block"),
    ("Please confirm the new name.", "block"),
    ("The build is ready. Do you want it installed now", "block"),
    ("I'm waiting for your answer.", "block"),
    ("The card is closed. Let me know when the Kobo is back.", "block"),
]
for number, (text, expected) in enumerate(TEXTS, 1):
    CASES.append((f"claude text {number}", claude_thread(("user", "go on"), ("reply", text)), {}, expected))
    CASES.append((f"codex text {number}", codex_thread(("user", "go on"), ("reply", text)),
                  {"turn_id": "t1"}, expected))


def feedback_checks():
    """After a block the agent must not send the reply again: the human has read it. Yields each
    check as passed or not, and what is wrong when it is not."""
    for name, lines, fields in (
        ("text", claude([REQUEST]), {}),
        ("state", claude_thread(("user", "go on"), ("tool", WROTE), ("reply", REPORT)), {"state": STATE_DUE}),
    ):
        reason = run(lines, want="reason", **fields)
        yield "do not send it again" in reason and "rewrite" not in reason, f"{name} feedback: {reason}"
        yield "together" in reason, f"{name} feedback asks one question at a time: {reason}"
        yield ("away (in unattended mode: they wrote nothing in this turn)" in reason,
               f"{name} feedback takes a human who writes in unattended mode for away: {reason}")
    yield "Connect the Kobo" in run(claude([REQUEST]), want="reason"), "text feedback doesn't quote the request"


def fail_open_checks():
    """Bad input or a missing script must let the turn end. Yields as feedback_checks does."""
    for text in ("not json", "[]", '{"transcript_path": 3}', '{"transcript_path": "/missing"}'):
        result = subprocess.run([sys.executable, "-B", str(HOOK)], input=text,
                                capture_output=True, text=True, timeout=20)
        yield not result.returncode and not result.stdout, f"input {text}: {result.returncode} {result.stdout}"
    public = HOOK.parent.parent.parent
    with tempfile.TemporaryDirectory() as empty:
        env = {**os.environ, "CLAUDE_PROJECT_DIR": empty}
        for settings in (".claude/settings.json", ".codex/hooks.json"):
            for group in json.loads((public / settings).read_text(encoding="utf-8"))["hooks"]["Stop"]:
                for hook in group["hooks"]:
                    # Exit code 2, Python's answer to a missing script, would block the stop.
                    result = subprocess.run(["/bin/sh", "-c", hook["command"]], input="{}", cwd=empty,
                                            env=env, capture_output=True, text=True, timeout=20)
                    yield (not result.returncode and not result.stdout,
                           f"{settings}: a missing script exits {result.returncode}")


def main():
    if HOOK is None:
        print("FAIL the hook was not found")
        return 1
    failed = 0
    for name, lines, fields, expected in CASES:
        got = run(lines, **dict(fields))
        if got != expected:
            failed += 1
            print(f"FAIL {name}: expected {expected}, got {got}")
    others = [*feedback_checks(), *fail_open_checks()]
    for passed, problem in others:
        if not passed:
            failed += 1
            print(f"FAIL {problem}")
    print(f"{len(CASES) + len(others)} checks, {failed} failures")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
