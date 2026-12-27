#!/usr/bin/env python3
# run-host:
# covers: forks/crengine/crengine/include/** forks/crengine/crengine/qimagescale/* forks/crengine/crengine/src/*
# covers: tests/saved-layouts/support/* tests/saved-layouts/document-identity-probe.cpp
# covers: tests/reading/support/page_layout.py tests/sentence-pagination/probe-config.h
# tier: tools
# limit: 900
"""The identity CREngine gives a book, which names its saved page layout.

A large EPUB that is mostly audio gets an identity from everything but the inside of its audio.
Every other file keeps the CRC32 of the whole file. Books here are invented: made-up sentences and
random bytes behind an audio signature, and short tones made with ffmpeg.

The CREngine checkout's working tree is tested, and every page is compared with the revision before
the change too. The cases that open books are skipped by name without the engines (support/engines.py)
or ffmpeg.
"""
import os, random, shutil, struct, subprocess, sys, tempfile, zipfile, zlib

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "support"))
import engines  # noqa: E402

BEFORE = "63ce060"  # the CREngine revision without the change
STOCK = os.environ["KOREADER_STOCK"]
PROBE = REFERENCE = None  # built in main()
CSS = os.path.join(STOCK, "data/epub.css")
FONT = os.path.join(STOCK, "fonts/noto/NotoSans-Regular.ttf")
OTHER_FONT = os.path.join(STOCK, "fonts/noto/NotoSerif-Regular.ttf")
for needed in (CSS, FONT, OTHER_FONT):
    if not os.path.exists(needed):
        print("SETUP: missing", needed)
        sys.exit(2)
MIN_SIZE = 32 << 20  # DOC_IDENTITY_MIN_FILE_SIZE
WORK = tempfile.mkdtemp(prefix="document-identity-")
failures = checks = 0


def check(name, ok, detail=""):
    global failures, checks
    checks += 1
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + (f" ({detail})" if detail else ""))


# ---- invented books

rng = random.Random(54)
WORDS = "amber basin cedar delta ember fjord grove harbor inlet juniper kestrel lantern meadow north orchard pebble quarry river slate tundra umber valley willow yarrow zephyr".split()


def chapter(number, seed, pad=0):
    r = random.Random(seed)
    out = [f'<html xmlns="http://www.w3.org/1999/xhtml"><head><title>{number}</title>'
           f'<link rel="stylesheet" type="text/css" href="../Styles/book.css"/></head><body><h1>Part {number}</h1>']
    if number == 1:
        out.append('<p><img src="../Images/map.png" alt=""/></p>')
    for p in range(60):
        out.append("<p>")
        for s in range(4):
            sentence = " ".join(r.choice(WORDS) for _ in range(r.randint(5, 16)))
            out.append(f'<span id="c{number}-{p}-{s}" type="storyteller:sentence-span">{sentence.capitalize()}.</span> ')
        out.append("</p>")
    out.append("</body></html>" + " " * pad)
    return "".join(out).encode()


def png(width, height):
    def block(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = b"".join(b"\0" + bytes((x * y) & 255 for x in range(width)) for y in range(height))
    return (b"\x89PNG\r\n\x1a\n" + block(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0))
            + block(b"IDAT", zlib.compress(rows)) + block(b"IEND", b""))


def smil(number, shift=0):
    return ('<smil xmlns="http://www.w3.org/ns/SMIL" version="3.0"><body>' + "".join(
        f'<par><text src="../Text/{number}.xhtml#c{number}-{p}-0"/><audio src="../Audio/{number}.mp4" clipBegin="{p + shift}s" clipEnd="{p + shift + 1}s"/></par>'
        for p in range(60)) + "</body></smil>").encode()


STYLE = b"""@font-face { font-family: "Invented"; src: url(../Fonts/book.ttf); }
body { font-family: "Invented"; } p { text-indent: 1em; margin: 0; } h1 { page-break-before: always; }"""
CONTAINER = b"""<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="OPS/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"""
MP4 = b"\0\0\0\x1cftypisom\0\0\2\0"
AUDIO = MP4 + rng.randbytes(17 * 1024 * 1024)
STORED, DEFLATED = zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED


