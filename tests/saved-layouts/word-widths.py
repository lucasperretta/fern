# run-host: none
"""Text measured word by word has the same widths and flags as text shaped whole.

Builds a copy of a CREngine tree whose measureText() can be told to shape whole texts only, and
compares both ways for random texts: kerning and ligatures, accents, other scripts, soft hyphens,
marks, emoji, small caps, emboldened and slanted text, five sizes, three hinting modes, three languages, width limits,
with and without a fallback font. Then the same with fonts made here:
  - a pair with the space, a ligature with it, a rule with it: such a font has to be measured whole
  - random alternates, which HarfBuzz draws for the whole text: this font too has to be measured whole
  - an accented letter the font lacks but has the parts of: "?" is measured, as without a fallback font
  - damaged tables: random bytes changed; no crash, and the same result both ways
Last, the checks of the font's rules and of missing characters are switched off: the fonts made for
them must then differ.

Usage: word-widths.py ENGINE STOCK [FONT ...]
  ENGINE  CREngine tree, a folder holding crengine/
  STOCK   pinned stock KOReader v2026.07.1 tree, for its fonts
  FONT    more fonts to try, such as Bookerly (not free: bring your own copy)
Environment: XXHASH_INCLUDE and PROBE_CONFIG, see support/build-probe.sh. DAMAGED: how many
damaged fonts [60]. CXXFLAGS, for example -fsanitize=address,undefined.
Exit codes: 0 passed, anything else failed.
"""
import os
from pathlib import Path
import random
import shutil
import struct
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent


def build(root, engine, unchecked=False):
    tree = root / "tree"
    shutil.copytree(engine / "crengine", tree / "crengine")
    path = tree / "crengine/src/lvfntman.cpp"
    code = path.read_text()

    def replace(old, new):
        nonlocal code
        assert code.count(old) == 1, old
        code = code.replace(old, new)
    replace("            if ( lang_cfg && !allow_hyphenation && letter_spacing == 0",
            "            extern bool wholeOnly; extern unsigned long wordRuns;\n"
            "            if ( !wholeOnly && lang_cfg && !allow_hyphenation && letter_spacing == 0")
    replace("                if ( measured > 0 )\n", "                wordRuns += measured > 0;\n                if ( measured > 0 )\n")
    if unchecked:
        replace("SpaceRules().none(_hb_font)", "true")
        replace("filterChar(text[i], 0xFFFF) != text[i]", "filterChar(text[i]) != text[i]")
    path.write_text(code)
    env = dict(os.environ, JOBS=os.environ.get("JOBS", "2"))
    subprocess.run(["bash", HERE / "support/build-probe.sh", tree, root / "build", HERE / "word-widths-probe.cpp"], check=True, env=env)
    return root / "build/probe"


def tables(font):
    count, = struct.unpack(">H", font[4:6])
    return {font[12 + 16 * i:16 + 16 * i].decode("latin-1"): struct.unpack(">II", font[20 + 16 * i:28 + 16 * i])
            for i in range(count)}


def with_tables(font, new):
    """The font with tables replaced or added (None removes one)."""
    old = {tag: font[at:at + size] for tag, (at, size) in tables(font).items()}
    old.update(new)
    old = {tag: data for tag, data in sorted(old.items()) if data is not None}
    head, body = font[:4] + struct.pack(">HHHH", len(old), 0, 0, 0), b""
    start = 12 + 16 * len(old)
    for tag, data in old.items():
        head += tag.encode("latin-1") + struct.pack(">III", 0, start + len(body), len(data))
        body += data + b"\0" * (-len(data) % 4)
    return head + body


