# godot-kreate

The Godot side of kreate: the plugin of [spec §12](../design/spec.md#12-the-godot-plugin), a
GDExtension for Godot 4.7 written in Zig with [gdzig](https://github.com/gdzig/gdzig).
[docs/godot.md](../docs/godot.md) is the guide for a team that uses it, and `demo/` a small game.

[mise](https://mise.jdx.dev) installs Zig 0.17.1 and Godot 4.7.2:

```sh
mise //godot-kreate:build    # builds the addon into zig-out/addons/kreate and the projects here
mise //godot-kreate:check    # checks it in Godot, without a window
mise //godot-kreate:release  # builds the addon for every system into zig-out/release
```

A build's addon has the library of the system that it is built on. That of `release` has those of
Linux and Windows for x86_64 and arm64 and macOS's universal one, all built on any one of them.

A game has the folder `addons/kreate`, and its story in `res://story`, or where the project setting
`kreate/story` says. The next start of Godot's editor adds the autoload `Kreate`; there is no plugin
to enable. With Godot 4.7.2 that first start may crash as the editor quits
([SPIKES.md](SPIKES.md), M0.1), and every later one is fine.

The editor links the story after each save, from whatever program, and says what is wrong with it in
its output. A game that runs from the editor takes the saved story up at once and plays on. The
editor's file dock shows the story's files and its script editor opens them: the plugin adds their
endings to the editor setting `docs/filesystem/textfile_extensions`. An exported game has the story
whatever its preset exports, as one file that the plugin builds at the export.

The dock **Kreate** shows the story beside the open scene. *Cast* lists the characters and props
with their nodes, and links the node that is selected: the node gets the actor's group, and a
character without one its `actor` line. *Events* lists what each event reaches, and plays one on a
story of its own. *Problems* lists the story's errors, what the scene lacks, and what may be meant or
not, which can be dismissed. *Open* needs an external editor in Godot's editor settings, under
*Text Editor > External*, to open a file at its line.

The inspector says of a node in an actor's group whose it is and what its events reach. While a game
runs from the editor, the debugger's tab **Kreate** lists every event with the area that answered
it, and below it why others were skipped; how each run ended; and what the game was asked to do.

```gdscript
func _ready() -> void:
    Kreate.line.connect(func(line: KreateLine) -> void: print(line.character_name, ": ", line.text))
    Kreate.options.connect(func(options: Array[KreateOption]) -> void: Kreate.pick(0))
    Kreate.start("market.square")
```

A node is an actor's by a group with the actor's handle for its name (`actor "Wren"` in the
story, the group `Wren` in the scene). `Kreate.talk(node)`, `Kreate.use(node, &"herring")` and
`Kreate.happen(&"fireworks")` send the story its events; an `Area2D` or `Area3D` in the group
`kreate_near` below a character's node sends `near` when a body of the group `player` enters it.

`Kreate.get_value("coins")` and `Kreate.set_value("coins", 3)` read and set the story's variables by
the paths a script uses. An item is a `StringName`, `&"herring"`, a set an array of them. The game
does the story's extern functions and routines:

```gdscript
Kreate.bind_function("health", func() -> int: return player.health)
Kreate.bind_routine("fight")  # extern routine fight(foe: text) @wait
Kreate.host_call.connect(func(routine: String, arguments: Array, waits: bool) -> void:
    await arena.fight(arguments[0])
    Kreate.resume())
```

`Kreate.save_state()` gives the state as a `PackedByteArray` for the game's own save file, and
`Kreate.load_state(bytes)` takes it back.

The story prints in Godot's language, as `TranslationServer` has it, where the story's `l10n/` has a
catalog for it. `Kreate.set_language("de")` sets another, and `Kreate.set_language("")` follows
Godot's again.

`res://addons/kreate/dialog_box.tscn` in a scene shows all that: lines, portraits, menus, bubbles
and barks. A character's node may have a child `BubbleAnchor`, over which its lines show in a bubble, an
`AnimationPlayer` with an animation for each tone, and a child `Voice`, an audio player for its
takes, `res://voice/en/K7Q2M.ogg`. Portraits, colours and voices (audio buses) come from the story's
`cast.ziggy`. A copy of the scene and its script is a start for a box of your own. A game that acts
on a `host_call` waits until the player has read the lines before it:

```gdscript
if $KreateDialogBox.is_reading():
    await $KreateDialogBox.read_all
```

| Project setting | Unset | |
|---|---|---|
| `kreate/story` | `res://story` | the folder that holds the story |
| `kreate/player_group` | `player` | the group of the player's body |
| `kreate/bark_cooldown_ms` | `5000` | how long an actor that barked at the player stays silent |
| `kreate/talk_on_click` | `false` | a click on an actor's collision object talks to it |

- `src/`: the extension. `director.zig` is the class behind `Kreate`, and `members.zig` tells Godot
  of the classes' methods, properties and signals.
- `addon/`: the rest of the addon. Its `editor/` has the scripts of the dock, and a `.gdignore`, so
  that no export has them.
- `demo/`: the lantern fair of `samples/story` as a game, which `-- --walk-through` has play itself.
  The build puts the addon and a copy of the story into it, so change the story in `samples/`.
- `editor_checks/`: a project that checks the plugin's part in the editor and in an exported game.
  The build copies it to `zig-out/editor_checks`, as the plugin writes to the project, and to
  `zig-out/refused_checks` with a story that has an error, which isn't exported.
- `checks/`: a project whose scenes check the plugin, one for each part. Its `check.gd` writes down
  what it hears, and fails with exit code 1.
- `tools/`: what the build runs, which puts macOS's two libraries into one, and a script that looks
  at what an exported pack holds.
- `spikes/`: the spikes of milestone M0, throwaway code. What they found is in
  [SPIKES.md](SPIKES.md).
