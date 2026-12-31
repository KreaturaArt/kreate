# Round 5 draft: Screenplay+ Stage

Screenplay+ with round 4's three Godot ideas combined (A: a character names its node group;
C: typed events answered by `on` lists; B: the Kreate dock, importer, inspector and log), and
a study of how many `.krt` files a level should have. [BRIEF](BRIEF.md).

Files: [story/](story/), recommended layout (read [market.krt](story/market/market.krt)
first, then [story.krt](story/story.krt), [harbour/](story/harbour/), the
[lines.lock excerpt](story/l10n/lines.lock)); [story-alt/market/](story-alt/market/), the
same market as a file per character; [godot/](godot/); [summary.json](summary.json).

Checked by reading only: no parser, no plugin and no Godot build exist. Godot names were
checked against docs.godotengine.org (`stable` is 4.7) on 2026-11-29; gdzig against its
repository (commit 73185b5, 2026-11-21: README, `src/extension/Registry.zig`,
`src/class/vtable.zig`, `pkg/bindgen`, the vendored headers). §4.1 says what is verified.

## 1. The design in five sentences

A character names the Godot group that is its body (`actor "Wren"`), and a prop that is not a
character, such as the market gate, is declared the same way (`actor gate "MarketGate"`), so
a level scene holds nothing of kreate's but groups. The game reports what happened as typed
events (`talk`, `near`, `enter`, `use`), which the story declares, and the story answers each
with an `on` line that lists conversations in priority order (`on talk: standoff,
wren_stall`). The first area in the list that would draw a card starts; a bark plays one card
and never waits, even while a conversation does. The Kreate dock links a selected node by
giving it the group, writes the missing `actor` line for writers, and lists what has no node
and what nothing answers; the inspector explains a node, the debugger tab logs every event.
Each `.krt` imports on its own into a unit, and the story is linked from its units in memory,
in the editor and at game start, so no file's import depends on another file.

## 2. The rules

### 2.1 From Screenplay+, unchanged

Everything in [Screenplay+](../round3-drafts/screenplay-plus/DRAFT.md): characters, spoken
lines, `ask`, `with` side cards, `quality`, `this_visit`, the shape rule, `@` built-ins, the
line catalog (`l10n/`), `finish` ends a run, folders as namespaces, no line names a file.
The host's `start(path)` stays, for tests, the stand-alone reader, the dock's Try and
cutscenes; nodes never call it.

### 2.2 From A: actors

```
character wren (sharp, warm, hurt, disgusted)
    | Wren
    actor "Wren"
end character
actor gate "MarketGate"                // a prop, at folder scope: `market.gate`
```

- **A1.** `actor STRING` in a character block, after its name line, tags and notes, before
  its qualities, answers and cards. At most one. A character without it is **offstage**: the
  dialog box shows its lines, with no bubble, animation or positional voice. Cues need
  nothing new: the plugin plays the animation named `sharp` if the node has one.
- **A2.** `actor IDENT STRING` at folder scope declares a **prop**: a node the story can name
  that never speaks (a gate, a sign, a door). Its name lives in the folder's scope like an
  area's. It is not a value; only `on` lines name it.
- **A3.** The STRING is a **handle**: 1 to 64 bytes of `[A-Za-z0-9_]`, unique among all
  actors of the story, compared byte for byte, never translated. The Godot plugin reads it as
  a group name: an actor's node in a scene is the one node in that group.
- **Why one keyword for both.** Characters and props are the same link (a story name ↔ a
  scene group), so one word and one rule cover both. A's inline `on enter "MarketGate"` wrote
  the handle in every `on` line and the compiler couldn't check it; C's `kind Spot` plus a
  KreateTrigger node put a kreate class with properties into the scene. A declared prop is
  checked in every `on` line, its handle is written once, and the scene keeps only groups.

### 2.3 From C: events and answers

```
event talk(actor)                      // story.krt
event near(actor) bark
event use(actor, Goods)
on talk: standoff, wren_stall          // inside character wren: talking to Wren
on use(.herring): wren_herring         // inside character wren: a herring held out to Wren
on enter(gate): standoff, square       // folder scope: a prop
```

- **C1. Events.** `event NAME [ "(" subject [ "," subject ] ")" ] [ "bark" ]`, at folder
  scope. A subject is `actor` (the event comes from a node that is an actor) or a kind (the
  event carries one of its items); at most one of each, `actor` first. Events are declared
  like everything else, so a level may have its own (`market.bell`).
