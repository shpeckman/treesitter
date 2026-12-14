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
  # documentation as `@doc`. Without `@name`, as in Helix's tags queries, the tagged node is the name. Aider's
  # queries capture the name as `@name.definition.<kind>` or `@name.reference.<kind>` instead, which gives the kind;
  # the tagged node is then the pattern's `@definition.<kind>` or `@reference.<kind>`, else the name.
  # `(#select-adjacent! @doc @name)` keeps only the `@doc` nodes on the lines right before the name, and
  # `(#strip! @doc "regex")` removes the matches of *regex* from the documentation, and `(#strip! @name "regex")`
  # (or the aider name capture) from the name; a name stripped to nothing gets no tag.
  #
  # As in `tree-sitter tags`, a name gets one tag, from the first pattern that tags it, and a match that captures
  # `@ignore` but no tagged node claims its `@name` (else the `@ignore` node) for no tag. With locals, a reference
  # to a name defined in an enclosing `@local.scope` is not tagged.
  class TagsConfiguration
    # The grammar tagged.
    getter language : Language
    # The locals and tags patterns, locals first.
    getter query : Query

    # The tag kind of a capture, whether it tags a definition and whether it is also the name (aider style).
    private record Role, kind : String, definition : Bool, name : Bool

    # The `Role` of each capture id, `nil` for captures that tag nothing.
    @roles : Array(Role?)

    # Compiles the queries; raises `QueryError` where the grammar rejects one, with the offset in that query's
    # text, and `Error` for a `#strip!` regex that does not compile.
    def initialize(@language : Language, tags : String, locals : String = "")
      @query, @tags_pattern = Query.join(@language, locals, tags)
      @roles = @query.capture_names.map { |capture| role(capture) }
      @strips = Array(Array(Regex)).new(@query.pattern_count) { |pattern| strips(pattern, &.==("doc")) }
      @name_strips = Array(Array(Regex)).new(@query.pattern_count) do |pattern|
        strips(pattern) { |capture| capture == "name" || role(capture).try(&.name) }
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
      claims = [] of {Range(Int32, Int32), Int32, Tag?}
      @query.each_match(tree.root, source) do |match|
        if match.pattern < @tags_pattern
          local(match, source, scopes)
        else
          claim(match, source).try { |claimed| claims << claimed }
        end
      end
      claims.reject! { |(_, _, tag)| tag && !tag.definition? && local?(scopes, tag) }
      first = {} of {Int32, Int32} => {Int32, Tag?}
      claims.each do |(range, pattern, tag)|
        key = {range.begin, range.end}
        kept = first[key]?
        first[key] = {pattern, tag} unless kept && kept[0] <= pattern
      end
      first.values.compact_map(&.[1]).sort_by! { |tag| {tag.range.begin, tag.name_range.begin} }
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

    # The name range a tags *match* claims, its pattern and its tag, `nil` for a match that only ignores the name.
    private def claim(match : Match, source : String) : {Range(Int32, Int32), Int32, Tag?}?
      named = tagged = nil
      match.captures.each do |capture|
        next unless role = @roles[capture.id]
        if role.name
          named ||= {capture.node, role}
        else
          tagged ||= {capture.node, role}
        end
      end
      unless kind = named || tagged
        return nil unless ignore = match["ignore"]
        return {(match["name"] || ignore).range, match.pattern, nil}
      end
      role = kind[1]
      node = (tagged || kind)[0]
      name = named.try(&.[0]) || match["name"] || node
      text = @name_strips[match.pattern].reduce(text(source, name.range)) { |stripped, regex| stripped.gsub(regex, "") }
      return nil if text.empty?
      tag = Tag.new(role.kind, role.definition, text, node.range, name.range, node.start_point,
        node.end_point, docs(match, name, source))
      {tag.name_range, match.pattern, tag}
    end

    # The `#strip!` regexes of *pattern* whose capture the block accepts.
    private def strips(pattern : Int32, & : String -> _) : Array(Regex)
      @query.directives(pattern).compact_map do |directive|
        next unless (capture = directive.captures.first?) && yield capture
        next unless directive.name == "strip!"
        directive.values.first?.try { |regex| strip_regex(regex) }
      end
    end

    private def role(capture : String) : Role?
      name = capture.starts_with?("name.")
      tagged = name ? capture.lchop("name.") : capture
      if tagged.starts_with?("definition.")
        Role.new(tagged.lchop("definition."), true, name)
      elsif tagged.starts_with?("reference.")
        Role.new(tagged.lchop("reference."), false, name)
      end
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
