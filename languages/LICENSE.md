# Query licenses

The `custom/tags.scm` of these directories, except `crystal`, are copied unchanged from [aider](https://github.com/Aider-AI/aider)
(Apache License 2.0), `aider/queries/`. Where aider has a query in both of its directories, the
`tree-sitter-language-pack` one is used; aider's `csharp` query is in `c_sharp`.

`crystal/tags.scm` comes from [repo-map](https://github.com/shpeckman/repo-map) (MIT License), with `#strip!` and
`@ignore` in place of repo-map's `strip` property and `@name.ignore`.

## From `aider/queries/tree-sitter-language-pack`

arduino, bash, c, c_sharp, chatito, commonlisp, cpp, d, dart, elisp, elixir, elm, gleam, go, java,
javascript, lua, matlab, pony, properties, python, r, racket, ruby, rust, solidity, swift,
udev.

Aider's note: these files are adapted from the GitHub repositories listed in
<https://github.com/Goldziher/tree-sitter-language-pack/blob/main/sources/language_definitions.json>; see
<https://github.com/Goldziher/tree-sitter-language-pack/> for the license of each repository.

## From `aider/queries/tree-sitter-languages`

hcl, kotlin, php, scala, typescript.

Aider's note: modified versions of the `tags.scm` files from these tree-sitter grammars:

- [tree-sitter-c](https://github.com/tree-sitter/tree-sitter-c) — MIT License.
- [tree-sitter-c-sharp](https://github.com/tree-sitter/tree-sitter-c-sharp) — MIT License.
- [tree-sitter-cpp](https://github.com/tree-sitter/tree-sitter-cpp) — MIT License.
- [tree-sitter-elisp](https://github.com/Wilfred/tree-sitter-elisp) — MIT License.
- [tree-sitter-elixir](https://github.com/elixir-lang/tree-sitter-elixir) — Apache License 2.0.
- [tree-sitter-elm](https://github.com/elm-tooling/tree-sitter-elm) — MIT License.
- [tree-sitter-go](https://github.com/tree-sitter/tree-sitter-go) — MIT License.
- [tree-sitter-java](https://github.com/tree-sitter/tree-sitter-java) — MIT License.
- [tree-sitter-javascript](https://github.com/tree-sitter/tree-sitter-javascript) — MIT License.
- [tree-sitter-ocaml](https://github.com/tree-sitter/tree-sitter-ocaml) — MIT License.
- [tree-sitter-php](https://github.com/tree-sitter/tree-sitter-php) — MIT License.
- [tree-sitter-python](https://github.com/tree-sitter/tree-sitter-python) — MIT License.
- [tree-sitter-ql](https://github.com/tree-sitter/tree-sitter-ql) — MIT License.
- [tree-sitter-r](https://github.com/r-lib/tree-sitter-r) — MIT License.
- [tree-sitter-ruby](https://github.com/tree-sitter/tree-sitter-ruby) — MIT License.
- [tree-sitter-rust](https://github.com/tree-sitter/tree-sitter-rust) — MIT License.
- [tree-sitter-typescript](https://github.com/tree-sitter/tree-sitter-typescript) — MIT License.
- [tree-sitter-fortran](https://github.com/stadelmanma/tree-sitter-fortran) — MIT License.
