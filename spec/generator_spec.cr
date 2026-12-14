# spec/generator_spec.cr

require "./spec_helper"
require "file_utils"
require "../src/tree_sitter/generator"
require "./grammars/json"
require "./grammars/scanned"
require "../languages/tree/tree"

JSON_INPUTS = [
  %({"a": [1, 2.5e3, -0, true, false, null, "x\\n\\u00e9"], "b": {}}),
  %([]),
  %("only a string"),
  %(// comment\n[/* block */ 1]),
  %([1,,2),
  %({"a" 1}),
  %({"a": [}),
  %(tru),
  %(),
]

# *text* with *count* random edits: inserted punctuation or deleted ranges.
def mutate(text : String, random : Random, count : Int32) : String
  pieces = ["\"", "'", "[", "]", "{", "}", "(", ")", ",", ":", "`", "*", "_", "~", "#", "-", "\\", "/", "\n", " ",
            "├─╴", "╰─╴", "│", "…"]
  count.times do
    if text.empty? || random.next_bool
      text = text.insert(random.rand(0..text.size), pieces.sample(random))
    else
      start = random.rand(0...text.size)
      text = text.delete_at(start, random.rand(1..Math.min(8, text.size - start)))
    end
  end
  text
end

describe TreeSitter::Generator do
  grammars = {
    "json" => {TreeSitter::Grammars::Json.language, JSON_GRAMMAR, JSON_INPUTS},
    "tree" => {
      TreeSitter::Grammars::Tree.language, TREE_GRAMMAR,
      corpus_tests(File.join(TreeSitter::Fixture::SOURCES, "tree")).map(&.input) +
      [File.read(File.join(TreeSitter::Fixture::SOURCES, "tree", "examples", "basic.tree"))],
    },
    "scanned" => {
      TreeSitter::Grammars::Scanned.language, SCANNED_GRAMMAR,
      ["ab << x >> y", "<<>><<a>>", "a << b", "a >> b <<", "", "<< x\n y >> z << w >>"],
    },
  }

  outputs = {"json" => "spec/grammars/json.cr", "tree" => "languages/tree/tree.cr", "scanned" => "spec/grammars/scanned.cr"}
  scanners = {"scanned" => "spec/fixtures/scanned/scanner.c"}

  grammars.each do |name, (converted, native, inputs)|
    it "writes the committed conversion of #{name}" do
      output = outputs[name]
      expected = IO::Memory.new
      source = File.read(File.join(TreeSitter::Fixture::SOURCES, name, "parser.c"))
      Dir.cd(File.expand_path("..", __DIR__)) do
        TreeSitter::Generator.generate(source, expected, path: output, requirement: "../../src/treesitter",
          scanner: scanners[name]?)
      end
      unless File.read(File.expand_path("../#{output}", __DIR__)) == expected.to_s
        scanner = scanners[name]?.try { |path| "--scanner #{path} " }
        fail "#{output} is stale; regenerate it with: crystal run src/generate.cr -- " \
             "--require ../../src/treesitter #{scanner}spec/fixtures/#{name}/parser.c #{output}"
      end
    end

    it "converts #{name} into a grammar that parses like the C one" do
      converted.name.should eq(native.name)
      converted.abi_version.should eq(native.abi_version)
      inputs.size.should be > 0
      inputs.each do |text|
        outline(TreeSitter::Parser.new(converted).parse(text).root)
          .should eq(outline(TreeSitter::Parser.new(native).parse(text).root))
      end
    end

    it "converts #{name} into a grammar that recovers from errors like the C one" do
      random = Random.new(42)
      200.times do
        text = mutate(inputs.sample(random), random, random.rand(1..4))
        outline(TreeSitter::Parser.new(converted).parse(text).root)
          .should eq(outline(TreeSitter::Parser.new(native).parse(text).root))
      end
    end
  end

  it "requires the scanner source of a grammar with an external scanner" do
    source = File.read(File.join(TreeSitter::Fixture::SOURCES, "scanned", "parser.c"))
    expect_raises(TreeSitter::Error, "the grammar has an external scanner: pass its scanner.c") do
      TreeSitter::Generator.generate(source, IO::Memory.new, path: "scanned.cr")
    end
  end

  it "links a C++ scanner with the C++ compiler" do
    source = File.read(File.join(TreeSitter::Fixture::SOURCES, "scanned", "parser.c"))
    output = IO::Memory.new
    TreeSitter::Generator.generate(source, output, path: "/tmp/out/scanned.cr", scanner: "/tmp/src/scanner.cc")
    output.to_s.should contain("${CXX:-c++} -c")
    output.to_s.should contain(%(\\"\#{__DIR__}/../src/scanner.cc\\"` -lstdc++))
  end

  it "builds the scanner from a directory with spaces and reports compile errors" do
    dir = File.join(Dir.tempdir, "ts scanner #{Random.rand(1_000_000)}")
    Dir.mkdir_p(File.join(dir, "tree_sitter"))
    begin
      source = File.read(File.join(TreeSitter::Fixture::SOURCES, "scanned", "parser.c"))
      scanner = File.join(dir, "scanner.c")
      File.copy(File.join(TreeSitter::Fixture::SOURCES, "scanned", "scanner.c"), scanner)
      Dir.glob(File.join(TreeSitter::Fixture::SOURCES, "scanned", "tree_sitter", "*.h")) do |header|
        File.copy(header, File.join(dir, "tree_sitter", File.basename(header)))
      end
      output = IO::Memory.new
      TreeSitter::Generator.generate(source, output, path: File.join(dir, "scanned.cr"), scanner: scanner)
      command = output.to_s[/`(sh -c .*)`/, 1].gsub("\\\"", "\"").gsub("\\\\", "\\")
        .gsub("\#{__DIR__}", dir)
      run = -> {
        printed = IO::Memory.new
        status = Process.run(command, shell: true, output: printed, error: Process::Redirect::Close)
        {status.success?, printed.to_s.strip}
      }
      ok, object = run.call
      ok.should be_true
      object.should_not contain(' ')
      File.exists?(object).should be_true
      built = File.info(scanner + ".o").modification_time
      run.call[0].should be_true
      File.info(scanner + ".o").modification_time.should eq(built)
      File.touch(File.join(dir, "tree_sitter", "parser.h"), built + 1.second)
      run.call[0].should be_true
      File.info(scanner + ".o").modification_time.should be > built
      File.write(scanner, "this is not C")
      File.touch(scanner, built + 2.seconds)
      run.call.should eq({false, ""})
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "rejects source without a language" do
    expect_raises(TreeSitter::Error, "parser.c has no TSLanguage definition") do
      TreeSitter::Generator.generate("", IO::Memory.new, path: "empty.cr")
    end
  end
end
