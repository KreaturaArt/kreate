# Round 4, idea A: the script names the node

Files: [market/](market/) (read [square.krt](market/square.krt), then [wren.krt](market/wren.krt)),
[harbour/](harbour/) (Pip's and Mara's `actor` lines), [story.krt](story.krt) (comment only),
[godot/](godot/) (`market.tscn`, `project.godot`, `editor_ui.txt`, `plugin_sketch.zig`).

Everything here was checked by reading only. No parser exists, and nothing was built or run in
Godot. Godot names were checked against docs.godotengine.org (`stable` is 4.7) on 2026-11-29;
gdzig against its repository (README, `example/`, `src/extension/Registry.zig`). Anything
unverified is marked **(unsure)**.

## 1. The idea

Each character says in its own file which node group is its body in a scene
(`actor "Wren"`), and each conversation says what starts it (`on talk wren`,
`on enter "MarketGate"`). When a scene loads, the plugin finds those groups and connects them;
in the editor it checks every open scene against the story and lists what's missing. A level
designer only ticks a group on a node, so no scene names a story path, and renaming or moving
a node, a scene, an area or a card breaks nothing.

## 2. Screenplay+ adjustments

### 2.1 `actor`: a character's node

```
character wren (sharp, warm, hurt, disgusted)
    | Wren
    actor "Wren"
```

- `actor STRING` sits in a character block after the name line and its tags and notes, before
  its qualities. A character has at most one. Its STRING is a **handle**.
- A handle is 1 to 64 bytes of `[A-Za-z0-9_]` (no `%`, `/`, `:`, which mean something in a
  NodePath; anything else is a compile error), unique in the story, compared byte for byte,
  and never translated: it isn't a text line, so no catalog sees it.
- The host gives it meaning. For the Godot plugin it is a **group name**: the character's node
  in a scene is the one node in that group.
- A character without `actor` is **offstage**: dialog box with name and portrait, but no
  bubble, node animation or positional voice.
- A spoken line `wren: (sharp) | …` needs nothing new: speaker → character → handle → node.

### 2.2 `on`: what starts a conversation

```
area wren_stall
    on talk wren

area square
    on enter "MarketGate"
```

