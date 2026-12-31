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

1. Set the version in `package.json` (and `package-lock.json`: `npm install --package-lock-only`),
   and its entry in `CHANGELOG.md` with the day: `## 0.1.0 (2027-01-31)`. The version is the
   extension's own. Its README on the registries names the commit of kreate that is in it.
2. `mise exec -- node scripts/release.mjs vscode/v0.1.0` says what is still missing.
3. Commit, push, and wait for the workflow
   [vscode.yml](../../.github/workflows/vscode.yml). Started by hand (**Run workflow**), it does
   all that a release does, but for the publishing.
4. Tag that commit `vscode/v0.1.0`, and push the tag. The workflow builds and tests the package
   anew, and then waits for a yes in the environment `vscode-release`. After it, that one
   `kreate.vsix` goes to the Visual Studio Marketplace and to Open VSX.

If one registry fails, **Re-run failed jobs** publishes to that one only. A version that is out
can't be replaced: a fix is a new version.

The Marketplace knows the workflow by its trusted publishing policy, so there is no token for it.
Open VSX has the same, but only for an extension that it already has: the first version takes a
token, the environment's secret `OVSX_PAT`. Once the namespace is ours and the workflow is
registered there, delete the secret.
