((fenced_code_block
  info: (info_string) @injection.language
  (code_line) @injection.content)
 (#set! injection.combined)
 (#set! injection.include-children))

((fenced_code_block !info
  (code_line) @injection.content)
 (#set! injection.language "crystal")
 (#set! injection.combined)
 (#set! injection.include-children))
