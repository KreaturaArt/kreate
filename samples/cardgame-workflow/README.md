# The Wax Road: the authoring workflow for a Zig core

This sample is a small card game seen from its story folder. It shows how a team
writes a game whose rules live in a Zig core: the story is in kreate, the cards in
Ziggy, and the rules in Zig. The workflow is the one the spec settles on (spec §20,
decision 40): **the schemas are the contract, and the programmers own them.**

The game is a walk down a dark road with a deck of animal cards. Between fights,
the core picks events. In a fight, the player plays against Hollis, a chandler who
keeps the table and comments on every sacrifice. Candles are the player's lives.

kreate's own tests play this sample, run its story tests and play it with a small Zig core
([test/bindings.zig](../../kreate/test/bindings.zig),
[test/card_texts.zig](../../kreate/test/card_texts.zig),
[test/cardgame_languages.zig](../../kreate/test/cardgame_languages.zig)).

## 1. Who owns what

Owner means who changes the file. Everyone reads every file.

| File | Owner | What it is |
|---|---|---|
| `game.ziggy-schema` | programmer | the moments the core sends and the data each carries, the kinds of stop (an enum schema, spec §3.6.5) |
| `cards.ziggy-schema`, `outcomes.ziggy-schema`, `events.ziggy-schema` | programmer | what a card, an outcome, an event holds |
| `tags.ziggy-schema` | programmer | the tags the scripts may use, such as `# length_max` (§3.7.3) |
| `grammar.ziggy(-schema)` | card designer and programmer | the forms of a card's name that a translated line may need (§10.1.7) |
| `ui.ziggy(-schema)` | writer and programmer | the game's own strings, which only the core shows (§18.15) |
| `host.krt` | programmer | every `extern` the core implements, typed (§4.4.7, §4.5.7–8) |
| `cards.ziggy`, `outcomes.ziggy`, `events.ziggy` | card designer | the cards, what each choice does, which events the core may start |
| `story.krt`, `map/map.krt`, `table/table.krt` | writer | everything the player reads and hears |
| `tests/*.krtest` | writer | story tests (§11.2), typed or recorded |
| `cast.ziggy` | artist | portraits, colours, voices, the tones a character has |
| `snippets.ziggy` | writer | the pieces of script that an event or a remark begins from, offered by every editor (§3.7.5) |
| `story.ziggy` | lead | the manifest: start area, languages, option length |
| `l10n/lines.ziggy`, `l10n/story.pot` | `kreate lines` | line IDs and the template of the catalogs, never edited by hand (§10.2) |
| `l10n/de.po`, `l10n/de/grammar.ziggy` | the localisation lead, by `kreate import` | the German (§10.3), and its forms of the cards' names |
| `l10n/de_AT.po` | the same | what Austria says its own way; the rest comes from the German (§10.3.3) |

The core, its `build.zig` and its tests are the programmers'. The Zig bindings
are generated and never checked in.

A `CODEOWNERS` file makes the contract a review step:

