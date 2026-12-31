# kreate for Visual Studio Code

[kreate](https://github.com/KreaturaArt/kreate) is a dialogue language for games. Writers keep a
story as plain text files, and a game plays it. This extension gives those files colours and a
language server. The server is built in: there is nothing else to install.

![A story of kreate's beside its syntax tree](https://raw.githubusercontent.com/KreaturaArt/kreate/main/docs/kreate-editor-tree.png)

## What it does

In scripts (`.krt`, `.kreate`) and in the story's data (`.ziggy`, `.ziggy-schema`):

- **Errors as you type**, for the whole story and not only the open file.
- **Completion** of cues, areas, characters, variables, functions and the keys of data.
- **Hover** shows what a name is and what the story says about it.
- **Go to Definition** and **Find All References**, from scripts into data and back.
- **Rename** changes a name everywhere, and says what else is to do, such as in the game.
- **Quick fixes**, such as for a name with a typo.
- **Symbols** of a file and of the story.
- **Formatting** as `kreate fmt` does it, when you save.

## Open the story's folder

Open the folder that has the story in it (**File: Open Folder**), or one above it. The server sees
only the folders that are open. A single file that you open without its folder gets its syntax
errors and formatting, but nothing is known of the rest of its story.

A folder that you add or remove restarts the server, which takes a moment.

## In the browser

The extension also runs in VS Code in the browser, with the built-in server. For that the page must be
cross-origin isolated: on vscode.dev, add `?vscode-coi=` to the address. Without it, files have
their colours and nothing more.

## Settings

| Setting | What it is for |
|---|---|
| `kreate.server.path` | A `kreate` command to run as the language server in place of the built-in one. Use it for a story that is too large: the built-in server has 512 MiB for a story, and says so when that isn't enough. |
| `kreate.trace.server` | How much the output channel **kreate** shows of the messages between VS Code and the server, once its log level is Trace (**Developer: Set Log Level**). |

Formatting when you save is on for these files. To turn it off, for example for scripts:

```json
"[kreate]": { "editor.formatOnSave": false }
```

**kreate: Restart Language Server** in the Command Palette starts the server anew.

## Beside the Ziggy extension

kreate's data files are [Ziggy](https://ziggy-lang.io) files, and this extension serves any Ziggy
file, with Ziggy's own code. With the Ziggy extension beside it, a Ziggy file has two servers: each
error and each hover shows twice. So disable the Ziggy extension in a story's workspace.

## More

- [How to write a story](https://github.com/KreaturaArt/kreate#a-taste-of-kreate)
- [Other editors](https://github.com/KreaturaArt/kreate/tree/main/editors)
- [Report a problem](https://github.com/KreaturaArt/kreate/issues)
