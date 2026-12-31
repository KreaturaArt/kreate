# What the Godot spikes found

Tried with Godot 4.7.2 and gdzig `bf5f700` on Linux x86_64. macOS and Windows are untried.

## M0.1: a class in Zig

Works. A `Node` subclass with a method and a signal is registered with `createClass`, `addMethod`
and `addSignal`; GDScript creates it, calls it, and hears its signal with the typed argument.

- **The first start crashes when it ends.** When Godot 4.7.2 finds an extension in its first scan
  of a project (there is no `.godot/extension_list.cfg` yet), it crashes as it quits, with
  `--import` as with `--editor --quit`, if the extension registers a class. An extension without
  classes doesn't. The scan's results are saved by then, and every later start is fine. The spike
  project's build writes the list before the first start. A project's own CI needs the same, or
  a second `--import`.
