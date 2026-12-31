# Editors

Setups for `kreate lsp`, kreate's language server ([spec §11.5](../design/spec.md)), and the
[tree-sitter grammar](../tree-sitter-kreate/README.md):

| Editor | What is here | Tried |
|---|---|---|
| [Helix](helix/README.md) | a `languages.toml` | with Helix 25.07.1 |
| [Neovim](nvim/README.md) | the Lua for an `init.lua` | with Neovim 0.13.0 |
| [Zed](zed/README.md) | the sketch of an extension | no |

The server serves a story's scripts and its Ziggy files, so an editor runs one server for `.krt`,
`.kreate`, `.ziggy` and `.ziggy-schema`. Don't run `ziggy lsp` for them beside it: kreate's server
starts one itself and passes on what it says, with no error twice.

Two commands must be on the PATH the editor sees:

- **`kreate`**: `cd kreate && zig build` puts it into `kreate/zig-out/bin`.
- **`ziggy`**, [v0.3.0](https://github.com/kristoff-it/ziggy/releases): for the formatting and
  completion of Ziggy files, and the errors of Ziggy's syntax. Without it the server says so
  once and does the rest.

Every open story takes up to 1 GiB of memory, of which the system gives only what is used;
`kreate lsp --story-memory MIB` changes that.

Any other editor with a language client can run `kreate lsp`, which speaks over standard input
and output.
