# spec/allocator_spec.cr

require "./spec_helper"
require "file_utils"

# A program that counts the runtime's allocations; it runs in its own process, as the allocator must be set before
# the runtime allocates anything.
ALLOCATOR_PROGRAM = <<-CRYSTAL
  require "fixture"

  module Usage
    class_property calls = 0
  end

  language = TreeSitter::Fixture.language("json")
  TreeSitter.allocator = TreeSitter::Allocator.new(
    malloc: ->(size : LibC::SizeT) { Usage.calls += 1; LibC.malloc(size) },
    calloc: ->(count : LibC::SizeT, size : LibC::SizeT) { Usage.calls += 1; LibC.malloc(count * size).tap(&.as(UInt8*).clear(count * size)) },
    realloc: ->(pointer : Void*, size : LibC::SizeT) { Usage.calls += 1; LibC.realloc(pointer, size) },
    free: ->(pointer : Void*) { LibC.free(pointer) })
  puts TreeSitter.allocator.nil?
  puts TreeSitter::Parser.new(language).parse("[1, 2]").root
  puts Usage.calls > 0
  begin
    TreeSitter.allocator = nil
  rescue error : TreeSitter::Error
    puts error.message
  end
  TreeSitter::Fixture.clean
  CRYSTAL

describe TreeSitter::Allocator do
  it "rejects closures" do
    limit = 10
    expect_raises(ArgumentError, /must not be closures/) do
      TreeSitter::Allocator.new(
        malloc: ->(size : LibC::SizeT) { LibC.malloc(size + limit) },
        calloc: ->(count : LibC::SizeT, size : LibC::SizeT) { LibC.malloc(count * size).tap(&.as(UInt8*).clear(count * size)) },
        realloc: ->(pointer : Void*, size : LibC::SizeT) { LibC.realloc(pointer, size) },
        free: ->(pointer : Void*) { LibC.free(pointer) })
    end
  end

  it "cannot change once the runtime allocated memory" do
    TreeSitter::Parser.new(JSON_GRAMMAR)
    expect_raises(TreeSitter::Error, /before the runtime allocates memory/) { TreeSitter.allocator = nil }
  end

  it "allocates the runtime's memory with the given functions" do
    directory = File.join(Dir.tempdir, "treesitter-allocator-#{Process.pid}")
    Dir.mkdir_p(directory)
    begin
      program = File.join(directory, "program.cr")
      File.write(program, ALLOCATOR_PROGRAM)
      output = IO::Memory.new
      error = IO::Memory.new
      path = "#{File.expand_path("../src", __DIR__)}:#{Crystal::PATH}"
      status = Process.run("crystal", ["run", "--no-color", program], env: {"CRYSTAL_PATH" => path},
        output: output, error: error)
      fail error.to_s unless status.success?
      output.to_s.lines.should eq([
        "false",
        "(document (array (number) (number)))",
        "true",
        "the allocator must be set before the runtime allocates memory",
      ])
    ensure
      FileUtils.rm_rf(directory)
    end
  end
end
