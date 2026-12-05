# Round 5 brief: the combined design, and how many files a level should have

Made on 2026-11-29. The maintainer chose to combine the round-4 Godot ideas into one design
on top of Screenplay+, and asks whether a level should be one `.krt` file holding several
characters instead of many small files.

## Inputs (read these first)

- [goals.md](../../../goals.md) and [cards.md](../../cards.md).
- Screenplay+: [DRAFT.md](../round3-drafts/screenplay-plus/DRAFT.md), its showcase story
  (`showcase/`: harbour and market levels, `l10n/`), its samples.
- Round 4: [BRIEF.md](../round4/BRIEF.md), the comparison
  [compare/COMPARISON.md](../round4/compare/COMPARISON.md), and the three ideas with their
  NOTES.md, market rewrites and Godot sketches:
  [a-script-names-node](../round4/a-script-names-node/NOTES.md),
  [b-node-names-dialog](../round4/b-node-names-dialog/NOTES.md),
  [c-events-story-decides](../round4/c-events-story-decides/NOTES.md).

## Task 1: the combined design

One design, Screenplay+ plus:

- **From A, identity:** a character names its node group in its own declaration (A's
  `actor "Wren"`); level scenes hold only Godot groups, no kreate classes or properties on
  NPCs. Non-character handles (zones, signs) as A or C did them; pick one and say why.
- **From C, dispatch:** the engine sends typed events (talk, enter zone, near, used item); the
  script answers with `on` lists in priority order (`on talk: standoff, wren_stall` inside the
  character); the first area that would draw a card starts; barks. This replaces A's
  one-area-per-(event, target) rule.
- **From B, the editor:** the Kreate dock (browse cast, conversations, events; link a
  character to the selected node, which only sets the group; show unresolved and unanswered
  items), the importer, the inspector help, the debugger/log tab. B's `public` and `# id:`
  only if the combination still needs them (scenes no longer store conversation links, so
  maybe not); decide and justify. Stable IDs for characters and events can come from
  `lines.lock`.

Resolve every overlap: one keyword for each idea (`on` appears in A and C), one way to name a
zone, one place where the link lives. Cover start, speak, choose, act, state and saves,
renames and deletes, hot reload, and the writer's and level designer's steps (round 4 brief,
"What an integration must cover"). Keep goals.md's rules or name the exact change.

## Task 2: several characters in one file, one file per level?

Screenplay+ already lets a file hold any number of declarations (files in a folder share its
scope), so several characters in one file is legal today. The real question is the
convention and whether a level should be a single file. Compare at least these layouts:

1. **File per character** in a level folder (Screenplay+'s convention): `market/wren.krt` …
2. **One file per level, in a level folder:** `market/market.krt` holds the square and all
   merchants; the folder can later be split without any change to names.
3. **The file is the level:** `market.krt` at the story root is itself the namespace
   `market` (Zig's "a file is a struct"), no level folders. This changes Screenplay+'s rule
   "a folder is a namespace, no line names a file".
4. Any better variant you find (e.g. a level file plus optional per-character files).

For each, state clearly the implications, and **especially for the gdzig integration**:

- what Godot imports (Godot imports per file): the import unit, the resource each import
  produces, how a story made of several files is compiled (importer per file plus a story
  resource, or a `ResourceFormatLoader` for the story, or something else), dependency
  tracking and reimport order, and what is verified versus assumed about gdzig and Godot 4.7;
- the mapping between a level scene (`market.tscn`) and its dialog file(s): one to one,
  discoverable, what the dock shows, what a scene needs to load;
- hot reload: what recompiles when one character's line changes, how fast, what a running game
  keeps (state, the waiting `ask`);
- what the dock writes when a writer links a character (the `actor` line lands in which file);
- cross-level references (Pip from the harbour joining the market; global qualities like
  `coins`), which every layout must keep working;
- writers: navigation in a long file (outline, folding), search, merge conflicts when two
  writers work on one level, git blame and review, file length (does any cards.md limit bite);
- translation and voice-over: line IDs in `lines.lock` must survive moving a character between
  files; per-character scripts for voice actors can be generated in any layout;
- goals.md: which layout needs a goals.md change, with the exact old → new text.

End with a recommendation and say what would make you change it.

## Deliverables (in `round5/`)

1. `DRAFT.md`, standalone, at most ~500 lines:
   - the design in five sentences;
   - what comes from Screenplay+, A, B, C, and what is new, as exact rules with grammar lines;
   - keywords (count, added, removed) and the goals.md changes (section, old → new);
   - the engine side: gdzig classes, importer or loader, editor plugin parts, signals, runtime
     flow, with short Zig sketches marked as sketches; what is verified about gdzig and what
     needs a spike;
   - the writer's and the level designer's steps, naming the editor UI;
   - safety table (change → detected when → shown how), hot reload;
   - the file layout study (task 2) with an implications table and the recommendation;
   - pros, cons, unsure.
2. `story/`: the showcase story (harbour and market levels) in the combined design, laid out
   in your **recommended** layout; `story-alt/`: the market level in the strongest
   alternative layout, so both can be compared on the same content. Keep text and behaviour
   from Screenplay+ (C's behaviour changes to the market are fine if the design needs them;
   list them).
3. `godot/`: `market.tscn` excerpt, `editor_ui.txt` (ASCII: dock, inspector, log), and
   `plugin_sketch.zig` (≤ 200 lines: the importer or loader for your layout, the actor
   resolution, the event dispatch call, signals).
4. `summary.json`, valid JSON:

```json
{
  "name": "…",
  "pitch": "two or three sentences",
  "parts": [{"from": "Screenplay+ | A | B | C | new", "what": "short", "example": "1-3 .krt lines or empty", "why": "one sentence"}],
  "dropped": [{"what": "…", "from": "A | B | C", "why": "…"}],
  "keywords": {"count": 0, "added": [], "removed": []},
  "goals_changes": [{"section": "…", "change": "…"}],
  "flow": [{"step": "start | speak | choose | act | state | save | rename | hot reload", "how": "one or two sentences"}],
  "engine_parts": [{"name": "…", "role": "…", "status": "verified | assumed | needs spike"}],
  "writer_steps": ["…"],
  "designer_steps": ["…"],
  "safety": [{"change": "…", "detected": "…", "shown": "…"}],
  "layouts": [{"name": "…", "tree": "a few lines of file tree", "verdict": "recommended | alternative | rejected", "pros": ["…"], "cons": ["…"]}],
  "layout_matrix": [{"aspect": "…", "values": {"<layout name>": "one sentence"}}],
  "layout_recommendation": "three or four sentences, including what would change it",
  "gdzig_implications": ["one sentence each, the most important first"],
  "pros": ["…"],
  "cons": ["…"],
  "unsure": ["…"],
  "files": {"story_main": "story/…", "alt_main": "story-alt/…", "tscn": "godot/…", "ui": "godot/…", "zig": "godot/…"}
}
```

`layout_matrix` must cover at least: import unit, story compile, scene ↔ file mapping, hot
reload scope, where the dock writes, cross-level references, merge conflicts, navigation,
moving a character, line IDs, goals.md change.

## Rules

- Write only into `round5/`. Never edit goals.md, cards.md, the drafts or round 4. Don't
  commit.
- Code lines in `.krt`, `.zig` and `.md` at most 100 columns (text lines are exempt in
  Screenplay+).
- No parser and no Godot build exist: say the work is checked by reading only. Verify Godot
  4.7 API names against docs.godotengine.org and gdzig against github.com/gdzig where you rely
  on them; mark the rest as assumed.
- Plain, short sentences. The reader is the maintainer, who has to choose.
