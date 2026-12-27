#!/usr/bin/env python3
# run-host:
# covers: GLOSSARY.md
# tier: tools
"""Flag GLOSSARY.md "Avoid" terms in text, so writing uses the glossary's terms.

    python3 tests/glossary-check.py FILE...       check files
    python3 tests/glossary-check.py -             check a draft on stdin
    python3 tests/glossary-check.py --staged      check lines added in the Git index
    python3 tests/glossary-check.py --diff REV    check lines added since REV
    python3 tests/glossary-check.py               self-test (run by tests/run-host.sh)

Warn-only: it prints each hit with the term to use and exits 1 when it found
any, but nothing blocks on it. Inline code (`like this`) is skipped. A hit
inside a longer glossary term (for example "lock screen" in "listening lock
screen") does not count. On-screen text and quotes keep their wording: judge
those hits yourself.
"""
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GLOSSARY = ROOT / "GLOSSARY.md"
# The glossary lists the Avoid terms and this file tests them.
SKIP = {"GLOSSARY.md", "tests/glossary-check.py"}


def load(path=GLOSSARY):
    terms, avoid = [], {}
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        if not line.startswith("| ") or line.startswith("| Term") or line.startswith("|---"):
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) < 3:
            continue
        terms.append(cells[0])
        for word in cells[2].split(","):
            word = word.strip()
            if word:
                avoid.setdefault(word, cells[0])
    return terms, avoid


def _spans(pattern, text):
    return [m.span() for m in re.finditer(r"(?<![\w-])" + re.escape(pattern.lower()) + r"(?![\w-])", text)]


def check(text, terms, avoid):
    """Hits as (line, found, use) for one text."""
    text = re.sub(r"`[^`\n]*`", lambda m: " " * len(m.group(0)), text)
    low = text.lower()
    covered = [span for term in terms for span in _spans(term, low)]
    hits = []
    for word, use in avoid.items():
        for start, end in _spans(word, low):
            if any(s <= start and end <= e and e - s > end - start for s, e in covered):
                continue
            hits.append((text.count("\n", 0, start) + 1, text[start:end], use))
    return sorted(hits)


def added_lines(args):
    out = subprocess.run(["git", "-C", str(ROOT), "diff", "--unified=0", *args],
                         capture_output=True, text=True, check=True).stdout
    name, lines = None, {}
    for line in out.splitlines():
        if line.startswith("+++ "):
            name = line[6:] if line.startswith("+++ b/") else None
        elif name and line.startswith("+") and name not in SKIP:
            lines.setdefault(name, []).append(line[1:])
    return {name: "\n".join(body) for name, body in lines.items()}


def selftest():
    terms = ["listening lock screen", "Opening", "Choose headphones", "Sleep screen"]
    avoid = {"lock screen": "listening lock screen", "opening card": "Opening",
             "headphone picker": "Choose headphones", "screensaver": "Sleep screen"}
    assert check("The opening card shows a clock.", terms, avoid) == [(1, "opening card", "Opening")]
    assert check("The listening lock screen is sharp.", terms, avoid) == []
    assert check("The lock screen is sharp.", terms, avoid) == [(1, "lock screen", "listening lock screen")]
    assert check("Run `screensaver.lua` now.", terms, avoid) == []
    assert check("one\nThe headphone picker", terms, avoid) == [(2, "headphone picker", "Choose headphones")]
    real_terms, real_avoid = load()
    assert real_terms and real_avoid, "GLOSSARY.md has no Avoid terms"
    print(f"glossary-check: {len(real_avoid)} Avoid terms\n6 checks, 0 failures")


def main(argv):
    if not argv:
        selftest()
        return 0
    terms, avoid = load()
    if argv[0] == "--staged":
        sources = added_lines(["--cached"])
    elif argv[0] == "--diff":
        sources = added_lines([argv[1]])
    else:
        sources = {name: (sys.stdin.read() if name == "-" else Path(name).read_text(encoding="utf-8"))
                   for name in argv}
    count = 0
    for name, text in sources.items():
        for line, found, use in check(text, terms, avoid):
            count += 1
            where = f"{name}:{line}" if not argv[0].startswith("--") else name
            print(f"{where}: '{found}' -> use '{use}'")
    return 1 if count else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