- **C2. Answers.** `on EVENT [ "(" key ")" ] ":" AREA { "," AREA }`: area paths in priority
  order, at most 16, each once. Inside a character the subject is that character, and the key
  may add an item (`.herring`) or a kind (`.Goods`: any of them). At folder scope the key names
  a prop (`(gate)`, `(gate, .roll)`) or no actor, which answers any actor without a line of its
  own (the fallback). A folder-scope `on` naming a character is an error ("write it in
  character wren"), so Wren's answers are always in Wren's block. One line per key (event,
  actor or any, item or kind or none) in the whole story.
- **C3. Dispatch.** The runtime builds the **answer pile** from the lines that match, most
  specific first (actor+item, actor+kind, any+item, any+kind), joined, duplicates dropped,
  at most 64 areas. The first area that **would draw a card** starts a run, as `start(area)`
  does: cards.md §8.3 step 1 worked out without changing anything (qualities at their
  starting values, per-visit cards fresh, `this_visit` 0). An area with nothing to draw is
  skipped: that is how the standoff steps aside once it has played, with no flag.
- **C4. Barks.** Every area in a bark event's lines is a **bark area**: no card with options,
  `with`, `ask` or a move, no routine that can move; and it appears in no non-bark line. A
  bark is one card: a new visit, one draw, its rows, done. It may play while the story idles
  or while a run waits for a pick; it never touches the current area or waiting asks.
- **C5. Busy.** A non-bark event during a run returns `busy` and is dropped; the game may send
  it again. `send` returns `started`, `barked`, `unanswered`, `busy` or `unknown_event`.
- **C6.** `@event_item()` is the item of the event that started the run or bark, `[]`
  otherwise; it is saved with the run. A built-in, so it reserves no name.
- **Dropped from A:** `on EVENT TARGET` lines in areas and the rule "one area per (event,
  target) in the story". C's lists say the same and allow several conversations per actor.

### 2.4 The events the Godot plugin sends by itself

The plugin knows four event names. A story declares those it answers, in `story.krt`; the
plugin sends no undeclared event, and checks after each link that a declared one has the
shape it sends (an error otherwise). Game code may `Kreate.send()` any declared event.

| Event | Shape | Sent when |
|---|---|---|
| `talk` | `(actor)` | the game calls `Kreate.talk(node)`; the node or one of its 16 nearest ancestors is in an actor's group. With `kreate/talk_on_click`, a click on the actor's CollisionObject2D/3D |
| `near` | `(actor) bark` | the player's body enters an Area2D/3D that is a child of a character's node and is in the plugin's group `kreate_near` |
| `enter` | `(actor)` | the player's body enters a prop that is an Area2D/3D |
| `use` | `(actor, Kind)` | the game calls `Kreate.use(node, &"herring")` from its inventory |

"The player's body" is a body in the group of `kreate/player_group`. How often an actor may
bark is `kreate/bark_cooldown_ms`, not story state. `kreate_near` is the plugin's own group,
so the scene still holds only groups.

### 2.5 From B: the editor, and what B's syntax becomes

- **Kept:** the dock, the importer, the inspector help, the debugger log (§4), and "writers
  link a node themselves": one undoable group change, plus the `actor` line if missing.
- **`public` dropped.** It kept the dock's lists short and private renames safe. Scenes now
  name no area: the game reaches conversations only through events, and the dock lists
  events, actors and answers. Qualities stay readable by path (`get_value("market.feud")`).
- **`# id:` dropped.** It kept links alive across renames. A scene now stores the handle, a
  string the writer chose, not a path, so renaming `wren` or `wren_stall` touches no scene.
  The stable IDs still useful live in `lines.lock` (§2.6), never in the source.
- **Dropped:** the KreateActor, KreateTalk, KreateTrigger and KreateWatch nodes. Their
  properties become optional conventions on the actor's node: an AnimationPlayer whose
  animations are named after cues, a Marker2D `BubbleAnchor`, an AudioStreamPlayer `Voice`.

### 2.6 New: declaration rows and moves in `lines.lock`

- `kreate lines` writes a row per character, prop and event: ID, path, kind, handle. A
  character's ID is its name line's ID (Screenplay+ already gives it one). The plugin compares
  handles with the last run's rows: "handle of market.wren changed Wren → Saffron; 1 scene
  still has Wren [Rename group]". This works after a `git pull`, not only within a session.
- **Moves.** Owners are paths, so moving a block between files of one folder changes nothing.
  An owner whose path is gone and a new owner holding at least half of its lines (by
  fingerprint) in the same run is a move: the new owner keeps the IDs, and the row says where
  they came from (the standoff, `market.square.standoff` → `market.standoff.face_off`).
  This removes C's con "moving a card to another area may lose its IDs".

### 2.7 Grammar and lookahead

