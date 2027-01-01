# Working on the VS Code extension

```sh
mise run install   # the packages of package-lock.json, without their scripts
mise run test      # the types, the grammars, the settings and the paths
mise run package   # the server, the extension and kreate.vsix
mise run test-editor   # kreate.vsix in a VS Code of its own, which it fetches
code --install-extension kreate.vsix
```

`VSCODE_VERSION=1.99.0 mise run test-editor` takes the oldest version that the extension is for, and
`KREATE=PATH mise run test-editor` also tries the `kreate` command at PATH as the server.

## The parts

- `src/extension.ts` starts the language client, anew when the open folders or the settings
  change. `src/desktop.ts` and `src/browser.ts` are the two entries.
- `src/server.ts` runs `out/bin/kreate.wasm`, which is `kreate lsp` as WebAssembly
  ([spec §11.5.10](../../design/spec.md)), in the host that the extension
  `ms-vscode.wasm-wasi-core` brings.
- `src/quiet.ts` tells the server when nothing was typed for 150 ms, for it to link the story.
- `src/folders.ts` says under which path the server sees each open folder. It is our own, as
  `@vscode/wasm-wasi-lsp` looks for a folder of several where the host doesn't have it.
- `syntaxes/` has the colours. VS Code colours files with TextMate grammars, not with
  [tree-sitter-kreate](../../tree-sitter-kreate/README.md). `kreate.tmLanguage.json` has a scope
  for each capture of its `queries/highlights.scm`, and `test/grammar.test.mjs` compares the two on
  every sample, character by character.
- `in_editor/` tries the package in VS Code: `run.mjs` opens stories in several ways, and
  `suite.cjs` does there what a writer would.
- `scripts/bundle.mjs` bundles both entries, and collects the licences of what is in them.
  `licenses/` has those of what is in the server.

The server's stderr and the client's messages are in the output channel **kreate**.

## A release

The extension comes out with everything else here: [docs/releasing.md](../../docs/releasing.md).
Its package has the changelog of the repository's root in it, and its README on the registries
names the commit that it was built from.
