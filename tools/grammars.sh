#!/usr/bin/env bash
# tools/grammars.sh
#
# Installs the tree-sitter grammars listed in tools/grammars.yml, or found in local grammar
# directories: builds each one into ~/.local/lib/libtree-sitter-<name>.so and copies its queries
# into ${XDG_DATA_HOME:-~/.local/share}/tree-sitter/queries/<name>/.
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

An argument containing a slash is a DIRECTORY: a grammar checkout with a tree-sitter.json, built
as it is on disk with the queries in its queries/ directory.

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

[[ $command == install || $command == list ]] || {
  usage >&2
  exit 1
}
[[ $command == install || ${#directories[@]} -eq 0 ]] || die "list takes entry names, not directories"

for tool in yq git cc c++ nm flock tar; do
  command -v "$tool" >/dev/null || die "$tool is required"
done
yq --version 2>&1 | grep -q mikefarah || die "yq must be mikefarah/yq v4 (https://github.com/mikefarah/yq)"
[[ -f $registry ]] || die "registry $registry not found"

# Registry -------------------------------------------------------------------------------------

declare -A url revision location generate queries requires
cli=$(yq -r '.cli // ""' "$registry")
abi=$(yq -r '.abi // ""' "$registry")
shared_url=$(yq -r '.queries.url // ""' "$registry")
shared_revision=$(yq -r '.queries.revision // ""' "$registry")
shared_path=$(yq -r '.queries.path // ""' "$registry")

all=()
while IFS='|' read -r name u r l g q d; do
  all+=("$name")
  url[$name]=$u
  revision[$name]=$r
  location[$name]=$l
  generate[$name]=$g
  queries[$name]=$q
  requires[$name]=$d
  [[ -z $u || -n $r ]] || die "$name has a url but no revision"
done < <(yq -r '.grammars | to_entries[] | [
  .key, .value.url // "", .value.revision // "", .value.location // "",
  (.value.generate // false), .value.queries // "", ((.value.requires // []) | join(","))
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
  if [[ $command == install ]]; then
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

# State: one file per grammar holding "<grammar revision> <query revision>".
wanted_state() {
  local name=$1 query_revision=${shared_revision:--}
  [[ -n ${queries[$name]} ]] && query_revision=${revision[$name]}
  printf '%s %s\n' "${revision[$name]:--}" "$query_revision"
}

installed_state() {
  local file=$state_dir/$1
  if [[ -f $file ]]; then cat "$file"; else printf '%s\n' '- -'; fi
}

current() {
  local name=$1
  [[ ! -v grammar_dir[$name] ]] || return 1
  [[ $(installed_state "$name") == "$(wanted_state "$name")" ]] || return 1
  [[ -z ${url[$name]} || -f $lib_dir/libtree-sitter-$name.so ]]
}

# list -----------------------------------------------------------------------------------------

if [[ $command == list ]]; then
  printf '%-24s %-12s %-12s %s\n' NAME REGISTRY INSTALLED STATUS
  for name in "${selected[@]}"; do
    read -r installed _ <<<"$(installed_state "$name")"
    if current "$name"; then
      status=current
    elif [[ $installed == - ]]; then
      status=missing
    else
      status=outdated
    fi
    printf '%-24s %-12.12s %-12.12s %s\n' "$name" "${revision[$name]:-queries}" "$installed" "$status"
  done
  exit 0
fi

# install --------------------------------------------------------------------------------------

work=$(mktemp -d "${TMPDIR:-/tmp}/grammars.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'kill $(jobs -p) 2>/dev/null; exit 130' INT TERM
mkdir -p "$lib_dir" "$query_dir" "$cache_dir/git" "$state_dir"

# Extracts repository *repo_url* at *rev* (a commit or tag) into directory *into*, keeping the
# fetched objects in a per-repository cache shared by all jobs.
extract() {
  local repo_url=$1 rev=$2 into=$3 paths=("${@:4}") git_dir
  git_dir=$cache_dir/git/$(printf '%s' "$repo_url" | sed 's|^[a-z]*://||; s|[^A-Za-z0-9._-]|_|g')
  (
    flock 9
    [[ -d $git_dir ]] || git init -q --bare "$git_dir"
    local commit=$rev
    if ! git --git-dir="$git_dir" cat-file -e "$rev^{commit}" 2>/dev/null; then
      if git --git-dir="$git_dir" fetch -q --depth 1 "$repo_url" "$rev"; then
        commit=FETCH_HEAD
      else
        git --git-dir="$git_dir" fetch -q "$repo_url" '+refs/heads/*:refs/heads/*' '+refs/tags/*:refs/tags/*'
      fi
    fi
    mkdir -p "$into"
    git --git-dir="$git_dir" archive --format=tar "$commit" -- "${paths[@]}" | tar -x -C "$into"
  ) 9>"$git_dir.lock"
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
  [[ -f $directory/src/parser.c ]] || die "$name: no src/parser.c"
  mkdir -p "$objects"
  for file in parser.c scanner.c; do
    [[ -f $directory/src/$file ]] || continue
    cc -c -O2 -fPIC -std=gnu11 -I"$directory/src" "$directory/src/$file" -o "$objects/$file.o"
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

build() {
  local name=$1 source=$work/src/$1 directory
  if [[ -v grammar_dir[$name] ]]; then
    compile "$name" "${grammar_dir[$name]}"
    [[ -z ${query_source[$name]:-} ]] || install_queries "$name" "${query_source[$name]}"
    # The library no longer matches a registry revision.
    rm -f "$state_dir/$name"
    return
  fi

  if [[ -n ${url[$name]} ]]; then
    extract "${url[$name]}" "${revision[$name]}" "$source"
    directory=$source/${location[$name]}
    [[ -d $directory ]] || die "$name: location ${location[$name]} not found"

    if [[ ${generate[$name]} == true ]]; then
      [[ -n $cli && -n $abi ]] || die "$name: registry needs cli and abi to generate parsers"
      local grammar=()
      [[ -f $directory/src/grammar.json ]] && grammar=(src/grammar.json)
      (cd "$directory" && npx --yes "tree-sitter-cli@$cli" generate --abi "$abi" "${grammar[@]}")
    fi
    compile "$name" "$directory"
  fi

  if [[ -n ${queries[$name]} ]]; then
    [[ -d $source/${queries[$name]} ]] || die "$name: queries ${queries[$name]} not found"
    install_queries "$name" "$source/${queries[$name]}"
  elif [[ -d $work/shared/$shared_path/$name ]]; then
    install_queries "$name" "$work/shared/$shared_path/$name"
  fi

  wanted_state "$name" >"$state_dir/$name"
}

pending=()
for name in "${selected[@]}"; do
  if $force || ! current "$name"; then pending+=("$name"); fi
done
printf '%d of %d grammars to install\n' "${#pending[@]}" "${#selected[@]}"
((${#pending[@]})) || exit 0

from_registry=false
for name in "${pending[@]}"; do
  [[ -v grammar_dir[$name] ]] || from_registry=true
done
if $from_registry && [[ -n $shared_url ]]; then
  extract "$shared_url" "$shared_revision" "$work/shared" "$shared_path"
fi

mkdir -p "$work/log"
for name in "${pending[@]}"; do
  while (($(jobs -rp | wc -l) >= parallel)); do wait -n || true; done
  (
    set +e
    # A subshell tested by if or || ignores errexit, so its status is read afterwards.
    (set -e; build "$name") >"$work/log/$name" 2>&1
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

failed=()
for name in "${pending[@]}"; do
  [[ -f $work/log/$name.failed ]] && failed+=("$name")
done
printf '%d installed, %d failed\n' $((${#pending[@]} - ${#failed[@]})) "${#failed[@]}"
for name in "${failed[@]}"; do
  printf '\n== %s\n' "$name"
  tail -n 15 "$work/log/$name"
done
((${#failed[@]} == 0))