def package(parts, audio):
    items = "".join(f'<item id="t{n}" href="Text/{n}.xhtml" media-type="application/xhtml+xml" media-overlay="s{n}"/>'
                    f'<item id="s{n}" href="Overlays/{n}.smil" media-type="application/smil+xml"/>' for n in parts)
    items += "".join(f'<item id="a{n}" href="{name[4:]}" media-type="audio/mp4"/>' for n, name in enumerate(audio))
    return f"""<package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:title>Invented</dc:title><dc:language>en</dc:language></metadata><manifest>{items}
<item id="css" href="Styles/book.css" media-type="text/css"/><item id="font" href="Fonts/book.ttf" media-type="font/ttf"/>
<item id="map" href="Images/map.png" media-type="image/png"/></manifest>
<spine>{"".join(f'<itemref idref="t{n}"/>' for n in parts)}</spine></package>""".encode()


def book():
    """Entries of the invented book, in order: [name, data, method]. Part 3 lies behind all the audio."""
    return [["mimetype", b"application/epub+zip", STORED],
            ["META-INF/container.xml", CONTAINER, DEFLATED],
            ["OPS/package.opf", package((1, 2, 3), ("OPS/Audio/1.mp4", "OPS/Audio/2.mp4")), DEFLATED],
            ["OPS/Styles/book.css", STYLE, DEFLATED],
            ["OPS/Fonts/book.ttf", open(OTHER_FONT, "rb").read(), DEFLATED],
            ["OPS/Images/map.png", png(400, 300), STORED],
            ["OPS/Text/1.xhtml", chapter(1, 1), DEFLATED],
            ["OPS/Overlays/1.smil", smil(1), DEFLATED],
            ["OPS/Audio/1.mp4", AUDIO, STORED],
            ["OPS/Text/2.xhtml", chapter(2, 2), STORED],
            ["OPS/Overlays/2.smil", smil(2), DEFLATED],
            ["OPS/Audio/2.mp4", AUDIO[:12] + AUDIO[:11:-1], STORED],
            ["OPS/Text/3.xhtml", chapter(3, 3), DEFLATED],
            ["OPS/Overlays/3.smil", smil(3), DEFLATED]]


class Pipe:
    """A target that cannot seek: zipfile then writes sizes and checksums after the data, as Storyteller's writer does."""
    def __init__(self, f):
        self.f = f

    def write(self, data):
        return self.f.write(data)

    def flush(self):
        self.f.flush()


def write(path, entries, pipe=False, comment=b""):
    with open(path, "wb") as f, zipfile.ZipFile(Pipe(f) if pipe else f, "w") as z:
        for name, data, method in entries:
            info = zipfile.ZipInfo(name, (2026, 1, 2, 3, 4, 6))
            info.compress_type = method
            z.writestr(info, data, compresslevel=6 if method == DEFLATED else None)
        z.comment = comment


def changed(name, data=None, rename=None, method=None):
    entries = book()
    for entry in entries:
        if entry[0] == name:
            entry[1] = data if data is not None else entry[1]
            entry[0] = rename or entry[0]
            entry[2] = entry[2] if method is None else method
            return entries
    raise KeyError(name)


# ---- opening them

def crc(path):
    value = 0
    with open(path, "rb") as f:
        while block := f.read(1 << 20):
            value = zlib.crc32(block, value)
    return f"{value:08x}"


def opened(path, layouts=None, probe=None):
    folder = layouts or tempfile.mkdtemp(dir=WORK)
    run = subprocess.run([probe or PROBE, CSS, FONT, folder, path], stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, text=True, errors="replace")
    if not layouts:
        shutil.rmtree(folder)
    result = {"exit": run.returncode, "size": os.path.getsize(path)}
    for line in run.stdout.splitlines():
        name, _, value = line.partition(" ")
        result.setdefault(name, value)
    return result


def layout(result):
    return result["exit"], result.get("loaded"), result.get("pages"), result.get("text")


