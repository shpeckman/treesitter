# spec/navigation_spec.cr

require "./spec_helper"

NAV_TEXT = %({"a": [1, "x"], "b": null})

describe TreeSitter::Parser do
  it "parses UTF-16 text and reports offsets in its bytes" do
    parser = TreeSitter::Parser.new(JSON_GRAMMAR)
    expected = parser.parse(NAV_TEXT).root.to_s
    little = parser.parse(NAV_TEXT.encode("UTF-16LE"), encoding: :utf16_le)
    little.root.to_s.should eq(expected)
    little.root.end_byte.should eq(NAV_TEXT.size * 2)
    parser.parse(NAV_TEXT.encode("UTF-16BE"), encoding: :utf16_be).root.to_s.should eq(expected)
  end

  it "parses through a reader with an encoding or a custom decoder" do
    parser = TreeSitter::Parser.new(JSON_GRAMMAR)
    bytes = NAV_TEXT.to_slice
    read = ->(byte : Int32, point : TreeSitter::Point) { byte < bytes.size ? bytes[byte..] : Bytes.empty }
    expected = parser.parse(NAV_TEXT).root.to_s
    parser.parse(encoding: :utf8) { |byte, point| read.call(byte, point) }.root.to_s.should eq(expected)
    latin = ->(chunk : Bytes) { {chunk[0].to_i32, 1} }
    parser.parse(decoder: latin) { |byte, point| read.call(byte, point) }.root.to_s.should eq(expected)
  end

  it "decodes each chunk with its own parse's decoder when the reader switches fibers" do
    bytes = NAV_TEXT.to_slice
    expected = TreeSitter::Parser.new(JSON_GRAMMAR).parse(NAV_TEXT).root.to_s
    # Both readers yield to the other parse after every byte; only the custom decoder turns the 'x' digits back into '1'.
    text = NAV_TEXT.gsub('1', 'x').to_slice
    shifted = ->(chunk : Bytes) { {chunk[0] == 'x'.ord ? '1'.ord : chunk[0].to_i32, 1} }
    done = Channel(String).new
    spawn do
      parser = TreeSitter::Parser.new(JSON_GRAMMAR)
      done.send(parser.parse(decoder: shifted) { |byte, _| Fiber.yield; byte < text.size ? text[byte, 1] : Bytes.empty }.root.to_s)
    end
    spawn do
      parser = TreeSitter::Parser.new(JSON_GRAMMAR)
      done.send(parser.parse { |byte, _| Fiber.yield; byte < bytes.size ? bytes[byte, 1] : Bytes.empty }.root.to_s)
    end
    2.times { done.receive.should eq(expected) }
  end

  it "keeps the cancel callback alive while the parse collects garbage" do
    parser = TreeSitter::Parser.new(JSON_GRAMMAR)
    text = "[#{(1..2000).join(", ")}]".to_slice
    seen = 0
    tree = parser.parse(nil, cancel: ->(byte : Int32) { seen = byte; false }) do |byte, _|
      GC.collect if byte % 512 == 0
      byte < text.size ? text[byte, Math.min(64, text.size - byte)] : Bytes.empty
    end
    tree.should_not be_nil
    seen.should be > 0
  end

  it "logs parse and lex steps to a handler until removed" do
    parser = TreeSitter::Parser.new(JSON_GRAMMAR)
    kinds = Set(TreeSitter::Parser::LogType).new
    count = 0
    parser.logger = ->(type : TreeSitter::Parser::LogType, message : String) do
      kinds << type
      count += 1
      nil
    end
    parser.parse(NAV_TEXT)
    kinds.should eq(Set{TreeSitter::Parser::LogType::Parse, TreeSitter::Parser::LogType::Lex})
    parser.logger = nil
    before = count
    parser.parse(NAV_TEXT)
    count.should eq(before)
  end

  it "writes dot graphs of parses and trees" do
    parser = TreeSitter::Parser.new(JSON_GRAMMAR)
    path = File.tempname("treesitter", ".dot")
    begin
      File.open(path, "w") do |file|
        parser.print_dot_graphs(file)
        tree = parser.parse("[1]")
        parser.print_dot_graphs(nil)
        tree.print_dot_graph(file)
      end
      File.read(path).should contain("digraph")
    ensure
      File.delete?(path)
    end
  end

  it "reports included regions of the parser and the tree" do
    parser = TreeSitter::Parser.new(JSON_GRAMMAR)
    parser.included_regions.size.should eq(1)
    region = TreeSitter::Region.new(6, 14, TreeSitter::Point.new(0, 6), TreeSitter::Point.new(0, 14))
    parser.included_regions = [region]
    parser.included_regions.should eq([region])
    tree = parser.parse(NAV_TEXT)
    tree.included_regions.should eq([region])
    tree.root.to_s.should eq("(document (array (number) (string (string_content))))")
  end

  it "resets a stopped parse" do
    parser = TreeSitter::Parser.new(JSON_GRAMMAR)
    long = ("[" + "1, " * 20_000 + "1]").to_slice
    parser.parse(nil, cancel: ->(byte : Int32) { true }) { |byte, point| byte < long.size ? long[byte..] : Bytes.empty }
      .should be_nil
    parser.reset
    parser.parse("[2]").root.to_s.should eq("(document (array (number)))")
  end
