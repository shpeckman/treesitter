; Patterns git reads differently from how they look.
((invalid_globstar) @diagnostic.warning
  (#set! message "`**` matches like `*` unless it is a whole path segment"))

((trailing_space) @diagnostic.warning
  (#set! message "Trailing spaces are ignored; escape a space that belongs to the pattern with `\\ `"))

((redundant_escape) @diagnostic.hint
  (#set! message "Unnecessary escape"))
