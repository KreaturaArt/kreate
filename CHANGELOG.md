# Changelog

Everything here has one version: a release has the compiler and runtime, the app, and the plugins
for every editor and engine.

## 0.1.0 (not released yet)

The first version.

### The language

- Scripts for branching dialogue that stands in areas of a game, linked as one story: lines with
  tones, options, conditions, variations, templates, variables, items and sets.
- Events of the game that areas answer, and functions and routines that the game does.
- Translations from catalogs, XLIFF or CSV, voice takes, and story tests in `.krtest` files.

### The `kreate` command and the Zig package

- Checks, builds, plays, tests, formats and counts a story, and is a language server for editors.
- A story builds into one file, `NAME.kreate.bin`, with every language it is translated to.
- The runtime plays a story with memory that the game gives it, and saves a run.
- `kreate learn --init` writes the tutorial kreatelings, and `kreate learn` runs it: a writer's
  way in, one small step at a time, in the fishing village of Saltmarrow.

### Kreate, the app

- An editor for stories that needs nothing else installed: the plugin for fizzy, built into a fizzy
  with nothing but files and text.
- Its first page offers the kreatelings tutorial, and to continue it once it is started.

### For fizzy

- Colours for scripts, for story tests and for a story's Ziggy files.
- kreate's language server, built in: completion, hover, go to definition, find references, rename,
  quick fixes and formatting, with lists of the problems, the outline and what to go to.
- The story played beside its script, in each of its languages, with its events, its variables and
  watched expressions. A session can be kept as a story test.
- Story tests, run in the sidebar, and what none of them reaches.
- The menu *Kreate*: new stories and scripts, pieces of script, the story built for a game, help.
- The word count of a story.
- The tutorial kreatelings as a tour of the editor: each lesson checked as it is typed, with a hint
  when asked, and a pointer to the part of the editor that helps.

### For Godot

- An addon that plays a story in a scene: characters, events by what the player does, a box for the
  dialogue, the game's functions, saves and languages.
- A dock with the cast, the events and the problems, and a look into the running story.
- An exported game has the story as one file, which is built and checked at each export.

### For VS Code

- Colours, folding, brackets and indentation for `.krt`, `.kreate`, `.ziggy` and `.ziggy-schema`
  files.
- kreate's language server, built in: errors as you type, completion, hover, go to definition,
  find references, rename, symbols, quick fixes and formatting.
- The setting `kreate.server.path` for a `kreate` command of your own, and the command
  **kreate: Restart Language Server**.
