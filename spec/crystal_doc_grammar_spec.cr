# spec/crystal_doc_grammar_spec.cr

require "./spec_helper"
require "../grammars/crystal-doc/crystal-doc"

CRYSTAL_DOC = File.expand_path("../grammars/crystal-doc", __DIR__)

# A corpus test: its title, input text and expected tree.
record CorpusTest, title : String, input : String, expected : String

# The corpus tests in *directory*, in the format of `tree-sitter test`: the last line of three or more dashes in a
# test separates its input from its expected tree, so inputs may contain such lines.
def corpus_tests(directory : String) : Array(CorpusTest)
  Dir.glob(File.join(directory, "test", "corpus", "*.txt")).sort.flat_map do |path|
    headers = File.read(path).scan(/^(=+)[^\n]*\n([^\n]*)\n\1[^\n]*\n/m)
    headers.map_with_index do |header, index|
      body = header.post_match[0, (headers[index + 1]?.try(&.begin) || header.string.size) - header.end]
      divider = body.scan(/^-{3,}[^\n]*$/m).last? || raise "corpus test #{header[2]} has no divider"
      CorpusTest.new(header[2].strip, body[0, Math.max(divider.begin - 1, 0)], body[divider.end..])
    end
  end
end

# *text* with whitespace collapsed the way `tree-sitter test` compares trees.
def normalize_tree(text : String) : String
  text.gsub(/\s+/, " ").gsub("( ", "(").gsub(" )", ")").strip
end

# The S-expression of *node* in the format of `tree-sitter test`: named nodes only, with field names when *fields*.
def sexp(node : TreeSitter::Node, fields : Bool, io : IO = IO::Memory.new, field : String? = nil) : String
  if node.missing?
    io << ' ' unless io.empty?
    io << field << ": " if fields && field
    io << "(MISSING " << (node.named? ? node.type : node.type.inspect) << ')'
    return io.to_s
  end
  if node.named?
    io << ' ' unless io.empty?
    io << field << ": " if fields && field
    io << '(' << node.type
  end
  node.child_count.times do |index|
    sexp(node.child(index).not_nil!, fields, io, node.field_name_for_child(index))
  end
  io << ')' if node.named?
  io.to_s
end

describe "crystal-doc grammar" do
  language = TreeSitter::Grammars::CrystalDoc.language
  tests = corpus_tests(CRYSTAL_DOC)

  it "reads the corpus" do
    tests.size.should be > 0
  end

  tests.each do |test|
    it "parses #{test.title}" do
      expected = normalize_tree(test.expected)
      fields = expected.matches?(/\w: \(/)
      sexp(TreeSitter::Parser.new(language).parse(test.input).root, fields).should eq(expected)
    end
  end
end