- `on EVENT TARGET` lines open an area, before its `quality` lines; at most 8.
- EVENT is an identifier from the host's **event vocabulary**, not a keyword. The Godot plugin
  knows `talk` (the game calls `Kreate.talk(node)` when the player interacts with a node) and
  `enter` (the player's body enters an Area2D or Area3D). The compiler records the word; the
  host rejects a word it doesn't know (§6).
- TARGET is either a path to a character with an `actor` line (`wren`, `harbour.pip`) or a
  handle in quotes for a node that isn't a character (`"MarketGate"`, a sign, a door). A
  quoted handle that is some character's actor handle is an error: write the character.
- An (EVENT, TARGET) pair starts at most one area in the whole story, or it's a compile error.
  So clicking Wren always means `wren_stall`. Variants (by level or by time of day) branch
  inside that area's pile (§8, con 2).
- A start begins a run in the area, like the host's `start(path)`. It does nothing while a run
  is active, or when `peek(path)` finds no playable card (the area isn't entered rather than
  running out). The host's `start(path, settings)` stays, for code that starts runs itself.
- Limits: 1024 starts per story, 8 per area, 256 actors (the character limit), 64-byte
  handles.

### 2.3 Host interface (cards.md §10)

The compiled story adds a **binding table**: per character its path, handle or none, cues and
the `actor` line's source span; per start its event word, target (character path or handle),
area path and source span. The host reads it before the first run, and every diagnostic quotes
the source line, as cards.md §10 requires.

### 2.4 Grammar and lookahead

```ebnf
character = "character" IDENT [ "(" IDENT { "," IDENT } ")" ] PROSE { TAG | NOTE }
            [ actor ] { quality } { card } "end" "character" .
actor     = "actor" STRING .
area      = "area" IDENT [ "shuffle" ] { start } { quality } { card } "end" "area" .
start     = "on" IDENT ( path | STRING ) .
```

| Decision | Deciding tokens | k |
|---|---|---|
| Character body: actor, quality, card, close | `actor`, `quality`, `card`, `end` | 1 |
| Area header: start, quality, card, close | `on`, `quality`, `card`, `end` | 1 |
| Start target: character or handle | IDENT vs STRING | 1 |

The largest k stays 2. Both new lines start with a keyword. A path ends at the first token
that isn't a DOT_NAME, and every line that can follow these two starts with a keyword, so
goals §4.7 holds without a terminator.

### 2.5 Cost

- **Keywords: 2** (`actor`, `on`): 38 in all (Screenplay+ 36). `start` was the first choice,
  but it is a card name in 02 (`card start once`); `on` and `actor` are names in no sample.
  Event words reserve nothing (`talk` stays a card name in 02).
- **Rules: 7.** Handle bytes; unique handles; one actor per character; a STRING target must not
  be an actor's handle; a unique (event, target) pair; a character target must have an actor;
  `on` lines come before `quality` lines.
- **cards.md text:** §2.4 "Strings exist for code: comparisons, joining text in formulas,
  starting values" gains "and handles for the host (`actor "Wren"`)".

### 2.6 goals.md changes

One, on top of Screenplay+'s 13. **Decided questions, Namespaces**, after Screenplay+'s change
9: "…, `mara:` before a text line its speaker," → "…, `mara:` before a text line its speaker,
`on talk mara` the character whose node starts an area,". It is a new place where a path is a
character reference, its kind visible from the syntax (goals §4.4). Handles are strings, not
names, so the namespace rules don't cover them.

### 2.7 Handle forms considered

| Form | Rename the node | Duplicate it | Across sub-scenes | Verdict |
|---|---|---|---|---|
| **Group** (`groups=["Wren"]`) | survives | copies the group: plugin error | yes, groups are tree-wide | **chosen** |
| Unique name `%Wren` | breaks: the name is the handle | Godot renames the copy | no: only within its owner scene (Godot docs) | rejected |
| NodePath `Stalls/Wren` | breaks | n/a | yes | rejected: breaks on any move |
| Godot 4.6 `unique_id` | survives | new id | per scene | rejected: a number, and not in Node's script API (4.7 docs) |
| Metadata `kreate_actor` | survives | copied | yes | rejected: hidden at the inspector's bottom, no list to pick from |
| Tag `# actor: Wren` | (as group) | | | fallback: 0 keywords, but the compiler can't check it and areas take no tags |

With **global groups** (Godot 4.3+, Project Settings > Global Groups) each handle shows in the
Node dock's Groups tab with a description, so designers tick a box instead of typing. The
plugin writes one entry per handle on import, marked `kreate:`, and touches only those
([project.godot](godot/project.godot)). **(unsure)** The `[global_group]` format is a guess.

### 2.8 What changed in the market

- `actor` lines for Wren, Oskar, Hilde (`market/`), Pip and Mara (`harbour/`); `on enter
  "MarketGate"` on `square`, replacing the comment that told the game to call `start`.
- `on talk wren|oskar|hilde` on the three stalls: **a behaviour addition.** The original
  stalls are reached only by the square's signs; in a Godot level the merchants stand in the
  scene, so clicking one starts her stall. Signs and "Back to the square" work as before.
- No text, card, option or quality changed.

## 3. Engine side

**gdzig.** "Idiomatic Zig bindings for Godot 4", MIT licence, pinned to Zig 0.17.1 and Godot
4.7.2 (`-Dgodot_compatibility_minimum` accepts older engines). A class is a Zig struct with a
`base` field, registered with `r.createClass(T, r.allocator, .auto)`; `class.addMethod`,
`addProperty`, `addSignal(struct type)` and `createGroup` expose members, `self.base.emit(Signal,
.{…})` emits, and `CreateOptions.level` picks `.scene` (default) or `.editor`. GitHub doesn't
mark it as a fork of godot-zig (the brief says it is one). **(unsure)** No example overrides
EditorPlugin or EditorImportPlugin virtuals; the sketches assume plain `pub fn _name`, as
`_enterTree` is.

### 3.1 Parts

| Part | Base (Godot) | Holds / does | Signals |
|---|---|---|---|
| `KreateStory` | Resource | compiled story bytes and tables, binding table included | — |
| `KreateImporter` | EditorImportPlugin | `.krt` to `KreateStory` (§3.2) | — |
| `KreateDirector` | Node, autoload `Kreate` | the runtime (static buffers); actor index to ObjectId; zone connections; `talk`, `pick`, `get_quality`, `set_quality`, `save_state`, `load_state` | `conversation_started(area)`, `line_spoken(speaker, character, cue, text, line_id)`, `options_offered(titles)`, `routine_called(path, arguments)`, `conversation_finished(area)` |
| `KreateDialogBox` | Control | default UI under a CanvasLayer the director makes, if `kreate/ui/default_dialog_box` | — |
| `KreateEditorPlugin` | EditorPlugin | registers the rest; checks scenes | — |
| `KreateDock` | EditorDock (4.7 `add_dock`) | Cast, Starts, Problems tabs ([UI](godot/editor_ui.txt) 1, 2, 5) | — |
| `KreateInspector` | EditorInspectorPlugin | `_can_handle`: a node in a kreate group; `_parse_begin`: `add_custom_control` with "This node is Wren" (UI 4) | — |
| `KreateDebugger` | EditorDebuggerPlugin | live bindings and qualities; sends reloads (§7) | — |

A level scene holds **none** of these, only groups. The director is the autoload scene
`res://addons/kreate/director.tscn`, added by `EditorPlugin.add_autoload_singleton`.

### 3.2 Importer

- Extension `krt`, resource type `KreateStory`. `story.krt` compiles its whole folder (at most
  1024 files). Any other `.krt` saves a small `KreateStoryPart` pointing at its root; on
  `EditorFileSystem.resources_reimported` the plugin then calls `reimport_files` on `story.krt`,
  deferred, since the docs forbid it during an import. **(unsure)** that the chain is clean.
- A compile error makes `_import` return `ERR_PARSE_ERROR`, prints `path:line:col: message` with
  `push_error` and fills the Problems tab; the last good `KreateStory` stays in use.
- After a good import the plugin syncs the global groups and rebuilds its **scene index**:
  which kreate groups each `.tscn` (at most 4096) has, from `PackedScene.get_state()` and
  `SceneState.get_node_groups(idx)`. It answers cross-scene questions (a handle in no scene;
  which scenes need Pip).

### 3.3 Scene check (editor)

It runs on `scene_changed` and `scene_saved`, and on `SceneTree.node_added`, `node_removed`
and `node_renamed` for nodes under `EditorInterface.get_edited_scene_root()`.

1. Walk the edited scene with an explicit stack (at most 65536 nodes); count nodes per group.
2. **Reachability:** from the starts whose handles are in this scene, follow `go`, `ask` and
   `with` (explicit queue, visited bitset, at most 256 areas, `needs` ignored) and collect
   every speaker. Market: MarketGate, Wren, Oskar, Hilde reach `square`, the stalls and
   `harbour.pip.at_market`, so Wren, Oskar, Hilde and Pip are needed, Mara isn't.
3. Errors: a needed actor with no node; two nodes in one group; an `enter` handle on a node
   that is no Area2D/Area3D; a cue with no animation of that name in the actor's
   AnimationPlayer or AnimatedSprite2D child (if it has one); a group no line names that is
   one case change or edit distance 2 from a handle.

**(unsure)** Node has no signal for group changes, so a group ticked in the Groups tab shows on
save, on `EditorSelection.selection_changed`, or with the dock's ⟳ button.

### 3.4 Runtime flow

- **Start.** On `SceneTree.scene_changed` the director resolves each actor with
  `get_nodes_in_group(handle)` and keeps an ObjectId, never a pointer; nodes that arrive later
  (`node_added`) are resolved as they come. For each `enter` start it connects the zone's
  `body_entered`, filtered by `is_in_group(kreate/player_group)`. For `talk`, the game's
  interact code calls `Kreate.talk(node)`, once and generically; with `kreate/talk_on_click`
  the director connects `input_event` of CollisionObject2D/3D actors instead, for games with
  no programmer yet.
- **Speak.** `line_spoken` carries the speaker node (null when offstage or missing). The
  default UI puts a bubble at its `BubbleAnchor` Marker2D/3D child or origin (3D:
  `Camera3D.unproject_position`), plays the cue as an animation if one exists
  (`AnimationMixer.has_animation`), and plays `res://voice/<locale>/<line_id>.ogg` on the
  actor's AudioStreamPlayer2D/3D child, else globally. A game camera connects `line_spoken`.
- **Choose.** `options_offered` reaches the UI; the pick returns by `Kreate.pick(index)`.
- **Act.** `host routine play_sound(name)` (cards.md §4.4) emits `routine_called(path, args)`
  for the game. Engine facts reach the story as qualities the game writes
  (`Kreate.set_quality("market.raining", true)`) or as `start` settings. Acting on a node
  (`walk_to(wren, …)`) needs characters as values (§9, question 2).
- **State.** The director is an autoload, so state outlives scene changes; bindings are not
  state, they are resolved per scene. `save_state()` returns a PackedByteArray of cards.md
  §8.1's state plus Screenplay+'s waiting asks; the game's save file keeps it beside the
  scene's data, `load_state` restores it. Qualities by path: `get_quality("harbour.mara.trust")`.

The director (resolve, talk, flush, pick) is sketched in
[plugin_sketch.zig](godot/plugin_sketch.zig). The editor's group count, as a sketch (gdzig
style, not compiled; `getChildCount`/`getChild` names are guesses):