def is_short(result):
    """Read without the audio: a small part of the file before loading starts."""
    return int(result["read_identity"]) < result["size"] // 20


def data_position(path, name):
    with zipfile.ZipFile(path) as z:
        info = z.getinfo(name)
    with open(path, "rb") as f:
        f.seek(info.header_offset + 26)
        n, x = struct.unpack("<HH", f.read(4))
    return info.header_offset + 30 + n + x, info


def poke(path, position, data):
    with open(path, "r+b") as f:
        f.seek(position)
        f.write(data)


def fresh_book(name="book.epub", **options):
    path = os.path.join(WORK, name)
    write(path, book(), **options)
    return path


# Real signatures and the text prefixes that can look like them. Exercise every
# accepted suffix, including tagged and untagged MP3, and both EBML document types.
FORMATS = {
    "mp4": (b"<!--ftyp-->", "mp4", "aac"),
    "m4a": (b"<!--ftyp-->", "ipod", "aac"),
    "m4b": (b"<!--ftyp-->", "ipod", "aac"),
    "m4v": (b"<!--ftyp-->", "mp4", "aac"),
    "MP3": (b"ID3text", "mp3", "libmp3lame"),
    "mp3": (b"\xff\xfb\x90\x64", "mp3", "libmp3lame"),
    "aac": (b"\xff\xf1\x50\x80", "adts", "aac"),
    "ogg": (b"OggStext", "ogg", "libopus"),
    "oga": (b"OggStext", "ogg", "libopus"),
    "opus": (b"OggStext", "opus", "libopus"),
    "flac": (b"fLaCtext", "flac", "flac"),
    "wav": (b"RIFFtextWAVE", "wav", "pcm_s16le"),
    "webm": (b"\x1a\x45\xdf\xa3text", "webm", "libopus"),
    "mka": (b"\x1a\x45\xdf\xa3text", "matroska", "libopus"),
}


def recording(suffix):
    _, muxer, codec = FORMATS[suffix]
    path = os.path.join(WORK, "tone")
    options = ["-id3v2_version", "0"] if suffix == "mp3" else []
    subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i",
                    "sine=frequency=440:sample_rate=48000:duration=6", "-c:a", codec,
                    "-b:a", "128k", *options, "-f", muxer, "-y", path], check=True)
    with open(path, "rb") as f:
        data = f.read()
    assert len(data) >= 65536
    if muxer == "mp3":
        assert data.startswith(b"ID3" if suffix == "MP3" else b"\xff")
    return data


def disguised_text(path, suffix, prefix, style):
    old = "Styles/book.css" if style else "Text/3.xhtml"
    new = old.split(".")[0] + "." + suffix
    # Put the edit well outside both sampled edges. The rule affects all three chapters.
    if style:
        content = prefix + b" {}\n" + STYLE + b" " * 10000 + b"p { font-size: 100%; }"
        at, replacement = content.index(b"100%"), b"150%"
    else:
        content = prefix + chapter(3, 3)
        at, replacement = content.index(b"</span>", 10000) - 4, b"XXXX"
    entries = changed("OPS/" + old, content + b" " * 65536, "OPS/" + new, STORED)
    for entry in entries:
        if entry[0] == "OPS/package.opf" or (style and entry[0].endswith(".xhtml")):
            entry[1] = entry[1].replace(old.encode(), new.encode())
    write(path, entries)
    with tempfile.TemporaryDirectory(dir=WORK) as cache:
        first = opened(path, cache)
        position, _ = data_position(path, "OPS/" + new)
        poke(path, position + at, replacement)  # same length, ZIP directory untouched
        after = opened(path, cache)
        fresh = opened(path)
    check(f"{'style sheet' if style else 'chapter'} .{suffix} with {prefix[:16]!r}",
          first["loaded"] == after["loaded"] == fresh["loaded"] == "1"
          and is_short(first) and is_short(after) and first["identity"] != after["identity"]
          and after["laid_out"] == "1" and layout(first) != layout(fresh) == layout(after))


