# src/tree_sitter/grammar.cr

module TreeSitter
  # :nodoc:
  # Runtime support for grammars that `TreeSitter::Generator` converts from a generated `parser.c` to Crystal: the
  # C ABI structs of `tree_sitter/parser.h` and the builder that assembles a `TSLanguage` from the generated tables.
  # The table encodings below are the generator's output format.
  module Grammar
    lib Lib
      struct Lexer
        lookahead : Int32
        result_symbol : UInt16
        advance : Lexer*, Bool -> Void
        mark_end : Lexer* -> Void
        get_column : Lexer* -> UInt32
        is_at_included_range_start : Lexer* -> Bool
        eof : Lexer* -> Bool
        log : Void*
      end

      struct Entry
        count : UInt8
        reusable : Bool
      end

      struct Shift
        type : UInt8
        state : UInt16
        extra : Bool
        repetition : Bool
      end

      struct Reduce
        type : UInt8
        child_count : UInt8
        symbol : UInt16
        dynamic_precedence : Int16
        production_id : UInt16
      end

      union ParseActionEntry
        entry : Entry
        shift : Shift
        reduce : Reduce
        type : UInt8
      end

      struct FieldMapEntry
        field_id : UInt16
        child_index : UInt8
        inherited : Bool
      end

      struct ExternalScanner
        states : Bool*
        symbol_map : UInt16*
        create : Void*
        destroy : Void*
        scan : Void*
        serialize : Void*
        deserialize : Void*
      end

      struct Metadata
        major_version : UInt8
        minor_version : UInt8
        patch_version : UInt8
      end

      struct Language
        abi_version : UInt32
        symbol_count : UInt32
        alias_count : UInt32
        token_count : UInt32
        external_token_count : UInt32
        state_count : UInt32
        large_state_count : UInt32
        production_id_count : UInt32
        field_count : UInt32
        max_alias_sequence_length : UInt16
        parse_table : UInt16*
        small_parse_table : UInt16*
        small_parse_table_map : UInt32*
        parse_actions : ParseActionEntry*
        symbol_names : UInt8**
        field_names : UInt8**
        field_map_slices : UInt16*
        field_map_entries : FieldMapEntry*
        symbol_metadata : UInt8*
        public_symbol_map : UInt16*
        alias_map : UInt16*
        alias_sequences : UInt16*
        lex_modes : UInt16*
        lex_fn : Lexer*, UInt16 -> Bool
        keyword_lex_fn : Lexer*, UInt16 -> Bool
        keyword_capture_token : UInt16
        external_scanner : ExternalScanner
        primary_state_ids : UInt16*
        name : UInt8*
        reserved_words : UInt16*
        max_reserved_word_set_size : UInt16
        supertype_count : UInt32
        supertype_symbols : UInt16*
        supertype_map_slices : UInt16*
        supertype_map_entries : UInt16*
        metadata : Metadata
      end
    end

    # A generated lex function: `ts_lex` or `ts_lex_keywords` of `parser.c`.
    alias LexFunction = Proc(Lib::Lexer*, UInt16, Bool)

    # Parse action kinds in the generated `parse_actions` table; each slot is `ACTION_WIDTH` words, the kind first.
    # The first four equal the `TSParseActionType` values.
    SHIFT        = 0_u16
    REDUCE       = 1_u16
    ACCEPT       = 2_u16
    RECOVER      = 3_u16
    ENTRY        = 4_u16
    ACTION_WIDTH =     5
    FIELD_WIDTH  =     3
    UNUSED_TABLE = Slice(UInt16).empty

    # Whether *lookahead* lies in one of *ranges*, sorted `start, end` pairs; the `set_contains` of `parser.h`.
    def self.set_contains?(ranges : Slice(Int32), lookahead : Int32) : Bool
      index = 0
      size = ranges.size // 2
      while size > 1
        half = size // 2
        middle = index + half
        return true if ranges.unsafe_fetch(middle * 2) <= lookahead <= ranges.unsafe_fetch(middle * 2 + 1)
        index = middle if lookahead > ranges.unsafe_fetch(middle * 2 + 1)
        size -= half
      end
      ranges.unsafe_fetch(index * 2) <= lookahead <= ranges.unsafe_fetch(index * 2 + 1)
    end

    # Builds the `TSLanguage` for the generated tables. The language lives for the rest of the process.
    #
    # Encodings: *parse_actions* has `ACTION_WIDTH` words per slot (kind, then `count, reusable` for `ENTRY`,
    # `state, extra, repetition` for `SHIFT`, `symbol, child_count, dynamic_precedence, production_id` for `REDUCE`);
    # *field_map_entries* has `field_id, child_index, inherited` triples; *symbol_metadata* has `visible, named,
    # supertype` byte triples; *field_map_slices* and *supertype_map_slices* have `index, length` pairs; *lex_modes*
    # has the fields of `TSLexMode` (ABI 14) or `TSLexerMode` (ABI 15) per state.
    def self.language(*, name : String, abi_version : Int32, symbol_count : Int32, alias_count : Int32,
                      token_count : Int32, state_count : Int32, large_state_count : Int32,
                      production_id_count : Int32, field_count : Int32, max_alias_sequence_length : Int32,
                      parse_table : Slice(UInt16), small_parse_table : Slice(UInt16),
                      small_parse_table_map : Slice(UInt32), parse_actions : Slice(UInt16),
                      symbol_names : Array(String?), field_names : Array(String?) = [nil] of String?,
                      field_map_slices : Slice(UInt16) = UNUSED_TABLE,
                      field_map_entries : Slice(UInt16) = UNUSED_TABLE,
                      symbol_metadata : Slice(UInt8), public_symbol_map : Slice(UInt16), alias_map : Slice(UInt16),
                      alias_sequences : Slice(UInt16), lex_modes : Slice(UInt16), lex_fn : LexFunction,
                      primary_state_ids : Slice(UInt16), keyword_lex_fn : LexFunction? = nil,
                      keyword_capture_token : Int32 = 0, language_name : String? = nil,
                      reserved_words : Slice(UInt16) = UNUSED_TABLE, max_reserved_word_set_size : Int32 = 0,
                      supertype_count : Int32 = 0, supertype_symbols : Slice(UInt16) = UNUSED_TABLE,
                      supertype_map_slices : Slice(UInt16) = UNUSED_TABLE,
                      supertype_map_entries : Slice(UInt16) = UNUSED_TABLE,
                      metadata : Tuple(Int32, Int32, Int32) = {0, 0, 0}, external_token_count : Int32 = 0,
                      external_states : Slice(UInt8) = Slice(UInt8).empty,
                      external_symbol_map : Slice(UInt16) = UNUSED_TABLE,
                      external_scanner : Tuple(Void*, Void*, Void*, Void*, Void*)? = nil) : TreeSitter::Language
      language = Pointer(Lib::Language).malloc(1)
      value = language.value
      value.abi_version = abi_version.to_u32
      value.symbol_count = symbol_count.to_u32
      value.alias_count = alias_count.to_u32
      value.token_count = token_count.to_u32
      value.state_count = state_count.to_u32
      value.large_state_count = large_state_count.to_u32
      value.production_id_count = production_id_count.to_u32
      value.field_count = field_count.to_u32
      value.max_alias_sequence_length = max_alias_sequence_length.to_u16
      value.parse_table = parse_table.to_unsafe
      value.small_parse_table = small_parse_table.to_unsafe
      value.small_parse_table_map = small_parse_table_map.to_unsafe
      value.parse_actions = actions(parse_actions)
      value.symbol_names = strings(symbol_names)
      value.field_names = strings(field_names)
      value.field_map_slices = field_map_slices.to_unsafe
      value.field_map_entries = fields(field_map_entries)
      value.symbol_metadata = symbol_metadata.to_unsafe
      value.public_symbol_map = public_symbol_map.to_unsafe
      value.alias_map = alias_map.to_unsafe
      value.alias_sequences = alias_sequences.to_unsafe
      value.lex_modes = lex_modes.to_unsafe
      value.lex_fn = lex_fn
      keyword_lex_fn.try { |function| value.keyword_lex_fn = function }
      value.keyword_capture_token = keyword_capture_token.to_u16
      value.primary_state_ids = primary_state_ids.to_unsafe
      value.name = language_name.try(&.to_unsafe) || Pointer(UInt8).null
      value.reserved_words = reserved_words.to_unsafe
      value.max_reserved_word_set_size = max_reserved_word_set_size.to_u16
      value.supertype_count = supertype_count.to_u32
      value.supertype_symbols = supertype_symbols.to_unsafe
      value.supertype_map_slices = supertype_map_slices.to_unsafe
      value.supertype_map_entries = supertype_map_entries.to_unsafe
      value.metadata = Lib::Metadata.new(major_version: metadata[0].to_u8, minor_version: metadata[1].to_u8,
        patch_version: metadata[2].to_u8)
      if functions = external_scanner
        value.external_token_count = external_token_count.to_u32
        value.external_scanner = Lib::ExternalScanner.new(states: external_states.to_unsafe.as(Bool*),
          symbol_map: external_symbol_map.to_unsafe, create: functions[0], destroy: functions[1], scan: functions[2],
          serialize: functions[3], deserialize: functions[4])
      end
      language.value = value
      TreeSitter::Language.new(language.as(Void*), name)
    end

    private def self.actions(words : Slice(UInt16)) : Lib::ParseActionEntry*
      count = words.size // ACTION_WIDTH
      actions = Pointer(Lib::ParseActionEntry).malloc(count)
      count.times do |index|
        word = words[index * ACTION_WIDTH, ACTION_WIDTH]
        entry = Lib::ParseActionEntry.new
        case word[0]
        when ENTRY
          entry.entry = Lib::Entry.new(count: word[1].to_u8, reusable: word[2] != 0)
        when SHIFT
          entry.shift = Lib::Shift.new(type: SHIFT.to_u8, state: word[1], extra: word[2] != 0, repetition: word[3] != 0)
        when REDUCE
          entry.reduce = Lib::Reduce.new(type: REDUCE.to_u8, symbol: word[1], child_count: word[2].to_u8,
            dynamic_precedence: word[3].to_i16!, production_id: word[4])
        else
          entry.type = word[0].to_u8
        end
        actions[index] = entry
      end
      actions
    end

    private def self.fields(words : Slice(UInt16)) : Lib::FieldMapEntry*
      count = words.size // FIELD_WIDTH
      entries = Pointer(Lib::FieldMapEntry).malloc(count)
      count.times do |index|
        entries[index] = Lib::FieldMapEntry.new(field_id: words[index * FIELD_WIDTH],
          child_index: words[index * FIELD_WIDTH + 1].to_u8, inherited: words[index * FIELD_WIDTH + 2] != 0)
      end
      entries
    end

    private def self.strings(values : Array) : UInt8**
      pointers = Pointer(UInt8*).malloc(values.size)
      values.each_with_index { |text, index| pointers[index] = text.try(&.to_unsafe) || Pointer(UInt8).null }
      pointers
    end
  end
end
