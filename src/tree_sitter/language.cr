# src/tree_sitter/language.cr

require "semantic_version"

module TreeSitter
  # A grammar: the parse tables a `Parser` uses. Load one from a shared library with `Language.load`, or wrap the
  # pointer a linked `tree_sitter_<name>` function returns. Loaded libraries stay open for the life of the process.
  class Language
    # Oldest grammar ABI version this library parses.
    MIN_ABI = 13
    # Newest grammar ABI version this library parses.
    MAX_ABI = 15

    # The kinds of grammar symbol.
    enum SymbolType
      # A named node type (`pair`).
      Regular
      # An anonymous token (`","`).
      Anonymous
      # A supertype, a hidden rule grouping other types (`_expression`).
      Supertype
      # A rule the grammar keeps out of the tree.
      Auxiliary
    end

    # The name given when loading, or the grammar's own name (ABI 15).
    getter name : String?

    # Directories searched by `Language.find`, in order. Defaults to the per-user and system library directories;
    # replace or reorder the array to configure lookup.
    class_property directories : Array(String) = [
      File.join(Path.home.to_s, ".local", "lib"),
      "/usr/local/lib",
      "/usr/local/lib64",
      "/usr/lib",
      "/usr/lib64",
    ]

    # Finds the shared library for grammar *name* in `directories`, looking for `libtree-sitter-<name>.so` and
    # `<name>.so` in each directory; returns its path, or `nil` when no library exists.
    def self.find(name : String) : String?
      directories.each do |directory|
        {"libtree-sitter-#{name}.so", "#{name}.so"}.each do |filename|
          path = File.join(directory, filename)
          return path if File.file?(path)
        end
      end
      nil
    end

    # Finds and loads grammar *name* from `directories`; raises `Error` when no matching shared library exists.
    def self.load(name : String) : Language
      path = find(name) || raise Error.new("cannot find grammar #{name}; searched: #{directories.join(", ")}")
      load(path, name)
    end

    # Wraps *pointer*, the result of a grammar's `tree_sitter_<name>()`; raises `Error` for a null pointer or an
    # unsupported ABI version.
    def initialize(@pointer : Void*, @name : String? = nil)
      raise Error.new("null grammar #{@name}") if @pointer.null?
      abi = abi_version
      raise Error.new("grammar #{@name} has ABI #{abi}, supported: #{MIN_ABI}..#{MAX_ABI}") unless MIN_ABI <= abi <= MAX_ABI
      @name ||= LibTreeSitter.ts_language_name(@pointer).try { |pointer| String.new(pointer) unless pointer.null? }
    end

    # Opens the shared library at *path* and calls its *symbol* (by default `tree_sitter_<name>`, dashes as
    # underscores); raises `Error` when the library or the symbol is missing.
    def self.load(path : String, name : String, symbol : String = "tree_sitter_#{name.tr("-", "_")}") : Language
      handle = LibC.dlopen(path, LibC::RTLD_NOW | LibC::RTLD_LOCAL)
      raise Error.new("cannot open #{path}: #{dl_error}") if handle.null?
      entry = LibC.dlsym(handle, symbol)
      raise Error.new("#{path} has no #{symbol}: #{dl_error}") if entry.null?
      new(Proc(Void*).new(entry, Pointer(Void).null).call, name)
    end

    # The grammar's ABI version.
    def abi_version : Int32
      LibTreeSitter.ts_language_abi_version(@pointer).to_i
    end

    # The grammar's version from its `tree-sitter.json`, `nil` before ABI 15 or when unset.
    def version : SemanticVersion?
      metadata = LibTreeSitter.ts_language_metadata(@pointer)
      return nil if metadata.null?
      value = metadata.value
      return nil if value.major_version == 0 && value.minor_version == 0 && value.patch_version == 0
      SemanticVersion.new(value.major_version.to_i, value.minor_version.to_i, value.patch_version.to_i)
    end

    # Number of node types, named and anonymous, including hidden ones.
    def symbol_count : Int32
      LibTreeSitter.ts_language_symbol_count(@pointer).to_i
    end

    # Number of parse states.
    def state_count : Int32
      LibTreeSitter.ts_language_state_count(@pointer).to_i
    end

    # Number of fields; field ids run from 1 to this count.
    def field_count : Int32
      LibTreeSitter.ts_language_field_count(@pointer).to_i
    end

    # The symbol of `ERROR` nodes.
    ERROR_SYMBOL = 65535

    # The node type name of *symbol* (`Node#symbol`; `"ERROR"` for `ERROR_SYMBOL`), `nil` when out of range.
    def symbol_name(symbol : Int32) : String?
      return nil unless symbol?(symbol)
      pointer = LibTreeSitter.ts_language_symbol_name(@pointer, symbol.to_u16)
      pointer.null? ? nil : String.new(pointer)
    end

    # The kind of *symbol*, `nil` when out of range.
    def symbol_type(symbol : Int32) : SymbolType?
      return nil unless symbol?(symbol)
      SymbolType.new(LibTreeSitter.ts_language_symbol_type(@pointer, symbol.to_u16).value)
    end

    # The symbol of the node type *name*, named or anonymous as *named* says; `nil` when the grammar has none.
    # `"ERROR"` gives `ERROR_SYMBOL`.
    def symbol(name : String, named : Bool = true) : Int32?
      return ERROR_SYMBOL if name == "ERROR"
      symbol = LibTreeSitter.ts_language_symbol_for_name(@pointer, name, name.bytesize.to_u32, named).to_i
      symbol == 0 || symbol == ERROR_SYMBOL ? nil : symbol
    end

    # The id of field *name*, `nil` when the grammar has no such field.
    def field_id(name : String) : Int32?
      id = LibTreeSitter.ts_language_field_id_for_name(@pointer, name, name.bytesize.to_u32).to_i
      id == 0 ? nil : id
    end

    # The name of field *id*, `nil` when out of range.
    def field_name(id : Int32) : String?
      return nil unless 1 <= id <= field_count
      pointer = LibTreeSitter.ts_language_field_name_for_id(@pointer, id.to_u16)
      pointer.null? ? nil : String.new(pointer)
    end

    # The supertype symbols (ABI 15).
    def supertypes : Array(Int32)
      count = 0_u32
      pointer = LibTreeSitter.ts_language_supertypes(@pointer, pointerof(count))
      symbols(pointer, count)
    end

    # The symbols grouped under *supertype* (ABI 15); empty when it is not a supertype.
    def subtypes(supertype : Int32) : Array(Int32)
      return [] of Int32 unless 0 <= supertype < symbol_count
      count = 0_u32
      pointer = LibTreeSitter.ts_language_subtypes(@pointer, supertype.to_u16, pointerof(count))
      symbols(pointer, count)
    end

    # The parse state after *state* reads *symbol*, as in `Node#parse_state` and `Node#next_parse_state`; 0 when
    # there is none or either is out of range.
    def next_state(state : Int32, symbol : Int32) : Int32
      return 0 unless 0 <= state < state_count && symbol?(symbol)
      LibTreeSitter.ts_language_next_state(@pointer, state.to_u16, symbol.to_u16).to_i
    end

    # The symbols valid next in parse *state*, for completion and error messages; empty for an invalid state.
    #
    # ```
    # names = language.valid_symbols(error_node.parse_state).compact_map { |symbol| language.symbol_name(symbol) }
    # ```
    def valid_symbols(state : Int32) : Array(Int32)
      found = [] of Int32
      TreeSitter.allocating
      iterator = LibTreeSitter.ts_lookahead_iterator_new(@pointer, state.to_u16)
      return found if iterator.null?
      begin
        while LibTreeSitter.ts_lookahead_iterator_next(iterator)
          found << LibTreeSitter.ts_lookahead_iterator_current_symbol(iterator).to_i
        end
      ensure
        LibTreeSitter.ts_lookahead_iterator_delete(iterator)
      end
      found
    end

    # :nodoc:
    def to_unsafe : Void*
      @pointer
    end

    # Whether *symbol* is one of the grammar's symbols or a builtin error symbol (65534 is `_ERROR`).
    private def symbol?(symbol : Int32) : Bool
      0 <= symbol < symbol_count || symbol == ERROR_SYMBOL || symbol == ERROR_SYMBOL - 1
    end

    private def symbols(pointer : UInt16*, count : UInt32) : Array(Int32)
      return [] of Int32 if pointer.null?
      Array(Int32).new(count.to_i) { |index| pointer[index].to_i }
    end

    private def self.dl_error : String
      message = LibC.dlerror
      message.null? ? "unknown error" : String.new(message)
    end
  end
end
