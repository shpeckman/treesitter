# spec/crystal_doc_grammar_spec.cr

require "./spec_helper"
require "../src/tree_sitter/generator"
require "../grammars/crystal-doc/crystal-doc"

CRYSTAL_DOC = File.expand_path("../grammars/crystal-doc", __DIR__)

# The inputs of the corpus tests in *directory*.
def corpus_inputs(directory : String) : Array(String)
  Dir.glob(File.join(directory, "test", "corpus", "*.txt")).sort.flat_map do |path|
    File.read(path).scan(/^(=+)[^\n]*\n[^\n]*\n\1[^\n]*\n(.*?)\n-{3,}[^\n]*$/m).map(&.[2])
  end
end

# The tree under *node* with byte ranges, flags and field names, for comparing parses.
def outline(node : TreeSitter::Node, io : IO = IO::Memory.new, field : String? = nil) : String
  io << field << ": " if field
  io << '(' << node.type << ' ' << node.start_byte << ' ' << node.end_byte
  io << " named" if node.named?
  io << " missing" if node.missing?
  io << " extra" if node.extra?
  io << " error" if node.has_error?
  node.child_count.times do |index|
    io << ' '
    outline(node.child(index).not_nil!, io, node.field_name_for_child(index))
  end
  io << ')'
  io.to_s
end

describe "crystal-doc grammar" do
  native = TreeSitter::Fixture.language("crystal-doc")
  converted = TreeSitter::Grammars::CrystalDoc.language
  inputs = corpus_inputs(CRYSTAL_DOC)

  it "matches the converted parser.c" do
    expected = IO::Memory.new
    TreeSitter::Generator.generate(File.read(File.join(CRYSTAL_DOC, "parser.c")), expected,
      path: "grammars/crystal-doc/crystal-doc.cr", requirement: "../../src/treesitter")
    File.read(File.join(CRYSTAL_DOC, "crystal-doc.cr")).should eq(expected.to_s)
  end

  it "parses every corpus input like the C grammar" do
    inputs.size.should be > 0
    inputs.each do |text|
      outline(TreeSitter::Parser.new(converted).parse(text).root).should eq(outline(TreeSitter::Parser.new(native).parse(text).root))
    end
  end

  it "recovers from malformed input like the C grammar" do
    random = Random.new(42)
    lines = inputs.flat_map(&.lines)
    200.times do
      text = Array.new(random.rand(1..12)) { lines.sample(random) }.join('\n')
      text = text.insert(random.rand(0..text.size), "`*[_~") unless text.empty?
      outline(TreeSitter::Parser.new(converted).parse(text).root).should eq(outline(TreeSitter::Parser.new(native).parse(text).root))
    end
  end
end
