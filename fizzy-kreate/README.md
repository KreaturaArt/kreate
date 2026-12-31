# fizzy-kreate

A plugin for [fizzy](https://github.com/fizzyedit/fizzy), an editor written in Zig, with which a
writer works on a [kreate](../README.md) story. It is at its beginning. So far it has:

- **Colours** for scripts (`.krt`, `.kreate`), by the same grammar as in
  [the other editors](../editors/README.md), for fizzy's dark and light themes.
- **What the [language server](../design/spec.md#115-the-language-server) knows**, in scripts and in the story's
  Ziggy files: completion with docs while you type, what a name means under the pointer, the way to
  its declaration (Ctrl or Cmd and a click), and *Format Document*. It is built into the plugin and
  needs no `kreate` command. In a Ziggy file only completion and formatting work so far, as fizzy
  points at nothing in a file that has no colours.

Planned are a list of the story's problems, and the story played beside its text.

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
- `src/highlight.zig` has the colours, one table for dark themes and one for light ones.
- `src/language.zig` has the calls of fizzy's text editor, which come in every frame and don't wait.
- `src/service.zig` is kreate behind them, an object of its own, as only that can be compiled with
  safety checks in a plugin that has none. `src/boundary.zig` is what the two know of each other.
- `src/service/desk.zig` is where they leave their questions and answers, `src/service/clerk.zig`
  the thread that has the language server answer them.

fizzy answers commands on a socket ([its CONTROL.md][control]), also when it runs without a screen
(`SDL_VIDEO_DRIVER=offscreen`), so what the plugin does can be tried by a script.

[control]: https://github.com/fizzyedit/fizzy/blob/main/docs/CONTROL.md
