#!/bin/bash
# Build the bug-hunt pagination probe against stock CRengine (upstream pin b32a88f) and the
# Fern fork (its HEAD), outside the repo. Shared by tests/bug-hunt/pagination-*.sh.
#
# Usage: tests/bug-hunt/pagination-build.sh <build-dir>
# Environment:
#   CRENGINE_FORK   the crengine fork checkout [<repo>/forks/crengine]. Stock comes from its
#                   upstream pin with git archive; the fork variants copy its working tree (tracked
#                   and untracked, not ignored files), so uncommitted renderer changes are tested.
#   XXHASH_INCLUDE  folder holding xxhash.h (required unless on the include path)
# Needs CMake, a C++17 compiler, FreeType, HarfBuzz, libjpeg, libpng, zlib, zstd, utf8proc.
# Writes <build-dir>/{stock,fork,fork-trace}/probe. A reused build folder is rebuilt
# incrementally when the sources changed (only changed files are copied, so make sees them).
# fork-trace has the draw observer from tests/sentence-pagination/instrument.py and the probe's
# "draw" command. Probes that link a variant's libcre.a (<variant>-fn) are removed on a rebuild.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
OUT=${1:?build dir}
FORK=${CRENGINE_FORK:-$REPO/forks/crengine}
mkdir -p "$OUT"
for variant in stock fork fork-trace; do
    # A probe source newer than the built probe also forces a rebuild.
    [ $variant = stock ] && [ -x "$OUT/$variant/probe" ] && [ ! "$HERE/pagination-probe.cpp" -nt "$OUT/$variant/probe" ] && continue
    stage=$OUT/$variant-stage
    rm -rf "$stage"; mkdir -p "$stage" "$OUT/$variant-src"
    if [ $variant = stock ]; then
        git -C "$FORK" archive b32a88f crengine | tar -x -C "$stage"
    else
        (cd "$FORK" && git ls-files -z -c -o --exclude-standard -- crengine |
            while IFS= read -r -d '' f; do [ -f "$f" ] && printf '%s\0' "$f"; done |
            tar --null -T - -cf -) | tar -x -C "$stage"
    fi
    trace=0
    if [ $variant = fork-trace ]; then
        trace=1
        fm=$stage/crengine/src/lvtextfm.cpp
        python3 -B "$REPO/tests/sentence-pagination/instrument.py" "$fm" "$fm.traced"
        mv "$fm.traced" "$fm"
    fi
    cat > "$stage/CMakeLists.txt" <<EOF
cmake_minimum_required(VERSION 3.20)
project(bug_hunt_probe LANGUAGES CXX C)
set(CMAKE_CXX_STANDARD 17)
set(CRE_SOURCE "\${CMAKE_CURRENT_SOURCE_DIR}/crengine")
file(GLOB engine_sources "\${CRE_SOURCE}/src/*.cpp")
list(FILTER engine_sources EXCLUDE REGEX "/(bookformats|crconcurrent|crgui|crskin|crtest|lvbmpbuf|s32utils|w32utils|wolutil|xutils)\\\\.cpp\$")
find_package(Freetype REQUIRED)
find_package(PNG REQUIRED)
find_package(JPEG REQUIRED)
find_package(ZLIB REQUIRED)
find_path(XXHASH_INCLUDE xxhash.h REQUIRED)
find_path(HARFBUZZ_INCLUDE hb.h PATH_SUFFIXES harfbuzz REQUIRED)
find_path(UTF8PROC_INCLUDE utf8proc.h REQUIRED)
find_path(ZSTD_INCLUDE zstd.h REQUIRED)
foreach(lib harfbuzz utf8proc zstd)
    find_library(\${lib}_LIBRARY \${lib} REQUIRED)
endforeach()
add_library(cre STATIC \${engine_sources} "\${CRE_SOURCE}/qimagescale/qimagescale.cpp")
target_compile_options(cre PUBLIC -include "$REPO/tests/sentence-pagination/probe-config.h")
target_compile_options(cre PRIVATE -Wno-deprecated -Wno-unknown-pragmas -Wno-narrowing -w)
target_compile_definitions(cre PRIVATE XXH_INLINE_ALL=1)
target_include_directories(cre PRIVATE "\${CRE_SOURCE}/src")
target_include_directories(cre PUBLIC "\${CRE_SOURCE}/include" \${XXHASH_INCLUDE} \${HARFBUZZ_INCLUDE} \${UTF8PROC_INCLUDE} \${ZSTD_INCLUDE})
target_link_libraries(cre PUBLIC Freetype::Freetype PNG::PNG JPEG::JPEG ZLIB::ZLIB \${harfbuzz_LIBRARY} \${utf8proc_LIBRARY} \${zstd_LIBRARY})
add_executable(probe "$HERE/pagination-probe.cpp")
target_link_libraries(probe PRIVATE cre)
target_compile_definitions(probe PRIVATE PROBE_DRAW_TRACE=$trace)
EOF
    # Copy only files whose content changed (and drop removed ones), so make sees exactly those.
    changed=$(python3 -B - "$stage" "$OUT/$variant-src" <<'PY'
import filecmp, os, shutil, sys
src, dst = sys.argv[1:]
changed = 0
for root, dirs, files in os.walk(src):
    for name in files:
        a = os.path.join(root, name)
        b = os.path.join(dst, os.path.relpath(a, src))
        if not os.path.isfile(b) or not filecmp.cmp(a, b, shallow=False):
            os.makedirs(os.path.dirname(b), exist_ok=True)
            shutil.copyfile(a, b)
            changed += 1
for root, dirs, files in os.walk(dst):
    if os.path.relpath(root, dst).split(os.sep)[0] != "crengine":
        continue
    for name in files:
        b = os.path.join(root, name)
        if not os.path.exists(os.path.join(src, os.path.relpath(b, dst))):
            os.remove(b)
            changed += 1
print(changed)
PY
)
    rm -rf "$stage"
    [ "$changed" -gt 0 ] || [ ! -x "$OUT/$variant/probe" ] || [ "$HERE/pagination-probe.cpp" -nt "$OUT/$variant/probe" ] || continue
    rm -rf "$OUT/$variant-fn"
    xx=(); [ -n "${XXHASH_INCLUDE:-}" ] && xx=(-DXXHASH_INCLUDE="$XXHASH_INCLUDE")
    cmake -S "$OUT/$variant-src" -B "$OUT/$variant-build" -DCMAKE_BUILD_TYPE=Release ${xx[@]+"${xx[@]}"} >/dev/null
    cmake --build "$OUT/$variant-build" -j8 >/dev/null
    mkdir -p "$OUT/$variant"
    cp "$OUT/$variant-build/probe" "$OUT/$variant/probe"
done