```text
/story/*.ziggy-schema   @programmers
/story/host.krt         @programmers
/story/*.ziggy          @designers
/story/**/*.krt         @writers
/story/cast.ziggy       @artists
/story/snippets.ziggy   @writers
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
   (`cast.ziggy-schema`, `snippets.ziggy-schema` and `story.ziggy-schema` here) and a
   pre-commit hook that runs `kreate lines` (§11.4.4). Git doesn't share hooks, so
   everyone who commits text runs it once.
2. Add kreate's step to `build.zig` (§11.4.2). It runs `kreate build` and
   `kreate bind --zig` into the build cache, and gives the core one module:

   ```zig
   const story = kreate.addStory(b, .{
       .root = b.path("story"),
       .strict = optimize != .debug,
   });
   core.root_module.addImport("story", story);
   ```

   Here `kreate` is `@import("kreate")`, the package in `build.zig.zon`. A changed,
   new or deleted file in `story/` builds the story again, and a story that doesn't
   link fails `zig build` with its diagnostics.

3. Pin the tools in `mise.toml` (`zig`, `kreate`, and `ziggy` 0.3.0), so everyone
   runs the same versions.
4. CI runs `kreate fmt --check`, `kreate check`, `kreate test`, `kreate lines --check`,
   `kreate import --check` and `zig build test`. Every command fails the build on
   an error (§11.4.1).
5. Every editor runs kreate's language server. It serves `.krt`, `.ziggy` and
   `.ziggy-schema` files, and has Ziggy's own module in it for what is plain Ziggy
   (§11.5).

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
    pub fn gold(game: *Game) i32 {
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

The core keeps the story as a field, `story: story.Bound(*Game, Host)`, and makes it
in place with `game.story.init(game, linked, memory)`. A release loads `linked` from
the embedded story, `kreate.load_trusted(story.image(), …)`, with `story.kreate` as
`kreate`; its memory is as long as `kreate.load_memory_bytes` says.

The core reads data in two ways, both with kreate's own Ziggy reader, so the core
and the story never read the same bytes differently (§11.3.4). The `Host` above reads
the documents kreate loaded (`story.data(.outcomes)`), so a `set_data` balance patch
or a hot reload reaches the core and the story at once. Its rules engine decodes
`cards.ziggy` into its own types instead (below). The core also does these things:

- It sends its moments with their data: `story.happen(.card_sacrificed, .{ .spent = .owl })`.
  The struct is the moment's type from `game.ziggy-schema`, so a misspelled or missing
  setting fails at `zig build`.
- It chooses Hollis's opening card and sends it:
  `story.happen(.fight_begins, .{ .opening = .stoat })`.
- It names the loaded level with `story.set_level(.map)` or `story.set_level(.table)`
  (§8.9).
- It picks an event from `events.ziggy`, whose keys are items of the bindings' `Area`. It
  keeps those whose area `would_play`, picks one by weight with its own random numbers, and
  starts the area: `story.start(.@"map.ferry")` (§11.1.1). A renamed area fails at
  `zig build`.
- Before the event that begins an attempt, it calls `seed(attempt_seed)`
  (§11.3.5).
- It records each pick as an action, for its replays: the option's place in the menu and
  its key (below, §11.3.6).
- It writes one save: its own state and the bytes of `save_state()` (§11.3.6).

The abilities in `cards.ziggy-schema` (`union Ability`) are the core's rules. The
core switches on them exhaustively, so a new ability doesn't build until the core
implements it.

### A card's rules text

The text under a card's art says what the card does with the numbers of the moment: "Deals 3
damage" once a buff is on it. Those numbers are the core's, and the words are the designer's.
So `rules` in `cards.ziggy` is a **text template** (`/// kreate: template CardText 120`,
§3.6.11): the designer writes the whole sentence with slots, and the core fills them each
time it shows the card.

```ziggy
.rules = "Flies past the card in its way. Spend it to draw {draws} {@plural(draws): card / cards}.",
```

The slots are the struct `CardText` of the schema, which the bindings give the core as a
type. The rules engine works them out where it works out everything else:

```zig
const CardText = story.data.cards.Card.CardText;

/// What the card would do if it were played now.
fn text_slots(card: *const Card, fight: Fight) CardText {
    var slots: CardText = .{
        .damage = @as(i32, card.power) + fight.buff,
        .draws = 0,
        .against_fliers = 1.5,
        .lit = fight.candle_burns,
        .leaves = 0,
        .summons = null,
    };
    switch (card.ability) {
        .none, .burrow => {},
        .flying => slots.draws = @as(i32, 1) + fight.omens,
        .light_candle => {
            slots.leaves = 1 + @as(i32, @intFromBool(fight.omens > 0));
            slots.summons = .moth;
        },
    }
    return slots;
}
```

The core shows the text with the **texts** of the linked story (§11.1.11). They need no
story, so the deck menu, a shop or a test shows cards while none runs:

```zig
const texts: story.Texts = try .init(linked);
var rendered: kreate.Rendered = .{};
try texts.render(.cards, kind, .rules, text_slots(card, fight), &rendered);
menu.show(rendered.text(), rendered.spans()); // the spans are its emphasis and styles
```

A render allocates nothing and changes nothing. A text that prints a slot the core left
null is an error (`error.SlotNull`), and `rendered.slot` names the slot: give a card's text
only slots its ability fills.

Write each text whole (§18.16). A text the core joins from pieces ("Deals 3 damage" + ". " +
"Draw 1 card") reads well in English and breaks in a language with another word order. For
the same reason the lantern moth's text says "it leaves {leaves}
{@plural_of(leaves, summons.plural)}" and not "it leaves a {summons.name}": a counted name
needs no article, and a template has none that follows the name.

### The game's own strings

The title screen's buttons, the numbers at the edge of the table and the notice after a save
are no lines of the story, and a player reads them in the same language. They are in
`ui.ziggy`, as texts and templates (§18.15), and the core reads them by name:

```zig
button.label = game.story.text(.ui, .menu, .deck); // "Your deck", "Dein Stapel"
const texts = game.story.texts();
try texts.render(.ui, .hud, .gold, .{ .amount = game.gold }, &rendered); // "12 gold"
```

A slot of type `bytes`, such as the player's name in `.saves`, is the core's own text and
stays as it is in every language.

### Picks in a replay

A replay names the option that was picked, so that it never plays another one after the
story is edited. Each option of `offered()` has a `key` for that, made of what a save calls
the option: its path, or its cue's path and its title when it has no name (§11.1.1). A
reworded title keeps a named option's key.

```zig
const ChooseOption = struct { index: u32, option: u64 };

/// Plays a pick, the player's or a replay's.
fn play(game: *Game, action: ChooseOption) !void {
    const place = game.story.story.find_offered(action.option);
    if (place != action.index) return error.StaleAction;
    try game.story.story.pick(action.index);
}
```

The player's pick is `.{ .index = i, .option = game.story.story.offered()[i].key }`.

### The core's own types

The rules engine keeps its own `Card`, with narrower integers and without the fields
the rules don't use (`name`, `plural`, `rules`). The package's module `kreate_data` decodes
`cards.ziggy` into it and checks both against `cards.ziggy-schema` (§11.3.4):

```zig
const kreate_data = @import("kreate_data");

/// The fields the rules use. A schema field the core doesn't need is left out.
const Card = struct {
    cost: u8, // the schema's `int`, checked by range
    power: u8,
    health: u8,
    ability: enum { none, flying, burrow, light_candle },
};
const Cards = std.EnumArray(story.CardKind, Card); // the keys are CardKind's items

fn decode_cards(game: *Game, bytes: []const u8) !void {
    var diagnostic: kreate_data.Diagnostic = .{};
    game.cards = kreate_data.decode(Cards, .{
        .document_path = "cards.ziggy",
        .document = bytes,
        .schema_path = "cards.ziggy-schema",
        .schema = game.files.get("cards.ziggy-schema"),
    }, game.data_scratch, &game.cards_output, &diagnostic) catch |err| {
        game.report(diagnostic); // file, line, column and message
        return err;
    };
}
```

The scratch and the output are reserved once at startup, so nothing allocates while
the game runs. A Zig field the schema no longer has, or of another type, fails the
first decode with an error that names the Zig field and the schema's place. So does
an ability the schema has and the core's enum lacks, before any card plays. A cost
of 300 is a decode error at its line in `cards.ziggy`: it doesn't fit a `u8`.

### Ids of the core's own

A rules engine that keeps its content in lists names a card or an outcome by its place
there. The items of `CardKind` stand in the order `cards.ziggy` writes its keys, so an
item's place is its card's (§3.6.5), and `kreate_data` decodes a marked item into it:

