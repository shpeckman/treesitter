# src/tree_sitter/tags.cr

module TreeSitter
  # A definition or reference found by `TagsConfiguration#tags`: the *kind* from its capture
  # (`@definition.function` → `"function"`), its *name*, the bytes and points of the whole tagged node and of the
  # name, and the documentation captured as `@doc`.
  record Tag, kind : String, definition : Bool, name : String, range : Range(Int32, Int32),
    name_range : Range(Int32, Int32), start_point : Point, end_point : Point, docs : String? do
    # Whether the tag is a definition rather than a reference.
    def definition? : Bool
      @definition
    end
  end

  # A language's `tags.scm` (and optionally `locals.scm`), compiled once, for code navigation.
  #
  # ```
  # config = TreeSitter::TagsConfiguration.new(language, File.read("queries/tags.scm"))
  # config.tags(text).each { |tag| puts "#{tag.kind} #{tag.name} #{tag.start_point.row + 1}" }
  # ```
  #
  # Patterns capture the tagged node as `@definition.<kind>` or `@reference.<kind>`, its name as `@name` and its
  # documentation as `@doc`. Without `@name`, as in Helix's tags queries, the tagged node is the name. `(#select-adjacent! @doc @name)` keeps only the `@doc` nodes on the lines right before
  # the name, `(#strip! @doc "regex")` removes the matches of *regex* from the documentation, and matches that
  # capture `@ignore` are dropped. With locals, a reference to a name defined in an enclosing `@local.scope` is not
  # tagged.
  class TagsConfiguration
    # The grammar tagged.
    getter language : Language
    # The locals and tags patterns, locals first.
    getter query : Query

    # Compiles the queries; raises `QueryError` where the grammar rejects one, with the offset in that query's
    # text, and `Error` for a `#strip!` regex that does not compile.
    def initialize(@language : Language, tags : String, locals : String = "")
      @query, @tags_pattern = Query.join(@language, locals, tags)
      @strips = Array(Array(Regex)).new(@query.pattern_count) do |pattern|
        @query.directives(pattern).compact_map do |directive|
          next unless directive.name == "strip!" && directive.captures.first? == "doc"
          directive.values.first?.try { |regex| strip_regex(regex) }
        end
      end
    end

    # The tags of *source*, in text order.
    def tags(source : String) : Array(Tag)
      tree = Parser.new(@language).parse(source)
      tags(tree, source)
    end

    # The tags of *tree*, parsed from *source*.
    def tags(tree : Tree, source : String) : Array(Tag)
      scopes = [] of {Range(Int32, Int32), Bool, Array(String)}
      found = [] of Tag
      @query.each_match(tree.root, source) do |match|
        if match.pattern < @tags_pattern
          local(match, source, scopes)
        else
          tag(match, source).try { |tag| found << tag }
        end
      end
      found.reject! { |tag| !tag.definition? && local?(scopes, tag) }
      found.sort_by! { |tag| {tag.range.begin, tag.name_range.begin} }
    end

    private def local(match : Match, source : String, scopes : Array({Range(Int32, Int32), Bool, Array(String)})) : Nil
      match.captures.each do |capture|
        case capture.name
        when "local.scope"
          inherits = @query.properties(match.pattern)["local.scope-inherits"]? != "false"
          scopes << {capture.node.range, inherits, [] of String}
        when "local.definition"
          range = capture.node.range
          scope = scopes.select { |entry| entry[0].begin <= range.begin && range.end <= entry[0].end }
            .min_by? { |entry| entry[0].end - entry[0].begin }
          scope.try &.[2].<<(text(source, range))
        end
      end
    end

    # Whether the reference *tag* names a definition of an enclosing local scope.
    private def local?(scopes : Array({Range(Int32, Int32), Bool, Array(String)}), tag : Tag) : Bool
      range = tag.name_range
      enclosing = scopes.select { |entry| entry[0].begin <= range.begin && range.end <= entry[0].end }
        .sort_by! { |entry| entry[0].end - entry[0].begin }
      enclosing.each do |(_, inherits, names)|
        return true if names.includes?(tag.name)
        break unless inherits
      end
      false
    end

    private def tag(match : Match, source : String) : Tag?
      return nil if match["ignore"]
      tagged = match.captures.find { |capture| capture.name.starts_with?("definition.") || capture.name.starts_with?("reference.") }
      return nil unless tagged
      node = tagged.node
      name = match["name"] || node
      definition = tagged.name.starts_with?("definition.")
      kind = tagged.name.lchop(definition ? "definition." : "reference.")
      Tag.new(kind, definition, text(source, name.range), node.range, name.range, node.start_point, node.end_point,
        docs(match, name, source))
    end

    private def docs(match : Match, name : Node, source : String) : String?
      nodes = match.nodes("doc")
      return nil if nodes.empty?
      strip = @strips[match.pattern]
      @query.directives(match.pattern).each do |directive|
        next unless directive.name == "select-adjacent!" && directive.captures.first? == "doc"
        anchor = directive.captures[1]?.try { |capture| match[capture] } || name
        nodes = adjacent(nodes, anchor)
      end
      return nil if nodes.empty?
      texts = nodes.map do |node|
        strip.reduce(text(source, node.range)) { |doc, regex| doc.gsub(regex, "") }
      end
      texts.join('\n')
    end

    # The *nodes* that end on the line before *anchor* starts, or before the next kept node, walking upwards.
    private def adjacent(nodes : Array(Node), anchor : Node) : Array(Node)
      kept = [] of Node
      row = anchor.start_point.row
      nodes.sort_by(&.start_byte).reverse_each do |node|
        next if node.start_byte >= anchor.start_byte
        break if node.end_point.row + 1 < row
        kept << node
        row = node.start_point.row
      end
      kept.reverse!
    end

    # `^` and `$` match at line breaks; `.` does not cross them, as in Tree-sitter.
    private def strip_regex(pattern : String) : Regex
      Regex.new(pattern, Regex::Options::MULTILINE_ONLY)
    rescue error : ArgumentError | Regex::Error
      raise Error.new("invalid #strip! regex #{pattern.inspect}: #{error.message}")
    end

    private def text(source : String, range : Range(Int32, Int32)) : String
      source.byte_slice(range.begin, range.end - range.begin)
    end
  end
end