```ebnf
top       = … | actor | event | answer .                   (* Screenplay+'s top, plus *)
character = "character" IDENT [ "(" IDENT { "," IDENT } ")" ] PROSE { TAG | NOTE }
            [ "actor" STRING ] { quality | answer } { card } "end" "character" .
actor     = "actor" IDENT STRING .
event     = "event" IDENT [ "(" subject [ "," subject ] ")" ] [ "bark" ] .
subject   = "actor" | IDENT .                              (* IDENT: a kind *)
answer    = "on" path [ "(" key ")" ] ":" path { "," path } .
key       = path [ "," item ] | item .                     (* path: a prop *)
item      = DOT_NAME [ DOT_NAME ] .                        (* .herring .Goods .Goods.herring *)
```

Every new choice takes k = 1: the line's keyword (`actor`, `event`, `on`, and in a character
body `actor`, `quality`, `on`, `card`, `end`); `actor` or IDENT for a subject; `(` or `:`
after the event path; IDENT (a prop) or DOT_NAME (an item) in a key; `,` to go on. The
largest k stays 2 (Screenplay+'s option name). Every new line starts with a keyword, and
a list ends at the first token that isn't `,`, so no terminator is needed (goals §4.7). The
parentheses in `on enter(gate)` are needed: `enter gate` would read as two paths. No new
token or sigil; the lexer is Screenplay+'s.

### 2.8 Limits and errors

Limits: actors 256 (characters and props), handle 64 bytes, events 256, `on` lines 2048,
areas per line 16, answer pile 64, file 1 MiB (new, TigerStyle: a limit on everything; a
cards.md rule). Compile errors, all at the link: an unknown event, prop, item or area in an
`on` line; an item of the wrong kind; a key the event's shape doesn't take; a folder-scope
`on` naming a character; two lines for one key; an area twice in a line; the bark rules; two
actors with one handle; a bad handle byte. **Not errors:** an event nothing answers, an actor
with no `on` line (Pip), a character without `actor`. No warnings (TigerStyle): the dock lists
them as information.

## 3. Keywords and goals.md

**40 keywords** (Screenplay+ 36). **Added 4:** `actor` (A), `on` (A and C, one meaning),
`event` and `bark` (C). **Removed:** none. C's subject word `character` is replaced by
`actor`, which is a keyword anyway. Cheaper: drop `bark` and check bark areas at run time
(39); drop `event` with a fixed host vocabulary as A had (38), at the cost of `on` lines the
compiler can't check without the host. None of the four is a name in the samples.

**goals.md: 2 changes for the design**, on top of Screenplay+'s 13 (they edit its changes 8
and 9, which are not yet in goals.md):

1. **Decided questions, Namespaces** (Screenplay+ change 8): "Globals (…, areas, characters)
   share the scope of the folder they are written in." → "Globals (…, areas, characters,
   props, events) share the scope of the folder they are written in."
2. **Decided questions, Namespaces** (Screenplay+ change 9): "… `with p` a side card,
   `mara:` before a text line its speaker," → "… `with p` a side card, `on e(g): a, b` the
   areas that answer event `e` from actor `g`, `mara:` before a text line its speaker,".

Optional: **Decided questions, ink features**, append "`on` lists replace a dispatcher knot."
Handles are strings the host gives meaning, so no namespace rule covers them. cards.md §2.4
("Strings exist for code: …") gains "and handles for the host (`actor "Wren"`)". **The
recommended layout needs no further change** (§7.4); "the file is the level" would (§7.3).

## 4. The engine side

### 4.1 What is verified

