# Working on the VS Code extension

```sh
mise run install   # the packages of package-lock.json, without their scripts
mise run test      # the types, the grammars, the settings and the paths
mise run package   # the server, the extension and kreate.vsix
code --install-extension kreate.vsix
```

## The parts

- `src/extension.ts` starts the language client, anew when the open folders or the settings
  change. `src/desktop.ts` and `src/browser.ts` are the two entries.
- `src/server.ts` runs `out/bin/kreate.wasm`, which is `kreate lsp` as WebAssembly
  ([spec §11.5.10](../../design/spec.md)), in the host that the extension
  `ms-vscode.wasm-wasi-core` brings. It tells the server when nothing was typed for 150 ms.
- `src/folders.ts` says under which path the server sees each open folder. It is our own, as
  `@vscode/wasm-wasi-lsp` looks for a folder of several where the host doesn't have it.
- `syntaxes/` has the colours. VS Code colours files with TextMate grammars, not with
  [tree-sitter-kreate](../../tree-sitter-kreate/README.md). `kreate.tmLanguage.json` has a scope
  for each capture of its `queries/highlights.scm`, and `test/grammar.test.mjs` compares the two on
  every sample, character by character.
- `scripts/bundle.mjs` bundles both entries, and collects the licences of what is in them.
  `licenses/` has those of what is in the server.

The server's stderr and the client's messages are in the output channel **kreate**.
