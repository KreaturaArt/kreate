# fizzy-kreate

A plugin for [fizzy](https://github.com/fizzyedit/fizzy), an editor written in Zig, with which a
writer works on a [kreate](../README.md) story. It is at its beginning. So far it has:

- **Colours** for scripts (`.krt`, `.kreate`), by the same grammar as in
  [the other editors](../editors/README.md), for fizzy's dark and light themes.

Planned are the language server's answers, a list of the story's problems, and the story played
beside its text.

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

## Working on it

```sh
mise //fizzy-kreate:ci        # format, lint, tests, and a build
mise //fizzy-kreate:targets   # the plugin for Linux, macOS and Windows
```

- `plugin.zig` is what the plugin registers with fizzy.
- `src/highlight.zig` has the colours, one table for dark themes and one for light ones.

fizzy answers commands on a socket ([its CONTROL.md][control]), also when it runs without a screen
(`SDL_VIDEO_DRIVER=offscreen`), so what the plugin does can be tried by a script.

[control]: https://github.com/fizzyedit/fizzy/blob/main/docs/CONTROL.md
