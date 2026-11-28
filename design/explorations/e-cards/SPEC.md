# kreate, direction E: Cards

A story is a set of **areas**, and each area is a **pile of cards**. Every card has the same
few labelled lines in the same order: its name and how often it plays, what it needs, its
text and effects, and its options. State is a sheet of **qualities**. Conditions are `needs`
lines and changes are effect lines, written in a vocabulary small enough to fit on one page.
Anything that has to be computed lives outside the cards, in formulas and routines.

## Philosophy

Quality-based narrative (StoryNexus, Fallen London) found that writers can build large,
reactive stories without programming. They need three things: a card template they fill in,
a sheet of numbers and names the story remembers, and a rule for which card comes up next.
Direction E takes that model and makes it the language. A card always has the same shape:
a header line (`card booth again`), then `needs` lines, then text lines and effect lines,
then options (`do` or `say`), then `end card`. A form editor or a board view can show it
without parsing any prose. Nothing in a card is a program. A condition is a comparison, an
effect is a ledger entry (`coins + offer`), and a branch is one line long (`if profit > 10:
| A good day's work.`). Anything longer or computed gets a name and moves out of the card,
into a **formula** (a value worked out from the qualities, like a spreadsheet cell) or a
**routine** (a named list of effect lines). Flow is the pile. The story shows the top card of
the current area that may be played. A card plays once unless it says `again`, so a linear
scene is just its cards in reading order. Order only ever matters inside one area, never
across the story. Moving is an effect: `go pier` sets where you are, `then paid` names the
card to show next. Both stop the card at once, which also gives ink's early returns. C's
storylet core stays (state plus guarded units of content, no reading head), but E restricts
it until a novelist can hold the whole model in their head.

## Writer's guide

*This page is for writers. You don't need to have programmed before.*

**Your story is made of places, and each place is a pile of cards.** Write a place like this:

```
area harbour
    ...cards...
end area
```

The story begins in the first place you write. When the reader is in a place, the story looks
through that place's cards **from the top down** and shows the first one that can be played.

**A card** has a name and ends with `end card`. Inside it, lines starting with `|` are the
text the reader sees, one line each:

```
card arrival
    | The wind came off the water in long, cold breaths.
    # mood: cold
end card
```

A `#` line is a **tag**: a note for the game (a sound, a mood, a picture). It belongs to the
text line just above it. A `//` line is a note to yourself, and the reader never sees it.

**A card plays once**, and then it's used up, so the next card in the pile comes up. A linear
scene is just its cards in reading order. To let a card come up again, write `again` after its
name: `card booth again`. Two other kinds of card exist. `arrival` plays once every time the
reader comes to the place. `followup` never comes up by itself; it only appears when an
option asks for it.

**Options** are what the reader can choose. Write them at the end of a card:

```
    do ? Knock on the glass
        | I knocked. The clerk looked up.
        go clerk

    say ? 'Is it always this empty?'
        | 'Only in winter.'
```

- `do ? title`: the title shows up in the menu only. Use it for actions.
- `say ? title`: the title shows up in the menu, and when it's picked it is printed too, as the
  reader's spoken line. You only write it once.
- Each option can be picked once. Write `do again ?` for one that stays.
- An option with nothing after `do` (no `?` and no title) is the way out: it's taken by itself
  when there's nothing else left to offer.
- Give an option a name if you want to ask about it later: `do wander ? Walk along the pier`.

**Where to next.** After the reader picks an option, the pile is looked at again. If nothing
moved, the same card usually comes back (if it said `again`). Three lines move the story on,
and each one also ends the option right there:

- `go pier`: go to another place;
- `then paid`: show the card called `paid` next;
- `finish`: the story ends.

**What the story remembers.** At the top of the file, list what you want to keep track of,
with its starting value: `coins = 20`, `stall_name = "Wren's Spice Stall"`,
`sold_out_once = no`. These are **qualities**. Change them with effect lines inside cards and
options:

```
        coins + offer
        stock - 1
        best_buyer = who
```

Every card and every named option also counts itself: `booth` is how many times the booth card
has been shown, and `pier.gulls` is how often the reader picked "Watch the gulls" in the pier.
`look.ago` is how many picks ago `look` last happened.

**Requirements.** A `needs` line says when a card or option is allowed. Write one per
condition; all of them must hold:

```
    do ? Ask the clerk about the gulls
        needs pier.gulls > 0
```

You can compare with `==` (is), `!=` (is not), `<`, `<=`, `>`, `>=`, and join with `and` and
`or`.

**Lines that depend on something.** Put `if ...:` in front of a line. `else if` and `else`
lines right after it are the other cases, and only the first case that holds is used:

```
    if day == 1: | The first morning of the fair.
    else: | Day {day}. The sign swung in the breeze.
```

**Small variations inside a line** go in curly braces. The choices are separated by `/` and need
no quotes:

```
| A clerk sat behind the glass{if booth > 1: , still}.
| The ferry rocked, {shuffle: lamps swinging / horn sighing / ropes creaking}.
```

