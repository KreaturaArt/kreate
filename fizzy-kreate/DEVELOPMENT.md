# Working on the fizzy plugin

```sh
mise //fizzy-kreate:ci        # format, lint, tests, and a build
mise //fizzy-kreate:targets   # the plugin for Linux, macOS and Windows
```

`mise //fizzy-kreate:run` opens it in a fizzy of its own ([README.md](README.md#which-fizzy)).

## The parts

- `plugin.zig` is what the plugin registers with fizzy.
- `src/highlight.zig` has the colours, one table for dark themes and one for light ones. `ziggy/`
  pairs Ziggy's two parsers, from the package kreate pins, with queries of our own.
- `src/language.zig` has the calls of fizzy's text editor, which come in every frame and don't wait.
- `src/lists.zig` has the lists, commands, keys and marks that the plugin adds, and each list a file
  of its own: `problems.zig`, `outline.zig`, `references.zig` and `search.zig`, drawn by
  `list_view.zig`. `src/changes.zig` writes what a rename or a fix changes, and `src/travel.zig`
  goes to a place and back.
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
- `src/building.zig` has `src/service/builder.zig` write the story's bundle.
- `src/story_numbers.zig` shows what `src/service/census.zig` counts.
- `src/tutorial.zig` is the tour of the kreatelings tutorial and its commands, and
  `src/tutorial_view.zig` its view. `src/service/guide.zig` checks the lesson with kreate's
  `cli.tutorial`, with the open texts, and `src/service/maker.zig` writes the lessons.

## Trying it

`zig build test -Dquick` runs only the tests of kreate's side, without its safe build, in seconds.

fizzy answers commands on a socket ([its CONTROL.md][control]), also when it runs without a screen
(`SDL_VIDEO_DRIVER=offscreen`), so what the plugin does can be tried by a script.

## A release

The plugin comes out with everything else here: [docs/releasing.md](../docs/releasing.md).

## A new SDK of fizzy's

fizzy loads a plugin only if both were built with the same plugin SDK, by its fingerprint. Once a
week [fizzy-kreate-sdk.yml](../.github/workflows/fizzy-kreate-sdk.yml) looks for a newer one, and
builds and tests the plugin and [the app](../kreate-app/README.md) with it. If the fingerprint
moved, or something no longer works, it opens a pull request. While that is open it looks no further: to have a later SDK instead, close
it and start the workflow by hand. It needs **Allow GitHub Actions to create and approve pull
requests** in the repository's settings.

`mise //fizzy-kreate:sdk 0.2.33` pins one by hand, in the app too. The README names the SDK too, and which fizzy
has it. fizzies with the earlier SDK keep the plugin's earlier release.

[control]: https://github.com/fizzyedit/fizzy/blob/main/docs/CONTROL.md
