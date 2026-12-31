# godot-kreate

The Godot side of kreate: the plugin of [spec §12](../design/spec.md#12-the-godot-plugin), a
GDExtension for Godot 4.7 written in Zig with [gdzig](https://github.com/gdzig/gdzig). It is being
built (milestone M7); so far a game can play runs with it.

[mise](https://mise.jdx.dev) installs Zig 0.17.1 and Godot 4.7.2:

```sh
mise //godot-kreate:build    # builds the addon into zig-out/addons/kreate and the projects here
mise //godot-kreate:check    # checks it in Godot, without a window
```

A game has the folder `addons/kreate`, the scene `addons/kreate/kreate.tscn` as the autoload
`Kreate`, and its story in `res://story`, or where the project setting `kreate/story` says.

```gdscript
func _ready() -> void:
    Kreate.line.connect(func(line: KreateLine) -> void: print(line.character_name, ": ", line.text))
    Kreate.options.connect(func(options: Array[KreateOption]) -> void: Kreate.pick(0))
    Kreate.start("market.square")
```

- `src/`: the extension. `director.zig` is the class behind `Kreate`, and `members.zig` tells Godot
  of the classes' methods, properties and signals.
- `addon/`: the rest of the addon.
- `checks/`: a project whose scenes check the plugin, one for each part. Its `check.gd` writes down
  what it hears, and fails with exit code 1.
- `spikes/`: the spikes of milestone M0, throwaway code. What they found is in
  [SPIKES.md](SPIKES.md).