`{if ...: a / b}` picks `a` or `b`. `{stopping: a / b / c}` shows them in turn and then keeps
the last one. `{cycle: a / b}` goes round and round. `{shuffle: a / b}` picks at random.
`{coins}` prints a quality. A `\` at the very end of a text line joins the next line to it.

**What you can leave to someone else.** Numbers that have to be worked out (`formula`), lists
of effects used in many places (`routine`), and kinds of things (`kind Room: kitchen, stairs`)
are written outside the places, by you or by a technical collaborator. In a card you just use
their names.

## Sigils and words

### Line sigils

| Sigil | Kind | Example |
|---|---|---|
| `\|` | Text line: one output line, with `{...}` inside; a final `\` glues it to the next text | `\| The planks were slick.` |
| `?` | Option title, after `do` or `say` (a final `\` on a `say` title glues its echo) | `do ? Knock on the glass` |
| `#` | Tag: after a text line it belongs to that line, after a title to the option, anywhere else to the next printed line; at the top of the file to the story | `# coins: {coins}` |
| `//` | Note to yourself; `///` and `//!` are reserved errors | `// ink's (booth) gather.` |

Inside these lines only `{`, `}` and `\` are special (escapes `\{`, `\}`, `\\`). Inside the
text choices of a `{if ...: a / b}` or `{stopping: a / b}`, `/` separates choices too (escape
`\/`). Everything else is literal: `#`, `|`, `?`, `[`, `]`, `->`, `<-`, quotes and URLs.

### Other marks

| Mark | Meaning | Example |
|---|---|---|
| `{expr}` | Print a value | `{who}`, `{coin_text(offer)}` |
| `{if c: a / b}` | Text `a` if `c` holds, else `b` (optional); choices are unquoted and trimmed | `{if booth > 1: the same / a}` |
| `{stopping: a / b}`, `{cycle: …}`, `{shuffle: …}` | Varying text; each `{}` keeps its own counter | `{cycle: creaked / groaned}` |
| `.name` | An item of a kind | `here = .kitchen` |
| `.Kind` | Every item of a kind | `random_item(.Room - .lamp_room)` |
| `[ … ]` | A set of items; `[]` is empty | `carrying = [.matches]` |
| `a.b` | Something inside an area: a card or option (its count) or an area quality | `pier.gulls`, `customer.who` |
| `x.ago` | Picks since card or option `x` last played; -1 if never | `look.ago == 0` |
| `f(…)` | A formula with inputs, a routine, or a built-in | `price_of(spice)`, `learn(.heard_bell)` |
| `@"…"` | A reserved word, or any text, used as a name | `card @"end"` |

### Reserved words (31)

| Group | Words |
|---|---|
| Structure | `area` `card` `end` `do` `say` `needs` `formula` `routine` `host` `fixed` `kind` |
| How often a card plays | `again` `arrival` `followup` `side` |
| Lines | `if` `else` `go` `then` `finish` `stopping` `cycle` `shuffle` |
| In conditions | `and` `or` `not` `has` `lacks` `mod` `yes` `no` |

Built-in formulas and routines (`turns`, `choice_count`, `random`, `seed_random`, `min`, `max`,
`int`, `floor`, `float`, `count`, `lowest`, `highest`, `range`, `random_item`, `value`,
`item`) and the member `ago` are not reserved. They live in an outer scope and can't be
redeclared.

### The card template

Every card has this shape, in this order. Every part but the first and last line may be left
out.

| Line | Form | Example |
|---|---|---|
| Header | `card NAME [again \| arrival \| followup \| side]` | `card talk again` |
| Requirements | `needs CONDITION`, one per line, all must hold | `needs here == .kitchen` |
| Text and effects | rows (below) | `\| The lamp room.` |
| Options | `do` or `say`, then `[NAME] [again] [? TITLE {# TAG}]`, then `needs` lines, then rows | `do haggled ? Offer a discount` |
| Closer | `end card` | |

**Rows** are the only thing inside a card's or option's body. There are seven:

| Row | Example |
|---|---|
| Text, with its tags (a run of `\|` lines) | `\| {who} paid and left.` then `# coins: {coins}` |
| Tag | `# scene: morning` |
| Effect: set, add, take away | `best_buyer = who`, `coins + offer`, `carrying - .oil_can` |
| Use a routine or built-in | `weigh(2)`, `seed_random(42)` |
| Move: `go AREA[(NAME = VALUE, …)]`, `then CARD`, `finish` | `go customer(who = "Pip", budget = 4)` |
| Conditional: `if C: ROW`, then `else if C: ROW`, `else: ROW` | `if offer >= 8: best_buyer = who` |
| Variation: `stopping: ROW`, `cycle: ROW`, `shuffle: ROW`, then `else: ROW` | `cycle: \| I said nothing.` |

