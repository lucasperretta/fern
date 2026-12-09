"""Run page, source identity and rendering checks without reporting book text."""
import argparse
import itertools
import subprocess
import tempfile
from pathlib import Path

from corpus import package_anchors, overlay_order
from synthetic import create

# Width, height, CRE font size, bottom margin. Top=32, sides=22. The pinned
# read-along bar uses ceil(44*1264/600)=93 pixels above the normal margin.
CASES = {
    "off": (1264,1680,47,125), "portrait": (1264,1680,47,125),
    "large": (1264,1680,60,125), "landscape": (1680,1264,47,125),
    "unobstructed": (1264,1680,47,32), "portrait_again": (1264,1680,47,125),
    "off_again": (1264,1680,47,125),
}


def parse(lines):
    results = {}
    for line in lines:
        fields = line.split()
        if not fields:
            continue
        kind, *values = fields
        if kind == "layout":
            current = {"pages": [], "cues": {}, "expected_pages": int(values[1])}
            results[values[0]] = current
        elif kind == "draw":
            current["draw"] = tuple(map(int, values))
        elif kind == "page":
            current["pages"].append(tuple(map(int,values)))
        elif kind == "cue":
            anchor = " ".join(values[14:])
            assert anchor not in current["cues"], "Duplicate output ID"
            current["cues"][anchor] = tuple(map(int,values[:14]))
        else:
            raise AssertionError(f"Unresolved or unsupported geometry: {kind}")
    assert set(results) == set(CASES)
    return results


def render(executable, book, ids, data, fonts, enabled):
    schedule = []
    for name, dims in CASES.items():
        on = int(enabled and name not in ("off", "off_again"))
        schedule.append(" ".join(map(str, [name, *dims, on])))
    process = subprocess.run([str(executable.resolve()), str(book), str(data/"epub.css"), str(fonts),
                              str(ids), str(data/"hyph")+"/"], input="\n".join(schedule)+"\n",
                             text=True, capture_output=True, check=True)
    return parse(process.stdout.splitlines())


def analyze(stock, native, ids, orders, oversized):
    assert stock["off"] == native["off"] == native["off_again"], "Stock/off must be identical"
    assert native["portrait"] == native["portrait_again"], "A resized live view kept stale pagination"
    for case in CASES:
        base, current = stock[case], native[case]
        cues, original = current["cues"], base["cues"]
        assert list(cues) == list(original) == list(ids), "Original anchor missing, duplicated or reordered"
        assert len(current["pages"]) == current["expected_pages"]
        assert all(b[1] >= a[1] for a,b in zip(current["pages"],current["pages"][1:]))
        # A font draw trace records the ordered book characters and their
        # source node + character offset after native line/page clipping.
        total, text, positions, expected, painted, duplicates = current["draw"]
        assert current["draw"] == base["draw"], f"{case}: changed ordered text sent to the font"
        assert expected == painted and duplicates == 0, f"{case}: audio text omitted or painted twice"
        assert all(cues[k][8:] == original[k][8:] for k in ids), f"{case}: altered text, emphasis or XPointer"
        assert all(cues[k][2] == original[k][2] for k in ids if ids[k][1]), f"{case}: changed publisher opener indent"
        # Repeated SMIL refs are allowed. Require every adjacent audio target
        # to retain forwards page order within its original overlay.
        for overlay in orders:
            assert all(cues[a][0] <= cues[b][0] for a,b in zip(overlay, overlay[1:])), f"{case}: reversed SMIL range"
        split = {k for k,v in cues.items() if v[0] != v[1]}
        original_split = sum(v[0]!=v[1] for v in original.values())
        if case not in ("off", "off_again"):
            assert split == oversized, f"{case}: {len(split ^ oversized)} unexpected split changes"
            for k in split:
                assert cues[k][7] - cues[k][3] > CASES[case][1]-CASES[case][3]-32
        left = iter(cues.values()); right = itertools.islice(cues.values(), 1, None)
        shared = sum(a[0] <= b[0] and a[6] == b[3] for a,b in zip(left,right))
        assert shared > 0, f"{case}: lost continuous inline sentences"
        if case == "portrait":
            assert original_split > len(split), "Fixture no longer exercises an avoidable split"
        print(f"  {case:14s} stock {original_split:4d} / trial {len(split):3d} split; {len(current['pages']):4d} pages; {shared:5d} shared lines")
    draw = native["portrait"]["draw"]
    print(f"  {draw[0]} ordered paint characters; all {draw[3]} aligned characters painted once; {sum(x[1] for x in ids.values())} stable opening indents.")


def main():
    if not __debug__:
        raise ValueError("Run Python without -O so the acceptance assertions execute")
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("stock",type=Path)
    cli.add_argument("trial",type=Path)
    cli.add_argument("data",type=Path,help="KOReader bundled data/ directory")
    cli.add_argument("fonts",type=Path,help="four local Bookerly faces")
    cli.add_argument("--book",type=Path,help="local Storyteller edition of an aligned book")
    args = cli.parse_args()
    with tempfile.TemporaryDirectory() as temp:
        work = Path(temp)
        fixture = work/"synthetic.epub"
        create(fixture)
        for book, known in [(fixture, (171,171,1))] + ([(args.book,(13648,13656,132))] if args.book else []):
            ids, references, docs = package_anchors(book)
            assert (len(ids),references,docs) == known
            orders = overlay_order(book)
            assert len(set(itertools.chain.from_iterable(orders))) == len(ids)
            assert sum(map(len,orders)) == references
            ids_path = work/"anchors.ids"
            ids_path.write_text("\n".join(ids)+"\n")
            print(f"{'Synthetic' if book==fixture else 'Personal EPUB'}: {len(ids)} distinct targets, {references} original audio entries, {docs} spine documents")
            original = render(args.stock, book, ids_path, args.data, args.fonts, False)
            trial = render(args.trial, book, ids_path, args.data, args.fonts, True)
            oversized = {k for k in ids if book == fixture and k.endswith(" oversized")}
            analyze(original, trial, ids, orders, oversized)

if __name__ == "__main__":
    main()
