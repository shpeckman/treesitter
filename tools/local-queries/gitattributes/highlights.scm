; A pattern is one path token; its wildcards, escapes and ranges are highlighted on top.
[
  (pattern)
  (quoted_pattern)
] @string.special.path

; A leading `/` anchors the pattern to the directory of the file.
(pattern
  absolute: (dir_sep) @punctuation.special)

(quoted_pattern
  absolute: (dir_sep) @punctuation.special)

(dir_sep) @punctuation.delimiter

(quoted_pattern
  "\"" @punctuation.special)

(range_notation) @string.special

(range_notation
  [
    "["
    "]"
  ] @punctuation.bracket)

(wildcard) @character.special

(range_negation) @operator

(character_class) @constant

(class_range
  "-" @operator)

[
  (ansi_c_escape)
  (escaped_char)
] @string.escape

(attribute
  (attr_name) @variable.parameter)

(attribute
  (builtin_attr) @variable.builtin)

[
  (attr_reset)
  (attr_unset)
  (attr_set)
] @operator

(boolean_value) @boolean

(string_value) @string

(macro_tag) @keyword.directive

(macro_def
  macro_name: (_) @property)

(comment) @comment @spell
