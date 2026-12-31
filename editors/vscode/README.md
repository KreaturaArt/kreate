# kreate for VS Code

The parts of the extension that are here so far: the colours and the settings of `.krt`,
`.kreate`, `.ziggy` and `.ziggy-schema` files. The language server, built in as WebAssembly
([spec §11.5.10](../../design/spec.md)), comes next.

VS Code colours files with TextMate grammars, not with
[tree-sitter-kreate](../../tree-sitter-kreate/README.md). `syntaxes/kreate.tmLanguage.json` has a
scope for each capture of its `queries/highlights.scm`, and `test/grammar.test.mjs` compares the two
on every sample, character by character:

```sh
mise run install
mise run test
```