end

describe TreeSitter::Tree do
  it "knows its language, an offset root and a cursor" do
    tree = TreeSitter::Parser.new(JSON_GRAMMAR).parse(NAV_TEXT)
    tree.language.should be(JSON_GRAMMAR)
    shifted = tree.root(10, TreeSitter::Point.new(2, 0))
    shifted.start_byte.should eq(10)
    shifted.start_point.should eq(TreeSitter::Point.new(2, 0))
    tree.walk.node.should eq(tree.root)
  end
end

describe TreeSitter::Node do
  tree = TreeSitter::Parser.new(JSON_GRAMMAR).parse(NAV_TEXT)
  root = tree.root
  object = root.named_child(0).not_nil!
  pair = object.named_child(0).not_nil!

  it "prints S-expressions and inspects" do
    root.to_s.should eq("(document (object (pair key: (string (string_content)) value: (array (number) " \
                        "(string (string_content)))) (pair key: (string (string_content)) value: (null))))")
    pair.inspect.should eq("#<TreeSitter::Node pair 1...14>")
  end

  it "reports symbols, states and its language" do
    pair.symbol.should eq(JSON_GRAMMAR.symbol("pair"))
    pair.grammar_symbol.should eq(pair.symbol)
    pair.grammar_type.should eq("pair")
    pair.language.should be(JSON_GRAMMAR)
    pair.has_changes?.should be_false
    root.parse_state.should eq(0)
    pair.next_parse_state.should be >= 0
  end

  it "finds fields by id and children by descendant or byte" do
    key = JSON_GRAMMAR.field_id("key").not_nil!
    pair.field(key).should eq(pair.field("key"))
    pair.fields("value").map(&.type).should eq(["array"])
    pair.field_name_for_named_child(0).should eq("key")
    pair.field_name_for_named_child(1).should eq("value")
    deep = root.descendant(11, 12).not_nil!
    object.child_with_descendant(deep).should eq(pair)
    object.first_child_for_byte(5).should eq(pair)
    object.first_child_for_byte(14).should eq(object.child(2))
    root.descendant_count.should be > 10
  end

  it "returns an edited copy" do
    edit = TreeSitter::Edit.new(0, 0, 3, TreeSitter::Point.new(0, 0), TreeSitter::Point.new(0, 0), TreeSitter::Point.new(0, 3))
    moved = pair.edit(edit)
    moved.start_byte.should eq(4)
    pair.start_byte.should eq(1)
  end
end

