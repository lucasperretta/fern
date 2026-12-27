#!/bin/bash
# Build a probe of tests/saved-layouts against a CREngine tree, with the Mac's or Linux's own compiler.
#
# Usage: tests/saved-layouts/support/build-probe.sh <crengine checkout> <build folder> <probe>.cpp
# Environment:
#   PROBE_CONFIG    build settings of the probe [tests/sentence-pagination/probe-config.h]
#   XXHASH_INCLUDE  folder holding xxhash.h (required unless on the include path)
# Needs CMake, a C++17 compiler, FreeType, HarfBuzz, libjpeg, libpng, zlib, zstd, utf8proc.
# Writes <build folder>/probe.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
ENGINE=$(cd "${1:?crengine checkout}" && pwd)
OUT=${2:?build folder}
SOURCE=$(cd "$(dirname "${3:?probe source}")" && pwd)/$(basename "$3")
PROBE_CONFIG=${PROBE_CONFIG:-$HERE/../../sentence-pagination/probe-config.h}
[ -f "$PROBE_CONFIG" ] || { echo "no probe-config.h: set PROBE_CONFIG"; exit 2; }
mkdir -p "$OUT/project"
cat > "$OUT/project/CMakeLists.txt" <<CMAKE
cmake_minimum_required(VERSION 3.20)
project(saved_layout_probe LANGUAGES CXX C)
set(CMAKE_CXX_STANDARD 17)
set(CRE_SOURCE "$ENGINE/crengine")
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
target_compile_options(cre PUBLIC -include "$PROBE_CONFIG")
target_compile_options(cre PRIVATE -w)
target_compile_definitions(cre PRIVATE XXH_INLINE_ALL=1)
target_include_directories(cre PRIVATE "\${CRE_SOURCE}/src")
target_include_directories(cre PUBLIC "\${CRE_SOURCE}/include" \${XXHASH_INCLUDE} \${HARFBUZZ_INCLUDE} \${UTF8PROC_INCLUDE} \${ZSTD_INCLUDE})
target_link_libraries(cre PUBLIC Freetype::Freetype PNG::PNG JPEG::JPEG ZLIB::ZLIB \${harfbuzz_LIBRARY} \${utf8proc_LIBRARY} \${zstd_LIBRARY} \${CMAKE_DL_LIBS})
add_executable(probe "$SOURCE")
target_link_libraries(probe PRIVATE cre)
CMAKE
args=(); [ -n "${XXHASH_INCLUDE:-}" ] && args=(-DXXHASH_INCLUDE="$XXHASH_INCLUDE")
cmake -S "$OUT/project" -B "$OUT" -DCMAKE_BUILD_TYPE=Release ${args[@]+"${args[@]}"} > /dev/null
cmake --build "$OUT" -j "${JOBS:-4}" > "$OUT/build.log" 2>&1 || { tail -40 "$OUT/build.log"; exit 2; }
