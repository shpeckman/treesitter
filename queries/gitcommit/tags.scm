(subject) @definition.section

(generated_comment
  (title) @definition.section)

([
  (trailer
    (token) @name)
  (breaking_change
    (token) @name)
] @definition.field
  (#strip! @name ":?\\s*$"))