```zig
fn countGroups(root: *Node, story: *const kreate.Story, counts: *[actors_max]u32) void {
    var stack: [nodes_max]*Node = undefined; // explicit stack, no recursion
    var depth: u32 = 1;
    stack[0] = root;
    @memset(counts, 0);
    while (depth > 0) {
        depth -= 1;
        const node = stack[depth];
        for (0..story.actor_count) |a| counts[a] += @intFromBool(node.isInGroup(story.handle(a)));
        const children: u32 = @intCast(node.getChildCount(.{}));
        assert(depth + children <= nodes_max); // 65536 nodes: a larger scene is reported
        for (0..children) |c| stack[depth + c] = node.getChild(@intCast(c), .{}).?;
        depth += children;
    }
}
```

## 4. The writer's workflow (never programmed)

1. In `market/wren.krt`, under Wren's name line, type `actor "Wren"` (or let step 4 add it).
2. Under `area wren_stall`, type `on talk wren`. Save. A wrong event word or character shows
   at once: in the writer's editor with the kreate language server, else in Godot's Output and
   the **Kreate dock > Problems** tab.
3. In Godot's **FileSystem dock**, double-click `levels/market.tscn`. **Kreate dock > Cast**
   shows Wren as ✘ missing.
4. Click Wren's sprite in the **2D viewport**, then **Kreate dock > [Link selected node as
   Wren]**. This adds the group (Ctrl+Z undoes it). If the `actor` line was missing, the button
   reads "Add actor "Wren" to wren.krt and link" and writes that one line. Press Ctrl+S.
