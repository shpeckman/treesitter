(section_header
  (section_name) @name) @definition.section

; Aliases are commands.
(section
  (section_header
    (section_name) @_section)
  (variable
    (name) @name) @definition.function
  (#eq? @_section "alias"))

(variable
  (name) @name) @definition.field
