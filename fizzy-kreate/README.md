# fizzy-kreate

A plugin for [fizzy](https://github.com/fizzyedit/fizzy), an editor written in Zig, with which a
writer works on a [kreate](../README.md) story. It is at its beginning. So far it has:

- **Colours** for scripts (`.krt`, `.kreate`), by the same grammar as in
  [the other editors](../editors/README.md), for [story tests](../tree-sitter-krtest/README.md)
  (`.krtest`), and for the story's [Ziggy files](ziggy/README.md) and their schemas, for fizzy's dark
  and light themes.
- **What the [language server](../design/spec.md#115-the-language-server) knows**, in scripts and in the story's
  Ziggy files: completion with docs while you type, what a name means under the pointer, the way to
  its declaration (Ctrl or Cmd and a click), and *Format Document*. It is built into the plugin and
  needs no `kreate` command.

- **Problems**, in the panel: the errors of the whole story, what there is to know about it, and the
  comments that begin with `TODO`. A click on a row goes to its place. For an error in an open file
  there is a button that fixes it, where kreate knows how. *Hide These* leaves out a kind of
  information. The file tree shows how many errors a file has.
- **Outline**, in the sidebar: the areas, cues, options, functions and variables of the open file.
  It follows the caret.
- **Go to Anything**, in the sidebar: files, declarations, and lines with what you type in them.
- **References** of what stands at the caret, and its new name everywhere with **Rename…**. Both are
  in the right-click menu too. A rename writes the files that aren't open to the disk, and one Undo
  in an open file takes back only that file's part of it.
- **Word Count**, in the panel: the texts of the story, their words and characters, by what they are,
  by who speaks them and by folder, as `kreate stats` has them. A click on a folder shows its own.
  While the story plays in another language, how much of it is translated stands beside them.
- **New Story…** and **New Script…**, in the menu *Kreate*. A new story plays at once, and stands in
  the open folder or in one that you choose. It is in the *File* menu too, and in the file list while
  no folder is open. A new script begins with an area named after it. Its name is seen from the
  story's folder: `harbour/pier` makes `harbour/pier.krt`.
- **Build Story**, in the same menu, writes the linked story for a game to load, and a pack for each
  of its languages, beside the story's folder, as `kreate build` does. *Build Story for a Release*
  refuses more, as `--strict` does. Save first: it takes the files as they are on the disk.
- **The menu *Kreate*** also has pieces of script to begin from: an area, a cue, a line with a tone,
  an option, a condition and others. One goes in where the caret is, or below its line if that has
  something on it. Each is a command too, such as `kreate.insert.area`.
  Below them stand the snippets of your own story, from its `snippets.ziggy`, and typing the title
  of one at the start of a line offers it too.
- **Help**, in the same menu, opens kreate's pages in the browser: what its spec says of the word or
  the line at the caret, its guide for writers, and how a game talks to a story.
- **The story played**, beside its script: see below.

## Playing a story

A script's preview is the story as it plays. fizzy shows a preview alone at first; **Split**, above
it, puts the script beside it, and fizzy remembers that for every file with a preview, Markdown's
too.

- It begins where the story does, unless `story.krt` has no area. *Play from Here*, in the
  right-click menu too, begins with the area that the caret is in, or with the event of an `on`
  line.
- **Events**, in the sidebar, lists what a game can send, by level, with the areas that each event
  reaches. *Play* plays one from a fresh story, in the level that answers it. *Send* sends it to
  the one that plays.
- **Variables**, in the sidebar, lists what the story holds, with what the last turn changed
  standing out. Click a value to set another. A variable of an area has one from the area's first
  visit on. *Plays* says how often each area, cue and named option played, and marks one as seen.
- **Watched** expressions stand at the top of the *Variables*, such as `coins > 3` or
  `relics.salt_charm.name`, each with its value as the story stands, or why it has none. The eye in
  the player's bar shows them below each turn too. fizzy's settings keep them for each story.
- Pick an option with a click or its number. The arrow at a divider goes back to before that turn.
  The bar above goes to the start or one turn back, copies the text played so far, and shows or
  hides the tags.
- What you change in any script of the story, saved or not, is played at once: the same picks over
  the changed story, with what is new lit up for a moment. If a pick is no longer possible, the
  session stops before it, and goes on once it is possible again.
- While the story has an error, the last one without stays, pale, with the error above it. A click
  on the error goes to its place, and so does Ctrl, or Cmd on a Mac, and a click on a line, an
  option or a call.
- *Save as a test…* in the bar writes what was played as a story test, `tests/NAME.krtest`, which
  `kreate test` plays and compares. It never writes over a test that is there.
- **Tests**, in the sidebar, runs the story's tests, as `kreate test` does, on the scripts as they
  are written, saved or not. What goes wrong stands below its test, and a click on it opens the
  line. A pale result is from before something changed. *Always* runs them after each change. A test
  itself is read from the disk, so save it first. Once all have run, the cues and options that none
  of them reaches stand below, and the *Outline* marks them with a crossed-out eye.
- **Play to Here**, in the right-click menu of a test, does what the test does up to the caret's
  line, and you go on from there. It doesn't look at what the test expects. A test has the played
  story beside it, as a script has.
- The plugin stands in for the game: it shows what the story asks of it, and *Resume* ends what the
  story waits for. An extern function gives its fallback, or what you set: one without inputs stands
  among the *Variables*, and the command *Play: Do a Command…* sets any, with
  `set price(.plum) = 9`.
- The random numbers are the same each time. The dice take others, and the same choices are played
  with them.
- A translated story plays in any of its languages, from the catalogs in `l10n/` as they are saved.
  One that is written from right to left doesn't read well, as fizzy can't draw it yet.

## Commands

They are in fizzy's command palette:

| Command | What it does |
| --- | --- |
| `kreate.showProblems`, `kreate.showOutline`, `kreate.goToAnything`, `kreate.showWordCount` | show the list |
| `kreate.nextProblem`, `kreate.previousProblem` | go to an error, or to information if there is none |
| `kreate.newStory`, `kreate.newScript` | make one, with the name given |
| `kreate.addSchemas` | writes the schemas of `story.ziggy`, `cast.ziggy` and `snippets.ziggy`, as `kreate init` does |
| `kreate.buildStory`, `kreate.buildStoryStrictly` | write the linked story and its packs |
| `kreate.insert.area`, and others | put a piece of script at the caret |
| `kreate.insertSnippet` | puts one of the story's own snippets there, by its title |
| `kreate.help`, `kreate.showGuide`, `kreate.showConcepts` | open a page in the browser |
| `kreate.references`, `kreate.rename` | for what stands at the caret |
| `kreate.playFromStart`, `kreate.playBack`, `kreate.playCopy` | as the bar above the played story |
| `kreate.playHere`, `kreate.showEvents` | the area or the event at the caret, and the list of events |
| `kreate.showVariables` | the list of what the story holds |
| `kreate.playToHere` | does what a story test does up to the caret's line |
| `kreate.saveTest` | writes the session to `tests/NAME.krtest` |
| `kreate.showTests`, `kreate.runTests` | the list of the story's tests, and runs them all |
| `kreate.playPick` | picks the option with a number |
| `kreate.playCommand` | does a command of `kreate play`: `send talk(harbour.mara)`, `set coins = 9`, `print coins * 2` |
| `kreate.back`, `kreate.forward` | over the jumps from these lists and to definitions |

*Next Problem* has the key Ctrl+., or Cmd+. on a Mac, while a file of a story is open. A setting of
the plugin turns it off. To give the others a key, name the command in fizzy's `keybinds.zon`:

```zig
.{ .keys = "ctrl+shift+f", .command = "kreate.goToAnything" },
```

## Which fizzy

fizzy loads only plugins that were made with its own plugin SDK. This one is made with SDK 0.2.32,
of which there is no fizzy release yet: the newest one, 0.1.7, has an older SDK and doesn't load it.
Until there is one, take a fizzy built from source.

[mise](https://mise.jdx.dev) installs Zig 0.17.1. The first command builds fizzy, which takes many
minutes, and only once:

```sh
mise //fizzy-kreate:fizzy   # fetches fizzy into fizzy-kreate/.fizzy, and builds it
mise //fizzy-kreate:run     # builds the plugin, and opens a sample story with it
```

That fizzy keeps its settings and plugins in `fizzy-kreate/.profile`, away from those of a fizzy
you use otherwise. To put the plugin into that one, run `zig build -Doptimize=ReleaseFast` here
without mise, and let fizzy load it under **Plugins**.

fizzy names Zig 0.17.0 as its compiler, and kreate needs 0.17.1. A plugin made with 0.17.1 was
loaded by a fizzy made with 0.17.0.

## What it costs

kreate runs inside fizzy, on a thread of its own, from the first file of a story that you open until
its folder closes.

- **Memory.** It asks the system for 5 GiB when it starts: room for four stories. The system gives
  a page of that only once it is used, so the samples take some 10 MiB. Windows counts all of it
  against what programs may have together; where it refuses, the plugin asks for less, and says so
  in fizzy's *Output*.
- **A crash.** An error of kreate's ends fizzy, with what isn't saved. kreate is compiled with its
  safety checks in a release build too: a failed one ends fizzy with a report, and nothing goes on
  with wrong data. They cost a fifth of the speed: a change to the sample story `samples/story` is
  linked in 6 ms.

## Working on it

```sh
mise //fizzy-kreate:ci        # format, lint, tests, and a build
mise //fizzy-kreate:targets   # the plugin for Linux, macOS and Windows
```

- `plugin.zig` is what the plugin registers with fizzy.
- `src/highlight.zig` has the colours, one table for dark themes and one for light ones. `ziggy/` has
  copies of Ziggy's two grammars, with queries of our own.
- `src/language.zig` has the calls of fizzy's text editor, which come in every frame and don't wait.
- `src/lists.zig` has the lists, commands, keys and marks that the plugin adds, and each list a file
  of its own: `problems.zig`, `outline.zig`, `references.zig` and `search.zig`, drawn by
  `list_view.zig`. `src/changes.zig` writes what a rename or a fix changes, and `src/travel.zig` goes
  to a place and back.
- `src/service.zig` is kreate behind them, an object of its own, as only that can be compiled with
  safety checks in a plugin that has none. `src/boundary.zig` is what the two know of each other.
- `src/service/desk.zig` is where they leave their questions and answers, `src/service/clerk.zig`
  the thread that has the language server answer them. `src/service/errands.zig` is what the lists
  ask for.
- `src/player_view.zig` draws the played story, `src/player.zig` has what fizzy knows of it, and
  `src/service/player.zig` plays it on kreate's thread, by way of `src/service/stand.zig`.
  `src/service/events.zig` finds what can be played, for the list of `src/story_events.zig` too.
- `src/menu.zig` draws the menu *Kreate*, `src/snippets.zig` has what it inserts, and
  `src/own_snippets.zig` the rows of a story's own. `src/new_files.zig` asks
  `src/service/maker.zig` for new files, and `src/help_topics.zig` knows which heading of the
  spec a place in a script is about.
- `src/building.zig` has `src/service/builder.zig` write the linked story.
- `src/story_numbers.zig` shows what `src/service/census.zig` counts.

`zig build test -Dquick` runs only the tests of kreate's side, without its safe build, in seconds.

fizzy answers commands on a socket ([its CONTROL.md][control]), also when it runs without a screen
(`SDL_VIDEO_DRIVER=offscreen`), so what the plugin does can be tried by a script.

[control]: https://github.com/fizzyedit/fizzy/blob/main/docs/CONTROL.md