A conditional or variation row holds exactly one other row, never another conditional. A
branch that needs more is a routine (03's `see_drifting`).

### Outside the areas

| Declaration | Example |
|---|---|
| Quality, with its starting value | `coins = START_COINS` |
| Fixed value | `fixed DAYS = 3` |
| Kind of item, with optional values | `kind Tide: low = 1, rising = 2, high = 3, falling = 4` |
| One-line formula | `formula price_of(spice) = base_price(spice) + day + int(weather_mood * 2)` |
| Table formula: `if C: VALUE` lines, always ending in `else: VALUE` | `formula coin_text(n)` … `end formula` |
| Routine: rows, used as `name(…)` | `routine learn(clue)` … `end routine` |
| Host routine: bound by the game; its rows are the fallback | `host routine play_sound(name)` … `end routine` |
| Area, with its own qualities | `area customer(who = "", budget = 0)` … `end area` |
| Shuffled area: draws a random playable card | `area next_customer shuffle` |

## Runtime model

### State

The state is exactly this, and saving a story saves exactly this:

- every quality, global and per area (an area's qualities exist all the time; a visit resets
  them);
- the **current area** and, per area, its visit number;
- per card and per option: its count, and the pick number at which it last played;
- per `arrival` card: whether it has played in the current visit;
- per variation site (row group or `{}`): its counter, and its shuffle order;
- the pick number (`turns()`), and the RNG state.

Values are dynamically typed, as in C: whole number, decimal, `yes`/`no`, text, item set. A
quality keeps the type of its starting value. An item `.x` is a one-item set. `.Kind` is the
set of every item of that kind, so a universe is always written where it is used
(`.Clue - known`, `count(.Person)`, `item(.Tide, n)`) and never taken from a value.

### Which card comes up

A card is **playable** when:

1. it is in the current area and is not `side` or `followup`;
2. every `needs` line holds;
3. it is not used up: a plain card that has played is used up for good; an `arrival` card that
   has played in this visit is used up until the next visit; an `again` card is never used up;
4. it has not played yet in the current **step** (below).

**Drawing** takes the first playable card from the top of the pile, in the order the cards are
written. In a `shuffle` area it takes a uniformly random playable card instead.

### A step

The story starts in the first area written, at visit 1, with its area qualities at their
starting values. Then it runs in steps. A step ends at a pick or at `finish`.

1. **Draw.** If a `then` named a card, take that card (its `needs` are not checked).
   Otherwise draw. If nothing is playable, the story has **run out**, a run-time error
   (`finish` is the clean ending).
2. **Play the card.** Its count goes up by one and its last pick is set to the current pick
   number. Then its rows run top to bottom: text prints, tags attach, effects apply, routines
   run. A move row ends the card at once:
   - `go A(…)` makes `A` the current area and starts a new visit there: the visit number goes
     up, the area's qualities are reset to their written starting values (worked out in order),
     the `go` line's values are applied, and its `arrival` cards are fresh. Go to step 1.
   - `then C` remembers `C` (a card of the current area). Go to step 1.
   - `finish` ends the story.
3. **If the card has no options written, go to step 1.** Such a card is a passage: it is read
   and the story moves on, with no pick.
4. **Side cards join.** Each `side` card of the current area whose `needs` hold plays, in
   written order, exactly like step 2 (its text follows the card's text; a move row in it
   works as in step 2).
5. **Collect options**, in this order: the options of the side cards (in written order), then
   the card's own. An option is offered when its `needs` hold and it is not used up (a plain
   option is used up once picked; `again` never is). Each option's title is worked out once,
   here. `choice_count()` is the number collected before the current one.
   - If at least one titled option was collected, offer them, and wait for the pick.
   - Otherwise take the first collected option without a title (a fallback) as if picked.
   - Otherwise there is nothing to offer: go to step 1 (the card counts as read).
