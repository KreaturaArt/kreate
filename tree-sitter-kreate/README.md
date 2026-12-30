# tree-sitter-kreate

A [tree-sitter](https://tree-sitter.github.io/) grammar for kreate, the dialogue language
specified in [design/spec.md](../design/spec.md). It follows the spec's lexical structure (§2)
and grammar (§14). Files end in `.krt` or `.kreate`.

## State

The grammar parses every construct of spec §14: declarations, areas, characters, cues,
options, rows, expressions, and the text of `|`, `?` and `#` lines with their inline logic.
Every sample in [samples/](../samples/) parses without errors.
[SPEC_REVIEW.md](SPEC_REVIEW.md) compares the grammar with the spec rule by rule, and records
how its findings were settled. The plan lives in the repository's issues (`git issue`), under
"tree-sitter-kreate: grammar, queries and dvui sample".

## Queries

`queries/` holds `highlights.scm`, `locals.scm`, `tags.scm`, `folds.scm`, and Helix's
`indents.scm` and `textobjects.scm`. The highlight query follows three rules, so every editor
shows the same colours, dvui's included:

- no predicates (`#eq?`, `#match?`): dvui evaluates none;
- leaf captures, or a path as a whole: a capture inside another one is dropped by dvui;
- general patterns first, specific ones after: for one node, the last pattern wins.

The text a reader sees stays uncaptured, in the editor's default colour.
[samples/00_showcase.krt](../samples/00_showcase.krt) uses every capture.

## Recovering from half-written files

A writer's file is mostly unfinished while they type, so the grammar keeps its structure:

- An unclosed `{` ends at the end of its line, as inline logic does (spec §2.3.4), wherever the
  line ends inside it, even in the middle of an expression: the scanner counts the inline forms
  open on the current line (its one byte of state) and emits a zero-width `unclosed_inline`
  node at the line break for each.
- A string whose line ends before its closing quote becomes an `unclosed_string` node, which
  stands in for the value, so the next line stays a row of its own.
- A missing closer (`end cue`, `end ask`, …) ends its block before the first word that can't
  go on in it: another block's `end`, a new `cue`, a declaration, or the end of the file. The
  scanner emits a zero-width `unclosed_block` node there.

These nodes are errors: editors should mark them as `ERROR` and `MISSING` nodes are marked.

## What the grammar leaves to the linker

The grammar is as strict as spec §14 where that costs nothing, and looser where strictness
would make half-written files parse worse. These are not checked here:

- **Order inside cues and options.** A cue's `needs` lines and rows may mix, and so may an
  option's `needs`, `wants`, refusal and rows. Spec §4.7 and §4.8 fix the order.
- **A refusal without `wants`.** `else:` in an option is parsed as a refusal wherever it can't
  go on with an `if` or variation row.
- **Story tags in other files.** Tags and notes before the first declaration are accepted in
  every file; only `story.krt` or a single-file story may have them (spec §14.3), which the
  linker knows.
- **Names.** Whether a name exists, what it is (variable, cue, routine, …), and whether a
  speaker is a character.
- **`true` and `false`.** Where a value stands, they are a `boolean` node, so editors can
  highlight them without predicates; elsewhere they are names (`var true = 1` parses, and the
  linker reports it, spec §13.2). The spec reads them as paths, so `true.y` and `true(1)` are
  name errors there and syntax errors here.
- **Limits** (spec §13.1): inline nesting deeper than 3, more than 16 options, line tokens
  longer than 1024 bytes (text and comments of any length parse), the 100-column rule.
- **Text rules.** A text form's number of choices (`@plural` takes two), which built-ins exist
  and which class each is.
- **Header words.** Any built-in parses as an area's play word or an extern routine's header
  word; only `@shuffle` and `@wait` are valid there (spec §4.6, §4.5.7). Where a waiting use
  may stand (spec §5.4) is the linker's.

Glue on a tag or a `do` title, a fourth `also:` row, tabs and control bytes in line tokens
(inline code included) and strings, bytes that aren't valid UTF-8, a number that runs into a
letter (`1var`), and a `\r` not followed by `\n` are syntax errors here, as in the spec. As
in kreate's tokenizer, such an invalid token runs to the end of its line. `///` is a note
wherever it stands, even where the parser expects `/`.

## Building and testing

Tool versions are pinned in [mise.toml](mise.toml). `grammar.js` runs in the tree-sitter CLI's
own QuickJS runtime (`TREE_SITTER_JS_RUNTIME=native`), so Node.js is not needed.

```shell
mise run ci            # every check below
mise run parse-samples # ../samples parse without errors, and samples.zig lists them all
mise run check-spec    # design/spec.md: keywords agree, ```krt blocks parse and are formatted
mise run fuzz          # random edits of the corpus, reparsed incrementally
mise run generate      # regenerate src/ from grammar.js
mise run test-corpus   # test/corpus
mise run test-c        # C library, with make and CMake
mise run test-zig      # Zig package and its tests
mise run test-zig-dvui # the dvui editor sample
mise run helix         # Helix with this checkout's grammar (see Editors)
```

## The dvui editor sample

[example/zig-dvui](example/zig-dvui) is a kreate editor built with
[dvui](https://github.com/david-vanderson/dvui)'s `TextEntryWidget` and this grammar.

- **Toolbar:** a dropdown lists a `.krt` or `.kreate` file given on the command line first
  (by its file name), then every sample of [samples/](../samples/) (from
  `samples/samples.zig`), starting with [00_showcase.krt](../samples/00_showcase.krt), and
  last [example/two_errors.krt](example/two_errors.krt), a scene with two mistakes. Each keeps
  its edits while another is shown. "Syntax tree" shows the tree beside the text.
- **Syntax tree:** it scrolls with the editor; each line lists the nodes that start on the
  source line beside it (`field: type`), indented by depth, with errors in red. It follows
  the editor's cursor: the smallest node under the cursor (or the token just before it, at
  the end of a word) is highlighted, and the view scrolls sideways to show it.
- **Footer:** one row per parse error, up to four (including `unclosed_inline` and
  `unclosed_block`; an error inside another counts once): a "Go to" button that moves the
  cursor there, the line and column, and what went wrong (an unclosed `{`, a block without
  its `end` line, a missing token, or the unexpected text). At the right of the last row,
  the cursor's line and column and the number of lines.

```shell
mise run run-zig-dvui                       # the samples, the showcase first
mise run run-zig-dvui ../samples/story/fair/fair.krt
mise run test-zig-dvui                      # build and test
```

A file is read relative to where `mise` was called. From the repository root, the tasks are
`mise //tree-sitter-kreate:<task>`, as in
`mise //tree-sitter-kreate:run-zig-dvui samples/story/fair/fair.krt`.

The sample's tests check that the highlight query compiles, that every capture has a colour
and every colour is used, that the dropdown lists every sample (a given file first) and each
opens without errors, that the tree view has a line beside each source line, that the cursor
position counts lines and characters, that the footer finds and describes each error of
`two_errors.krt`, that the tree view finds the node under the cursor, and that it scrolls
sideways as little as needed.

## Editors

The grammar lives in the `tree-sitter-kreate/` folder of the kreate repository, so editors
that fetch grammars from git need that subfolder. Replace `<revision>` with a commit of the
repository.

### Helix

To try this checkout's grammar without setting anything up:

```shell
mise //tree-sitter-kreate:helix samples/story/fair/fair.krt   # from the repository root
mise run helix ../samples/00_showcase.krt                     # from tree-sitter-kreate/
```

[scripts/helix.sh](scripts/helix.sh) builds a Helix config under `target/helix/`: links to
your config files and runtime files, your `languages.toml` with kreate added, the grammar built
from `src/`, and a link to `queries/`, so query edits show the next time Helix starts. It runs
`hx` with `XDG_CONFIG_HOME` pointing there; programs Helix starts, such as language servers,
see that directory too. Your own config is not changed. Every argument goes to `hx`
(`mise run helix --health kreate`).

To install the grammar for good, tried with Helix 25.07 (the grammar builds and every query
compiles), add to `~/.config/helix/languages.toml`:

```toml
[[language]]
name = "kreate"
scope = "source.kreate"
injection-regex = "^(kreate|krt)$"
file-types = ["krt", "kreate"]
comment-token = "//"
indent = { tab-width = 4, unit = "    " }
soft-wrap = { enable = true }
grammar = "kreate"

[[grammar]]
name = "kreate"
source = { git = "https://github.com/KreaturaArt/kreate", rev = "<revision>", subpath = "tree-sitter-kreate" }
```

Then copy the queries and build the grammar:

```shell
mkdir -p ~/.config/helix/runtime/queries/kreate
cp queries/*.scm ~/.config/helix/runtime/queries/kreate/
hx --grammar fetch && hx --grammar build
hx --health kreate
```

Soft wrap is on because text lines have no column limit (spec §2.6). The capture names follow
Neovim's, which Helix themes mostly cover through parent scopes (`keyword.conditional` falls
back to `keyword`); numbers (`@number`) stay uncoloured in Helix themes, which use
`constant.numeric`.

### Neovim

Not tried. With nvim-treesitter's `main` branch, register the parser and the file types:

```lua
vim.filetype.add({ extension = { krt = "kreate", kreate = "kreate" } })
vim.api.nvim_create_autocmd("User", {
  pattern = "TSUpdate",
  callback = function()
    require("nvim-treesitter.parsers").kreate = {
      install_info = {
        url = "https://github.com/KreaturaArt/kreate",
        revision = "<revision>",
        location = "tree-sitter-kreate",
        queries = "tree-sitter-kreate/queries",
      },
    }
  end,
})
```

Then `:TSInstall kreate`. `indents.scm` uses Helix's capture names (`@indent`, `@outdent`);
Neovim reads `@indent.begin` and `@indent.end`, so indentation needs its own query there.

### Zed

Not tried. A Zed extension names the grammar's folder with `path`:

```toml
# extension.toml
[grammars.kreate]
repository = "https://github.com/KreaturaArt/kreate"
rev = "<revision>"
path = "tree-sitter-kreate"
```

```toml
# languages/kreate/config.toml
name = "kreate"
grammar = "kreate"
path_suffixes = ["krt", "kreate"]
line_comments = ["// "]
```

Copy `queries/highlights.scm` to `languages/kreate/highlights.scm`.

## Using it from Zig

`build.zig` builds the parser as a static library and exports the module
`tree-sitter-kreate`: `language()` returns the `TSLanguage`, and `queries.highlights` (and
`locals`, `tags`, `folds`, `indents`, `textobjects`) hold the query files. The package
brings no tree-sitter runtime: pass the language to the runtime your application links.

Its tests (`zig build test -Dtest`) use the runtime dvui uses on Zig 0.17. They compile every
query, parse every sample of `samples/` without errors, and check that no highlight
capture lies inside another, which dvui's editor would drop.

```zig
// build.zig.zon: .tree_sitter_kreate = .{ .path = "path/to/tree-sitter-kreate" },
const kreate = b.dependency("tree_sitter_kreate", .{ .target = target, .optimize = optimize });
module.addImport("tree-sitter-kreate", kreate.module("tree-sitter-kreate"));
```

## Keeping the grammar and the spec in step

[scripts/check_spec.py](scripts/check_spec.py) fails when the keywords of `grammar.js` differ
from spec §2.5 or §14.1, or when a ```` ```krt ```` block of the spec doesn't parse or isn't
laid out as `kreate fmt` writes it. Blocks that are pieces of a file (a cue without its area,
rows) are tagged ```` ```krt fragment ````, and those that show another layout on purpose
```` ```krt not-formatted ````: neither is checked. The layout check runs the `kreate` command, so
run `zig build` in `../kreate` first; without it, the script skips the check and says so, but
fails on CI.

A change to spec §2 (lexical structure) or §14 (grammar) updates `grammar.js`, the corpus and
the queries in the same commit.

## License

MIT, as the kreate repository.