| Fact | Status |
|---|---|
| `EditorImportPlugin`: `_import(source_file, save_path, options, platform_variants, gen_files)`, `_get_recognized_extensions`, `_get_save_extension`, `_get_resource_type`, `_get_import_order` ("lower import orders will be called first"), `_can_import_threaded`, `append_import_external_resource` | verified, 4.7 docs |
| `EditorFileSystem`: signals `filesystem_changed`, `resources_reimported(resources)`, `resources_reimporting`, `resources_reload`, `sources_changed(exist)`; `reimport_files`, `scan`, `scan_sources`, `update_file`; "Avoid calls to reimport_files() or scan() while an import is in progress" | verified, 4.7 docs |
| `ResourceFormatLoader._load(path, original_path, use_sub_threads, cache_mode)`, `_get_dependencies`; `ResourceLoader.add_resource_format_loader`, `ResourceLoader.list_directory(directory_path)` ("original file names as visible in the editor before exporting") | verified, 4.7 docs |
| `EditorPlugin.add_dock(EditorDock)`, `add_import_plugin`, `add_inspector_plugin`, `add_debugger_plugin`, `add_autoload_singleton`, `get_undo_redo`; signals `scene_changed`, `scene_saved`, `resource_saved`; `add_control_to_dock` deprecated | verified, 4.7 docs |
| `EditorDock` (properties `title`, `default_slot`, `layout_key`): **experimental** ("may be changed or removed") | verified, 4.7 docs |
| `EditorInspectorPlugin._can_handle`, `_parse_begin`, `add_custom_control`; `EditorUndoRedoManager.create_action`, `add_do_method`, `add_undo_method`, `commit_action` | verified, 4.7 docs |
| `EditorDebuggerPlugin._has_capture`, `_capture`, `_setup_session`, `get_session`; `EditorDebuggerSession.add_session_tab`, `send_message(message, data)`; `EngineDebugger.register_message_capture` (from the page's example) | verified, 4.7 docs |
| `Node.add_to_group(group, persistent)` (persistent groups are saved in the PackedScene), `is_in_group`, `get_groups`, **no signal for group changes**; `SceneTree.get_nodes_in_group`, signals `node_added`, `node_removed`, `node_renamed`, `scene_changed` | verified, 4.7 docs |
| `SceneState.get_node_groups`, `EditorSelection.selection_changed`, the `docks/filesystem/textfile_extensions` setting, `CollisionObject2D.input_event`, `Area2D.body_entered` | round 4 (A, C), not re-checked |
| gdzig: targets Zig 0.17.1 and Godot 4.7.2; `createClass`, `addMethod`, `addProperty`, `addSignal`, `createGroup`; `CreateOptions.level` (`.scene` default, `.editor`); not a GitHub fork | verified, repo |
| gdzig: virtuals dispatch through a generated per-class `VTable` that finds `_camelCase` methods on the registered struct; bindgen reads the vendored `extension_api.json`, where `EditorImportPlugin` (api_type `editor`) has its 14 virtuals, and no filter on editor classes was found | verified by reading; **no example or test overrides an editor virtual: needs spike** |
| gdzig: `editor_add_plugin` is in the vendored `gdextension_interface.h`; no wrapper, no example; a raw dispatch table (`godot.raw`) is generated from that header | verified; **calling it raw: needs spike** |

### 4.2 Parts

| Part | Base | Holds, does | Status |
|---|---|---|---|
| `KreateUnitImporter` | EditorImportPlugin | one `.krt` → one `KreateUnit` (§4.3); threaded | API verified; Zig override needs spike |
| `KreateUnit` | Resource | the file's tokens, AST, per-file IR, declarations, references, diagnostics, as bytes | assumed |
| `KreateStory` | in memory | the linked program: units resolved into one, the actor, event and answer tables | assumed |
| `KreateDirector` | Node, autoload `Kreate` | runtime and state (static, sized at startup); actor table of ObjectIds; zone connections; `talk`, `use`, `send`, `start`, `pick`, `get_value`, `set_value`, `save_state`, `load_state`, `answering`; signals `run_started`, `line`, `bark`, `options`, `host_call`, `run_finished`, `unanswered` | gdzig scene classes verified; names assumed |
| `KreateDialogBox` | Control | optional default UI: box, bubbles, portraits | assumed |
| `KreateEditorPlugin` | EditorPlugin | adds the rest; scene index and scene check | registration needs spike (§4.5) |
| `KreateDock` | EditorDock | Cast, Events, Problems ([UI](godot/editor_ui.txt) 1–3); Link, Write answer, Try | API verified, experimental |
| `KreateInspector` | EditorInspectorPlugin | `_can_handle`: a node in a kreate group; `_parse_begin`: the read-only box ([UI](godot/editor_ui.txt) 4) | API verified |
| `KreateDebugger` | EditorDebuggerPlugin | the Debugger > Kreate tab (the log); `kreate:reload` to the game | API verified |

A level scene holds **none** of these: only groups ([market.tscn](godot/market.tscn)).

### 4.3 Import and link

- **Import unit: one file.** Every `.krt` (and `.kreate`) is imported by `KreateUnitImporter`
  into a `KreateUnit`, saved as `save_path + ".res"`. The unit is a pure function of the
  file's bytes, Zig's AstGen model: tokens, AST and per-file IR, with names left unresolved.
  So `_can_import_threaded` is true, and no import reads another file: there is no
  dependency to track and no import order (`_get_import_order`) to set. A unit with errors is
  still saved, with its diagnostics.
- **Story compile: a link, in memory.** The linker walks the story folder (the setting
  `kreate/story` names `story.krt`) with `ResourceLoader.list_directory` (explicit stack,
  depth 8, 1024 files), skips `l10n/`, loads the units and resolves names across them. The
  editor plugin links after `EditorFileSystem.resources_reimported` names a unit, and after
  `filesystem_changed` (a deleted file reimports nothing). The director links once at game
  start, in debug and exported games alike. Cross-file errors (an unknown area in an `on`
  line) are link errors; they go to the dock and the Output panel, and the last good story
  stays in use.
- **Rejected: `story.krt` compiles its folder** (round 4): its import reads files Godot
  doesn't know it depends on, a sibling's change must force `reimport_files` (which the docs
  warn against during an import), and one bad file fails the whole story's import.
- **Rejected: a `ResourceFormatLoader` compiling sources at load:** it ships sources, reports
  errors at run time, and needs a Zig override of `_load`, as unproven as `_import`.
- **Exported game:** units are imported resources, so they are exported; that
  `list_directory` and `load` find them there is what the docs say (**needs spike**).

### 4.4 Runtime flow

- **Start.** On `SceneTree.scene_changed` the director finds each actor's group
  (`get_nodes_in_group`), keeps the first node's ObjectId, and connects zones: props that are
  Area2D/3D (`enter`), `kreate_near` children of characters' nodes (`near`), filtered by the
  player group. The game's interact code calls `Kreate.talk(node)` once, generically;
  inventory calls `Kreate.use(node, &"herring")`. Dispatch (C3) starts a run or a bark.
- **Speak.** `line` carries the speaker node (null for narration, offstage or missing),
  character, cue, text and line ID. The default box puts a bubble at `BubbleAnchor`, plays the
  cue animation and `res://voice/<locale>/<line_id>.ogg` on the `Voice` child.
- **Choose.** `options` carries the titles; the box calls `Kreate.pick(i)`.
- **Act.** `host routine give(what)` and `leave_market` arrive as `host_call(routine,
  arguments)`, items as StringNames (`&"pepper"`); unbound routines run their rows. Engine
  facts reach the story as qualities the game sets (`set_value`) before it sends an event.
- **State and saves.** The director is an autoload, so state spans scenes (Pip's wave on the
  pier matters at the market). `save_state()` returns Screenplay+'s state (qualities,
  histories, visit stamps, waiting asks) plus the run's event item as a PackedByteArray for
  the game's save file; `load_state` uses Screenplay+'s patch rules. Bindings are not state:
  they are found again on each scene change. Scenes hold no story state. Renames: §8.

