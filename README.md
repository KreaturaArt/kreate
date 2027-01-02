# kreate

An ink-inspired dialogue language for games, shaped by Zig's philosophy: a small language,
line-independent lexing and data-oriented design. Writers keep a story as plain text files;
the game sends events, and kreate answers with lines, options and barks.

- **Made for writers:** every line says what it is with its first character (`|` text,
  `?` an option's title, `#` a tag, `//` a comment), and text needs no quotes.
- **A story is made of cues:** each area holds cues in order, and the first one with something to
  show plays; options are asked in place, and the game's events (`talk`, `use`, `enter`, …) start
  conversations.
- **Readable for tools:** every line lexes on its own, blocks close with `end cue`, and the grammar
  decides with at most two tokens of lookahead, never backtracking.
- **Editor support today:** a language server, `kreate lsp`, with errors as you type, go to
  definition, find references, rename, symbols, hover, completion, quick fixes and formatting, in
  scripts and in Ziggy data; and a [tree-sitter grammar](tree-sitter-kreate/README.md) with highlighting,
  folds, indents and recovery for half-written files. [editors/](editors/README.md) sets both up in Helix, Neovim
  and Zed.
- **A Zig runtime** compiles a story into a game with a Zig core, with typed bindings, saves and
  hot reload ([kreate in a Zig game](#kreate-in-a-zig-game)).
- **A Godot plugin** plays a story in a scene, with a dialog box, a dock for writer and level
  designer, hot reload and exports ([docs/godot.md](docs/godot.md)).
- **A plugin for [fizzy](https://github.com/fizzyedit/fizzy)**, an editor written in Zig: the story
  plays beside its script and follows every change, with its events, variables and tests at hand
  ([fizzy-kreate/](fizzy-kreate/README.md)). It isn't released yet.
- **An app for writers,** Kreate: that editor with nothing in it but files, text and the plugin, for
  Windows, macOS and Linux ([kreate-app/](kreate-app/README.md)). It isn't released yet.
- **Translated from the start:** every text gets an ID of its own, goes to translators as PO,
  XLIFF or CSV, and comes back checked ([docs/translation.md](docs/translation.md)).

![The dvui editor: the showcase with its syntax tree beside it](docs/kreate-editor-tree.png)

![The dvui editor: two errors in the footer, each with a Go to button, and the node under the cursor highlighted in the tree](docs/kreate-editor-errors.png)

> [!WARNING]
> Generative AI was used to edit and/or produce large portions of this repository.

## Contents

- [Status](#status)
- [A taste of kreate](#a-taste-of-kreate)
- [Quick start](#quick-start)
- [kreate in a Zig game](#kreate-in-a-zig-game)
- [Features](#features)
  - [The language](#the-language)
  - [Samples](#samples)
  - [tree-sitter grammar](#tree-sitter-grammar)
  - [The dvui editor sample](#the-dvui-editor-sample)
  - [Editors](#editors)
- [Docs](#docs)
- [Development](#development)
- [License](#license)

## Status

| Part | State |
|---|---|
| Language design | Settled: [design/spec.md](design/spec.md), checked against [goals.md](goals.md) |
| Samples | Four ink stories rewritten in kreate and four card-game stories with Ziggy data, each with story tests, in [samples/](samples/README.md) |
| tree-sitter grammar | Parses all of spec §14 and every sample; CI on every push |
| Language server | `kreate lsp`, tried in Helix; setups in [editors/](editors/README.md) |
| Editor sample | A [dvui](https://github.com/david-vanderson/dvui) editor with highlighting, a syntax tree and error list |
| Compiler and runtime (Zig) | Checks, links, tests and plays stories, in every language they are translated to |
| Translation | Line IDs, catalogs in PO, CSV and XLIFF 2.0, plurals, grammar tables, language packs, card texts with slots, previews, voice lists, and mods with texts of their own |
| Godot plugin | Built, for Godot 4.7 ([godot-kreate](godot-kreate/README.md)): the director, a dialog box, the editor's dock, a debugger tab and exports, with a demo; tried without a window so far |
| VS Code extension | Built, with the language server in it as WebAssembly ([editors/vscode](editors/vscode/README.md)); not published yet |
| fizzy plugin | Built ([fizzy-kreate](fizzy-kreate/README.md)): the language server, the story played beside its script, its tests and word count; not released, as no fizzy release has its SDK yet |
| Kreate, the app | Built ([kreate-app](kreate-app/README.md)): a small fizzy with the plugin in it, and installers for it; not released yet |

## A taste of kreate

From [samples/01_last_ferry.krt](samples/01_last_ferry.krt), the opening of ink's first sample:

```krt
area harbour
    cue dusk once
        # scene: harbour
        | The wind came off the water in long, cold breaths.
        | The last ferry rocked at the end of the pier, {@shuffle: lamps swinging / horn sighing}.
    end cue

    cue booth again
        | A clerk sat behind the glass of the ticket booth{if @times(booth) > 1: , still}.

        do ? Knock on the glass
            | I knocked. The clerk looked up from {if @times(booth) > 1: the same / a} crossword.
            # sfx: knock
            go clerk

        do wander once ? Walk along the pier first
            go pier
    end cue
end area
```

An area holds cues in order; each step plays the first cue that still has something to show. A cue's
text and each option show once per visit; `once` makes them once in the story, `again` every time.
`{…}` is inline logic: a variation, a condition, a value.

## Quick start

Tools are pinned with [mise](https://mise.jdx.dev); the repository is a mise monorepo, so
every task runs from anywhere as `mise //<project>:<task>`.

```sh
mise //tree-sitter-kreate:run-zig-dvui                                # the editor, samples first
mise //tree-sitter-kreate:run-zig-dvui samples/story/fair/fair.krt    # or any .krt file
mise //tree-sitter-kreate:helix samples/00_showcase.krt               # Helix with the grammar and server
mise //tree-sitter-kreate:ci                                          # every check
mise tasks --all                                                      # every task
```

To play a sample in the terminal, build the `kreate` command and hand it a story:

```sh
cd kreate && zig build
zig-out/bin/kreate play ../samples/01_last_ferry.krt                  # a number picks an option
zig-out/bin/kreate play ../samples/story --start harbour.talk_mara    # `help` lists the commands
```

`zig-out/bin/kreate` alone lists the other commands, `kreate check` and the formatter `kreate fmt`
among them.

**New to writing in kreate?** Start with the tutorial
[kreatelings](kreatelings-tutorial/README.md): it teaches the language one small step at a time, by
mending stories that are almost right, and needs nothing but `kreate`.

```sh
kreate learn --init      # writes the lessons into ./kreatelings/
cd kreatelings
kreate learn             # shows what the first lesson needs, and checks again on every save
```

mise installs the pinned tools (Zig 0.17.1, tree-sitter, …) the first time a task needs them.

## kreate in a Zig game

The repository is a Zig package (Zig 0.17.1) with the modules `kreate` and `kreate_data`:

```sh
zig fetch --save=kreate git+https://github.com/KreaturaArt/kreate
```

In the game's build.zig, `addStory` checks, links and embeds a story's folder and gives the core
one module with the typed bindings; it runs again when a file of the story changes:

```zig
const kreate = @import("kreate");

const story = kreate.addStory(b, .{
    .root = b.path("story"),
    .strict = optimize != .debug,
});
core.root_module.addImport("story", story);
```

`story.bundle()` is the embedded story with its languages. The core loads it with
`kreate.Bundle.load_trusted` and gives it to the bindings, `game.story.init(&game, &bundle,
memory)`.

The core reaches the runtime as `story.kreate`, or by name through
`b.dependency("kreate", .{}).module("kreate")`. A core that decodes data files into types of its
own imports `kreate_data` the same way. [kreate/test/package](kreate/test/package) is the
smallest game, and [samples/cardgame-workflow](samples/cardgame-workflow/README.md) shows a whole
one.

A story that is translated plays in another language with `story.set_language(.de)`: `addStory`
makes a pack of each `l10n/CODE.po` and embeds it with the story, as one bundle (spec §10.5). A card's rules text, whose numbers
the core works out, is rendered with no story running (spec §11.1.11).
[docs/translation.md](docs/translation.md) is the guide to both.

A dev build links the story itself: `kreate.Watcher` hands it every save for a hot reload, and
`kreate.Console` lets a writer type into the running game from a terminal, with
`nc 127.0.0.1 PORT` (spec §11.3.7, §11.3.8).

To build a game with a checkout of kreate, name its folder **relative to the game**:

```sh
zig build --fork=../kreate
```

Zig 0.17.1 refuses the same folder as an absolute path (`expected path relative to build root`).

## Features

### The language

[design/spec.md](design/spec.md) is the reference: lexical structure (§2), names and scopes
(§3), declarations (§4), rows (§5), expressions and inline logic (§6), built-ins (§7), the
runtime model (§8), translation (§10), the host interface and story tests (§11), the Godot
plugin (§12), the grammar (§14) and a writer's guide (§19). [goals.md](goals.md) states the
design choices every part must satisfy: line-independent modal lexing, sigil-prefixed lines,
explicit block nesting, and a backtrack-free LL(k) grammar with k ≤ 3.

- 31 keywords, reserved everywhere; built-ins start with `@` and reserve no names.
- Areas, cues and options instead of ink's knots, diverts and weave; `ask … end ask` for a question
  asked in place; `side` cues and `with` for threads.
- Characters, props and game events (`on enter(gate): standoff or square`), barks that play
  while a conversation waits, and levels in folders.
- Translation built in: every line has an ID, and `///` notes travel with it to translators
  and voice actors.
- Data in [Ziggy](https://ziggy-lang.io) files beside the scripts: cards, prices, names and
  tuning that designers change without touching a script, plus an optional cast, tag schema
  and manifest. Schemas stay plain Ziggy, with `/// kreate:` markers.

[docs/concepts.md](docs/concepts.md) follows one evening at the fair through the Godot plugin:
which events the game sends, what kreate answers, and why a bark may cut in where nothing
else may.

### Samples

[samples/](samples/README.md) holds the language's samples, written in the final design: the
showcase, four ink stories from [design/](design/README.md) rewritten in kreate (the last one
a story of three levels), and four card-game stories, cabin/, stair/, road/ and
cardgame-workflow/, with their data in Ziggy. The rounds of design that led to the spec, with these samples in
each candidate syntax, are in [design/explorations/](design/explorations/README.md).

### tree-sitter grammar

[tree-sitter-kreate/](tree-sitter-kreate/README.md) parses every construct of spec §14, with
an external scanner for the text of line tokens and their inline logic.

- **Recovery:** an unclosed `{`, an unclosed string and a missing `end cue` each close where they
  must, as a marked error, so the rest of a half-written file keeps its structure.
- **Queries:** highlights, locals, tags, folds, indents and text objects. The highlight query
  uses no predicates and no nested captures, so every editor shows the same colours.
- **Bindings:** a C library and a Zig package with the queries embedded.
- **Kept in step with the spec:** CI fails when the grammar's keywords and spec §2.5 disagree,
  or when a ```` ```krt ```` block of the spec or a sample stops parsing or isn't formatted.
  [SPEC_REVIEW.md](tree-sitter-kreate/SPEC_REVIEW.md) compares the two rule by rule.

### The dvui editor sample

[tree-sitter-kreate/example/zig-dvui](tree-sitter-kreate/example/zig-dvui) is a small editor
on dvui's text widget: a dropdown of every sample, syntax highlighting, the syntax tree beside
the text (scrolled with it, the node under the cursor highlighted), and a footer that lists
the errors with a Go to button each.

### Editors

[editors/](editors/README.md) has the setups for Helix and Neovim, and an untried one for Zed:
kreate's language server, `kreate lsp`, and the grammar. `mise //tree-sitter-kreate:helix` starts
Helix with this checkout's server and grammar without touching your Helix config.

## Docs

| Document | What it holds |
|---|---|
| [docs/concepts.md](docs/concepts.md) | How a game talks to a story: events, runs, the queue and barks, step by step |
| [docs/godot.md](docs/godot.md) | kreate in Godot: what the writer, the level designer and the programmer do |
| [docs/translation.md](docs/translation.md) | Translating a story: what writers, card designers, the localisation lead, translators and the core's programmers do |
| [goals.md](goals.md) | The design choices every proposal must satisfy, and the departures from Zig |
| [design/spec.md](design/spec.md) | The language reference |
| [design/README.md](design/README.md) | The ink samples the design is judged by |
| [design/ink-shortcomings.md](design/ink-shortcomings.md) | The ink features the goals rule out, with evidence |
| [design/explorations/](design/explorations/README.md) | The eight rounds of design, with reports |
| [samples/README.md](samples/README.md) | The kreate samples |
| [docs/releasing.md](docs/releasing.md) | How a version of everything here comes out |
| [editors/README.md](editors/README.md) | The language server and the grammar in Helix, Neovim and Zed |
| [godot-kreate/SPIKES.md](godot-kreate/SPIKES.md) | What the spikes for the Godot plugin found |
| [tree-sitter-kreate/README.md](tree-sitter-kreate/README.md) | The tree-sitter grammar, its queries and the dvui sample |
| [tree-sitter-krtest/README.md](tree-sitter-krtest/README.md) | The tree-sitter grammar of story tests |
| [tree-sitter-kreate/SPEC_REVIEW.md](tree-sitter-kreate/SPEC_REVIEW.md) | The grammar compared with the spec |

## Development

- **Tools:** each project pins its tools in its own `mise.toml`; the root
  [mise.toml](mise.toml) lists the projects and keeps Zig's caches in `~/.cache`.
- **Checks:** `mise //tree-sitter-kreate:ci` runs what CI runs: the generated parser is up to
  date, the corpus and highlight tests, the samples, the spec check, fuzzing, the C and Zig
  builds, and the dvui sample's tests.
- **Issues:** work is tracked with [git-native-issuez](https://github.com/EuroZig/git-native-issuez):
  issues live in the repository's `refs/issues/*` (`git issue ls`, `git issue tui`) and are
  shared with `git issue sync origin`.
- **Style:** all code follows [TIGER_STYLE.md](TIGER_STYLE.md). Agents follow
  [AGENTS.md](AGENTS.md); goals.md changes only with the maintainer's confirmation.

## License

MIT, see [LICENSE](LICENSE). The languages' data in `kreate/src/core/language_table.zig` is the
Unicode CLDR's, under the Unicode License V3, which stands in that file. The `kreate` command
reads XLIFF files with [xmlread](https://codeberg.org/kudu/xmlread), © Kudu Libre, and speaks to
editors with [lsp-kit](https://github.com/zigtools/lsp-kit), © ZLS contributors, and formats and
checks Ziggy files with [Ziggy](https://github.com/kristoff-it/ziggy), © Loris Cro, which prints
with [ansi_term](https://github.com/kristoff-it/ansi_term), © joachimschmidt557, all also MIT. The
fizzy plugin colours Ziggy files with Ziggy's own tree-sitter parsers, from the same package.
