#!/usr/bin/env python3
"""Stop hook: a request to the human must go on a question card.

AGENTS.md (Working with the human) sends every question, decision and request
for a physical step through the question tool, because the human skims the
chat. This hook reads the turn that is ending. When its chat text (the reply,
or a message shown with a send-to-user tool) asks the human to do or decide
something and the turn made no question tool call, it blocks the stop once
and tells the agent to put the request on a card, without repeating the reply
the human has already read.

It also reads the state file (STATE.md beside AGENTS.md). Its section
"Waiting for the human" lists every request still open; an entry marked ◆ is
due now. Several threads share that file, so an entry counts only for the
thread that wrote it, only until that thread has sent a card, and only once.

It stays silent in a delegate's thread: a delegate reports to its coordinator,
and no human reads or answers there. It also stays silent on any error.

It runs as a Stop hook in Claude Code (.claude/settings.json) and in Codex
(.codex/hooks.json). Both send the same fields on stdin and accept the same
answer; only the transcript differs, so each has its own reader below. Both
readers return the same list of (kind, text) events:

  turn    a message that starts a turn
  human   the human typed something (it can also arrive in the middle of a turn)
  brief   the message that hands a delegate its task
  hook    this hook's own earlier feedback
  card    a question tool call
  shown   text shown to the human with a send-to-user tool
  tool    the input of any other tool call
  reply   the agent's text
"""
import json
import os
import re
import sys

# Question tools and tools whose text the human reads in the chat, by provider,
# without the MCP server's prefix.
CARD_TOOLS = {"AskUserQuestion", "request_user_input", "request_user_input_async"}
SHOWN_TEXT_TOOLS = {"send_to_user", "send_message_to_user", "send_message_to_user_async"}

# Large transcript lines the check never needs. Quotes inside a JSON string are
# escaped, so these only match the line's own structure.
SKIPPED_LINES = ('"type":"tool_result"', '"type":"function_call_output"',
                 '"type":"custom_tool_call_output"', '"type":"reasoning"')

# --- Who sent a message -----------------------------------------------------

# The first line T3 Code puts on a message from another agent, then the line
# that opens every delegate's brief.
DELEGATE_BRIEF = re.compile(
    r"\s*\[T3 Code: the agent in T3 thread [^\]]*\]\s*Act as the [^\n]{1,80} for this task\b")
# Messages a tool wrote, not the human.
MACHINE_MESSAGE = re.compile(
    r"\s*(?:\[(?:T3 Code:|Historical |Request interrupted|Image:)|Delegated tasks? |"
    r"Context handoff |Another Claude session |Note: Stop on this thread |"
    r"This session is being continued |Stop hook feedback|"
    r"# AGENTS\.md instructions|<[a-z][\w-]*[ >])")

# --- What counts as a request -----------------------------------------------

# A sentence about a card (one already sent, or one that will be) asks nothing.
ABOUT_A_CARD = re.compile(
    r"\bquestion card|\b(?:on|with|by) (?:an?|the|its|his|her|their|my|one|that) (?:[\w-]+ ){0,3}card\b",
    re.IGNORECASE)
# "- **Restart:** I eject." and "**Open** (12 rows)" name a thing; they give no order.
# A bold step about the human's own things ("**Connect the Kobo.** Use USB.") does.
LABEL = re.compile(
    r"\*\*(?![^*\n]*\b(?:your?|the Kobo)\b)"
    r"(?:[^*\n]*[.:]\*\*\s*\S|[^*\n]*\*\*\s*[:(]|\w+\*\*\s*$)")
LIST_MARK = re.compile(r"^\s*(?:[-*]\s+|\d+[.)]\s+)?")
IMPERATIVE = re.compile(
    r"(?:\*\*)?(?:please\s+)?"
    r"(?:connect|reconnect|plug|unplug|tap|press|pair|open|exit|close|sign in|log in|"
    r"restart|test|try|check|confirm|approve|reply|answer|choose|pick|decide|"
    r"let me know|tell me|send me)\b"
    # Not a noun or a control's name: "Open checks", "Test results", "Connect or Play".
    r"(?!\s*:|\s+or\b|\s+(?:checks?|points?|items?|questions?|entries|issues?|tasks?|"
    r"suites?|results?|files?|runs?|mode|counts?)\b)",
    re.IGNORECASE)
DUE_MARK = re.compile(r"^\s*(?:#+\s*|[-*]\s+|\d+[.)]\s+)?(?:\*\*)?◆")
PHRASES = re.compile(
    r"\bwhen you can\b|\blet me know\b|\bwant me to\b|\bshould i\b|"
    r"\bdo you want\b|\bcan you\b|\bcould you\b|\bleft for you\b|\byour part\b|"
    r"\bfor you to (?!know\b|see\b|read\b)|"
    r"(?:^|[.;:,–—]\s*|\b(?:and|just|please) )say (?:which|whether|if|when|yes|go)\b|"
    # "for your approval" and "after your approval" describe a later step.
    r"\b(?:needs?|wants?|requires?|wait(?:s|ing)? (?:for|on)) your (?:answer|call|decision|approval|ok)\b|"
    r"\bis your (?:call|decision)\b",
    re.IGNORECASE)
