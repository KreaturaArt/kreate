# kreate in Godot

How a team makes a level that talks: what the writer, the level designer and the programmer each do,
and where they meet. The demo in [godot-kreate/demo](../godot-kreate/demo) is the lantern fair of
[samples/story](../samples/story/fair/fair.krt) as a small game, and every example here is from it.
[concepts.md](concepts.md) follows one evening in it, and the reference is [spec
§12](../design/spec.md#12-the-godot-plugin).

## Set up, once

The plugin is for Godot 4.7. Until there are releases, build it from the repository, where
[mise](https://mise.jdx.dev) installs Zig and Godot:

```sh
mise //godot-kreate:build
```

1. Copy `godot-kreate/zig-out/addons/kreate` to `addons/kreate` in the project. That build has the
   library for the machine it ran on.
2. Put the story into `res://story`, or set `kreate/story` to its folder in the project's settings.
3. Start Godot's editor. It adds the autoload `Kreate`, and there is nothing to enable. If the
   editor crashes as it quits this one time, that is a fault of Godot 4.7.2, and the next start is
   fine.

To try the demo, run `mise //godot-kreate:demo`, or open `godot-kreate/demo` in the editor after the
build, which puts the addon and the story there.

A scene is a **level** when its file is named as a folder of the story: `fair.tscn` is the level
`fair/`. It is told apart by nothing else.

## The writer

The story is a folder of text files. Write them in any editor
([editors](../README.md#editor-support) has the ones that know kreate), or in Godot's own script
editor. Every save, from any program, links the story again: its errors are in Godot's output and in
the dock **Kreate** under *Problems*. A game that runs from the editor takes the saved story up and
plays on, in the middle of a conversation.

A character needs a name, a place to talk, and a handle for the scene:

```krt
character ada
    | Ada
    actor "Ada"
    on talk: quarrel or ada_gate
end character
```

- **Link her to the scene.** Open the level, select her node, select `fair.ada` in the dock under
  *Cast* and press *Link selected node*. It puts the node into the group `Ada`. Without the `actor`
  line it writes one, named after the node. Undo takes both back.
- **Try it.** *Events* lists what each event reaches. *Try* plays one on a story of its own, from
  its start: type a number to pick an option, `help` for the rest. The game's state isn't touched.
- **See what is left.** *Problems* lists, besides errors, what may be meant or not: an event that
  nothing answers, a menu that can trap the player. *Dismiss* the ones that are meant.
- **Ask why.** While the game runs, *Debugger > Kreate* lists every event, which area answered it,
  and which `needs` line kept the others from it.

## The level designer

A level needs no kreate node, only Godot's **groups** and a few names of child nodes.

| The node | Is in the group | So that |
|---|---|---|
| a character's body | its handle, `Ada` | the player can talk to her, and lines show at her |
| an `Area2D` or `Area3D` below that body | `kreate_near` | she notices the player who comes near |
| a prop: a sign, a chest | its handle, `NoticeBoard` | the player can use things on it |
| a prop that is an `Area2D` or `Area3D` | its handle, `FairGate` | the story hears when the player enters it |
| the player's body | `player` | zones and gates notice it |

The dock's *Cast* shows the handles there are, and what is linked. The inspector says on a linked
node whose it is and what its events reach. *Problems* shows who is missing in the open scene, a
zone that is nobody's, and a tone that no animation is named after.

All of these children of a character's body are optional:

| Child | For |
|---|---|
| `BubbleAnchor`, a `Marker2D` or `Marker3D` | its lines show in a bubble there, instead of in the box |
| an `AnimationPlayer` | plays the animation named after a line's tone: `ada: (stern) \| …` plays `stern` |
| `Voice`, an audio player of any kind | plays the take of the line, `res://voice/en/K7Q2M.ogg` |

Nodes may come and go while the game plays. A character may have several, such as three of one
enemy: the one that an event is about speaks its own lines.

## The programmer

Everything goes through the autoload `Kreate`: the game sends events and hears signals.

```gdscript
# The player talks to whoever stands nearest.
Kreate.talk(node)
# The player holds something out.
Kreate.use(node, &"lantern")
# The game's clock strikes.
Kreate.happen(&"fireworks")
```

A call never interrupts a conversation: a bark comes at once, and anything else waits until the run
is over. It returns what came of it, `KreateDirector.STARTED`, `BARKED`, `QUEUED` and so on, and the
signal `unanswered` says when nothing did.

**Showing it.** Put `res://addons/kreate/dialog_box.tscn` into the scene: lines, menus, bubbles,
barks, portraits and voices work. For a box of your own, copy that scene and its script, or connect
`line`, `bark`, `options` and `run_finished` yourself and call `Kreate.pick(index)`. Hold the player
for as long as the story talks:

```gdscript
player.held = Kreate.is_running() or box.is_reading()
```

**What the story asks of the game.** The fair's story has `extern routine give(what)`. Once the game
binds it, each use comes as a signal, and the story goes on with the row after it:

```gdscript
func _ready() -> void:
    Kreate.bind_routine("give")
    Kreate.host_call.connect(_on_host_call)

func _on_host_call(routine: String, arguments: Array, _waits: bool) -> void:
    if routine == "give":
        bag.append(arguments[0])
        Kreate.set_value("carrying", bag)
```

A routine that is declared with `@wait` comes with `waits` set: the story stands still until the
game calls `Kreate.resume()`, after a fight, say. The lines before the call may still wait to be
read then: `if box.is_reading(): await box.read_all`. An `extern function` is asked for a value:
`Kreate.bind_function("health", func() -> int: return player.health)`.

**Saving.** `Kreate.save_state()` gives bytes for the game's own save file, and
`Kreate.load_state(bytes)` takes them back, also into a story that has changed since.

**Languages.** The story follows Godot's language where it has a catalog for it
([translation.md](translation.md)). Godot takes every CSV file for a translation of its own: put an
empty file `.gdignore` into `l10n/voice` if you keep the voice lists in the project.

**Exporting.** Export as always. The plugin builds the story at each export, as
`kreate build --strict` does, and puts one file into the game, `story.kreate.bin`: the story, its
translations and its cast. It does so whatever the preset exports. The story's own files stay out,
and so does the editor's part of the addon; pictures and sounds that you keep in the story's folder
are exported as any others. A story that a strict build refuses isn't exported: the export fails,
and its log says why. Godot has no such failure for a pack alone (`--export-pack`): that ends with a
warning and the exit code 0, but there is no pack.

## Checking a level without playing it

The demo plays itself, by the keys and the mouse that a player has, and compares what it hears
([walk_through.gd](../godot-kreate/demo/walk_through.gd)):

```sh
godot --headless --path godot-kreate/demo -- --walk-through
```

`mise //godot-kreate:check` runs that and the plugin's own checks, and exports the demo and plays it
once more; CI does the same. For the story alone, `kreate test` is quicker: a story test plays
events and picks without a game ([spec §11.2](../design/spec.md)), and `kreate test --cover` names the
options and cues that no story test reaches.