### 4.5 Registering the editor plugin, given what gdzig lacks

gdzig wraps no `editor_add_plugin`, and no gdzig example overrides an editor virtual. So the
plugin ships as a normal Godot addon with a GDScript shell; all logic stays in Zig.

```gdscript
# addons/kreate/plugin.gd (sketch). plugin.cfg names it; Project Settings > Plugins enables it.
@tool
extends EditorPlugin
var parts := []
func _enter_tree() -> void:
    parts = [KreateUnitImporter.new(), KreateInspector.new(), KreateDebugger.new()]
    add_import_plugin(parts[0]); add_inspector_plugin(parts[1]); add_debugger_plugin(parts[2])
    add_dock(KreateDock.new())
    add_autoload_singleton("Kreate", "res://addons/kreate/director.tscn")
```

- **Plan A (spike 1):** the classes above are Zig classes at `.level = .editor` overriding
  `_import`, `_can_handle`, `_capture` as gdzig's example overrides `_enterTree`.
- **Plan B (if spike 1 fails):** those three are GDScript too, 20 to 40 lines each, forwarding
  to plain methods of a Zig `KreateTools` class (`build_unit(bytes)`, `link(root)`,
  `describe(node)`), which needs only `createClass` and `addMethod`, shown in gdzig's example.
- **Plan C (spike 2):** register the plugin from Zig through `editor_add_plugin` in gdzig's
  raw dispatch table, dropping `plugin.gd`.

### 4.6 Spikes

*Done since: [SPIKES.md](../../../godot-kreate/SPIKES.md) has what they found. Plan C won.*

(1) A Zig class extending EditorImportPlugin whose `_import` Godot calls (plan A or B).
(2) `editor_add_plugin` through `godot.raw` (plan C). (3) Whether a `.krt` an importer claims
still opens in Godot's script editor (`krt` in `docs/filesystem/textfile_extensions`); if not,
[Open in script] opens the external editor. (4) `list_directory` and remapped units in an
export. (5) `EditorDock`, experimental; fallback `add_control_to_dock`, deprecated. (6) The
`[global_group]` format, for an optional [Add to Global Groups] button.

## 5. Who does what

**Writer** (never programmed; works in the `.krt` files, the Kreate dock and F6):

1. In `market/market.krt`, write `character wren … end character`, her area `wren_stall`,
   and in the character `on talk: wren_stall`. Save. Godot reimports; **Kreate dock >
   Events** shows `talk market.wren wren_stall — no node`.
2. **FileSystem dock:** double-click `levels/market.tscn`; click Wren's sprite in the
   **Scene dock** or the **2D viewport**.
