; Highlights for kreate.
;
; Rules, so every editor shows the same colours (dvui's TextEntryWidget included):
; - No predicates: dvui evaluates none, so a predicated pattern would match everything.
; - Leaf captures, or a path as a whole: a capture inside another one is dropped by dvui.
; - General patterns first, specific ones after: for one node, the last pattern wins.
; - Text the reader sees (text and choice fragments) stays uncaptured, in the default colour.

; ------------------------------------------------------------------ names in expressions

(path) @variable

; ------------------------------------------------------------------ keywords

[
  "area"
  "cue"
  "end"
  "do"
  "say"
  "with"
  "needs"
  "wants"
  "ask"
] @keyword

[
  "var"
  "function"
  "routine"
  "extern"
  "enum"
  "character"
  "actor"
  "on"
  "bark"
] @keyword.declaration

[
  "if"
  "else"
  "also"
] @keyword.conditional

[
  "once"
  "again"
  "side"
] @keyword.repeat

"go" @keyword.return
(finish) @keyword.return

[
  "and"
  "or"
  "not"
  "has"
  "lacks"
] @keyword.operator

; ------------------------------------------------------------------ declarations

(area name: (_) @type)
(cue name: (_) @type)
(character name: (_) @type)
(prop name: (_) @type)
(enum_declaration name: (_) @type)
(enum_item name: (dot_name) @constant)
(var_declaration name: (_) @variable)
(function_declaration name: (_) @function)
(routine_declaration name: (_) @function)
(extern_routine name: (_) @function)
(parameters (identifier) @variable.parameter)
(parameters (escaped_identifier) @variable.parameter)
(typed_parameter name: (_) @variable.parameter)
(typed_parameter type: (dot_name) @type)
(typed_parameter type: (type_word) @type.builtin)
(option name: (_) @label)
(setting name: (_) @variable.member)

; ------------------------------------------------------------------ references

(call function: (path) @function.call)
(go target: (path) @type)
(join cue: (path) @type)
(answer target: (path) @type)
(answer event: (identifier) @function.macro)
(spoken_line speaker: (path) @variable.member)
(spoken_line tone: (_) @attribute)
(builtin) @function.builtin

; ------------------------------------------------------------------ values

(integer) @number
(decimal) @number.float
(string) @string
(boolean) @constant.builtin
(item) @constant

; ------------------------------------------------------------------ line tokens

[
  "|"
  "?"
  "#"
] @punctuation.special

(prompt (text_fragment) @markup.heading)
(tag (text_fragment) @attribute)

; The choices of a title's or a tag's inline forms are part of the title or the tag.
(prompt (_ (choices (choice (choice_fragment) @markup.heading))))
(tag (_ (choices (choice (choice_fragment) @attribute))))
(note) @comment.documentation
(comment) @comment
(escape_sequence) @string.escape
(glue) @operator

; ------------------------------------------------------------------ inline logic

[
  "{"
  "}"
] @punctuation.bracket

(choices "/" @punctuation.delimiter)

; ------------------------------------------------------------------ operators and punctuation

[
  "="
  "=="
  "!="
  "<"
  "<="
  ">"
  ">="
  "+"
  "-"
  "*"
] @operator

(arithmetic_expression operator: "/" @operator)

[
  "("
  ")"
  "["
  "]"
] @punctuation.bracket

[
  ","
  ":"
] @punctuation.delimiter

; ------------------------------------------------------------------ errors

(unclosed_inline) @error
(unclosed_block) @error
(unclosed_string) @error
