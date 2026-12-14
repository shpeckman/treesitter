# src/tree_sitter/ide/file_type.cr

module TreeSitter
  # Maps file paths, shebang lines and LSP language identifiers to grammar names, for grammars installed without a
  # `tree-sitter.json` (`Language.load` takes the result).
  #
  # ```
  # TreeSitter::FileType.detect("src/main.rs")              # => "rust"
  # TreeSitter::FileType.detect("run", "#!/bin/sh\necho")   # => "bash"
  # TreeSitter::FileType.for_language_id("typescriptreact") # => "tsx"
  # ```
  module FileType
    # Grammar → file name extensions (without the dot, matched case-sensitively first, then lowercased).
    private EXTENSIONS = {
      "ada"             => %w(adb ads),
      "arduino"         => %w(ino),
      "asm"             => %w(asm s S),
      "astro"           => %w(astro),
      "awk"             => %w(awk),
      "bash"            => %w(sh bash zsh ksh),
      "bibtex"          => %w(bib),
      "c"               => %w(c h),
      "c_sharp"         => %w(cs),
      "chatito"         => %w(chatito),
      "clojure"         => %w(clj cljs cljc edn),
      "cmake"           => %w(cmake),
      "commonlisp"      => %w(lisp cl),
      "cpp"             => %w(cpp cc cxx c++ hpp hh hxx h++ ipp),
      "crystal"         => %w(cr),
      "css"             => %w(css),
      "cuda"            => %w(cu cuh),
      "d"               => %w(d),
      "dart"            => %w(dart),
      "diff"            => %w(diff patch),
      "dockerfile"      => %w(dockerfile),
      "elisp"           => %w(el),
      "elixir"          => %w(ex exs),
      "elm"             => %w(elm),
      "erlang"          => %w(erl hrl),
      "fish"            => %w(fish),
      "fortran"         => %w(f f90 f95 f03 f08),
      "git_config"      => %w(gitconfig),
      "gleam"           => %w(gleam),
      "glsl"            => %w(glsl vert frag geom comp),
      "go"              => %w(go),
      "gomod"           => %w(),
      "graphql"         => %w(graphql gql),
      "groovy"          => %w(groovy gradle),
      "haskell"         => %w(hs),
      "hcl"             => %w(hcl tf tfvars),
      "html"            => %w(html htm xhtml),
      "ini"             => %w(ini cfg),
      "java"            => %w(java),
      "javascript"      => %w(js jsx mjs cjs),
      "json"            => %w(json),
      "jsonc"           => %w(jsonc),
      "julia"           => %w(jl),
      "kotlin"          => %w(kt kts),
      "latex"           => %w(tex sty cls),
      "lua"             => %w(lua),
      "make"            => %w(mk mak),
      "markdown"        => %w(md markdown),
      "matlab"          => %w(m mat),
      "meson"           => %w(),
      "nim"             => %w(nim nims),
      "nix"             => %w(nix),
      "ocaml"           => %w(ml),
      "ocaml_interface" => %w(mli),
      "perl"            => %w(pl pm),
      "php"             => %w(php),
      "pony"            => %w(pony),
      "properties"      => %w(properties),
      "proto"           => %w(proto),
      "python"          => %w(py pyi pyw),
      "r"               => %w(r R),
      "racket"          => %w(rkt),
      "ruby"            => %w(rb rake gemspec),
      "rust"            => %w(rs),
      "scala"           => %w(scala sc),
      "scheme"          => %w(scm ss),
      "scss"            => %w(scss),
      "solidity"        => %w(sol),
      "sql"             => %w(sql),
      "svelte"          => %w(svelte),
      "swift"           => %w(swift),
      "toml"            => %w(toml),
      "tsx"             => %w(tsx),
      "typescript"      => %w(ts mts cts),
      "udev"            => %w(rules),
      "vim"             => %w(vim),
      "vue"             => %w(vue),
      "xml"             => %w(xml xsd xsl svg),
      "yaml"            => %w(yaml yml),
      "zig"             => %w(zig),
    }

    # Grammar → whole file names.
    private NAMES = {
      "bash"          => %w(.bashrc .bash_profile .profile .zshrc PKGBUILD),
      "cmake"         => %w(CMakeLists.txt),
      "dockerfile"    => %w(Dockerfile Containerfile),
      "gitattributes" => %w(.gitattributes),
      "gitcommit"     => %w(COMMIT_EDITMSG MERGE_MSG SQUASH_MSG TAG_EDITMSG EDIT_DESCRIPTION),
      "git_config"    => %w(.gitconfig .gitmodules),
      "gitignore"     => %w(.gitignore),
      "git_rebase"    => %w(git-rebase-todo),
      "gomod"         => %w(go.mod),
      "make"          => %w(Makefile makefile GNUmakefile),
      "meson"         => %w(meson.build meson_options.txt),
      "ruby"          => %w(Gemfile Rakefile Guardfile),
      "toml"          => %w(Cargo.lock),
      "yaml"          => %w(shard.yml shard.lock),
    }

    # Grammar → trailing path parts (`/`-separated) of files whose names alone are too generic, such as git's
    # `.git/config` and `~/.config/git/ignore`.
    private PATHS = {
      "gitattributes" => %w(.git/info/attributes git/attributes),
      "git_config"    => %w(.git/config git/config),
      "gitignore"     => %w(.git/info/exclude .git/info/sparse-checkout git/ignore),
    }

    # Grammar → directory name and the extensions of the files below it that take the grammar before `EXTENSIONS`:
    # Tree-sitter queries are `.scm` files below a `queries` directory, as in Neovim and Helix.
    private DIRECTORIES = {
      "query" => {"queries", %w(scm)},
    }

    # Grammar → interpreters named on a `#!` line.
    private INTERPRETERS = {
      "awk"        => %w(awk gawk mawk),
      "bash"       => %w(sh bash zsh ksh dash),
      "crystal"    => %w(crystal),
      "fish"       => %w(fish),
      "javascript" => %w(node nodejs deno bun),
      "lua"        => %w(lua luajit),
      "make"       => %w(make),
      "perl"       => %w(perl),
      "php"        => %w(php),
      "python"     => %w(python python2 python3),
      "r"          => %w(Rscript),
      "ruby"       => %w(ruby),
    }

    # LSP language identifier → grammar, where they differ.
    private LANGUAGE_IDS = {
      "shellscript"     => "bash",
      "sh"              => "bash",
      "zsh"             => "bash",
      "csharp"          => "c_sharp",
      "javascriptreact" => "javascript",
      "typescriptreact" => "tsx",
      "makefile"        => "make",
      "objective-c"     => "objc",
      "objective-cpp"   => "objc",
      "dockercompose"   => "yaml",
      "jsonl"           => "json",
      "plaintext"       => "",
      "tex"             => "latex",
      "emacs-lisp"      => "elisp",
      "ignore"          => "gitignore",
      "git-commit"      => "gitcommit",
      "git-rebase"      => "git_rebase",
    }

    @@extensions = {} of String => String
    @@names = {} of String => String
    @@paths = {} of String => Array({Array(String), String})
    @@interpreters = {} of String => String
    @@directories = {} of {String, String} => String
    @@language_ids = {} of String => String

    EXTENSIONS.each { |grammar, keys| keys.each { |key| @@extensions[key] = grammar } }
    NAMES.each { |grammar, keys| keys.each { |key| @@names[key] = grammar } }
    PATHS.each { |grammar, keys| keys.each { |key| add_path(key, grammar) } }
    INTERPRETERS.each { |grammar, keys| keys.each { |key| @@interpreters[key] = grammar } }
    DIRECTORIES.each { |grammar, (directory, keys)| keys.each { |key| @@directories[{directory, key}] = grammar } }
    LANGUAGE_IDS.each { |id, grammar| @@language_ids[id] = grammar }

    # Returns the grammar for *path*, by its file name, then its last directories and file name (`.git/config` is
    # `"git_config"`), then its extension (a `.scm` file below a `queries` directory is `"query"`), then the `#!` line
    # of *content*; `nil` when none matches.
    def self.detect(path : String, content : String? = nil) : String?
      name = File.basename(path)
      if grammar = @@names[name]?
        return grammar
      end
      @@paths[name]?.try do |tails|
        parts = Path.new(path).parts
        tails.each { |(tail, grammar)| return grammar if parts.size >= tail.size && parts[-tail.size..] == tail }
      end
      extension = File.extname(name)
      unless extension.empty? || extension == name
        extension = extension[1..]
        Path.new(path).parent.each_part do |part|
          @@directories[{part, extension}]?.try { |grammar| return grammar }
        end
        if grammar = @@extensions[extension]? || @@extensions[extension.downcase]?
          return grammar
        end
      end
      content.try { |text| shebang(text) }
    end

    # Returns the grammar the `#!` line opening *content* runs (`#!/usr/bin/env python3` → `"python"`), or `nil`.
    def self.shebang(content : String) : String?
      return unless content.starts_with?("#!")
      line = content.each_line.first? || return
      words = line[2..].split
      words.shift? if words.first?.try { |word| File.basename(word) == "env" }
      words.shift? if words.first? == "-S"
      program = words.first?.try { |word| File.basename(word) } || return
      @@interpreters[program]? || @@interpreters[program.rstrip("0123456789.")]?
    end

    # Returns the grammar for the LSP language identifier *id*: the mapped name where they differ (`"shellscript"` →
    # `"bash"`), else *id* with dashes as underscores; `nil` for `"plaintext"` and other ids mapped to no grammar.
    def self.for_language_id(id : String) : String?
      grammar = @@language_ids.fetch(id) { id.tr("-", "_") }
      grammar unless grammar.empty?
    end

    # Makes *extensions*, file *names*, trailing *paths* (`".git/config"`), `#!` *interpreters* and LSP
    # *language_ids* detect *grammar*, replacing their previous grammars. An empty *grammar* makes the language ids
    # map to none.
    def self.register(grammar : String, *, extensions : Enumerable(String) = [] of String,
                      names : Enumerable(String) = [] of String, paths : Enumerable(String) = [] of String,
                      interpreters : Enumerable(String) = [] of String,
                      language_ids : Enumerable(String) = [] of String) : Nil
      extensions.each { |key| @@extensions[key.lchop('.')] = grammar }
      names.each { |key| @@names[key] = grammar }
      paths.each { |key| add_path(key, grammar) }
      interpreters.each { |key| @@interpreters[key] = grammar }
      language_ids.each { |key| @@language_ids[key] = grammar }
    end

    # Returns the extensions (without the dot) that detect *grammar*.
    def self.extensions(grammar : String) : Array(String)
      @@extensions.compact_map { |key, value| key if value == grammar }
    end

    # Returns the file names that detect *grammar*.
    def self.names(grammar : String) : Array(String)
      @@names.compact_map { |key, value| key if value == grammar }
    end

    # Returns the trailing paths (`".git/config"`) that detect *grammar*.
    def self.paths(grammar : String) : Array(String)
      @@paths.values.flat_map { |tails| tails.compact_map { |(tail, value)| tail.join('/') if value == grammar } }
    end

    # Indexes the trailing path *key* by its file name, replacing its previous grammar.
    private def self.add_path(key : String, grammar : String) : Nil
      tail = key.strip('/').split('/')
      tails = @@paths[tail.last] ||= [] of {Array(String), String}
      tails.reject! { |(other, _)| other == tail }
      tails << {tail, grammar}
    end
  end
end