3. **Kreate dock > Cast > [Link selected node as ▾] Wren.** Without an `actor` line the button
   reads "Add `actor "Wren"` to market.krt:139 and link": it writes that line and sets the
   group (Ctrl+Z undoes the group). Ctrl+S.
4. **Events > [Try]** plays `talk(market.wren)` on a copy of the state; or F6 and click Wren.
   **Debugger > Kreate** shows what answered and why the others didn't.
5. A beat that should cut in (the standoff): write its area and put it first in each
   character's `on talk` line (or **Events > [Write answer…]**).

**Level designer** (works in the scene; never opens a `.krt`):

1. Instance `actors/npc.tscn`, place it, name it anything (`SpiceSeller`).
2. **Node dock > Groups:** add `Wren`, or **Kreate dock > Cast > Link** (story handles only).
3. The entrance: an **Area2D** with a **CollisionShape2D** in group `MarketGate`. Oskar's
   barks: an Area2D child of his node in group `kreate_near`.
4. Save; read **Kreate dock > Problems** and the **Inspector** box on each linked node.

**Programmer, once:** enable the plugin (**Project Settings > Plugins**), set `kreate/story`
and `kreate/player_group`, call `Kreate.talk(node)` from the interact code and
`Kreate.use(node, item)` from the inventory, connect `host_call` for `give` and
`leave_market`; a custom dialog box is optional.

## 6. The market

[story/market/market.krt](story/market/market.krt): one level file, 296 lines, 160 of them
code; text from Screenplay+. Behaviour changes, from C, because the player walks in a Godot
level and talks to the merchants where they stand: (1) no signposts, "Back to the square" is
`finish`; (2) the standoff is the area `standoff` (card `face_off`), reached from the gate and
from talking to Wren or Oskar, and ends with `finish` (its lines keep their IDs, §2.6);
(3) "Look around" joins `around`, "Leave the market" calls `leave_market()`, purchases call
`give(...)`; (4) new: Oskar's barks (`oskar_calls`, 3 lines) and Wren's answer to a herring
(`wren_herring`, 1 line), to show `near` and `use` with an item key.

The harbour: Mara gains `actor "Mara"` and `on talk: talk_mara`; Pip gains `actor "Pip"` and
moves to his own file `harbour/pip.krt`, because he speaks in two levels.

## 7. How many files a level should have

### 7.1 The layouts

```
1 file per character      2 one level file           3 the file is the level   4 level file + splits
story/                    story/                     story/                    story/
  story.krt                 story.krt                  story.krt                 story.krt
  market/                   market/                    harbour.krt               harbour/
    square.krt                market.krt               market.krt                  harbour.krt
    wren.krt                harbour/                                               pip.krt
    oskar.krt                 harbour.krt                                        market/
    hilde.krt                                                                      market.krt
```

Layout 4 is layout 2 with a written rule: start with one level file named after its folder;
move a character block (with its areas and formulas) into `<level>/<name>.krt` when it passes
about 200 lines, speaks in several levels, or gets a writer of its own. Layouts 1, 2 and 4
are one rule set (a folder is a namespace); only the convention differs. Layout 3 changes the
rules: a file is a namespace too, named after the file, as Zig's file is a struct.

**Godot is the same in every layout.** It imports per file, every file is its own unit, and
the story is a link of all units (§4.3), so the layout never changes what is imported, in
what order, or what depends on what; only a unit's size, the files the dock writes, and what
a file name means.

### 7.2 Implications

