# spec/highlight_spec.cr

require "./spec_helper"

# *source* with each highlighted span wrapped as `<name>text</name>`.
def render(config : TreeSitter::HighlightConfiguration, source : String,
           events : Array(TreeSitter::Highlighter::Event)) : String
  String.build do |io|
    stack = [] of String
    events.each do |event|
      case event
      in TreeSitter::Highlighter::Start
        stack << config.highlight_names[event.highlight]
        io << '<' << stack.last << '>'
      in TreeSitter::Highlighter::End
        io << "</" << stack.pop << '>'
      in TreeSitter::Highlighter::Text
        io << source.byte_slice(event.start_byte, event.end_byte - event.start_byte)
      end
    end
  end
end

HIGHLIGHTS = <<-SCM
  (string) @string
  (pair key: (string) @property)
  (number) @number
  ["{" "}"] @punctuation.bracket
  SCM

describe TreeSitter::HighlightConfiguration do
  it "maps capture names to the most specific configured name" do
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, "(number) @number.float.big (string) @string.special")
    config.configure(["number", "number.float", "string"])
    config.highlight_names.should eq(["number", "number.float", "string"])
    names = config.query.capture_names
    config.highlight_index(names.index("number.float.big").not_nil!).should eq(1)
    config.highlight_index(names.index("string.special").not_nil!).should eq(2)
  end

  it "raises QueryError for an invalid query" do
    expect_raises(TreeSitter::QueryError) { TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, "(nope) @x") }
  end

  it "reports QueryError offsets in the query that holds the error" do
    error = expect_raises(TreeSitter::QueryError) do
      TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, "(number) @n (nope) @x", locals: "(object) @local.scope")
    end
    error.offset.should eq(13)
    error.kind.should eq(TreeSitter::QueryError::Kind::NodeType)
    error = expect_raises(TreeSitter::QueryError) do
      TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, "(number) @n", locals: "(object) @local.scope (nope)")
    end
    error.offset.should eq(23)
  end
end

