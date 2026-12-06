; Indentation (Helix's capture names). Indentation means nothing to the parser (goals §3.2);
; this follows the samples' layout: rows indent under their block and under a `do` or
; `say` header, and `end` lines go back to their block's level.

[
  (area)
  (card)
  (character)
  (function_declaration)
  (routine_declaration)
  (extern_routine)
  (option)
  (ask)
  (if_branch)
  (else_if_branch)
  (else_branch)
  (refusal)
] @indent

"end" @outdent