| Aspect | 1 file per character | 2 one level file | 3 file is the level | 4 level file + splits (recommended) |
|---|---|---|---|---|
| Import unit | one small file (30–100 lines) | one level file (300 lines here) | as 2 | the level file, plus split files |
| Story compile | link of all units | same | same; the linker takes a namespace from the file stem | same as 1 |
| Scene ↔ file | one scene, several files: dock maps `market.tscn` to the folder `market/` | one to one, `market.tscn` ↔ `market/market.krt` | one to one, `market.tscn` ↔ `market.krt` | one to one by default; splits are listed under the level |
| What a scene needs to load | nothing: the story is the autoload's | same | same | same |
| Hot reload scope | the edited character's file, then the link | the whole level file, then the link | as 2 | as 2, or the split file |
| Hot reload speed | estimate: well under 1 ms AstGen; Godot's import overhead dominates (tens of ms) | same order: line-independent lexing makes 300 lines trivial | same | same |
| What a running game keeps | all state, the current area, waiting asks whose option and n-th `ask` still match | same | same | same |
| Where Link writes `actor` | the character's file | the level file | the level file | the file that holds the block |
| Where "New character" writes | a new file `market/<name>.krt` | appended to the level file | appended to the level file | the level file |
| Props, shared state, the standoff | `square.krt`, a judgement call | the level file | the level file | the level file |
| Cross-level references | `harbour.pip.at_market`, `coins` work | same | same text, but a renamed file renames the path | same as 1 |
| Merge conflicts | rare: writers own files | more: two writers share a file; appends at the end collide | as 2 | as 2 until a split; split when a second writer comes |
| Navigation | the level is spread over files; the folder is the outline | one file; outline and folding by declaration (`end` closers) | as 2 | as 2 |
| Search, blame, review | per file; a diff lacks the level's context | one file shows the level; blame per line as always | as 2 | as 2 |
| File length | small | a level of 20 characters may reach 3000 lines; no cards.md limit bites; new limit 1 MiB per file | as 2, and it can't be split | split before it gets long |
| Moving a character | between files of the folder: nothing changes | — (one file) | to another file = another namespace: paths change | between level file and split file: nothing changes |
| Line IDs | owners are paths: kept | kept | moves between files change owners: the lock's move rule (§2.6) must catch them | kept |
| Voice scripts per character | generated from the catalog in every layout | same | same | same |
| Saved games | keyed by path: unaffected by files | same | renaming `market.krt` loses that level's saved state | same as 1 |
| goals.md | none beyond Screenplay+ | none | 2 changes to Screenplay+'s proposals (§7.3) | none |

### 7.3 Layout 3, the file is the level

