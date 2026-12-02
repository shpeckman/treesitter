# src/tree_sitter/language_configuration.cr

require "json"

module TreeSitter
  # One grammar entry of a grammar repository's `tree-sitter.json`: the file types, regexes and query files that
  # pick and highlight a language. Query paths are absolute; `#query` reads them.
  #
  # ```
  # configs = TreeSitter::LanguageConfiguration.load("tree-sitter-ruby/tree-sitter.json")
  # if config = TreeSitter::LanguageConfiguration.detect(configs, "Rakefile")
  #   language = config.load_language
  #   highlights = config.query("highlights")
  # end
  # ```
  class LanguageConfiguration
    # The grammar's name, as in `tree_sitter_<name>`.
    getter name : String
    # The grammar's TextMate scope (`source.ruby`), if given.
    getter scope : String?
    # The directory holding the grammar (`path` in the file, relative to the file).
    getter directory : String
    # File names and extensions of the language (`rb`, `Rakefile`).
    getter file_types : Array(String)
    # Paths of the highlight queries.
    getter highlights : Array(String)
    # Paths of the injection queries.
    getter injections : Array(String)
    # Paths of the locals queries.
    getter locals : Array(String)
    # Paths of the tags queries.
    getter tags : Array(String)
    # Matches the names injections use for this language (`injection-regex`).
    getter injection_regex : Regex?
    # Matches a first line that marks the language, such as a shebang (`first-line-regex`).
    getter first_line_regex : Regex?
    # Matches text of this language, to choose among grammars sharing a file type (`content-regex`).
    getter content_regex : Regex?

    # :nodoc:
    def initialize(@name : String, @scope : String?, @directory : String, @file_types : Array(String),
                   @highlights : Array(String), @injections : Array(String), @locals : Array(String),
                   @tags : Array(String), @injection_regex : Regex?, @first_line_regex : Regex?,
                   @content_regex : Regex?)
    end

    # Reads the grammars of the `tree-sitter.json` at *path*; raises `Error` when it is not valid.
    def self.load(path : String) : Array(LanguageConfiguration)
      parse(File.read(path), File.dirname(File.expand_path(path)))
    end

    # Reads the grammars of `tree-sitter.json` text, resolving paths against *root*, the file's directory; raises
    # `Error` when it is not valid.
    def self.parse(json : String, root : String) : Array(LanguageConfiguration)
      grammars = JSON.parse(json).as_h["grammars"]?.try(&.as_a?) || raise Error.new("tree-sitter.json has no grammars")
      grammars.map do |grammar|
        grammar = grammar.as_h
        name = grammar["name"]?.try(&.as_s?) || raise Error.new("tree-sitter.json grammar without a name")
        directory = File.expand_path(grammar["path"]?.try(&.as_s?) || ".", root)
        new(name, grammar["scope"]?.try(&.as_s?), directory,
          grammar["file-types"]?.try(&.as_a?).try(&.compact_map(&.as_s?)) || [] of String,
          paths(grammar, "highlights", directory), paths(grammar, "injections", directory),
          paths(grammar, "locals", directory), paths(grammar, "tags", directory),
          regex(grammar, "injection-regex"), regex(grammar, "first-line-regex"), regex(grammar, "content-regex"))
      end
    rescue error : JSON::ParseException | TypeCastError
      raise Error.new("invalid tree-sitter.json: #{error.message}")
    end

    # The configuration of the file at *path*, `nil` when none matches. A configuration matches when one of its
    # file types is the file name or its extension; among several, those whose `#content_regex` matches *content*
    # win. With no file type matching, the first configuration whose `#first_line_regex` matches *content*'s first
    # line is returned.
    def self.detect(configs : Array(LanguageConfiguration), path : String, content : String? = nil) : LanguageConfiguration?
      filename = File.basename(path)
      extension = File.extname(filename).lchop('.')
      candidates = configs.select do |config|
        config.file_types.any? { |type| type == filename || (!extension.empty? && type == extension) }
      end
      if content && candidates.size > 1
        preferred = candidates.select { |config| config.content_regex.try(&.matches?(content)) }
        candidates = preferred unless preferred.empty?
      end
      return candidates.first unless candidates.empty?
      line = content.try(&.each_line.first?) || return
      configs.find { |config| config.first_line_regex.try(&.matches?(line)) }
    end

    # The configuration whose `#injection_regex` matches *name*, or else whose `#name` is *name*.
    def self.for_injection(configs : Array(LanguageConfiguration), name : String) : LanguageConfiguration?
      configs.find { |config| config.injection_regex.try(&.matches?(name)) } || configs.find(&.name.==(name))
    end

    # Loads the grammar with `Language.load`.
    def load_language : Language
      Language.load(@name)
    end

    # The text of the *kind* query files (`"highlights"`, `"injections"`, `"locals"` or `"tags"`), joined in order,
    # `nil` when there are none. Raises `Error` when a file cannot be read and `ArgumentError` for another *kind*.
    def query(kind : String) : String?
      paths = case kind
              when "highlights" then @highlights
              when "injections" then @injections
              when "locals"     then @locals
              when "tags"       then @tags
              else                   raise ArgumentError.new("unknown query kind #{kind}")
              end
      return nil if paths.empty?
      paths.join('\n') do |path|
        File.read(path)
      rescue error : IO::Error
        raise Error.new("cannot read query file #{path}: #{error.message}")
      end
    end

    # Given paths (a string or an array) or the default `queries/<kind>.scm` when that file exists.
    private def self.paths(grammar : Hash(String, JSON::Any), kind : String, directory : String) : Array(String)
      value = grammar[kind]?
      list = if value.nil?
               default = File.join(directory, "queries", "#{kind}.scm")
               return File.file?(default) ? [default] : [] of String
             elsif text = value.as_s?
               [text]
             else
               value.as_a.compact_map(&.as_s?)
             end
      list.map { |path| File.expand_path(path, directory) }
    end

    private def self.regex(grammar : Hash(String, JSON::Any), key : String) : Regex?
      grammar[key]?.try(&.as_s?).try { |pattern| Regex.new(pattern) }
    rescue error : ArgumentError | Regex::Error
      raise Error.new("invalid #{key} in tree-sitter.json: #{error.message}")
    end
  end
end
