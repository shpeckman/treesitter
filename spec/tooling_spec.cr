# spec/tooling_spec.cr

require "./spec_helper"
require "file_utils"
require "../src/tree_sitter/node_types"
require "./grammars/json_nodes"

describe TreeSitter::LanguageConfiguration do
  json = <<-JSON
    {"grammars": [
      {"name": "ruby", "scope": "source.ruby", "file-types": ["rb", "Rakefile"],
       "highlights": ["queries/highlights.scm", "queries/extra.scm"], "injection-regex": "^(ruby|rb)$",
       "first-line-regex": "^#!.*\\\\bruby"},
      {"name": "erb", "path": "erb", "file-types": ["rb"], "content-regex": "<%", "tags": "queries/tags.scm"}
    ]}
    JSON

  it "reads grammars with absolute query paths" do
    configs = TreeSitter::LanguageConfiguration.parse(json, "/repo")
    ruby, erb = configs
    ruby.name.should eq("ruby")
    ruby.scope.should eq("source.ruby")
    ruby.directory.should eq("/repo")
    ruby.file_types.should eq(["rb", "Rakefile"])
    ruby.highlights.should eq(["/repo/queries/highlights.scm", "/repo/queries/extra.scm"])
    ruby.injections.should be_empty
    erb.directory.should eq("/repo/erb")
    erb.tags.should eq(["/repo/erb/queries/tags.scm"])
    erb.scope.should be_nil
  end

  it "defaults query paths to existing queries files" do
    root = File.join(Dir.tempdir, "treesitter-config-#{Process.pid}")
    Dir.mkdir_p(File.join(root, "queries"))
    File.write(File.join(root, "queries", "highlights.scm"), "")
    File.write(File.join(root, "tree-sitter.json"), %({"grammars": [{"name": "json"}]}))
    begin
      config = TreeSitter::LanguageConfiguration.load(File.join(root, "tree-sitter.json")).first
      config.highlights.should eq([File.join(root, "queries", "highlights.scm")])
      config.locals.should be_empty
    ensure
      FileUtils.rm_rf(root)
    end
  end

  it "detects the language of a file" do
    configs = TreeSitter::LanguageConfiguration.parse(json, "/repo")
    detect = ->(path : String, content : String?) { TreeSitter::LanguageConfiguration.detect(configs, path, content).try(&.name) }
    detect.call("lib/a.rb", nil).should eq("ruby")
    detect.call("Rakefile", nil).should eq("ruby")
    detect.call("a.rb", "<% x %>").should eq("erb")
    detect.call("a.rb", "puts 1").should eq("ruby")
    detect.call("bin/tool", "#!/usr/bin/env ruby\nputs 1").should eq("ruby")
    detect.call("bin/tool", "#!/bin/sh").should be_nil
    detect.call("a.py", nil).should be_nil
  end

  it "finds the language of an injection" do
    configs = TreeSitter::LanguageConfiguration.parse(json, "/repo")
    TreeSitter::LanguageConfiguration.for_injection(configs, "rb").try(&.name).should eq("ruby")
    TreeSitter::LanguageConfiguration.for_injection(configs, "erb").try(&.name).should eq("erb")
    TreeSitter::LanguageConfiguration.for_injection(configs, "python").should be_nil
  end

  it "raises Error for invalid files" do
    expect_raises(TreeSitter::Error, "tree-sitter.json has no grammars") do
      TreeSitter::LanguageConfiguration.parse("{}", "/")
    end
    expect_raises(TreeSitter::Error, "invalid tree-sitter.json") do
      TreeSitter::LanguageConfiguration.parse("{", "/")
    end
    expect_raises(TreeSitter::Error, "invalid content-regex") do
      TreeSitter::LanguageConfiguration.parse(%q<{"grammars": [{"name": "x", "content-regex": "("}]}>, "/")
    end
    [%q<{"grammars": ["ruby"]}>, "[1]", %q<{"grammars": {"name": "x"}}>].each do |json|
      expect_raises(TreeSitter::Error) { TreeSitter::LanguageConfiguration.parse(json, "/") }
    end
  end
end

