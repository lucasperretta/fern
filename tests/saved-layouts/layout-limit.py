#!/usr/bin/env python3
# run-host:
# covers: forks/crengine/crengine/include/** forks/crengine/crengine/qimagescale/* forks/crengine/crengine/src/*
# covers: tests/saved-layouts/support/* tests/saved-layouts/layout-limit-probe.cpp
# covers: tests/reading/support/page_layout.py tests/sentence-pagination/probe-config.h
# tier: tools
# limit: 900
"""Which saved page layouts CREngine keeps, and which it deletes to stay below the limit.

The limit counts what each saved layout takes on storage. The size of the book has no part in it:
a read-along book of 1.1 GB has a layout of a few MB. Books here are invented: made-up sentences,
and zeros behind an audio signature.

The CREngine checkout's working tree is tested beside the revision without this change only, which
names layouts the same way: each engine reads folders of the other. The cases that open books are
skipped by name without the engines (support/engines.py). Needs about 50 MB: the 1.1 GB book is a
sparse file (1.1 GB where these are not supported).
"""
import os, random, shutil, subprocess, sys, tempfile, time, zipfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "support"))
import engines  # noqa: E402

BEFORE = "58e95a1"  # the CREngine revision without the change
STOCK = os.environ["KOREADER_STOCK"]
NEW = OLD = None  # the probes, built in main()
CSS = os.path.join(STOCK, "data/epub.css")
FONT = os.path.join(STOCK, "fonts/noto/NotoSans-Regular.ttf")
for needed in (CSS, FONT):
    if not os.path.exists(needed):
        print("SETUP: missing", needed)
        sys.exit(2)
MB = 1 << 20
LIMIT = 64 * MB  # KOReader's default
WORK = tempfile.mkdtemp(prefix="layout-limit-")
failures = checks = 0
stale = []  # steps after which the index of the engine under test did not list exactly the files in the folder


def check(name, ok, detail=""):
    global failures, checks
    checks += 1
    failures += not ok
    print(("ok    " if ok else "FAIL  ") + name + (f" ({detail})" if detail != "" else ""), flush=True)


# ---- invented books

WORDS = "amber basin cedar delta ember fjord grove harbor inlet juniper kestrel lantern meadow north orchard pebble quarry river slate tundra umber valley willow yarrow zephyr".split()


def chapter(number, seed):
    r = random.Random(seed)
    out = [f'<html xmlns="http://www.w3.org/1999/xhtml"><head><title>{number}</title></head><body><h1>Part {number}</h1>']
    for p in range(60):
        out.append("<p>" + " ".join(
            f'<span id="c{number}-{p}-{s}" type="storyteller:sentence-span">{" ".join(r.choice(WORDS) for _ in range(r.randint(5, 16)))}.</span>'
            for s in range(4)) + "</p>")
    return "".join(out + ["</body></html>"]).encode()


class Sparse:
    """A file that skips over blocks of zeros instead of writing them."""
    def __init__(self, f):
        self.f = f

    def write(self, data):
        if len(data) >= MB and not any(data[:64]) and data.count(0) == len(data):
            self.f.seek(len(data), 1)
            return len(data)
        return self.f.write(data)

    def __getattr__(self, name):
        return getattr(self.f, name)


def book(name, parts, audio=0):
    """An EPUB with that many chapters and recordings of 100 MB up to that many MB."""
    path = os.path.join(WORK, name)
    recordings = [min(100, audio - n) for n in range(0, audio, 100)]
    items = "".join(f'<item id="t{n}" href="{n}.xhtml" media-type="application/xhtml+xml"/>' for n in range(parts))
    items += "".join(f'<item id="a{n}" href="{n}.mp4" media-type="audio/mp4"/>' for n in range(len(recordings)))
    with open(path, "wb") as f, zipfile.ZipFile(Sparse(f), "w") as z:
        z.writestr("mimetype", "application/epub+zip")
        z.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>')
        z.writestr("package.opf", f"""<package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:title>Invented</dc:title><dc:language>en</dc:language></metadata><manifest>{items}</manifest>
<spine>{"".join(f'<itemref idref="t{n}"/>' for n in range(parts))}</spine></package>""")
        for n in range(parts):
            z.writestr(f"{n}.xhtml", chapter(n, f"{name} {n}"), zipfile.ZIP_DEFLATED)
        zeros = bytes(MB)
        for n, size in enumerate(recordings):
            with z.open(zipfile.ZipInfo(f"{n}.mp4"), "w") as entry:
                entry.write(b"\0\0\0\x1cftypisom\0\0\2\0")
                for _ in range(size):
                    entry.write(zeros)
    return path


