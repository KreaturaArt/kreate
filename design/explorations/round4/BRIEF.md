# Round 4 brief: cards.md vs Screenplay+, and linking dialogs to Godot nodes

Made on 2026-11-29. The maintainer prefers the **Screenplay+** draft
([round3-drafts/screenplay-plus/](../round3-drafts/screenplay-plus/DRAFT.md)) and wants:

1. a detailed comparison of today's [cards.md](../../cards.md) with Screenplay+ only;
2. three ideas for a **Godot integration built with gdzig** (Zig bindings for Godot 4's
   GDExtension API, a fork of godot-zig), each saying how Screenplay+ could be adjusted so
   that linking a character's dialogs to a node in the engine is easy for **writers** and
   **level designers**. Ideally writers can link dialogs themselves.

## Context every agent needs

- [goals.md](../../../goals.md): the language rules (line-independent lexing, sigil-prefixed
  lines, explicit nesting, LL(k ≤ 3), Zig's choices). Any adjustment must keep them or name
  the exact goals.md change.
- [cards.md](../../cards.md): today's reference design.
- Screenplay+: `round3-drafts/screenplay-plus/DRAFT.md`, its samples, and its showcase story
  `showcase/` (harbour level: `harbour/mara.krt`, `harbour/pip.krt`; market level:
  `market/square.krt`, `wren.krt`, `oskar.krt`, `hilde.krt`; German in `showcase/l10n/`).
- kreate's runtime is written in Zig (TigerStyle: static allocation, explicit limits, no
  recursion). The Godot plugin is a GDExtension written in Zig with gdzig. A GDExtension can
  register node classes, resources, resource loaders/importers and, at the editor
  initialization level, editor plugins (docks, inspector plugins, import plugins). Check
  Godot 4 API names you use against the official docs; mark anything uncertain.
- The game has levels (Godot scenes) with several characters each, and many short
  conversations the game starts (the player clicks or walks up to an NPC), plus speech
  bubbles, portraits and voice-over that need to know which node is speaking.

## What an integration must cover

1. **Start:** a node (an NPC, a trigger zone, a sign) starts the right conversation.
2. **Speak:** a spoken line `wren: (sharp) | …` reaches the node that is Wren (bubble
   position, animation for the cue, camera, voice clip by line ID).
3. **Choose:** options reach the UI; the pick goes back.
4. **Act:** the story asks the engine to do things (host routines: play a sound, move a
   character, give an item) and reads engine facts (host values) where needed.
5. **State:** the game reads and writes story state (quest flags, `mara.trust`) and saves and
   loads it with the scene.
6. **Safety:** a renamed node, a renamed area, a deleted character, a moved file: what breaks,
   when is it detected (writing time, import, scene load, run time), and how is it shown?
7. **Iteration:** editing a `.krt` while the editor or game runs (re-import, hot reload).
8. **Who does what:** the writer's steps and the level designer's steps, concretely, with the
   editor UI they touch. Writers who never programmed must be able to link a conversation to
   an NPC themselves.

## The three ideas (one agent each)

| Slug | Idea | Who points at whom |
|---|---|---|
| `a-script-names-node` | **The script names the node.** Writers bind characters and conversations to engine handles in the `.krt` itself (e.g. a stable node ID, a Godot unique name `%Wren`, or a group), and say what starts a conversation. The plugin resolves the names when a scene loads and validates them in the editor. Level designers only give nodes the agreed name or ID. | script → scene |
| `b-node-names-dialog` | **The node names the dialog.** The plugin adds node classes (e.g. an actor component holding a character, a talk component holding a conversation), a `.krt` importer producing a story resource, inspector dropdowns filled from the compiled story, and a Kreate dock where writers browse the cast and conversations and link them to the selected node (or drag them onto it). The script stays engine-free but declares its public entry points. | scene → script |
| `c-events-story-decides` | **The engine sends events, the story decides.** Nodes only carry an identity (which character they are) and emit game events (talked to, entered zone, used item); the script declares those events and its piles decide what plays, across areas and characters (a storylet dispatcher). Level designers place trigger nodes and pick an event from the story's declared events; writers bind conversations to events in the script. | both → shared events |

Each idea should also say how its adjustments would combine with the other two ideas, if at
all (they are not exclusive).

## Deliverables for an idea agent (in `round4/<slug>/`)

1. `NOTES.md`, at most ~350 lines:
   - the idea in three sentences;
   - the Screenplay+ adjustments: exact rules and grammar lines, keyword cost, goals.md
     changes (section, old → new) or "none";
   - the engine side: the gdzig classes (names, what they hold, signals), the importer or
     loader, the editor plugin parts, the runtime flow for start / speak / choose / act /
     state, with short Zig sketches (plausible gdzig style, marked as sketches);
   - the writer's workflow and the level designer's workflow, step by step, naming the
     editor UI;
   - safety (point 6 above) as a table: change → detected when → shown how;
   - iteration (point 7);
   - pros, cons, open questions, and how it combines with the other two ideas.
2. `market/`: the Screenplay+ market level (`square.krt`, `wren.krt`, `oskar.krt`,
   `hilde.krt`, plus Pip's lines if they change) rewritten with this idea's adjustments; keep
   the text and behaviour, change only what the idea needs. Plus `cast.krt` or `story.krt` if
   the idea touches them.
3. `godot/`: what the level designer sees: a `.tscn` excerpt of the market scene with the
   kreate nodes and properties set, and a text sketch of the editor UI (dock, inspector) as
   ASCII. Optional: `plugin_sketch.zig`, ≤ 150 lines, the main classes as a gdzig sketch.
4. `summary.json`, valid JSON:

```json
{
  "slug": "a-script-names-node",
  "name": "Script names the node",
  "pitch": "two sentences",
  "who_links": "one sentence: who makes the link, where",
  "krt_changes": [{"change": "short name", "example": "one or two .krt lines", "cost": "keywords, rules"}],
  "engine_parts": [{"name": "class or plugin part", "role": "one sentence"}],
  "writer_steps": ["step", "…"],
  "designer_steps": ["step", "…"],
  "safety": [{"change": "node renamed", "detected": "scene load", "shown": "dock lists unresolved names"}],
  "pros": ["…"],
  "cons": ["…"],
  "combines": "two sentences on combining with the other ideas",
  "goals_changes": [{"section": "…", "change": "…"}],
  "keywords_added": ["…"],
  "unsure": ["…"],
  "market_main": "market/<file to read first>",
  "tscn": "godot/<file>",
  "ui": "godot/<file>"
}
```

## Rules

- Write only into your own `round4/<slug>/` folder. Never edit goals.md, cards.md or the
  drafts. Don't commit.
- Code lines in `.krt`, `.zig` and `.md` at most 100 columns (Screenplay+ exempts text lines).
- No parser and no Godot build exist: say that the work is checked by reading only.
- Write plainly: short sentences, no filler. The reader is the maintainer, who has to choose.
