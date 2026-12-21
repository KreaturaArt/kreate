# The Wax Road: the authoring workflow for a Zig core

This sample is a small card game seen from its story folder. It shows how a team
writes a game whose rules live in a Zig core: the story is in kreate, the cards in
Ziggy, and the rules in Zig. The workflow is the one the spec settles on (spec §20,
decision 40): **the schemas are the contract, and the programmers own them.**

The game is a walk down a dark road with a deck of animal cards. Between fights,
the core picks events. In a fight, the player plays against Hollis, a chandler who
keeps the table and comments on every sacrifice. Candles are the player's lives.

No kreate runtime or command line exists yet. The scripts parse with
tree-sitter-kreate and the Ziggy files pass stock `ziggy check`. The commands,
the Zig snippets and the test results below are what the spec describes, checked
by reading only.

## 1. Who owns what

Owner means who changes the file. Everyone reads every file.

| File | Owner | What it is |
|---|---|---|
| `game.ziggy-schema` | programmer | the moments the core sends and the data each carries, the kinds of stop (an enum schema, spec §3.6.5) |
| `cards.ziggy-schema`, `outcomes.ziggy-schema`, `events.ziggy-schema` | programmer | what a card, an outcome, an event holds |
| `host.krt` | programmer | every `extern` the core implements, typed (§4.4.7, §4.5.7–8) |
| `cards.ziggy`, `outcomes.ziggy`, `events.ziggy` | card designer | the cards, what each choice does, which events the core may start |
| `story.krt`, `map/map.krt`, `table/table.krt` | writer | everything the player reads and hears |
| `tests/*.krtest` | writer | story tests (§11.2), typed or recorded |
| `cast.ziggy` | artist | portraits, colours, voices, the cues a character has |
| `story.ziggy` | lead | the manifest: start area, languages, option length |
| `l10n/` | `kreate lines`, the localisation lead | line IDs, catalogs (§10); not in this sample |

The core, its `build.zig` and its tests are the programmers'. The Zig bindings
are generated and never checked in.

A `CODEOWNERS` file makes the contract a review step:

```text
/story/*.ziggy-schema   @programmers
/story/host.krt         @programmers
/story/*.ziggy          @designers
/story/**/*.krt         @writers
/story/cast.ziggy       @artists
```

## 2. The game's repository

This folder is `story/` in the game's repository:

```text
game/
    build.zig              the core, and kreate.addStory for the story
    mise.toml              zig, kreate and ziggy pinned
    core/src/
        main.zig           the game loop: map, fights, deck
        host.zig           implements the Host functions of host.krt
    story/                 this folder
```

## 3. Setting up, once (programmer)

1. `kreate init story` writes the tool files' schemas from kreate's templates
   (`cast.ziggy-schema`, `story.ziggy-schema` here) and a pre-commit hook that runs
   `kreate lines` (§11.4.1).
2. Add kreate's step to `build.zig` (§11.4.2). It runs `kreate build` and
   `kreate bind --zig` into the build cache, and gives the core one module:

   ```zig
   const story = kreate.addStory(b, .{
       .root = b.path("story"),
       .strict = optimize != .Debug,
   });
   core.root_module.addImport("story", story);
   ```

3. Pin the tools in `mise.toml` (`zig`, `kreate`, and `ziggy` 0.3.0), so everyone
   runs the same versions.
4. CI runs `kreate check`, `kreate test`, `kreate lines --check`,
   `kreate import --check` and `zig build test`. Every command fails the build on
   an error (§11.4.1).
5. Every editor runs kreate's language server. It serves `.krt`, `.ziggy` and
   `.ziggy-schema` files and forwards plain Ziggy requests to Ziggy's own server
   (§3.6.10).

## 4. The Zig side

The core sends moments, starts events and implements `Host`. The bindings give it
the story's enums, the schemas' types, a `Level` enum, typed text reads and a
`happen` typed by each moment's data (§11.3.3):

```zig
const story = @import("story");

// Every Host function is optional: one the core doesn't declare is unbound, and
// the fallback in host.krt runs. A declared one with the wrong name or
// parameters fails to compile.
pub const Host = struct {
    pub fn gold(game: *Game) i64 {
        return game.gold;
    }

    pub fn affords(game: *Game, outcome: story.OutcomeId) bool {
        const entry = game.story.data(.outcomes).get(outcome);
        return game.gold >= entry.cost_gold and game.candles > entry.cost_candles;
    }

    pub fn apply(game: *Game, outcome: story.OutcomeId) void {
        const outcomes = game.story.data(.outcomes); // the parsed outcomes.ziggy
        const entry = outcomes.get(outcome);
        game.gold -= entry.cost_gold;
        game.gold += entry.gain_gold;
        game.candles -= entry.cost_candles;
        for (entry.cards_given) |kind| game.deck.add(kind);
        game.resume_story_after_animation();
    }
    // hollis_places, candles and deck_count are unbound for now: their
    // fallbacks run.
};
```

