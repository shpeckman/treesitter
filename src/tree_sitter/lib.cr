# src/tree_sitter/lib.cr

# :nodoc:
@[Link(ldflags: "`sh #{__DIR__}/../../ext/build.sh`")]
lib LibTreeSitter
  struct Point
    row : UInt32
    column : UInt32
  end

  struct InputEdit
    start_byte : UInt32
    old_end_byte : UInt32
    new_end_byte : UInt32
    start_point : Point
    old_end_point : Point
    new_end_point : Point
  end

  struct Node
    context : StaticArray(UInt32, 4)
    id : Void*
    tree : Void*
  end

  struct TreeCursor
    tree : Void*
    id : Void*
    context : StaticArray(UInt32, 3)
  end

  struct Range
    start_point : Point
    end_point : Point
    start_byte : UInt32
    end_byte : UInt32
  end

  enum InputEncoding
    UTF8
    UTF16LE
    UTF16BE
    Custom
  end

  alias ReadFunction = (Void*, UInt32, Point, UInt32*) -> UInt8*
  alias DecodeFunction = (UInt8*, UInt32, Int32*) -> UInt32

  struct Input
    payload : Void*
    read : ReadFunction
    encoding : InputEncoding
    decode : DecodeFunction
  end

  enum LogType
    Parse
    Lex
  end

  struct Logger
    payload : Void*
    log : (Void*, LogType, UInt8*) -> Void
  end

  enum SymbolType
    Regular
    Anonymous
    Supertype
    Auxiliary
  end

  enum Quantifier
    Zero
    ZeroOrOne
    ZeroOrMore
    One
    OneOrMore
  end

  struct LanguageMetadata
    major_version : UInt8
    minor_version : UInt8
    patch_version : UInt8
  end

  struct QueryCursorState
    payload : Void*
    current_byte_offset : UInt32
  end

  alias QueryProgressFunction = QueryCursorState* -> Bool

  struct QueryCursorOptions
    payload : Void*
    progress_callback : QueryProgressFunction
  end

  struct ParseState
    payload : Void*
    current_byte_offset : UInt32
    has_error : Bool
  end

  alias ProgressFunction = ParseState* -> Bool

  struct ParseOptions
    payload : Void*
    progress_callback : ProgressFunction
  end

  struct QueryCapture
    node : Node
    index : UInt32
  end

  struct QueryMatch
    id : UInt32
    pattern_index : UInt16
    capture_count : UInt16
    captures : QueryCapture*
  end

  enum PredicateStepType
    Done
    Capture
    String
  end

  struct QueryPredicateStep
    step_type : PredicateStepType
    value_id : UInt32
  end

  enum QueryError
    None
    Syntax
    NodeType
    Field
    Capture
    Structure
    Language
  end

  fun ts_set_allocator(malloc : Void*, calloc : Void*, realloc : Void*, free : Void*)

  fun ts_parser_new : Void*
  fun ts_parser_delete(parser : Void*)
  fun ts_parser_set_language(parser : Void*, language : Void*) : Bool
  fun ts_parser_parse(parser : Void*, old_tree : Void*, input : Input) : Void*
  fun ts_parser_parse_with_options(parser : Void*, old_tree : Void*, input : Input, options : ParseOptions) : Void*
  fun ts_parser_set_included_ranges(parser : Void*, ranges : Range*, count : UInt32) : Bool
  fun ts_parser_reset(parser : Void*)
  fun ts_parser_parse_string(parser : Void*, old_tree : Void*, string : UInt8*, length : UInt32) : Void*
  fun ts_parser_parse_string_encoding(parser : Void*, old_tree : Void*, string : UInt8*, length : UInt32, encoding : InputEncoding) : Void*
  fun ts_parser_included_ranges(parser : Void*, count : UInt32*) : Range*
  fun ts_parser_set_logger(parser : Void*, logger : Logger)
  fun ts_parser_print_dot_graphs(parser : Void*, fd : Int32)
  fun dup(fd : Int32) : Int32

  fun ts_tree_copy(tree : Void*) : Void*
  fun ts_tree_delete(tree : Void*)
  fun ts_tree_root_node(tree : Void*) : Node
  fun ts_tree_edit(tree : Void*, edit : InputEdit*)
  fun ts_tree_get_changed_ranges(old_tree : Void*, new_tree : Void*, length : UInt32*) : Range*
  fun ts_tree_included_ranges(tree : Void*, length : UInt32*) : Range*
  fun ts_tree_root_node_with_offset(tree : Void*, offset_bytes : UInt32, offset_extent : Point) : Node
  fun ts_tree_print_dot_graph(tree : Void*, fd : Int32)

  fun ts_node_type(node : Node) : UInt8*
  fun ts_node_start_byte(node : Node) : UInt32
  fun ts_node_end_byte(node : Node) : UInt32
  fun ts_node_start_point(node : Node) : Point
  fun ts_node_end_point(node : Node) : Point
  fun ts_node_is_null(node : Node) : Bool
  fun ts_node_is_named(node : Node) : Bool
  fun ts_node_is_missing(node : Node) : Bool
  fun ts_node_is_extra(node : Node) : Bool
  fun ts_node_is_error(node : Node) : Bool
  fun ts_node_has_error(node : Node) : Bool
  fun ts_node_parent(node : Node) : Node
  fun ts_node_child(node : Node, index : UInt32) : Node
  fun ts_node_child_count(node : Node) : UInt32
  fun ts_node_named_child(node : Node, index : UInt32) : Node
  fun ts_node_named_child_count(node : Node) : UInt32
  fun ts_node_child_by_field_name(node : Node, name : UInt8*, length : UInt32) : Node
  fun ts_node_next_sibling(node : Node) : Node
  fun ts_node_prev_sibling(node : Node) : Node
  fun ts_node_next_named_sibling(node : Node) : Node
  fun ts_node_prev_named_sibling(node : Node) : Node
  fun ts_node_descendant_for_byte_range(node : Node, start : UInt32, stop : UInt32) : Node
  fun ts_node_named_descendant_for_byte_range(node : Node, start : UInt32, stop : UInt32) : Node
  fun ts_node_descendant_for_point_range(node : Node, start : Point, stop : Point) : Node
  fun ts_node_named_descendant_for_point_range(node : Node, start : Point, stop : Point) : Node
  fun ts_node_field_name_for_child(node : Node, index : UInt32) : UInt8*
  fun ts_node_first_named_child_for_byte(node : Node, byte : UInt32) : Node
  fun ts_node_eq(node : Node, other : Node) : Bool
  fun ts_node_grammar_type(node : Node) : UInt8*
  fun ts_node_symbol(node : Node) : UInt16
  fun ts_node_grammar_symbol(node : Node) : UInt16
  fun ts_node_string(node : Node) : UInt8*
  fun ts_node_has_changes(node : Node) : Bool
  fun ts_node_parse_state(node : Node) : UInt16
  fun ts_node_next_parse_state(node : Node) : UInt16
  fun ts_node_descendant_count(node : Node) : UInt32
  fun ts_node_child_with_descendant(node : Node, descendant : Node) : Node
  fun ts_node_child_by_field_id(node : Node, field_id : UInt16) : Node
  fun ts_node_field_name_for_named_child(node : Node, index : UInt32) : UInt8*
  fun ts_node_first_child_for_byte(node : Node, byte : UInt32) : Node
  fun ts_node_edit(node : Node*, edit : InputEdit*)

  fun ts_tree_cursor_new(node : Node) : TreeCursor
  fun ts_tree_cursor_delete(cursor : TreeCursor*)
  fun ts_tree_cursor_current_node(cursor : TreeCursor*) : Node
  fun ts_tree_cursor_goto_first_child(cursor : TreeCursor*) : Bool
  fun ts_tree_cursor_goto_next_sibling(cursor : TreeCursor*) : Bool
  fun ts_tree_cursor_goto_parent(cursor : TreeCursor*) : Bool
  fun ts_tree_cursor_goto_last_child(cursor : TreeCursor*) : Bool
  fun ts_tree_cursor_goto_previous_sibling(cursor : TreeCursor*) : Bool
  fun ts_tree_cursor_goto_descendant(cursor : TreeCursor*, index : UInt32)
  fun ts_tree_cursor_goto_first_child_for_byte(cursor : TreeCursor*, byte : UInt32) : Int64
  fun ts_tree_cursor_goto_first_child_for_point(cursor : TreeCursor*, point : Point) : Int64
  fun ts_tree_cursor_current_field_name(cursor : TreeCursor*) : UInt8*
  fun ts_tree_cursor_current_field_id(cursor : TreeCursor*) : UInt16
  fun ts_tree_cursor_current_depth(cursor : TreeCursor*) : UInt32
  fun ts_tree_cursor_current_descendant_index(cursor : TreeCursor*) : UInt32
  fun ts_tree_cursor_reset(cursor : TreeCursor*, node : Node)
  fun ts_tree_cursor_reset_to(cursor : TreeCursor*, source : TreeCursor*)
  fun ts_tree_cursor_copy(cursor : TreeCursor*) : TreeCursor

  fun ts_query_new(language : Void*, source : UInt8*, length : UInt32, error_offset : UInt32*, error_type : QueryError*) : Void*
  fun ts_query_delete(query : Void*)
  fun ts_query_pattern_count(query : Void*) : UInt32
  fun ts_query_capture_count(query : Void*) : UInt32
  fun ts_query_capture_name_for_id(query : Void*, index : UInt32, length : UInt32*) : UInt8*
  fun ts_query_string_value_for_id(query : Void*, index : UInt32, length : UInt32*) : UInt8*
  fun ts_query_predicates_for_pattern(query : Void*, pattern : UInt32, step_count : UInt32*) : QueryPredicateStep*
  fun ts_query_start_byte_for_pattern(query : Void*, pattern : UInt32) : UInt32
  fun ts_query_end_byte_for_pattern(query : Void*, pattern : UInt32) : UInt32
  fun ts_query_is_pattern_rooted(query : Void*, pattern : UInt32) : Bool
  fun ts_query_is_pattern_non_local(query : Void*, pattern : UInt32) : Bool
  fun ts_query_is_pattern_guaranteed_at_step(query : Void*, byte : UInt32) : Bool
  fun ts_query_capture_quantifier_for_id(query : Void*, pattern : UInt32, capture : UInt32) : Quantifier
  fun ts_query_disable_capture(query : Void*, name : UInt8*, length : UInt32)
  fun ts_query_disable_pattern(query : Void*, pattern : UInt32)

  fun ts_query_cursor_new : Void*
  fun ts_query_cursor_delete(cursor : Void*)
  fun ts_query_cursor_exec(cursor : Void*, query : Void*, node : Node)
  fun ts_query_cursor_exec_with_options(cursor : Void*, query : Void*, node : Node, options : QueryCursorOptions*)
  fun ts_query_cursor_set_max_start_depth(cursor : Void*, depth : UInt32)
  fun ts_query_cursor_set_byte_range(cursor : Void*, start : UInt32, stop : UInt32) : Bool
  fun ts_query_cursor_set_point_range(cursor : Void*, start : Point, stop : Point) : Bool
  fun ts_query_cursor_set_match_limit(cursor : Void*, limit : UInt32)
  fun ts_query_cursor_did_exceed_match_limit(cursor : Void*) : Bool
  fun ts_query_cursor_next_match(cursor : Void*, match : QueryMatch*) : Bool
  fun ts_query_cursor_next_capture(cursor : Void*, match : QueryMatch*, capture_index : UInt32*) : Bool

  fun ts_language_abi_version(language : Void*) : UInt32
  fun ts_language_name(language : Void*) : UInt8*
  fun ts_language_metadata(language : Void*) : LanguageMetadata*
  fun ts_language_symbol_count(language : Void*) : UInt32
  fun ts_language_state_count(language : Void*) : UInt32
  fun ts_language_field_count(language : Void*) : UInt32
  fun ts_language_symbol_name(language : Void*, symbol : UInt16) : UInt8*
  fun ts_language_symbol_type(language : Void*, symbol : UInt16) : SymbolType
  fun ts_language_symbol_for_name(language : Void*, name : UInt8*, length : UInt32, named : Bool) : UInt16
  fun ts_language_field_name_for_id(language : Void*, id : UInt16) : UInt8*
  fun ts_language_field_id_for_name(language : Void*, name : UInt8*, length : UInt32) : UInt16
  fun ts_language_supertypes(language : Void*, length : UInt32*) : UInt16*
  fun ts_language_subtypes(language : Void*, supertype : UInt16, length : UInt32*) : UInt16*
  fun ts_language_next_state(language : Void*, state : UInt16, symbol : UInt16) : UInt16

  fun ts_lookahead_iterator_new(language : Void*, state : UInt16) : Void*
  fun ts_lookahead_iterator_delete(iterator : Void*)
  fun ts_lookahead_iterator_next(iterator : Void*) : Bool
  fun ts_lookahead_iterator_current_symbol(iterator : Void*) : UInt16
end