```zig
const CardId = enum(u16) { _ };
const OutcomeId = enum(u16) { _ };
const Entry = kreate_data.Entry;

cards: []const Entry(Card), // in cards.ziggy's order
outcomes: []const Entry(struct { cost_gold: u16, cards_given: []const CardId }),
```

`outcomes.ziggy` names cards of another file, so its decode is given their names:

```zig
.items = &.{.{ .enum_name = "CardKind", .names = kreate_data.keys_of(game.cards, &keys) }},
```

The story's typed argument becomes the core's id with no lookup. It is a number, so the
core may queue it until after `step()`, which a text's bytes wouldn't outlive:

```zig
pub fn apply(game: *Game, outcome: story.OutcomeId) void {
    game.queue(.{ .apply = @fromBackingInt(@backingInt(outcome)) });
}
```

This works for content made at run time too: `keys_of` gives whatever keys it has. But the
bindings hold only the shipped keys, so a generated story with other cards is played without
them, or refused (`error.BindingsDiffer`).

### Dev builds and release builds

A dev build links the story itself, from the files' bytes in memory, as the editor
does (§11.3.7): `kreate.link(files, buffers)`. A `kreate.Watcher` reads them. Its
`files()` are what the first story links from, and when a designer saves `cards.ziggy`
mid-run, `poll()` gives the new ones, once for a save of several files. The core reloads
between two steps:

```zig
// Once a frame; null while nothing was saved.
const change = try game.watcher.poll() orelse return;
// Two blocks each for the link and the story: a reload fills the one not in use.
const linking = try kreate.link(change.files, game.link_memory[game.other], &needed);
const linked = linking.linked orelse return game.show_diagnostics(linking);
const story_memory = game.story_memory[game.other];
const reloaded = try game.story.reload(linked, story_memory, &game.dropped);
game.other = 1 - game.other;
game.console.set_linking(linking); // the console of a dev build, below
for (reloaded.changed_data) |path| {
    if (std.mem.eql(u8, path, "cards.ziggy")) {
        try game.decode_cards(game.watcher.bytes_of(path).?); // before the next step
        game.patch_cards_in_play(); // the core's own rules: clamp, drop, keep
    }
}
game.replay.record_reload(game.step_count, change.files, reloaded.dropped);
```

A script saved half-typed doesn't link: the game shows the diagnostics, and the old story
plays on until the next save.

A reload is a save and a load: the story returns what it dropped, so the replay plays
the run again, reload included (§11.3.7.2). While a waiting use is pending it is
refused, and the core tries again after the step that follows `resume`. A story with
another card, outcome or hook than the core was built with is refused too
(`error.BindingsDiffer`), and the old story plays on: that takes a new build. So does an
event `events.ziggy` gains; a new area it doesn't name reloads.

A dev build also opens a console, so a writer plays the real game from a terminal
(§11.3.8). `kreate.Console` listens on 127.0.0.1 only, and the core polls it once a frame
between two steps, beside the watcher:

```zig
// At startup. Port 0 takes a free one, which console.port() gives to print.
game.console = try .init(allocator, io, &game.story.story, .{
    .port = 4747,
    .directory = std.Io.Dir.cwd(),
    .path = "story",
    .linking = linking, // what kreate.link gave, for `print EXPRESSION`
});

// Once a frame. The console never steps the story: the core goes on as after its own calls.
switch (game.console.poll()) {
    .nothing => {},
    .step => game.play_story(), // as after a pick
    .barked => game.show_bark(),
    .changed => game.show_menu_again(),
}
```

A writer connects with `nc 127.0.0.1 4747`. The core answers the externs and pays the
ferryman for real:

```text
kreate: the console of 'story', 'help' lists the commands
start map.ferry
ok
| A ferryman waits at a black river, his lantern hung from the prow.
  1 "Pay the ferryman (10 gold)"
  2 "Swim across (lose 1 candle)"
1
ok
wait apply(.pay_ferryman)
```

