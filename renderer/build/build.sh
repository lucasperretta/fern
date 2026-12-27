#!/bin/sh
set -eu
if [ "$#" -ne 3 ] && [ "$#" -ne 4 ]; then echo 'Usage: build.sh EMPTY_PRIVATE_WORKDIR PAGINATION.patch GLYPH_ALIGNMENT.patch [PAGINATION_FIXES.patch]' >&2; exit 2; fi
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
workdir=$1
mkdir -p "$workdir"
workdir=$(CDPATH= cd -- "$workdir" && pwd)
patchfile=$(CDPATH= cd -- "$(dirname -- "$2")" && pwd)/$(basename -- "$2")
alignment=$(CDPATH= cd -- "$(dirname -- "$3")" && pwd)/$(basename -- "$3")
# The optional third patch applies on top of the pagination patch, to the candidate only.
fixes=
if [ "$#" -eq 4 ]; then fixes=$(CDPATH= cd -- "$(dirname -- "$4")" && pwd)/$(basename -- "$4"); fi
for f in prepare_cross.py fetch_pins.py abi.py kobo-cxx; do cp "$script_dir/$f" "$workdir/$f"; done
chmod +x "$workdir/kobo-cxx"
cd "$workdir"
KOBO_LLVM_BIN=${KOBO_LLVM_BIN:-"$HOME/Library/Android/sdk/ndk/27.0.12077973/toolchains/llvm/prebuilt/darwin-x86_64/bin"};export KOBO_LLVM_BIN
[ -x "$KOBO_LLVM_BIN/clang++" ] || { echo 'Set KOBO_LLVM_BIN to Mac LLVM with lld and the ARM target.' >&2; exit 2; }
get_verified() {
  if [ ! -f "$2" ]; then curl -fsSL --retry 2 "$1" -o "$2"; fi
  printf '%s  %s\n' "$3" "$2" | shasum -a 256 -c -
}
checkout_pin() {
  if [ ! -d "$2/.git" ]; then git init -q "$2"; git -C "$2" fetch -q --depth 1 "$1" "$3"; git -C "$2" checkout -q --detach FETCH_HEAD; fi
  [ "$(git -C "$2" rev-parse HEAD)" = "$3" ] || { echo "Wrong $2 pin" >&2; exit 2; }
}
get_verified https://github.com/koreader/koxtoolchain/releases/download/2025.05/kobov5.tar.gz kobov5.tar.gz ed56084a52db9ad70ccd7a243eb901916d766bffd01b07ca0d76278b7e8477a2
get_verified https://github.com/koreader/koreader/releases/download/v2026.07.1/koreader-kobov5-v2026.07.1.zip release.zip b20ec657a4abe745994590b7b1233c692909b8f4b4160643a4bd453622aba1e6
mkdir -p stock release
[ -d stock/x-tools ] || tar -xzf kobov5.tar.gz -C stock
[ -f release/koreader/git-rev ] || unzip -qo release.zip -d release
checkout_pin https://github.com/koreader/koreader-base.git base 6e4bc81af4e04f78d81677a323a780a71b29702a
checkout_pin https://github.com/koreader/crengine.git crengine-stock b32a88ffbbf505cf2ea5208c1a49002d70d3609f
if [ -n "$(git -C crengine-stock status --porcelain)" ]; then echo 'Clean pinned stock crengine tree required.' >&2; exit 2; fi
# Reusing a completed work directory is safe only if it contains exactly the requested patches.
# The fixes patch changes files the pagination patch also changes, so the expected change is the
# patches applied in order to a scratch index, not their concatenation.
for variant in aligned-stock aligned-candidate; do
  tree="crengine-$variant"
  set -- "$alignment"
  if [ "$variant" = aligned-candidate ]; then set -- "$@" "$patchfile"; [ -z "$fixes" ] || set -- "$@" "$fixes"; fi
  if [ ! -d "$tree" ]; then
    git clone -q --local crengine-stock "$tree"
    for p in "$@"; do git -C "$tree" apply "$p"; done
  fi
  index="$workdir/$tree.expected-index"
  rm -f "$index"
  GIT_INDEX_FILE="$index" git -C "$tree" read-tree HEAD
  for p in "$@"; do GIT_INDEX_FILE="$index" git -C "$tree" apply --cached "$p"; done
  expected=$(GIT_INDEX_FILE="$index" git -C "$tree" diff --cached HEAD | git patch-id --stable | awk '{print $1}')
  rm -f "$index"
  actual=$(git -C "$tree" diff HEAD | git patch-id --stable | awk '{print $1}')
  [ "$expected" = "$actual" ] || { echo "$tree differs from the requested source patches" >&2; exit 2; }
done
# KOReader's own cre.cpp takes the color conversion patch, in a copy beside it and for the candidate
# only. Another source, or another result, stops the build.
verify() { printf '%s  %s\n' "$1" "$2" | shasum -a 256 -c -; }
verify 904cc845346883de39cf9ff2836b300d50a6a6800a5ae3afb29225e00b9a2a42 base/cre.cpp
cp base/cre.cpp base/cre-aligned-stock.cpp
patch -s -o base/cre-aligned-candidate.cpp base/cre.cpp "$script_dir/color-conversion.patch"
verify e00cdf8c39a046a58d9eb0c0adc770d8464b97a0048ef1be7cf2d5dc46edb3aa base/cre-aligned-candidate.cpp
python3 fetch_pins.py
for v in aligned-stock aligned-candidate; do
  python3 prepare_cross.py "$workdir/crengine-$v" "$v"
  cmake --build "build-$v" -j 8
  mkdir -p "dist/$v"
  "$KOBO_LLVM_BIN/llvm-strip" --strip-unneeded -o "dist/$v/libkoreader-cre.so" "build-$v/libkoreader-cre.so"
done
python3 abi.py dist/aligned-stock/libkoreader-cre.so dist/aligned-candidate/libkoreader-cre.so
shasum -a 256 "$patchfile" "$alignment" ${fixes:+"$fixes"} "$script_dir/color-conversion.patch" dist/*/libkoreader-cre.so
