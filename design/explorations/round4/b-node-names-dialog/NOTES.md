# Idea b: the node names the dialog

Round 4, Godot integration with gdzig. Checked by reading only: no kreate parser, no plugin and
no Godot build exist. Godot API names were checked against docs.godotengine.org (stable = 4.7)
and gdzig against its repository (commit 73185b5, 2026-11-21); what could not be checked is
marked **unsure** and listed in §10.

Files: [market/](market/) (read [square.krt](market/square.krt) first), the scenes
[market.tscn](godot/market.tscn) and [wren.tscn](godot/wren.tscn), the editor UI
[editor_ui.txt](godot/editor_ui.txt), [plugin_sketch.zig](godot/plugin_sketch.zig),
[summary.json](summary.json).

## 1. The idea

Godot nodes point at the story: a KreateActor child says "this NPC is Wren", a KreateTalk child
says "clicking this starts `wren_stall`", both picked from lists the plugin fills from the
compiled story. The script names no node and no scene; it only marks what the game may reach
with `public` and gives each such declaration (and every character) a stable `# id:` tag, so
renaming or moving it never unlinks a node. A Kreate dock lists the cast and the conversations,
and a writer links one to the selected node by dragging it there or picking it in the inspector.

## 2. Screenplay+ adjustments

Four small rules; the compiler gains one analysis. Everything else in Screenplay+ stays.

### 2.1 `public`: what the game may reach

- `public` before `area` makes the area an **entry**: the host may `start` it. Before
  `quality` (at folder scope or in a character) the host may read and set it. An area's own
  qualities can't be public; the host passes them as start settings, as now.
- Every character is public by itself: a spoken line needs a node whatever area it is in.
- The host reaches nothing else: `start` on a private area is an error at the call, and the
  editor never offers it. Inside the story nothing changes (`go`, `with`, `ask`, paths); the
  debugger and the card table (cards.md §10) still see everything.
- Why: the game's surface is small and explicit. The dock lists 4 conversations and 3 qualities
  of the market, not 15 cards, and renaming a private card can never touch a scene.
- The word: Zig's mechanism (a visibility prefix), not its word: `pub` reads as a tavern.

### 2.2 `# id:` on public headers: stable identity

```
public area wren_stall  # id: 3HN0M
character wren (sharp, warm, hurt, disgusted)  # id: 7AFEW
public quality feud = 0  # id: MHBZ1
```

- Every character and every public declaration carries exactly one header tag `# id: XXXXX`:
  five base-32 characters, written on the header line (the formatter keeps it there). It is a
  TAG token after code on the same line (cards.md §2.2), so the lexer is unchanged.
- An ID is unique in the story and never comes back once retired. Declarations share the ID
  space of Screenplay+'s line IDs; `l10n/lines.lock` records them with kind `decl`:
  `3HN0M  market.wren_stall  decl  area  ok`.
- The node stores the ID. Renaming the declaration, moving it to another file or folder, or
  renaming the file keeps the ID, so every link holds.
