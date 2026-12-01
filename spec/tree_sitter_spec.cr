# spec/tree_sitter_spec.cr

require "./spec_helper"
require "file_utils"

describe TreeSitter::Language do
  it "loads a grammar and reports its ABI" do
    JSON_GRAMMAR.name.should eq("json")
    JSON_GRAMMAR.abi_version.should eq(14)
  end

  it "finds and loads grammars from configured directories" do
    root        = File.join(Dir.tempdir, "treesitter-language-spec-#{Process.pid}")
    first       = File.join(root, "first")
    second      = File.join(root, "second")
    system_path = File.join(first, "libtree-sitter-json.so")
    short_path  = File.join(second, "json.so")
    previous    = TreeSitter::Language.directories
    begin
      Dir.mkdir_p(first)
      Dir.mkdir_p(second)
      TreeSitter::Language.directories = [first, second]
      TreeSitter::Language.find("json").should be_nil
      FileUtils.cp(TreeSitter::Fixture.library("json"), system_path)
      FileUtils.cp(TreeSitter::Fixture.library("json"), short_path)
      TreeSitter::Language.find("json").should eq(system_path)
      File.delete(system_path)
      TreeSitter::Language.find("json").should eq(short_path)
      language = TreeSitter::Language.load("json")
      TreeSitter::Parser.new(language).parse("null").root.named_child(0).not_nil!.type.should eq("null")
      TreeSitter::Language.find("missing").should be_nil
      error = expect_raises(TreeSitter::Error, /cannot find grammar missing/) { TreeSitter::Language.load("missing") }
      error.message.not_nil!.should contain(first)
      error.message.not_nil!.should contain(second)
    ensure
      TreeSitter::Language.directories = previous
      File.delete(system_path) if File.exists?(system_path)
      File.delete(short_path) if File.exists?(short_path)
      Dir.delete(first) if Dir.exists?(first)
      Dir.delete(second) if Dir.exists?(second)
      Dir.delete(root) if Dir.exists?(root)
    end
  end

  it "raises for a missing library" do
    expect_raises(TreeSitter::Error, /cannot open/) { TreeSitter::Language.load("/nonexistent/json.so", "json") }
  end

  it "raises for a missing symbol" do
    expect_raises(TreeSitter::Error, /has no tree_sitter_yaml/) do
      TreeSitter::Language.load(TreeSitter::Fixture.library("json"), "yaml")
    end
  end
end

