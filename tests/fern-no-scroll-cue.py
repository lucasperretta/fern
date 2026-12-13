#!/usr/bin/env python3
"""Keep the old scroll instruction out of Fern's Lua sources."""

from pathlib import Path


repo = Path(__file__).resolve().parents[1]
failures = []
for directory in ("patches", "forks/audiobook.koplugin"):
    root = repo / directory
    for path in sorted(root.rglob("*.lua")):
        if path.relative_to(root).parts[0] in {"dev", "tests"}:
            continue
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if "scroll for more" in line.casefold():
                failures.append(f"{path.relative_to(repo)}:{number}")
if failures:
    raise SystemExit("Scroll for more found in:\n" + "\n".join(failures))
