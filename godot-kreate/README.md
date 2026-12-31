# godot-kreate

The Godot side of kreate. So far it holds the spikes of milestone M0: a GDExtension written in Zig
with [gdzig](https://github.com/gdzig/gdzig), and a Godot project that loads it. The spikes are
throwaway code; what they found is in [SPIKES.md](SPIKES.md).

[mise](https://mise.jdx.dev) installs Zig 0.17.1 and Godot 4.7.2:

```sh
mise //godot-kreate:spike-headless   # runs the project's checks, without a window
mise //godot-kreate:editor           # opens the project in the editor
```

- `spikes/src/`: the extension, one file per class.
- `spikes/project/`: the project. `checks/` holds a script per step, which prints what it saw and
  fails with exit code 1.
