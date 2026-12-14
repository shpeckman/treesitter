; Patterns git does not apply as written.
((pattern_negation) @diagnostic.warning
  (#set! message "Negative patterns are ignored in gitattributes; escape a literal `!` with `\\!`"))

((trailing_slash) @diagnostic.warning
  (#set! message "A pattern ending in `/` matches no file"))

((redundant_escape) @diagnostic.hint
  (#set! message "Unnecessary escape"))