What the core does itself is shown too, as `game: pick "Swim across (lose 1 candle)"`, and
`save-test ferry` writes all of it as a story test, with the core's answers as `set` lines.

A release build compiles the watcher, `kreate.link` and reload out and embeds `kreate.addStory`'s
output instead. That is byte for byte what `kreate.link` gives a dev build, and the
package's tests check equal state hashes after the same picks for every sample
(§11.4.2). So a release plays as the dev build did.

## 5. A new card, from data to line

This walk-through adds the lantern moth. Its result is already in this folder,
marked in each file.

**1. The card designer adds the card** in `cards.ziggy`: one new key, and that
key is its item.

```ziggy
"lantern_moth": .{
    .name = "Lantern Moth",
    .plural = ["lantern moth", "lantern moths"],
    .rules = "{if lit: Its candle burns. / Lights a candle when you play it.}\nWhen it burns out, it leaves {leaves} {@plural_of(leaves, summons.plural)}.",
    .cost = 1,
    .power = 1,
    .health = 1,
    .ability = .light_candle,
},
```

The editor completes the fields from the schema. `.light_candle` already exists,
so the programmers have nothing to do. The slots of `.rules` are checked as you
type: `{damage}` and `{leaves}` print numbers, `{if lit: …}` chooses by a truth, and
`{@plural_of(leaves, summons.plural)}` counts another card by its own forms (§3.6.11). A check of the text with numbers in it is one line of a story test
([tests/cards.krtest](tests/cards.krtest)):

```text
expect render cards.stoat.rules(damage = 3) | Deals 3 damage to the card across from it.
```

It also gets a line in `grammar.ziggy`, the forms of its name for the languages that need
them (section 8). A core's test goes through every card and fails for one without it.

The card is now in the game: the core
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
    cue glade
        | Moths circle a lantern hung from a dead branch. One of them glows.

        do ? Take the lantern down
            apply(.take_lantern_moth)
            | The glowing moth settles on your deck.
            | You hold {card_count(.lantern_moth, deck_count(.lantern_moth))} now. {if deck_count(.lantern_moth) > 2: They hum to each other.}
        do ? Leave it burning
    end cue