The core never parses the data itself. It reads the documents kreate loaded, so a
`set_data` balance patch, or a hot reload, reaches the core and the story at once
(§11.3.4). The core also does these things:

- It sends its moments with their data: `story.happen(.card_sacrificed, .{ .spent = .owl })`.
  The struct is the moment's type from `game.ziggy-schema`, so a misspelled or missing
  setting fails at `zig build`.
- It chooses Hollis's opening card and sends it:
  `story.happen(.fight_begins, .{ .opening = .stoat })`.
- It names the loaded level with `story.set_level(.map)` or `story.set_level(.table)`
  (§8.9).
- It picks an event from `events.ziggy`. It keeps those whose area
  `would_draw`, picks one by weight with its own random numbers, and starts the
  area (§11.1.1).
- Before the event that begins an attempt, it calls `seed(attempt_seed)`
  (§11.3.5).
- It writes one save: its own state and the bytes of `save_state()` (§11.3.6).

The abilities in `cards.ziggy-schema` (`union Ability`) are the core's rules. The
core switches on them exhaustively, so a new ability doesn't build until the core
implements it.

## 5. A new card, from data to line

This walk-through adds the lantern moth. Its result is already in this folder,
marked in each file.

**1. The card designer adds the card** in `cards.ziggy`: one new key, and that
key is its item.

```ziggy
"lantern_moth": .{ .name = "Lantern Moth", .plural = ["lantern moth", "lantern moths"],
                   .cost = 1, .power = 1, .health = 1, .ability = .light_candle },
```

The editor completes the fields from the schema. `.light_candle` already exists,
so the programmers have nothing to do. The card is now in the game: the core
plays it, and Hollis's generic remark covers it (`{spent.name} goes quietly.`: the
item reads its own entry, §3.6.2). A new card never needs a writer to ship.

**2. The designer adds an event that gives it.** That is an outcome in
`outcomes.ziggy`:

```ziggy
"take_lantern_moth": .{ .cost_gold = 0, .cost_candles = 0, .gain_gold = 0,
                        .cards_given = [.lantern_moth] },
```

And an event in `events.ziggy`, keyed by the area it starts (§3.6.8):

```ziggy
"map.moth_glade": .{ .kind = .event, .weight = 1 },
```

The link now reports `map.moth_glade` as missing, in `events.ziggy` and as you
type. That error is the writer's to-do.

**3. The writer writes the event** in `map/map.krt`:

```krt
area moth_glade @event

card glade
    | Moths circle a lantern hung from a dead branch. One of them glows.

    do ? Take the lantern down
        apply(.take_lantern_moth)
        | The glowing moth settles on your deck.
        | You hold {card_count(.lantern_moth, deck_count(.lantern_moth))} now.
    do ? Leave it burning
end card

end area
```

The file has one more choice, which sells the lantern. The editor completes
`apply(.` with the items of `OutcomeId` only, because the parameter is typed.
Hovering `.lantern_moth` shows the card's data.

**4. The writer gives the card its own line** at the table, in `table/table.krt`,
above the generic remark:

```krt
card lantern_moth_spent
    needs spent == .lantern_moth
    hollis: (hushed) | Put out the light, then. See how you play in the dark.
end card
```

The cue `(hushed)` must be listed in `cast.ziggy`. The editor completes the cues
from it.

**5. The writer plays it and records a test.** Run
`kreate play --start map.moth_glade`. Extern routines are recorded, and extern
functions give their fallbacks. Pick the choice, type `resume` for the waiting
`apply`, then try the table:

```text
> level table
> seen table.sacrifice.first
> send happen(.card_sacrificed, spent = .lantern_moth)
> save-test lantern_moth
```

`save-test` writes [tests/lantern_moth.krtest](tests/lantern_moth.krtest): the
commands as typed, and an `expect` for every line, menu and host call (§11.4.3).
On a fresh profile the first sacrifice is the tutorial line, so `seen` passes it
first (§11.2.3).

**6. Commit.** The pre-commit hook gives the new texts line IDs (`kreate lines`):
the card's name and plural, the event's lines and titles, Hollis's line. CI checks
the rest.

**When the programmers are needed:**