describe TreeSitter::Parser do
  it "parses a string into named nodes with ranges and points" do
    tree = TreeSitter::Parser.new(JSON_GRAMMAR).parse(%({"a": [1, true]}))
    root = tree.root
    root.type.should eq("document")
    types(root).should eq(%w(document object pair string string_content array number true))
    pair = root.named_child(0).not_nil!.named_child(0).not_nil!
    pair.field("key").not_nil!.range.should eq(1...4)
    array = pair.field("value").not_nil!
    array.start_point.should eq(TreeSitter::Point.new(0, 6))
    array.child(0).not_nil!.named?.should be_false
    array.named_child(1).not_nil!.previous_named_sibling.not_nil!.type.should eq("number")
    array.parent.not_nil!.should eq(pair)
    root.has_error?.should be_false
  end

  it "parses from a chunked reader" do
    lines = ["[1,", "\n", " 2]"]
    starts = [0, 3, 4]
    tree = TreeSitter::Parser.new(JSON_GRAMMAR).parse do |byte|
      index = starts.rindex { |start| start <= byte }
      next Bytes.empty unless index && byte < 7
      lines[index].to_slice[byte - starts[index]..]
    end
    array = tree.root.named_child(0).not_nil!
    array.named_child(1).not_nil!.start_point.should eq(TreeSitter::Point.new(1, 1))
  end

  it "passes the point of each read to the reader" do
    lines = ["[1,\n", " 2]\n"]
    points = [] of TreeSitter::Point
    tree = TreeSitter::Parser.new(JSON_GRAMMAR).parse do |_byte, point|
      points << point
      next Bytes.empty unless point.row < lines.size
      lines[point.row].to_slice[point.column..]
    end
    points.first.should eq(TreeSitter::Point.new(0, 0))
    points.should contain(TreeSitter::Point.new(1, 0))
    tree.root.named_child(0).not_nil!.named_child(1).not_nil!.start_point.should eq(TreeSitter::Point.new(1, 1))
  end

  it "reparses incrementally after an edit" do
    parser = TreeSitter::Parser.new(JSON_GRAMMAR)
    tree = parser.parse("[1, 2]")
    tree.edit(TreeSitter::Edit.new(start_byte: 5, old_end_byte: 5, new_end_byte: 8,
      start_point: TreeSitter::Point.new(0, 5), old_end_point: TreeSitter::Point.new(0, 5),
      new_end_point: TreeSitter::Point.new(0, 8)))
    fresh = parser.parse("[1, 2, 3]", tree)
    types(fresh.root).should eq(%w(document array number number number))
  end

  it "marks errors and missing nodes" do
    root = TreeSitter::Parser.new(JSON_GRAMMAR).parse("[1, 2").root
    root.has_error?.should be_true
    array = root.named_child(0).not_nil!
    array.child(array.child_count - 1).not_nil!.missing?.should be_true
  end

  it "gives up a parse that runs past its timeout and parses normally afterwards" do
    parser = TreeSitter::Parser.new(JSON_GRAMMAR)
    long   = "[" + (["1"] * 200_000).join(", ") + "]"
    parser.parse(long, timeout: 0.seconds).should be_nil
    tree = parser.parse("[1, 2]", timeout: 1.second).not_nil!
    types(tree.root).should eq(%w(document array number number))
  end

  it "measures the bytes a parse could not fit" do
    parser = TreeSitter::Parser.new(JSON_GRAMMAR)
    parser.parse("[1, 2]").root.error_bytes.should eq(0)
    parser.parse("[1, 2").root.error_bytes.should eq(TreeSitter::Node::MISSING_BYTES)
    broken = parser.parse("[1, @@@ 2]").root
    broken.error_bytes.should be >= 3
    broken.error_bytes.should be < "[1, @@@ 2]".bytesize
  end

  it "reports the regions whose syntax changed" do
    parser = TreeSitter::Parser.new(JSON_GRAMMAR)
    tree = parser.parse("[1, 2]")
    tree.edit(TreeSitter::Edit.new(start_byte: 4, old_end_byte: 5, new_end_byte: 7,
      start_point: TreeSitter::Point.new(0, 4), old_end_point: TreeSitter::Point.new(0, 5),
      new_end_point: TreeSitter::Point.new(0, 7)))
    fresh = parser.parse("[1, \"a\"]", tree)
    regions = fresh.changed_regions(tree)
    regions.should_not be_empty
    regions.all? { |region| region.start_byte >= 4 && region.end_byte <= 7 }.should be_true
    regions.first.start_point.row.should eq(0)
  end

  it "parses only the included regions" do
    parser = TreeSitter::Parser.new(JSON_GRAMMAR)
    text = "xx [1] yy {} zz"
    node = parser.parse("[1]").root
    regions = [TreeSitter::Region.new(3, 6, TreeSitter::Point.new(0, 3), TreeSitter::Point.new(0, 6)),
               TreeSitter::Region.new(10, 12, TreeSitter::Point.new(0, 10), TreeSitter::Point.new(0, 12))]
    parser.included_regions = regions
    root = parser.parse(text).root
    root.has_error?.should be_false
    types(root).should eq(%w(document array number object))
    node.region.range.should eq(0...3)
    parser.included_regions = [] of TreeSitter::Region
    parser.parse(text).root.has_error?.should be_true
  end

  it "stops a parse when asked to cancel and starts over afterwards" do
    parser = TreeSitter::Parser.new(JSON_GRAMMAR)
    text = "[" + (["1"] * 20_000).join(", ") + "]"
    bytes = text.to_slice
    read = ->(byte : Int32) { byte < bytes.size ? bytes[byte..] : Bytes.empty }
    parser.parse(nil, cancel: ->(_byte : Int32) { true }) { |byte| read.call(byte) }.should be_nil
    seen = 0
    tree = parser.parse(nil, cancel: ->(byte : Int32) { seen = byte; false }) { |byte| read.call(byte) }
    tree.not_nil!.root.named_child(0).not_nil!.named_child_count.should eq(20_000)
    seen.should be > 0
  end

  it "finds the smallest node spanning a byte range" do
    root = TreeSitter::Parser.new(JSON_GRAMMAR).parse("[10, 20]").root
    root.named_descendant(6, 6).not_nil!.range.should eq(5...7)
    root.descendant(3, 3).not_nil!.type.should eq(",")
  end

  it "finds the smallest node spanning a point range" do
    root = TreeSitter::Parser.new(JSON_GRAMMAR).parse("[10,\n 20]").root
    root.named_descendant(TreeSitter::Point.new(1, 2), TreeSitter::Point.new(1, 2)).not_nil!.range.should eq(6...8)
    root.descendant(TreeSitter::Point.new(0, 3), TreeSitter::Point.new(0, 3)).not_nil!.type.should eq(",")
  end

  it "names the field of each child" do
    pair = TreeSitter::Parser.new(JSON_GRAMMAR).parse(%({"a": 1})).root.named_child(0).not_nil!.named_child(0).not_nil!
    pair.type.should eq("pair")
    (0...pair.child_count).map { |index| pair.field_name_for_child(index) }.should eq(["key", nil, "value"])
    pair.field_name_for_child(-1).should be_nil
    pair.field_name_for_child(pair.child_count).should be_nil
  end

  it "finds the first named child containing or after a byte" do
    array = TreeSitter::Parser.new(JSON_GRAMMAR).parse("[10, 20]").root.named_child(0).not_nil!
    array.first_named_child_for_byte(0).not_nil!.range.should eq(1...3)
    array.first_named_child_for_byte(3).not_nil!.range.should eq(5...7)
    array.first_named_child_for_byte(6).not_nil!.range.should eq(5...7)
    array.first_named_child_for_byte(7).should be_nil
  end

  it "walks children and descendants in document order" do
    root  = TreeSitter::Parser.new(JSON_GRAMMAR).parse(%({"a": [1, 2], "b": null})).root
    array = root.named_descendant(7, 8).not_nil!.parent.not_nil!
    array.type.should eq("array")

    children = [] of TreeSitter::Node
    array.each_child { |child| children << child }
    children.should eq((0...array.child_count).map { |index| array.child(index).not_nil! })
    children.map(&.type).should eq(["[", "number", ",", "number", "]"])

    named = [] of TreeSitter::Node
    array.each_named_child { |child| named << child }
    named.should eq((0...array.named_child_count).map { |index| array.named_child(index).not_nil! })

    expected = [] of TreeSitter::Node
    recurse = uninitialized Proc(TreeSitter::Node, Nil)
    recurse = ->(node : TreeSitter::Node) do
      expected << node
      node.child_count.times { |index| recurse.call(node.child(index).not_nil!) }
    end
    recurse.call(root)
    walked = [] of TreeSitter::Node
    root.each_descendant { |node| walked << node }
    walked.should eq(expected)

    inside = [] of TreeSitter::Node
    array.each_descendant { |node| inside << node }
    inside.first.should eq(array)
    inside.map(&.type).should eq(["array", "[", "number", ",", "number", "]"])

    leaf = [] of TreeSitter::Node
    children.first.each_descendant { |node| leaf << node }
    leaf.should eq([children.first])
    children.first.each_child { fail "a leaf has no children" }
  end

  it "stops a walk on break" do
    root  = TreeSitter::Parser.new(JSON_GRAMMAR).parse("[1, 2, 3]").root
    found = root.each_descendant { |node| break node if node.type == "number" }
    found.not_nil!.range.should eq(1...2)
    first = root.named_child(0).not_nil!.each_child { |child| break child }
    first.not_nil!.type.should eq("[")
  end
