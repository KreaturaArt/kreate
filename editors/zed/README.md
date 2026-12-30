# kreate in Zed

**Untried:** the sketch of an extension, written from Zed's documentation and from
[Ziggy's extension](https://github.com/lvignoli/zed-ziggy), and never built. Corrections are
welcome.

`kreate` and `ziggy` must be on your PATH ([editors/README.md](../README.md)). Zed builds an
extension with Rust, installed through rustup. Make a folder with these files:

```toml
# extension.toml
id = "kreate"
name = "kreate"
version = "0.0.1"
schema_version = 1
authors = ["you"]
description = "The kreate dialogue language"
repository = "https://github.com/KreaturaArt/kreate"

[grammars.kreate]
repository = "https://github.com/KreaturaArt/kreate"
rev = "dc68cd4c9218c3dcd93ee1cdfd32da54022b97be"
path = "tree-sitter-kreate"

[language_servers.kreate-lsp]
name = "kreate lsp"
languages = ["kreate", "ziggy", "ziggy-schema"]
```

```toml
# languages/kreate/config.toml
name = "kreate"
grammar = "kreate"
path_suffixes = ["krt", "kreate"]
line_comments = ["// "]
tab_size = 4
```

```toml
# Cargo.toml
[package]
name = "zed-kreate"
version = "0.0.1"
edition = "2021"
publish = false

[lib]
crate-type = ["cdylib"]

[dependencies]
zed_extension_api = "0.6.0"
```

```rust
// src/lib.rs
use zed_extension_api::{self as zed, Result};

struct KreateExtension;

impl zed::Extension for KreateExtension {
    fn new() -> Self {
        Self
    }

    fn language_server_command(
        &mut self,
        _: &zed::LanguageServerId,
        worktree: &zed::Worktree,
    ) -> Result<zed::Command> {
        let command = worktree
            .which("kreate")
            .ok_or("kreate is not on the PATH".to_owned())?;
        Ok(zed::Command {
            command,
            args: vec!["lsp".to_owned()],
            env: vec![],
        })
    }
}

zed::register_extension!(KreateExtension);
```

Copy `tree-sitter-kreate/queries/highlights.scm` to `languages/kreate/highlights.scm`, then run
`zed: install dev extension` and choose the folder.

## Ziggy files

The languages `ziggy` and `ziggy-schema` come from Ziggy's own extension, which starts `ziggy lsp`
for them. kreate's server starts one itself, so turn that one off in Zed's `settings.json`:

```json
{
  "languages": {
    "ziggy": { "language_servers": ["kreate-lsp", "!ziggy"] },
    "ziggy-schema": { "language_servers": ["kreate-lsp", "!ziggy"] }
  }
}
```
