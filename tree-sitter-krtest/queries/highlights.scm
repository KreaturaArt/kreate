; Highlights for kreate's story tests.
;
; The rules of tree-sitter-kreate's: no predicates, leaf captures or a path as a whole, general
; patterns first, and the text that the reader sees stays uncaptured.

(path) @variable

; ------------------------------------------------------------------ commands that act

[
  "seed"
  "level"
  "start"
  "send"
  "set"
  "seen"
  "language"
  "data"
  "pick"
] @keyword
(resume) @keyword
(save) @keyword
(load) @keyword

(send event: _ @function.macro)
(level path: (path) @type)
(start path: (path) @type)
(seen path: (path) @type)
(set path: (path) @variable)
(language code: (identifier) @constant)

; ------------------------------------------------------------------ commands that check

"expect" @keyword.conditional
[
  "options"
  "var"
  "ended"
  "call"
  "wait"
  "render"
] @keyword

(expect_line speaker: (path) @variable.member)
(expect_line tone: (identifier) @attribute)
(expect_call routine: (path) @function.call)
(expect_render path: (path) @function.call)

; ------------------------------------------------------------------ values

(setting name: (identifier) @variable.member)
(integer) @number
(decimal) @number.float
(boolean) @constant.builtin
(item) @constant
(string) @string

; An option's title is the one a script has after its `?`.
(title (string) @markup.heading)
(pick (string) @markup.heading)

; ------------------------------------------------------------------ the rest

[
  "|"
  "~"
] @punctuation.special
[
  "="
  "=="
  "+"
] @operator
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
(comment) @comment