describe TreeSitter::TreeCursor do
  tree = TreeSitter::Parser.new(JSON_GRAMMAR).parse(NAV_TEXT)

  it "walks children, siblings and parents" do
    cursor = tree.walk
    cursor.goto_first_child.should be_true
    cursor.node.type.should eq("object")
    cursor.depth.should eq(1)
    cursor.goto_first_child.should be_true
    cursor.node.type.should eq("{")
    cursor.goto_next_sibling.should be_true
    cursor.node.type.should eq("pair")
    cursor.goto_first_child.should be_true
    cursor.field_name.should eq("key")
    cursor.field_id.should eq(JSON_GRAMMAR.field_id("key"))
    cursor.goto_previous_sibling.should be_false
    cursor.goto_parent.should be_true
    cursor.goto_parent.should be_true
    cursor.goto_last_child.should be_true
    cursor.node.type.should eq("}")
    cursor.field_name.should be_nil
    cursor.goto_parent.should be_true
    cursor.goto_parent.should be_true
    cursor.goto_parent.should be_false
  end

  it "jumps to descendants and children by position" do
    cursor = tree.walk
    cursor.goto_descendant(3)
    cursor.descendant_index.should eq(3)
    cursor.node.type.should eq("pair")
    cursor.reset(tree.root.named_child(0).not_nil!)
    cursor.goto_first_child_for(16).should eq(3)
    cursor.node.type.should eq("pair")
    cursor.goto_parent
    cursor.goto_first_child_for(TreeSitter::Point.new(0, 30)).should be_nil
  end

  it "copies and resets to another cursor" do
    cursor = tree.walk
    cursor.goto_first_child
    copy = cursor.dup
    copy.goto_first_child
    cursor.node.type.should eq("object")
    copy.node.type.should eq("{")
    cursor.reset(copy)
    cursor.node.type.should eq("{")
    cursor.depth.should eq(2)
  end

  it "copies a cursor with its starting node" do
    pair = tree.root.named_child(0).not_nil!.named_child(0).not_nil!
    cursor = pair.walk
    cursor.goto_first_child
    copy = cursor.dup
    cursor.goto_next_sibling
    copy.node.type.should eq("string")
    copy.goto_parent.should be_true
    copy.node.should eq(pair)
    copy.goto_parent.should be_false
    cursor.node.type.should eq(":")
  end
end

describe TreeSitter::Language do
  it "lists symbols, fields and states" do
    pair = JSON_GRAMMAR.symbol("pair").not_nil!
    JSON_GRAMMAR.symbol_name(pair).should eq("pair")
    JSON_GRAMMAR.symbol_type(pair).should eq(TreeSitter::Language::SymbolType::Regular)
    brace = JSON_GRAMMAR.symbol("{", named: false).not_nil!
    JSON_GRAMMAR.symbol_type(brace).should eq(TreeSitter::Language::SymbolType::Anonymous)
    JSON_GRAMMAR.symbol("nope").should be_nil
    JSON_GRAMMAR.symbol_count.should be > pair
    JSON_GRAMMAR.field_count.should eq(2)
    JSON_GRAMMAR.field_name(JSON_GRAMMAR.field_id("value").not_nil!).should eq("value")
    JSON_GRAMMAR.field_id("nope").should be_nil
    JSON_GRAMMAR.state_count.should be > 1
  end

  it "lists supertypes and the symbols valid in a state" do
    JSON_GRAMMAR.supertypes.should eq([] of Int32)
    valid = JSON_GRAMMAR.valid_symbols(1)
    valid.should contain(JSON_GRAMMAR.symbol("{", named: false).not_nil!)
    state = JSON_GRAMMAR.next_state(1, JSON_GRAMMAR.symbol("object").not_nil!)
    state.should be > 0
  end

  it "reads the version of ABI 15 grammars" do
    SCANNED_GRAMMAR.version.should eq(SemanticVersion.new(0, 1, 0))
  end

  it "names the ERROR symbol and finds only whole names" do
    error = JSON_GRAMMAR.symbol("ERROR").should_not be_nil
    error.should eq(TreeSitter::Language::ERROR_SYMBOL)
    JSON_GRAMMAR.symbol_name(error).should eq("ERROR")
    ["E", "ERR", "", "end", "nope"].each { |name| JSON_GRAMMAR.symbol(name).should be_nil }
    tree = TreeSitter::Parser.new(JSON_GRAMMAR).parse("[1 ?]")
    node = tree.root.descendant(3, 4).should_not be_nil
    until node.error?
      node = node.parent.should_not be_nil
    end
    JSON_GRAMMAR.symbol_name(node.symbol).should eq("ERROR")
  end

  it "answers out-of-range symbols and states without reading past the tables" do
    count = JSON_GRAMMAR.symbol_count
    JSON_GRAMMAR.symbol_type(count + 10).should be_nil
    JSON_GRAMMAR.symbol_type(-1).should be_nil
    JSON_GRAMMAR.subtypes(5000).should be_empty
    JSON_GRAMMAR.subtypes(-1).should be_empty
    JSON_GRAMMAR.next_state(JSON_GRAMMAR.state_count, 1).should eq(0)
    JSON_GRAMMAR.next_state(1, count + 10).should eq(0)
    JSON_GRAMMAR.next_state(-1, -1).should eq(0)
  end
end
