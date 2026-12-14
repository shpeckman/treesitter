#!/usr/bin/env bash
# tools/grammars.sh
#
# Installs the tree-sitter grammars listed in tools/grammars.yml (including those kept in the
# shard's languages/ directory), or found in local grammar directories: builds each one into
# ~/.local/lib/libtree-sitter-<name>.so and copies its queries from the shard's
# languages/<name>/queries/ into ${XDG_DATA_HOME:-~/.local/share}/tree-sitter/queries/<name>/.
# Also caches grammar sources and regenerates languages/*/queries/ from the query sources.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: tools/grammars.sh [OPTIONS] COMMAND [NAME|DIRECTORY...]

Commands:
  install [NAME|DIRECTORY...]  Build and install grammars and their queries: every registry
                               entry when no argument is given, otherwise the named entries with
                               the entries they require, and the grammars of each DIRECTORY
  list [NAME...]               Show the registry revision, installed revision and status of
                               registry entries
  fetch [NAME...]              Download the sources of every entry, or of the named entries with
                               the entries they require, into the cache without building them
  sync                         Regenerate every languages/<name>/queries/ directory next to the
                               registry's directory from the shared queries, the entries' own
                               query directories, the grammars' tags.scm files, the hand-kept
                               languages/<name>/custom/ files (file by file) and the shared tags
                               for languages still without one

An entry with local: true is a grammar kept in languages/<name>/ next to the registry's directory:
built from its src/ (regenerated first with generate: true), its queries taken from its custom/
directory only, and rebuilt when its grammar.js or src/ changes.

An argument containing a slash is a DIRECTORY: a grammar checkout with a tree-sitter.json, built
as it is on disk with the queries in its queries/ directory.

Installed queries edited by hand are listed as modified and kept by install until -f is given.

Options:
  -j, --jobs N         Build N grammars in parallel (default: number of CPUs, at most one
                       per 3 GiB of available memory)
  -f, --force          Rebuild grammars that are already current
  -r, --registry FILE  Registry to read (default: grammars.yml next to this script)
  -h, --help           Show this help
USAGE
}

die() {
  printf 'grammars.sh: %s\n' "$*" >&2
  exit 1
}

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
registry=$script_dir/grammars.yml
# A large parser.c needs up to 3 GiB to compile, so the default stays within available memory.
parallel=$(awk -v cpus="$(nproc)" '/^MemAvailable:/ {
  jobs = int($2 / (3 * 1024 * 1024)); print (jobs < 1 ? 1 : jobs > cpus ? cpus : jobs)
}' /proc/meminfo)
force=false
command=

languages_dir=
lib_dir=$HOME/.local/lib
query_dir=${XDG_DATA_HOME:-$HOME/.local/share}/tree-sitter/queries
cache_dir=${XDG_CACHE_HOME:-$HOME/.cache}/treesitter
state_dir=${XDG_STATE_HOME:-$HOME/.local/state}/treesitter

