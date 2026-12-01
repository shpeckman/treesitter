# spec/spec_helper.cr

require "spec"
require "../src/fixture"

JSON_GRAMMAR    = TreeSitter::Fixture.language("json")
TREE_GRAMMAR    = TreeSitter::Fixture.language("tree")
SCANNED_GRAMMAR = TreeSitter::Fixture.language("scanned")

Spec.after_suite { TreeSitter::Fixture.clean }

# The node types along the named spine of *node*: itself and its named children, depth first.
def types(node : TreeSitter::Node) : Array(String)
  found = [node.type]
  node.each_named_child { |child| found.concat(types(child)) }
  found
end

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

# Every node under *node*, anonymous ones included, with byte ranges, flags and field names; two parses with equal
# outlines produced the same tree.
def outline(node : TreeSitter::Node, io : IO = IO::Memory.new, field : String? = nil) : String
  io << ' ' unless io.empty?
  io << field << ": " if field
  io << '(' << node.type.inspect << ' ' << node.start_byte << ' ' << node.end_byte
  io << " named" if node.named?
  io << " missing" if node.missing?
  io << " extra" if node.extra?
  io << " error" if node.has_error?
  node.child_count.times do |index|
    outline(node.child(index).not_nil!, io, node.field_name_for_child(index))
  end
  io << ')'
  io.to_s
end
