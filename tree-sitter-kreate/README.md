# tree-sitter-kreate

A [tree-sitter](https://tree-sitter.github.io/) grammar for kreate, the dialogue language
specified in [design/spec.md](../design/spec.md). It follows the spec's lexical structure (§2)
and grammar (§14). Files end in `.krt` or `.kreate`.

## State

The grammar parses every construct of spec §14: declarations, areas, characters, cards,
options, rows, expressions, and the text of `|`, `?` and `#` lines with their inline logic.
Every sample in `design/explorations/round8-final/` parses without errors. The plan lives in
the repository's issues (`git issue`), under "tree-sitter-kreate: grammar, queries and dvui
sample".

## Recovering from half-written files

A writer's file is mostly unfinished while they type, so the grammar keeps its structure:

- An unclosed `{` ends at the end of its line, as inline logic does (spec §2.3): the scanner
  emits a zero-width `unclosed_inline` node there.
- A missing closer (`end card`, `end ask`, …) ends its block before the first word that can't
  go on in it: another block's `end`, a new `card`, a declaration, or the end of the file. The
  scanner emits a zero-width `unclosed_block` node there.

Both nodes are errors: editors should mark them as `ERROR` and `MISSING` nodes are marked.

## What the grammar leaves to the linker

The grammar is as strict as spec §14 where that costs nothing, and looser where strictness
would make half-written files parse worse. These are not checked here:

- **Order inside cards and options.** A card's `needs` lines and rows may mix, and so may an
  option's `needs`, `wants`, refusal and rows. Spec §4.7 and §4.8 fix the order.
- **A refusal without `wants`.** `else:` in an option is parsed as a refusal wherever it can't
  go on with an `if` or variation row.
- **Names.** Whether a name exists, what it is (variable, card, routine, …), and whether a
  speaker is a character.
- **`true` and `false`.** They are a `boolean` node, not names looked up in scope (spec §2.5),
  so editors can highlight them. Declaring a name `true` is an error in both readings.
- **Limits** (spec §13.1): inline nesting deeper than 3, more than 3 `also:` rows, more than
  16 options, token and line lengths, the 100-column rule.
- **Text rules.** Glue on a tag or a `do` title, a text form's number of choices
  (`@plural` takes two), which built-ins exist and which class each is.


## Building and testing

Tool versions are pinned in [mise.toml](mise.toml). `grammar.js` runs in the tree-sitter CLI's
own QuickJS runtime (`TREE_SITTER_JS_RUNTIME=native`), so Node.js is not needed.

```shell
mise run ci            # every check below
mise run parse-samples # the design samples parse without errors
mise run fuzz          # random edits of the corpus, reparsed incrementally
mise run generate      # regenerate src/ from grammar.js
mise run test-corpus   # test/corpus
mise run test-c        # C library, with make and CMake
mise run test-zig      # Zig package and its tests
```

## Using it from Zig

`build.zig` builds the parser as a static library and exports the module
`tree-sitter-kreate`, whose `language()` returns the `TSLanguage`. The package brings no
tree-sitter runtime: pass the language to the runtime your application links.

```zig
// build.zig.zon: .tree_sitter_kreate = .{ .path = "path/to/tree-sitter-kreate" },
const kreate = b.dependency("tree_sitter_kreate", .{ .target = target, .optimize = optimize });
module.addImport("tree-sitter-kreate", kreate.module("tree-sitter-kreate"));
```

## License

MIT, as the kreate repository.
