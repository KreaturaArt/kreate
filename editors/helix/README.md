# kreate in Helix

[languages.toml](languages.toml) sets up `kreate`, `ziggy` and `ziggy_schema`, each with its
tree-sitter grammar, served by `kreate lsp`, and formatted when saved. Tried with Helix 25.07.1.

## Try it from this checkout

Nothing to install but Helix, and your own config stays as it is:

```sh
mise //tree-sitter-kreate:helix samples/story/fair/fair.krt    # from the repository root
mise //tree-sitter-kreate:helix samples/road/events.ziggy      # data, with a schema
```

It builds this checkout's `kreate` and grammar and starts Helix with them, beside your own
config ([scripts/helix.sh](../../tree-sitter-kreate/scripts/helix.sh)). Ziggy files have the
language server too, and colours if you have Ziggy's grammars (below).

## Install it

1. Put `kreate` and `ziggy` on your PATH ([editors/README.md](../README.md)).
2. Add [languages.toml](languages.toml) to `~/.config/helix/languages.toml`. If you have Ziggy's
   languages there already, set their `language-servers` to `["kreate-lsp"]` instead of adding
   them twice; their `formatter` can stay.
3. Copy the queries, from this repository and from [Ziggy's](https://github.com/kristoff-it/ziggy)
   at v0.3.0:

   ```sh
   queries=~/.config/helix/runtime/queries
   mkdir -p $queries/kreate $queries/ziggy $queries/ziggy_schema
   cp tree-sitter-kreate/queries/*.scm $queries/kreate/
   cp ../ziggy/tree-sitter-ziggy/queries/*.scm $queries/ziggy/
   cp ../ziggy/tree-sitter-ziggy-schema/queries/*.scm $queries/ziggy_schema/
   ```

4. Build the grammars, and check:

   ```sh
   hx --grammar fetch && hx --grammar build
   hx --health kreate
   ```

   That fetches every grammar Helix knows. For these three only, put
   `use-grammars = { only = ["kreate", "ziggy", "ziggy_schema"] }` at the top of `languages.toml`.

`rev` in `languages.toml` is the commit of this repository the grammar comes from. Queries belong to
a grammar, so copy them from a checkout with the same grammar.

## What to expect

| Keys | What it does |
|---|---|
| `gd` | go to the declaration of the name under the cursor, in scripts, data and schemas |
| `space` `k` | what the story knows of it |
| `space` `d`, `space` `D` | the file's errors, the whole story's |
| `]d`, `[d` | the next error, the previous one |
| `:w` | formats the file, then saves it; a script with a syntax error is saved as it is |
| `:format` | formats it without saving |
| `ctrl-x` in insert mode | a Ziggy document's fields and cases |

A name that is wrong shows as an error about 150 ms after you stop typing; a syntax error shows at
once. `:lsp-restart` starts the server again, `:log-open` shows what it logged.

Soft wrap is on because text lines have no column limit (spec §2.6). The grammar's capture names
follow Neovim's, which Helix themes mostly cover through parent scopes (`keyword.conditional` falls
back to `keyword`); numbers (`@number`) stay uncoloured in Helix themes, which use
`constant.numeric`.
