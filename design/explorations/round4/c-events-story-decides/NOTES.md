# Round 4, idea c: the engine sends events, the story decides

Nodes in the scene only say who they are (a KreateActor holds a character) and report what
happened (a KreateTrigger sends `talk`, `near` or `market.enter(.square)`). The script declares
those events and answers each with an `on` line, a short pile of conversations in priority
order: the first area that has a card to draw starts. The engine never names an area or a
card, so the contract between scene and script is a small typed vocabulary of events,
characters and items, and writers bind a conversation to an NPC with one line in the
character's own file.

Files: [market/](market/) (read [square.krt](market/square.krt), then
[wren.krt](market/wren.krt); also [events.krt](market/events.krt), the root
[story.krt](market/story.krt)), [godot/](godot/) (`market.tscn`, `editor_ui.txt`,
`plugin_sketch.zig`), [summary.json](summary.json). No parser and no Godot build exist: all of
it is checked by reading only. Godot names are from the 4.7 class reference (§9).

## 1. Screenplay+ adjustments

### 1.1 Events

```
event talk(character)                // root: every level's NPCs
event near(character) bark           // a bark: one card, no options, never waits
kind Spot: .square                   // market/events.krt
event enter(Spot)                    // from outside: market.enter
```

- `event NAME` declares something the game can report. It lives in a folder like every other
  declaration (`market.enter`), so each level can have its own.
- Up to two **subjects** in parentheses: `character` (the event comes from a node that is a
  character) and/or a kind (the item is one of that kind). Order: the character first.
  `event show(character, Goods)` is "the player shows Mara a thing".
- `bark` marks a bark event (§1.4). The keyword `character` is reused as the subject word.

### 1.2 Answers: `on` lines

```
character wren (sharp, warm, hurt, disgusted)
    | Wren
    on talk: standoff, wren_stall            // talking to Wren
end character
on enter(.square): standoff, square          // folder scope, an item event
on talk: not_now                             // example: any character without its own
on show(.Goods): shrug                       // example, in a character: any item of the kind
```

- `on EVENT [ "(" ITEM ")" ] ":" AREA { "," AREA }`. The entries are area paths, in priority
  order. An area may appear in many lines, at most once per line.
- **Inside a character block** an `on` line answers that character; the event must take a
  character. **At folder scope** a character event's line answers any character that has no
  line of its own: the fallback.
- The item is an item of the event's kind (`.square`) or the kind itself (`.Spot`, "any spot"),
  the existing `.Kind` form. An event with an item subject must name one.
- **One line per key** (event, character or any, item or kind) in the whole story; a second is
  a compile error quoting both. So priority is never split across files: "what does Wren say
  when spoken to" is one line, in `wren.krt`.

### 1.3 Dispatch: the event's pile

When the game sends an event, the runtime builds the **answer pile**: the lists that match,
most specific first, joined, duplicates dropped.

| Event takes | Lists, in this order |
|---|---|
| nothing | its one list |
| an item | the item's list, then the kind's list |
| a character | the character's list, then the any-character list |
| both | character+item, character+kind, any+item, any+kind |

The first area in the pile that **would draw a card** starts a run there, exactly as host
`start(area)` does today (new visit, step 1). "Would draw" is step 1 of cards.md §8.3 worked
out without changing anything: the area's qualities at their starting values, its per-visit
cards fresh, `this_visit` at 0. `needs` lines can't print or change anything (cards.md §8.2),
so this is safe; for a shuffled area it asks only whether some card is playable. An area that
has nothing to draw (its one `once` card has played, its `needs` fail) is skipped: this is how
the standoff steps aside after it has played, with no flag.

This is not round3/dialogs' rejected dispatcher area: no area reads a host-set quality and
`go`es on; the list sits in the character, and skipping is the pile's own rule.

A non-bark dispatch happens only between runs. The step model is untouched: dispatch picks where
a run starts; from then on piles, `go`, `ask`, `with` and `finish` work as in Screenplay+.
Running out stays an error (round3/dialogs D4); a conversation ends with `finish`.

`send` returns one of `started`, `barked`, `unanswered` (nothing in the pile would draw),
`busy` (a non-bark event while a run is going) and `unknown_event`. The plugin drops a busy
event; the game may queue it (open question 4).

### 1.4 Barks

