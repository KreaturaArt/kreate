# What the Godot spikes found

Tried with Godot 4.7.2 and gdzig `bf5f700` on Linux x86_64. macOS and Windows are untried.

## M0.1: a class in Zig

Works. A `Node` subclass with a method and a signal is registered with `createClass`, `addMethod`
and `addSignal`; GDScript creates it, calls it, and hears its signal with the typed argument.

- **The first start crashes when it ends.** When Godot 4.7.2 finds an extension in its first scan
  of a project (there is no `.godot/extension_list.cfg` yet), it crashes as it quits, with
  `--import` as with `--editor --quit`, if the extension registers a class. An extension without
  classes doesn't. The scan's results are saved by then, and every later start is fine. The cause
  is Godot's: it still writes the help of the new classes when it quits
  ([godot#111645](https://github.com/godotengine/godot/issues/111645), open), so an editor that
  stays open for some seconds is safe. The spike project's build writes the list before the
  first start. A project's own CI needs the same, or a second `--import`.

## M0.2: an import plugin in Zig

Plan A works: `SpikeUnitImporter` is a Zig class at `.level = .editor` that extends
`EditorImportPlugin`, and Godot calls its virtual methods. Plan B isn't needed.

- **The import.** Each `.krt` becomes a `SpikeUnit`, a `Resource` written in Zig, which
  `ResourceSaver` writes to `.godot/imported/` as a `.res` and `load` gives back. Its class is
  registered at the level of a scene, so that a game has it.
- **Again, when a file changes.** The next scan finds it by its time, which counts whole seconds,
  and imports that one file. Godot then loads it into the unit that is in use, so whoever holds
  a unit has the new bytes at `resources_reimported`.
- **Threads.** Godot imports 64 new files on some 20 threads, when `_canImportThreaded` says it may.
  So the compiler of a unit may use nothing global. Two faults showed only then, in one run of
  ten to twenty:
  - **gdzig keeps names without a lock.** `StringName.fromComptimeLatin1`, which every call of the
    engine goes through, keeps its name from the first use on. When threads made the first use at
    once, some read an empty name: "Failed to retrieve non-existent singleton ''", and a crash.
    The importer makes each of its calls once on the main thread, before Godot has it.
  - **Godot counts instances without a lock.** With `reloadable = true`, the editor notes every
    instance of an extension's class in a set of its own (`GDExtension::_track_instance`), and
    threads that make units break it. The spike says `reloadable = false`: the editor must be
    started again for a new build of the library, which only kreate's own developers do.

  With both, 90 runs of the check in a row had no fault.
- **Two more faults of gdzig** at this commit. `ResourceSaver.save` doesn't compile, for the
  default of its flags; the spike calls it by name (`Object.call`). `Array.setTyped` crashes for a
  type that is no class, as it passes no class name; Godot takes an untyped array.

## M0.3: the editor's plugin in Zig

Plan C works: `SpikeEditorPlugin` is a Zig class that extends `EditorPlugin`, and
`godot.raw.editorAddPlugin` hands it to Godot. There is no `plugin.gd`, no `plugin.cfg`, and nothing
to enable in the project's settings: the extension's file is all a project needs. (The project's
`addons/spikes/plugin.gd` only runs the checks.)

- **When.** `editorAddPlugin` is called from the registry's callback for the level `.editor`, which
  runs after the classes of that level are registered. At the end of the level
  `editorRemovePlugin` comes first, then the classes go.
- **What it adds.** Its `_enterTree` ran and added the import plugin of M0.2, an `EditorDock`, and
  an autoload. `addAutoloadSingleton` writes to `project.godot`, so it is called only where
  `ProjectSettings` has no such autoload yet.
- **Off and on.** Unloading the extension in the running editor takes the plugin and its dock away,
  and loading it again brings both back, without a crash. The editor's scan loads it again by
  itself for as long as its `.gdextension` file is there. Godot reloads every script on the way, and
  drops those of their functions that wait in an `await`.

With no switch in the project's settings, a project that has the extension has the plugin. Taking
it away means deleting the addon, and the autoload's line in `project.godot`.

## M0.4: units in an exported game

Works, for a Linux release build. The exported game walks `res://story` with
`ResourceLoader.list_directory`, two folders deep, and finds every `.krt` by its name in the
project, once and without its `.import` file. `load` of that name gives the imported unit, with all its
bytes. The source text isn't in the export. No linked story file is needed.

- **Only what the preset exports.** With *Export all resources* the story and the extension are
  there. With *Export selected scenes* neither is, as no scene names them, and the game starts without
  its extension. The preset's *include* filter `story/*,*.gdextension` brings both in, and still
  as imported units. An `EditorExportPlugin` could say when they are missing.
