# spec/crystal_doc_grammar_spec.cr

require "./spec_helper"
require "../languages/crystal_doc/crystal_doc"

CRYSTAL_DOC = File.join(TreeSitter::Fixture::SOURCES, "crystal-doc")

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