describe TreeSitter::Assertion do
  text = <<-JSON
    {"key": [1, true]}
    // <- punctuation
    //       ^ number
    // ^^^ !number
    JSON
  tree = TreeSitter::Parser.new(JSON_GRAMMAR).parse(text)

  it "reads assertions from comments" do
    TreeSitter::Assertion.parse(tree, text).should eq([
      TreeSitter::Assertion.new(TreeSitter::Point.new(0, 0), 1, false, "punctuation"),
      TreeSitter::Assertion.new(TreeSitter::Point.new(0, 9), 1, false, "number"),
      TreeSitter::Assertion.new(TreeSitter::Point.new(0, 3), 3, true, "number"),
    ])
  end

  it "checks assertions against query captures" do
    assertions = TreeSitter::Assertion.parse(tree, text)
    good = TreeSitter::Query.new(JSON_GRAMMAR, %((number) @number "{" @punctuation))
    TreeSitter::Assertion.check(assertions, good, tree, text).should be_empty
    bad = TreeSitter::Query.new(JSON_GRAMMAR, %((string) @number))
    TreeSitter::Assertion.check(assertions, bad, tree, text)
      .should eq(["1:1: expected punctuation", "1:10: expected number", "1:4: unexpected number"])
  end
end

describe TreeSitter::NodeTypes do
  it "writes the committed typed nodes of json" do
    output = IO::Memory.new
    json = File.read(File.join(TreeSitter::Fixture::SOURCES, "json", "node-types.json"))
    TreeSitter::NodeTypes.generate(json, output, module_name: "JsonNodes", requirement: "../../src/treesitter")
    unless File.read(File.expand_path("grammars/json_nodes.cr", __DIR__)) == output.to_s
      fail "spec/grammars/json_nodes.cr is stale; regenerate it with: crystal run src/node_types.cr -- " \
           "--require ../../src/treesitter spec/fixtures/json/node-types.json JsonNodes spec/grammars/json_nodes.cr"
    end
  end

  it "wraps nodes in typed structs" do
    text = %({"a": [1, "x\\n"], "b": null})
    root = TreeSitter::Parser.new(JSON_GRAMMAR).parse(text).root
    document = JsonNodes.wrap(root).as(JsonNodes::Document)
    object = document.children.first.as(JsonNodes::Object)
    pairs = object.children
    pairs.map(&.key.class).should eq([JsonNodes::String, JsonNodes::String])
    pairs.map(&.value.class).should eq([JsonNodes::Array, JsonNodes::Null])
    pairs.first.value.as(JsonNodes::Array).children.map(&.class).should eq([JsonNodes::Number, JsonNodes::String])
    string = pairs.first.value.as(JsonNodes::Array).children.last.as(JsonNodes::String)
    string.children.map(&.class).should eq([JsonNodes::StringContent, JsonNodes::EscapeSequence])
    JsonNodes::Pair.from?(root).should be_nil
    JsonNodes::Document.from?(root).try(&.node).should eq(root)
    JsonNodes.wrap(object.node.child(0).not_nil!).should be_a(TreeSitter::Node)
  end

  it "raises Error for invalid node types" do
    expect_raises(TreeSitter::Error, "invalid node-types.json") do
      TreeSitter::NodeTypes.generate("{}", IO::Memory.new, module_name: "X")
    end
    ["[1]", %q<[{"type": "a", "named": true, "fields": {"f": 1}}]>,
     %q<[{"type": "a", "named": true, "subtypes": [1]}]>].each do |json|
      expect_raises(TreeSitter::Error, "invalid node-types.json") do
        TreeSitter::NodeTypes.generate(json, IO::Memory.new, module_name: "X")
      end
    end
  end

  it "gives node types with the same constant name distinct structs" do
    json = %q<[{"type": "_expression", "named": true, "subtypes": [{"type": "expression", "named": true}]},
               {"type": "expression", "named": true}, {"type": "any_node", "named": true}]>
    output = IO::Memory.new
    TreeSitter::NodeTypes.generate(json, output, module_name: "X")
    output.to_s.should contain("alias Expression = Expression2")
    output.to_s.should contain("struct Expression2")
    output.to_s.should contain("struct AnyNode2")
  end
end