SENTENCE_END = re.compile(r"(?<=[.!?])\s+")

WAITING_HEADING = re.compile(r"^##\s.*waiting for the human", re.IGNORECASE)
DUE_ENTRY = re.compile(r"^\s*[-*]\s*◆\s*(.+)")
# Enough of an entry to recognize it; agents often edit the rest.
ENTRY_KEY_LENGTH = 40


def find_request(text):
    """The first sentence that asks the human for something, or None."""
    # Quoted material (code blocks, inline code, quotes) is shown, not asked.
    text = re.sub(r"(`{3,}|~{3,}).*?(\1|\Z)", " ", text, flags=re.DOTALL)
    text = re.sub(r"`[^`\n]*`|\"[^\"\n]*\"|“[^”\n]*”", " ", text)
    for line in text.split("\n"):
        stripped = line.strip()
        if not stripped or stripped.startswith(("|", ">")):  # table rows and quotes report
            continue
        if DUE_MARK.match(line):
            return stripped
        heading = stripped.startswith("#")
        body = line[LIST_MARK.match(line).end():]
        for index, sentence in enumerate(SENTENCE_END.split(body)):
            if ABOUT_A_CARD.search(sentence):
                continue
            if PHRASES.search(sentence):
                return sentence.strip()
            if index == 0 and not LABEL.match(body) and IMPERATIVE.match(body):
                return sentence.strip()
        # A line that ends with a question asks it; a heading or a bold label answers it.
        if (not heading and stripped.endswith("?") and not stripped.startswith("**")
                and not ABOUT_A_CARD.search(stripped)):
            return stripped
    return None


