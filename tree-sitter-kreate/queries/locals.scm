; Scopes and definitions for kreate (spec §3.2).

[
  (area)
  (card)
  (character)
  (function_declaration)
  (routine_declaration)
  (extern_routine)
] @local.scope

(parameters (identifier) @local.definition.parameter)
(typed_parameter name: (identifier) @local.definition.parameter)
(var_declaration name: (_) @local.definition.var)
(option name: (_) @local.definition)
(card name: (_) @local.definition)

(path . (identifier) @local.reference)
