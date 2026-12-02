# src/treesitter.cr

require "./tree_sitter/lib"
require "./tree_sitter/error"
require "./tree_sitter/allocator"
require "./tree_sitter/values"
require "./tree_sitter/language"
require "./tree_sitter/tree"
require "./tree_sitter/node"
require "./tree_sitter/tree_cursor"
require "./tree_sitter/parser"
require "./tree_sitter/source"
require "./tree_sitter/predicate"
require "./tree_sitter/query"
require "./tree_sitter/grammar"
require "./tree_sitter/highlight"
require "./tree_sitter/tags"
require "./tree_sitter/queries"
require "./tree_sitter/language_configuration"
require "./tree_sitter/assertion"

# Bindings to the Tree-sitter runtime: grammars loaded from shared libraries at run time (`Language.load`),
# incremental parsing (`Parser`, `Tree#edit`), syntax nodes (`Node`, `TreeCursor`), queries with the common
# predicates (`Query`), syntax highlighting (`Highlighter`), code navigation tags (`TagsConfiguration`), language
# detection (`LanguageConfiguration`) and query tests (`Assertion`). Offsets are bytes into UTF-8 text; points are
# rows and byte columns.
module TreeSitter
end
