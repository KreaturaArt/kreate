# Releasing kreate

Everything here has one version, and comes out together: the tag `vX.Y.Z` makes one GitHub release
with Kreate (the app) for each system, the plugins for fizzy, Godot and VS Code, and the source. A
fix in one part is a new version of all. Versions are plain `X.Y.Z`, without `-rc.1` and the like:
Ziggy's build, which is part of ours, reads the newest tag and knows no others.

## The steps

1. `mise //release:version 0.2.0` writes the version into every place that has one.
2. Write what is new into [CHANGELOG.md](../CHANGELOG.md), with the day of the release:
   `## 0.2.0 (2027-01-31)`. It becomes the release's notes, and the extension's changelog.
3. `mise //release:check v0.2.0` says what is still missing.
4. Commit, push, and wait for the workflows of each part.
5. Start [release.yml](../.github/workflows/release.yml) by hand (**Run workflow**). On a branch it
   builds and tests everything that the tag will, and publishes nothing. Its artifact `release` has
   the files as they will be: install one and try it.
6. Tag that commit `v0.2.0`, and push the tag. The same workflow builds it all anew, and waits for
   a yes in the environment `release`.
7. After the yes comes the GitHub release, and a look whether everyone can fetch its files. From
   then on Kreate offers itself the update, and fizzy's store finds the plugin within six hours.
8. After a second yes the extension goes to the Visual Studio Marketplace and to Open VSX.

If something fails on the way, **Re-run failed jobs** goes on with the same files. What is out
can't be replaced: a fix is a new version.

## What is in a release

| Files | For |
|---|---|
| `kreate_windows_*.exe`, `kreate_macos_*.pkg`, `kreate_linux_*.AppImage` | Installing Kreate |
| `kreate-X.Y.Z-*-full.nupkg`, `releases.*.json` | Kreate's updates: it looks for these names in the newest release |
| `vscode-kreate.vsix` | The extension that the registries get too |
| `godot-kreate.zip` | The addon, with the libraries for every system |
| `fizzy-kreate-*` | The plugin's library for each system, which fizzy's store fetches |
| `fizzy-manifest.json` | What fizzy's store reads: every release of the plugin, and the SDK each was made with |
| `checksums.txt` | The SHA-256 of each file |

[release/](../release/) is the tool that checks a version and gathers the files. Each part is built
by its own workflow, which `release.yml` calls. The installers are made by fizzy's own packaging,
`zig build package`.

## Before the first release

In the repository's settings:

- An environment `release` with the maintainer as its reviewer, for tags `v*` only. GitHub makes a
  missing environment by itself, without a reviewer, and then nothing waits for a yes.
- An environment `macos-signing`, for tags `v*` only, and in it, to have the macOS installers
  signed and notarized, these secrets. Without them the installers are unsigned, and macOS
  refuses to open them until the user allows it ([the app's README](../kreate-app/README.md)).

  | Secret | What it is |
  |---|---|
  | `MACOS_CERT_P12_BASE64` | The certificates *Developer ID Application* and *Developer ID Installer* with their keys, exported into one `.p12`, in Base64 |
  | `MACOS_CERT_PASSWORD` | That file's password |
  | `MACOS_SIGN_APP`, `MACOS_SIGN_INSTALLER` | The two certificates' names, such as `Developer ID Application: NAME (TEAM)` |
  | `APPLE_ID`, `APPLE_APP_PASSWORD`, `APPLE_TEAM_ID` | The account that notarizes, with a password for this app alone |

  The installers for Windows are unsigned, and SmartScreen warns of them.

For VS Code's registries:

- The Visual Studio Marketplace trusts the workflow by a trusted publishing policy, so there is no
  token for it. It names this repository, the workflow `release.yml` and the environment `release`.
- Open VSX has the same, but only for an extension that it already has: the first version takes a
  token, the secret `OVSX_PAT` of the environment `release`. Once the namespace is ours and the
  workflow is registered there, delete the secret.

After the first release, fizzy's store learns of the plugin by a pull request to
[fizzyedit/plugins](https://github.com/fizzyedit/plugins), once, with the file
`registry/kreate.json`:

```json
{
  "id": "kreate",
  "name": "kreate",
  "homepage": "https://github.com/KreaturaArt/kreate",
  "manifest_url": "https://github.com/KreaturaArt/kreate/releases/latest/download/fizzy-manifest.json"
}
```

It takes the description and the tags from the manifest, and the page that it shows from the
repository's root: `README.md` and `ICON.png`, a copy of the plugin's own.
