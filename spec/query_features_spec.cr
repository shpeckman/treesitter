# spec/query_features_spec.cr

require "./spec_helper"

QUERY_TEXT = %({"a": [1, "x"], "b": {"c": 2}})

describe TreeSitter::Query do
  tree = TreeSitter::Parser.new(JSON_GRAMMAR).parse(QUERY_TEXT)
  root = tree.root

  it "keeps only matches inside a containing range" do
    query = TreeSitter::Query.new(JSON_GRAMMAR, "(pair) @pair")
    all = [] of String
    query.each_capture(root, QUERY_TEXT) { |capture| all << capture.node.type }
    all.size.should eq(3)
    inside = [] of Int32
    query.each_capture(root, QUERY_TEXT, containing: 20...31) { |capture| inside << capture.node.start_byte }
    inside.should eq([22])
    points = [] of Int32
    query.each_match(root, QUERY_TEXT, containing: TreeSitter::Point.new(0, 0)..TreeSitter::Point.new(0, 14)) do |match|
      points << match.captures.first.node.start_byte
    end
    points.should eq([1])
  end

  it "limits the start depth of matches" do
    query = TreeSitter::Query.new(JSON_GRAMMAR, "(pair) @pair")
    query.max_start_depth = 2
    found = [] of Int32
    query.each_capture(root, QUERY_TEXT) { |capture| found << capture.node.start_byte }
    found.should eq([1, 16])
    query.max_start_depth = nil
    count = 0
    query.each_capture(root, QUERY_TEXT) { count += 1 }
    count.should eq(3)
  end

  it "stops a run after its timeout" do
    text = "[" + (["{\"k\": [1, 2, 3]}"] * 20_000).join(", ") + "]"
    big = TreeSitter::Parser.new(JSON_GRAMMAR).parse(text)
    query = TreeSitter::Query.new(JSON_GRAMMAR, "(number) @n")
    query.timeout = 1.microsecond
    count = 0
    query.each_capture(big.root, text) { count += 1 }
    query.timed_out?.should be_true
    count.should be < 60_000
    query.timeout = nil
    query.each_capture(root, QUERY_TEXT) { }
    query.timed_out?.should be_false
  end

  it "describes its patterns" do
    source = "(pair key: (string) @key)\n((number) @n (#is-not? local) (#strip! @n \"x\" ) (#select-adjacent! @n @n))\n(string)* @s"
    query = TreeSitter::Query.new(JSON_GRAMMAR, source)
    query.pattern_range(0).should eq(0...26)
    source[query.pattern_range(1)].should start_with("((number)")
    query.rooted?(0).should be_true
    query.non_local?(0).should be_false
    query.guaranteed_at?(0).should be_false
    query.quantifier(0, "key").should eq(TreeSitter::Query::Quantifier::One)
    query.quantifier(0, "n").should eq(TreeSitter::Query::Quantifier::Zero)
    query.quantifier(2, "s").should eq(TreeSitter::Query::Quantifier::ZeroOrMore)
    query.property_predicates(1).should eq([TreeSitter::Query::PropertyPredicate.new("local", nil, nil, false)])
    query.directives(1).should eq([
      TreeSitter::Query::Directive.new("strip!", ["n"], ["x"]),
      TreeSitter::Query::Directive.new("select-adjacent!", ["n", "n"], [] of String),
    ])
    query.directives(0).should be_empty
  end

  it "disables captures and patterns" do
    query = TreeSitter::Query.new(JSON_GRAMMAR, "(pair key: (string) @key value: (_) @value)\n(number) @n")
    query.disable_capture("key")
    query.disable_pattern(1)
    names = [] of String
    query.each_capture(root, QUERY_TEXT) { |capture| names << capture.name }
    names.uniq.should eq(["value"])
  end
end

describe "TreeSitter::Query predicates" do
  tree = TreeSitter::Parser.new(JSON_GRAMMAR).parse(QUERY_TEXT)
  root = tree.root

  numbers = ->(source : String) {
    found = [] of String
    TreeSitter::Query.new(JSON_GRAMMAR, source).each_capture(root, QUERY_TEXT) do |capture|
      found << QUERY_TEXT.byte_slice(capture.node.start_byte, capture.node.end_byte - capture.node.start_byte)
    end
    found
  }

  it "tests ancestors and parents by type" do
    numbers.call(%(((number) @n (#has-ancestor? @n object pair)))).should eq(["1", "2"])
    numbers.call(%(((number) @n (#has-ancestor? @n array)))).should eq(["1"])
    numbers.call(%(((number) @n (#not-has-ancestor? @n array)))).should eq(["2"])
    numbers.call(%(((number) @n (#has-parent? @n pair)))).should eq(["2"])
    numbers.call(%(((number) @n (#not-has-parent? @n pair)))).should eq(["1"])
  end

  it "tests whether the text contains a string" do
    numbers.call(%(((string) @s (#contains? @s "x" "c")))).should eq([%("x"), %("c")])
    numbers.call(%(((string) @s (#not-contains? @s "x" "c")))).should eq([%("a"), %("b")])
  end

  it "evaluates registered predicates in place of unknown and built-in ones" do
    query = TreeSitter::Query.new(JSON_GRAMMAR,
      %(((number) @n (#parity? @n "even")) ((string) @s (#eq? @s "\\"a\\"")) ((pair) @p (#is? local))))
    seen = [] of {Array(String), Array(String)}
    count = -> {
      found = [] of String
      query.each_match(root, QUERY_TEXT) { |match| found << match.captures.first.node.type }
      found.sort
    }
    count.call.should eq(["number", "number", "pair", "pair", "pair", "string"])
    query.predicate("parity?") do |nodes, arguments, source|
      seen << {nodes.map(&.type), arguments}
      nodes.all? { |node| source.text(node.start_byte, node.end_byte).to_i.even? == (arguments[0] == "even") }
    end
    query.predicate("is?") { |nodes, arguments| nodes.empty? && arguments != ["local"] }
    count.call.should eq(["number", "string"])
    seen.should eq([{["number"], ["even"]}, {["number"], ["even"]}])
    query.predicate("eq?") { true }
    count.call.should eq(["number", "string", "string", "string", "string"])
  end
end
