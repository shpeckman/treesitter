(comment) @comment @spell

(literal) @string.special.path

[
  (wildcard)
  (any_char)
  (globstar)
  (invalid_globstar)
] @character.special

(negation) @keyword.operator

[
  (anchor)
  (directory_marker)
] @punctuation.special

(separator) @punctuation.delimiter

[
  (escape)
  (redundant_escape)
] @string.escape

(bracket
  [
    "["
    "]"
  ] @punctuation.bracket)

(bracket_char) @constant

(range
  "-" @operator)

(character_class) @constant.builtin
