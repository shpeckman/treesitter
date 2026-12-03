# spec/discovery_spec.cr

require "./spec_helper"
require "file_utils"

# Runs the block with a fresh temporary directory, removed afterwards.
def with_temporary_directory(label : String, & : String ->) : Nil
  root = File.join(Dir.tempdir, "treesitter-#{label}-#{Process.pid}-#{Random.rand(1_000_000)}")
  Dir.mkdir_p(root)
  begin
    yield root
  ensure
    FileUtils.rm_rf(root)
  end
end

# Writes *text* to *directory*/*language*/*kind*.scm.
def write_query(directory : String, language : String, kind : String, text : String) : Nil
  Dir.mkdir_p(File.join(directory, language))
  File.write(File.join(directory, language, "#{kind}.scm"), text)
end

# Runs the block with `Queries.directories` set to *directories*, restoring them afterwards.
def with_query_directories(directories : Array(String), &) : Nil
  previous = TreeSitter::Queries.directories
  TreeSitter::Queries.directories = directories
  begin
    yield
  ensure
    TreeSitter::Queries.directories = previous
  end
end

describe TreeSitter::Queries do
  it "searches the XDG data directory by default" do
    home = ENV["XDG_DATA_HOME"]?
    expected = home && !home.empty? ? home : File.join(Path.home.to_s, ".local", "share")
    TreeSitter::Queries.directories.first.should eq(File.join(expected, "tree-sitter", "queries"))
  end

  it "reads the query of the first directory holding it" do
    with_temporary_directory("queries") do |root|
      first = File.join(root, "first")
      second = File.join(root, "second")
      write_query(second, "json", "highlights", "(number) @second\n")
      with_query_directories([first, second]) do
        TreeSitter::Queries.read("json", "highlights").should eq("(number) @second\n")
        TreeSitter::Queries.read("json", "folds").should be_nil
        TreeSitter::Queries.read("missing", "highlights").should be_nil
        write_query(first, "json", "highlights", "(number) @first\n")
        TreeSitter::Queries.read("json", "highlights").should eq("(number) @first\n")
        TreeSitter::Queries.paths("json", "highlights").should eq([File.join(first, "json", "highlights.scm"),
                                                                   File.join(second, "json", "highlights.scm")])
      end
    end
  end

  it "searches the directories passed instead of the global ones" do
    with_temporary_directory("queries") do |root|
      first = File.join(root, "first")
      second = File.join(root, "second")
      write_query(first, "json", "highlights", "(number) @first\n")
      write_query(second, "json", "highlights", "(number) @second\n")
      with_query_directories([first]) do
        TreeSitter::Queries.read("json", "highlights", [second]).should eq("(number) @second\n")
        TreeSitter::Queries.paths("json", "highlights", [second]).should eq([File.join(second, "json", "highlights.scm")])
        TreeSitter::Queries.read("json", "highlights").should eq("(number) @first\n")
      end
    end
  end

  it "appends extensions from later directories" do
    with_temporary_directory("queries") do |root|
      first = File.join(root, "first")
      second = File.join(root, "second")
      write_query(first, "json", "highlights", ";; extends\n(string) @extra\n")
      write_query(second, "json", "highlights", "(number) @base\n")
      with_query_directories([first, second]) do
        TreeSitter::Queries.read("json", "highlights").should eq("(number) @base\n\n;; extends\n(string) @extra\n")
      end
    end
  end

  it "puts inherited queries first, recursively and once each" do
    with_temporary_directory("queries") do |root|
      write_query(root, "a", "highlights", "; inherits: b,c\n(a) @a\n")
      write_query(root, "b", "highlights", "; inherits: c\n(b) @b\n")
      write_query(root, "c", "highlights", "; inherits: a\n(c) @c\n")
      with_query_directories([root]) do
        TreeSitter::Queries.read("a", "highlights").should eq("; inherits: a\n(c) @c\n\n" \
                                                              "; inherits: c\n(b) @b\n\n" \
                                                              "; inherits: b,c\n(a) @a\n")
      end
    end
  end

  it "inherits parenthesized languages only for the language read" do
    with_temporary_directory("queries") do |root|
      write_query(root, "top", "highlights", "; inherits: middle\n(top) @top\n")
      write_query(root, "middle", "highlights", "; inherits: (optional)\n(middle) @middle\n")
      write_query(root, "optional", "highlights", "(optional) @optional\n")
      with_query_directories([root]) do
        TreeSitter::Queries.read("middle", "highlights").not_nil!.should start_with("(optional) @optional\n")
        TreeSitter::Queries.read("top", "highlights").not_nil!.should_not contain("@optional")
      end
    end
  end

  it "raises Error for a query file it cannot read" do
    with_temporary_directory("queries") do |root|
      Dir.mkdir_p(File.join(root, "json"))
      path = File.join(root, "json", "highlights.scm")
      File.write(path, "(number) @number\n")
      File.chmod(path, 0o000)
      with_query_directories([root]) do
        if File::Info.readable?(path)
          pending!("running as a user who can read any file")
        else
          expect_raises(TreeSitter::Error, /cannot read query file/) { TreeSitter::Queries.read("json", "highlights") }
        end
      end
    end
  end
end

describe TreeSitter::LanguageConfiguration do
  it "reads and joins the query files of a kind" do
    with_temporary_directory("config") do |root|
      Dir.mkdir_p(File.join(root, "queries"))
      File.write(File.join(root, "queries", "highlights.scm"), "(number) @number")
      File.write(File.join(root, "queries", "extra.scm"), "(string) @string")
      json = %({"grammars": [{"name": "json", "highlights": ["queries/highlights.scm", "queries/extra.scm"],
                 "tags": "queries/missing.scm"}]})
      config = TreeSitter::LanguageConfiguration.parse(json, root).first
      config.query("highlights").should eq("(number) @number\n(string) @string")
      config.query("locals").should be_nil
      expect_raises(TreeSitter::Error, /cannot read query file/) { config.query("tags") }
      expect_raises(ArgumentError, /unknown query kind folds/) { config.query("folds") }
    end
  end
end

describe "TreeSitter::HighlightConfiguration.load" do
  it "loads an installed grammar with its installed queries" do
    with_temporary_directory("installed") do |root|
      libraries = File.join(root, "lib")
      queries = File.join(root, "queries")
      Dir.mkdir_p(libraries)
      FileUtils.cp(TreeSitter::Fixture.library("json"), File.join(libraries, "libtree-sitter-json.so"))
      write_query(queries, "json", "highlights", "(number) @number\n(string) @string\n")
      write_query(queries, "json", "locals", "(document) @local.scope\n")
      previous = TreeSitter::Language.directories
      TreeSitter::Language.directories = [libraries]
      begin
        with_query_directories([queries]) do
          config = TreeSitter::HighlightConfiguration.load("json", ["number"])
          config.name.should eq("json")
          config.highlight_names.should eq(["number"])
          config.injection_query.pattern_count.should eq(0)
          config.query.pattern_count.should eq(3)
          events = TreeSitter::Highlighter.new.highlight(config, %([1, "a"]))
          events.count(&.is_a?(TreeSitter::Highlighter::Start)).should eq(1)
          File.delete(File.join(queries, "json", "highlights.scm"))
          expect_raises(TreeSitter::Error, /cannot find highlights query for json/) do
            TreeSitter::HighlightConfiguration.load("json", ["number"])
          end
        end
      ensure
        TreeSitter::Language.directories = previous
      end
    end
  end
end