describe TreeSitter::Highlighter do
  it "emits nested events covering the whole text" do
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, HIGHLIGHTS)
    config.configure(["number", "string", "punctuation", "property"])
    text = %({"a": [1, "x"]})
    events = TreeSitter::Highlighter.new.highlight(config, text)
    render(config, text, events).should eq(%(<punctuation>{</punctuation><property>"a"</property>: [<number>1</number>, ) \
                                           %(<string>"x"</string>]<punctuation>}</punctuation>))
    covered = events.sum { |event| event.is_a?(TreeSitter::Highlighter::Text) ? event.end_byte - event.start_byte : 0 }
    covered.should eq(text.bytesize)
  end

  it "highlights nothing before configure" do
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, HIGHLIGHTS)
    text = "[1]"
    render(config, text, TreeSitter::Highlighter.new.highlight(config, text)).should eq(text)
  end

  it "highlights references like their local definitions" do
    locals = <<-SCM
      (object) @local.scope
      (pair key: (string) @local.definition)
      (array (string) @local.reference)
      SCM
    highlights = <<-SCM
      (string) @string
      (pair key: (string) @property)
      ((string) @variable (#is? local))
      SCM
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, highlights, locals: locals)
    config.configure(["variable", "property", "string"])
    text = %({"a": ["a", "b"]})
    render(config, text, TreeSitter::Highlighter.new.highlight(config, text))
      .should eq(%({<variable>"a"</variable>: [<variable>"a"</variable>, <string>"b"</string>]}))
  end

  it "counts only definitions and resolved references as local" do
    locals = <<-SCM
      (object) @local.scope
      (pair key: (string) @local.definition)
      (array (string) @local.reference)
      SCM
    highlights = <<-SCM
      (string) @string
      ((string) @builtin (#is-not? local))
      (pair key: (string) @property)
      SCM
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, highlights, locals: locals)
    config.configure(["property", "builtin", "string"])
    text = %({"a": ["a", "b"]})
    render(config, text, TreeSitter::Highlighter.new.highlight(config, text))
      .should eq(%({<property>"a"</property>: [<property>"a"</property>, <builtin>"b"</builtin>]}))
  end

  it "highlights a node and its child of the same range separately" do
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, "(document) @outer\n(number) @number")
    config.configure(["outer", "number"])
    text = "1"
    render(config, text, TreeSitter::Highlighter.new.highlight(config, text)).should eq("<outer><number>1</number></outer>")
  end

  it "highlights injected languages" do
    injections = %(((string_content) @injection.content (#set! injection.language "json")))
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, "(number) @number (string) @string", injections)
    config.configure(["number", "string"])
    text = %(["[1, 2]", 3])
    asked = [] of String
    events = TreeSitter::Highlighter.new.highlight(config, text) do |name|
      asked << name
      config
    end
    asked.should eq(["json"])
    render(config, text, events).should eq(%([<string>"[<number>1</number>, <number>2</number>]"</string>, <number>3</number>]))
    render(config, text, TreeSitter::Highlighter.new.highlight(config, text) { nil })
      .should eq(%([<string>"[1, 2]"</string>, <number>3</number>]))
  end

  it "combines injections into one document" do
    injections = <<-SCM
      ((string_content) @injection.content
        (#set! injection.language "json")
        (#set! injection.combined))
      SCM
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, "(number) @number (array) @array", injections)
    config.configure(["number", "array"])
    text = %(["[1,", "2]"])
    rendered = render(config, text, TreeSitter::Highlighter.new.highlight(config, text) { config })
    rendered.should contain("<number>1</number>")
    rendered.should contain("<number>2</number>")
  end

  it "moves injected text by #offset!" do
    injections = <<-SCM
      ((comment) @injection.content
        (#offset! @injection.content 0 2 0 0)
        (#set! injection.language "json"))
      SCM
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, "(number) @number (comment) @comment", injections)
    config.configure(["number", "comment"])
    text = "[1, // [2, 3]\n4]"
    render(config, text, TreeSitter::Highlighter.new.highlight(config, text) { config })
      .should eq("[<number>1</number>, <comment>// [<number>2</number>, <number>3</number>]</comment>\n<number>4</number>]")
  end

  it "joins overlapping regions of a combined injection" do
    injections = <<-SCM
      ((array) @injection.content
        (#set! injection.language "json")
        (#set! injection.combined)
        (#set! injection.include-children))
      SCM
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, "(number) @number", injections)
    config.configure(["number"])
    text = "{\"a\": [[1], 2]}"
    render(config, text, TreeSitter::Highlighter.new.highlight(config, text) { config })
      .should eq("{\"a\": [[<number><number>1</number></number>], <number><number>2</number></number>]}")
  end
end

describe TreeSitter::TagsConfiguration do
  it "reports definitions and references with documentation" do
    tags = <<-SCM
      (
        (comment)* @doc
        .
        (pair key: (string (string_content) @name)) @definition.key
        (#strip! @doc "^//\\\\s*")
        (#select-adjacent! @doc @definition.key)
      )
      (array (string (string_content) @name) @reference.key)
      (pair key: (string (string_content) @name) value: (number) @ignore) @reference.key
      SCM
    config = TreeSitter::TagsConfiguration.new(JSON_GRAMMAR, tags)
    text = %({\n// first\n// key\n"a": ["b"],\n\n// far\n\n"c": 1, "skip": 2})
    found = config.tags(text)
    found.map { |tag| {tag.kind, tag.definition?, tag.name, tag.docs} }.should eq([
      {"key", true, "a", "first\nkey"},
      {"key", false, "b", nil},
      {"key", true, "c", nil},
      {"key", true, "skip", nil},
    ])
    first = found.first
    text.byte_slice(first.name_range.begin, first.name_range.size).should eq("a")
    first.start_point.should eq(TreeSitter::Point.new(3, 0))
  end

  it "tags each name once, from its first pattern, and leaves names claimed by @ignore untagged" do
    tags = <<-SCM
      (pair key: (string (string_content) @ignore) (#eq? @ignore "hidden"))
      (pair key: (string (string_content) @name) value: (object)) @definition.module
      (pair key: (string (string_content) @name) value: (_) @ignore) @definition.key
      (array (string (string_content) @name) @reference.key)
      (string (string_content) @name) @reference.string
      SCM
    config = TreeSitter::TagsConfiguration.new(JSON_GRAMMAR, tags)
    found = config.tags(%({"hidden": 1, "mod": {"inner": 2}, "list": ["item"]}))
    found.map { |tag| {tag.kind, tag.definition?, tag.name} }.should eq([
      {"module", true, "mod"},
      {"key", true, "inner"},
      {"key", true, "list"},
      {"key", false, "item"},
    ])
  end

  it "takes the tagged node as the name without @name" do
    config = TreeSitter::TagsConfiguration.new(JSON_GRAMMAR, "(pair key: (string (string_content) @definition.key))")
    tag = config.tags(%({"ab": 1})).first
    {tag.name, tag.range, tag.name_range}.should eq({"ab", 2...4, 2...4})
  end

  it "strips #strip! regexes from names and drops names stripped to nothing" do
    tags = <<-SCM
      ((array (string (string_content) @name.reference.item)) (#strip! @name.reference.item "^x"))
      ((pair key: (string (string_content) @name) (#strip! @name "^_")) @definition.key)
      SCM
    config = TreeSitter::TagsConfiguration.new(JSON_GRAMMAR, tags)
    found = config.tags(%({"_a": ["xb", "x"]}))
    found.map { |tag| {tag.name, tag.name_range} }.should eq([{"a", 2...4}, {"b", 9...11}])
  end

  it "drops references to locals" do
    locals = <<-SCM
      (object) @local.scope
      (pair key: (string (string_content) @local.definition))
      SCM
    tags = "(array (string (string_content) @name) @reference.key)"
    config = TreeSitter::TagsConfiguration.new(JSON_GRAMMAR, tags, locals)
    config.tags(%({"a": ["a", "b"]})).map(&.name).should eq(["b"])
  end

  it "looks up locals from the innermost scope outward" do
    locals = <<-SCM
      ((object) @local.scope (#set! local.scope-inherits false))
      (array) @local.scope
      (pair key: (string (string_content) @local.definition))
      (array (string (string_content) @local.definition))
      SCM
    tags = "(array (object (pair key: (string (string_content) @name))) @reference.key)"
    config = TreeSitter::TagsConfiguration.new(JSON_GRAMMAR, tags, locals)
    config.tags(%({"o": ["x", {"x": 1}]})).map(&.name).should eq([] of String)
  end

  it "strips documentation line by line" do
    tags = <<-SCM
      (
        (comment)* @doc
        .
        (pair key: (string (string_content) @name)) @definition.key
        (#strip! @doc "^//.*x")
      )
      SCM
    config = TreeSitter::TagsConfiguration.new(JSON_GRAMMAR, tags)
    config.tags(%({\n// ax\n// bx\n"a": 1})).first.docs.should eq("\n")
  end

  it "raises Error for an invalid #strip! regex" do
    tags = %q<((comment)* @doc . (pair key: (string (string_content) @name)) @definition.key (#strip! @doc "("))>
    expect_raises(TreeSitter::Error, "invalid #strip! regex") { TreeSitter::TagsConfiguration.new(JSON_GRAMMAR, tags) }
  end

  it "reports QueryError offsets in the tags query" do
    error = expect_raises(TreeSitter::QueryError) do
      TreeSitter::TagsConfiguration.new(JSON_GRAMMAR, "(nope) @name", "(object) @local.scope")
    end
    error.offset.should eq(1)
  end
end

describe "TreeSitter::Highlighter properties" do
  it "highlights a node with its highest-priority pattern" do
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, <<-SCM)
      (string) @string
      ((string) @property (#set! priority 110))
      (number) @number
      ((number) @string (#set! priority 90))
      SCM
    config.configure(["string", "property", "number"])
    text = %(["a", 1])
    render(config, text, TreeSitter::Highlighter.new.highlight(config, text))
      .should eq(%([<property>"a"</property>, <number>1</number>]))
  end

  it "highlights a node with its last pattern on a tie, as in Neovim" do
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, <<-SCM)
      (string) @string
      (pair key: (string) @property)
      (pair key: (string) @spell)
      SCM
    config.configure(["string", "property"])
    text = %({"k": "v"})
    render(config, text, TreeSitter::Highlighter.new.highlight(config, text))
      .should eq(%({<property>"k"</property>: <string>"v"</string>}))
  end

  it "passes conceal and url on start events" do
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, <<-SCM)
      ((pair key: (string) @property value: (string) @string)
        (#set! @property url @string) (#set! conceal "*"))
      ((number) @number (#set! url "https://example.com"))
      SCM
    config.configure(["property", "string", "number"])
    text = %({"k": "v", "n": 1})
    starts = TreeSitter::Highlighter.new.highlight(config, text).select(TreeSitter::Highlighter::Start)
    starts.map { |start| {config.highlight_names[start.highlight], start.conceal, start.url} }.should eq([
      {"property", "*", %("v")},
      {"string", "*", nil},
      {"number", nil, "https://example.com"},
    ])
  end
end

describe "TreeSitter::Query#properties" do
  it "gives capture settings over pattern settings" do
    query = TreeSitter::Query.new(JSON_GRAMMAR, %(((pair key: (_) @k value: (_) @v) (#set! a "1") (#set! @k a "2") (#set! @v b @k))))
    query.properties(0).should eq({"a" => "2", "b" => "@k"})
    query.properties(0, "k").should eq({"a" => "2"})
    query.properties(0, "v").should eq({"a" => "1", "b" => "@k"})
    query.properties(0, "other").should eq({"a" => "1"})
  end
end
