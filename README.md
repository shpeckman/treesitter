# treesitter

Crystal bindings to the [Tree-sitter](https://tree-sitter.github.io) C library: grammars loaded from shared libraries at run time, incremental parsing from a string or a chunked reader, syntax nodes and tree cursors, queries with the common predicates, syntax highlighting with locals and injections, code navigation tags, language detection and query tests.

## Requirements

- Crystal 1.21 or newer
- A C compiler (`cc`, or `CC`): the Tree-sitter runtime (v0.25.2) is vendored in `ext/tree-sitter` and compiled on the first build that links it
- Grammars as shared libraries, for example built by `tools/grammars.sh` (see the [grammar registry guide](guides/grammar_registry.rst)), installed by nvim-treesitter, or built with `tree-sitter build`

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

## Guides

- [Parsing](guides/parsing.rst): loading languages, parsing and reparsing after
  edits, nodes, cursors, language tables and memory allocation
- [Queries](guides/queries.rst): query files, queries, captures and predicates
- [Highlighting and tags](guides/highlighting.rst): highlighting with locals
  and injections, code navigation tags and `tree-sitter.json` configurations
- [Editor support](guides/editor_support.rst): `treesitter/ide` file type
  detection, folds, locals and indentation
- [Crystal grammars](guides/crystal_grammars.rst): the bundled pure-Crystal
  grammars, converting a `parser.c` to Crystal and typed nodes
- [Testing](guides/testing.rst): query tests and the spec fixture
- [Grammar registry](guides/grammar_registry.rst): building and installing
  grammars and their queries with `tools/grammars.sh`

## License

MIT. The vendored Tree-sitter runtime keeps its MIT license in `ext/tree-sitter/LICENSE` (its Unicode headers: `ext/tree-sitter/src/unicode/LICENSE`). The bundled JSON grammar keeps its own MIT license in `spec/fixtures/json/LICENSE`. The tags queries taken from aider keep their Apache License 2.0; see `tools/local-queries/LICENSE.md`.