5. **Kreate dock > Starts**, `wren_stall`, **[▶ Play from here]**; or F6 and click Wren.

No Inspector, Node dock or script. Where writers don't save scenes, they stop after step 3 and
the Cast tab is the designer's to-do list.

## 5. The level designer's workflow

1. Instance `actors/npc.tscn` into the level, place it and name it anything (`SpiceSeller`).
2. **Node dock > Groups**: tick **Wren** under Global Groups, which says "kreate: actor of
   market.wren". Or use **Kreate dock > Link as ▾**.
3. For the entrance: add an **Area2D** with a **CollisionShape2D**, and tick **MarketGate**.
4. Save. The **Kreate dock** shows no ✘; each linked node's **Inspector** says who it is,
   what it starts and which cue animations its **AnimationPlayer** lacks (names = cues).
5. The designer never opens a `.krt` file.

A programmer, once per game: enables the plugin (**Project Settings > Plugins**), sets
`kreate/story` and `kreate/player_group`, and calls `Kreate.talk(node)` from the player's
interact code (or turns on `kreate/talk_on_click`). A custom dialog box is optional.

## 6. Safety

Moments: **writing** (compiler, language server), **import** (Godot compiles the story),
**editor** (live or on save), **scene load**, **run time**, **export** (`--strict`).

