#!/bin/sh
# Compiles the vendored Tree-sitter runtime (ext/tree-sitter/src/lib.c) into one object when it is missing or older
# than its sources, and prints the object's path for the linker. Runs at link time through `LibTreeSitter`'s
# `@[Link]`; set CC to choose the compiler. Uses the compiler flags of the upstream Makefile.
set -eu

ext=$(cd "$(dirname "$0")" && pwd)
source=$ext/tree-sitter
object=$ext/tree-sitter.o

if [ ! -f "$object" ] || [ -n "$(find "$source" -type f -newer "$object" | head -n 1)" ]; then
  temporary=$object.$$
  trap 'rm -f "$temporary"' EXIT
  ${CC:-cc} -c -O3 -std=c11 -fPIC -fvisibility=hidden -D_POSIX_C_SOURCE=200112L -D_DEFAULT_SOURCE \
    -I"$source/src" -I"$source/include" "$source/src/lib.c" -o "$temporary" >&2
  mv -f "$temporary" "$object"
fi

printf '%s\n' "$object"
