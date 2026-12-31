# What the Godot spikes found

The plugin went another way than M0.2 and M0.4: Godot imports no file of the story, and an export
plugin puts them into the game (spec §12.5.1, decision 74). What they found holds all the same.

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
- **Nothing may outlive the library.** An object of the extension that is still alive when it is
  unloaded points into a library that is gone, and Godot crashes later, as it quits. The editor
  holds two kinds of them. It keeps an autoload's node, and calls its `_enterTree`, unless the class
  says `is_runtime = true`, as the director must. And an object whose count is let go with gdzig's
  `base.destroy()` loses Godot's half alone; the class's own `destroy` frees both.

With no switch in the project's settings, a project that has the extension has the plugin. Taking
it away means deleting the addon, and the autoload's line in `project.godot`.

## M0.4: units in an exported game

Works, for a Linux release build. The exported game walks `res://story` with
`ResourceLoader.list_directory`, two folders deep, and finds every `.krt` by its name in the
project, once and without its `.import` file. `load` of that name gives the imported unit, with all
its bytes. The source text isn't in the export. No linked story file is needed.

- **Only what the preset exports.** With *Export all resources* the story and the extension are
  there. With *Export selected scenes* neither is, as no scene names them, and the game starts
  without its extension. The preset's *include* filter `story/*,*.gdextension` brings both in, and
  still as imported units. An `EditorExportPlugin` could say when they are missing.

## M0.5: the director's shape

`SpikeDirector` is an autoload with a stub for a story. `checks/director.gd` calls it from inside
its signals, with two listeners on each signal: a game's own handler stands between them.

1. **Calls from inside a signal.** Godot sends a signal at once and runs every handler before `emit`
   returns. Where the director sends each signal as the story says it, a handler of `line` that
   calls `happen`, or one of `options` that calls `pick(0)`, runs the next part of the story in
   the middle of this one, and the listeners after it hear the answer before the question:

   ```
   first:  menu Tea, Fish · Wren: Tea it is. · end
   second: Wren: Tea it is. · end · menu Tea, Fish
   ```

   So the director holds **signals** back, not calls. A call reaches the story at once and gives its
   true result (`barked`, `queued` and so on); what the story says goes to the end of a queue;
   and only the outermost call sends the queue, one signal after the other. Every listener then
   hears the same order, and handlers may call what they like. That asks for:
   - a queue of a fixed size, and the next `step()` only once it is empty: a step's printed lines
     are the runtime's until then;
   - `pick` refused until the menu's own signal was sent. Without that, a handler of `line` picks
     from a menu that nobody has seen;
   - a limit on the signals of one call, as two handlers that answer each other never end.
2. **`host_call` is the exception** (read from the runtime, not tried here). A bound extern routine
   is called inside `step()`, and the row after it reads what it set (spec §11.1.5), so its signal
   can't wait. Its handler may set variables; an event from it is `error.EventInStep`, so the
   director keeps such an event until the step returns, and answers `queued`. The lines printed
   before the routine come first: the director sends them before it calls the routine.
3. **Actors.** `get_nodes_in_group` finds them, and the table keeps their instance IDs. A node freed
   with `queue_free` in the middle of the lines gives null for the next line
   (`is_queued_for_deletion` too, as the ID holds until the frame ends), and the box takes over.
   A box that shows lines one by one must ask again (`is_instance_valid`) when it shows one.
4. **`scene_changed` comes too late, and not at all for the first scene.** Godot sends it after the
   new level's `_ready`, and never when the game starts. The director looks for the actors when it
   is ready itself (an autoload's `_ready` comes after the first scene's nodes are in the tree, and
   before their `_ready`), at `scene_changed`, and in any call that finds another `current_scene`
   than the table's. Then `Kreate.talk` works in a level's `_ready`.
5. **Zones.** `body_entered` of an Area2D in the group `kreate_near`, a child of the actor's node,
   is connected with the actor's number bound to it, as the signal names only the body. The player's
   group and the cooldown sort out the rest: a crate gives no bark, and the player one within 200
   ms.
6. **Items by name.** A `StringName` is one address for each name, so `happen(&"fireworks")`
   compares addresses. In a release build the last of 64 names is found in some 50 ns; making the
   text of the name takes 200 ns alone. The director makes the names of the story's items once, when
   it loads.

gdzig's `Array.index` doesn't compile at this commit; `Array.get` does.

## M0.6: the script editor, the dock, global groups

Tried in the headless editor, which has all of its controls but draws nothing. How the dock looks
was not seen.

**The script editor (spike 3).** A `.krt` that the importer claims does **not** open in Godot's
script editor by a double click in the file dock, with or without `krt` in
`docks/filesystem/textfile_extensions`: Godot loads the unit and shows it in the inspector. No
method of `EditorInterface` or `ScriptEditor` opens a text, so the Kreate dock's *Open* uses an
external editor. With `krt` in that setting the script editor's own *File > Open* does open it. That
has two consequences for the plugin:

- **`load` then gives the text.** The open text takes the path in Godot's cache, so `load` of the
  `.krt` gives a `TextFile` in place of the unit, until the tab is closed. In the editor, the linker
  loads units with `CACHE_MODE_IGNORE`.
- **Saving there imports nothing.** The editor notes the new time of the file as known, so not even
  `scan_sources` imports it, only the next start of the editor. The plugin must see it by itself, at
  `filesystem_changed`, and call `reimport_files`, which works.

**The dock (spike 5).** `EditorDock` works: `title`, `default_slot` and `layout_key` are used, and
the dock appears in its slot at the upper right. `.godot/editor/editor_layout.cfg` has it by its
layout key (`dock_5="Inspector,Signals,Groups,kreate_spike"`). Moved to another slot in that file,
it was there at the next start. `add_control_to_dock` isn't needed.

**Global groups (spike 6).** One key per group, whose value is its description, empty for none.
`ProjectSettings.set_setting("global_group/Wren", "...")` and `ProjectSettings.save()` write it:

```ini
[global_group]

Wren="The gull keeper, an actor of kreate's"
```
