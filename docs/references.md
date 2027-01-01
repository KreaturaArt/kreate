# Reference repositories

Next to kreate's own folders, a checkout holds five reference repositories. They are read, compared
against and copied from with care, but never built into kreate. Each is a symlink or a clone the
maintainer sets up, and `.gitignore` lists them, so none of them is committed.

| Folder | Upstream | Snapshot | What it is |
|---|---|---|---|
| `inkz-reference` → `../inkz` | [KreaturaArt/inkz](https://github.com/KreaturaArt/inkz) | `fa3162a`, 2026-12-20 | A Zig rewrite of ink: compiler and runtime |
| `tree-sitter-ink-reference` → `../tree-sitter-ink` | [KreaturaArt/tree-sitter-ink](https://github.com/KreaturaArt/tree-sitter-ink) | `f934fa5`, 2026-10-01 | A tree-sitter grammar for ink 1.2.1 |
| `ziggy-lsp-reference` → `../../ziggy` | [kristoff-it/ziggy](https://github.com/kristoff-it/ziggy) | `7fc62a5`, v0.3.0 | Ziggy itself: the format, its CLI and its language server |
| `dod-references/fino` | [avillega/fino](https://github.com/avillega/fino) | `67acdb3`, 2026-08-01 | A toy language that explores data-oriented design in every compiler stage |
| `dod-references/zirp` | [codeberg.org/zirp/zirp](https://codeberg.org/zirp/zirp) | `cf29122`, 2026-10-18 | A resilient Zig parser in the rust-analyzer style |

The snapshot is the commit the folder held when this page was written. A reference that moved since
may disagree with what is said here.

To set them up beside a fresh clone (paths as the maintainer's machine has them):

```sh
ln -s ../inkz inkz-reference
ln -s ../tree-sitter-ink tree-sitter-ink-reference
ln -s ../../ziggy ziggy-lsp-reference
git clone https://github.com/avillega/fino dod-references/fino
git clone https://codeberg.org/zirp/zirp dod-references/zirp
```

The packages kreate is built with are in `kreate/build.zig.zon`, each with its commit and what it is
for. One is of interest here too: [zigtools/lsp-kit](https://github.com/zigtools/lsp-kit) at
`ec93c34`, the Language Server Protocol's types and JSON, which `kreate lsp` uses and Ziggy's
language server as well.

## inkz

**What it is.** inkz rewrites [ink](https://github.com/inkle/ink), inkle's narrative language, in
Zig. It has a runtime that plays compiled stories (`.ink.json` or its own binary program image), and
a compiler from `.ink` source that replaces inklecate. It follows the same rules as kreate: Zig
0.17.1, TigerStyle, and one allocation at `Story.init` and none after it. Its behaviour is checked
against C# ink through ground-truth transcripts and a .NET harness (`tools/ink_harness`).

**What is in it.**
- `src/compiler/`: the lexer (`lexical.zig`), the grammar in parts (`grammar_*.zig`), and the
  passes for resolving names, semantic checks and lowering (`resolve_*.zig`, `sema*.zig`,
  `lower_*.zig`). `messages.zig` holds the diagnostics.
- `src/core/`: the immutable `Program` (struct of arrays, `u32` index newtypes, compact
  instructions) and its binary image (`docs/program_image.md`).
- `src/runtime/`: the VM (`vm.zig`, `ops.zig`), choices and lookahead, the call stack, flows,
  saves (`save.zig`, `load.zig`), and the text cache.
- `tools/lint.zig`: the TigerStyle lint, which kreate's `kreate/tools/lint.zig` copies.
- `docs/`: the architecture, the DOD migration plan, a comparison with fino and zirp
  (`DODReferenceComparison.md`), and notes on fuzzing, benchmarks and code size.
- `test/` and `reference/ink`: transcripts and C# ink, the semantic ground truth.

**Why kreate keeps it.**
- kreate's design began as an answer to ink.
  [design/ink-shortcomings.md](../design/ink-shortcomings.md) and
  [design/README.md](../design/README.md) draw on inkz's samples and its harness.
- The package follows inkz's engineering choices: the build, the lint, fuzz targets on Zig's
  fuzzer, static allocation and `u32` indices.
- It is the nearest working example of a narrative compiler and VM in this style.

## tree-sitter-ink

**What it is.** A tree-sitter grammar for ink 1.2.1 with full Unicode support. It parses flow
declarations, choices, diverts, declarations, lists, expressions, logic and inline conditionals,
and stays recoverable on incomplete input. It leaves checks that need name resolution to semantic
tools.

**What is in it.** `grammar.js` and `src/` (with an external scanner), `queries/` (highlights,
folds and the rest), a test corpus, bindings for several languages, `GRAMMAR_PLAN.md` (the
grammar compared with ink's documentation, in reviewable slices), and `example/zig-dvui`, a Zig
editor sample.

**Why kreate keeps it.** tree-sitter-kreate was built on its pattern: the layout, the queries,
the corpus style, and the zig-dvui example that tree-sitter-kreate's own `example/zig-dvui` comes
from. A grammar question for kreate often has an ink answer here first.

## Ziggy

**What it is.** Ziggy 0.3.0, the data format kreate's data files use
([ziggy-lang.io](https://ziggy-lang.io)). The folder is named for its language server, but holds all
of Ziggy, which is MIT licensed.

**What is in it.**
- `src/Tokenizer.zig`, `src/Ast.zig`, `src/Deserializer.zig`: documents and the
  `deserializeLeaky` decoder.
- `src/schema/`: the schema tokenizer and AST, including resolving names and finding infinite
  types.
- `src/cli/`: `check`, `fmt`, `query` and `convert`, and the LSP server (`src/cli/lsp/`).
- `tree-sitter-ziggy` and `tree-sitter-ziggy-schema`, and `tests/`.

**Why kreate keeps it.**
- `kreate_data` is kreate's own reader for the same format (spec §3.6, §11.3.4). It has to accept
  what stock Ziggy accepts and refuse what it refuses, so this source is the reference for every
  grammar and schema rule. For example, stock Ziggy rejects a plain `//` comment in a schema and
  accepts a nested type that nothing uses. A test gives both readers the same mangled files
  (`kreate/src/lsp/ziggy_readers_test.zig`); where they may differ is in the spec (§3.6.1).
- The `ziggy` binary that tree-sitter-kreate's `check-data` runs is KreaturaArt's fork of it,
  built from the commit kreate/build.zig.zon pins (`scripts/ziggy.sh`, spec decision 85): this
  version with the changes kreate proposed upstream that the fork's main has merged.
- kreate's language server has this version's module in it (§11.5.6), for the errors and the
  layout of Ziggy files. A failed check in the module would end the server, so a fuzz test looks for
  one (`kreate/src/lsp/ziggy_files_test.zig`). A schema with a zero byte is kept from the module,
  which takes the schema to end there. `ziggy lsp` is what the server's completions, hovers and
  definitions are modelled on.

## fino

**What it is.** A small, dynamically typed language for trying data-oriented design (DOD) in every
compiler stage, and mutable value semantics in an interpreter.

**What is in it.**
- `src/Lexer.zig`: a lexer built on Zig's labeled switch.
- `src/Interner.zig`: a string interner.
- `src/Vm.zig`: the interpreter.
- Four AST layouts, each smaller than the last:
  - `forest_pointer`: nodes with pointers;
  - `index_sea`: nodes with indices, close to Zig's own parser;
  - `post_tree`: an implicit post-order tree;
  - `moar_smaller`: post order stored as a struct of arrays, about 5 bytes per node.
  - Only `post_tree` still builds; `benchmarks.txt` has the measurements.

**Why kreate keeps it.** inkz's DOD migration drew on it (inkz `docs/DODMigrationPlan.md`,
`docs/DODReferenceComparison.md`). For kreate's front end and IR it shows the trade-offs between
node layouts, measured.

## zirp

**What it is.** A resilient Zig parser in the style of rust-analyzer ("Resilient LL Parsing"). It
reworks `std.zig`'s tokenizer, parser and Ast so that broken code still gives a useful tree, and
measures itself against upstream.

**What is in it.**
- `src/Tokenizer.zig`, `src/Parser.zig`, `src/Ast.zig`: the reworked parser, with a parsing DSL
  described at the top of `Parser.zig`.
- `src/grammar.peg` and `src/grammar.ungrammar`: the grammar, written down.
- `src/AstGen.zig` and `src/AstRlAnnotate.zig`: later stages taken over from Zig.
- `corpus/`, in three parts:
  - `correctness`: trees checked against upstream;
  - `resilience`: broken inputs such as `002_field_recovery.zig`, each with its expected `.ast.zon`;
  - `gen`: generated cases.

**Why kreate keeps it.** kreate's parser is LL(k ≤ 3) on an explicit stack (goals.md), and the
editor and the language server need trees from broken scripts. zirp shows how to recover in that
style, and how to test recovery with a corpus of broken inputs.

## Which issue each reference serves

These are the open issues (mirrored on GitHub) where a reference is worth comparing against or
reviewing with. Each issue has a comment that points back here.

| Issue | inkz | tree-sitter-ink | Ziggy | fino | zirp |
|---|---|---|---|---|---|
| M1.2 tokenizer (`7f5f91e`, gh#33) | ✓ | ✓ | | ✓ | ✓ |
| M1.3 line-text scanner (`cc3bf3f`, gh#34) | ✓ | ✓ | | | |
| M1.4 parser (`1905b84`, gh#35) | ✓ | | | ✓ | ✓ |
| M1.5 differential oracle (`f46cf81`, gh#36) | ✓ | ✓ | | | ✓ |
| M2 per-file units: IR and diagnostics (`b1cb66e`, gh#19) | ✓ | | | ✓ | ✓ |
| M3 linker (`1df2e61`, gh#22) | ✓ | | ✓ | | |
| M4 runtime (`9656ed1`, gh#24) | ✓ | | | ✓ | |
| M5 host interface and CLI (`997c3f5`, gh#20) | ✓ | | ✓ | | |
| M8 language server (`6d5831c`, gh#21) | | ✓ | ✓ | | ✓ |
| tree-sitter-kreate (`c591cad`, gh#1; `f4566f3`, gh#14) | | ✓ | ✓ | | |