def edit_media(path, suffix, data):
    # Insert before the other recordings so the end of the ZIP cannot cover the edit.
    name = "OPS/Audio/tone." + suffix
    entries = book()
    entries[2][1] = package((1, 2, 3), ("OPS/Audio/1.mp4", "OPS/Audio/2.mp4", name))
    entries.insert(8, [name, data, STORED])
    write(path, entries)
    first = opened(path)
    position, _ = data_position(path, name)
    middle = len(data) // 2
    poke(path, position + middle, bytes([data[middle] ^ 1]))
    return first, opened(path)


def audio_cases(path, base):
    print("# Entries named like audio, with and without a real recording")
    for suffix, (prefix, _, _) in FORMATS.items():
        disguised_text(path, suffix, prefix, False)
        disguised_text(path, suffix, b"/*  ftyp*/" if prefix == b"<!--ftyp-->" else prefix, True)
        data = recording(suffix)
        first, after = edit_media(path, suffix, data)
        check(f"recording .{suffix} skipped",
              int(first["read_identity"]) < int(base["read_identity"]) + 16384
              and first["identity"] == after["identity"] and layout(first) == layout(base),
              f"{len(data)} bytes")
    disguised_text(path, "mp3", b"/*  ftyp*/", True)
    # The stylesheet parser can recover even after binary data. A binary prefix
    # must never override what the manifest tells us about a layout resource.
    disguised_text(path, "mp4", AUDIO[:4096], True)

    print("# A media declaration alone is insufficient")
    for suffix, prefix in [
        ("mp4", b"\0\xff\xff\xfcftyp"), ("MP3", b"ID3\5"), ("ogg", b"OggS\1\2"),
        ("flac", b"fLaC\1\0\0\x22"), ("flac", b"fLaC\0\0\0\x21"),
        ("wav", b"RIFF\xff\xff\xff\xffWAVE"), ("mka", b"\x1aE\xdf\xa3\xff"),
        ("mp3", b"\xff\xfb\xf0\0"), ("aac", b"\xff\xf1\x50\x83\xff\xff"),
        ("mp4", MP4 + b"a" * 4096),
        ("mp4", MP4 + ("z" * 2048).encode("utf-16-le")),
        ("mp4", MP4 + ("z" * 2048).encode("utf-16-be")),
    ]:
        first, after = edit_media(path, suffix, prefix.ljust(65536, b"\0"))
        check(f"read doubtful .{suffix} {prefix[:20]!r}",
              is_short(first) and first["identity"] != after["identity"])


def invented_books():
    """The books are what the cases say. Runs without the engines."""
    print("# The invented books")
    for pipe in (False, True):
        path = fresh_book(pipe=pipe)
        with zipfile.ZipFile(path) as z:
            audio = sum(entry.compress_size for entry in z.infolist() if "Audio" in entry.filename)
            check(f"a sound archive, large and mostly audio{', sizes after the data' if pipe else ''}",
                  z.testzip() is None and os.path.getsize(path) > MIN_SIZE and audio > os.path.getsize(path) // 2
                  and all(bool(entry.flag_bits & 8) == pipe for entry in z.infolist()))


