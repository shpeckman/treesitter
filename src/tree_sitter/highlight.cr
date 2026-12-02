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

    # Compiles the queries; raises `QueryError` where the grammar rejects one, with the offset in that query's
    # text. *name* defaults to the grammar's own.
    def initialize(@language : Language, highlights : String, injections : String = "", locals : String = "",
                   name : String? = nil)
      @name = name || @language.name || ""
      @query, @highlights_pattern = Query.join(@language, locals, highlights)
      @injection_query = Query.new(@language, injections)
      @highlight_indices = Array(Int32?).new(@query.capture_names.size, nil)
    end

    # The configuration of the installed grammar *name* (`Language.load`) with its installed highlights, injections
    # and locals queries (`Queries.read`), configured with *highlight_names*. Raises `Error` when the grammar or its
    # highlights query is not installed, and `QueryError` where the grammar rejects a query.
    #
    # ```
    # config = TreeSitter::HighlightConfiguration.load("lua", ["keyword", "string", "function"])
    # ```
    def self.load(name : String, highlight_names : Array(String)) : HighlightConfiguration
      highlights = Queries.read(name, "highlights") || raise Error.new("cannot find highlights query for #{name}")
      config = new(Language.load(name), highlights, Queries.read(name, "injections") || "",
        Queries.read(name, "locals") || "", name)
      config.configure(highlight_names)
      config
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
  # A node takes the highlight of the pattern with the highest `priority` property that captures it (`(#set!
  # priority 110)`, 100 by default), of the first such pattern on a tie. A reference to a local variable takes the
  # highlight of its definition; `(#is? local)` and `(#is-not? local)` limit a pattern to nodes that are or are not
  # local: definitions and references that resolve to one.
  #
  # Injections read the language from an `@injection.language` capture or the `injection.language` property,
  # highlight `@injection.content` nodes without their children unless `injection.include-children` is set, join
  # all matches of a pattern into one document with `injection.combined`, and accept `injection.self` and
  # `injection.parent` for the current and the enclosing language.
  # `(#offset! @injection.content start_row start_column end_row end_column)` moves the injected text's start and
  # end by those rows and columns, as in Neovim, to leave out comment delimiters.
  #
  # The `conceal` and `url` properties of the pattern that gives a node its highlight come with its `Start` event,
  # for the caller to display.
  class Highlighter
    # A highlight begins; *highlight* indexes `HighlightConfiguration#highlight_names`. *conceal* is the text to show
    # instead of the highlighted text (`""` hides it), from `(#set! conceal "…")`; *url* is the link the text stands
    # for, from `(#set! url "…")`, or the text of a capture with `(#set! @label url @target)`.
    record Start, highlight : Int32, conceal : String? = nil, url : String? = nil
    # The innermost open highlight ends.
    record End
    # The text from *start_byte* to *end_byte* (exclusive), inside the open highlights.
    record Text, start_byte : Int32, end_byte : Int32

    # A highlight event.
    alias Event = Start | End | Text

    # Injections nest at most this deep.
    MAX_DEPTH = 32
    # The priority of a pattern without a `priority` property.
    DEFAULT_PRIORITY = 100

    private record NodeKey, id : Void*, start_byte : Int32, end_byte : Int32

    private record Span, start_byte : Int32, end_byte : Int32, highlight : Int32, depth : Int32, order : Int32,
      conceal : String?, url : String?

    # The highlight chosen for a node so far: the priority that chose it and its span, if it has one.
    private record Choice, priority : Int32, span : Int32?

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
      # Local nodes (definitions and resolved references) by identity, with the highlight they take.
      locals = {} of NodeKey => Int32?
      pending = nil
      chosen = {} of NodeKey => Choice
      query.each_capture_in_match(tree.root, StringSource.new(source), nil, nil) do |capture, peers|
        node = capture.node
        range = node.range
        key = NodeKey.new(node.to_unsafe.id, range.begin, range.end)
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
            locals[key] = nil unless locals.has_key?(key)
          when "local.reference"
            lookup(scopes, text(source, range)).try { |definition| locals[key] = definition.highlight }
          end
          next
        end
        local = locals.has_key?(key)
        next unless query.property_predicates(capture.pattern).all? { |test| test.key != "local" || test.positive == local }
        properties = query.properties(capture.pattern, capture.name)
        priority = properties["priority"]?.try(&.to_i?) || DEFAULT_PRIORITY
        previous = chosen[key]?
        next if previous && previous.priority >= priority
        highlight = locals[key]? || config.highlight_index(capture.id)
        unless highlight
          chosen[key] = Choice.new(priority, nil) unless previous
          next
        end
        if (definition = pending) && definition.range == range && (definition.highlight.nil? || previous)
          definition.highlight = highlight
        end
        span = Span.new(range.begin, range.end, highlight, depth, spans.size, properties["conceal"]?,
          url(properties["url"]?, peers, query, tree, source))
        if previous && (index = previous.span)
          spans[index] = span.copy_with(order: spans[index].order)
          chosen[key] = Choice.new(priority, index)
        else
          chosen[key] = Choice.new(priority, spans.size)
          spans << span
        end
      end
    end

    # The url a `url` property gives: its value, or the text of the capture it names (`@target`) in the match.
    private def url(value : String?, peers : Slice(LibTreeSitter::QueryCapture), query : Query, tree : Tree,
                    source : String) : String?
      return value unless value && value.starts_with?('@')
      id = query.capture_names.index(value[1..]) || return nil
      raw = peers.find(&.index.==(id)) || return nil
      node = Node.new(raw.node, tree)
      text(source, node.range)
    end

    # The innermost definition of *name* visible from the scope stack, `nil` when there is none.
    private def lookup(scopes : Array(Scope), name : String) : Local?
      scopes.reverse_each do |scope|
        scope.locals.reverse_each { |local| return local if local.name == name }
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
        offset = offset(query, match.pattern)
        found = match.nodes("injection.content").flat_map do |node|
          content_regions(node, children, offset, source, lines, regions)
        end
        if properties.has_key?("injection.combined")
          entry = combined[match.pattern] ||= {target, [] of Region}
          entry[1].concat(found)
        elsif !found.empty?
          found = merge(found)
          yield target, found unless target.same?(config) && regions == found
        end
      end
      combined.each_value do |target, found|
        next if found.empty?
        found = merge(found)
        yield target, found unless target.same?(config) && regions == found
      end
    end

    # The row and column deltas of *pattern*'s `(#offset! @injection.content start_row start_column end_row
    # end_column)`, `nil` without one.
    private def offset(query : Query, pattern : Int32) : {Int32, Int32, Int32, Int32}?
      query.directives(pattern).each do |directive|
        next unless directive.name == "offset!" && directive.captures.first? == "injection.content"
        values = directive.values.compact_map(&.to_i?)
        return {values[0], values[1], values[2], values[3]} if values.size == 4
      end
      nil
    end

    # *regions* sorted, with overlapping ones joined, as `Parser#included_regions=` requires.
    private def merge(regions : Array(Region)) : Array(Region)
      merged = [] of Region
      regions.sort_by { |region| {region.start_byte, region.end_byte} }.each do |region|
        previous = merged.last?
        if previous && region.start_byte < previous.end_byte
          next if region.end_byte <= previous.end_byte
          merged[-1] = Region.new(previous.start_byte, region.end_byte, previous.start_point, region.end_point)
        else
          merged << region
        end
      end
      merged
    end

    # The node's bytes, moved by *offset*, without its children unless *children*, within the enclosing layer's
    # *regions*.
    private def content_regions(node : Node, children : Bool, offset : {Int32, Int32, Int32, Int32}?, source : String,
                                lines : Array(Int32), regions : Array(Region)?) : Array(Region)
      low = node.start_byte
      high = node.end_byte
      if offset
        low = moved(lines, node.start_point, offset[0], offset[1], source.bytesize)
        high = moved(lines, node.end_point, offset[2], offset[3], source.bytesize)
      end
      pieces = [] of {Int32, Int32}
      start = low
      unless children
        node.each_child do |child|
          pieces << {start, Math.min(child.start_byte, high)} if child.start_byte > start
          start = Math.max(start, child.end_byte)
        end
      end
      pieces << {start, high} if high > start
      if regions
        pieces = pieces.flat_map do |from, to|
          regions.compact_map do |region|
            clipped_low = Math.max(from, region.start_byte)
            clipped_high = Math.min(to, region.end_byte)
            {clipped_low, clipped_high} if clipped_high > clipped_low
          end
        end
      end
      pieces.compact_map do |from, to|
        Region.new(from, to, point(lines, from), point(lines, to)) if to > from
      end
    end

    # The byte at *point* moved by *rows* and *columns*, within the source.
    private def moved(lines : Array(Int32), point : Point, rows : Int32, columns : Int32, size : Int32) : Int32
      row = point.row + rows
      return 0 if row < 0
      return size if row >= lines.size
      (lines[row] + point.column + columns).clamp(0, size)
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
          events << Start.new(span.highlight, span.conceal, span.url)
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
