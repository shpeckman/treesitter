# spec/ide_spec.cr

require "./spec_helper"
require "../src/ide"

private def ide_tree(text : String) : TreeSitter::Tree
  TreeSitter::Parser.new(JSON_GRAMMAR).parse(text)
end

describe TreeSitter::FileType do
  it "detects grammars by name, extension and shebang" do
    TreeSitter::FileType.detect("src/main.rs").should eq("rust")
    TreeSitter::FileType.detect("lib/A.CR").should eq("crystal")
    TreeSitter::FileType.detect("build/Makefile").should eq("make")
    TreeSitter::FileType.detect("bin/run", "#!/usr/bin/env -S python3 -u\n").should eq("python")
    TreeSitter::FileType.detect("notes.unknown").should be_nil
    TreeSitter::FileType.detect("queries/crystal/tags.scm").should eq("query")
    TreeSitter::FileType.detect("lib/init.scm").should eq("scheme")
  end

  it "detects git files by name and trailing path" do
    TreeSitter::FileType.detect("repo/.git/COMMIT_EDITMSG").should eq("gitcommit")
    TreeSitter::FileType.detect(".git/rebase-merge/git-rebase-todo").should eq("git_rebase")
    TreeSitter::FileType.detect("/home/u/.gitconfig").should eq("git_config")
    TreeSitter::FileType.detect("repo/.git/config").should eq("git_config")
    TreeSitter::FileType.detect("/home/u/.config/git/config").should eq("git_config")
    TreeSitter::FileType.detect("repo/.git/info/exclude").should eq("gitignore")
    TreeSitter::FileType.detect("repo/.git/info/sparse-checkout").should eq("gitignore")
    TreeSitter::FileType.detect("/home/u/.config/git/ignore").should eq("gitignore")
    TreeSitter::FileType.detect("repo/.gitattributes").should eq("gitattributes")
    TreeSitter::FileType.detect("app/config").should be_nil
    TreeSitter::FileType.for_language_id("ignore").should eq("gitignore")
  end

  it "maps LSP language ids" do
    TreeSitter::FileType.for_language_id("shellscript").should eq("bash")
    TreeSitter::FileType.for_language_id("typescriptreact").should eq("tsx")
    TreeSitter::FileType.for_language_id("tree-sitter-lang").should eq("tree_sitter_lang")
    TreeSitter::FileType.for_language_id("plaintext").should be_nil
  end

  it "registers new file types" do
    TreeSitter::FileType.register("spec_lang", extensions: %w(.speclang), names: %w(Specfile),
      paths: %w(.spec/settings), interpreters: %w(specsh), language_ids: %w(spec-language))
    TreeSitter::FileType.detect("a.speclang").should eq("spec_lang")
    TreeSitter::FileType.detect("x/Specfile").should eq("spec_lang")
    TreeSitter::FileType.detect("x", "#!/bin/specsh").should eq("spec_lang")
    TreeSitter::FileType.for_language_id("spec-language").should eq("spec_lang")
    TreeSitter::FileType.extensions("spec_lang").should contain("speclang")
    TreeSitter::FileType.names("spec_lang").should eq(["Specfile"])
    TreeSitter::FileType.detect("x/.spec/settings").should eq("spec_lang")
    TreeSitter::FileType.detect("x/settings").should be_nil
    TreeSitter::FileType.paths("spec_lang").should eq([".spec/settings"])
  end
end

describe TreeSitter::Folds do
  it "returns multi-line fold rows, outer first" do
    text = %({\n  "a": [\n    1\n  ],\n  "b": [1]\n}\n)
    query = TreeSitter::Query.new(JSON_GRAMMAR, "[(object) (array)] @fold")
    TreeSitter::Folds.rows(query, ide_tree(text).root, text).should eq([0..5, 1..3])
  end
end

