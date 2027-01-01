; Highlights for Ziggy's documents, by the rules of tree-sitter-kreate's: leaf captures, no
; predicates, and the last pattern wins.

(struct_field key: (identifier) @variable.member)
(dict_field key: (string) @variable.member)

(struct_field value: (string) @string)
(dict_field value: (string) @string)
(array_elem (string) @string)
(union (string) @string)
(document (string) @string)
(line_string) @string
(number) @number
[
  (true)
  (false)
  (null)
] @constant.builtin
(enum) @constant

"=" @operator
[
  ","
  ":"
] @punctuation.delimiter
[
  "["
  "]"
  "{"
  "}"
  "("
  ")"
] @punctuation.bracket
(comment) @comment
