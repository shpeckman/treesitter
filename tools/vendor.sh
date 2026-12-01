#!/usr/bin/env bash
# Copies the Tree-sitter runtime sources this shard compiles into ext/tree-sitter.
#
#   tools/vendor.sh TAG   # e.g. v0.25.2
#
# Takes lib/src (without the wasm runtime), lib/include and the licenses from the tagged release, replaces
# ext/tree-sitter with them and records TAG in ext/tree-sitter/VERSION. The files are copied unchanged.
set -euo pipefail

(($# == 1)) || { echo "usage: $0 TAG" >&2; exit 2; }
tag=$1
root=$(cd "$(dirname "$0")/.." && pwd)
target=$root/ext/tree-sitter
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Paths relative to the checkout's lib/ directory; globs pick up files a new release adds.
files=(
  include/tree_sitter/api.h
  'src/*.c'
  'src/*.h'
  src/portable/endian.h
  src/unicode/LICENSE
  'src/unicode/*.h'
)

git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$tag" https://github.com/tree-sitter/tree-sitter.git "$work/tree-sitter"
rm -rf "$target"
mkdir -p "$target"
cp "$work/tree-sitter/LICENSE" "$target/LICENSE"
(
  cd "$work/tree-sitter/lib"
  for pattern in "${files[@]}"; do
    for file in $pattern; do
      [[ -f $file ]] || { echo "missing lib/$file in $tag" >&2; exit 1; }
      mkdir -p "$target/$(dirname "$file")"
      cp "$file" "$target/$file"
    done
  done
)
printf '%s\n' "$tag" >"$target/VERSION"
echo "vendored tree-sitter $tag into ext/tree-sitter"
