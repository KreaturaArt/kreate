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

1. Put `kreate` on your PATH ([editors/README.md](../README.md)).
2. Add [languages.toml](languages.toml) to `~/.config/helix/languages.toml`. If you have Ziggy's
   languages there already, set their `language-servers` to `["kreate-lsp"]` instead of adding
   them twice; their `formatter` can stay.
3. Copy the queries, from this repository and from Ziggy's, in a clone of KreaturaArt's
   [fork](https://github.com/KreaturaArt/ziggy) at the commit that `languages.toml` names, the
   one kreate pins (spec decision 85), so the colours learn what kreate takes from the fork:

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
| `gr` | every place that names it |
| `space` `r` | renames it in all of them; a message says what else is to do, such as in the game |
| `space` `k` | what the story knows of it |
| `space` `s`, `space` `S` | what the file declares, what the open stories declare |
| `space` `a` | the fixes for the error under the cursor: the name that was meant, or what `cast.ziggy` lacks |
| `space` `d`, `space` `D` | the file's errors, the whole story's |
| `]d`, `[d` | the next error, the previous one |
| `:w` | formats the file, then saves it; a script with a syntax error is saved as it is |
| `:format` | formats it without saving |
| `ctrl-x` in insert mode | what may stand there, in scripts, data and schemas; it also comes as you type |

A name that is wrong shows as an error about 150 ms after you stop typing; a syntax error shows at
once. `:lsp-restart` starts the server again, `:log-open` shows what it logged.

A rename changes files that aren't open too, and leaves the changed ones unsaved: `:wa` saves them
all. The notes of an event that nothing answers have no action in Helix 25.07.1: they go to another
file, which it can't be asked to show (`window/showDocument`).

Soft wrap is on because text lines have no column limit (spec §2.6). The grammar's capture names
follow Neovim's, which Helix themes mostly cover through parent scopes (`keyword.conditional` falls
back to `keyword`); numbers (`@number`) stay uncoloured in Helix themes, which use
`constant.numeric`.