Zig makes each file a struct, reached with `@import`, so this layout is the Zig-like one, and
it maps one scene to one file with no folder at all. But kreate has no `@import` and no
`pub`: in Zig a file can be split behind a re-exporting `pub const`, in kreate it can't. So a
level must stay one file forever, or every path into it changes when it splits; renaming the
file in Godot's FileSystem dock renames the namespace, breaks every outside path at the next
link and orphans saved state keyed by those paths. It needs these goals.md changes (each
against Screenplay+'s proposed text):

1. **Decided questions, Namespaces** (Screenplay+ change 8): "… share the scope of the folder
   they are written in. A story is one file or a folder; each subfolder is a namespace
   (`market.square`), and no line names another file." → "… share the scope of the file they
   are written in. A story is one file or a folder with `story.krt`, whose declarations are
   the root; every other file is a namespace named after it (`market.krt` is `market`), and
   so is every subfolder (`levels/market.krt` is `levels.market`). No line names a file, but
   a file's name is the first step of its paths."
2. **Departures from Zig** (Screenplay+ change 11): "A file is a struct, reached with
   `@import` | A folder is a namespace; nothing is imported | Writers split and move files
   freely; no line names a file" → "A file is a struct, reached with `@import` | A file is a
   namespace, as in Zig, and so is a folder; nothing is imported | Every path is visible
   everywhere without an import line".

Today's goals.md ("share the file's scope") reads closer to layout 3 than Screenplay+'s
change 8 does; what layout 3 gives up is what change 8 bought: files that split and move
freely.

### 7.4 Recommendation

**Layout 4: a level folder with one level file named after it, and a character split into
its own file when it grows, travels or gets its own writer.** It keeps Screenplay+'s rules
and needs no goals.md change; it gives the scene ↔ file mapping that writers and the dock
want (`market.tscn` ↔ `market/market.krt`); a level's cross-character beats (the quarrel,
the standoff, the `on` lists that rank them) read in one place; and a split later changes no
name, no line ID, no group and no saved game. The Godot side is the same for every layout,
because each file is its own import unit and the story is linked in memory. I would change to
layout 1 if two or more writers usually work on one level at the same time, or if writers'
editors give no outline or folding for `.krt`; to layout 3 only if kreate gains a way to
re-export names (Zig's `pub const x = @import(…)`), which would make a file split cheap.

## 8. Safety and hot reload

Moments: **writing** (language server), **import** (one unit), **link** (editor, after each
import), **editor** (scene check, live or on save), **scene load**, **run time**, **export**.

| Change | Detected | Shown |
|---|---|---|
| Designer renames or moves Wren's node | nothing breaks: the link is the group | Inspector still says "This node is Wren" |
| Designer deletes Wren's node, or removes its group | editor at once (`node_removed`); a removed group on save or selection change (Node has no group signal) | Problems row, Cast ✘; at run time her lines show in the box with no bubble |
| Designer duplicates the node (Ctrl+D copies groups) | editor at once (`node_added`) | Problems "2 nodes are in group Wren" [Select both]; at run time the first in tree order, `push_error` once |
| Designer types group `Marketgate`; the gate is no Area2D | editor on save; link (scene index) | Problems "no line names Marketgate; did you mean MarketGate?" [Rename]; "gate must be an Area2D/3D to send enter" |
| Scene renamed or moved | nothing: no line names a scene | the dock matches the level by actors, not by name |
| Writer renames character `wren` | link: its spoken lines and paths | errors at each line; scenes unaffected (the handle is unchanged); lock keeps the ID |
| Writer changes a handle | link, against `lines.lock` | Problems "handle Wren → Saffron; 1 scene still has Wren" [Rename group in market.tscn] (undoable) |
| Writer deletes a character or prop | link: its uses fail; its group is unclaimed | errors at each use; Problems "node Pip is in group Pip, which no line names" [Remove group] |
| Writer renames or deletes an area | link: the `on` lines naming it | error at the `on` line; scenes untouched; saved games follow Screenplay+'s load rules |
| Unknown event, prop or item in an `on` line; two lines for one key | link | error with file:line:col, both places for a duplicate |
| A bark area gets an option or a move | link | error at that line |
| Something the scene can send has no answer (Pip's `talk`) | link | Events tab "nothing answers" (information) [Write answer…] |
| An answer pile with nothing to draw; a non-bark event during a run | run time | `unanswered` or `busy`; Debugger > Kreate says why each area was skipped |
| Moving a character between files of one folder | never: no line names a file | — |
| Moving a character to another level | link: bare names from its old level | errors at each; the lock's move rule keeps the IDs |
| Syntax error in one file | import: the unit's diagnostics | Problems and Output with file:line:col; the last good story stays in use, in the editor and in a running game |
| Game code sends an undeclared event | run time | `unknown_event`, `push_error` once |
| A cue with no animation; a missing voice clip | editor (Inspector box); export (`--strict`) | ✘ next to the cue; a report of line IDs |
| Wren's node freed mid-conversation | run time | ObjectId resolves to null; lines fall back to the box |

**Hot reload.** A writer saves `market.krt` in Godot's script editor or outside. Godot
rescans on focus (or the plugin calls `scan_sources()` once a second, never during an import),
reimports that one unit, emits `resources_reimported`; the plugin relinks in memory,
refreshes the dock, the inspector box and the open scene's check. If a game runs from the
editor, `KreateDebugger` sends `kreate:reload` with the linked bytes to each session; the
director (`EngineDebugger.register_message_capture("kreate", …)`) swaps between steps: save
state, load the story, load the state with Screenplay+'s patch rules, find the actors again.
The game keeps every quality and history, its current area if it still exists, and each
waiting `ask` whose option and n-th `ask` still name the same card; a shown line stays, the
next step uses the new text, the next event the new `on` lists. A failed link keeps the old
story running. Exported games don't reload.

## 9. Pros, cons, unsure

Pros:

1. Scenes hold only groups: no kreate class, property, path or ID. Renaming or moving nodes,
   scenes, areas, cards and files unlinks nothing; only a handle can go stale, and the lock
   tells when it did.
2. Wren's block says who she is (`actor`) and what she answers, in order. Writers link an
   NPC themselves: one line and one click, and the dock writes the line.
3. Cross-character beats rank themselves and step aside when used up, by the pile rule that
   exists; barks fit the card model and never disturb a waiting question.
4. Static checks: the link knows every event, actor, answer and speaker, so the dock finds
   missing nodes, Ctrl+D copies, case typos and unanswered events before anyone plays.
5. The import is Zig-like: one file, one unit, no dependencies; the story is a link, so no
   import order, no forced reimports, and the file layout is free.

Cons:

1. 40 keywords, and two concepts to learn: the answer pile and bark areas.
2. Popular characters' `on` lines collect edits from every beat that cuts in.
3. Groups copy easily (Ctrl+D) and Godot reports no group edits, so some problems show only
   on save or selection change.
4. Young ground: `EditorDock` is experimental, gdzig has no editor plugin registration and
   no proven editor virtual overrides, so a GDScript shell is likely.
5. Designers pick no conversation; what plays is read in the dock, the inspector or Try.
6. With one level file, two writers on one level share a file until someone splits it.

Unsure:

1. `actor` for props, or a word of its own (`prop`, 41 keywords); "actor gate" reads oddly.
2. Built-in events declared by the story (my choice: the compiler and the stand-alone reader
   know them) or by the plugin.
3. The `kreate_near` group as the near zone, against a radius setting per actor.
4. Busy events dropped (my choice) or queued (4, replayed after `finish`).
5. Acting on a node (`walk_to(wren, …)`) needs B's "a character is a value"; deferred.
6. Whether saves should key qualities by lock ID, so a renamed character keeps its state.
7. The move rule's threshold (half the lines) is a guess; a one-line owner can't be told
   from a new one.
8. Whether an imported `.krt` can still be edited in Godot's script editor (spike 3); the link
   cost at game start is an estimate.