describe TreeSitter::Locals do
  query = TreeSitter::Query.new(JSON_GRAMMAR, <<-SCM)
    (object) @local.scope
    (pair key: (string) @local.definition.var)
    (pair value: (string) @local.reference)
    SCM
  text = %({"x": "x", "y": {"x": "x", "z": "y"}, "w": "q"})

  it "resolves references to the innermost definition" do
    locals = TreeSitter::Locals.new(query, ide_tree(text).root, text)
    outer = locals.symbol(7).not_nil!
    definition = locals.definition(outer).not_nil!
    definition.node.start_byte.should eq(1)
    definition.kind.should eq("var")
    locals.references(outer).map(&.start_byte).should eq([1, 6])
    inner = locals.symbol(TreeSitter::Point.new(0, 24)).not_nil!
    locals.references(inner).map(&.start_byte).should eq([17, 22])
    locals.definition(locals.symbol(34).not_nil!).not_nil!.node.start_byte.should eq(11)
  end

  it "lists every definition in text order" do
    locals = TreeSitter::Locals.new(query, ide_tree(text).root, text)
    locals.definitions.map(&.node.start_byte).should eq([1, 11, 17, 27, 38])
  end

  it "lists visible definitions innermost first" do
    locals = TreeSitter::Locals.new(query, ide_tree(text).root, text)
    locals.definitions(locals.symbol(22).not_nil!).map(&.name).should eq(%w("x" "z" "y" "w"))
  end

  it "keeps undefined names to their own references" do
    locals = TreeSitter::Locals.new(query, ide_tree(text).root, text)
    name = locals.symbol(43).not_nil!
    locals.definition(name).should be_nil
    locals.references(name).map(&.start_byte).should eq([43])
  end

  it "joins the definitions of a name in one scope" do
    redefined = %({"x": "x", "x": "x", "y": {"z": "x"}})
    locals = TreeSitter::Locals.new(query, ide_tree(redefined).root, redefined)
    expected = [1, 6, 11, 16, 32]
    {1, 11, 16, 32}.each { |byte| locals.references(locals.symbol(byte).not_nil!).map(&.start_byte).should eq(expected) }
    locals.definition(locals.symbol(11).not_nil!).not_nil!.node.start_byte.should eq(11)
    locals.definition(locals.symbol(32).not_nil!).not_nil!.node.start_byte.should eq(1)
  end

  it "stops at scopes that do not inherit" do
    sealed = TreeSitter::Query.new(JSON_GRAMMAR, <<-SCM)
      ((object) @local.scope (#set! local.scope-inherits false))
      (pair key: (string) @local.definition)
      (pair value: (string) @local.reference)
      SCM
    nested = %({"x": 1, "o": {"a": "x"}})
    locals = TreeSitter::Locals.new(sealed, ide_tree(nested).root, nested)
    locals.definition(locals.symbol(20).not_nil!).should be_nil
  end
end

private class WideIndents < TreeSitter::Indents
  def display_column(row : Int32, column : Int32) : Int32
    super + 2
  end
end

describe TreeSitter::Indents do
  text = %({\n  "a": [\n    1,\n\n  ],\n  "b": 2\n}\n)

  it "follows nvim-treesitter indent captures" do
    query = TreeSitter::Query.new(JSON_GRAMMAR, <<-SCM)
      [(object) (array)] @indent.begin
      ["}" "]"] @indent.branch
      SCM
    indents = TreeSitter::Indents.new(query, ide_tree(text).root, text, width: 2)
    (0..6).map { |row| indents.indent(row) }.should eq([0, 2, 4, 4, 2, 2, 0])
    indents.indent(99).should be_nil
  end

  it "translates legacy nvim capture names" do
    query = TreeSitter::Query.new(JSON_GRAMMAR, "[(object) (array)] @indent [\"}\" \"]\"] @branch")
    indents = TreeSitter::Indents.new(query, ide_tree(text).root, text, width: 2)
    (0..6).map { |row| indents.indent(row) }.should eq([0, 2, 4, 4, 2, 2, 0])
  end

  it "keeps the indentation of @indent.auto lines" do
    query = TreeSitter::Query.new(JSON_GRAMMAR, "(array) @indent.auto")
    indents = TreeSitter::Indents.new(query, ide_tree(text).root, text)
    indents.indent(2).should be_nil
  end

  it "reads lines that keep their newline over a source" do
    tree = ide_tree(text)
    lines = text.lines(chomp: false)
    source = TreeSitter::StringSource.new(text)
    nvim = TreeSitter::Query.new(JSON_GRAMMAR, "[(object) (array)] @indent.begin [\"}\" \"]\"] @indent.branch")
    helix = TreeSitter::Query.new(JSON_GRAMMAR, "[(object) (array)] @indent [\"}\" \"]\"] @outdent")
    {nvim => TreeSitter::Indents::Convention::Nvim, helix => TreeSitter::Indents::Convention::Helix}.each do |query, convention|
      from_lines = TreeSitter::Indents.new(query, tree.root, source, lines, convention: convention, width: 2)
      from_text = TreeSitter::Indents.new(query, tree.root, text, convention: convention, width: 2)
      (0..6).map { |row| from_lines.indent(row) }.should eq((0..6).map { |row| from_text.indent(row) })
      (0..6).map { |row| from_lines.indent(row) }.should eq([0, 2, 4, 4, 2, 2, 0])
    end
  end

  it "follows Helix indent captures" do
    query = TreeSitter::Query.new(JSON_GRAMMAR, "[(object) (array)] @indent [\"}\" \"]\"] @outdent")
    indents = TreeSitter::Indents.new(query, ide_tree(text).root, text, convention: :helix, width: 2)
    (0..6).map { |row| indents.indent(row) }.should eq([0, 2, 4, 4, 2, 2, 0])
  end

  it "aligns to an open delimiter, measured by #display_column" do
    aligned = %({"日本": [1,\n2]}\n)
    query = TreeSitter::Query.new(JSON_GRAMMAR, %((array) @indent.align (#set! indent.open_delimiter "[")))
    TreeSitter::Indents.new(query, ide_tree(aligned).root, aligned).indent(1).should eq(8)
    WideIndents.new(query, ide_tree(aligned).root, aligned).indent(1).should eq(10)
  end

  it "measures tabs to the tab stop" do
    TreeSitter::Indents.indentation("\t  x", 8).should eq(10)
    TreeSitter::Indents.indentation(" \tx", 4).should eq(4)
  end

  it "widens rows to whole top-level nodes" do
    root = ide_tree(text).root
    TreeSitter::Indents.window(root, 2..3).should eq(0..6)
  end
end