| Change | Detected | Shown |
|---|---|---|
| Designer renames or moves Wren's node | nothing breaks: the link is the group | Inspector still says "This node is Wren" |
| Designer deletes Wren's node (or unticks the group) | editor, at once (`node_removed`; an untick on save or selection change); scene load | toast "Deleted …: it was Wren's actor; she speaks in 2 areas"; Problems row, Cast ✘; at run time `push_error` once with the `.krt` line, lines fall back to the dialog box, `on talk wren` can't fire |
| Designer duplicates the node (Ctrl+D copies groups), or sets the group inside `npc.tscn` | editor, at once (`node_added`); scene load | Problems "2 nodes are Wren" [Select both], naming `npc.tscn` if the group comes from there; at run time the first in tree order plus `push_error` |
| Designer types group `wren` by hand, or renames the global group | editor, on save; import | Problems "group wren: no line names it. Did you mean Wren?" [Rename group]; the plugin re-adds its own global group entry |
| Wrong node type for `on enter` | editor, on save | Problems "MarketGate must be an Area2D or Area3D" |
| Scene file moved or renamed | nothing breaks: no line names a scene | — |
| Writer renames character `wren` | writing: `wren:` lines and `on talk wren` don't resolve | compile errors with line; scenes unaffected (the handle is unchanged) |
| Writer changes a handle (`"Wren"` → `"Saffron"`) | import (compared with the previous binding table) | Problems "actor of market.wren is now Saffron; 1 scene still has Wren" [Rename group in market.tscn] (undoable editor edit) |
| Writer deletes a character | writing: its spoken lines error; import: its group is unclaimed | Problems "node Pip is in group Pip, which no line names" [Remove group]; global group entry removed |
| Writer renames or deletes an area or card | nothing in a scene breaks: scenes name no area | a deleted area's starts go with it; Starts tab updates; saved games follow Screenplay+'s load rules |
| Writer moves a `.krt` to another folder | writing or import: `go` and `with` paths change | compile errors; handles and scenes unaffected |
| Handle typo `actor "Wern"` | import (scene index: no scene has Wern); editor | Problems "no scene has a node in Wern", plus the hint next to the unclaimed `Wren` group |
| Unknown event `on tlak wren` | import (writing, if the language server knows the vocabulary) | compile error with line |
| Two areas `on talk wren` | writing | compile error naming both lines |
| Cue with no animation | editor | Inspector ✘ next to the cue; Problems row; at run time the cue is ignored with one `push_error` |
| Voice clip missing | export | `--strict` report lists the line IDs; at run time the line plays silent |
| Wren freed by gameplay mid-conversation | run time | ObjectId resolves to null; her lines fall back to the box; no crash |
| Plugin disabled or extension fails to load | Godot at startup | Godot's own error; scenes still open (they hold only groups); nothing starts |

