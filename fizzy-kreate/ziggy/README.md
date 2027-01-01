# Ziggy's grammars

The generated tree-sitter parsers of [Ziggy](https://github.com/kristoff-it/ziggy), for the colours
of a story's data and its schemas. They are copies, as Ziggy's Zig package leaves them out, of its
v0.3.0, commit `7fc62a537ba3e3a84287025b5b794e0cfaadef2f`:

| Here | There |
| --- | --- |
| `data_parser.c` | `tree-sitter-ziggy/src/parser.c` |
| `schema_parser.c` | `tree-sitter-ziggy-schema/src/parser.c` |
| `tree_sitter/parser.h` | `tree-sitter-ziggy/src/tree_sitter/parser.h` |
| `LICENSE` | `tree-sitter-ziggy/LICENSE` |

The queries, `data.scm` and `schema.scm`, are kreate's own: fizzy's text editor knows no capture
within another and no predicate.
