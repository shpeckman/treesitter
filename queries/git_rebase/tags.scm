((operation
  (command) @_command
  .
  (label) @name) @definition.constant
  (#any-of? @_command "label" "l"))

; Commits by their subject.
((operation
  (command) @_command
  (label)
  (message) @name) @definition.object
  (#any-of? @_command "pick" "p" "reword" "r" "edit" "e" "squash" "s" "fixup" "f" "drop" "d" "merge" "m")
  (#strip! @name "^#\\s*"))