end area
```

The file has one more choice, which sells the lantern. The editor completes
`apply(.` with the items of `OutcomeId` only, because the parameter is typed.
Hovering `.lantern_moth` shows the card's data.

**4. The writer gives the card its own line** at the table, in `table/table.krt`,
above the generic remark:

```krt
cue lantern_moth_spent
    needs spent == .lantern_moth
    hollis: (hushed) | Put out the light, then. {@style(.whisper): See how you play in the dark.}
end cue
```

The tone `(hushed)` must be listed in `cast.ziggy`. The editor completes the tones
from it, and the styles from `union Style` in `game.ziggy-schema`.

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
the card's name, plural and rules text, the event's lines and titles, Hollis's line. CI checks
the rest.

**When the programmers are needed:**

- a new **ability**: a case of `union Ability` in the schema, and its rule in Zig;
- a new **slot** of a rules text: a field of `CardText` in the schema, and its value
  in the core;
- a new **moment** the core sends, or new data it carries: a case of `Moment` in
  `game.ziggy-schema`, or a field of its struct;
- a new **hook**: a line in `host.krt`, and an implementation in `host.zig`.

These steps wait for a programmer's review, because the core has to implement
them anyway. A new card, outcome, event or line never does.

## 6. The daily loop

- **Writers** iterate in `kreate play`, or in the game: `zig build run` builds the
  dev core, which watches the story and reloads every saved `.krt`, data, schema or
  tool file (§11.3.7). The dev build's console takes the same commands as
  `kreate play`, and the core answers the externs (§11.3.8).
- **Card designers** tune numbers in the running game. A saved `cards.ziggy` or
  `outcomes.ziggy` reloads mid-run, and titles that read a price update with it.
  The core decodes its own `Card`s again from the paths `reload` returns and
  patches the run (§11.3.7.1).
- **Programmers** run `zig build test`. It runs the core's tests and
  `kreate test`.

## 7. How breakage is caught

| What breaks | Caught by | When |
|---|---|---|
| an item, path, tone or area that doesn't exist | link errors, shown by the language server | as you type; `kreate check` in CI |
| a schema renames a field or a case | link errors in `.krt` and `.ziggy` files, Zig compile errors | `zig build`, CI |
| a new ability without its rule | the core's exhaustive `switch`; for the core's own enum, `kreate_data`'s agreement check | `zig build`; the first decode |
| a Zig field the schema no longer has, or of another type | `kreate_data`'s agreement check, naming the Zig field and the schema's place | the first decode, in `zig build test` |
| a rules text with a slot, a field or a form that doesn't exist | a link error at its place in `cards.ziggy` | as you type; `kreate check` in CI |
| a slot of a rules text the core doesn't fill, or of another type | a Zig compile error in `render` | `zig build` |
| a card value the core's type can't hold (a cost of 300 in a `u8`) | a decode error with the file, line and column | the first decode, or the reload that brings it |
| a hook renamed or retyped in `host.krt` | the bound `Host` function fails at comptime | `zig build` |
| a moment's setting misspelled, of the wrong type, or missing from an answering area | link errors in `.krt` and `.krtest` files, a Zig compile error in `happen` | as you type; `zig build` |
| a level folder or a text field renamed | Zig compile errors (`story.Level`, `story.text`) | `zig build` |
| a hook the core doesn't implement yet | listed as unbound; its fallback runs | `kreate check`; refused by a strict `addStory`, when `Host` compiles |
| an event area no `events.ziggy` key names | listed by the dock and `kreate check` | `kreate check`; refused by `--strict` |
| text without a line ID | `kreate lines --check` | pre-commit, CI; refused by `--strict` |
| a broken translation | `kreate import --check` | CI |
| a test whose lines changed | `kreate test` | CI |

## 8. Translation

The writers and designers never run a translation tool (§10.3.5). The pre-commit
hook gives every line, title and marked data field a line ID. A localisation
lead runs `kreate export de -o de.po` for the translation office (`--format csv` or
`--format xliff` for a sheet or a CAT tool), and `kreate import de de.po` for
what comes back, which it checks. The German in [l10n/de.po](l10n/de.po) came in this
way. Each card's name and plural arrive as units, with the 16
code-point limit of `/// kreate: text 16` and their owner (`cards.lantern_moth`).
The core's UI reads the same translated name with
`story.text(.cards, .lantern_moth, .name)`, so the card's banner and Hollis's line
agree (§11.1.9, §11.3.3).

A card's rules text arrives whole, with its slots explained by the doc comments of
`CardText`. The office may move a slot, and gives the language's plural forms; a slot the
struct lacks, or a text over the 120 code points, is refused by the import (§10.1.10):

```po
#. cards › moth · template 3 of 3 · rules
#. at most 120 characters
#. slot draws (int): How many cards the player draws for spending it.
msgctxt "4WAS5"
msgid "Flies past the card in its way. Spend it to draw {draws} card."
msgid_plural "Flies past the card in its way. Spend it to draw {draws} cards."
msgstr[0] "Fliegt an der Karte im Weg vorbei. Opfere sie, um {draws} Karte zu ziehen."
msgstr[1] "Fliegt an der Karte im Weg vorbei. Opfere sie, um {draws} Karten zu ziehen."
```

**A name in another case.** "Mind its teeth" is "Achte auf seine Zähne" for a stoat and "ihre"
for an owl, and "Owl goes quietly" is "Das Brett nimmt die Eule": German needs a card's gender
and its article. They are data, `grammar.ziggy`, and `story.krt` has a function that reads each
form. No English line calls it; a translated one may (§10.1.6.4), and then reads the table of its
language, `l10n/de/grammar.ziggy`, whose entries are in the export too (§10.1.7):

```po
msgid "{opening.name}. Mind its teeth."
msgstr "{opening.name}. Achte auf {its(opening)} Zähne."
```

A card's rules text calls no function, as it is drawn with no story running. It looks the table up
itself (§3.6.11): the lantern moth "hinterlässt die Motte" when it leaves one, and "2 Motten" when it
leaves more:

```po
"{@plural(leaves): {@field(grammar, summons, \"accusative\")} / {leaves} {@plural_of(leaves, summons.plural)}}"
```

**Values** print as the language writes them (§9.5): Hollis's ledger says "3.5 miles, fight, rest",
and "3,5 Meilen, Kampf, Rast". The kinds of stop are items of `NodeKind`, whose names are in the
catalog because a line prints them. Those of the cards aren't: no line prints an item of `CardKind`,
only its entry's texts.

**A region** needs only what it says its own way. [l10n/de_AT.po](l10n/de_AT.po) holds three
lines, and `kreate import --check` counts the others as not translated, though they show in
German.

A new card without a translation is shown in English until the next import, so the
translation never holds up the designers; `kreate import --check` counts what is missing.
A translation whose English changed since is **fuzzy**: it is still shown, and a strict
release refuses it (§10.3.2).

The game switches language while it runs, the menu that waits included:
`story.set_language(.de)` for the story, whose `story.texts()` follow it, and
`texts.set_language(.de, memory)` for texts the core made itself. The language changes
only what is printed: kreate's tests play every area in each language and compare the
state hashes, and load a German save in the other two.
[tests/german.krtest](tests/german.krtest) plays the attempt in German.

A dev build's watcher gives the catalogs as well when it is asked to (`.catalogs = true`), so a
saved `l10n/de.po` shows in the running game: the core makes the packs again and reloads with
them (`reload_with`, §11.3.7).

## 9. Release and patches

- A release build is strict (the `build.zig` step's `strict` option):
  `kreate build --strict` refuses event areas no table names, texts without a line ID
  and translations that are fuzzy or break a rule (§11.4.1), and a `Host` that lacks a hook doesn't compile (§11.3.3).
- A balance patch replaces `cards.ziggy` or `outcomes.ziggy` with `set_data`. It
  must keep the same keys, as the keys are items (§3.6.9).
- A new card is a new build. Saves hold items by name, so old saves still load. A
  name a patch removed is dropped and reported by `load_state` (§8.11.5).
- The release embeds `kreate.addStory`'s output, which equals what `kreate.link`
  gives the dev build (§11.4.2).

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
- a card's rules text as a text template whose slots the core fills (`kreate:
  template CardText 120`), shown with no story running (§3.6.11, §11.1.11);
- rules texts with a decimal, a choice, a counted name of another card, a style and two
  lines;
- a German rules text that takes the other card's name from the grammar table (`@field`);
- the game's own strings, as texts and templates of `ui.ziggy` (§18.15);
- a pause, emphasis, a style, a variation and a choice inside lines, and a line with a
  longest length (`# length_max`, §10.1.8);
- a decimal and a set of items printed in a line (§9.5);
- a language ([l10n/de.po](l10n/de.po)): all of these, with the same story behind them
  (§10), a grammar table for the forms that English lacks (§10.1.7), and a region's
  language over it ([l10n/de_AT.po](l10n/de_AT.po), §10.3.3);
- the cast and the manifest beside their schemas;
- a core decoding data into its own types with `kreate_data` (§11.3.4), linking
  itself in a dev build and reloading data mid-run (§11.3.7), and a release that
  embeds `addStory`'s output (§11.4.2);
- a test typed by hand
  ([tests/cardgame-workflow.krtest](tests/cardgame-workflow.krtest)), one of the cards'
  rules texts ([tests/cards.krtest](tests/cards.krtest)), and one recorded
  with `save-test` ([tests/lantern_moth.krtest](tests/lantern_moth.krtest)), which
  uses `seen`.
