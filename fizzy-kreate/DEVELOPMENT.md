# Working on the fizzy plugin

```sh
mise //fizzy-kreate:ci        # format, lint, tests, and a build
mise //fizzy-kreate:targets   # the plugin for Linux, macOS and Windows
```

`mise //fizzy-kreate:run` opens it in a fizzy of its own ([README.md](README.md#which-fizzy)).

## The parts

- `plugin.zig` is what the plugin registers with fizzy.
- `src/highlight.zig` has the colours, one table for dark themes and one for light ones. `ziggy/`
  has copies of Ziggy's two grammars, with queries of our own.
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
- `src/building.zig` has `src/service/builder.zig` write the linked story.
- `src/story_numbers.zig` shows what `src/service/census.zig` counts.
- `tools/release.zig` checks a tag, and makes a release of the six libraries.

## Trying it

`zig build test -Dquick` runs only the tests of kreate's side, without its safe build, in seconds.

fizzy answers commands on a socket ([its CONTROL.md][control]), also when it runs without a screen
(`SDL_VIDEO_DRIVER=offscreen`), so what the plugin does can be tried by a script.

## A release

fizzy's plugin store holds no plugins. It has the address of a manifest for each, a list of every
release with what it was built for, and fizzy takes the newest one that it can load. Ours is the
one file of the GitHub release `fizzy-manifest`, which every release of the plugin replaces.

1. Set the version in `plugin.zig.zon`, and its entry in `CHANGELOG.md` with the day:
   `## 0.1.0 (2027-01-31)`. What stands below it becomes the release's notes.
2. `mise exec -- zig run tools/release.zig -- check fizzy/v0.1.0` says what is still missing.
3. Commit, push, and wait for the workflow
   [fizzy-kreate.yml](../.github/workflows/fizzy-kreate.yml).
   [fizzy-kreate-release.yml](../.github/workflows/fizzy-kreate-release.yml), started by hand
   (**Run workflow**), does all that a release does, but for the publishing.
4. Tag that commit `fizzy/v0.1.0`, and push the tag. The workflow builds the library for each
   system, and then waits for a yes in the environment `fizzy-release`. Its artifact `release` has
   everything as it will be. After the yes come the GitHub release `fizzy/v0.1.0`, a look whether
   its files can be fetched, and the manifest. fizzy's store reads that every six hours.

If the publishing fails halfway, **Re-run failed jobs** goes on with the same files. A version that
is out can't be replaced: a fix is a new version.

Before the first release:

- The repository's settings need an environment `fizzy-release` with the maintainer as its
  reviewer, for tags `fizzy/v*`. GitHub makes a missing environment by itself, without a reviewer,
  and then nothing waits for a yes.
- After it, the store learns of the plugin by a pull request to
  [fizzyedit/plugins](https://github.com/fizzyedit/plugins), once, with the file
  `registry/kreate.json`:

  ```json
  {
    "id": "kreate",
    "name": "kreate",
    "homepage": "https://github.com/KreaturaArt/kreate",
    "manifest_url": "https://github.com/KreaturaArt/kreate/releases/download/fizzy-manifest/manifest.json"
  }
  ```

  It takes the description and the tags from the manifest, and the page that it shows from the
  repository's root: `README.md` and `ICON.png`, a copy of the plugin's own.

## A new SDK of fizzy's

fizzy loads a plugin only if both were built with the same plugin SDK, by its fingerprint. Once a
week [fizzy-kreate-sdk.yml](../.github/workflows/fizzy-kreate-sdk.yml) looks for a newer one, and
builds and tests the plugin with it. If the fingerprint moved, or something no longer works, it
opens a pull request. While that is open it looks no further: to have a later SDK instead, close
it and start the workflow by hand. It needs **Allow GitHub Actions to create and approve pull
requests** in the repository's settings.

`mise //fizzy-kreate:sdk 0.2.33` pins one by hand. The README names the SDK too, and which fizzy
has it. fizzies with the earlier SDK keep the plugin's earlier release.

[control]: https://github.com/fizzyedit/fizzy/blob/main/docs/CONTROL.md
