# src/tree_sitter/highlight.cr

module TreeSitter
  # A language's highlighting queries, compiled once: `highlights.scm`, and optionally `injections.scm` and
  # `locals.scm`. Call `#configure` with the highlight names a theme knows before highlighting.
  #
  # ```
  # config = TreeSitter::HighlightConfiguration.new(language, File.read("queries/highlights.scm"))
  # config.configure(["keyword", "string", "function"])
  # ```
  class HighlightConfiguration
    # The grammar highlighted.
    getter language : Language
    # The name injections refer to this language by (`injection.language`).
    getter name : String
    # The locals and highlights patterns, locals first.
    getter query : Query
    # The injection patterns.
    getter injection_query : Query
    # The highlight names given to `#configure`, in order; `Highlighter::Start#highlight` indexes them.
    getter highlight_names : Array(String) = [] of String

    # Compiles the queries; raises `QueryError` where the grammar rejects one. *name* defaults to the grammar's own.
    def initialize(@language : Language, highlights : String, injections : String = "", locals : String = "",
                   name : String? = nil)
      @name = name || @language.name || ""
      @query = Query.new(@language, "#{locals}\n#{highlights}")
      @injection_query = Query.new(@language, injections)
      boundary = locals.bytesize + 1
      @highlights_pattern = (0...@query.pattern_count).find { |pattern| @query.pattern_range(pattern).begin >= boundary } ||
                            @query.pattern_count
      @highlight_indices = Array(Int32?).new(@query.capture_names.size, nil)
    end

    # Maps capture names to *names*: a capture gets the name with the most dot-separated parts that all occur in
    # it (`function.builtin` gets `function.builtin`, or `function` when only that is given). Captures that match
    # none are not highlighted.
    def configure(names : Array(String)) : Nil
      @highlight_names = names
      parts = names.map(&.split('.'))
      @highlight_indices = @query.capture_names.map do |capture|
        next nil if capture.starts_with?('_') || capture.starts_with?("local.")
        capture_parts = capture.split('.')
        best = nil
        best_size = 0
        parts.each_with_index do |name_parts, index|
          next unless name_parts.size > best_size && name_parts.all? { |part| capture_parts.includes?(part) }
          best = index
          best_size = name_parts.size
        end
        best
      end
    end

    # :nodoc:
    def highlight_index(capture : Int32) : Int32?
      @highlight_indices[capture]
    end

    # :nodoc:
    def locals_pattern?(pattern : Int32) : Bool
      pattern < @highlights_pattern
    end
  end

  # Turns text into a stream of highlight events with `HighlightConfiguration`s, following
  # `highlights.scm`, local variables (`locals.scm`) and embedded languages (`injections.scm`).
  #
  # ```
  # Highlighter.new.highlight(config, text) { |name| configs[name]? }.each do |event|
  #   case event
  #   in Highlighter::Start then io << %(<span class="#{config.highlight_names[event.highlight]}">)
  #   in Highlighter::Text  then HTML.escape(text.byte_slice(event.start_byte, event.end_byte - event.start_byte), io)
  #   in Highlighter::End   then io << "</span>"
  #   end
  # end
  # ```
  #
  # A node takes the highlight of the first pattern that captures it. A reference to a local variable takes the
  # highlight of its definition; `(#is? local)` and `(#is-not? local)` limit a pattern to nodes that are or are not
  # such references. Injections read the language from an `@injection.language` capture or the
  # `injection.language` property, highlight `@injection.content` nodes without their children unless
  # `injection.include-children` is set, join all matches of a pattern into one document with `injection.combined`,
  # and accept `injection.self` and `injection.parent` for the current and the enclosing language.
  class Highlighter
    # A highlight begins; *highlight* indexes `HighlightConfiguration#highlight_names`.
    record Start, highlight : Int32
    # The innermost open highlight ends.
    record End
    # The text from *start_byte* to *end_byte* (exclusive), inside the open highlights.
    record Text, start_byte : Int32, end_byte : Int32

    # A highlight event.
    alias Event = Start | End | Text

    # Injections nest at most this deep.
    MAX_DEPTH = 32

    private record Span, start_byte : Int32, end_byte : Int32, highlight : Int32, depth : Int32, order : Int32

    private class Local
      getter name : String
      getter range : Range(Int32, Int32)
      property highlight : Int32?

      def initialize(@name : String, @range : Range(Int32, Int32))
      end
    end

    private class Scope
      getter end_byte : Int32
      getter? inherits : Bool
      getter locals = [] of Local

      def initialize(@end_byte : Int32, @inherits : Bool)
      end
    end

    @parser : Parser? = nil

    # Highlights *source*; the block returns the configuration for an injected language name, or `nil` to leave
    # that text to the enclosing language. Events are balanced and their text covers *source* in order.
    def highlight(config : HighlightConfiguration, source : String,
                  &injection : String -> HighlightConfiguration?) : Array(Event)
      lines = line_starts(source)
      spans = [] of Span
      layer(config, nil, source, lines, nil, 0, spans, injection)
      events(spans, source.bytesize)
    end

    # Highlights *source* without injections.
    def highlight(config : HighlightConfiguration, source : String) : Array(Event)
      highlight(config, source) { nil }
    end

    private def parser(language : Language) : Parser
      parser = @parser ||= Parser.new(language)
      parser.language = language unless parser.language.same?(language)
      parser
    end

    private def layer(config : HighlightConfiguration, parent : HighlightConfiguration?, source : String,
                      lines : Array(Int32), regions : Array(Region)?, depth : Int32, spans : Array(Span),
                      injection : String -> HighlightConfiguration?) : Nil
      parser = parser(config.language)
      parser.included_regions = regions || [] of Region
      tree = parser.parse(source)
      parser.included_regions = [] of Region
      highlight_layer(config, tree, source, depth, spans)
      return if depth >= MAX_DEPTH
      injections(config, parent, tree, source, lines, regions, injection) do |child, child_regions|
        layer(child, config, source, lines, child_regions, depth + 1, spans, injection)
      end
    end

    private def highlight_layer(config : HighlightConfiguration, tree : Tree, source : String, depth : Int32,
                                spans : Array(Span)) : Nil
      query = config.query
      scopes = [Scope.new(Int32::MAX, false)]
      references = {} of {Int32, Int32} => Int32?
      pending = nil
      last = nil
      query.each_capture(tree.root, source) do |capture|
        node = capture.node
        range = node.range
        key = {range.begin, range.end}
        while scopes.size > 1 && scopes.last.end_byte <= range.begin
          scopes.pop
        end
        if config.locals_pattern?(capture.pattern)
          case capture.name
          when "local.scope"
            inherits = query.properties(capture.pattern)["local.scope-inherits"]? != "false"
            scopes << Scope.new(range.end, inherits)
          when "local.definition"
            local = Local.new(text(source, range), range)
            scopes.last.locals << local
            pending = local
          when "local.reference"
            references[key] = lookup(scopes, text(source, range))
          end
          next
        end
        next if last == key
        reference = references.has_key?(key)
        next unless query.property_predicates(capture.pattern).all? { |test| test.key != "local" || test.positive == reference }
        last = key
        highlight = references[key]? || config.highlight_index(capture.id)
        next unless highlight
        if (definition = pending) && definition.range == range && definition.highlight.nil?
          definition.highlight = highlight
        end
        spans << Span.new(range.begin, range.end, highlight, depth, spans.size)
      end
    end

    # The highlight of the innermost definition of *name* visible from the scope stack, `nil` when unknown or not
    # highlighted.
    private def lookup(scopes : Array(Scope), name : String) : Int32?
      scopes.reverse_each do |scope|
        scope.locals.reverse_each { |local| return local.highlight if local.name == name }
        break unless scope.inherits?
      end
      nil
    end

    private def injections(config : HighlightConfiguration, parent : HighlightConfiguration?, tree : Tree,
                           source : String, lines : Array(Int32), regions : Array(Region)?,
                           injection : String -> HighlightConfiguration?, & : HighlightConfiguration, Array(Region) ->) : Nil
      query = config.injection_query
      return if query.pattern_count == 0
      combined = {} of Int32 => {HighlightConfiguration, Array(Region)}
      query.each_match(tree.root, source) do |match|
        properties = query.properties(match.pattern)
        target = if properties.has_key?("injection.self")
                   config
                 elsif properties.has_key?("injection.parent")
                   parent || config
                 else
                   name = match["injection.language"].try { |node| text(source, node.range) } ||
                          properties["injection.language"]?
                   name.try { |value| injection.call(value) }
                 end
        next unless target
        children = properties.has_key?("injection.include-children")
        found = match.nodes("injection.content").flat_map { |node| content_regions(node, children, source, lines, regions) }
        if properties.has_key?("injection.combined")
          entry = combined[match.pattern] ||= {target, [] of Region}
          entry[1].concat(found)
        elsif !found.empty?
          yield target, found unless target.same?(config) && regions == found
        end
      end
      combined.each_value do |target, found|
        next if found.empty?
        found.sort_by!(&.start_byte)
        yield target, found unless target.same?(config) && regions == found
      end
    end

    # The node's bytes, without its children unless *children*, within the enclosing layer's *regions*.
    private def content_regions(node : Node, children : Bool, source : String, lines : Array(Int32),
                                regions : Array(Region)?) : Array(Region)
      pieces = [] of {Int32, Int32}
      start = node.start_byte
      unless children
        node.each_child do |child|
          pieces << {start, child.start_byte} if child.start_byte > start
          start = Math.max(start, child.end_byte)
        end
      end
      pieces << {start, node.end_byte} if node.end_byte > start
      if regions
        pieces = pieces.flat_map do |from, to|
          regions.compact_map do |region|
            low = Math.max(from, region.start_byte)
            high = Math.min(to, region.end_byte)
            {low, high} if high > low
          end
        end
      end
      pieces.map { |from, to| Region.new(from, to, point(lines, from), point(lines, to)) }
    end

    private def line_starts(source : String) : Array(Int32)
      starts = [0]
      source.each_byte.with_index { |byte, index| starts << index + 1 if byte == '\n'.ord }
      starts
    end

    private def point(lines : Array(Int32), byte : Int32) : Point
      row = (lines.bsearch_index { |start| start > byte } || lines.size) - 1
      Point.new(row, byte - lines[row])
    end

    private def text(source : String, range : Range(Int32, Int32)) : String
      source.byte_slice(range.begin, range.end - range.begin)
    end

    # Sweeps the spans in text order, keeping the open highlights nested: outer spans first, then shallower
    # layers, then earlier spans. A span crossing an enclosing one's end is closed and reopened.
    private def events(spans : Array(Span), size : Int32) : Array(Event)
      spans.sort_by! { |span| {span.start_byte, -span.end_byte, span.depth, span.order} }
      bounds = [0, size]
      spans.each { |span| bounds << span.start_byte << span.end_byte }
      bounds = bounds.select { |byte| 0 <= byte <= size }.uniq!.sort!
      events = [] of Event
      active = [] of Span
      open = [] of Span
      next_span = 0
      bounds.each_cons_pair do |from, to|
        active.reject! { |span| span.end_byte <= from }
        while next_span < spans.size && spans[next_span].start_byte <= from
          span = spans[next_span]
          active << span if span.end_byte > from
          next_span += 1
        end
        active.sort_by! { |span| {span.start_byte, -span.end_byte, span.depth, span.order} }
        common = 0
        while common < open.size && common < active.size && open[common] == active[common]
          common += 1
        end
        (open.size - common).times { events << End.new }
        open = open[0, common]
        active[common..].each do |span|
          events << Start.new(span.highlight)
          open << span
        end
        last = events.last?
        if last.is_a?(Text) && last.end_byte == from
          events[-1] = Text.new(last.start_byte, to)
        else
          events << Text.new(from, to)
        end
      end
      open.size.times { events << End.new }
      events
    end
  end
end
