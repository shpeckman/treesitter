# treesitter

Crystal bindings to the [Tree-sitter](https://tree-sitter.github.io) C library: grammars loaded from shared libraries at run time, incremental parsing from a string or a chunked reader, syntax nodes and tree cursors, queries with the common predicates, syntax highlighting with locals and injections, code navigation tags, language detection and query tests.

## Requirements

- Crystal 1.21 or newer
- A C compiler (`cc`, or `CC`): the Tree-sitter runtime (v0.25.2) is vendored in `ext/tree-sitter` and compiled on the first build that links it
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
| `parse(bytes, old_tree = nil, encoding: :utf16_le)`                          | Bytes in `Parser::Encoding` `UTF8`, `UTF16LE` or `UTF16BE`; offsets are then bytes of that encoding                                                                                                               |
| `parse(old_tree = nil, encoding: …) { \|byte, point\| bytes }`              | Chunks in that encoding                                                                                                                                                                                           |
| `parse(old_tree = nil, decoder: ->(bytes : Bytes) { {code_point, size} })`  | Chunks in another encoding: the decoder returns the code point at the start of *bytes* and its length in bytes (`{0, 0}` at the end)                                                                             |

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

`parser.included_regions` reads them back, and `tree.included_regions` gives those a tree was parsed with (the whole text is one region ending at `Int32::MAX`).

Offsets are bytes into UTF-8 text. A `Point` is a zero-based row and a byte column; points compare by row, then column. `Tree#copy` makes an independent copy, cheap to make, for use on another fiber.

For debugging, `parser.logger = ->(type : TreeSitter::Parser::LogType, message : String) { … }` receives the parser's and lexer's log messages (`nil` stops them), `parser.print_dot_graphs(file)` writes a Graphviz graph of each parse step to an open file (`nil` stops), and `tree.print_dot_graph(file)` writes the tree. `parser.reset` drops the state of a stopped parse. `Tree#language` is the grammar the tree was parsed with, and `tree.root(byte, point)` returns the root as if the text started at that offset.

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
| Fields   | `field(id)` and `field(name)`, `fields(name)` (every child in the field), `field_name_for_named_child(i)`                                                                                                                              |
| Grammar  | `symbol`, `grammar_type`, `grammar_symbol` (before aliasing), `language`, `parse_state`, `next_parse_state`, `descendant_count`, `child_with_descendant(node)`, `first_child_for_byte(byte)`, `has_changes?` (edited since parsed)   |

`node.to_s` is the node's S-expression, `(document (array (number)))`, with field names. After `Tree#edit`, nodes kept from the old tree hold old positions; `node.edit(edit)` returns the node with the same change applied.

`node.walk` (or `tree.walk`) returns a `TreeCursor`, the fastest way to visit many nodes. Its `goto_first_child`, `goto_last_child`, `goto_next_sibling`, `goto_previous_sibling` and `goto_parent` return whether they moved; `goto_first_child_for(byte)` or `(point)` moves to the first child containing or after the position and returns its index (`nil` if none); `goto_descendant(index)` moves to a descendant by its preorder index. `node`, `field_name`, `field_id`, `depth` and `descendant_index` describe the current position; `reset(node)` and `reset(other_cursor)` move it, and `dup` copies it with its position and starting node. A cursor never leaves the node it started on.

```crystal
cursor = tree.walk
cursor.goto_first_child
while cursor.goto_next_sibling
  puts "#{cursor.field_name}: #{cursor.node.type}"
end
```

### Language tables

| Method | Returns |
|---|---|
| `symbol_count`, `state_count`, `field_count` | Table sizes |
| `symbol_name(id)`, `symbol_type(id)` | A symbol's name and `Language::SymbolType` (`Regular`, `Anonymous`, `Supertype`, `Auxiliary`), `nil` for an unknown id; `Language::ERROR_SYMBOL` (the symbol of `ERROR` nodes) is named `"ERROR"` |
| `symbol(name, named = true)` | The id of a node type, `nil` if unknown; `"ERROR"` gives `Language::ERROR_SYMBOL` |
| `field_id(name)`, `field_name(id)` | Field ids (from 1) and names |
| `supertypes`, `subtypes(id)` | Supertype symbols and the symbols each one stands for (empty for any other id) |
| `next_state(state, symbol)` | The parse state after *symbol*, 0 for none or an unknown state or symbol |
| `valid_symbols(state)` | Symbols that may come next, for completion or error messages: `language.valid_symbols(node.next_parse_state)` |
| `version` | The grammar's `SemanticVersion` (ABI 15), `nil` when not given |

### Query files

`Queries.read(language, kind)` returns the installed `kind` query (`"highlights"`, `"injections"`, `"locals"`, `"folds"`, …) of a language, or `nil`. It searches `Queries.directories` for `<directory>/<language>/<kind>.scm`, the layout of Neovim and Helix runtime directories; the default is `$XDG_DATA_HOME/tree-sitter/queries` (else `~/.local/share/tree-sitter/queries`), where the grammar registry installs queries. `Queries.paths(language, kind)` lists the files found. Both take an optional third argument, the directories to search in place of `Queries.directories`. An unreadable file raises `Error`.

```crystal
TreeSitter::Queries.directories << "/usr/share/nvim/runtime/queries"
highlights = TreeSitter::Queries.read("lua", "highlights")
```

The first directory holding a file wins. Leading comment lines combine files, as in Neovim:

- `; inherits: c,cpp` puts the same kind of query of those languages first, recursively; each language is read once. `; inherits: (c)` inherits `c` only when the file is read for its own language, not when another language inherits it.
- `; extends` appends the file to the one found in an earlier directory instead of replacing it.

`HighlightConfiguration.load(name, highlight_names)` loads the grammar with `Language.load(name)` and its installed highlights, injections and locals, configured with the names; it raises `Error` when the grammar or its highlights query is missing.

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

`containing:` (bytes or `Point`s, like the range) keeps only matches whose captured nodes all lie inside it, while the range keeps those that intersect it. `max_start_depth = n` keeps only matches whose root is at most *n* levels below the queried node (`0`: the node itself). `timeout = 10.milliseconds` stops a run early; `timed_out?` tells whether the last run did.

| Method | Returns |
|---|---|
| `pattern_range(i)` | The bytes of pattern *i* in the query source |
| `rooted?(i)`, `non_local?(i)` | Whether the pattern has one root node, or matches across siblings |
| `guaranteed_at?(byte)` | Whether a match is certain once the pattern step at *byte* is reached |
| `quantifier(i, name)` | How often capture *name* occurs in pattern *i*: `Query::Quantifier` `Zero`, `ZeroOrOne`, `ZeroOrMore`, `One`, `OneOrMore` |
| `disable_capture(name)`, `disable_pattern(i)` | Removes a capture or a pattern from the query for good |
| `property_predicates(i)` | The `#is?`/`#is-not?` tests of the pattern as `Query::PropertyPredicate` (`key`, `value`, `capture`, `positive`) |
| `directives(i)` | Directives other than `#set!` (`#strip!`, `#select-adjacent!`, …) as `Query::Directive` (`name`, `captures`, `values`) |

A query the grammar rejects raises `QueryError`, which carries its `kind` (`Syntax`, `NodeType`, `Field`, `Capture`, `Structure`, `Language`) and byte `offset`. `HighlightConfiguration` and `TagsConfiguration` report the offset in the query text that holds the error.

### Predicates

| Predicate                              | Passes when the capture's text                              |
|----------------------------------------|-------------------------------------------------------------|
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

Neovim's node predicates:

| Predicate                       | Passes when                                       |
|---------------------------------|---------------------------------------------------|
| `#has-ancestor? @a "t1" "t2"`   | An ancestor of the node has one of the types      |
| `#has-parent? @a "t1" "t2"`     | The node's parent has one of the types            |
| `#contains? @a "x" "y"`         | The node's text contains one of the strings       |

`#is?` and `#is-not?` filter only in `Highlighter` (`(#is? local)`); `Query` returns them through `property_predicates`.

`query.predicate(name) { |nodes, arguments, source| … }` evaluates predicate *name* with the block in later runs, in place of a built-in predicate of that name or of skipping an unknown one; `"is?"` makes `Query` filter `#is?`. The block gets the nodes of the predicate's first capture in the match (empty when it names none), its string arguments and the `Source`, and returns whether the match passes:

```crystal
query.predicate("starts-with?") do |nodes, arguments, source|
  nodes.all? { |node| source.text(node.start_byte, node.end_byte).starts_with?(arguments[0]) }
end
```

Each predicate has a `not-` form (`#not-eq?`, …). A quantified capture (`(string)+ @a`) passes when every one of its nodes passes; the `any-` forms of the text predicates (`#any-eq?`, `#any-not-eq?`, `#any-match?`, `#any-lua-match?`, …) pass when one node does. A capture missing from the match passes. Directives (`#set!`, `#make-range!`), unknown predicates not registered with `predicate` and a `#match?` whose expression does not compile are skipped, so the match is reported as if they were absent.

`query.properties(pattern)` holds the `#set!` directives of a pattern as key → value (`""` when a key is set without
one): `(#set! injection.language "lua")` gives `{"injection.language" => "lua"}`. Read it with `match.pattern` or
`capture.pattern`. `query.properties(pattern, capture)` holds those that apply to one capture: the pattern's, overridden
by those set for the capture (`(#set! @link url "x")`). A capture as value is kept as `"@name"`.

### Highlighting

A `HighlightConfiguration` compiles a language's `highlights.scm`, and optionally `injections.scm` and `locals.scm`. `configure(names)` maps capture names to the highlight names a theme knows: a capture takes the name with the most dot-separated parts all found in it (`@function.builtin` takes `function.builtin` if given, else `function`). `Highlighter#highlight` returns balanced `Start`, `Text` (bytes) and `End` events covering the whole text:

```crystal
config = TreeSitter::HighlightConfiguration.new(json, highlights, injections, locals)
config.configure(%w(string number keyword))

TreeSitter::Highlighter.new.highlight(config, text) { |name| configs[name]? }.each do |event|
  case event
  in TreeSitter::Highlighter::Start then io << %(<span class="#{config.highlight_names[event.highlight]}">)
  in TreeSitter::Highlighter::Text  then HTML.escape(text.byte_slice(event.start_byte, event.end_byte - event.start_byte), io)
  in TreeSitter::Highlighter::End   then io << "</span>"
  end
end
```

A node takes the highlight of the pattern with the highest `priority` that captures it (`(#set! priority 110)`; `Highlighter::DEFAULT_PRIORITY`, 100, without one), the first such pattern on a tie; captures starting with `_` are ignored. The `conceal` and `url` properties of that pattern come with its `Start` event: `start.conceal` is the text to show instead (`""` hides it), `start.url` the link, from `(#set! url "…")` or, with `(#set! @label url @target)`, the text of the `@target` capture.

Locals: `@local.scope` opens a scope (`(#set! local.scope-inherits false)` hides the enclosing ones), `@local.definition` defines a name and `@local.reference` refers to one; a reference takes the highlight of its definition, and `(#is? local)` / `(#is-not? local)` restrict a pattern to nodes that are or are not local: definitions and references that resolve to a definition.

Injections: `@injection.content` marks embedded text and `@injection.language` (or `(#set! injection.language "x")`) names its language, which the block maps to a configuration (`nil` skips it). `injection.include-children` keeps the content's children, `injection.combined` parses all matches of the pattern as one document, `injection.self` uses the current language and `injection.parent` the enclosing one. `(#offset! @injection.content start_row start_column end_row end_column)` moves the start and end of the injected text by those rows and columns, as in Neovim (`(#offset! @injection.content 0 3 0 0)` skips a `## ` comment marker). Injections nest up to `Highlighter::MAX_DEPTH` deep.

### Tags

```crystal
config = TreeSitter::TagsConfiguration.new(language, tags_scm, locals_scm)
config.tags(text).each do |tag|
  tag.kind           # "function" for @definition.function
  tag.definition?    # false for @reference.*
  tag.name           # text of @name
  tag.range, tag.name_range, tag.start_point, tag.end_point
  tag.docs           # text of @doc, or nil
end
```

A pattern without `@name`, as in Helix's tags queries, tags the name itself: the tagged node is the name. `(#select-adjacent! @doc @name)` keeps the `@doc` nodes on the lines right above the name, `(#strip! @doc "^#\\s*")` removes the regex's matches from the documentation (`^` and `$` match at each line, `.` does not cross lines; a regex that does not compile raises `Error` from `TagsConfiguration.new`), and a match capturing `@ignore` is dropped. With locals, references to names defined in an enclosing `@local.scope` are not tagged.

### Language configuration

`LanguageConfiguration.load("path/to/tree-sitter.json")` reads the `grammars` of a grammar repository: `name`, `scope`, `directory`, `file_types`, the absolute paths of its `highlights`, `injections`, `locals` and `tags` queries (from the file, else `queries/<kind>.scm` when present), and `injection_regex`, `first_line_regex`, `content_regex`. `parse(json, root)` reads text instead; invalid input raises `Error`. `config.query("highlights")` reads the files of a kind (`"highlights"`, `"injections"`, `"locals"`, `"tags"`) and joins them, or returns `nil`; an unreadable file raises `Error`.

```crystal
configs = TreeSitter::LanguageConfiguration.load("tree-sitter-ruby/tree-sitter.json")
config  = TreeSitter::LanguageConfiguration.detect(configs, "bin/tool", File.read("bin/tool"))
config.try &.load_language
```

`detect(configs, path, content = nil)` matches the file name or extension against `file_types`, prefers a match whose `content_regex` matches *content*, and otherwise tries `first_line_regex` on the first line (a shebang). `for_injection(configs, name)` finds the configuration for an injected language name by `injection_regex`, then by name.

### Query tests

`Assertion.parse(tree, text)` reads expectations from the comments of a test file (nodes whose type contains `comment`), as in Tree-sitter's highlight and tags tests: `<-` asserts at the comment's column, a run of `^` under each caret, both on the nearest line above that is not an assertion, and `!name` asserts the capture is absent. `Assertion.check(assertions, query, tree, text)` returns the failures as `"row:column: expected name"` or `"row:column: unexpected name"`.

```js
var x = 1;
// <- keyword
//  ^ variable
```

### Grammars in Crystal

`grammars/` holds grammars converted to Crystal, so no shared library is needed, each next to the `grammar.js` it was generated from and its `queries/`:

| Require | Language | Grammar repository |
|---|---|---|
| `treesitter/grammars/crystal-doc` | `TreeSitter::Grammars::CrystalDoc` (`crystal_doc`, Crystal documentation comments) | shpeckman/tree-sitter-crystal-doc |
| `treesitter/grammars/tree` | `TreeSitter::Grammars::Tree` (`tree`, directory-tree listings) | shpeckman/tree-sitter-tree |

```crystal
require "treesitter/grammars/crystal-doc"

parser = TreeSitter::Parser.new(TreeSitter::Grammars::CrystalDoc.language)
tree = parser.parse("Returns the *name*.\n")
tree.root.type # => "document"
```

`.language` builds the grammar on first call and returns the same `Language` afterwards. Parse trees match those of the C grammar node for node: the specs check crystal-doc against the expected trees of its corpus and tree against its C parser.

The C sources stay in the grammar repositories. After a grammar changes there, copy its `grammar.js` and `queries/` into `grammars/<name>/` and regenerate the Crystal version; for crystal-doc, also copy its `test/corpus` into `spec/fixtures/crystal-doc/test/`:

```sh
crystal run src/generate.cr -- --require ../../src/treesitter \
  path/to/tree-sitter-crystal-doc/src/parser.c grammars/crystal-doc/crystal-doc.cr
```

Convert another grammar from its generated `parser.c` (ABI 14 or 15) with:

```sh
crystal run src/generate.cr -- [--require PATH] [--module NAME] [--scanner PATH] path/to/parser.c output.cr
```

The output defines `TreeSitter::Grammars::<Name>.language`; `--module` sets `<Name>` (default: the grammar name in CamelCase) and `--require` the path the output requires for this shard (default `treesitter`). A grammar with an external scanner needs `--scanner path/to/scanner.c` (`.cc` for C++): the output links the scanner, compiling it with `cc` (`CC`, or `c++`/`CXX`) next to the source when the program is built and again whenever the source or a header beside it (or in `tree_sitter/`) is newer, so keep the source where it was given relative to the output. A compile error fails the build with the compiler's message. The converter exits with an error for an external scanner without `--scanner` or C it does not recognise.

### Typed nodes

`crystal run src/node_types.cr -- [--require PATH] path/to/node-types.json Module::Name output.cr` writes a struct per named node type of a grammar's `node-types.json`, wrapping a `Node`: `TYPE`, `.from?(node)` (`nil` for another type), `node`, a method per field (the type, `nil` when optional, an `Array` when multiple; a required field missing raises `Error`) and `children` for the named children outside fields. Supertypes become union aliases, `AnyNode` is the union of all structs, node types whose names give the same constant get a numeric suffix (`_expression` and `expression` become `Expression` and `Expression2`), and `Module::Name.wrap(node)` returns the struct for a node or the node itself for anonymous and unknown types.

```crystal
pair = Json::Pair.from?(node).not_nil!
pair.key     # Json::String
pair.value   # Json::Value (a supertype alias)
```


### Editor support

`require "treesitter/ide"` adds what editors and language servers build on top of parsing and queries:

- `TreeSitter::FileType.detect(path, content = nil)` returns the grammar name for a file by its name (`Makefile`), extension (`rs`, then lowercased) or `#!` line, and `.for_language_id(id)` the one for an LSP language id (`shellscript` → `bash`, `typescriptreact` → `tsx`; `plaintext` → `nil`). `.register(grammar, extensions:, names:, interpreters:, language_ids:)` adds or overrides entries; `.extensions(grammar)` and `.names(grammar)` list a grammar's extensions and file names.
- `TreeSitter::Folds.rows(query, node, source)` returns the rows of each multi-line `@fold` capture (first..last, a node ending at column 0 ends a row earlier), outer first.
- `TreeSitter::Locals.new(query, root, source)` resolves a locals query: `#symbol(byte | point)` is the innermost definition or reference there, `#definition(node)` the `Definition` (node, name, kind) it names in the innermost enclosing scope that defines it, `#references(node)` every occurrence resolving to that definition, `#definitions(node)` the names visible there, innermost first, and `#definitions` every definition in text order. Captures `@local.scope`, `@local.definition[.kind]`, `@local.reference` (or the legacy `@scope`, `@definition.*`, `@reference`); `(#set! local.scope-inherits false)` and `(#set! definition.<kind>.scope parent|global)` behave as in Neovim.
- `TreeSitter::Indents.new(query, root, text, convention: :nvim, width: 4, tabstop: 8, rows: nil)` computes `#indent(row)`: the display width of a row's indentation, or `nil` to keep it. `Convention::Nvim` follows nvim-treesitter's `indent.lua` (legacy capture names such as `@indent` and `@branch` included), `Convention::Helix` Helix's `@indent`/`@outdent`/`@align`/`@extend` rules. *rows* limits the query run; `Indents.window(root, rows)` widens rows to whole top-level nodes for it.

```crystal
require "treesitter/ide"

name = TreeSitter::FileType.detect("src/app.json") || return # => "json"
language = TreeSitter::Language.load(name)
text = %({"a": [\n  1\n]}\n)
tree = TreeSitter::Parser.new(language).parse(text)
folds = TreeSitter::Query.new(language, "[(object) (array)] @fold")
TreeSitter::Folds.rows(folds, tree.root, text) # => [0..2]
indents = TreeSitter::Query.new(language, "(array) @indent.begin [\"]\"] @indent.branch")
TreeSitter::Indents.new(indents, tree.root, text, width: 2).indent(1) # => 2
```

### Memory allocation

`TreeSitter.allocator = TreeSitter::Allocator.new(malloc:, calloc:, realloc:, free:)` makes the runtime allocate parsers, trees, queries and cursors with those functions, to count or limit memory; `nil` restores the C library's. Set it first thing in the program: once a `Parser`, `Query`, `TreeCursor` or `Language#valid_symbols` has allocated, setting it raises `Error`, as memory must be freed by the allocator that allocated it. Each proc is called from C: it must not be a closure (`ArgumentError`), raise, or return a null pointer.

```crystal
module Usage
  class_property calls = 0
end

TreeSitter.allocator = TreeSitter::Allocator.new(
  malloc: ->(size : LibC::SizeT) { Usage.calls += 1; LibC.malloc(size) },
  calloc: ->(count : LibC::SizeT, size : LibC::SizeT) {
    LibC.malloc(count * size).tap(&.as(UInt8*).clear(count * size))
  },
  realloc: ->(pointer : Void*, size : LibC::SizeT) { LibC.realloc(pointer, size) },
  free: ->(pointer : Void*) { LibC.free(pointer) })
```

## Grammar registry

`tools/grammars.yml` lists every grammar with the source it is built from and where its queries come from. The queries of all entries are kept in the shard, in `queries/<name>/`. `tools/grammars.sh` builds the grammars into `~/.local/lib/libtree-sitter-<name>.so`, where `Language.load(name)` finds them, and copies their queries from `queries/` into `${XDG_DATA_HOME:-~/.local/share}/tree-sitter/queries/<name>/`:

```sh
tools/grammars.sh install                 # every grammar in the registry
tools/grammars.sh install rust tsx        # these, plus the entries they require
tools/grammars.sh install ~/src/tree-sitter-tree   # the grammar checked out in this directory
tools/grammars.sh --force install json    # rebuild even when current
tools/grammars.sh list                    # registry revision, installed revision, status
tools/grammars.sh fetch                   # download every source into the cache, build nothing
tools/grammars.sh sync                    # regenerate queries/ from the registry's sources
```

An `install` argument containing a `/` is a grammar directory rather than a registry entry: a checkout with a `tree-sitter.json`. Each grammar listed there (at its `path`, default the directory itself) is built as it is on disk, uncommitted changes included, and its `queries/` directory is installed. Such builds always run, even without `--force`, and leave no revision record, so `list` shows a registry entry of that name as missing until the registry version is installed again.

Options: `-j N` builds N grammars in parallel (default: the number of CPUs, at most one per 3 GiB of available memory, because compiling a large grammar takes up to 3 GiB), `-r FILE` reads another registry. A grammar is current when its installed library and queries were built from the revisions the registry names now; `install` skips current grammars. Each library replaces the old one by rename, so running programs keep the copy they loaded. A failed grammar leaves its installed files alone; the command lists failures with the end of their build log and exits nonzero.

A grammar is `modified` when its installed queries were edited after installation; `install` keeps them until `--force` is given.

`sync` rebuilds `queries/` from scratch: the shared query source (nvim-treesitter), each entry's own `queries` directory, each grammar's `tags.scm` (from `<location>/queries/` or `queries/` of its repository) when the other sources have none, the hand-kept files in `tools/local-queries/<name>/`, which replace or add single files, and finally the shared tags source (Helix) for languages that still have no `tags.scm`. A shared `tags.scm` is skipped when the language is in `tags.exclude` or when it inherits from a language without one. `queries/` is only replaced when every entry was gathered. Run it after changing a revision in the registry, and commit the result.

`fetch` and `install` keep every repository they download in `${XDG_CACHE_HOME:-~/.cache}/treesitter/git`, with each registry revision pinned, so later builds of those revisions work offline.

Requires Linux, bash 4.3+, git, `cc`/`c++`, `nm`, `flock`, `sha1sum` and [mikefarah/yq](https://github.com/mikefarah/yq) v4; entries with `generate: true` also need `npx` and `npm` (Node.js); `tree-sitter-*` packages that a `grammar.js` requires are installed at their `package.json` versions, without install scripts, before generating. Grammars are compiled with ccache disabled, since it would preprocess very large `parser.c` files into temporary files many times their size. Installed revisions are recorded in `${XDG_STATE_HOME:-~/.local/state}/treesitter/<name>`. Git credentials apply, so private repositories work.

The registry format:

```yaml
cli: 0.25.10      # tree-sitter-cli version that generates parsers for `generate: true` entries
abi: 15           # ABI those parsers are generated for
queries:          # shared query source: <path>/<name> holds the queries of entry <name>
  url: https://github.com/nvim-treesitter/nvim-treesitter
  revision: d3b72927d068ca6d30a7e2abf2eea660a14414a9
  path: runtime/queries
tags:             # shared tags source: <path>/<name>/tags.scm, dashes and dots read as underscores
  url: https://github.com/helix-editor/helix
  revision: ffcec2edeb996a0169ca50e5d3e707cf1a1fb4b4
  path: runtime/queries
  exclude: [erlang, just, svelte]   # languages whose shared tags.scm the grammar rejects
grammars:
  tsx:
    url: https://github.com/tree-sitter/tree-sitter-typescript   # git repository
    revision: 75b3874edb2dc714fb1fd77a32013d0f8699989f           # commit or tag
    location: tsx                   # directory holding src/, when not the repository root
    requires: [ecma, jsx, typescript]   # entries installed along with this one
  tree:
    url: https://github.com/shpeckman/tree-sitter-tree
    revision: 2a19c620d8466ff0d84b076b0eefbbc44f13fca3
    queries: queries                # take queries from this directory of the grammar's repository
  teal:
    url: https://github.com/euclidianAce/tree-sitter-teal
    revision: ac6b42ffb23d5d52b582c02508dd3524ac0ba3df
    generate: true                  # src/parser.c is not committed; generate it first
  ecma: {}                          # queries only: other entries inherit from them
```

The entry name is the grammar's name: the library defines `tree_sitter_<name>`. Each library is built from `src/parser.c` and `src/scanner.c` or `src/scanner.cc`. `install` copies `queries/<name>/` when it exists and otherwise keeps whatever queries are installed. Queries from nvim-treesitter contain nvim-specific predicates (`#lua-match?`, `#set!`) and `; inherits:` lines.

## Spec fixture

`require "treesitter/fixture"` (not loaded by `require "treesitter"`) adds `TreeSitter::Fixture`. It compiles the C grammars in `spec/fixtures` with `cc` into a temporary directory on first use:

```crystal
json = TreeSitter::Fixture.language("json")
tree = TreeSitter::Fixture.language("tree")
scanned = TreeSitter::Fixture.language("scanned")
TreeSitter::Fixture.library("tree")   # path of the compiled .so
TreeSitter::Fixture.clean             # removes the compiled libraries
```

The JSON grammar (`spec/fixtures/json`, MIT) comes from tree-sitter-json. The `scanned` grammar (`spec/fixtures/scanned`) has an external scanner: words, and blocks from `<<` to the next `>>`. The directory-tree grammar (`spec/fixtures/tree`) is the ABI-14 parser of shpeckman/tree-sitter-tree with its highlight queries, corpus tests and a full example. After that grammar changes, copy its `src/parser.c`, `queries`, `test` and `examples` into `spec/fixtures/tree/` and regenerate `grammars/tree/tree.cr`:

```sh
crystal run src/generate.cr -- --require ../../src/treesitter spec/fixtures/tree/parser.c grammars/tree/tree.cr
```

## License

MIT. The vendored Tree-sitter runtime keeps its MIT license in `ext/tree-sitter/LICENSE` (its Unicode headers: `ext/tree-sitter/src/unicode/LICENSE`). The bundled JSON grammar keeps its own MIT license in `spec/fixtures/json/LICENSE`.
