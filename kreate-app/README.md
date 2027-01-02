# Kreate, the app

An editor for [kreate](../README.md) stories that needs nothing else installed: open a folder, write,
and play the story beside its script. It is [fizzy](https://github.com/fizzyedit/fizzy), an editor
written in Zig, with only its files and its text, and [kreate's plugin](../fizzy-kreate/README.md)
built in. What the plugin's page says of writing and playing holds here too, but for how it is
installed.

Kreate is based on Fizzy, and is not made or endorsed by the people who make Fizzy. Whose work else
is in it stands in [licences.txt](licences.txt), and in the app behind *Licences*, on its first page.

Kreate has settings of its own, so it doesn't touch those of a fizzy on the same computer. It has no
plugin store. To have other plugins beside kreate's, take fizzy and its plugin for kreate.

## Installing it

The files are at the repository's [releases](https://github.com/KreaturaArt/kreate/releases), once
there is one:

| System | File |
|---|---|
| Windows | `kreate_windows_x86_64.exe`, or `kreate_windows_arm64.exe` for a processor of Arm's |
| macOS | `kreate_macos_arm64.pkg`, or `kreate_macos_x86_64.pkg` for a Mac with an Intel processor |
| Linux | `kreate_linux_x86_64.AppImage` or `kreate_linux_arm64.AppImage`: make it executable and start it |

Windows warns of a program it doesn't know: **More info**, then **Run anyway**. macOS refuses an
installer that isn't signed: open it once, then allow it in *System Settings > Privacy & Security*,
with **Open Anyway**. Compare the file with `checksums.txt` of the same release before you do either.

Kreate looks for a newer version of itself at the same releases, and asks before it takes one.

## Working on it

[mise](https://mise.jdx.dev) installs Zig 0.17.1, and .NET for the installers:

```sh
mise //kreate-app:run                              # the app, with a sample story
mise //kreate-app:package                          # the installer for this system
mise //kreate-app:package x86_64-macos             # for another one
```

- `build.zig` says what fizzy builds the app from. Everything about the editor is in
  `../fizzy-kreate`, and what both need goes there.
- `src/home.zig` is the page that Kreate shows while nothing is open.
- `tests/tour.sh` takes the tour of the kreatelings tutorial as a writer would, without a screen,
  through the app's control socket: `tests/tour.sh zig-out/bin/kreate`. CI runs it.
- `icons/` has the icon for Windows and macOS, in the sizes that they want, drawn like
  [ICON.png](../ICON.png).
- `licences.txt` names what is linked into the app. A new fizzy can bring something new.
- `.config/dotnet-tools.json` pins Velopack's `vpk`, which makes the installers, as fizzy has it. It
  has to fit the Velopack that is linked in.

fizzy is pinned at the release of its SDK that `../fizzy-kreate` has: the plugin is compiled against
the SDK that is in the app.

The installer for Windows can be made on Linux. Microsoft's libraries are fetched first, into a
folder that has to ignore the case of names:

```sh
cd kreate-app/zig-pkg/fizzy-0.2.0-*
mkdir .velopack-msvc-real .velopack-msvc && ciopfs .velopack-msvc-real .velopack-msvc
mise //kreate-app:fetch x86_64-windows-msvc
mise run libraries                                 # in kreate-app/
mise //kreate-app:package x86_64-windows-msvc
```
