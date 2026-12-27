# run-host: none
"""Text measured once is used again: less shaping, the same pages.

Builds two CREngine trees with counters, on the Mac or Linux, and opens each book in both, at three
sizes, with whole narrated sentences kept on one page and without. Every line, word, page, bookmark,
drawn page and saved layout has to be the same. AFTER has to shape less than half of the characters
in HEAVY, and never more than BEFORE.

Usage: tests/saved-layouts/layout-speed.py BEFORE AFTER STOCK BOOKERLY HEAVY [ORDINARY ...]
  BEFORE    CREngine tree without the reuse of measured text, a folder holding crengine/. It has to
            save layouts in the same format and name them the same way as AFTER
  AFTER     CREngine tree with it
  STOCK     pinned stock KOReader v2026.07.1 tree, for data/epub.css and data/hyph
  BOOKERLY  folder with Bookerly-Regular.ttf, -Italic, -Bold and -BoldItalic. The fonts are not
            free: bring your own copy
  HEAVY     read-along EPUB, each sentence in <span type="storyteller:sentence-span">, with enough
            paragraphs of several sentences that some cross a page
  ORDINARY  EPUBs without such spans
Each EPUB has to be larger than 64 KiB: smaller ones get no saved layout. book() in layout-limit.py
makes suitable ones, with narrated sentences; for ORDINARY remove the type attribute.
Environment: XXHASH_INCLUDE and PROBE_CONFIG, see support/build-probe.sh.
Exit codes: 0 passed, anything else failed.
"""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent


def instrument(engine):
    src = engine / "crengine/src"
    p = src / "lvtextfm.cpp"
    code = p.read_text()
    marker = "lUInt32 h = formatter.format();"
    assert code.count(marker) == 1
    p.write_text(code.replace(marker, marker + """
    extern void observeLayout(LFormattedText *);
    observeLayout(this);"""))
    p = src / "lvfntman.cpp"
    code = p.read_text()
    # Where text is measured: in measureText() and, with the reuse of words, in measureOneWord()
    starts = ["virtual lUInt16 measureText("]
    if "bool measureOneWord(" in code:
        starts.append("bool measureOneWord(")
    for start in starts:
        pos = code.index("hb_shape(_hb_font", code.index(start, code.index("class LVFreeTypeFace : public LVFont")))
        code = code[:pos] + "extern void countShape(int); countShape(len);\n            " + code[pos:]
    p.write_text(code)


def build(root, source):
    tree = root / "tree"
    shutil.copytree(source / "crengine", tree / "crengine")
    instrument(tree)
    env = dict(os.environ, JOBS="2")
    subprocess.run(["bash", HERE / "support/build-probe.sh", tree, root / "build", HERE / "layout-speed-probe.cpp"], check=True, env=env)
    return root / "build/probe"


def compare(old, new, stock, fonts, heavy, *ordinary):
    data = stock / "data"
    for book in (heavy, *ordinary):
        for width, size in [(1680, 47), (1264, 60), (950, 39)]:
            for on in (1, 0):
                def run(probe, cache):
                    args = [probe, data / "epub.css", fonts, cache, book, str(width), str(size), str(on),
                            str(data / "hyph") + "/"]
                    out = subprocess.check_output(args, text=True)
                    row, = (line for line in out.splitlines() if line.startswith("result "))
                    return list(map(int, row.split()[1:]))

                with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
                    x, y = run(old, a), run(new, b)
                    print(book.name, width, size, on, x, y, flush=True)
                    assert x[0] == y[0] == 1 and min(x[1:3]) > 0
                    assert x[:4] == y[:4] and x[-1] == y[-1], "layout or text changed"
                    if book == heavy:
                        assert y[5] < x[5] / 2, "too little less shaping"
                    else:
                        assert y[5] <= x[5], "more characters shaped"
                    saved = lambda d: {f.name: f.read_bytes() for f in Path(d).glob("*.cr3")}
                    assert saved(a) and saved(a) == saved(b), "different saved layout bytes"
                    for hit in (run(new, a), run(old, b)):
                        assert hit[0] == 0 and hit[1] == x[1] and hit[-1] == x[-1], "cache miss or changed pages"


if __name__ == "__main__":
    before, after, *inputs = map(Path, sys.argv[1:])
    with tempfile.TemporaryDirectory() as tmp:
        compare(build(Path(tmp) / "old", before), build(Path(tmp) / "new", after), *inputs)
