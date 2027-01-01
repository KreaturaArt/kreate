; Highlights for Ziggy's schemas, by the rules of tree-sitter-kreate's: leaf captures, no
; predicates, and the last pattern wins.

[
  "$"
  "struct"
  "union"
] @keyword
[
  "bytes"
  "int"
  "float"
  "bool"
  "any"
] @type.builtin
[
  "?"
  "[]"
  "{:}"
] @punctuation.special

(expr (identifier) @type)
(struct name: (identifier) @type)
(union name: (identifier) @type)
(struct_field key: (identifier) @variable.member)
(union_field key: (identifier) @constant)

"=" @operator
[
  ","
  ":"
] @punctuation.delimiter
[
  "{"
  "}"
] @punctuation.bracket
(doc_comment) @comment.documentation