def due_requests(start):
    """Entries marked ◆ under "Waiting for the human" in the nearest STATE.md."""
    folder = os.path.abspath(start or os.getcwd())
    while True:
        state = os.path.join(folder, "STATE.md")
        if os.path.isfile(state) and os.path.isfile(os.path.join(folder, "AGENTS.md")):
            break
        parent = os.path.dirname(folder)
        if parent == folder:
            return []
        folder = parent
    due, inside = [], False
    with open(state, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            if line.startswith("## "):
                inside = bool(WAITING_HEADING.match(line))
            elif inside:
                entry = DUE_ENTRY.match(line)
                if entry:
                    due.append(entry.group(1).strip())
    return due


def unsent_requests(due, events):
    """The due entries this thread wrote, never put on a card and wasn't told about."""
    unsent = []
    for entry in due:
        key = entry[:ENTRY_KEY_LENGTH]
        written = None
        for index, (kind, text) in enumerate(events):
            if kind == "tool" and "◆ " + key in text:
                written = index
        if written is None:
            continue
        # A card sent earlier in the turn that wrote the entry counts too.
        turn = max((i for i in range(written) if events[i][0] == "turn"), default=0)
        if any(kind == "card" for kind, _ in events[turn:]):
            continue
        if any(kind == "hook" and key in text for kind, text in events):
            continue
        unsent.append(entry)
    return unsent


def read_entries(path):
    entries = []
    with open(path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            if any(mark in line for mark in SKIPPED_LINES):
                continue
            try:
                entry = json.loads(line)
            except ValueError:
                continue
            if isinstance(entry, dict):
                entries.append(entry)
    return entries


def text_of(content):
    if isinstance(content, str):
        return content
    return "\n".join(str(block.get("text", "")) for block in content or []
                     if isinstance(block, dict) and block.get("type") in ("text", "input_text", "output_text"))


def strings_in(value):
    """Every string inside a tool call's input, one per line."""
    if isinstance(value, str):
        return value
    if isinstance(value, dict):
        value = list(value.values())
    return "\n".join(strings_in(item) for item in value) if isinstance(value, list) else ""


def tool_event(name, arguments):
    name = str(name).split("__")[-1]
    if name in CARD_TOOLS:
        return "card", ""
    if name in SHOWN_TEXT_TOOLS and isinstance(arguments, dict):
        return "shown", str(arguments.get("message", ""))
    return "tool", strings_in(arguments)


def claude_events(entries):
    for entry in entries:
        if entry.get("isSidechain"):
            continue
        content = (entry.get("message") or {}).get("content")
        if entry.get("type") == "assistant":
            for block in content if isinstance(content, list) else []:
                if not isinstance(block, dict):
                    continue
                if block.get("type") == "tool_use":
                    yield tool_event(block.get("name", ""), block.get("input"))
                elif block.get("type") == "text":
                    yield "reply", str(block.get("text", ""))
        elif entry.get("type") == "user":
            text = text_of(content)
            if not text.strip():
                continue
            if entry.get("hookFeedback") or text.startswith("Stop hook feedback"):
                yield "hook", text
                continue
            # A loaded skill, an image note, a compaction summary or a notice that
            # arrives while the agent works doesn't start a turn.
            origin = entry.get("origin")
            notice = isinstance(origin, dict) and origin.get("kind") == "task-notification"
            if entry.get("isCompactSummary") or (
                    (entry.get("isMeta") or notice) and not entry.get("turnOrigin")):
                continue
            yield "turn", ""
            if DELEGATE_BRIEF.match(text):
                yield "brief", ""
            elif not (entry.get("isMeta") or notice or MACHINE_MESSAGE.match(text)):
                yield "human", ""


def codex_events(entries, turn_id):
    turns = [(entry.get("payload") or {}).get("turn_id") for entry in entries
             if entry.get("type") == "event_msg"
             and (entry.get("payload") or {}).get("type") == "task_started"]
    found = False
    native = False  # Codex's own subagents and reviewers: no human can write there.
    for entry in entries:
        payload = entry.get("payload") or {}
        kind = payload.get("type")
        if entry.get("type") == "session_meta":
            native = isinstance(payload.get("source"), dict) and "subagent" in payload["source"]
            if native or payload.get("thread_source") == "subagent":
                yield "brief", ""
        elif entry.get("type") == "event_msg" and kind == "task_started":
            # The turn that is ending starts at its own event; without a match, at the last one.
            if turn_id not in turns or payload.get("turn_id") == turn_id or not found:
                yield "turn", ""
            found = found or payload.get("turn_id") == turn_id
        elif entry.get("type") != "response_item":
            continue
        elif kind == "function_call":
            try:
                arguments = json.loads(payload.get("arguments") or "{}")
            except ValueError:
                arguments = str(payload.get("arguments"))
            yield tool_event(payload.get("name", ""), arguments)
        elif kind == "custom_tool_call":
            # A script that calls other tools: tools.<name>({...}).
            script = str(payload.get("input") or "")
            names = {name.split("__")[-1] for name in re.findall(r"\btools\.(\w+)\s*\(", script)}
            if names & CARD_TOOLS:
                yield "card", ""
            yield ("shown" if names & SHOWN_TEXT_TOOLS else "tool"), script.replace("\\n", "\n")
        elif kind == "message" and payload.get("role") == "assistant":
            yield "reply", text_of(payload.get("content"))
        elif kind == "message" and payload.get("role") == "user":
            text = text_of(payload.get("content"))
            if text.lstrip().startswith("<hook_prompt"):
                yield "hook", text
            elif DELEGATE_BRIEF.match(text):
                yield "brief", ""
            elif text.strip() and not native and not MACHINE_MESSAGE.match(text):
                yield "human", ""


def is_delegate(events):
    """The thread began with a delegate's brief and the human never wrote in it."""
    senders = [kind for kind, _ in events if kind in ("brief", "human")]
    return "brief" in senders and "human" not in senders


def check(data):
    """The reason to block this stop, or None."""
    if data.get("stop_hook_active"):
        return None
    try:
        entries = read_entries(data["transcript_path"]) if data.get("transcript_path") else []
    except OSError:
        entries = []
    if any("payload" in entry for entry in entries):
        events = list(codex_events(entries, data.get("turn_id")))
    else:
        events = list(claude_events(entries))
    if is_delegate(events):
        return None
    start = max((i for i, (kind, _) in enumerate(events) if kind == "turn"), default=0)
    turn = events[start:]
    if any(kind == "card" for kind, _ in turn):
        return None
    replies = [text for kind, text in turn if kind == "reply"]
    texts = [text for kind, text in turn if kind == "shown"]
    texts.append(data.get("last_assistant_message") or (replies[-1] if replies else ""))
    request = next(filter(None, map(find_request, texts)), None)
    if request:
        return (
            "This part of your reply asks the human for something, and the turn has no "
            "question card:\n> " + request[:300] + "\n"
            "The human has already read that reply, and it stays as this turn's report: "
            "do not send it again, whole, shortened or reworded. AGENTS.md (Working with "
            "the human): anything that needs the human goes on a question card.\n"
            "- Real request: ask it now with your question tool, all open independent "
            "questions together, each clear without the chat. Then end the turn with only what the answer changes.\n"
            "- Real request, but the human is away (in unattended mode: they wrote nothing in this "
            "turn): open no card. Save it in STATE.md (Waiting for the human), marked ⏳, and go "
            "on with the rest.\n"
            "- Nothing needs the human: end the turn with one short sentence that says so."
        )
    due = unsent_requests(due_requests(os.environ.get("CLAUDE_PROJECT_DIR") or data.get("cwd")), events)
    if due:
        return (
            "This thread added these due requests to STATE.md (Waiting for the human) and "
            "has not put them on a question card:\n- "
            + "\n- ".join(entry[:300] for entry in due[:8]) + "\n"
            "Still open: ask them now, together on a card. The human is away (in unattended mode: "
            "they wrote nothing in this turn): open no card, mark it ⏳. "
            "Answered: remove the entry. Waiting for something else first: mark it ⏳ and "
            "say what it waits for. The human has already read your reply: do not send it "
            "again. End with one short sentence."
        )
    return None


def main():
    # Any failure lets the turn end: a broken check must never hold an agent.
    try:
        data = json.load(sys.stdin)
        reason = check(data) if isinstance(data, dict) else None
        if reason:
            json.dump({"decision": "block", "reason": reason}, sys.stdout)
    except Exception:  # noqa: BLE001
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