- Compile errors (so import errors in Godot): a character or public declaration without an ID
  tag (the message names the ID its path had in `lines.lock`: "add `# id: 3HN0M`"); two
  declarations with one ID (a copied file; both are named); an ID tag on anything else ("add
  `public` or remove the tag"); any other tag on a header (reserved; music per area, later).
- Tooling: `kreate lines` (already mandatory before a commit in Screenplay+) adds missing ID
  tags to the source: the last known ID for that path, else a fresh one; for a duplicate, the
  copy (the one whose path `lines.lock` doesn't know) gets the fresh one. The dock's
  [Add IDs] button runs the same code. Writers never type an ID.

### 2.3 A character is a value

Screenplay+ says "`mara` alone is not a value". Now it is the character: it can be compared
(`==`, `!=`) and passed to a routine, and the host receives it as the node that is that
character (§3.5 Act). No new syntax: a path primary, resolved in AstGen. Printing or storing it
is an error (not needed yet). The market's one use: `host routine walk_to(who, spot)` with no
rows, called in the standoff as `walk_to(wren, .aisle)`.

### 2.4 Host qualities: engine facts

`host quality is_raining = no` declares a value the game sets and the story only reads; an
effect on it is a compile error. No keyword: `host` and `quality` exist; the market needs none.
Host routines and host qualities are bound by code by their path, never by a node, so they get
no ID tag; a stale path fails loudly at the bind call (§6).

### 2.5 Speakers per entry (compiler output, no syntax)

For each entry the compiler lists every character that can speak, every area it can reach and
every host routine it can call: a closure over `go` targets, `ask`ed cards, `with` side cards
(Pip's market card included) and used routines. It is a worklist over at most 1024 areas with a
visited bitset, no recursion; conditions are ignored, so the list over-approximates ("can
speak"). The editor uses it to warn when a scene starts `market.square` but has no node that is
Hilde. For the market: square → wren, oskar, hilde, pip; each stall → its merchant plus,
through `go square`, everything the square reaches.

### 2.6 Grammar, lookahead, cost

```ebnf
top       = [ "public" ] ( area | quality ) | "host" ( routine | quality )
          | fixed | kind | formula | routine | character .
area      = "area" IDENT [ "shuffle" ] [ TAG ] { quality } { card } "end" "area" .
quality   = "quality" IDENT "=" expr [ TAG ] .
character = "character" IDENT [ "(" IDENT { "," IDENT } ")" ] [ TAG ] PROSE { TAG | NOTE }
            { [ "public" ] quality } { card } "end" "character" .
```

The header TAG is the ID tag (an AstGen check of its key, as Screenplay+'s `# id:` pins are).
Every new choice is decided by one token: `public` or not, then `area`/`quality`; after
`host`, `routine` or `quality`; after a header, TAG or the next part (`quality`, `card`, `end`,
PROSE). A TAG can't continue an expression, so `quality x = 1  # id: …` keeps goals §4.7. The
largest k stays 2.

**Cost:** one keyword, `public` (Screenplay+ 36 → 37). Rules: the `public` reach rule, the ID
tag rule (required, unique, header only), character values, host qualities, the speaker
analysis. Script noise: one `# id:` per character and per public declaration (14 in the
showcase).

### 2.7 goals.md changes (each needs the maintainer's yes)

Written against goals.md with Screenplay+'s changes 8 and 9 applied.

1. **Departures from Zig**, add a row: "`pub` makes a declaration visible to other files |
   `public` makes an area or a quality reachable by the game; inside the story every name is
   reachable by its path | No file imports another, so visibility guards only the engine's
   links; `pub` reads as a tavern in a story".
2. **Decided questions, Namespaces**, append: "A `public` area or quality, and every
   character, is reachable by the host, by path or by the stable ID of the `# id:` tag on its
   header; nothing else is."
3. **Decided questions, Namespaces** (Screenplay+ change 9): "`mara:` before a text line its
   speaker," → "`mara:` before a text line its speaker and `mara` alone the character,".

## 3. The engine side

### 3.1 What was checked

| Fact | Status |
|---|---|
| gdzig: "Idiomatic Zig bindings for Godot 4", targets Zig 0.17.1 and Godot 4.7.2, MIT, "rapid development", `Registry.createClass/addClass/addModule/addCallbacks`, `class.addProperty/addMethod/addSignal`, `.level = .editor` | read in the repo |
| gdzig is a fork of godot-zig | the brief says so; the README doesn't |
| GDExtension `editor_add_plugin(class_name)`, "safe to call during initialization", since 4.1 | read in gdextension_interface.json; godot-cpp wraps it as `EditorPlugins::add_by_type<T>()` |
| gdzig wraps `editor_add_plugin` | **unsure**: header vendored, no wrapper or example found |
| `EditorPlugin.add_dock(EditorDock)` (`add_control_to_dock`, `add_control_to_bottom_panel` deprecated), `add_inspector_plugin`, `add_import_plugin`, `add_debugger_plugin` | docs 4.7; `EditorDock` is experimental |
| `EditorInspectorPlugin._can_handle/_parse_begin/_parse_property/add_property_editor`; editors extend `EditorProperty` (`get_edited_object`, `emit_changed`, `_update_property`) | docs 4.7 |
| `EditorImportPlugin._get_recognized_extensions/_get_save_extension/_get_resource_type/_import(source_file, save_path, options, platform_variants, gen_files)` saving to `save_path + "." + ext` | docs 4.7 |
| `Control._get_drag_data/_can_drop_data/_drop_data`; `EditorSelection.selection_changed`; `EditorFileSystem.resources_reimported`, `reimport_files`; `EditorDebuggerPlugin._capture`, `EngineDebugger.register_message_capture` | docs 4.7 |
| `.tscn` nodes carry `unique_id=` since 4.6; `ExtResource("id")`; no `load_steps` | docs 4.7 |
| A plugin can take drops on the Scene dock or the 2D viewport | **unsure**, no documented hook found: not relied on |

### 3.2 Classes

| Class (base) | Holds | Signals, methods |
|---|---|---|
| `KreateStory` (Resource) | the compiled program, the ID table (ID → kind, path, display name, cues, start settings), speakers per entry, diagnostics, the last good program | read-only |
| `KreateActor` (Node) | `character_id`, `character_path` (last known, for messages), `bubble_anchor`, `animation_player`, `voice_player`, `idle_animation`, `default_talk_animation`, `cue_animations` (cue → animation), `portraits` (cue → Texture2D) | `spoke(line)`, `acted(routine, args)`; `_get_configuration_warnings` |
| `KreateTalk` (Node) | `entry_id`, `entry_path`, `start_on` (click, body entered, interact action, code only), `player_group`, `settings` (the area's qualities) | `started`, `ended`, `available_changed(bool)`; `talk()` |
| `KreateWatch` (Node) | `quality_id`, `quality_path`, `target_property`, `frames` (item → value) | `changed(value)`; sets the parent's property |
| `KreateRuntime` (Object, Engine singleton `Kreate`) | the Zig runtime and its state (static, sized at startup), the actor table (one slot per character), host bindings | `line(dict)`, `options(array)`, `finished`, `acted`, `value_changed(id, path, value)`; `start`, `pick`, `get_value`, `set_value`, `bind`, `save_state`, `load_state` |
| `KreateImporter` (EditorImportPlugin) | — | `.krt`, `.kreate` → `KreateStory` (`.res`) |
| `KreateInspector` (EditorInspectorPlugin) | — | the "Kreate" section on any node; pickers on Kreate nodes |
| `KreatePicker` (EditorProperty) | — | the dropdown; accepts drops from the dock; shows broken links |
| `KreateDock` (EditorDock) | the link index (§3.4) | Cast, Conversations, State, Problems |
| `KreateDebugger` (EditorDebuggerPlugin) | — | hot reload, the Debugger > Kreate tab |
| `KreateEditorPlugin` (EditorPlugin) | — | adds all editor parts in `_enter_tree` |

The story is game-wide (harbour and market share `coins`), so its state lives in an Engine
singleton, not in a scene; an autoload (`add_autoload_singleton`) is the fallback (§10).

### 3.3 Importer

- Godot imports files, not folders. `story.krt` imports as the `KreateStory`: the importer
  compiles the whole folder and saves one `.res`. Any other `.krt` imports as a stub naming its
  story, and when one is reimported (`resources_reimported`) the plugin reimports `story.krt`
  (**unsure** whether a cleaner dependency hook exists). `l10n/` is skipped.
- A failed compile still saves the last good program plus the diagnostics, so pickers and
  running scenes keep working while the dock shows the errors.
- Project Settings > kreate > story holds the story's `uid://` (set by itself when the project
  has one `story.krt`). Exports ship the `.res`, not the sources.

### 3.4 Editor plugin parts

- **Dock** (`EditorDock`, default slot left lower, under the Scene dock): story status; a
  "Selected" bar for the node in `EditorSelection`, which is also the drop zone; tabs Cast
  (characters with their cues and where they are linked), Conversations (entries), State
  (public qualities), Problems. Rows are drag sources (`_get_drag_data` returns
  `{"kreate": "3HN0M"}`); double-click links to the selected node. Every link or unlink is one
  `EditorUndoRedoManager` action that adds or removes a KreateActor/KreateTalk child (**unsure**
  of the exact undo API calls).
- **Inspector plugin**: on any Node, a "Kreate" section at the top (`_parse_begin`): "Is the
  character [▾]" and "Starts the talk [▾] when [▾]", which create or remove the children. On
  Kreate nodes the ID properties are replaced (`_parse_property` returning true) by a
  `KreatePicker` listing display names, and the actor gets a cue table whose animation lists
  come from its AnimationPlayer.
- **Link index**: on each import and scene save, a text scan of the project's `.tscn` files
  (bounded in files and bytes) for Kreate ID properties: "where is it linked", and which links
  an import broke.
- **Scene check** (scene open and save): the speakers of the scene's entries (§2.5) against its
  actors; missing actors go to Problems.

### 3.5 Runtime flow (sketches, plausible gdzig style; not compiled)

**Start.** KreateTalk connects in `_ready` to its parent's `input_event` (click) or
`body_entered` filtered by `player_group`, and calls `Kreate.start(entry_id)`; a running
conversation makes it return false. `available_changed` lets an NPC show a speech icon only
when the entry has a playable card.

**Speak.** A spoken line carries the speaker's character index, cue, line ID, text and tags.
Actors attach to the singleton in `_enter_tree`, one slot per character, so delivery is an array
lookup, not a tree search.

```zig
fn deliver_line(self: *Runtime, line: kreate.Line) void {
    assert(line.text.len <= kreate.limits.text_bytes_max);
    var actor: ?*KreateActor = null;
    if (line.speaker) |speaker| {
        assert(speaker < kreate.limits.characters_max);
        actor = self.actors[speaker];
        if (actor) |a| {
            a.play_cue(line.cue); // cue_animations, else default_talk_animation
            a.play_voice(line.id); // voice/{lang}/{id}.ogg on voice_player
            a.emit_spoke(line);
        } else self.warn_missing_actor_once(speaker); // the box still shows the line
    }
    self.emit_line(line, actor); // dict: text, speaker name, cue, id, tags, actor node
}
```

The game's dialog box listens to `Kreate.line`: narration goes to the box, a spoken line to a
bubble at `actor.bubble_anchor`, the camera may follow `actor`, a portrait comes from
`actor.portraits[cue]`.

**Choose.** `Kreate.options` gives `{index, title, tags, path}` per option; the box calls
`Kreate.pick(index)`. Options are the player's and have no speaker.

**Act.** A host routine call converts its arguments: a character → its KreateActor (or null),
an item → a StringName (`&"aisle"`), numbers and text as such. If code bound the routine
(`Kreate.bind("market.walk_to", callable)`) that runs; else, if the first argument is an actor
whose parent has a method of the routine's name (`npc.gd: func walk_to(spot)`), that runs;
else the routine's own rows run (cards.md §4.4), here none.

**State.** `Kreate.get_value("market.sided")` and `set_value` take a path or an ID and reach
public and host qualities only. After each step the runtime compares the public qualities
(at most `public_declarations_max`) and emits `value_changed`; KreateWatch nodes listen. Saving
is `Kreate.save_state()` → PackedByteArray, put in the game's save file; loading is
`load_state(bytes)`. Scenes hold links, never story state, so loading a scene restores nothing
and needs nothing.

## 4. The writer's workflow

Tools: a text editor for `.krt` (Godot's own if `krt` is added to its text file extensions).

1. Write the conversation and mark it: `public area wren_stall`. Save.
2. Switch to Godot. It notices the change and reimports. If the dock says "wren_stall needs an
   ID", click [Add IDs] (or run `kreate lines`, which the commit needs anyway). Kreate writes
   `# id: 3HN0M` into the file; the text editor reloads it.
3. FileSystem dock: double-click `market.tscn`. Scene dock: click Wren.
4. Kreate dock, Conversations tab: drag `wren_stall` onto "Selected: Wren". Or, in the
   Inspector's Kreate section, pick `wren_stall` under "Starts the talk". The bar now reads
   "is Wren · starts wren_stall when clicked". Ctrl+S.
5. F6 (Run Current Scene), walk to Wren, click her.
6. Problems tab: anything red names the scene, the node and a [Relink...] button.

A new NPC goes the same way with the Cast tab ("Is the character"). Writers never see an ID
field, a path, a NodePath or code.

## 5. The level designer's workflow

1. Once: Project Settings > kreate > story (set by itself when there is one `story.krt`).
2. NPC scene (`wren.tscn`): CharacterBody2D with `input_pickable`, Sprite2D, AnimationPlayer,
   a Marker2D for the bubble, an AudioStreamPlayer2D. Add a KreateActor (Add Child Node, or the
   inspector's "Is the character"), pick Wren, point it at the marker, the player and the
   voice; fill the cue table from the animation lists. Pip's scene the same, once for both
   levels.
3. Level (`market.tscn`): instance the NPCs; add an Area2D at the gate with a KreateTalk
   (`square`, start on body entered, group `player`); a CanvasLayer with the game's dialog box;
   a KreateWatch on the banner (`sided`, `frame`, one row per item).
4. Kreate dock, Problems: the scene check lists speakers of the scene's entries with no actor
   ("market.square can make pip speak; no node is pip") and entries linked nowhere (info).
5. With a programmer: `npc.gd` implements `walk_to(spot)` using its `marks`; the HUD reads
   `Kreate.get_value("coins")` or a KreateWatch.

## 6. Safety

| Change | Detected | Shown |
|---|---|---|
| Character, entry or public quality renamed | import | nothing breaks (the ID holds); import log: "renamed market.wren_stall → market.spice_stall (3HN0M), 1 node follows"; `*_path` refreshed on the next scene save |
| Moved to another file or folder; a `.krt` file renamed | import | as a rename: IDs don't depend on files |
| `# id:` line deleted | import (compile error) | dock: "add `# id: 3HN0M`" with [Add IDs]; last good program stays, so links still resolve |
| ID copied with a file | import (compile error) | both places named; [Add IDs] renumbers the copy |
| Entry deleted or `public` dropped, character deleted | import, then scene open | Problems: scene, node, last known path, [Relink...] with this import's new declarations; inspector field red; Godot's warning triangle on the node |
| Same, at run time | `talk()` / actor attach | `talk()` returns false and `push_error` once; the line shows without a bubble |
| Cue renamed, removed or added | import | the actor's cue row red (gone) or empty (new); at run time the default talk animation, one warning |
| Area quality renamed (a start setting) | import | the talk's settings row red |
| NPC node renamed or moved in the tree | — | nothing to detect: the link lives on the node; Godot updates the actor's NodePaths |
| NPC's actor deleted, or a new speaker added to an entry | scene open and save, import | Problems: "market.square can make hilde speak; no node is hilde" |
| Two actors for one character in a scene | scene check; run time | warning triangles on both; the first attached wins and `push_error` names the second |
| Story folder moved inside Godot | — | nothing: the setting holds a `uid://` |
| Story moved outside Godot (uid lost) | editor start, game start | dock: "story not found" with a file picker; `Kreate.start` fails with an error |
| Host routine or host quality renamed | first `bind`/`set_value` with the old path | the call returns an error and `push_error`; Debugger > Kreate lists unbound routines (their rows run) |
| Spoken line edited | `kreate lines` | the line ID stays and turns *changed*; the dock's Voice filter lists stale takes |
| `.krt` with compile errors while scenes are open | import | dock lists errors; scenes keep the last good program |

## 7. Iteration

- **Editor.** Saving a `.krt` outside Godot is noticed when Godot gets focus (filesystem scan),
  which reimports the story; `resources_reimported` refreshes the dock, the pickers and the
  configuration warnings. A compile of the showcase is far below a frame's budget (an
  estimate; no compiler exists).
- **Running game.** The KreateDebugger plugin sends `kreate:reload` with the new program to
  each debug session. The game (debug builds, `EngineDebugger.register_message_capture`) swaps
  it between steps: save the state, replace the program, load the state with Screenplay+'s
  patch rules (a waiting `ask` resumes or drops, the menu is rebuilt). A shown line stays; the
  next step uses the new text. A program over the fixed buffer is refused. New links in a scene
  need a new run. Exported games don't reload.

## 8. Pros and cons

Pros:
- Writers link conversations to NPCs themselves: select, drag a name they wrote. No paths, no
  IDs, no code, no typos possible (only existing names are offered).
- Renames and moves never unlink; deletions show at import with the scene and node.
- The script stays engine-free and runs in a plain reader or another engine unchanged.
- `public` makes the game's surface small and explicit; private renames are always safe.
- The speaker check finds a missing NPC before anyone plays the level.
- Actors live in NPC scenes, so Pip is set up once for both levels.

Cons:
- IDs show in the script (`# id: 3HN0M`): 14 tags of noise in the showcase, written by tools.
- Links live in `.tscn` files: writers and level designers both edit level scenes and may meet
  in merge conflicts; "what starts what" is read in the dock, not in the script.
- One keyword, a header form and four rules more.
- Which conversation an NPC starts is fixed per node; a change by quest stage must be written
  in the story (cards' `needs` in the entry, or a `go`), or by code.
- A big editor side (importer with a folder workaround, dock, inspector plugin, link index,
  debugger plugin) on young ground: `EditorDock` is experimental, gdzig wraps no editor-plugin
  registration yet, and drops work only onto the plugin's own controls.

## 9. Combining with the other ideas

- **With a (script names node)**: opposite directions, so not both as sources of truth. a's
  useful part for b is a one-time [Link by name] button that links nodes whose names match
  characters (`Wren` ↔ `wren`) and writes ordinary b links. b's `public` and `# id:` would help
  a too: the handles a's script names could be checked against the same table.
- **With c (events, story decides)**: a good fit. KreateActor is c's identity node as is, and
  the same `public` + `# id:` scheme gives c's declared events stable IDs; a KreateTalk could
  name an event instead of an entry ("Talked to" fires `talked(wren)`) from the same dropdown,
  letting the story pick across areas where b alone fixes one entry per node.

## 10. Open questions and unsure points

Open:
- Should the importer add missing IDs to the source by itself (fewer steps, but it edits a file
  the writer may have open), or keep the button?
- `public` by default for areas, with a `private` opt-out? Fewer words, a bigger surface.
- May a level override an NPC scene's actor? Proposed: no; one actor per character per scene.
- One story per project? Assumed; several would need the story's uid next to every ID.
- Are host qualities part of the saved state, or set again by the game after loading?
- Should a voiced line's fingerprint include speaker and cue, so moving a line to another
  speaker flags its take?

Unsure (not verified):
- gdzig: no wrapper for `editor_add_plugin` (the C interface has it since 4.1); no example of
  overriding engine virtuals (`_import`, `_parse_property`, `_get_drag_data`) or of an Engine
  singleton. Zig names beyond gdzig's example are guesses.
- `EditorDock` is experimental in 4.7; the deprecated `add_control_to_dock` is the fallback.
- No documented hook for drops on the Scene dock or viewport, or for badging a parent node.
- The folder-wide import (a stub per file, a forced reimport of `story.krt`).
- GDScript seeing an extension's Engine singleton as a global; `;` comments in `.tscn` (used
  only to annotate the excerpts); the TextFile Extensions setting name; the undo API calls.