def main():
    global PROBE, REFERENCE
    PROBE = engines.build("document-identity-probe.cpp", WORK)
    REFERENCE = engines.build("document-identity-probe.cpp", WORK, BEFORE)
    base_path = fresh_book()
    layouts = os.path.join(WORK, "layouts")
    os.mkdir(layouts)
    base = opened(base_path, layouts)
    whole = crc(base_path)

    print("# A large read-along book")
    check("is read without its audio", is_short(base), f"{base['read_identity']} of {base['size']} bytes before loading")
    check("does not have the checksum of the whole file", base["identity"] != whole)
    check("is laid out when first opened", base["laid_out"] == "1" and int(base["pages"]) > 20, f"{base['pages']} pages")
    again = opened(base_path, layouts)
    check("comes from its saved layout the second time", again["laid_out"] == "0" and layout(again) == layout(base) and again["layout_file"] == base["layout_file"])
    check("the saved layout is opened without reading the audio", int(again["read_layout"]) < base["size"] // 20, f"{again['read_layout']} bytes")
    copy = os.path.join(WORK, "copy.epub")
    shutil.copyfile(base_path, copy)
    os.utime(copy, (1, 1))
    check("a copy with another date has the same identity", opened(copy)["identity"] == base["identity"])
    os.remove(copy)
    if REFERENCE:
        old = opened(base_path, probe=REFERENCE)
        check("has the same pages as without the change", layout(old) == layout(base) and old["identity"] == whole)

    # A book with the name of the first one, opened with the first one's layout at hand.
    def other(name, path, short, same_layout=None):
        result = opened(path, layouts)
        alone = opened(path)
        good = result["identity"] != base["identity"] and layout(result) == layout(alone)
        if short:
            good = good and is_short(result)
        else:
            good = good and result["identity"] == crc(path)
        if result.get("loaded") == "1":
            good = good and result["laid_out"] == "1"
        if same_layout is not None:
            good = good and (layout(result) == layout(base)) == same_layout
        if REFERENCE:
            good = good and layout(opened(path, probe=REFERENCE)) == layout(result)
        check(name, good, f"{'short' if is_short(result) else 'whole'}, {result.get('pages', 'no')} pages")
        shutil.rmtree(layouts)
        os.mkdir(layouts)
        write(base_path, book())
        opened(base_path, layouts)

    def rewritten(name, entries, short=True, same_layout=None, **options):
        write(base_path, entries, **options)
        other(name, base_path, short, same_layout)

    print("# Another book of the same name, or the book changed: new identity, no old layout")
    rewritten("a chapter", changed("OPS/Text/1.xhtml", chapter(1, 11)), same_layout=False)
    rewritten("the chapter behind the audio", changed("OPS/Text/3.xhtml", chapter(3, 13)), same_layout=False)
    rewritten("the style sheet", changed("OPS/Styles/book.css", STYLE.replace(b"1em", b"3em")), same_layout=False)
    rewritten("the font", changed("OPS/Fonts/book.ttf", open(FONT, "rb").read()), same_layout=False)
    rewritten("a picture", changed("OPS/Images/map.png", png(400, 900)), same_layout=False)
    rewritten("a timing file", changed("OPS/Overlays/2.smil", smil(2, 1)), same_layout=True)
    rewritten("an entry's name", changed("OPS/Overlays/2.smil", rename="OPS/Overlays/4.smil"), same_layout=True)
    entries = book()
    entries[6], entries[9] = entries[9], entries[6]
    rewritten("the order of the entries", entries, same_layout=True)
    entries = book()
    entries[2][1] = package((2, 1, 3), ("OPS/Audio/1.mp4", "OPS/Audio/2.mp4"))
    rewritten("the order of the chapters", entries, same_layout=False)
    rewritten("another recording", changed("OPS/Audio/2.mp4", MP4 + rng.randbytes(len(AUDIO) - 16)), same_layout=True)
    renamed = changed("OPS/Audio/2.mp4", rename="OPS/Audio/9.mp4")
    rewritten("renamed recording missing from manifest", renamed, short=False, same_layout=True)
    renamed[2][1] = renamed[2][1].replace(b"Audio/2.mp4", b"Audio/9.mp4")
    rewritten("audio renamed", renamed, same_layout=True)

    # Same size, same date, checksums in the directory left as they were.
    date = os.stat(base_path).st_mtime_ns
    position, info = data_position(base_path, "OPS/Text/2.xhtml")
    text = chapter(2, 2)
    at = text.index(b"</span>", len(text) // 2) - 40
    poke(base_path, position + at, b"X" * 30)
    os.utime(base_path, ns=(date, date))
    other("text changed in place, same size and date, directory not updated", base_path, True, same_layout=False)
    position, info = data_position(base_path, "OPS/Text/3.xhtml")
    poke(base_path, position + 200, bytes(info.compress_size - 200))
    other("a chapter that was not downloaded yet (zeros)", base_path, True, same_layout=False)
    position, info = data_position(base_path, "OPS/Audio/1.mp4")
    poke(base_path, position + 100, b"changed")
    other("the start of a recording changed in place", base_path, True, same_layout=True)
    poke(base_path, position + info.file_size - 100, b"changed")
    other("the end of a recording changed in place", base_path, True, same_layout=True)
    # The one change that is not seen: it cannot reach a page, and any tool that replaces a
    # recording also writes its new checksum to the directory ("another recording" above).
    poke(base_path, position + info.file_size // 2, b"changed")
    middle = opened(base_path, layouts)
    check("the middle of a recording, directory not updated: same identity, right pages",
          middle["identity"] == base["identity"] and layout(middle) == layout(opened(base_path, probe=REFERENCE)) == layout(base))
    poke(base_path, position, bytes(info.file_size))
    other("audio that was not downloaded yet (zeros): whole file", base_path, False, same_layout=True)
    with zipfile.ZipFile(base_path) as z:
        directory = z.start_dir
    with open(base_path, "rb") as f:
        f.seek(directory)
        entry = directory + f.read().index(b"OPS/Text/1.xhtml") - 46
    poke(base_path, entry + 12, b"\x99\x99")
    other("only a date in the directory", base_path, True, same_layout=True)

    print("# Anything unusual: the checksum of the whole file")
    with open(base_path, "ab") as f:
        f.write(b"\n")
    other("bytes added after the archive", base_path, False)
    original = open(base_path, "rb").read()
    for cut, label in ((1, "the last byte missing"), (30000000, "cut off in the audio"), (len(original) - 1000000, "cut off near the start")):
        with open(base_path, "wb") as f:
            f.write(original[:len(original) - cut])
        other(label, base_path, False)
    with open(base_path, "wb") as f:
        f.write(b"#" * 100 + original)
    other("bytes added before the archive", base_path, False)
    rewritten("an archive comment", book(), short=False, same_layout=True, comment=b"note")
    end = len(original) - 22
    for offset, value, label in ((end + 16, b"\xff\xff\xff\xff", "a ZIP64 marker"), (end + 10, b"\x05\x00", "a wrong number of entries"),
                                 (end + 16, struct.pack("<I", 1000), "a wrong place of the directory"),
                                 (end - 3000, None, None)):
        if label:
            poke(base_path, offset, value)
            other(label, base_path, False)
    with open(base_path, "rb") as f:
        f.seek(directory)
        listing = f.read()
    second = directory + listing.index(b"OPS/Audio/2.mp4") - 46
    third = directory + listing.index(b"OPS/Text/3.xhtml") - 46
    inside = data_position(base_path, "OPS/Audio/2.mp4")[0] + (1 << 20)
    # A complete chapter hidden inside a recording, with the directory pointing there.
    packed = zlib.compressobj(6, zlib.DEFLATED, -15)
    hidden = chapter(3, 33)
    hidden_packed = packed.compress(hidden) + packed.flush()
    for text_seed in (33, 34):
        hidden = chapter(3, text_seed)
        packer = zlib.compressobj(6, zlib.DEFLATED, -15)
        hidden_packed = packer.compress(hidden) + packer.flush()
        record = struct.pack("<HHHIII", 0, 8, 0, 0, 0, 0)
        local = b"PK\3\4" + struct.pack("<HHHHHIIIHH", 20, 0, 8, 0, 0, zlib.crc32(hidden), len(hidden_packed), len(hidden), 16, 0) + b"OPS/Text/3.xhtml"
        poke(base_path, inside, local + hidden_packed)
        poke(base_path, third + 16, struct.pack("<III", zlib.crc32(hidden), len(hidden_packed), len(hidden)))
        poke(base_path, third + 42, struct.pack("<I", inside))
        other(f"a chapter inside a recording ({text_seed})", base_path, False, same_layout=False)
    poke(base_path, second + 8, b"\1\0")
    other("an encrypted entry", base_path, False)
    # A second end of directory record in the last 64 KiB, which CREngine's own search would use.
    entries = book()
    entries.append(["OPS/notes.bin", b"PK\5\6" + bytes(18), STORED])
    rewritten("a second end record near the end", entries, short=False)
    rewritten("no EPUB type", changed("mimetype", rename="typemime"), short=False)
    rewritten("another type", changed("mimetype", b"application/epub+zap"), short=False)
    rewritten("audio that is compressed", [e if "Audio" not in e[0] else [e[0], e[1], DEFLATED] for e in book()], short=False, same_layout=True)

    print("# A chapter under an audio name is read, not trusted")
    disguised = [e for e in book() if e[0] != "OPS/Text/3.xhtml"]
    disguised[2] = ["OPS/package.opf", package((1, 2, 3), ("OPS/Audio/1.mp4", "OPS/Audio/2.mp4")).replace(b"Text/3.xhtml", b"Text/3.mp4"), DEFLATED]
    disguised.append(["OPS/Text/3.mp4", chapter(3, 3, 1 << 16), STORED])
    write(base_path, disguised)
    first = opened(base_path)
    position, info = data_position(base_path, "OPS/Text/3.mp4")
    at = 20000 + chapter(3, 3)[20000:].index(b"storyteller") + 40
    poke(base_path, position + at, b"X" * 12)
    second_open = opened(base_path)
    check("changed in place, its identity changes", is_short(first) and first["identity"] != second_open["identity"] and layout(first) != layout(second_open))

    print("# Files that keep the name of their layout")
    def audio_book(size, name="book.epub", kinds=None):
        """A book of exactly this size."""
        path = os.path.join(WORK, name)
        entries = [e for e in book() if "Audio/2" not in e[0]]
        for e in entries:
            if e[0] == "OPS/Audio/1.mp4":
                e[1] = MP4
                write(path, entries)
                e[1] = MP4 + rng.randbytes(size - os.path.getsize(path))
        write(path, entries)
        assert os.path.getsize(path) == size
        return path
    for size, short in ((3 << 20, False), (MIN_SIZE - 1, False), (MIN_SIZE, True)):
        path = audio_book(size)
        result = opened(path)
        check(f"a book of {size} bytes: {'without the audio' if short else 'whole file'}",
              is_short(result) if short else result["identity"] == crc(path) and int(result["read_identity"]) >= size)
    path = os.path.join(WORK, "book.epub")
    entries = [e for e in book() if "Audio" not in e[0]] + [["OPS/Images/large.png", rng.randbytes(34 << 20), STORED]]
    write(path, entries)
    check("a large book without audio", opened(path)["identity"] == crc(path))
    entries.append(["OPS/Audio/1.mp4", AUDIO, STORED])
    write(path, entries)
    check("a large book that is mostly pictures", opened(path)["identity"] == crc(path))

    print("# Other ways to write the archive")
    path = fresh_book("book.epub", pipe=True)
    streamed = opened(path)
    check("sizes and checksums after the data", is_short(streamed) and layout(streamed) == layout(base))
    write(base_path, book())
    target = "OPS/Audio/2.mp4"
    local = data_position(base_path, target)[1].header_offset
    with zipfile.ZipFile(base_path) as z, open(base_path, "rb") as f:
        f.seek(z.start_dir)
        central = z.start_dir + f.read().index(target.encode()) - 46
    for label, offset in (("local header", local + 6), ("directory", central + 8)):
        for bit in (0x0008, 0x0800):
            write(base_path, book())
            poke(base_path, offset, struct.pack("<H", bit))
            result = opened(base_path)
            check(f"flag {bit:#06x} in {label} only reads the whole file",
                  result["identity"] == crc(base_path) and int(result["read_identity"]) >= result["size"])
    audio_cases(base_path, base)


try:
    invented_books()
    unavailable = engines.missing("lvstream.cpp", "DOC_IDENTITY_MIN_FILE_SIZE", BEFORE) \
        or (not shutil.which("ffmpeg") and "needs ffmpeg, which makes its recordings")
    if unavailable:
        print(f"SKIP the cases that open books: {unavailable}")
    else:
        main()
finally:
    shutil.rmtree(WORK)
print(f"{checks} checks, {failures} failures")
sys.exit(1 if failures else 0)
