(source) @local.scope

; `label <name>` defines a label; `reset` and `merge` refer to one.
(operation
  (command) @_command
  .
  (label) @local.definition
  (#any-of? @_command "label" "l"))

(operation
  (command) @_command
  (label) @local.reference
  (#any-of? @_command "reset" "t" "merge" "m"))
