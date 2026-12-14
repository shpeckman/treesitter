; Crystal tags for tree-sitter-crystal (crystal-lang-tools/tree-sitter-crystal).
;
; The grammar keeps a path such as `Foo::Bar` as one `constant` node, which is tagged whole.

; Types and namespaces

(
  [
    (class_def
      name: [
        (constant) @name.definition.class
        (generic_type (constant) @name.definition.class)
      ]) @definition.class
    (struct_def
      name: [
        (constant) @name.definition.class
        (generic_type (constant) @name.definition.class)
      ]) @definition.class
    (module_def
      name: [
        (constant) @name.definition.module
        (generic_type (constant) @name.definition.module)
      ]) @definition.module
    (lib_def
      name: [
        (constant) @name.definition.module
        (generic_type (constant) @name.definition.module)
      ]) @definition.module
    (enum_def name: (constant) @name.definition.enum) @definition.enum
    (annotation_def name: (constant) @name.definition.annotation) @definition.annotation
    (c_struct_def name: (constant) @name.definition.class) @definition.class
    (union_def name: (constant) @name.definition.class) @definition.class
    (alias name: (constant) @name.definition.type) @definition.type
    (type_def name: (constant) @name.definition.type) @definition.type
    (const_assign lhs: (constant) @name.definition.constant) @definition.constant
  ]
)

(call
  method: (identifier) @_record
  arguments: (argument_list . (constant) @name.definition.class)
  (#eq? @_record "record")) @definition.class

; Methods, macros and C functions

(method_def name: [(identifier) (operator)] @name.definition.method) @definition.method

(abstract_method_def name: [(identifier) (operator)] @name.definition.method) @definition.method

(macro_def name: [(identifier) (operator)] @name.definition.macro) @definition.macro

(fun_def name: [(identifier) (constant)] @name.definition.function) @definition.function

; Accessor macros and record fields define methods

(call
  method: (identifier) @_macro
  arguments: (argument_list
    [
      (identifier) @name.definition.method
      (type_declaration var: (identifier) @name.definition.method)
      (assign lhs: (identifier) @name.definition.method)
    ])
  (#match? @_macro "^((class_)?(getter|setter|property)[?!]?|record)$")) @definition.method

; Calls

(call method: (identifier) @name.reference.call) @reference.call

(assign_call method: (identifier) @name.reference.call) @reference.call

((implicit_object_call method: (identifier) @name.reference.call) @reference.call
  (#strip! @name.reference.call "^\\."))

; Constants used as types and values: every constant is a reference unless a pattern captures it as a definition
; or ignores it, as enum members are. One bare pattern compiles in a fraction of the time a list of parent nodes
; takes.

(enum_def body: (expressions (constant) @ignore))

(constant) @name.reference.class @reference.class