- a new **ability**: a case of `union Ability` in the schema, and its rule in Zig;
- a new **moment** the core sends, or new data it carries: a case of `Moment` in
  `game.ziggy-schema`, or a field of its struct;
- a new **hook**: a line in `host.krt`, and an implementation in `host.zig`.

These steps wait for a programmer's review, because the core has to implement
them anyway. A new card, outcome, event or line never does.

## 6. The daily loop

- **Writers** iterate in `kreate play`, or in the game: `zig build run` builds the
  dev core, and `kreate watch` hot-reloads every saved `.krt`, data, schema or tool
  file into it (§11.3.7). The dev build's console takes the same commands as
  `kreate play`, and the core answers the externs (§11.3.8).
- **Card designers** tune numbers in the running game. A saved `cards.ziggy` or
  `outcomes.ziggy` reloads, and titles that read a price update with it.
- **Programmers** run `zig build test`. It runs the core's tests and
  `kreate test`.

## 7. How breakage is caught

| What breaks | Caught by | When |
|---|---|---|
| an item, path, cue or area that doesn't exist | link errors, shown by the language server | as you type; `kreate check` in CI |
| a schema renames a field or a case | link errors in `.krt` and `.ziggy` files, Zig compile errors | `zig build`, CI |
| a new ability without its rule | the core's exhaustive `switch` | `zig build` |
| a hook renamed or retyped in `host.krt` | the bound `Host` function fails at comptime | `zig build` |
| a moment's setting misspelled, of the wrong type, or missing from an answering area | link errors in `.krt` and `.krtest` files, a Zig compile error in `happen` | as you type; `zig build` |
| a level folder or a text field renamed | Zig compile errors (`story.Level`, `story.text`) | `zig build` |
| a hook the core doesn't implement yet | listed as unbound; its fallback runs | `kreate check`; refused by `kreate build --strict` |
| an event area no `events.ziggy` key names | listed by the dock and `kreate check` | `kreate check`; refused by `--strict` |
| text without a line ID, a broken translation | `kreate lines --check`, `kreate import --check` | pre-commit, CI |
| a test whose lines changed | `kreate test` | CI |

## 8. Translation

The writers and designers never run a translation tool (§10.3.5). The pre-commit
hook gives every line, title and marked data field a line ID. A localisation
lead runs `kreate export de` for the translation office, and `kreate import` for
what comes back. Each card's name and plural arrive as units, with the 16
code-point limit of `/// kreate: text 16` and their owner (`cards.lantern_moth`).
The core's UI reads the same translated name with
`story.text(.cards, .lantern_moth, .name)`, so the card's banner and Hollis's line
agree (§11.1.9, §11.3.3).

## 9. Release and patches

- A release build runs `kreate build --strict` (the `build.zig` step's `strict`
  option). It refuses fuzzy lines, unbound hooks and event areas no table names
  (§11.4.1).
- A balance patch replaces `cards.ziggy` or `outcomes.ziggy` with `set_data`. It
  must keep the same keys, as the keys are items (§3.6.9).
- A new card is a new build. Saves hold items by name, so old saves still load. A
  name a patch removed is dropped and reported by `load_state` (§8.11.5).

## 10. What the sample covers

- keyed maps as enums (`/// kreate: enum CardKind` on `$ = {:}Card`), and items
  in data (`/// kreate: item CardKind` on `cards_given: []any`; `item NodeKind`
  on an event's `kind`), §3.6.3 and §3.6.5;
- items that read their own entry (`spent.name`, `.pay_ferryman.cost_gold`), §3.6.2;
- maps keyed by area and by character (`events.ziggy`, `cast.ziggy`), §3.6.8;
- an enum schema shared with the core (`game.ziggy-schema`), whose moments declare
  the data they carry (§3.6.5);
- waiting extern routines (`apply`, `hollis_places`), extern functions with
  fallbacks (`gold`, `candles`, `deck_count`, `affords`), and typed parameters on
  externs and the story's own functions (`card_count`, `lost`), §4.5.8;
- `@event` areas whose titles read prices from data;
- barks with event settings, a once-per-profile tutorial line, and a per-card line
  above a generic one;
- a profile that outlives attempts, and a level reset per attempt (`@reset(map)`);
- marked text and plurals in data (`kreate: text 16`, `kreate: plural`,
  `@plural_of`);
- the cast and the manifest beside their schemas;
- a test typed by hand
  ([tests/cardgame-workflow.krtest](tests/cardgame-workflow.krtest)) and one recorded
  with `save-test` ([tests/lantern_moth.krtest](tests/lantern_moth.krtest)), which
  uses `seen`.