# ---- running the engine

class Folder:
    """A folder of saved layouts. Each call of run() is one run of Fern on it."""
    def __init__(self, limit=LIMIT, probe=None):
        self.path = tempfile.mkdtemp(prefix="layouts-", dir=WORK)
        self.limit, self.probe = limit, probe or NEW
        self.cut_off = False  # set where the index may differ from the files: cut off, or not written

    def run(self, *commands, probe=None):
        arguments = [str(word) for command in commands for word in (command if isinstance(command, tuple) else (command,))]
        done = subprocess.run([probe or self.probe, CSS, FONT, self.path, str(self.limit), *arguments],
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=600)
        names = ("start", "open", "kill", "full", "new", "again", "short", "reject", "nospace", "space")
        out = []
        for line in done.stdout.decode(errors="replace").splitlines():
            words = line.split(" ")
            if words[0] not in names or "files=" not in line:
                continue  # the engine's own messages
            values = dict(word.split("=", 1) for word in words[1:])
            files = [entry.rsplit(":", 1) for entry in values["files"].split(",") if entry]
            values["files"] = {name: int(size) for name, size in files}
            values["index"] = [entry.rsplit(":", 1)[0] for entry in values["index"].split(",") if entry]
            if not self.cut_off and (probe or self.probe) == NEW and sorted(values["index"]) != sorted(values["files"]):
                stale.append(line)
            out.append(values)
        if done.returncode or len(out) != len(commands) + 1:
            sys.exit(f"SETUP: the probe failed {done.returncode} {arguments}")
        return out if commands else out[0]


def kept(result):
    """Names of the made-up layouts that are still there."""
    return {name.split(".")[0] for name in result["files"]}


def order(result):
    """The same names as the index has them: the one opened last comes first."""
    return [name.split(".")[0] for name in result["index"]]


def total(result):
    return sum(result["files"].values())


def same_pages(a, b):
    return (a["pages"], a["text"]) == (b["pages"], b["text"]) and int(a["pages"]) > 0


def invented_book():
    """A sparse book reads as if its zeros were written. Runs without the engines."""
    path = book("sparse.epub", 2, 3)
    with zipfile.ZipFile(path) as z:
        check("the invented book is a sound archive", z.testzip() is None)
        check("with its whole recording", z.read("0.mp4")[16:] == bytes(3 * MB) and os.path.getsize(path) > 3 * MB)
    os.remove(path)


