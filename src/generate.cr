# src/generate.cr

require "option_parser"
require "./tree_sitter/generator"

requirement = "treesitter"
module_name = nil
scanner = nil
usage = ""
OptionParser.parse do |parser|
  parser.banner = "Usage: crystal run src/generate.cr -- [options] PARSER_C OUTPUT_CR"
  parser.on("--require PATH", "Path the output requires for TreeSitter (default: treesitter)") { |path| requirement = path }
  parser.on("--module NAME", "Module under TreeSitter::Grammars (default: grammar name in CamelCase)") { |name| module_name = name }
  parser.on("--scanner PATH", "External scanner source (scanner.c or scanner.cc) of the grammar") { |path| scanner = path }
  parser.on("-h", "--help", "Show this help") do
    puts parser
    exit
  end
  usage = parser.to_s
end
abort usage unless ARGV.size == 2

input, output = ARGV
source = File.read(input)
text = IO::Memory.new
begin
  TreeSitter::Generator.generate(source, text, path: output, requirement: requirement, module_name: module_name, scanner: scanner)
rescue error : TreeSitter::Error
  abort "#{input}: #{error.message}"
end
File.write(output, text.to_s)
