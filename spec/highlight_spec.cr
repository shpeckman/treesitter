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
  (pair key: (string) @property)
  (number) @number
  (string) @string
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
      ((string) @variable (#is? local))
      (pair key: (string) @property)
      (string) @string
      SCM
    config = TreeSitter::HighlightConfiguration.new(JSON_GRAMMAR, highlights, locals: locals)
    config.configure(["variable", "property", "string"])
    text = %({"a": ["a", "b"]})
    render(config, text, TreeSitter::Highlighter.new.highlight(config, text))
      .should eq(%({<property>"a"</property>: [<property>"a"</property>, <variable>"b"</variable>]}))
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

  it "drops references to locals" do
    locals = <<-SCM
      (object) @local.scope
      (pair key: (string (string_content) @local.definition))
      SCM
    tags = "(array (string (string_content) @name) @reference.key)"
    config = TreeSitter::TagsConfiguration.new(JSON_GRAMMAR, tags, locals)
    config.tags(%({"a": ["a", "b"]})).map(&.name).should eq(["b"])
  end
end
