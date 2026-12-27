#!/usr/bin/env python3
# run-host: {tmp}
# covers: renderer/build/color-conversion.patch
# tier: everyday
# needs: cc
"""The color conversion after a page is drawn gives the bytes KOReader's own loop gives.

Both come from the patch itself: the loop from the lines it removes, the new code from the lines it
adds. They run on random pixels in every length up to 100, on whole screens, and on lines with a
gap at their end; the bytes around the pixels must stay as they were. The new code runs with the
processor's registers for several pixels (NEON) and without them. Where this computer has no NEON,
a stand-in for its header plays them one byte at a time.
What only a Kobo can show: the time it takes there.
"""
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SCRATCH = Path(sys.argv[1])

STAND_IN = """
struct uint8x8_t { uint8_t at[8]; };
struct uint8x8x4_t { uint8x8_t val[4]; };
static uint8x8x4_t vld4_u8(const uint8_t *p) {
    uint8x8x4_t r;
    for (int i = 0; i < 32; i++) r.val[i % 4].at[i / 4] = p[i];
    return r;
}
static void vst4_u8(uint8_t *p, uint8x8x4_t v) { for (int i = 0; i < 32; i++) p[i] = v.val[i % 4].at[i / 4]; }
static uint8x8_t vmvn_u8(uint8x8_t v) { for (int i = 0; i < 8; i++) v.at[i] = ~v.at[i]; return v; }
"""

PROGRAM = """
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
%(include)s
struct Buffer { uint8_t *data; };
%(function)s
static void before(Buffer *bb, int w, int h) {
%(removed)s
}
static void after(Buffer *bb, int w, int h) {
%(call)s
}
static int checks, failures;
static uint32_t seed = 2026;
static uint8_t next() { seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5; return seed >> 11; }

/* w x h pixels in lines of stride bytes, starting at an address that is `shift` past a multiple of 16. */
static void compare(int w, int h, int stride, int shift) {
    size_t size = (size_t)stride * h, all = size + 128;
    uint8_t *a = (uint8_t *)aligned_alloc(16, (all + 15) / 16 * 16), *b = (uint8_t *)aligned_alloc(16, (all + 15) / 16 * 16);
    for (size_t i = 0; i < all; i++) a[i] = b[i] = next();
    Buffer old_buffer = { a + 48 + shift }, new_buffer = { b + 48 + shift };
    before(&old_buffer, w, h);
    after(&new_buffer, w, h);
    checks++;
    if (memcmp(a, b, all)) {
        failures++;
        printf("FAILED: %%d x %%d pixels, lines of %%d bytes, shifted by %%d\\n", w, h, stride, shift);
    }
    free(a);
    free(b);
}
int main() {
    for (int shift = 0; shift < 16; shift += 4)
        for (int w = 0; w <= 100; w++) compare(w, 1, w * 4, shift);
    for (int gap = 0; gap <= 64; gap += 4) compare(37, 11, 37 * 4 + gap, 0);
    compare(1264, 1680, 1264 * 4, 0);
    compare(1680, 1264, 1680 * 4, 0);
    compare(1263, 1679, 1264 * 4, 0);
    printf("%%d %%d\\n", checks, failures);
    return failures != 0;
}
"""


def compiled(*arguments):
    return subprocess.run(["cc", "-x", "c++", *map(str, arguments)], capture_output=True, text=True)


patch = (REPO / "renderer/build/color-conversion.patch").read_text(encoding="utf-8")
hunks = re.split(r"^@@.*\n", patch, flags=re.M)[1:]
added = ["\n".join(line[1:] for line in hunk.splitlines() if line.startswith("+")) for hunk in hunks]
removed = ["\n".join(line[1:] for line in hunk.splitlines() if line.startswith("-")) for hunk in hunks]
if len(hunks) != 3 or removed[:2] != ["", ""] or not removed[2]:
    sys.exit("the patch no longer adds a header and a function and replaces one loop: update this test")
source = SCRATCH / "compare.cpp"
source.write_text(PROGRAM % dict(include=added[0], function=added[1], removed=removed[2], call=added[2]))

(SCRATCH / "stand-in").mkdir()
(SCRATCH / "stand-in/arm_neon.h").write_text(STAND_IN)
macros = compiled("-dM", "-E", "/dev/null").stdout
real = "#define __ARM_NEON 1" in macros
checks = failures = 0
for name, flags in {
    "several pixels at a time": [] if real else ["-D__ARM_NEON", "-I", SCRATCH / "stand-in"],
    "one pixel at a time": ["-U__ARM_NEON"],
}.items():
    program = SCRATCH / name.replace(" ", "-")
    build = compiled("-O2", *flags, source, "-o", program)
    if build.returncode:
        sys.exit("%s does not compile:\n%s" % (name, build.stderr))
    run = subprocess.run([program], capture_output=True, text=True)
    *problems, totals = run.stdout.splitlines() or ["0 1"]
    for problem in problems[:5]:
        print("%s: %s" % (name, problem))
    checks += int(totals.split()[0])
    failures += int(totals.split()[1])
    print("%s%s: %s comparisons" % (name, "" if real or "one" in name else " (stand-in)", totals.split()[0]))
print("%d checks, %d failures" % (checks, failures))
sys.exit(1 if failures else 0)
