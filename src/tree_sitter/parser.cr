# src/tree_sitter/parser.cr

module TreeSitter
  # Parses text with one `Language` into a `Tree`. Passing the previous tree, edited with `Tree#edit`, makes the parse
  # incremental. A parser is not safe to share between threads; use one per fiber that parses.
  class Parser
    # The text encodings a parse reads. Offsets stay byte offsets in every encoding.
    enum Encoding
      UTF8
      UTF16LE
      UTF16BE
    end

    # The kinds of message the parser logs.
    enum LogType
      Parse
      Lex
    end

    # Decodes one code point from the start of the given bytes; returns the code point (-1 for an invalid sequence)
    # and the number of bytes it took.
    alias Decoder = Bytes -> {Int32, Int32}

    # Receives a log message and its kind.
    alias LogHandler = LogType, String -> Nil

    # The grammar in use.
    getter language : Language

    # The handler that receives the parser's log messages, if any.
    getter logger : LogHandler? = nil

    # Keeps the boxed handler the library holds alive.
    @logger_box = Pointer(Void).null
    @reader_box = Pointer(Void).null
    @cancel_box = Pointer(Void).null

    # The decoder of the parse running on this thread; set on each read so a decoder needs no payload.
    @[ThreadLocal]
    @@decoder : Decoder? = nil

    # A parser for *language*; raises `Error` when the library rejects the grammar.
    def initialize(@language : Language)
      TreeSitter.allocating
      @pointer = LibTreeSitter.ts_parser_new
      self.language = @language
    end

    # Switches the grammar; raises `Error` when the library rejects it.
    def language=(language : Language) : Language
      raise Error.new("parser rejected grammar #{language.name}") unless LibTreeSitter.ts_parser_set_language(@pointer, language)
      @language = language
    end

    # Parses *text*, reusing the unchanged parts of *old_tree*.
    def parse(text : String, old_tree : Tree? = nil) : Tree
      tree(LibTreeSitter.ts_parser_parse_string(@pointer, old(old_tree), text, text.bytesize.to_u32))
    end

    # Parses *text* in *encoding*, reusing the unchanged parts of *old_tree*.
    #
    # ```
    # tree = parser.parse("[1, 2]".encode("UTF-16LE"), encoding: :utf16_le)
    # ```
    def parse(text : Bytes, old_tree : Tree? = nil, *, encoding : Encoding = Encoding::UTF8) : Tree
      raw = LibTreeSitter::InputEncoding.new(encoding.value)
      tree(LibTreeSitter.ts_parser_parse_string_encoding(@pointer, old(old_tree), text, text.size.to_u32, raw))
    end

    # Parses text read in chunks: the block gets a byte offset and its `Point` and returns the bytes from there (any
    # length, an empty slice at the end). Each chunk must stay unchanged until the next call; the parser keeps the
    # last one alive.
    #
    # ```
    # tree = parser.parse { |_byte, point| point.row < lines.size ? lines[point.row].to_slice[point.column..] : Bytes.empty }
    # ```
    def parse(old_tree : Tree? = nil, *, encoding : Encoding = Encoding::UTF8, &read : Int32, Point -> Bytes) : Tree
      reader = Reader.new(read)
      tree(LibTreeSitter.ts_parser_parse(@pointer, old(old_tree), input(reader, encoding)))
    end

    # Parses chunks like `parse(old_tree, &read)` in a custom encoding that *decoder* reads.
    #
    # ```
    # latin1 = ->(bytes : Bytes) { {bytes[0].to_i32, 1} }
    # tree = parser.parse(decoder: latin1) { |byte| byte < text.size ? text[byte..] : Bytes.empty }
    # ```
    def parse(old_tree : Tree? = nil, *, decoder : Decoder, &read : Int32, Point -> Bytes) : Tree
      reader = Reader.new(read, decoder)
      tree(LibTreeSitter.ts_parser_parse(@pointer, old(old_tree), input(reader, nil)))
    end

    # Parses like `parse(old_tree, &read)`, asking *cancel* with the byte reached as it goes; returns `nil` when
    # *cancel* returned `true`, and the next parse starts over.
    def parse(old_tree : Tree?, *, cancel : Int32 -> Bool, encoding : Encoding = Encoding::UTF8,
              &read : Int32, Point -> Bytes) : Tree?
      reader = Reader.new(read)
      # The C parser keeps the options in memory the GC does not scan; the ivar keeps the box alive meanwhile.
      @cancel_box = box = Box.box(cancel)
      options = LibTreeSitter::ParseOptions.new(payload: box,
        progress_callback: ->(state : LibTreeSitter::ParseState*) {
          Box(Int32 -> Bool).unbox(state.value.payload).call(state.value.current_byte_offset.to_i)
        })
      pointer = LibTreeSitter.ts_parser_parse_with_options(@pointer, old(old_tree), input(reader, encoding), options)
      @cancel_box = Pointer(Void).null
      return Tree.new(pointer, @language) unless pointer.null?
      LibTreeSitter.ts_parser_reset(@pointer)
      nil
    end

    # Parses *text* like `parse(text, old_tree)`, but gives up once *timeout* has passed and returns `nil`, so a
    # grammar whose error recovery explodes on some input cannot take unbounded time or memory.
    def parse(text : String, old_tree : Tree? = nil, *, timeout : Time::Span) : Tree?
      started = Time.instant
      bytes = text.to_slice
      parse(old_tree, cancel: ->(_byte : Int32) { Time.instant - started > timeout }) do |byte, _point|
        byte < bytes.size ? bytes[byte..] : Bytes.empty
      end
    end

    # Limits the following parses to *regions*, in text order and not overlapping, as for a language embedded in
    # another one's text; an empty array parses everything again. Raises `Error` when the library rejects them.
    def included_regions=(regions : Array(Region)) : Array(Region)
      raw = regions.map(&.to_lib)
      unless LibTreeSitter.ts_parser_set_included_ranges(@pointer, raw.to_unsafe, raw.size.to_u32)
        raise Error.new("parser rejected included regions")
      end
      regions
    end

    # The regions set with `#included_regions=`; one region spanning everything when none were set.
    def included_regions : Array(Region)
      count = 0_u32
      pointer = LibTreeSitter.ts_parser_included_ranges(@pointer, pointerof(count))
      Array(Region).new(count.to_i) { |index| Region.of(pointer[index]) }
    end

    # Sends the parser's log messages to *handler*; `nil` stops logging.
    #
    # ```
    # parser.logger = ->(type : TreeSitter::Parser::LogType, message : String) { STDERR.puts "#{type}: #{message}"; nil }
    # ```
    def logger=(handler : LogHandler?) : LogHandler?
      @logger = handler
      if handler
        @logger_box = Box.box(handler)
        LibTreeSitter.ts_parser_set_logger(@pointer, LibTreeSitter::Logger.new(payload: @logger_box,
          log: ->(payload : Void*, type : LibTreeSitter::LogType, message : UInt8*) {
            Box(LogHandler).unbox(payload).call(LogType.new(type.value), String.new(message))
          }))
      else
        LibTreeSitter.ts_parser_set_logger(@pointer, LibTreeSitter::Logger.new)
        @logger_box = Pointer(Void).null
        @reader_box = Pointer(Void).null
        @cancel_box = Pointer(Void).null
      end
      handler
    end

    # Writes a Graphviz DOT graph of each parse step to *file* during the following parses; `nil` stops.
    def print_dot_graphs(file : IO::FileDescriptor?) : Nil
      # The runtime takes ownership of the descriptor and closes it, so it gets a duplicate.
      file.try(&.flush)
      LibTreeSitter.ts_parser_print_dot_graphs(@pointer, file ? LibTreeSitter.dup(file.fd) : -1)
    end

    # Drops the state of a parse that was stopped, so the next parse starts over.
    def reset : Nil
      LibTreeSitter.ts_parser_reset(@pointer)
    end

    # :nodoc:
    def to_unsafe : Void*
      @pointer
    end

    # :nodoc:
    def finalize
      LibTreeSitter.ts_parser_delete(@pointer)
    end

    private def old(tree : Tree?) : Void*
      tree ? tree.to_unsafe : Pointer(Void).null
    end

    # A nil *encoding* selects the reader's decoder.
    private def input(reader : Reader, encoding : Encoding?) : LibTreeSitter::Input
      raw = encoding ? LibTreeSitter::InputEncoding.new(encoding.value) : LibTreeSitter::InputEncoding::Custom
      # Kept in an ivar: the C parser holds the payload where the GC does not look.
      @reader_box = box = Box.box(reader)
      LibTreeSitter::Input.new(payload: box, encoding: raw,
        decode: ->(bytes : UInt8*, length : UInt32, code_point : Int32*) {
          decoder = @@decoder
          return 0_u32 unless decoder
          value, size = decoder.call(Bytes.new(bytes, length, read_only: true))
          code_point.value = value
          size.to_u32
        },
        read: ->(payload : Void*, byte : UInt32, point : LibTreeSitter::Point, size : UInt32*) {
          source = Box(Reader).unbox(payload)
          chunk = source.call(byte.to_i, Point.of(point))
          # Set after the read block, which may switch fibers, so the lexer decodes this chunk with its decoder.
          @@decoder = source.decoder
          size.value = chunk.size.to_u32
          chunk.to_unsafe
        })
    end

    private def tree(pointer : Void*) : Tree
      raise Error.new("parse did not finish") if pointer.null?
      Tree.new(pointer, @language)
    end

    # Holds the read block and its last chunk, so the chunk's memory outlives the callback.
    private class Reader
      @held = Bytes.empty

      getter decoder : Decoder?

      def initialize(@read : Int32, Point -> Bytes, @decoder : Decoder? = nil)
      end

      def call(byte : Int32, point : Point) : Bytes
        @held = @read.call(byte, point)
      end
    end
  end
end
