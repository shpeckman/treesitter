; A section headed by a comment is named after the comment's text.
((section
  .
  (comment) @name) @definition.section
  (#strip! @name "^#+[ \t]*"))
