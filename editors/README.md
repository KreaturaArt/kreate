# Editors

Setups for `kreate lsp`, kreate's language server ([spec §11.5](../design/spec.md)), and the
[tree-sitter grammar](../tree-sitter-kreate/README.md):

| Editor | What is here | Tried |
|---|---|---|
| [Helix](helix/README.md) | a `languages.toml` | with Helix 25.07.1 |
| [Neovim](nvim/README.md) | the Lua for an `init.lua` | with Neovim 0.13.0 |
| [VS Code](vscode/README.md) | an extension with the server built in, not published yet | with VS Code 1.99.0 and 1.151.1 |
| [Zed](zed/README.md) | the sketch of an extension | no |

The server serves a story's scripts and its Ziggy files, so an editor runs one server for `.krt`,
`.kreate`, `.ziggy` and `.ziggy-schema`. Don't run `ziggy lsp` for them beside it: kreate's server
has Ziggy's own module in it, so it does the same for any Ziggy file, and reports no error twice.

For VS Code, `mise //editors/vscode:package` builds the extension
([DEVELOPMENT.md](vscode/DEVELOPMENT.md)). It has the server in it as WebAssembly and needs no
`kreate` command. For the others, `kreate` must be on the PATH the editor sees: `cd kreate && zig build` puts it into
`kreate/zig-out/bin`. A `ziggy` command isn't needed.

Every open story takes up to 1 GiB of memory, of which the system gives only what is used;
`kreate lsp --story-memory MIB` changes that.

Any other editor with a language client can run `kreate lsp`, which speaks over standard input
and output.