def main():
    global NEW, OLD
    NEW, OLD = engines.build("layout-limit-probe.cpp", WORK), engines.build("layout-limit-probe.cpp", WORK, BEFORE)
    small, other, heavy = book("small.epub", 30), book("other.epub", 40), book("heavy.epub", 60, 1100)
    print(f"# A read-along book of {os.path.getsize(heavy) >> 20} MB and two ordinary books, limit 64 MB")
    for title, separate in (("in one run", False), ("each in its own run", True)):
        folder = Folder()
        books = [small, other, heavy, small, other, heavy, small]
        commands = [("open", path) for path in books]
        results = [folder.run(c)[1] for c in commands] if separate else folder.run(*commands)[1:]
        first = dict(zip(books[:3], results))
        check(f"{title}: laid out once, then taken from the saved layouts", [r["laid_out"] for r in results] == list("1110000"),
              " ".join(r["laid_out"] for r in results))
        check(f"{title}: same text and pages from the saved layouts", all(same_pages(first[p], r) for p, r in zip(books, results)))
        old = Folder(probe=OLD)
        check(f"{title}: same text and pages as the other engine",
              all(same_pages(first[p], old.run(("open", p))[1]) for p in books[:3]))
        sizes = [f"{os.path.getsize(p) / MB:.2f} MB -> {s / MB:.2f} MB" for p, s in
                 ((p, next(s for n, s in results[-1]["files"].items() if n.startswith(os.path.basename(p)[:5]))) for p in books[:3])
                 ] if len(results[-1]["files"]) == 3 else ""
        if separate:
            print("      book -> its saved layout:", ", ".join(sizes))

    print("# The limit, with made-up layouts")
    for title, book_size in (("books smaller than their layouts", 20 << 10), ("books larger than their layouts", 900 * MB)):
        folder = Folder(limit=1000 << 10)
        results = folder.run(*[("new", f"n{i:02}", book_size + i, 100 << 10) for i in range(24)])
        before = [total(r) - (100 << 10) for r in results[1:]]
        check(f"{title}: room is made before each new layout", max(before) <= 1000 << 10, f"{max(before) >> 10} KB of the others at most")
        check(f"{title}: at least 8 layouts are kept", min(len(r["files"]) for r in results[9:]) >= 8, len(results[-1]["files"]))
        check(f"{title}: never above the limit by more than the newest", max(map(total, results)) <= 1100 << 10, f"{max(map(total, results)) >> 10} KB")
        after = folder.run()
        check(f"{title}: below the limit after a restart", total(after) <= 1000 << 10, f"{total(after) >> 10} KB")
        check(f"{title}: the newest are the ones kept", kept(after) == {f"n{i:02}" for i in range(24 - len(after["files"]), 24)}, len(after["files"]))

    folder = Folder(limit=1000 << 10)
    results = folder.run(*[("new", f"n{i}", 900 * MB + i, 200 << 10) for i in range(4)], ("again", "n0", 900 * MB), ("new", "n4", 900 * MB, 200 << 10),
                         ("new", "n5", 900 * MB, 200 << 10))
    check("a layout that was opened again outlives newer ones", results[5]["laid_out"] == "0" and kept(results[-1]) == {"n0", "n2", "n3", "n4", "n5"}, sorted(kept(results[-1])))
    folder = Folder(limit=1000 << 10)
    folder.run(*[("new", f"n{i}", 900 * MB + i, 200 << 10) for i in range(4)])
    folder.run(("again", "n0", 900 * MB))
    result = folder.run(("new", "n4", 900 * MB, 200 << 10), ("new", "n5", 900 * MB, 200 << 10))
    check("the same with a restart in between", kept(result[-1]) == {"n0", "n2", "n3", "n4", "n5"}, sorted(kept(result[-1])))
    folder = Folder(limit=1000 << 10)
    before = folder.run(*[("new", f"n{i}", (200 << 10) + i, 200 << 10) for i in range(9)])[-1]
    after = folder.run()
    check("full folder, one out and one in: a restart keeps the newest", "n8" in kept(after) and kept(after) == kept(before), f"{sorted(kept(before))} -> {sorted(kept(after))}")
    results = Folder(limit=1000 << 10).run(*[("new", f"n{i}", 900 * MB, 100 << 10) for i in range(3)], ("new", "big", 5000, 1500 << 10), ("new", "n3", 5000, 100 << 10))
    check("a layout above the limit goes with the next new one, the others stay", kept(results[-1]) == {"n0", "n1", "n2", "n3"}, sorted(kept(results[-1])))
    results = Folder(limit=0).run(*[("new", f"n{i}", size, 100 << 10) for i, size in enumerate((5000, 900 * MB, 5000, 900 * MB))])
    check("limit 0 (the cover browser's own folder): only the newest", [kept(r) for r in results[1:]] == [{f"n{i}"} for i in range(4)], [len(r["files"]) for r in results[1:]])

    print("# A folder shared with the engine without the change")
    commands = [("new", f"n{i}", 50000 + i, 60000 + i) for i in range(5)] + [("again", "n1", 50001), "start", ("again", "n9", 1), ("open", small), ("open", other), ("open", small)]
    results = {probe: Folder(probe=probe).run(*commands) for probe in (NEW, OLD)}
    check("ordinary books below the limit: same files, sizes, text and pages at every step",
          all(a.get(k) == b.get(k) for a, b in zip(results[NEW], results[OLD]) for k in ("files", "laid_out", "pages", "text")))
    folder = Folder(limit=1000 << 10)
    made = folder.run(("new", "n0", 5000, 100 << 10), ("new", "n1", 5000, 100 << 10), ("new", "n2", 900 * MB, 100 << 10), probe=OLD)[-1]
    # the old engine deletes n0 and n1 for n2: only what it leaves can be read
    result = folder.run(("again", "n2", 900 * MB), ("new", "n3", 5000, 100 << 10))
    check("a large book's layout from the old engine is found and kept", result[1]["laid_out"] == "0" and kept(result[-1]) == {"n2", "n3"}, sorted(kept(made)))
    folder = Folder()
    folder.run(("open", small), ("open", other), probe=OLD)
    index = open(os.path.join(folder.path, "cr3cache.inx"), "rb").read()
    started = folder.run()
    check("starting on the old engine's folder writes nothing", started["index_writes"] == "0/0" and index == open(os.path.join(folder.path, "cr3cache.inx"), "rb").read())
    check("the old engine's layouts are used", [r["laid_out"] for r in folder.run(("open", other), ("open", small))[1:]] == ["0", "0"])
    folder.run(("open", heavy))
    folder.run(("open", heavy), ("open", other), ("open", small))
    back = folder.run(("open", small), ("open", other), ("open", heavy), probe=OLD)
    check("after a rollback, the old engine uses them all", [r["laid_out"] for r in back[1:]] == ["0", "0", "0"], [r["laid_out"] for r in back[1:]])
    folder = Folder()
    folder.run(("open", small), ("open", heavy))
    back = folder.run(("open", heavy), probe=OLD)
    check("after a rollback right after a first open, the old engine starts and uses that layout", back[1]["laid_out"] == "0" and same_pages(back[1], folder.run(("open", heavy))[1]))

    print("# Writes that do not finish")
    for probe, name in ((NEW, ""), (OLD, "the other engine: ")):
        folder = Folder(probe=probe)
        folder.run(("open", small))
        killed = folder.run(("kill", other))[1]
        again = folder.run(("open", other), ("open", small), ("open", other))
        check(name + "a power cut before the book is closed: laid out again, right pages, the other layout stays",
              [r["laid_out"] for r in again[1:]] == ["1", "0", "0"] and same_pages(killed, again[1]) and same_pages(killed, again[3]), [r["laid_out"] for r in again[1:]])
        folder = Folder(probe=probe)
        folder.run(("open", small))
        full = folder.run(("full", 40000, other), ("open", small))
        again = folder.run(("open", other), ("open", other))
        check(name + "a full storage: the book opens, the other layout stays, laid out again later",
              same_pages(killed, full[1]) and full[2]["laid_out"] == "0" and [r["laid_out"] for r in again[1:]] == ["1", "0"] and same_pages(killed, again[2]),
              [r["laid_out"] for r in full[1:] + again[1:]])
        folder = Folder(probe=probe)
        folder.run(("open", small), ("open", other))
        assert os.path.getsize(os.path.join(folder.path, "cr3cache.inx")) > 70
        with open(os.path.join(folder.path, "cr3cache.inx"), "r+b") as f:
            f.truncate(70)
        folder.cut_off = True
        again = folder.run(("open", other), ("open", other))
        check(name + "a cut-off index: starts empty", [r["laid_out"] for r in again[1:]] == ["1", "0"])
    folder = Folder(limit=1000 << 10)
    made = folder.run(*[("new", f"n{i}", 900 * MB, 100 << 10) for i in range(4)])[-1]
    for name in made["files"]:
        if name.startswith("n1."):
            os.remove(os.path.join(folder.path, name))
    gone = folder.run(("again", "n1", 900 * MB), ("again", "n0", 900 * MB))
    check("a layout that is missing from the folder is forgotten, the others stay", [r["laid_out"] for r in gone[1:]] == ["1", "0"] and kept(gone[-1]) == {"n0", "n2", "n3"})
    empty = folder.run(*[("new", f"e{i}", 900 * MB, 0) for i in range(3)], ("new", "n4", 900 * MB, 100 << 10))[-1]
    check("empty files of interrupted writes push nothing out", kept(empty) >= {"n0", "n2", "n3", "n4"}, sorted(kept(empty)))

    print("# The index")
    # a layout's own size is not known before it is opened again: this is written too
    result = Folder().run(*[("open", path) for path in (heavy, small, heavy, small, small, heavy, heavy)])
    check("written once when another book is opened, not for the same book again", [r["index_writes"].split("/")[0] for r in result[1:]] == list("1111010"),
          " ".join(r["index_writes"].split("/")[0] for r in result[1:]))
    check("never written while a book is closed", all(r["index_writes"].endswith("/0") for r in result))
    check("the book opened last comes first", [order(r)[0] for r in result[1:]] == ["heavy", "small", "heavy", "small", "small", "heavy", "heavy"])
    check("lists exactly the files in the folder, after every step above", not stale, f"{len(stale)} steps where it does not" if stale else "")

    for fault in ("short", "reject"):
        folder = Folder()
        folder.run(("new", "aa", 100, 100), ("new", "bb", 100, 100))
        path = os.path.join(folder.path, "cr3cache.inx")
        original = open(path, "rb").read()
        failed = folder.run((fault, "aa", 100))[1]
        check(f"{fault}: the old index stays intact and no temporary file remains",
              failed["laid_out"] == "0" and open(path, "rb").read() == original
              and sorted(os.listdir(folder.path)) == sorted([*failed["files"], "cr3cache.inx"]))
        result = folder.run((fault, "aa", 100), ("again", "aa", 100), "start")
        check(f"{fault}: retrying the same order succeeds and survives restart",
              order(result[1]) == ["bb", "aa"] and order(result[2]) == order(result[3]) == ["aa", "bb"]
              and result[2]["index_writes"] == "1/0")

    print("# A start with no space for a new index")
    for fault in ("create", "write"):
        folder = Folder()
        folder.run(("open", small), ("new", "aa", 100, 100), ("new", "gone", 100, 100))
        path = os.path.join(folder.path, "cr3cache.inx")
        original = open(path, "rb").read()
        os.remove(os.path.join(folder.path, next(n for n in os.listdir(folder.path) if n.startswith("gone."))))
        folder.cut_off = True  # it lists the missing layout until it can be written
        full = folder.run(("nospace", fault), ("again", "aa", 100), ("open", small))
        check(f"{fault} fails: the start goes on and the saved layouts are used",
              full[0]["started"] == "1" and [r["laid_out"] for r in full[2:]] == ["0", "0"], [full[0]["started"], *(r["laid_out"] for r in full[2:])])
        check(f"{fault} fails: the old index stays intact and no temporary file remains",
              open(path, "rb").read() == original and sorted(os.listdir(folder.path)) == sorted([*full[-1]["files"], "cr3cache.inx"]))
        # "aa" is first already: only the index that was not written makes this a change
        retry = folder.run(("nospace", fault), "space", ("again", "aa", 100), ("again", "aa", 100), "start")
        check(f"{fault} fails: the next change writes the index, once, and it survives a restart",
              [r["index_writes"] for r in retry[1:]] == ["0/0", "0/0", "1/0", "0/0", "0/0"] and order(retry[3]) == order(retry[5]) == ["aa", "small"],
              [r["index_writes"] for r in retry[1:]])
        folder = Folder()
        unusable = folder.run(("nospace", fault))[0]
        check(f"{fault} fails in a folder without an index: saved layouts are off", unusable["started"] == "0")
        folder.run(("new", "aa", 100, 100))
        with open(os.path.join(folder.path, "cr3cache.inx"), "r+b") as f:
            f.truncate(60)
        folder.cut_off = True
        unusable = folder.run(("nospace", fault))[0]
        check(f"{fault} fails with a cut-off index: saved layouts are off", unusable["started"] == "0")

    print("# Temporary files that a killed process left")
    prefix = "cr3cache.inx.tmp."
    for title, damage in (("", None), ("cut-off index: ", 60), ("no index: ", 0)):
        folder = Folder()
        folder.run(("new", "aa", 100, 100))
        path = os.path.join(folder.path, "cr3cache.inx")
        if damage:
            with open(path, "r+b") as f:
                f.truncate(damage)
        elif damage == 0:
            os.remove(path)
        folder.cut_off = True  # also for the .keep file below, which an index never lists
        # name: age in minutes. Only a full match of the name counts, and only a file.
        old = {prefix + "aB3xY9": 10, prefix + "Zz0000": 60 * 24 * 400}
        recent = {prefix + "nowNOW": 0, prefix + "minute": 1, prefix + "future": -600}
        others = {prefix + "aB3xY": 9999, prefix + "aB3xY9z": 9999, "cr3cache.inx.tmp": 9999, "cr3cache.inx.old": 9999,
                  "x" + prefix + "aB3xY9": 9999, "notes.txt": 9999, "book.cr3.keep": 9999}
        for name, minutes in {**old, **recent, **others}.items():
            with open(os.path.join(folder.path, name), "wb") as f:
                f.write(b"part of an index")
            os.utime(os.path.join(folder.path, name), (time.time() - minutes * 60,) * 2)
        directory = os.path.join(folder.path, prefix + "folder")
        os.mkdir(directory)
        os.utime(directory, (0, 0))
        folder.run()
        left = set(os.listdir(folder.path))
        check(title + "old ones are deleted at the start", not left & set(old), sorted(left & set(old)) or "")
        check(title + "recent ones stay, another process may be writing them", left >= set(recent), sorted(set(recent) - left) or "")
        check(title + "nothing else is deleted", left >= {*others, prefix + "folder"} and any(n.startswith("aa.") for n in left),
              sorted({*others, prefix + "folder"} - left) or "")


try:
    invented_book()
    unavailable = engines.missing("lvtinydom.cpp", "removeOldTemporaryFiles", BEFORE)
    if unavailable:
        print(f"SKIP the cases that open books: {unavailable}")
    else:
        main()
finally:
    shutil.rmtree(WORK)
print(f"{checks} checks, {failures} failures")
sys.exit(1 if failures else 0)
