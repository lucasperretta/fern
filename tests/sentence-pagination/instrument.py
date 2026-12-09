"""Attach the observer to a test-only copy of the formatter."""
import sys
from pathlib import Path

formatter = Path(sys.argv[1]).read_text()
point = "                    font->DrawTextString(\n                        buf,\n"
if formatter.count(point) != 1:
    raise ValueError("Locate the primary text draw call in this engine revision")
hook = """                    extern void observeTextDraw(ldomNode *, unsigned, const lChar32 *, unsigned);
                    observeTextDraw(static_cast<ldomNode *>(srcline->object), word->t.start, str, word->t.len);
"""
Path(sys.argv[2]).write_text(formatter.replace(point, hook + point))