names=()
directories=()
while (($#)); do
  case $1 in
  -j | --jobs)
    [[ ${2:-} =~ ^[1-9][0-9]*$ ]] || die "$1 needs a positive number"
    parallel=$2
    shift 2
    ;;
  -f | --force)
    force=true
    shift
    ;;
  -r | --registry)
    [[ -n ${2:-} ]] || die "$1 needs a file"
    registry=$2
    shift 2
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  -*) die "unknown option $1 (see --help)" ;;
  *)
    if [[ -z $command ]]; then
      command=$1
    elif [[ $1 == */* ]]; then
      directories+=("$1")
    else
      names+=("$1")
    fi
    shift
    ;;
  esac
done

[[ $command =~ ^(install|list|fetch|sync)$ ]] || {
  usage >&2
  exit 1
}
[[ $command == install || ${#directories[@]} -eq 0 ]] || die "$command takes entry names, not directories"
[[ $command != sync || ${#names[@]} -eq 0 ]] || die "sync takes no arguments"

for tool in yq git cc c++ nm flock tar sha1sum; do
  command -v "$tool" >/dev/null || die "$tool is required"
done
yq --version 2>&1 | grep -q mikefarah || die "yq must be mikefarah/yq v4 (https://github.com/mikefarah/yq)"
[[ -f $registry ]] || die "registry $registry not found"
registry_dir=$(cd "$(dirname "$registry")" && pwd)
languages_dir=$(dirname "$registry_dir")/languages

# Registry -------------------------------------------------------------------------------------

declare -A url revision location generate queries requires in_shard
cli=$(yq -r '.cli // ""' "$registry")
abi=$(yq -r '.abi // ""' "$registry")
shared_url=$(yq -r '.queries.url // ""' "$registry")
shared_revision=$(yq -r '.queries.revision // ""' "$registry")
shared_path=$(yq -r '.queries.path // ""' "$registry")
tags_url=$(yq -r '.tags.url // ""' "$registry")
tags_revision=$(yq -r '.tags.revision // ""' "$registry")
tags_path=$(yq -r '.tags.path // ""' "$registry")

all=()
while IFS='|' read -r name u r l g q d o; do
  all+=("$name")
  url[$name]=$u
  revision[$name]=$r
  location[$name]=$l
  generate[$name]=$g
  queries[$name]=$q
  requires[$name]=$d
  in_shard[$name]=$o
  [[ -z $u || -n $r ]] || die "$name has a url but no revision"
  if [[ $o == true ]]; then
    [[ -z $u ]] || die "$name is local and has a url"
    [[ -d $languages_dir/$name ]] || die "$name is local but $languages_dir/$name does not exist"
  fi
done < <(yq -r '.grammars | to_entries[] | [
  .key, .value.url // "", .value.revision // "", .value.location // "",
  (.value.generate // false), .value.queries // "", ((.value.requires // []) | join(",")),
  (.value.local // false)
] | join("|")' "$registry")

# Names to work on: the given ones (with what they require, when installing) and the grammars
# of the given directories, or every registry entry.
declare -A chosen grammar_dir query_source
selected=()
choose() {
  local name=$1 dependency
  local -a dependencies
  [[ -v url[$name] ]] || die "$name is not in $registry"
  [[ -v chosen[$name] ]] && return
  chosen[$name]=1
  selected+=("$name")
  if [[ $command == install || $command == fetch ]]; then
    IFS=',' read -ra dependencies <<<"${requires[$name]}"
    for dependency in "${dependencies[@]}"; do choose "$dependency"; done
  fi
}
if ((${#names[@]} + ${#directories[@]})); then
  for name in "${names[@]}"; do choose "$name"; done
else
  selected=("${all[@]}")
fi

# A grammar directory overrides a registry entry of the same name for this run.
for given in "${directories[@]}"; do
  [[ -d $given ]] || die "$given is not a directory"
  root=$(cd "$given" && pwd)
  [[ -f $root/tree-sitter.json ]] || die "$given has no tree-sitter.json"
  found=false
  while IFS='|' read -r name location; do
    [[ -n $name ]] || continue
    found=true
    grammar_dir[$name]=$root/$location
    if [[ -d $root/$location/queries ]]; then
      query_source[$name]=$root/$location/queries
    elif [[ -d $root/queries ]]; then
      query_source[$name]=$root/queries
    fi
    if [[ ! -v chosen[$name] ]]; then
      chosen[$name]=1
      selected+=("$name")
    fi
  done < <(yq -p json -o json -r '.grammars[] | [.name, .path // "."] | join("|")' "$root/tree-sitter.json")
  $found || die "$given/tree-sitter.json lists no grammars"
done

# Prints a digest of the .scm files in *directory*, or - when it holds none.
digest() {
  local directory=$1
  if compgen -G "$directory/*.scm" >/dev/null; then
    (cd "$directory" && sha1sum -- *.scm) | sha1sum | cut -c1-12
  else
    printf '%s\n' -
  fi
}

# Prints the revision of entry *name*: the registry's, a digest of grammar.js and src/ for a local
# grammar, or - for queries only.
grammar_revision() {
  local name=$1
  if [[ ${in_shard[$name]} == true ]]; then
    (cd "$languages_dir/$name" && find grammar.js src -type f -print0 2>/dev/null | sort -z | xargs -0 sha1sum) |
      sha1sum | cut -c1-12
  else
    printf '%s\n' "${revision[$name]:--}"
  fi
}

# State: one file per grammar holding "<grammar revision> <digest of the installed queries>".
wanted_state() {
  printf '%s %s\n' "$(grammar_revision "$1")" "$(digest "$languages_dir/$1/queries")"
}

installed_state() {
  local file=$state_dir/$1
  if [[ -f $file ]]; then cat "$file"; else printf '%s\n' '- -'; fi
}

current() {
  local name=$1
  [[ ! -v grammar_dir[$name] ]] || return 1
  [[ $(installed_state "$name") == "$(wanted_state "$name")" ]] || return 1
  [[ -z ${url[$name]} && ${in_shard[$name]} != true || -f $lib_dir/libtree-sitter-$name.so ]]
}

# list -----------------------------------------------------------------------------------------

if [[ $command == list ]]; then
  printf '%-24s %-12s %-12s %s\n' NAME REGISTRY INSTALLED STATUS
  for name in "${selected[@]}"; do
    read -r installed installed_queries <<<"$(installed_state "$name")"
    if current "$name"; then
      status=current
      [[ $(digest "$query_dir/$name") == "$installed_queries" ]] || status=modified
    elif [[ $installed == - ]]; then
      status=missing
    else
      status=outdated
    fi
    if [[ ${in_shard[$name]} == true ]]; then
      registered=local:$(grammar_revision "$name")
    else
      registered=${revision[$name]:-queries}
    fi
    printf '%-24s %-12.12s %-12.12s %s\n' "$name" "$registered" "$installed" "$status"
  done
  exit 0
fi

# fetch, sync and install ----------------------------------------------------------------------

work=$(mktemp -d "${TMPDIR:-/tmp}/grammars.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'kill $(jobs -p) 2>/dev/null; exit 130' INT TERM
mkdir -p "$lib_dir" "$query_dir" "$cache_dir/git" "$state_dir"

# Makes the per-repository cache of *repo_url* hold *rev* (a commit or tag) under refs/pins/,
# so later runs need no network, and prints the cache directory.
cache() {
  local repo_url=$1 rev=$2 git_dir
  git_dir=$cache_dir/git/$(printf '%s' "$repo_url" | sed 's|^[a-z]*://||; s|[^A-Za-z0-9._-]|_|g')
  (
    flock 9
    [[ -d $git_dir ]] || git init -q --bare "$git_dir"
    git --git-dir="$git_dir" rev-parse -q --verify "refs/pins/$rev^{commit}" >/dev/null && exit 0
    if git --git-dir="$git_dir" fetch -q --depth 1 "$repo_url" "$rev"; then
      git --git-dir="$git_dir" update-ref "refs/pins/$rev" FETCH_HEAD
    else
      git --git-dir="$git_dir" fetch -q "$repo_url" '+refs/heads/*:refs/heads/*' '+refs/tags/*:refs/tags/*'
      git --git-dir="$git_dir" update-ref "refs/pins/$rev" "$(git --git-dir="$git_dir" rev-parse --verify "$rev^{commit}")"
    fi
  ) 9>"$git_dir.lock" >&2
  printf '%s\n' "$git_dir"
}

# Extracts repository *repo_url* at *rev* into directory *into*, limited to *paths* when given.
extract() {
  local repo_url=$1 rev=$2 into=$3 paths=("${@:4}") git_dir
  git_dir=$(cache "$repo_url" "$rev")
  mkdir -p "$into"
  git --git-dir="$git_dir" archive --format=tar "refs/pins/$rev" -- "${paths[@]}" | tar -x -C "$into"
}

# Replaces the installed queries of *name* with the .scm files in *from*.
install_queries() {
  local name=$1 from=$2 staging=$query_dir/.$1.$$
  rm -rf "$staging"
  mkdir -p "$staging"
  find "$from" -maxdepth 1 -name '*.scm' -exec cp {} "$staging" \;
  rm -rf "${query_dir:?}/$name"
  mv "$staging" "$query_dir/$name"
}

# Compiles the grammar *name* in *directory* (holding src/parser.c) and installs its library. The
# objects go to the work directory, so *directory* stays unchanged.
compile() {
  local name=$1 directory=$2 objects=$work/obj/$1 linker=cc file
  local -a built=()
  # ccache would preprocess parser.c (over 100 MB for some grammars) into a temporary file many
  # times its size, so it is bypassed.
  local -x CCACHE_DISABLE=1
  [[ -f $directory/src/parser.c ]] || die "$name: no src/parser.c"
  mkdir -p "$objects"
  for file in parser.c scanner.c; do
    [[ -f $directory/src/$file ]] || continue
    cc -c -O2 -fPIC -std=gnu11 -Wno-error=implicit-function-declaration -I"$directory/src" "$directory/src/$file" -o "$objects/$file.o"
    built+=("$objects/$file.o")
  done
  if [[ -f $directory/src/scanner.cc ]]; then
    c++ -c -O2 -fPIC -I"$directory/src" "$directory/src/scanner.cc" -o "$objects/scanner.cc.o"
    built+=("$objects/scanner.cc.o")
    linker=c++
  fi
  "$linker" -shared "${built[@]}" -o "$objects/grammar.so"
  grep -qw "tree_sitter_$name" <(nm -D --defined-only "$objects/grammar.so") ||
    die "$name: library does not define tree_sitter_$name"

  install -m 755 "$objects/grammar.so" "$lib_dir/.libtree-sitter-$name.so.$$"
  mv -f "$lib_dir/.libtree-sitter-$name.so.$$" "$lib_dir/libtree-sitter-$name.so"
}

# Installs, in the current directory, the tree-sitter-* packages that grammar.js requires (such as
# a grammar it extends), at the versions in package.json, without running their install scripts.
install_requires() {
  local package version
  local -a packages=()
  [[ -f grammar.js ]] || return 0
  for package in $(grep -oE "require\(['\"]tree-sitter-[A-Za-z0-9_-]+" grammar.js | sed -E "s/.*['\"]//" | sort -u); do
    version=
    [[ -f package.json ]] && version=$(yq -p json -r ".dependencies[\"$package\"] // .devDependencies[\"$package\"] // \"\"" package.json)
    packages+=("$package${version:+@$version}")
  done
  ((${#packages[@]} == 0)) ||
    npm install --no-save --no-package-lock --ignore-scripts --no-audit --no-fund "${packages[@]}" >&2
}

build() {
  local name=$1 source=$work/src/$1 directory
  if [[ -v grammar_dir[$name] ]]; then
    compile "$name" "${grammar_dir[$name]}"
    [[ -z ${query_source[$name]:-} ]] || install_queries "$name" "${query_source[$name]}"
    # The library no longer matches a registry revision.
    rm -f "$state_dir/$name"
    return
  fi

  if [[ ${in_shard[$name]} == true ]]; then
    # Copied, so generating leaves the shard unchanged.
    mkdir -p "$source"
    cp -r "$languages_dir/$name/." "$source"
    directory=$source
  elif [[ -n ${url[$name]} ]]; then
    extract "${url[$name]}" "${revision[$name]}" "$source"
    directory=$source/${location[$name]}
    [[ -d $directory ]] || die "$name: location ${location[$name]} not found"
  fi

  if [[ -n ${directory:-} ]]; then
    if [[ ${generate[$name]} == true ]]; then
      [[ -n $cli && -n $abi ]] || die "$name: registry needs cli and abi to generate parsers"
      local grammar=()
      # A local grammar's grammar.js is the source; elsewhere grammar.json is when committed.
      [[ ${in_shard[$name]} == true || ! -f $directory/src/grammar.json ]] || grammar=(src/grammar.json)
      (cd "$directory" && install_requires && npx --yes "tree-sitter-cli@$cli" generate --abi "$abi" "${grammar[@]}")
    fi
    compile "$name" "$directory"
  fi

  [[ ! -d $languages_dir/$name/queries ]] || install_queries "$name" "$languages_dir/$name/queries"
  wanted_state "$name" >"$state_dir/$name"
}

# Downloads the source of entry *name* into the cache.
fetch() {
  local name=$1
  [[ -z ${url[$name]} ]] || cache "${url[$name]}" "${revision[$name]}" >/dev/null
}

# Writes the upstream queries of entry *name* into $work/queries/<name>: the entry's own query
# directory when it names one, and the grammar's tags.scm when the shared queries have none. A local
# grammar drops the shared ones, which target other node types; its custom/ files come later.
gather() {
  local name=$1 out=$work/queries/$1 git_dir path pin
  if [[ ${in_shard[$name]} == true ]]; then
    rm -rf "$out"
    return 0
  fi
  [[ -n ${url[$name]} ]] || return 0
  git_dir=$(cache "${url[$name]}" "${revision[$name]}")
  pin=refs/pins/${revision[$name]}
  if [[ -n ${queries[$name]} ]]; then
    rm -rf "$out"
    extract "${url[$name]}" "${revision[$name]}" "$work/entry/$name" "${queries[$name]}"
    mkdir -p "$out"
    find "$work/entry/$name/${queries[$name]}" -maxdepth 1 -name '*.scm' -exec cp {} "$out" \;
    rm -rf "$work/entry/$name"
  fi
  [[ ! -f $out/tags.scm ]] || return 0
  for path in ${location[$name]:+${location[$name]}/}queries/tags.scm queries/tags.scm; do
    if git --git-dir="$git_dir" cat-file -e "$pin:$path" 2>/dev/null; then
      mkdir -p "$out"
      git --git-dir="$git_dir" cat-file -p "$pin:$path" >"$out/tags.scm"
      return 0
    fi
  done
}

# Copies the shared tags.scm of each language whose queries have none yet; its directory name has
# dashes and dots in place of underscores. A file inheriting from a language without tags.scm is
# skipped, as is a language listed in the registry's tags.exclude.
shared_tags() {
  local file language parent
  local -a added=() excluded
  mapfile -t excluded < <(yq -r '.tags.exclude // [] | .[]' "$registry")
  extract "$tags_url" "$tags_revision" "$work/tags" "$tags_path"
  for file in "$work/tags/$tags_path"/*/tags.scm; do
    language=$(basename "$(dirname "$file")")
    language=${language//[-.]/_}
    [[ -d $work/queries/$language && ! -f $work/queries/$language/tags.scm ]] || continue
    [[ " ${excluded[*]} " != *" $language "* ]] || continue
    [[ ${in_shard[$language]:-} != true ]] || continue
    cp "$file" "$work/queries/$language/tags.scm"
    added+=("$language")
  done
  for language in "${added[@]}"; do
    for parent in $(sed -n 's/^; *inherits: *//p' "$work/queries/$language/tags.scm" | tr ',' ' '); do
      [[ -f $work/queries/$parent/tags.scm ]] || rm "$work/queries/$language/tags.scm"
      [[ -f $work/queries/$language/tags.scm ]] || break
    done
  done
}

# Runs *action* on each of *names* in parallel jobs, reports each result and the totals with
# *verb*, and prints the end of each failed job's log. Returns 1 when a job failed.
run() {
  local action=$1 verb=$2 name status
  local -a names=("${@:3}") failed=()
  mkdir -p "$work/log"
  for name in "${names[@]}"; do
    while (($(jobs -rp | wc -l) >= parallel)); do wait -n || true; done
    (
      set +e
      # A subshell tested by if or || ignores errexit, so its status is read afterwards.
      (set -e; "$action" "$name") >"$work/log/$name" 2>&1
      status=$?
      rm -rf "$work/src/$name" "$work/obj/$name"
      if ((status == 0)); then
        printf 'ok      %s\n' "$name"
      else
        printf 'FAILED  %s\n' "$name"
        touch "$work/log/$name.failed"
      fi
    ) &
  done
  wait
  for name in "${names[@]}"; do
    [[ -f $work/log/$name.failed ]] && failed+=("$name")
  done
  printf '%d %s, %d failed\n' $((${#names[@]} - ${#failed[@]})) "$verb" "${#failed[@]}"
  for name in "${failed[@]}"; do
    printf '\n== %s\n' "$name"
    tail -n 15 "$work/log/$name"
  done
  ((${#failed[@]} == 0))
}

case $command in
fetch)
  if ((${#names[@]} == 0)); then
    [[ -z $shared_url ]] || cache "$shared_url" "$shared_revision" >/dev/null
    [[ -z $tags_url ]] || cache "$tags_url" "$tags_revision" >/dev/null
  fi
  run fetch fetched "${selected[@]}"
  ;;
sync)
  mkdir -p "$work/queries"
  if [[ -n $shared_url ]]; then
    extract "$shared_url" "$shared_revision" "$work/shared" "$shared_path"
    cp -r "$work/shared/$shared_path/." "$work/queries/"
  fi
  status=0
  run gather synced "${selected[@]}" || status=1
  for directory in "$languages_dir"/*/custom/; do
    [[ -d $directory ]] || continue
    name=$(basename "$(dirname "$directory")")
    mkdir -p "$work/queries/$name"
    find "$directory" -maxdepth 1 -name '*.scm' -exec cp {} "$work/queries/$name" \;
  done
  [[ -z $tags_url ]] || shared_tags
  ((status == 0)) || die "languages/*/queries/ left unchanged"
  rm -rf "$languages_dir"/*/queries
  for directory in "$work/queries"/*/; do
    name=$(basename "$directory")
    mkdir -p "$languages_dir/$name"
    cp -r "$directory" "$languages_dir/$name/queries"
  done
  # A language left with nothing has no queries upstream nor a grammar or files of its own.
  find "$languages_dir" -mindepth 1 -maxdepth 1 -type d -empty -delete
  printf 'wrote %s/*/queries\n' "$languages_dir"
  ;;
install)
  pending=()
  for name in "${selected[@]}"; do
    if $force || ! current "$name"; then pending+=("$name"); fi
  done
  printf '%d of %d grammars to install\n' "${#pending[@]}" "${#selected[@]}"
  ((${#pending[@]})) || exit 0
  run build installed "${pending[@]}"
  ;;
esac
