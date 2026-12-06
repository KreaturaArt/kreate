; Symbols for code navigation.

(area name: (_) @name) @definition.module
(card name: (_) @name) @definition.class
(character name: (_) @name) @definition.class
(function_declaration name: (_) @name) @definition.function
(routine_declaration name: (_) @name) @definition.function
(extern_routine name: (_) @name) @definition.function
(enum_declaration name: (_) @name) @definition.type
(const_declaration name: (_) @name) @definition.constant
(prop name: (_) @name) @definition.constant

(call function: (path) @name) @reference.call
(go target: (path) @name) @reference.call
(answer target: (path) @name) @reference.call