def glyph(font, char):
    at, _ = tables(font)["cmap"]
    for i in range(struct.unpack(">H", font[at + 2:at + 4])[0]):
        sub = at + struct.unpack(">I", font[at + 8 + 8 * i:at + 12 + 8 * i])[0]
        if struct.unpack(">H", font[sub:sub + 2])[0] != 4:
            continue
        segments = struct.unpack(">H", font[sub + 6:sub + 8])[0] // 2
        read = lambda k, j: struct.unpack(">H", font[sub + k + 2 * j:sub + k + 2 * j + 2])[0]
        for j in range(segments):
            end, start = read(14, j), read(16 + 2 * segments, j)
            if start <= ord(char) <= end:
                delta, offset = read(16 + 4 * segments, j), read(16 + 6 * segments, j)
                if not offset:
                    return (ord(char) + delta) & 0xFFFF
                return (read(16 + 6 * segments, j + offset // 2 + ord(char) - start) + delta) & 0xFFFF
    raise ValueError(char)


def u16(*values):
    return struct.pack(">" + "H" * len(values), *(v & 0xFFFF for v in values))


def layout(feature, kind, subtable, more=b""):
    """A GSUB or GPOS table with one lookup, for every script. MORE: a second lookup of kind 1."""
    scripts = u16(1) + b"DFLT" + u16(8) + u16(4, 0) + u16(0, 0xFFFF, 1, 0)
    features = u16(1) + feature + u16(8) + u16(0, 1, 0)
    first = u16(kind, 0, 1, 8) + subtable
    if more:
        lookups = u16(2, 6, 6 + len(first)) + first + u16(1, 0, 1, 8) + more
    else:
        lookups = u16(1, 4) + first
    return u16(1, 0, 10, 10 + len(scripts), 10 + len(scripts) + len(features)) + scripts + features + lookups


def lacking(font, char):
    """The font without rules, with some Latin characters only and not CHAR."""
    chars = [c for c in map(chr, [*range(0x20, 0x7F), *range(0xC0, 0x100), 0x302, 0x323, 0x1EB8, 0x2018, 0x2019, 0x201C, 0x201D])
             if c != char]
    ends = [ord(c) for c in chars] + [0xFFFF]
    deltas = [glyph(font, c) - ord(c) for c in chars] + [1]
    count = len(ends)
    body = u16(2 * count, 0, 0, 0, *ends, 0, *ends, *deltas, *[0] * count)
    cmap = u16(0, 1, 3, 1, 0, 12) + u16(4, 6 + len(body), 0) + body
    return with_tables(font, {"cmap": cmap, "GSUB": None, "GPOS": None, "kern": None})


def made(font):
    """Fonts that have to be measured whole, by name: with a rule about the space or random alternates."""
    space, T, o, f = (glyph(font, c) for c in " Tof")
    one = lambda g: u16(1, 1, g)
    none = {"GSUB": None, "GPOS": None, "kern": None}
    pair = lambda a, b: u16(1, 18, 4, 0, 1, 12) + u16(1, b, -900) + one(a)
    # Pairs by class: T is first class 1, and the space is in no second class (class 0)
    classes = u16(2, 40, 4, 0, 24, 32, 2, 2) + u16(0, 0, -700, 0) + u16(1, T, 1, 1) + u16(1, o, 1, 1) + one(T)
    # o after a space becomes f
    chain = u16(3, 1, 18, 1, 24, 0, 1, 0, 1) + one(space) + one(o)
    single = u16(1, 6, f - o) + one(o)
    ligature = u16(1, 8, 1, 14) + one(space) + u16(1, 4) + u16(f, 2, T)
    inner = u16(1, 8, 1, 14) + one(T) + u16(1, 4) + u16(f, 2, space)
    # o is drawn as itself, f or T
    alternates = u16(1, 8, 1, 14) + one(o) + u16(3, o, f, T)
    kern = u16(0, 1) + u16(0, 14 + 6, 1, 1, 6, 0, 0) + u16(T, space, -900)
    return {name: with_tables(font, dict(none, **new)) for name, new in {
        "pair, space second": {"GPOS": layout(b"kern", 2, pair(T, space))},
        "pair, space first": {"GPOS": layout(b"kern", 2, pair(space, T))},
        "pair by class, space in class 0": {"GPOS": layout(b"kern", 2, classes)},
        "ligature, space first": {"GSUB": layout(b"liga", 4, ligature)},
        "ligature, space second": {"GSUB": layout(b"liga", 4, inner)},
        "rule after a space": {"GSUB": layout(b"liga", 6, chain, single)},
        "kern table": {"kern": kern},
        "random alternates": {"GSUB": layout(b"rand", 3, alternates)},
    }.items()}


def main(engine, stock, *more):
    fonts = sorted(p for p in (stock / "fonts").rglob("*") if p.suffix in (".ttf", ".otf", ".cff")) + list(more)
    base = stock / "fonts/noto/NotoSerif-Regular.ttf"
    spare = stock / "fonts/freefont/FreeSerif.ttf"
    failed = 0

    def run(probe, font, texts, fallback):
        out = subprocess.run([probe, font, str(texts), fallback], capture_output=True, text=True)
        if out.returncode:
            print(out.stderr[-3000:])
            raise SystemExit(f"FAIL: exit code {out.returncode} with {font}")
        lines = [line for line in out.stdout.splitlines() if line.startswith(("result", "differs"))]
        return lines[-1].split()[1:], lines[:-1]

    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        probe = build(tmp / "checked", engine)
        for font in fonts:
            row, notes = run(probe, font, 15, spare if font != spare else base)
            if row == ["unreadable"]:
                print("not a font CREngine opens:", font.name)
                continue
            print(f"{font.name}: {row[0]} texts, {row[1]} word by word, {row[2]} different", *notes, flush=True)
            failed += row[2] != "0"
        data = base.read_bytes()
        plain = tmp / "plain.ttf"
        plain.write_bytes(with_tables(data, {"GSUB": None, "GPOS": None, "kern": None}))
        row, notes = run(probe, plain, 20, "-")
        print(f"made, no rules: {row[0]} texts, {row[1]} word by word, {row[2]} different", *notes)
        failed += row[2] != "0" or row[1] == "0"
        missing = tmp / "missing.ttf"
        missing.write_bytes(lacking(data, "\u1ec6"))
        row, notes = run(probe, missing, 20, "-")
        print(f"made, missing character: {row[0]} texts, {row[1]} word by word, {row[2]} different", *notes)
        failed += row[2] != "0" or row[1] == "0"
        ruled = {}
        for name, font in made(data).items():
            path = ruled[name] = tmp / (name.replace(" ", "-").replace(",", "") + ".ttf")
            path.write_bytes(font)
            row, notes = run(probe, path, 20, "-")
            print(f"made, {name}: {row[0]} texts, {row[1]} word by word, {row[2]} different", *notes, flush=True)
            failed += row[1] != "0" or row[2] != "0"
        random.seed(5)
        by_word = differ = 0
        sources = [p for p in [base, ruled["random alternates"], *more] if {"GSUB", "GPOS"} & set(tables(p.read_bytes()))]
        for k in range(int(os.environ.get("DAMAGED", 60))):
            broken = bytearray(sources[k % len(sources)].read_bytes())
            for tag in ("GSUB", "GPOS", "kern"):
                if tag in tables(broken):
                    at, size = tables(broken)[tag]
                    for _ in range(random.choice([1, 3, 30])):
                        # Mostly near the start, where the offsets are
                        broken[at + int(size * random.random() ** random.choice([1, 6]))] = random.randrange(256)
            path = tmp / "damaged.ttf"
            path.write_bytes(broken)
            row, notes = run(probe, path, 2, "-")
            if row != ["unreadable"]:
                by_word += row[1] != "0"
                if row[2] != "0":
                    differ += 1
                    print(f"damaged {k}: {row}", *notes, flush=True)
        print(f"damaged fonts: {k + 1}, {by_word} still measured word by word, {differ} different")
        failed += differ
        unchecked = build(tmp / "unchecked", engine, unchecked=True)
        for name, path in [*ruled.items(), ("missing character", missing)]:
            row, _ = run(unchecked, path, 20, "-")
            print(f"without the check, {name}: {row[2]} different", flush=True)
            failed += row[2] == "0"
    print("FAILED" if failed else "PASSED")
    return failed != 0


if __name__ == "__main__":
    sys.exit(main(*map(Path, sys.argv[1:])))