## 7. Iteration

- **Editor.** A `.krt` is edited in Godot's script editor (the plugin adds `krt` to the editor
  setting `docks/filesystem/textfile_extensions`) or any other. Godot rescans on focus, or the
  plugin polls at most 1024 mtimes once a second; then `story.krt` reimports, the dock
  refreshes, the open scene is checked. A failed compile keeps the last good story.
- **Running game (from the editor).** After a good import, `KreateDebugger` sends
  `kreate:reload` with the compiled bytes (`EditorDebuggerSession.send_message`). The director
  registered `EngineDebugger.register_message_capture("kreate", …)` and swaps the story
  between runs at once, or during a run after the current step: save the state, load the new
  story, load the state (Screenplay+'s patch rules drop a waiting ask whose option vanished),
  resolve the bindings again. The debugger tab shows "story: reloaded 14:02".
- **Scene edits while running** go through Godot's remote tree; bindings follow `node_added`
  and `node_removed`. **Exported game:** no reload; the compiled story is in the `.pck`.

## 8. Pros and cons

Pros:

1. A level holds no kreate class, resource or property, only Godot groups: scenes open without
   the plugin, designers use Godot's own Groups UI, and only a handle can go stale.
2. Script and scene share only handles, written once in the writer's file and ticked once on
   the node. Renaming or moving nodes, scenes, areas and cards breaks nothing.
3. A writer's file says everything about a character: lines, cues, its node, what starts its
   conversation. One line plus one click links an NPC, and the writer can do both.
4. Strong checks: the story declares its needs statically, so the plugin knows which
   characters, cues and zones a scene needs, and catches deleted nodes, Ctrl+D copies, typos.
5. `actor` and `on` mean the same for any host; only event words and handle lookup are Godot's.

Cons:

1. Two more keywords (38), and an open event vocabulary that the compiler can't check alone.
2. One area per (event, target) in the story: a character with different conversations in two
   levels needs one area that branches (on a level quality) or C's dispatcher.
3. Groups are easy to copy by accident, and no signal reports group edits (some show on save).
4. A writer who links nodes edits `.tscn` files, which can conflict with the designer's.
5. Handles are a second namespace (strings) beside paths; outside Godot a typo can't be told
   without the project's scene index.
6. The plugin writes `project.godot` (global groups) on import: generated diffs in a
   hand-edited file.

## 9. Open questions

1. Event vocabulary: fixed per host (`talk`, `enter`) or declared by the story (idea C)? How
   does the language server learn it outside Godot (a file the plugin writes?)
2. Acting on a node from the script (`walk_to(wren, "StallFront")`) needs characters as values
   in host routine arguments. Strings (`walk_to("Wren", …)`) work today but nobody checks them.
3. Should the handle be optional, defaulting to the character's name? I chose explicit: what
   the designer ticks is written in the file, and a missing line means offstage.
4. Global groups: synced on every import, or only by a button?
5. Should a level folder declare its scene, so that `on` lines apply per level and cons 2 goes
   away? That needs one more line kind, and a scene path is brittle (UIDs aren't for writers).
6. Should `actor "%Wren"` (unique name) be a second handle form for quick prototypes? Left out
   for now: two forms, and one of them breaks on rename.

## 10. Combining with B and C

- **With B.** B's actor component can be the UI for A's handles: its dropdown lists the
  story's `actor` handles and just sets the group (A's "Link" button is half of B's dock). B's
  talk component could replace an `on` line for teams that want starts scene-side; a start
  defined on both sides is an error, so each start has one source.
- **With C.** A's `on EVENT TARGET` is C's event binding with one area per pair. Under C, `on`
  lines declare which events an area answers and the dispatcher picks among several (removing
  con 2), while A's actor groups give C its node identities. A + C is the natural pair: A says
  who is who, C says what plays.