end

describe TreeSitter::Query do
  it "yields captures in text order" do
    text = %({"a": 1, "b": null})
    root = TreeSitter::Parser.new(JSON_GRAMMAR).parse(text).root
    query = TreeSitter::Query.new(JSON_GRAMMAR, "(pair key: (string) @key) (number) @number (null) @constant")
    found = [] of {String, String}
    query.each_capture(root, text) { |capture| found << {capture.name, text.byte_slice(capture.node.start_byte, capture.node.end_byte - capture.node.start_byte)} }
    found.should eq([{"key", %("a")}, {"number", "1"}, {"key", %("b")}, {"constant", "null"}])
  end

  it "limits captures to a byte range" do
    text = "[1, 2, 3]"
    root = TreeSitter::Parser.new(JSON_GRAMMAR).parse(text).root
    query = TreeSitter::Query.new(JSON_GRAMMAR, "(number) @number")
    found = [] of Int32
    query.each_capture(root, text, 3...6) { |capture| found << capture.node.start_byte }
    found.should eq([4])
  end

  it "limits captures to a point range" do
    text = "[1,\n 2,\n 3]"
    root = TreeSitter::Parser.new(JSON_GRAMMAR).parse(text).root
    query = TreeSitter::Query.new(JSON_GRAMMAR, "(number) @number")
    found = [] of Int32
    query.each_capture(root, text, TreeSitter::Point.new(1, 0)...TreeSitter::Point.new(2, 0)) { |capture| found << capture.node.start_byte }
    found.should eq([5])
    found.clear
    query.each_capture(root, text, TreeSitter::Point.new(0, 2)..TreeSitter::Point.new(1, 1)) { |capture| found << capture.node.start_byte }
    found.should eq([5])
  end

  it "reports runs that reached the match limit" do
    text = "[#{(1..50).join(", ")}]"
    root = TreeSitter::Parser.new(JSON_GRAMMAR).parse(text).root
    query = TreeSitter::Query.new(JSON_GRAMMAR, "(array (number) @a (number)* @rest (number) @b)")
    query.match_limit.should be_nil
    query.each_match(root, text) { }
    query.exceeded_match_limit?.should be_false
    query.match_limit = 1
    query.each_match(root, text) { }
    query.exceeded_match_limit?.should be_true
    query.match_limit = nil
    query.each_match(root, text) { }
    query.exceeded_match_limit?.should be_false
    expect_raises(ArgumentError, "match limit must be at least 1") { query.match_limit = 0 }
  end

  it "applies eq, match, any-of and their negations" do
    text = %(["if", "else", "x1", "y"])
    root = TreeSitter::Parser.new(JSON_GRAMMAR).parse(text).root
    query = TreeSitter::Query.new(JSON_GRAMMAR, <<-SCM)
      ((string (string_content) @eq) (#eq? @eq "if"))
      ((string (string_content) @any) (#any-of? @any "if" "else"))
      ((string (string_content) @digit) (#match? @digit "[0-9]"))
      ((string (string_content) @lua) (#lua-match? @lua "^%a%d$"))
      ((string (string_content) @plain) (#not-match? @plain "[0-9]") (#not-any-of? @plain "if" "else"))
      ((string (string_content) @tagged) (#set! priority 105))
      SCM
    found = Hash(String, Array(String)).new { |hash, key| hash[key] = [] of String }
    query.each_capture(root, text) do |capture|
      found[capture.name] << text.byte_slice(capture.node.start_byte, capture.node.end_byte - capture.node.start_byte)
    end
    found["eq"].should eq(["if"])
    found["any"].should eq(["if", "else"])
    found["digit"].should eq(["x1"])
    found["lua"].should eq(["x1"])
    found["plain"].should eq(["y"])
    found["tagged"].size.should eq(4)
  end

  it "tests every node of a quantified capture, or any one with any- predicates" do
    query = TreeSitter::Query.new(JSON_GRAMMAR, <<-SCM)
      ((document (string)+ @all) (#match? @all "x"))
      ((document (string)+ @some) (#any-match? @some "y"))
      ((document (string)+ @none) (#not-match? @none "x"))
      ((document (string)+ @differ) (#any-not-eq? @differ "\\"x1\\""))
      ((document (string)+ @same) (#any-eq? @same "\\"x2\\""))
      SCM
    found = Hash(String, Array(String)).new { |hash, key| hash[key] = [] of String }
    [%("x1" "x2"), %("x1" "y")].each do |text|
      root = TreeSitter::Parser.new(JSON_GRAMMAR).parse(text).root
      query.each_match(root, text) do |match|
        match.captures.each do |capture|
          found[capture.name] << text.byte_slice(capture.node.start_byte, capture.node.end_byte - capture.node.start_byte)
        end
      end
    end
    found["all"].should eq([%("x1"), %("x2")])
    found["some"].should eq([%("x1"), %("y")])
    found["none"]?.should be_nil
    found["differ"].should eq([%("x1"), %("x2"), %("x1"), %("y")])
    found["same"].should eq([%("x1"), %("x2")])
  end

  it "applies the Helix node predicates" do
    text = %({"a": [1,\n2], "b": [3, 4]})
    root = TreeSitter::Parser.new(JSON_GRAMMAR).parse(text).root
    query = TreeSitter::Query.new(JSON_GRAMMAR, <<-SCM)
      ((pair value: (_) @kind) (#kind-eq? @kind "array"))
      ((pair value: (_) @other) (#not-kind-eq? @other "array"))
      ((array . (_) @first (_) @last .) @one (#one-line? @one))
      ((array . (_) @apart (_) @end .) (#not-same-line? @apart @end))
      SCM
    found = Hash(String, Array(String)).new { |hash, key| hash[key] = [] of String }
    query.each_capture(root, text) do |capture|
      found[capture.name] << text.byte_slice(capture.node.start_byte, capture.node.end_byte - capture.node.start_byte)
    end
    found["kind"].should eq(["[1,\n2]", "[3, 4]"])
    found["other"]?.should be_nil
    found["one"].should eq(["[3, 4]"])
    found["apart"].should eq(["1"])
  end

  it "compares two captures with eq" do
    text = %({"a": "a", "b": "c"})
    root = TreeSitter::Parser.new(JSON_GRAMMAR).parse(text).root
    query = TreeSitter::Query.new(JSON_GRAMMAR, "((pair key: (string) @key value: (string) @value) (#eq? @key @value))")
    matches = [] of TreeSitter::Match
    query.each_match(root, text) { |match| matches << match }
    matches.size.should eq(1)
    matches.first["key"].not_nil!.range.should eq(1...4)
    matches.first.nodes("value").size.should eq(1)
  end

  it "raises a query error with its kind and offset" do
    error = expect_raises(TreeSitter::QueryError) { TreeSitter::Query.new(JSON_GRAMMAR, "(number) @n\n(nonsense) @x") }
    error.kind.should eq(TreeSitter::QueryError::Kind::NodeType)
    error.offset.should eq(13)
    error.message.not_nil!.should contain("line 2")
  end

  it "reads set! properties per pattern and skips them as predicates" do
    query = TreeSitter::Query.new(JSON_GRAMMAR, <<-SCM)
      ((string) @a (#set! injection.language "lua") (#set! injection.combined))
      ((number) @b (#set! @b priority "90"))
      SCM
    query.properties(0).should eq({"injection.language" => "lua", "injection.combined" => ""})
    query.properties(1).should eq({"priority" => "90"})
    names = [] of String
    query.each_capture(TreeSitter::Parser.new(JSON_GRAMMAR).parse(%(["x", 1])).root, %(["x", 1])) { |capture| names << capture.name }
    names.should eq(%w(a b))
  end

  it "translates Lua patterns" do
    TreeSitter::Predicate.lua("^%u[%w_]-$").should eq("^[A-Z][A-Za-z0-9_]*?$")
    TreeSitter::Predicate.lua("%.%S").should eq("\\.[^\\s]")
  end
end
