# src/node_types.cr

require "option_parser"
require "./tree_sitter/error"
require "./tree_sitter/node_types"

requirement = "treesitter"
usage = ""
OptionParser.parse do |parser|
  parser.banner = "Usage: crystal run src/node_types.cr -- [options] NODE_TYPES_JSON MODULE OUTPUT_CR"
  parser.on("--require PATH", "Path the output requires for TreeSitter (default: treesitter)") { |path| requirement = path }
  parser.on("-h", "--help", "Show this help") do
    puts parser
    exit
  end
  usage = parser.to_s
end
abort usage unless ARGV.size == 3

input, output = ARGV[0], ARGV[2]
module_name = ARGV[1]
text = IO::Memory.new
begin
  TreeSitter::NodeTypes.generate(File.read(input), text, module_name: module_name, requirement: requirement)
rescue error : TreeSitter::Error
  abort "#{input}: #{error.message}"
end
File.write(output, text.to_s)
