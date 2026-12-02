# src/tree_sitter/query.cr

module TreeSitter
  # One captured node of a query match: the node, its capture `id` and `name` (`"keyword"`, `"function.outer"`) and
  # the index of the `pattern` that matched.
  record Capture, node : Node, id : Int32, name : String, pattern : Int32

  # One match of a query pattern with all of its captures.
  record Match, pattern : Int32, captures : Array(Capture) do
    # The first node captured as *name*.
    def [](name : String) : Node?
      @captures.find(&.name.==(name)).try(&.node)
    end

    # Every node captured as *name*, for quantified captures.
    def nodes(name : String) : Array(Node)
      @captures.compact_map { |capture| capture.name == name ? capture.node : nil }
    end
  end

  # The text a query run covers: an exclusive or inclusive range of bytes or of `Point`s.
  alias QueryRange = Range(Int32, Int32) | Range(Point, Point)

  # A compiled query (S-expression patterns with `@captures` and predicates) for one `Language`. Run it over a node
  # with `each_capture` (captures in text order, for highlighting) or `each_match` (whole matches).
  class Query
    # How often a capture may occur in a pattern.
    enum Quantifier
      Zero
      ZeroOrOne
      ZeroOrMore
      One
      OneOrMore
    end

    # A `#is?` or `#is-not?` property test (`(#is-not? local)`, `(#is? @x property value)`), which the query records
    # for its consumer, such as `Highlighter`, rather than checking.
    record PropertyPredicate, key : String, value : String?, capture : String?, positive : Bool

    # A directive other than `#set!` (`(#strip! @doc "^//")`, `(#select-adjacent! @doc @name)`), recorded for its
    # consumer: the names of its *captures* and its string *values*, in order.
    record Directive, name : String, captures : Array(String), values : Array(String)

    # The grammar the query was compiled for.
    getter language : Language
    # Capture names by id.
    getter capture_names : Array(String)
    # Number of patterns.
    getter pattern_count : Int32
    # The most matches a run keeps in progress at once, `nil` for the library's limit; see `#exceeded_match_limit?`.
    getter match_limit : Int32? = nil
    # Whether the last `#each_capture` or `#each_match` dropped matches because it reached `#match_limit`.
    getter? exceeded_match_limit = false
    # The deepest a pattern's first node may start below the node a run starts on, `nil` for no limit; 0 matches only
    # patterns starting at that node.
    property max_start_depth : Int32? = nil
    # How long a run may take before it stops early, `nil` for no limit; see `#timed_out?`.
    property timeout : Time::Span? = nil
    # Whether the last run stopped early because it reached `#timeout`.
    getter? timed_out = false

    # Compiles *source*; raises `QueryError` where the grammar rejects it.
    def initialize(@language : Language, source : String)
      offset = 0_u32
      kind = LibTreeSitter::QueryError::None
      TreeSitter.allocating
      @pointer = LibTreeSitter.ts_query_new(@language, source, source.bytesize.to_u32, pointerof(offset), pointerof(kind))
      raise QueryError.new(offset.to_i, QueryError::Kind.new(kind.value), source) if @pointer.null?
      @capture_names = Array.new(LibTreeSitter.ts_query_capture_count(@pointer).to_i) do |id|
        length = 0_u32
        String.new(LibTreeSitter.ts_query_capture_name_for_id(@pointer, id.to_u32, pointerof(length)), length)
      end
      @pattern_count = LibTreeSitter.ts_query_pattern_count(@pointer).to_i
      @predicates = Array(Array(Predicate)).new(@pattern_count) { |pattern| Predicate.list(@pointer, pattern) }
      settings = Array.new(@pattern_count) { |pattern| Predicate.settings(@pointer, pattern, @capture_names) }
      @properties = settings.map { |list| list.to_h { |(_, key, value)| {key, value} } }
      @shared_properties = settings.map do |list|
        list.compact_map { |(capture, key, value)| {key, value} unless capture }.to_h
      end
      @capture_properties = settings.map_with_index do |list, pattern|
        scoped = {} of String => Hash(String, String)
        list.each do |(capture, key, value)|
          next unless capture
          (scoped[capture] ||= @shared_properties[pattern].dup)[key] = value
        end
        scoped
      end
      @property_predicates = Array(Array(PropertyPredicate)).new(@pattern_count) do |pattern|
        Predicate.property_predicates(@pointer, pattern, @capture_names)
      end
      @directives = Array(Array(Directive)).new(@pattern_count) { |pattern| Predicate.directives(@pointer, pattern, @capture_names) }
      @calls = Array(Array(Predicate::Call)).new(@pattern_count) { [] of Predicate::Call }
    end

    @custom = {} of String => Proc(Array(Node), Array(String), Source, Bool)
    @properties : Array(Hash(String, String))
    @shared_properties : Array(Hash(String, String))
    @capture_properties : Array(Hash(String, Hash(String, String)))

    # Evaluates the predicate *name* (`"is?"`, `"has-type?"`) with the block in later runs, in place of a built-in
    # predicate of that name or of skipping an unknown one. The block receives the nodes of the predicate's first
    # capture in the match (empty when it names none or the match lacks it), its string arguments and the text, and
    # returns whether the match passes.
    #
    # ```
    # query.predicate("is?") { |_nodes, arguments, _source| arguments.first? != "local" }
    # query.predicate("starts-with?") do |nodes, arguments, source|
    #   nodes.all? { |node| source.text(node.start_byte, node.end_byte).starts_with?(arguments[0]) }
    # end
    # ```
    def predicate(name : String, &block : Array(Node), Array(String), Source -> Bool) : Nil
      @custom[name] = block
      names = @custom.keys
      @pattern_count.times do |pattern|
        @predicates[pattern] = Predicate.list(@pointer, pattern, names)
        @calls[pattern] = Predicate.calls(@pointer, pattern, names)
      end
    end

    # :nodoc:
    # Compiles *first* and *second* as one query, *first*'s patterns first, and returns it with the index of
    # *second*'s first pattern. A `QueryError` offset counts from the start of the part holding the error.
    def self.join(language : Language, first : String, second : String) : {Query, Int32}
      boundary = first.bytesize + 1
      query = begin
        new(language, "#{first}\n#{second}")
      rescue error : QueryError
        raise error if error.offset < boundary
        raise QueryError.new(error.offset - boundary, error.kind, second)
      end
      split = (0...query.pattern_count).find { |pattern| query.pattern_range(pattern).begin >= boundary }
      {query, split || query.pattern_count}
    end

    # Sets `#match_limit`; raises `ArgumentError` when *limit* is below 1.
    def match_limit=(limit : Int32?) : Int32?
      raise ArgumentError.new("match limit must be at least 1") if limit && limit < 1
      @match_limit = limit
    end

    # :nodoc:
    def predicates(pattern : Int32) : Array(Predicate)
      @predicates[pattern]
    end

    # The `#set!` properties of *pattern* (`injection.language` → `"lua"`); a key set without a value maps to `""`.
    def properties(pattern : Int32) : Hash(String, String)
      @properties[pattern]
    end

    # The `#set!` properties of *pattern* that apply to *capture*: those set for the whole pattern and those set for
    # the capture with `(#set! @capture key value)`, which win.
    def properties(pattern : Int32, capture : String) : Hash(String, String)
      @capture_properties[pattern][capture]? || @shared_properties[pattern]
    end

    # The `#is?` and `#is-not?` tests of *pattern*.
    def property_predicates(pattern : Int32) : Array(PropertyPredicate)
      @property_predicates[pattern]
    end

    # The directives of *pattern* other than `#set!`.
    def directives(pattern : Int32) : Array(Directive)
      @directives[pattern]
    end

    # The bytes of *pattern* in the query source.
    def pattern_range(pattern : Int32) : Range(Int32, Int32)
      from = LibTreeSitter.ts_query_start_byte_for_pattern(@pointer, pattern.to_u32).to_i
      from...LibTreeSitter.ts_query_end_byte_for_pattern(@pointer, pattern.to_u32).to_i
    end

    # Whether *pattern* has a single root node.
    def rooted?(pattern : Int32) : Bool
      LibTreeSitter.ts_query_is_pattern_rooted(@pointer, pattern.to_u32)
    end

    # Whether *pattern* can match more than one top-level sibling sequence, so a range limit may miss it.
    def non_local?(pattern : Int32) : Bool
      LibTreeSitter.ts_query_is_pattern_non_local(@pointer, pattern.to_u32)
    end

    # Whether the pattern step at *byte* in the query source always matches once the steps before it have.
    def guaranteed_at?(byte : Int32) : Bool
      LibTreeSitter.ts_query_is_pattern_guaranteed_at_step(@pointer, byte.to_u32)
    end

    # How often *capture* occurs in *pattern*; `Quantifier::Zero` when it does not.
    def quantifier(pattern : Int32, capture : String) : Quantifier
      id = @capture_names.index(capture) || return Quantifier::Zero
      Quantifier.new(LibTreeSitter.ts_query_capture_quantifier_for_id(@pointer, pattern.to_u32, id.to_u32).value)
    end

    # Stops returning *capture* from every pattern, for good; matching is faster when a caller ignores a capture.
    def disable_capture(capture : String) : Nil
      LibTreeSitter.ts_query_disable_capture(@pointer, capture, capture.bytesize.to_u32)
    end

    # Stops matching *pattern*, for good.
    def disable_pattern(pattern : Int32) : Nil
      LibTreeSitter.ts_query_disable_pattern(@pointer, pattern.to_u32)
    end

    # Yields every capture under *node* in text order, within the byte or point *range* when given, skipping matches whose
    # predicates fail on the text read from *source*. With *containing*, only matches whose captured nodes all lie
    # within it count.
    def each_capture(node : Node, source : Source, range : QueryRange? = nil, *, containing : QueryRange? = nil,
                     & : Capture ->) : Nil
      each_capture_in_match(node, source, range, containing) { |capture| yield capture }
    end

    # `each_capture`, also yielding every capture of the match that holds the capture.
    protected def each_capture_in_match(node : Node, source : Source, range : QueryRange?, containing : QueryRange?,
                                        & : Capture, Slice(LibTreeSitter::QueryCapture) ->) : Nil
      run(node, range) do |cursor|
        match = LibTreeSitter::QueryMatch.new
        index = 0_u32
        last = UInt32::MAX
        passed = false
        while LibTreeSitter.ts_query_cursor_next_capture(cursor, pointerof(match), pointerof(index))
          unless match.id == last
            last = match.id
            passed = passes?(match, node.tree, source) && contained?(match, containing)
          end
          next unless passed
          raw = match.captures[index]
          yield Capture.new(Node.new(raw.node, node.tree), raw.index.to_i, @capture_names[raw.index], match.pattern_index.to_i),
            Slice.new(match.captures, match.capture_count.to_i)
        end
      end
    end

    # `each_capture` over the text of a string.
    def each_capture(node : Node, source : String, range : QueryRange? = nil, *, containing : QueryRange? = nil,
                     & : Capture ->) : Nil
      each_capture(node, StringSource.new(source), range, containing: containing) { |capture| yield capture }
    end

    # Yields every match under *node*, within the byte or point *range* when given, whose predicates pass on *source*.
    # With *containing*, only matches whose captured nodes all lie within it count.
    def each_match(node : Node, source : Source, range : QueryRange? = nil, *, containing : QueryRange? = nil,
                   & : Match ->) : Nil
      run(node, range) do |cursor|
        match = LibTreeSitter::QueryMatch.new
        while LibTreeSitter.ts_query_cursor_next_match(cursor, pointerof(match))
          next unless passes?(match, node.tree, source) && contained?(match, containing)
          captures = Array(Capture).new(match.capture_count.to_i) do |index|
            raw = match.captures[index]
            Capture.new(Node.new(raw.node, node.tree), raw.index.to_i, @capture_names[raw.index], match.pattern_index.to_i)
          end
          yield Match.new(match.pattern_index.to_i, captures)
        end
      end
    end

    # `each_match` over the text of a string.
    def each_match(node : Node, source : String, range : QueryRange? = nil, *, containing : QueryRange? = nil,
                   & : Match ->) : Nil
      each_match(node, StringSource.new(source), range, containing: containing) { |match| yield match }
    end

    # :nodoc:
    def to_unsafe : Void*
      @pointer
    end

    # :nodoc:
    def finalize
      LibTreeSitter.ts_query_delete(@pointer)
    end

    private def passes?(match : LibTreeSitter::QueryMatch, tree : Tree, source : Source) : Bool
      predicates = @predicates[match.pattern_index]
      calls = @calls[match.pattern_index]
      return true if predicates.empty? && calls.empty?
      captures = Slice.new(match.captures, match.capture_count.to_i)
      predicates.all?(&.satisfied?(captures, tree, source)) && calls.all? do |call|
        nodes = call.capture.try do |id|
          captures.compact_map { |entry| Node.new(entry.node, tree) if entry.index == id }
        end
        @custom[call.name].call(nodes || [] of Node, call.values, source)
      end
    end

    # Emulates the containing range of Tree-sitter 0.26, which the vendored runtime lacks.
    private def contained?(match : LibTreeSitter::QueryMatch, containing : QueryRange?) : Bool
      return true unless containing
      match.capture_count.times.all? do |index|
        raw = match.captures[index].node
        case containing
        in Range(Int32, Int32)
          stop = containing.excludes_end? ? containing.end : containing.end + 1
          containing.begin <= LibTreeSitter.ts_node_start_byte(raw) && LibTreeSitter.ts_node_end_byte(raw) <= stop
        in Range(Point, Point)
          start = Point.of(LibTreeSitter.ts_node_start_point(raw))
          finish = Point.of(LibTreeSitter.ts_node_end_point(raw))
          stop = containing.excludes_end? ? containing.end : Point.new(containing.end.row, containing.end.column + 1)
          containing.begin <= start && finish <= stop
        end
      end
    end

    private def run(node : Node, range : QueryRange?, & : Void* ->) : Nil
      cursor = LibTreeSitter.ts_query_cursor_new
      @exceeded_match_limit = false
      @timed_out = false
      deadline = nil
      begin
        case range
        in Range(Int32, Int32)
          stop = range.excludes_end? ? range.end : range.end + 1
          LibTreeSitter.ts_query_cursor_set_byte_range(cursor, range.begin.to_u32, stop.to_u32)
        in Range(Point, Point)
          stop = range.excludes_end? ? range.end : Point.new(range.end.row, range.end.column + 1)
          LibTreeSitter.ts_query_cursor_set_point_range(cursor, range.begin.to_lib, stop.to_lib)
        in Nil
        end
        @match_limit.try { |limit| LibTreeSitter.ts_query_cursor_set_match_limit(cursor, limit.to_u32) }
        @max_start_depth.try { |depth| LibTreeSitter.ts_query_cursor_set_max_start_depth(cursor, depth.to_u32) }
        if timeout = @timeout
          deadline = Deadline.new(Time.instant + timeout)
          options = LibTreeSitter::QueryCursorOptions.new(payload: deadline.as(Void*),
            progress_callback: ->(state : LibTreeSitter::QueryCursorState*) {
              state.value.payload.as(Deadline).passed?
            })
          LibTreeSitter.ts_query_cursor_exec_with_options(cursor, @pointer, node.to_unsafe, pointerof(options))
        else
          LibTreeSitter.ts_query_cursor_exec(cursor, @pointer, node.to_unsafe)
        end
        yield cursor
      ensure
        @timed_out = deadline.try(&.hit?) || false
        @exceeded_match_limit = LibTreeSitter.ts_query_cursor_did_exceed_match_limit(cursor)
        LibTreeSitter.ts_query_cursor_delete(cursor)
      end
    end

    # The end of a timed run; remembers whether the run reached it.
    private class Deadline
      getter? hit = false

      def initialize(@at : Time::Instant)
      end

      def passed? : Bool
        @hit = Time.instant >= @at
      end
    end
  end
end