6. **Pick.** The pick number goes up by one. The picked option's count goes up and its last
   pick is set. A `say` option prints its title first (glued to the next text if it ended in
   `\`). Then its rows run, with move rows as in step 2. When its rows end without a move, the
   step ends; the next step starts at step 1 in the same area.

A card is drawn at most once per step (rule 4), so a pile always runs out of passage cards. A
`then` may show a card again within a step; that is the way to repeat on purpose. Every step
has a fixed limit of 64 cards played; going over it is a run-time error, so a `then` loop is
reported, not hung.

### Counts and `ago`

- A card's or option's name, read as a value, is its count: how many times it has played,
  **including** the play in progress (as ink's read counts). `booth > 1` inside the booth card
  means "the second visit or later".
- `x.ago` is the number of picks since `x` last played: 0 while it plays and until the next
  pick, -1 if it never played.
- To measure how long something has been going on, read the `ago` of what started it. 02's
  patience line reads `greet.ago`, the arrival card of the current customer.

### Rows, conditions and routines

- Conditions are `bool`: there is no truthiness (write `pier.gulls > 0`, `known != []`).
- An `if` row's condition is worked out when the row is reached. In an `if` / `else if` /
  `else` group only the first row whose condition holds runs. Two separate `if` rows with the
  same condition are worked out separately, so a writer puts the text line before an effect
  that changes the condition (02's warm-weather lines).
- A routine runs its rows as if they were written where it is used. Its move rows end the
  routine **and** the card or option that used it (ink's `->-> sold_out`). Routines may use
  other routines, up to a depth of 8, but never themselves.
- A formula changes nothing and prints nothing. A table formula's first true `if` gives its
  value, and the last line must be `else`. A formula without inputs is read like a quality
  (`profit`), worked out each time it is read. Formulas may call themselves (`triangle`), up to
  a depth of 32.
- Text output follows C: each text line is one output line, trimmed at both ends, and a line
  that renders empty is dropped. Text choices inside `{}` are trimmed, so the spaces a choice
  needs go inside the choice (`{if day > 1: rang again / rang}`). An item set prints its items'
  names by value, ties broken by kind name, separated by `, `.

### Host interface

E's position on C's open item (storylets.md §10): the host sees the same cards the writer does.

- **Driving.** `start()`; `step()` returns the printed lines (text, tags, glue) and the offered
  options (title, tags, and the option's path, e.g. `customer.talk.haggled`); `pick(i)`;
  `finished()` and `ran_out()`.
- **State by path.** Read and write qualities (`coins`, `customer.who`); read counts and `ago`
  (`pier.gulls`, `look.ago`); read the current area. `go(area)` between steps is allowed, as a
  hub or a debugging aid; it starts a visit like a `go` row.
- **Host routines.** The host binds `host routine` names. A bound routine receives its
  arguments and returns nothing: the host acts (sounds, achievements) but only changes the
  story through qualities. An unbound one runs its rows.
- **The card table.** The compiled story exposes, per area, its cards in pile order, each with
  its kind, its `needs` lines as source text, its options and their `needs`, and source spans.
  An editor can draw a board or a form from this without parsing prose, and a debugger can
  show why each card was or wasn't playable.
- **Save and load** exactly the state above. Story tags are readable before `start()`.

### Limits

E's position on storylets.md §11.1: every size is fixed, and an exceeded limit is an error
(at compile time where it can be known).

| Limit | Value |
|---|---|
| Areas per story | 256 |
| Cards per area | 256 |
| Options per card | 16 |
| Side cards per area | 16 |
| Options offered per step | 32 |
| Cards played per step | 64 |
| `needs` lines per card or option | 16 |
| Rows per card, option or routine | 256 |
| Qualities (global and area) | 4096 |
| Kinds, items per kind | 64, 64 (a set is one 64-bit mask per kind) |
| Variation sites | 4096; 16 choices each |
| Routine depth; formula depth | 8; 32 |
| Line token length; tags per line | 1024 bytes; 8 |
| Text value length | 1024 bytes |
| Parser nesting (explicit stack) | 32; the template itself needs 4 (area, card, option, row) plus expressions |

## Addressed shortcomings

| Key | How E solves it, or why it stays |
|---|---|
| `linear_boilerplate` | Solved. A card plays once and the next card in the pile comes up, so a linear scene is its cards in reading order. Places are built in: `go pier` needs no stage enum, no guard per deck. 01 has no `needs` for flow at all |
| `thinking_in_turns` | Mostly solved. One card is shown at a time and the writer thinks "which card is on top". There are no beat phases; `once` is the default, not a keyword; per-visit text is an `arrival` card instead of a helper flag (02's `arrived` is gone). Writers still have to know that `again` cards come back after every pick |
| `echoed_choice_text` | Solved for spoken lines: `say ? 'Is it always this empty?'` prints its title, and a final `\` glues the echo to the next line (`'No.' I didn't explain.`). Only ink's mixed `a[b]c` text, where menu and output differ, needs a `do` with its own line |
| `scene_parameters` | Solved. An area lists its own qualities with starting values, and `go customer(who = "Pip", budget = 4)` starts a visit with those values. No rule, no deck vars set by hand |
| `early_exit` | Solved. `go`, `then` and `finish` end the card, option and routine at once, so `check_stock()` leaves its caller the way ink's `->-> sold_out` did, and a list of `if … : go …` rows reads as a decision table |
| `global_order` | Solved. Order is always local: the pile order of the current area, the options in the card's order, side cards in the area's order. Other areas are never looked at, and there is no `priority` |
| `inline_variation` | Mostly solved: `{shuffle: lamps swinging / horn sighing / ropes creaking}`, unquoted, trimmed choices. Longer than ink's `{~a\|b}`, and `/` needs `\/` inside a choice |
| `types_and_universes` | Universes solved: `.Room` is every room, so `random_item(.Room - .lamp_room)` and `.Clue - known` say what they mean. Values stay dynamically typed (each quality keeps its starting type); no type names are written |
| `reserved_words` | Partly. 31 reserved words. `deck`, `once`, `seen`, `since` are gone; `end` stays, along with structure words (`area`, `card`, `side`, `kind`) a writer might want as names. `@"…"` escapes them |
| `code_feel` | Mostly solved inside cards: no `header:` lines, no `else` blocks, no `ref`, no `+=`, no `let`, no `return`; closers say what they close (`end card`); effects read like a ledger (`coins + offer`). Formulas and requirement comparisons are still code, and E puts them where a collaborator can own them |
| `since_zero` | Addressed. `x.ago` is defined in plain words (0 until the next pick), and duration is read from what started it: 02's patience line is `greet.ago > 2` and now shows. A `// NOTE:` marks that ink never printed it |
| `beat_once_per_phase` | Solved. Drawing skips cards already played this step, so piles always end, but `then` may show any card again within a step, bounded by 64 cards per step and reported when exceeded |
| Host interface (§10) | Position: the host drives steps and picks, reads and writes qualities by path, binds `host routine`s that act but return nothing, and gets the card table for board and form editors (see Runtime model) |
| Unsized limits (§11.1) | Position: all sized (see Limits); compile-time where possible |

## Feature mapping

| ink feature | E construct |
|---|---|
| Plain text | `\|` text line, one output line each |
| `//`, `/* */` | `//` only; a block comment becomes a run of `//` lines |
| Global tags | `#` lines at the top of the file: story tags, also given to the first printed line |
| Knot tags | `#` lines at the top of the area's first card: they go to its first line |
| Line tags | A `#` line after the text line; `# a # b` becomes two lines |
| Choice tags | `#` lines after the option title |
| Dynamic tags | `{expr}` inside a tag |
| Knots | Areas (`area pier` … `end area`) |
| Stitches | Cards in the area's pile (`pier.walk` is the card `walk`); a stitch reached only by divert is a `followup` card |
| First stitch as default | The pile's order: the first playable card comes up |
| Divert to a knot, `-> x` | `go x`; it ends the card or option at once |
| Divert to a stitch or label in the same knot | `then x` (a follow-up card), or nothing when the pile brings it back anyway (`-> booth`) |
| Same-line divert | The move row as the option's only row |
| `-> END`, `-> DONE` | `finish` (a `// NOTE:` in 01 for DONE) |
| Glue `<>` | A final `\` on a text line, or on a `say` title |
| Once-only `*`, sticky `+` | `do ?`, `do again ?` (and `say`) |
| Suppressed `[text]` | `do ? text`: the title is never printed |
| Echoed choice text | `say ? text`: printed when picked |
| Mixed `a[b]c` | `do ? menu text` plus a text line with the printed version |
| Conditional choice | `needs` lines after the title |
| Fallback choice `* ->` | An option without a title |
| Nested weave | A `then` to a `followup` card whose options are the inner choices |
| Gathers | A card the pile brings back (`card booth again`), or the follow-up card the inner options lead to (`paid`) |
| Labelled choices and gathers, read counts | Named options and cards, read as values: `pier.gulls > 0` |
| `TURNS_SINCE(-> x)` | `x.ago` |
| `TURNS()`, `CHOICE_COUNT()` | `turns()`, `choice_count()` |
| Sequence `{a\|b}`, cycle `{&}`, shuffle `{~}` | `{stopping: a / b}`, `{cycle: a / b}`, `{shuffle: a / b}` |
| Once-only `{!a\|b}` | `{stopping: a / b / }`, an empty last choice; or `if card == 1:` |
| Multiline sequences | Variation rows: `stopping: ROW` then `else: ROW` lines |
| Inline conditional `{x: a\|b}` | `{if x: a / b}` |
| `VAR` | `name = value` at the top of the file |
| `VAR` holding a divert target | Dropped: areas are places, not values. 02's `finale` becomes an `ending` area whose cards' `needs` pick the ending |
| `CONST` | `fixed NAME = value` |
| `temp` | A formula without inputs (`profit`), worked out when read; or an area quality when it must outlive a pick (`customer.offer`) |
| Arithmetic, `mod`, int/float mixing | The same operators in conditions, effect values and formulas |
| `++`, `+=`, `-=` | Effect lines `x + 1`, `x + n`, `x - n` |
| String concatenation, `?` substring | `+`; `has` |
| `and or not`, `&& \|\| !` | `and or not`; the symbol forms are dropped |
| if, else-if, switch | `if C: ROW` / `else if C: ROW` / `else: ROW`; a longer branch is a routine |
| Function returning a value | `formula` (one line, or a table of `if` lines) |
| Function printing text | A formula returning text (`coin_text`), or a routine (`weigh`) |
| Inline function call | `{price_of(spice)}` |
| `ref` parameters | Dropped: two effect lines where the change happens (`kitchen_holds - .oil_can`, `carrying + .oil_can`) |
| Recursion | Formulas only, up to depth 32 (`triangle`, `list_people`) |
| Knot parameters | Area qualities: `area customer(who = "", …)`, `go customer(who = "Pip", …)` |
| Divert-target parameters | Dropped where they never vary (02's `when_done`: a `// NOTE:`) |
| Tunnels, with parameters, chained | Routines: `weigh(2)` then `check_stock()` |
| Tunnel override `->-> x` | `go x` inside the routine: it ends the caller too |
| `EXTERNAL` with fallback | `host routine` with the fallback as its rows |
| `RANDOM` | `random(lo, hi)`, or a `shuffle` area when the roll picks a branch (02's customers) |
| `SEED_RANDOM`, `MIN`, `MAX`, `INT`, `FLOOR`, `FLOAT` | `seed_random`, `min`, `max`, `int`, `floor`, `float` |
| `LIST`, explicit values | `kind Tide: low = 1, …`; the quality is separate (`tide = .low`) |
| List as state machine | A one-item set: `lamp + 1`, `tide = item(.Tide, …)` |
| List as set, as knowledge chain | Item sets with `+ -`, `has`, `lacks`, `range` |
| `? has`, `!? hasnt` | `has`, `lacks` |
| `^` intersection | `has` joined with `or` (03) |
| `== < >=` on lists, empty list `()` | The same; `[]` |
| `LIST_COUNT MIN MAX RANDOM VALUE RANGE` | `count lowest highest random_item value range` |
| `LIST_ALL(x)`, `LIST_INVERT(x)` | `.Kind`, `.Kind - x` |
| `Room(n)` cast | `item(.Room, n)` |
| Items of several lists in one value | Sets may mix kinds (`known + told`) |
| Threads `<-` with parameters | `side` cards whose `needs` read the state (`needs people_here has .Mara`) |
| Thread return points `-> then`, `-> DONE` in threads | Dropped: every pick ends the step, and the pile decides what follows (03's `tick` card is ink's `turn` knot) |
| Choice order across threads | Side cards' written order, then the card's own options |

## Grammar

EBNF: `{ x }` is zero or more, `[ x ]` optional, `|` alternation. Newlines and spaces only
separate tokens.

### Tokens

```ebnf
PROSE   = "|" line_text .
PROMPT  = "?" line_text .
TAG     = "#" line_text .
comment = "//" { byte } .                  (* skipped; "///" (exactly 3) and "//!" are errors *)
STRING  = '"' { char | '\"' | "\\" } '"' .  (* closes on its line *)
IDENT   = letter { letter | digit } | '@"' { char } '"' .   (* letter = A-Z a-z _ *)
INT     = digit { digit } .
FLOAT   = digit { digit } "." digit { digit } .
PUNCT   = "(" | ")" | "[" | "]" | "," | "." | ":" | "=" | "==" | "!=" | "<" | "<=" | ">"
        | ">=" | "+" | "-" | "*" | "/" .
KEYWORD = "again" | "and" | "area" | "arrival" | "card" | "cycle" | "do" | "else" | "end"
        | "finish" | "fixed" | "followup" | "formula" | "go" | "has" | "host" | "if" | "kind"
        | "lacks" | "mod" | "needs" | "no" | "not" | "or" | "routine" | "say" | "shuffle"
        | "side" | "stopping" | "then" | "yes" .
```

### Line text (second scanner, over the bytes of one PROSE, PROMPT or TAG token)

```ebnf
line_text   = { text_byte | escape | inline } [ glue ] .
escape      = "\{" | "\}" | "\\" | "\/" .
glue        = "\" .                (* last byte; PROSE, or the PROMPT of a say option *)
inline      = "{" ( expr | inline_if | inline_vary ) "}" .
inline_if   = "if" expr ":" choice [ "/" choice ] .
inline_vary = vary_kind ":" choice { "/" choice } .
vary_kind   = "stopping" | "cycle" | "shuffle" .
choice      = { choice_byte | escape | "{" expr "}" } .   (* ends at "/" or "}"; trimmed *)
```

The head of an inline form (up to its `:`) and every `{expr}` are read with the code tokens.
A choice may hold `{expr}` but not another `if` or variation, so the scanner nests at most one
level and needs no recursion.

### Declarations

```ebnf
file      = { TAG } { top } .
top       = quality | fixed | kind | formula | routine | area .
quality   = IDENT "=" expr .
fixed     = "fixed" IDENT "=" expr .
kind      = "kind" IDENT ":" kind_item { "," kind_item } .
kind_item = IDENT [ "=" [ "-" ] INT ] .
formula   = "formula" IDENT [ params ] ( "=" expr | table "end" "formula" ) .
table     = "if" expr ":" expr { "else" "if" expr ":" expr } "else" ":" expr .
params    = "(" [ IDENT { "," IDENT } ] ")" .
routine   = [ "host" ] "routine" IDENT [ params ] { row } "end" "routine" .
area      = "area" IDENT [ "shuffle" ] [ "(" setting { "," setting } ")" ]
            { card } "end" "area" .
setting   = IDENT "=" expr .
```

### Cards

```ebnf
card      = "card" IDENT [ card_kind ] { needs } { row } { option } "end" "card" .
card_kind = "again" | "arrival" | "followup" | "side" .
needs     = "needs" expr .
option    = ( "do" | "say" ) [ IDENT ] [ "again" ] [ PROMPT { TAG } ] { needs } { row } .
```

`do` and `say` separate a card's options the way `else` separates branches (§3.6): each one
ends the previous option, and `end card` closes them all.

### Rows

```ebnf
row        = simple | if_group | vary_group .
simple     = text_run | TAG | change | move .
text_run   = PROSE { TAG } { PROSE { TAG } } .     (* adjacent text lines form one run *)
change     = path ( ( "=" | "+" | "-" ) expr | args ) .
move       = "go" IDENT [ "(" setting { "," setting } ")" ] | "then" IDENT | "finish" .
if_group   = "if" expr ":" simple { "else" "if" expr ":" simple } [ "else" ":" simple ] .
vary_group = vary_kind ":" simple { "else" ":" simple } .
```

### Expressions

```ebnf
expr       = and_expr { "or" and_expr } .
and_expr   = not_expr { "and" not_expr } .
not_expr   = { "not" } comparison .
comparison = sum [ ( "==" | "!=" | "<" | "<=" | ">" | ">=" | "has" | "lacks" ) sum ] .
sum        = product { ( "+" | "-" ) product } .
product    = unary { ( "*" | "/" | "mod" ) unary } .
unary      = { "-" } primary .
primary    = INT | FLOAT | STRING | "yes" | "no" | item | set | "(" expr ")" | path [ args ] .
path       = IDENT { "." IDENT } .
args       = "(" [ expr { "," expr } ] ")" .
item       = "." IDENT [ "." IDENT ] .                (* .x, .Kind, .Kind.x *)
set        = "[" [ expr { "," expr } ] "]" .
```

Semantic rules, not syntax:

- `followup` cards have no `needs`; `side` cards are never the target of `then`.
- `then` names a card of the same area; `go` names an area, and its settings name that area's
  qualities.
- A formula's expressions may not use routines; a formula with inputs is used with `(…)`, one
  without is read like a quality. A routine is always used with `(…)`.
- `.Kind` and `.x` share one namespace of kinds and items; a bare `.x` must be unique, or be
  written `.Kind.x`.
- Names: globals (qualities, fixed values, formulas, routines, areas) share one scope. Each
  area's cards, options and qualities share the area's scope, reached from outside as
  `area.name`. Shadowing is an error. `ago` is a member of every card and option.

## LL(k) and line independence

### Parser decisions

| Decision | Deciding tokens | k |
|---|---|---|
| Top-level declaration | IDENT, `fixed`, `kind`, `formula`, `host`, `routine`, `area` | 1 |
| Area: shuffled, settings | `shuffle`, `(` | 1 |
| Card kind word | `again` `arrival` `followup` `side` or not | 1 |
| Card or option body: requirement, row, next option, close | `needs`, a row start, `do`/`say`, `end` | 1 |
| Option: name, or a fallback whose first row starts with a name | IDENT, then `=` `+` `-` `(` `.` (a row) or anything else (a name) | **2** |
| Option: titled or fallback | PROMPT or not | 1 |
| Row kind | PROSE, TAG, IDENT, `go`, `then`, `finish`, `if`, `stopping`/`cycle`/`shuffle` | 1 |
| Change: set, add, take away, use | after the shared `path`: `=` `+` `-` vs `(` | 1 |
| `if` group goes on | `else` `if`, `else` `:`, or anything else (the group has ended) | **2** |
| Variation group goes on | `else` or not | 1 |
| Formula: one line or table | `=` vs `if` | 1 |
| Table line | `else` `if` vs `else` `:` | **2** |
| `go` with settings | `(` or not | 1 |
| Inline form | after `{`: `if`, a variation word, or an expression start | 1 |
| Item plain or qualified, path goes on | `.` IDENT again or not | 1 |
| Text run goes on | PROSE or TAG next | 1 |
| Closer | `end` then the expected word (`area`, `card`, `formula`, `routine`) | 1 |

The largest k is 2; goals §4.1 allows 3. The parser never backtracks, sets no modes, reads each
token once, and keeps an explicit stack (area, card, option, row group, expressions) with a
limit of 32.

**Boundaries without terminators (§4.7).** Rows and declarations start with PROSE, TAG, IDENT
or one of `go then finish if else stopping cycle shuffle needs do say end card fixed kind
formula host routine area`. Expressions continue only with operators, `(`, `.`, `and`, `or`,
`mod`, `has` and `lacks`. No row starts with `-`, `(`, `.` or `[`, so `coins + offer` followed
by `stock - 1` splits in one place only. A `kind` declaration ends at the first item not
followed by `,`. `else` continues a group; it can't start a row of its own.

### Goals, rule by rule

- **§1.1–1.4.** Every line starts in code mode. Only line tokens (PROSE, PROMPT, TAG, comment)
  and STRING run long, and all end on their line. No block comments; recovery at the next
  newline.
- **§1.5.** `|`, `?`, `#`, `//` switch to a line token and `"` to a string, wherever they are
  read. In line text `{` switches to code, the `:` of an inline head back to choice text, and
  `{` inside a choice to code again. Only the bytes already read on the line decide.
- **§1.6–1.9.** Tabs and control bytes in line tokens and strings are errors; `\r\n` is
  accepted; identifiers are ASCII and never start with a digit; whitespace is not grammar (the
  formatter owns indentation).
- **§2.1–2.3.** Text is a run of `|` lines joined by adjacency; a comment or blank line inside
  doesn't end it. A title is its own kind (PROMPT), so it never joins the option's first text
  line.
- **§2.4.** A line starting with a line sigil is that token. Any other line is code and its
  first token, a keyword or a name, decides its kind.
- **§2.5.** 31 keywords, reserved everywhere, escaped with `@"…"`. No word is a keyword only
  at line start: `do`, `again`, `if` mean the same wherever they appear.
- **§2.6.** In code, each character has one meaning (`/` is division, `.` a path or item). In
  line text only `{ } \` are special, plus `/` inside an inline choice (tension 3).
- **§2.7–2.8.** Inline logic is read by a second scanner inside the token and can't cross the
  line end. URLs, `#`, `|`, `[`, `]`, `->` and `<-` are literal in text.
- **Comments.** `//` only; `///` and `//!` are errors; `////` is a comment; metadata is tags.
- **§3.1–3.5.** Areas, cards, formulas and routines open with a keyword line and close with
  `end` plus that keyword. Nothing closes implicitly: an area doesn't end at the next area, a
  card not at the next card. Depth can't jump: options exist only in cards, cards only in areas.
  Scope follows position: an area's qualities belong to the area.
- **§3.6.** `do`/`say` inside a card and `else` inside a row group are separators at their
  block's own depth (tensions 1 and 2).
- **§4.1–4.6.** LL(2) by the table. Reference kinds are visible in the syntax: a call has `(`,
  an item has a leading `.`, a move names its target after `go` or `then`, a number starts
  with a digit. A card count is read as a value because it is one (tension 6).
- **§4.7.** As above.
- **§5.** Four line sigils, 31 keywords, one card template, seven rows, one inline shape.

### Tensions

1. **Options as separators.** `do`/`say` end the previous option, and `end card` closes the
   card. This reads §3.6 ("a separator inside one block, such as `else`") to cover option
   headers, which carry a title and `needs` the way `else if` carries a guard. A stricter
   reading needs `end do` per option, about one line in six of 01.
2. **One-row groups have no closer.** `if c: ROW` / `else: ROW` is a chain of single rows that
   ends when no `else` follows, like Zig's braceless `if (c) a else b`. It isn't a block, so
   §3.1 doesn't apply, but a writer can't tell a group from its rows by a closing token. And
   because §2.2 joins adjacent text lines, a guarded text row covers the whole run below it:
   an unguarded line directly after guarded text needs a non-text row in between, or must be
   written first. The samples never need that.
3. **`/` in inline choices.** `/` is literal in text, division in code, and a separator inside
   `{if …: a / b}`. It has an escape (`\/`), but it is a third meaning for one character.
4. **Declarations without a keyword.** `coins = 20` at the top of a file declares; `coins = 20`
   in a card is an effect. The grammar position decides, not a mode, but the same line means two
   things.
5. **Moves are named jumps.** `go` sets the current area (a quality, so §1 of storylets.md's
   "assigning state replaces diverts" still holds), but `then` names a card to show next: a
   local divert, limited to follow-ups in one area and to the end of an option. 01's boarding
   area is a small graph again.
6. **Counts are values.** goals.md's decided namespaces give storylets their own form
   (`seen a.b`). E reads a card's name as its count, as Fallen London treats every card as a
   quality. Parsing doesn't depend on declarations, but a reader can't tell `booth` (a card)
   from `coins` (a quality) by its form.
7. **Glue on a title.** A final `\` is allowed on a `say` title and an error on a `do` title,
   which the parser checks, not the lexer.
8. **Line tokens after code.** A PROMPT ends a `do`/`say` line, and `if c: | text` puts a PROSE
   token after code, as C's choice headers did. The lexer is unaffected.

## Proposed goals changes

None of E needs a change to goals.md §1–§5. If E were chosen, the **Decided questions** section,
which records C's constructs, would need these changes. Each is proposed, not assumed:

1. **Namespaces.** Replace "`seen a.b` / `since a.b` a storylet" with "a card or option name,
   read as a value, is its count, and `a.b.ago` the picks since it played". Also add `.Kind`
   as every item of a kind. Why: one idea (everything is a quality) instead of two, and
   universes written where they are used.
2. **Sigils.** Keep the four line sigils and `{ } \`, and add `/` as a separator inside inline
   choices. Replace "blocks are `header:` … `end`" with "blocks open with a keyword line and
   close with `end` plus that keyword; conditionals and variations are one-row groups". Why: no
   blocks inside cards, and closers that say what they close.
3. **Which ink features to keep.** Replace the four mechanisms (state assignment, eligible
   decks, rules, `ask`) with: piles of cards in areas, `go` to change area (state), `then` to
   a follow-up card in place of `ask` and local diverts, `side` cards in place of threads,
   routines in place of tunnels, and formulas for computation. Drop `ref` and divert-target
   values. Why: the template is the language, and these keep every sample faithful.
4. **§3.6.** Add one sentence: "Option headers inside a card are separators like `else`; a
   one-row `if` group is not a block." Why: tensions 1 and 2 rest on this reading.

## Trade-offs

**Strengths**

- **Linear stories cost nothing.** A card plays once and the pile deals the next, so 01 has no
  stage enum and no flow conditions: its only `needs` lines are the story's own conditions.
- **Every card has the same shape.** Header, needs, rows, options, closer. A form editor or a
  board needs no prose parsing, diffs stay local, and the host's card table can explain why each
  card was or wasn't playable.
- **Order is local.** Only the current area's pile and the card's own option order matter. No
  priorities, and no file order across the story.
- **Cards hold no programs.** Seven kinds of row, one-row conditions, and no blocks inside a
  card. Computation has one home (formulas) and reuse another (routines), so a writer and a
  technical collaborator can split the work.
- **Moves also exit.** `go`, `then` and `finish` end everything that is running, which gives
  ink's tunnel override and makes `if … : go …` rows a readable decision table (02's endings
  are a pile whose `needs` are that table).
- **Scenes take values.** `go customer(who = "Pip", budget = 4)` starts a visit with area
  qualities; `arrival` cards play once per visit.
- **Spoken choices are written once** (`say`), and universes are named (`.Room`, `.Clue`).
- **LL(2)**, line-independent, the same four line sigils as C.

**Weaknesses**

- **Logic moves away from the card.** A branch longer than one row becomes a routine (03's
  `see_drifting`, `see_ship`), and temps become formulas at the top of the file (02's
  `profit`, `average`, `summary`). The card reads simply, but the reader has to look elsewhere.
- **Repeated conditions.** Two rows under one condition repeat it (02's warm weather, the
  spice restock, `check_stock`), and the writer must order text before the effect that changes
  the condition.
- **A condition covers the whole run of text below it.** Plain text right after guarded text
  needs something else in between.
- **Named jumps are back, in small form.** `then` is a local divert, and 01's boarding area is
  a little graph of follow-ups.
- **Simulations say `again` on nearly every card** (03), because the default suits linear
  stories.
- **Side cards add a second order** to learn: side text after the card's text, side options
  before the card's own.
- **31 reserved words**, among them `end`, `area`, `card`, `side`, `kind`, `if`, `do`.
- **Inline choices are trimmed**, so a choice carries its whole words (`{if day > 1: rang again
  / rang}`), and `/` needs `\/` inside one.
- **Power is gone on purpose:** no `ref`, no divert-target values, no recursion in routines,
  no blocks. Each sample still translates, but a story that needs these routes around them.
