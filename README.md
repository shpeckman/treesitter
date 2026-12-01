# treesitter

Crystal bindings to the [Tree-sitter](https://tree-sitter.github.io) C library: grammars loaded from shared libraries at run time, incremental parsing from a string or a chunked reader, syntax nodes, and queries with the common predicates.

## Requirements

- Crystal 1.21 or newer
- libtree-sitter 0.25 or newer, found through `pkg-config` (Fedora: `tree-sitter-devel`; or build it from [the repository](https://github.com/tree-sitter/tree-sitter) with `make && sudo make install`)
- Grammars as shared libraries, for example built by `tools/grammars.sh` (see [Grammar registry](#grammar-registry)), installed by nvim-treesitter, or built with `tree-sitter build`

## Installation

```yaml
dependencies:
  treesitter:
    github: shpeckman/treesitter
```

```crystal
require "treesitter"
```

## Usage

```crystal
json   = TreeSitter::Language.load("/usr/lib64/libtree-sitter-json.so", "json")
parser = TreeSitter::Parser.new(json)
text   = %({"a": [1, 2]})
tree   = parser.parse(text)

root = tree.root
root.type                                  # => "document"
pair = root.named_child(0).not_nil!.named_child(0).not_nil!
pair.field("key").not_nil!.range           # => 1...4
pair.field("value").not_nil!.start_point   # => TreeSitter::Point.new(0, 6)
```

### Languages

`Language.load(name)` finds and loads a grammar from `Language.directories`. Lookup checks each directory in order for `libtree-sitter-<name>.so` and `<name>.so`; `Language.find(name)` returns the matching path or `nil`. The default directories are `~/.local/lib`, `/usr/local/lib`, `/usr/local/lib64`, `/usr/lib`, and `/usr/lib64`. Replace, append to, or prepend to the array to configure lookup:

```crystal
TreeSitter::Language.directories.unshift("/opt/tree-sitter")
json = TreeSitter::Language.load("json")
```

`Language.load(name)` raises `TreeSitter::Error` when no library is found. `Language.load(path, name, symbol = "tree_sitter_<name>")` opens an explicit grammar library and calls its entry function; dashes in the name become underscores in the default symbol. Both forms raise `TreeSitter::Error` when the library or symbol is missing, or when the grammar's ABI is outside `Language::MIN_ABI..Language::MAX_ABI` (13 to 15). A grammar linked into the program can be wrapped directly: `Language.new(tree_sitter_json(), "json")`. Loaded libraries stay open for the life of the process.

### Parsing

| Call                                                                        | Parses                                                                                                                                                                                                            |
|-----------------------------------------------------------------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `parse(text, old_tree = nil)`                                               | A string                                                                                                                                                                                                          |
| `parse(old_tree = nil) { \|byte, point\| bytes }`                           | Text read in chunks: the block gets a byte offset and its `Point` and returns the bytes from there, of any length, and an empty slice at the end. Text kept as lines can answer by `point.row` and `point.column` |
| `parse(old_tree, cancel: ->(byte : Int32) { … }) { \|byte, point\| bytes }` | Chunks as above, asking `cancel` with the byte reached as it goes; returns `nil` once it answers `true` (a time budget, a newer edit), and the next parse starts over                                             |
| `parse(text, old_tree = nil, timeout: 50.milliseconds)`                     | A string within a time budget; returns `nil` once it runs out, so a grammar whose error recovery explodes on some input cannot take unbounded time or memory                                                      |

A chunk must stay unchanged until the next call; the parser keeps the last one alive. Raises `Error` when the parse does not finish.

To reparse after a change, describe it with `Tree#edit` and pass the old tree:

```crystal
tree = parser.parse("[1, 2]")
tree.edit(TreeSitter::Edit.new(start_byte: 5, old_end_byte: 5, new_end_byte: 8,
  start_point: TreeSitter::Point.new(0, 5), old_end_point: TreeSitter::Point.new(0, 5),
  new_end_point: TreeSitter::Point.new(0, 8)))
tree = parser.parse("[1, 2, 3]", tree)
```

`new_tree.changed_regions(old_tree)` lists the `Region`s (bytes and points) whose syntax differs between the edited
old tree and the new one; text edited inside an unchanged structure is not among them.

`parser.included_regions = regions` limits the following parses to those regions of the text, in order and not
overlapping, for a language embedded in another one (a `<script>` in HTML, a fenced block in Markdown); an empty array
parses the whole text again. `Node#region` gives a node's region.

```crystal
parser.included_regions = [script.region]
inner = parser.parse(text)
```

Offsets are bytes into UTF-8 text. A `Point` is a zero-based row and a byte column. `Tree#copy` makes an independent copy, cheap to make, for use on another fiber.

### Nodes

`Node` is a value tied to its `Tree`, and it keeps the tree alive. Every navigation method returns `nil` where there is no node.

| Group    | Methods                                                                                                                                                                                                                                |
|----------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Identity | `type`, `named?`, `extra?`, `==`                                                                                                                                                                                                       |
| Position | `start_byte`, `end_byte`, `range`, `start_point`, `end_point`                                                                                                                                                                          |
| Errors   | `error?` (an `ERROR` node), `missing?` (inserted by recovery, zero width), `has_error?` (either one inside), `error_bytes` (bytes in `ERROR` nodes plus one per missing node)                                                          |
| Tree     | `parent`, `child(i)`, `child_count`, `named_child(i)`, `named_child_count`, `field(name)`, `field_name_for_child(i)` (`nil` outside a field), `first_named_child_for_byte(byte)` (the first named child containing *byte* or after it) |
| Siblings | `next_sibling`, `previous_sibling`, `next_named_sibling`, `previous_named_sibling`                                                                                                                                                     |
| Search   | `descendant(from, to)`, `named_descendant(from, to)`: the smallest node spanning a byte range, or a `Point` range when given two points                                                                                                |
| Walk     | `each_child`, `each_named_child`, `each_descendant`: the node and everything below it, each before its children                                                                                                                        |

### Queries

```crystal
query = TreeSitter::Query.new(json, <<-SCM)
  (pair key: (string) @key)
  ((string (string_content) @keyword) (#any-of? @keyword "if" "else"))
  SCM

query.each_capture(root, text) do |capture|
  capture.name             # "key"
  capture.node.range       # bytes
  capture.pattern          # index of the pattern that matched
end

query.each_match(root, text, 0...40) do |match|
  match["key"]             # first node captured as key
  match.nodes("key")       # every one, for quantified captures
end
```

`each_capture` yields captures in text order, which is what highlighting needs. `each_match` yields whole matches. Both take an optional range of bytes or of `Point`s (`Point.new(4, 0)...Point.new(9, 0)` for rows 4 to 8). `match_limit = n` caps the matches a run keeps in progress (`nil`, the default, uses the library's limit; below 1 raises `ArgumentError`); after a run, `exceeded_match_limit?` tells whether it dropped matches, so a highlighter can bound pathological queries. The text for predicates comes from a `TreeSitter::Source` (`text(from, to)`); passing a `String` wraps it in a `StringSource`. Text held elsewhere, such as a line buffer, includes `Source` so a query never builds the whole document.

A query the grammar rejects raises `QueryError`, which carries its `kind` (`Syntax`, `NodeType`, `Field`, `Capture`, `Structure`, `Language`) and byte `offset`.

### Predicates

| Predicate                              | Passes when the capture's text                              |
|----------------/home/spaceman------------------------|-------------------------------------------------------------|
| `#eq? @a "x"`, `#eq? @a @b`            | Equals the string, or the other capture's text              |
| `#match? @a "re"` (also `#vim-match?`) | Matches the regular expression (PCRE)                       |
| `#lua-match? @a "%u%w*"`               | Matches the Lua pattern, translated to a regular expression |
| `#any-of? @a "x" "y"`                  | Is one of the strings                                       |

Helix's node predicates test the captured nodes instead of their text:

| Predicate             | Passes when                              |
|-----------------------|------------------------------------------|
| `#kind-eq? @a "type"` | The node's type is the string            |
| `#same-line? @a @b`   | Both nodes start on the same row         |
| `#one-line? @a`       | The node starts and ends on the same row |

Each predicate has a `not-` form (`#not-eq?`, …). A capture missing from the match passes. Directives (`#set!`, `#make-range!`), unknown predicates and a `#match?` whose expression does not compile are skipped, so the match is reported as if they were absent.

`query.properties(pattern)` holds the `#set!` directives of a pattern as key → value (`""` when a key is set without
one): `(#set! injection.language "lua")` gives `{"injection.language" => "lua"}`. Read it with `match.pattern` or
`capture.pattern`.

### Grammars in Crystal

`grammars/crystal-doc` holds the Crystal documentation-comment grammar converted to Crystal, so no C compiler or shared library is needed. Require it and use its language like any other:

```crystal
require "treesitter/grammars/crystal-doc"

parser = TreeSitter::Parser.new(TreeSitter::Grammars::CrystalDoc.language)
tree = parser.parse("Returns the *name*.\n")
tree.root.type # => "document"
```

`TreeSitter::Grammars::CrystalDoc.language` builds the grammar on first call and returns the same `Language` afterwards. Parse trees match those of the C grammar node for node. Its specs check it against the expected trees of the grammar's corpus in `grammars/crystal-doc/test/corpus`.

The C source stays in the tree-sitter-crystal-doc repository. After the grammar changes there, copy its `test/corpus` into `grammars/crystal-doc/test/` and regenerate:

```sh
crystal run src/generate.cr -- --require ../../src/treesitter \
  path/to/tree-sitter-crystal-doc/src/parser.c grammars/crystal-doc/crystal-doc.cr
```

Convert another grammar from its generated `parser.c` (ABI 14 or 15, no external scanner) with:

```sh
crystal run src/generate.cr -- [--require PATH] [--module NAME] path/to/parser.c output.cr
```

The output defines `TreeSitter::Grammars::<Name>.language`; `--module` sets `<Name>` (default: the grammar name in CamelCase) and `--require` the path the output requires for this shard (default `treesitter`). The converter exits with an error for grammars with an external scanner or C it does not recognise.

## Grammar registry

`tools/grammars.yml` lists every grammar with the source it is built from and where its queries come from. `tools/grammars.sh` builds them into `~/.local/lib/libtree-sitter-<name>.so`, where `Language.load(name)` finds them, and copies their queries into `${XDG_DATA_HOME:-~/.local/share}/tree-sitter/queries/<name>/`:

```sh
tools/grammars.sh install                 # every grammar in the registry
tools/grammars.sh install rust tsx        # these, plus the entries they require
tools/grammars.sh --force install json    # rebuild even when current
tools/grammars.sh list                    # registry revision, installed revision, status
```

Options: `-j N` builds N grammars in parallel (default: the number of CPUs, at most one per 3 GiB of available memory, because compiling a large grammar takes up to 3 GiB), `-r FILE` reads another registry. A grammar is current when its installed library and queries were built from the revisions the registry names now; `install` skips current grammars. Each library replaces the old one by rename, so running programs keep the copy they loaded. A failed grammar leaves its installed files alone; the command lists failures with the end of their build log and exits nonzero.

Requires Linux, bash 4.3+, git, `cc`/`c++`, `nm`, `flock` and [mikefarah/yq](https://github.com/mikefarah/yq) v4; entries with `generate: true` also need `npx` (Node.js). Fetched repositories are cached in `${XDG_CACHE_HOME:-~/.cache}/treesitter/git`, and installed revisions are recorded in `${XDG_STATE_HOME:-~/.local/state}/treesitter/<name>`. Git credentials apply, so private repositories work.

The registry format:

```yaml
cli: 0.25.10      # tree-sitter-cli version that generates parsers for `generate: true` entries
abi: 15           # ABI those parsers are generated for
queries:          # shared query source: <path>/<name> holds the queries of entry <name>
  url: https://github.com/nvim-treesitter/nvim-treesitter
  revision: d3b72927d068ca6d30a7e2abf2eea660a14414a9
  path: runtime/queries
grammars:
  tsx:
    url: https://github.com/tree-sitter/tree-sitter-typescript   # git repository
    revision: 75b3874edb2dc714fb1fd77a32013d0f8699989f           # commit or tag
    location: tsx                   # directory holding src/, when not the repository root
    requires: [ecma, jsx, typescript]   # entries installed along with this one
  crystal_doc:
    url: https://github.com/shpeckman/tree-sitter-crystal-doc
    revision: f6f4081a20978e266c52116e7ecf4bd0eb57b8c7
    queries: queries                # take queries from this directory of the grammar's repository
  teal:
    url: https://github.com/euclidianAce/tree-sitter-teal
    revision: ac6b42ffb23d5d52b582c02508dd3524ac0ba3df
    generate: true                  # src/parser.c is not committed; generate it first
  ecma: {}                          # queries only: other entries inherit from them
```

The entry name is the grammar's name: the library defines `tree_sitter_<name>`. Each library is built from `src/parser.c` and `src/scanner.c` or `src/scanner.cc`. Entries without `queries` take theirs from the shared source when it has a `<name>` directory, and otherwise keep whatever queries are installed. Entries from nvim-treesitter use its queries, which contain nvim-specific predicates (`#lua-match?`, `#set!`) and `; inherits:` lines.

## Spec fixture

`require "treesitter/fixture"` (not loaded by `require "treesitter"`) adds `TreeSitter::Fixture`. It compiles bundled grammars with `cc` into a temporary directory on first use:

```crystal
json = TreeSitter::Fixture.language("json")
tree = TreeSitter::Fixture.language("tree")
TreeSitter::Fixture.library("tree")   # path of the compiled .so
TreeSitter::Fixture.clean             # removes the compiled libraries
```

The JSON grammar (`grammars/json`, MIT) comes from tree-sitter-json. The directory-tree grammar (`grammars/tree`) includes its `grammar.js` source, highlight queries, corpus tests, and a full example. Regenerate its ABI-14 parser with:

```sh
cd grammars/tree
npx --yes tree-sitter-cli@0.25.10 generate --abi 14 -o . grammar.js
```

## License

MIT. The bundled JSON grammar keeps its own MIT license in `grammars/json/LICENSE`.