- Every area in a bark event's lists must be a **bark area**: no card with options, `with`,
  `ask` or a move, and no routine use that can move. An area in a bark list can't be in a
  non-bark list (it couldn't end a run). Both compile errors.
- A bark is **one card**: a new visit to the area, one draw, the card's rows, done. No pick,
  no step loop, no `finish` needed. Each bark is a new visit, so a plain passage can play in
  every bark; `area oskar_calls shuffle` draws a random playable one.
- A bark may play while the story is idle **or while a run waits for a pick**. It is atomic
  (the host only calls between steps), never changes the current area and never touches the
  waiting `ask`s, so Oskar can shout while the player is choosing at Wren's. Its effects on
  qualities act like a host write between steps.
- How often a bark fires is the trigger's `repeat_after_ms`, not story state.

### 1.5 The event's item in the run

`@event_item()` (a built-in, so no reserved name) is the item of the event that started the
current run or bark, `[]` otherwise: `on use(.Goods): fumble` can say "{@event_item()} won't
help here". It is saved with the run. Characters are not values (Screenplay+), so there is no
`@event_character()`; a fallback answer that must know who was clicked is open question 3.

### 1.6 Grammar, limits, errors

```ebnf
top       = … | event | answer .
event     = "event" IDENT [ "(" subject [ "," subject ] ")" ] [ "bark" ] .
subject   = "character" | IDENT .                       (* IDENT: a kind *)
answer    = "on" path [ "(" item ")" ] ":" path { "," path } .
item      = DOT_NAME [ DOT_NAME ] .                     (* .square, .Spot, .Spot.square *)
character = "character" IDENT [ cues ] PROSE { TAG | NOTE } { quality | answer } { card }
            "end" "character" .
```

The parentheses in `on enter(.square)` are needed: Screenplay+'s `path = IDENT {DOT_NAME}`
would read `enter .square` as the path `enter.square`.

- **Lookahead.** `event`, `on` and `bark` decide with k = 1; after the event's path, `(` or `:`
  (k = 1); a list goes on while `,` follows (k = 1). Every top-level and character-level line
  still starts with a keyword, so no terminator is needed (goals §4.7). Largest k stays 2.
- **Lexing.** No new token or sigil. **Limits.** Events per story 256; subjects per event 2;
  `on` lines per story 2048; areas per `on` line 16; answer pile 64 areas (4 lists × 16). Areas,
  characters and kinds as in Screenplay+ (1024, 256, 64 items per kind, which is why spots are
  per level).
- **Compile errors.** Unknown event or item; an item of the wrong kind; an event with an item
  subject answered without one, or one without answered with one; an `on` line inside a
  character for an event that takes no character; two `on` lines for one key; an entry that
  isn't an area; an area twice in one line; bark-area rules (§1.4).
- **Not errors.** An event nobody answers, a character with no `on talk` (Pip): the game may
  send them. No warnings (TigerStyle); the card table marks them and the dock lists them.

### 1.7 Host interface (cards.md §10, Screenplay+ §1.1)

`send(event, character, item) -> answer`; `answering(…)`, Screenplay+'s `peek` over the pile
(the area and first card that would play, with tags: a "!" over Wren when `face_off` says
`# marker: story`, or no talk hint when nothing answers). `start(path)` stays for tests, the
stand-alone reader and Try; nodes never call it. The card table gains the events and lists.

### 1.8 Keyword cost and goals.md

**3 keywords:** `event`, `on`, `bark` (Screenplay+ 36 → 39). `character` is reused; the
built-in `@event_item()` reserves nothing. Cheaper: drop `bark`, let the trigger say "fire as
a bark" and check the area's shape at run time instead of compile time (38).

**goals.md: one change**, on top of Screenplay+'s 13 (it extends their change 9):

- **Decided questions, Namespaces**, the list of reference forms: "… `with p` a side card,
  `mara:` before a text line its speaker," → "… `with p` a side card, `on e: a, b` the areas
  that answer event `e`, `mara:` before a text line its speaker,".

Optional: "Which ink features to keep" could add "`on` lists replace a dispatcher knot".

## 2. The market rewritten

- `story.krt`: the two shared events. New `events.krt`: `kind Spot`, `event enter(Spot)`,
  `kind Goods`, `host routine give(what)` and `leave_market` (to show Act).
- `square.krt`: `on enter(.square): standoff, square`. `around` loses the signposts and gains
  "Look around" (back to the game); "Leave the market" calls `leave_market()`. The standoff
  moved to an area of its own (`standoff`, card `face_off`: a card can't shadow its area) so
  three events reach it; it now ends with `finish`.
- `wren.krt`, `oskar.krt`, `hilde.krt`: an `on talk` line each, Wren's and Oskar's with the
  standoff first; no signposts; "Back to the square" is `finish`; purchases call `give(...)`.
  Oskar gains a bark, `on near: oskar_calls`, with three new short lines.
- `harbour/pip.krt` is unchanged (Pip answers no event); `harbour/mara.krt` would gain
  `on talk: talk_mara`.

Behaviour changes, all from the idea: the walk between stalls is the game's. Once `feud >= 3`
the standoff cuts in on the next talk to Wren or Oskar or the next entry, not only back in the
square, and then ends the run. Text is kept, except "Look around" and Oskar's barks.

## 3. Engine side (gdzig)

[gdzig](https://github.com/gdzig/gdzig) ("Idiomatic Zig bindings for Godot 4") pins Zig 0.17.1
and Godot 4.7.2. A class is a struct with a `base` field, registered with `r.createClass`,
`addMethod`, `addProperty` (with `hint`), `addSignal(SomeStruct)`; virtuals are methods like
`_enterTree`. [plugin_sketch.zig](godot/plugin_sketch.zig) follows its example, minus helpers.

| Part | Level | Holds, does | Signals |
|---|---|---|---|
| `KreateStory` (Resource) | scene | the compiled story bytes, event, character and item tables | |
| `KreateImporter` (EditorImportPlugin) | editor | imports `story.krt`, compiling its whole folder; any other `.krt` reimports its root | |
| `KreateDirector` (Node, autoload `Kreate`) | scene | the runtime and its static state; `send`, `answering`, `pick`, `get_value`, `set_value`, `save_state`, `load_state`, `bind_routine`; the actor table (64) | `line`, `bark`, `options`, `run_finished`, `host_call`, `unanswered` |
| `KreateActor` (Node, child of an NPC) | scene | `character` (path), `character_key` (name line ID), `talk_on_click`, `bubble_anchor`, `animation_player`, `voice_player`; `interact()` sends `talk` | `spoke(cue, text, line_id)`, `barked(…)` |
| `KreateTrigger` (Node, child of an Area2D) | scene | `event`, `actor` (for character events), `item`, `fire_on` (enter, exit, click), `player_group`, `repeat_after_ms` | |
| `KreateDialogBox` (Control) | scene | default UI: lines, portraits, option list; replaceable | `picked(i)` |
| `KreateEditorPlugin` (EditorPlugin) | editor | adds the importer, inspector plugin, dock, debugger plugin | |
| `KreateInspector` (EditorInspectorPlugin) | editor | `_can_handle` actors and triggers; `_parse_property` swaps `character`, `event`, `item` for pickers filled from the story, and adds the read-only "What answers" box | |
| `KreateDock` (EditorDock) | editor | Events, Cast and Log tabs (editor_ui.txt) | |
| `KreateDebugger` (EditorDebuggerPlugin) | editor | event log from the running game; pushes reloaded stories | |

The director is an autoload because story state spans levels (Pip's wave on the pier matters
at the market). It allocates once, at startup, from the story's limits.

**Runtime flow.**

- **Start.** The player enters the gate's Area2D; `body_entered(body: Node2D)` reaches the
  trigger, which checks `player_group` and `repeat_after_ms` and calls
  `Kreate.send(&"market.enter", &"", &".square")`. Dispatch picks `square`; `send` returns
  `started` and the game freezes player input until `run_finished`. Clicking Wren arrives
  through `input_event(viewport, event, shape_idx)` on her Area2D, or the player controller
  calls `actor.interact()`; both send `talk(market.wren)`.
- **Speak.** Each line carries its speaker path, cue and line ID. The director looks up the
  registered actor for the speaker and emits its `spoke`: a bubble at `bubble_anchor`, the
  animation named after the cue if `animation_player` has one (`sharp`), the clip
  `res://voice/<lang>/<line_id>.ogg` on `voice_player`. The `line` signal also reaches the
  dialog box (narration and off-scene speakers have no actor).
- **Choose.** `options` carries the titles; the box calls `Kreate.pick(i)`.
- **Act.** `bind_routine(&"market.give")` at startup marks a host routine bound; its calls
  arrive as `host_call(routine, arguments)` with items as `&".pepper"`, and its fallback rows
  are skipped. Engine facts go in as qualities before the event (`set_value("hour", 14)`).
- **State.** `get_value("market.feud")`, `set_value("coins", 7)`, by the script's paths.
  `save_state()` gives the Screenplay+ state (plus the run's event item) as bytes for the
  game's save file; `load_state` reads it back with Screenplay+'s patch rules (§1.5).

```zig
// sketch (plugin_sketch.zig): the trigger's body_entered handler
pub fn onBodyEntered(self: *KreateTrigger, body: *Node2D) void {
    if (self.fire_on != .enter or !body.isInGroup(self.player_group)) return;
    _ = director().send(self.event, self.actorCharacter(), self.item);
}
```

## 4. Who does what

**Writer** (never programmed; works in the `.krt` files and the Kreate dock):

1. Open `market/wren.krt` (Kreate dock, Cast tab, "Open"; or any text editor).
2. Write the conversation `area wren_stall … end area`.
3. Inside `character wren`, write `on talk: wren_stall`. Save.
4. Godot reimports; the dock's Events tab shows `talk  market.wren  wren_stall  node Wren`.
5. **Try** on that row plays it in the Log tab against a copy of the state; nothing changes.
6. If the row says "no node", select Wren's sprite in the Scene dock, and in the Cast tab
   choose "This node is [market.wren - Wren]" and **Link**: a KreateActor child is added (one
   undoable action through `EditorInterface.get_editor_undo_redo()`). No paths are typed.
7. A story beat that should cut in on several characters (the standoff): write its area, then
   put its name first in each character's `on talk` line.

**Level designer** (works in the scene and the inspector):

1. NPC: add a KreateActor child (Add Child Node, or the Cast tab); pick **Character** from the
   dropdown; point Bubble Anchor, Animation Player, Voice Player.
2. Zone: Area2D + CollisionShape2D + KreateTrigger; pick **Event** (`market.enter (Spot)`),
   then **Item** (`.square`, listed from `kind Spot`), Fire On Enter.
3. Bark zone: an Area2D under Oskar with a KreateTrigger; Event `near`, **Actor**
   `../../KreateActor`, Repeat After Ms 20000.
4. A new zone: add an item to `kind Spot` in `market/events.krt`, the one file designers edit,
   then place the trigger. Until someone writes its `on` line, the dock says "nothing answers".
5. Read the dock's Checks: every trigger names a declared event and item; every speaker that
   the scene's events can reach (through `on` lists and `go`) has a node in this scene.

## 5. Safety

| Change | Detected when | Shown how |
|---|---|---|
| Area renamed, moved or deleted | compile (import): `on` lists name areas | unresolved name at the `on` line, in the dock and the Output panel; scenes untouched |
| Card or option renamed | never outside the script | nothing to show: no node names one |
| Character renamed or moved to another folder | import (open scene re-checked), scene load in the editor; at run time `send` can't resolve it | configuration warning on the actor (`_get_configuration_warnings`): "market.wren is gone; market.wren_spice has its name line K72YX [Fix]"; a "Check all scenes" button scans every `.tscn` |
| Character deleted | compile: its spoken lines and `on` lines fail; then as above | errors at each line; actor warning |
| Event renamed or deleted | import, scene load; run time `unknown_event` | trigger warning; red entry in the Event picker; Log tab |
| Spot item renamed | import, scene load | trigger warning; red Item picker |
| Node renamed or moved in the scene | nothing breaks: identity is a property, not the node name | none needed |
| NPC node deleted while its character speaks in a reachable answer | scene save (dock Checks) | "hilde speaks in standoff, reachable from Gate; no node here"; at run time her lines show without a bubble |
| Two actors with one character in a scene | scene load | warning on both; the director registers the first, logs the second |
| `.krt` moved within its folder | never: no line names a file | none |
| An answer pile with nothing to draw | run time | `send` returns `unanswered`; Log tab says why each area was skipped |
| A bark area gets an option or a move | compile | error at that line |
| Two `on` lines for one key | compile | error quoting both places |

## 6. Iteration

- **In the editor.** Saving a `.krt` (in Godot, with `krt` in the textfile extensions setting,
  or outside) triggers a scan and reimport. The importer recompiles the folder; on errors the
  previous `KreateStory` stays and the errors go to the dock with file and line. On
  `resources_reimported` the dock, inspector pickers and actor warnings refresh.
- **While the game runs from the editor.** `KreateDebugger` sends the new bytes
  (`send_message("kreate:reload", [bytes])`); the director (`EngineDebugger.
  register_message_capture("kreate", …)`) swaps between steps: save state, load the story, load
  state, with Screenplay+'s patch rules. A current area that is gone stops the run. The next
  event uses the new `on` lists, so re-ranking Wren's conversations shows on the next click.
- **Exported game.** No reload; the compiled story ships as a resource.

## 7. Pros

- **The scene never names a conversation.** Areas and cards can be renamed, split, merged and
  reordered without touching a scene; the contract is events, characters and items, all
  declared and typed, and all checked at import.
- **One line answers "what does Wren say now?"**, in Wren's file, in order; no priority
  numbers, no ties, and the Log tab says why each area was skipped.
- **Writers link an NPC themselves**: one `on` line, and at most one Link click in the dock.
- **Story beats cut across characters and places** (the standoff from three triggers) with
  the pile rule that already exists; a used-up beat steps aside by itself.
- **Barks fit the card model** with one rule (one card, no options) and play beside a waiting
  conversation without breaking its state.
- **Static checks**: which speakers this scene's triggers can reach. LL(2), no new token.

## 8. Cons

- **Three keywords** (39 in all) and a new concept between runs: the answer pile and "would
  draw", which writers must learn ("an area with nothing to play is skipped").
- **Lists are central.** A beat that cuts into five characters means five edits, and popular
  characters' `on` lines collect merge conflicts. Distributed `on` lines in areas would avoid
  that but lose the single order (rejected, open question 1).
- **Indirection for designers**: they pick an event, not a conversation, and need the editor
  runtime (the inspector box, Try) to see what plays.
- **The market loses its menu walk** (§2); `go` between conversations still works if wanted.
- **Moving a card to another area** (the standoff) changes its lines' owner; their IDs may not
  survive `kreate lines`.
- **Busy events** need a policy; a fallback answer can't say who was clicked.

## 9. Checked and unsure

Checked in the 4.7 class reference: `EditorImportPlugin` (`_import(source_file, save_path,
options, platform_variants, gen_files)` and its getters), `EditorPlugin.add_import_plugin`,
`add_inspector_plugin`, `add_debugger_plugin`, `add_dock(EditorDock)` (`add_control_to_dock`
is deprecated), `EditorInspectorPlugin._can_handle`/`_parse_property`, `EditorProperty`,
`EditorFileSystem.resources_reimported`/`reimport_files`, `EditorInterface.get_editor_undo_redo`,
`Node._get_configuration_warnings`, `Area2D.body_entered(body: Node2D)`,
`CollisionObject2D.input_event(viewport, event, shape_idx)`, `PROPERTY_HINT_ENUM_SUGGESTION`,
the `docks/filesystem/textfile_extensions` setting; debugger messages only from the example.

Unsure:

- gdzig is **not marked a fork** of godot-zig on GitHub; it shares contributors. Lineage only.
- gdzig has **no wrapper for `editor_add_plugin`** (the GDExtension interface has it). Fallback:
  a three-line GDScript `plugin.gd` that instantiates the Zig `KreateEditorPlugin`.
- Whether gdzig binds the editor virtuals (`_parse_property`, `_import`,
  `_get_configuration_warnings`) by name as it does `_enterTree`: assumed, not checked.
- Pickers: gdzig's property hint is fixed at registration, so the story's lists come through
  the inspector plugin, not `PROPERTY_HINT_ENUM_SUGGESTION`; `_validate_property` would be
  simpler if gdzig forwards it.
- `EditorDock` is marked experimental in 4.7.
- A folder-wide importer (one `story.krt` resource built from sibling files, reimported via
  `reimport_files` when a sibling changes) is plausible but unverified; Godot imports per file.
- `.tscn` details: `;` comments and the header without `load_steps` are from memory.
- `character_key` assumes `kreate lines` keeps a character's name-line ID when the character's
  path changes; the lock matches per owner, so it may not.

## 10. Open questions

1. Should areas also be allowed to say `on talk wren` themselves (a storylet dropping in without
   editing a list), with a rank word for the order? This draft says no: one list, one order.
2. A move that hands over to the next answer after a beat (`pass`: the standoff, then Wren's
   stall in the same click)? One keyword; today the player clicks again.
3. Should a fallback answer know who was clicked (`@event_character()` needs characters as
   values, which Screenplay+ avoids)? Host routines that move a character have the same need.
4. Busy events: drop (this draft) or a director queue of, say, 4, replayed after `finish`?

## 11. Combining with the other ideas

- **With a (script names node).** a's binding of a character to a node handle (`%Wren`, a
  group) can replace the actor's `character` property: a says who is who, c says what plays.
- **With b (node names dialog).** b's importer, dock, inspector pickers and actor component are
  the parts c needs too. A combined plugin offers one talk component whose payload is "an event
  (recommended)" or "a conversation (direct link)", the latter calling `start(path)` for
  prototypes and cutscenes; the dock's safety checks cover both.
