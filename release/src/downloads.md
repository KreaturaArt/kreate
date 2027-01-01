## Which file

- **To write stories**, and nothing else installed: Kreate, the app. On Windows
  `kreate_windows_x86_64.exe`; on a Mac `kreate_macos_arm64.pkg`, or `kreate_macos_x86_64.pkg` if it
  has an Intel processor; on Linux `kreate_linux_x86_64.AppImage`. An installer that isn't signed
  needs [a yes of yours](https://github.com/KreaturaArt/kreate/blob/main/kreate-app/README.md#installing-it)
  first.
- **In VS Code**: install *kreate* from its marketplace, or this `vscode-kreate.vsix`.
- **In Godot**: unpack `godot-kreate.zip` into the game's folder. It has the libraries for Windows,
  macOS and Linux.
- **In fizzy**: install *kreate* from its plugin store, which takes its `fizzy-kreate-…` from here.

The `.nupkg` and `.json` files are what Kreate fetches to update itself. `checksums.txt` has the
SHA-256 of every file.
