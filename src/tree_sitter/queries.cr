# src/tree_sitter/queries.cr

module TreeSitter
  # Finds installed query files: `<directory>/<language>/<kind>.scm` in `.directories`, the layout of Neovim and
  # Helix runtime directories.
  #
  # ```
  # highlights = TreeSitter::Queries.read("lua", "highlights")
  # ```
  #
  # A file's leading comment lines may name other languages whose queries come first, recursively, and mark the file
  # as an extension:
  #
  # - `; inherits: a,b` puts the same kind of query of languages `a` and `b` before the file's own text. A name in
  #   parentheses, `; inherits: (a)`, is inherited only when the file is read for its own language, not when another
  #   language inherits it.
  # - `; extends` appends the file to the query found in an earlier directory instead of replacing it.
  #
  # Without `; extends`, the first directory holding the file wins.
  module Queries
    private MODELINE = /^;+\s*inherits\s*:?\s*([a-z0-9_,()-]+)\s*$/i
    private EXTENDS  = /^;+\s*extends\s*$/i

    # The directories searched, in order; by default `$XDG_DATA_HOME/tree-sitter/queries`, falling back to
    # `~/.local/share/tree-sitter/queries`, where `tools/grammars.sh` installs queries. Add or replace entries to
    # search elsewhere.
    class_getter directories : Array(String) = [File.join(data_home, "tree-sitter", "queries")]

    # Replaces the searched directories.
    def self.directories=(directories : Array(String)) : Array(String)
      @@directories = directories
    end

    # The text of *language*'s *kind* query (`"highlights"`, `"injections"`, `"locals"`, `"folds"`) with inherited
    # queries before it and extensions after it, `nil` when no directory holds one. Searches *directories*, `.directories`
    # by default. Raises `Error` when a file cannot be read.
    def self.read(language : String, kind : String, directories : Indexable(String) = self.directories) : String?
      parts = [] of String
      collect(language, kind, directories, false, Set(String).new, parts)
      parts.empty? ? nil : parts.join('\n')
    end

    # The paths of *language*'s *kind* query in *directories*, `.directories` by default, in order.
    def self.paths(language : String, kind : String, directories : Indexable(String) = self.directories) : Array(String)
      directories.compact_map do |directory|
        path = File.join(directory, language, "#{kind}.scm")
        path if File.file?(path)
      end
    end

    private def self.collect(language : String, kind : String, directories : Indexable(String), inherited : Bool,
                             seen : Set(String), parts : Array(String)) : Nil
      return unless seen.add?(language)
      base = nil
      extensions = [] of String
      parents = [] of String
      paths(language, kind, directories).each do |path|
        text = read_file(path)
        extension = false
        text.each_line do |line|
          break unless line.starts_with?(';')
          if names = line.match(MODELINE).try(&.[1])
            names.split(',', remove_empty: true).each do |name|
              if name.starts_with?('(') && name.ends_with?(')')
                parents << name[1...-1] unless inherited
              else
                parents << name
              end
            end
          elsif line.matches?(EXTENDS)
            extension = true
          end
        end
        if extension
          extensions << text
        elsif base.nil?
          base = text
        end
      end
      parents.each { |parent| collect(parent, kind, directories, true, seen, parts) }
      base.try { |text| parts << text }
      parts.concat(extensions)
    end

    private def self.read_file(path : String) : String
      File.read(path)
    rescue error : IO::Error
      raise Error.new("cannot read query file #{path}: #{error.message}")
    end

    private def self.data_home : String
      home = ENV["XDG_DATA_HOME"]?
      home && !home.empty? ? home : File.join(Path.home.to_s, ".local", "share")
    end
  end
end
