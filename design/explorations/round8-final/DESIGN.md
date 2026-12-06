# Round 8: the final design

Made on 2026-12-06. Screenplay+ Stage ([round5](../round5/DRAFT.md) on
[Screenplay+](../round3-drafts/screenplay-plus/DRAFT.md)) with the round-6 review
([REVIEW.md](../round6-review/REVIEW.md)), the round-7 rewrites of the lantern fair
([COMPARISON.md](../round7-lantern-fair/COMPARISON.md)) and the maintainer's answers to the
13 questions in §8. goals.md is unchanged; §7 lists the changes this design needs, each to be
confirmed on its own. Checked by reading only: no parser exists.

## 1. The design in six sentences

A script reads like a screenplay: `wren: (sharp) | text` is a spoken line, `| text` is
narration, `do ? Title` is an option and `say ? 'Line'` one the player speaks. A level is a
folder of areas, piles of cards; the game starts a conversation by sending an event (`talk`,
`near`, `enter`, `use`, or `happen` with an item of the story's own), and the `on` line names
the areas that may answer, the first that has something to show wins (`on talk: standoff or
wren_stall`). A card's text and each option show once per visit; `once` means once in the
story, `again` every time. A nested question is written where it is asked (`ask … end ask`),
and a conversation ends when nothing is left to show; `finish` only cuts it short. A bark is
an area marked `bark` that only speaks and may play while a conversation waits. State is
variables (`var`) and the history of cards and options, read by path from anywhere and counted with
built-ins (`@times(bought_lantern)`).

## 2. Keywords: 32 (Stage: 40)

| Group | Words |
|---|---|
| Structure | `area` `card` `end` `do` `say` `with` `needs` `wants` `ask` |
| Declarations | `const` `var` `function` `routine` `extern` `enum` `character` `actor` |
| Dispatch | `on` `bark` |
| How often | `once` `again` `side` |
| Rows | `if` `else` `also` `go` `finish` |
| Conditions | `and` `or` `not` `has` `lacks` |

**Removed (9), added (1), renamed (5):**

| Keyword | Uses in the corpus (1086 code lines) | Now | From |
|---|---|---|---|
| `yes`, `no` | 7 | `true`, `false`: Zig's predeclared names, not keywords; `@"true"` escapes | Q19 |
| `mod` | 2 | `@mod(a, b)`, Zig's sign rule | A7 |
| `followup` | 9 | `ask … end ask` in place | A3, Q3 |
| `event` | 9, all built-in events | built-in events; a story's own are items of an enum | A5, Q2 |
| `plural` | 15 inline | `{@plural(n): coin / coins}` | Q9 |
| `stopping` | 3 | `@stopping:` row, `{@stopping: …}` inline | Q11 |
| `cycle` | 1 | `@cycle:` row, `{@cycle: …}` inline | Q11 |
| `shuffle` | 5 | `@shuffle:` row, `{@shuffle: …}` inline, `area x @shuffle` | Q11 |
| **`wants`** (added) | | shows an option greyed when its condition fails | Q4 |
| `fixed` → **`const`** | 4 | a value known at story start: `const DAYS = 3`; enumerations are an `enum` | Q14 |
| `quality` → **`var`** | 37 | story state: `var coins = 7` | Q14 |
| `host` → **`extern`** | 6 | `extern routine play_sound(name)`: Zig's word, ink's `EXTERNAL` | Q17 |
| `kind` → **`enum`** | 14 | `enum Goods: .herring, .ribbon`; `.Enum` is every item of an enum | Q17 |
| `formula` → **`function`** | 26 | a computed value: `function lantern_price = …`; `routine` stays for what does or prints | Q14 |

**Rare but kept:** `say` (4; Q10), `with` and `side` (6 each: the only way one card's options
join another's menu, ink's threads), `also` (8: the only multi-row branch), `lacks` (4: `not
x has y` misreads), `extern` (6: every engine call starts with it), `bark` (3, but it carries a
rule that must be visible where the cards are).

## 3. Built-ins (`@`, reserve no names)

Every `@name` is a built-in, in expressions, rows and inline forms. None reserves a name.
A built-in that computes a value always takes `( )`, even when empty (`@times(x)`,
`@turns()`). A built-in that shapes text takes `:` and the text after it, and `( )` only when
it has inputs (`@shuffle: row`, `{@em: tragedy}`, `{@plural(n): coin / coins}`); after an area
header, `@shuffle` sets how the area draws. (Q15)

| Group | Built-ins |
|---|---|
| Unchanged | `@turns()` `@max` `@min` `@int` `@floor` `@float` `@count` `@lowest` `@highest` `@value` `@item` `@random_item` `@range` `@seed_random` `@choice_count` |
| Arithmetic | `@mod(a, b)` (A7) |
| Counts | `@times(x)`, `@this_visit(x)`, `@picks_since(x)`; replace the members `.times`, `.this_visit`, `.ago` (Q12) |
| Variations | `@once`, `@stopping`, `@cycle`, `@shuffle`, as rows and inline (Q11) |
| Text | `{@plural(n): one / other}`, `{@pause(seconds)}`, `{@em: text}` (Q9) |
| Removed | `@event_item()` |

```
inline    = "{" ( expr | "if" expr ":" choices | BUILTIN [ args ] [ ":" choices ] ) "}" .
variation = BUILTIN ":" row { "else" ":" row } .       // @once @stopping @cycle @shuffle
```

A row that starts with `@` is a call (`@seed_random(7)`) when `(` follows, and a variation
when `:` follows: decided on the second token, so k stays at 2 there.

## 4. Rules

### 4.1 Lines

- `speaker: (cue) | text`. A cue is any name; the link collects at most 16 per character and
  the dock lists them, warning about a cue whose node has no animation of that name. The
  character header has no cue list. (D2, Q7)
- `| text` narration, `/// note` for translators and voice actors, `# tag` line tags. Text
  lines are exempt from the 100-column limit.

### 4.2 Areas, cards, options: how often

- A card's text and each option show **once per visit** to their area; `once` makes either
  once in the story, `again` every time. An area draws the top card that still has something
  to show. This replaces the shape rule, side text's own once-per-visit rule and the
  `this_visit == 0` idiom. (D1 (b), Q1)
- A **visit** is one stay in one area: it begins when an answered event, a bark, `start` or
  `go` enters the area, and ends when the run leaves it. A bark's visit is its one card.
  `@this_visit(x)` counts `x` in the latest visit of `x`'s own area. (A6)
- `do` options are actions; `say` options are spoken by the player, and their title is
  printed as the player's line. (Q10)
- Guide rule: name an option for what the player did (`bought_lantern`). (A10)
- Guide rule: write `once` wherever an option must never come back, even where the story's
  shape already makes it so. (Y4)
- `area` keeps its name; the guide and the dock call an area that answers `talk` a
  conversation. (Q13)

```
card   = "card" IDENT [ "once" | "again" | "side" [ "again" ] ] { needs } { row | option }
         "end" "card" .
option = ( "do" | "say" ) [ IDENT ] [ "once" | "again" ] [ "?" PROMPT ]
         { needs | wants } { row } .
```

### 4.3 Options shown but refused

`needs` hides an option; `wants` shows it greyed (the game gets `available = false`). A pick
of a greyed option plays only the option's `else:` row, which follows the `wants` lines; with
no `else:` the game refuses the pick. (N3, Q4)

```
do bought_lantern again ? Buy a lantern for {lantern_price} {@plural(lantern_price): coin / coins}
    wants coins >= lantern_price
    else: fenn: (gentle) | You're short, love. Haggle, or come back richer.
    coins - lantern_price
    give(.lantern)
```

### 4.4 Asking

- `ask … end ask` is a row of a card or of an option. Its options are offered at once; after
  the picked option's rows, play goes on after `end ask` (the gather). A move inside ends
  everything. Options inside belong to the area (`fenn_stall.promised_wave`). With nothing
  available and no fallback, the `ask` is skipped. (A3, round 7)
- A question asked from two places is written twice, each copy guarded against the other's
  history. (Q3)

```
ask = "ask" option { option } "end" "ask" .
```

### 4.5 Ending

A run with nothing left to show ends, as at `finish`; the debugger log names the area that ran
out. `finish` only cuts a run short. The dock marks each area that can end by running out, a
note the writer can dismiss, so an unintended end is visible before play. (A2, Q8)

### 4.6 Events and dispatch

- **Built-in events**, never declared: `talk(actor)`, `near(actor)`, `enter(actor)`,
  `use(actor, item)` and `happen(item)`. `use` and `happen` take an item of any enum. (A5, Q2)
- **A story's own events** are items of an enum it declares, answered with `happen`; every `on`
  line is checked against the enums. The host sends one by path:
  `Kreate.happen(&"fireworks")`. Item names are unique in the whole story; a clash is a
  link error naming both places. (Q2, Y3)

```
enum Moment: .fireworks, .bell_rings          // fair/fair.krt
enum Result: .won, .lost
on happen(.fireworks): fireworks_show
on happen(.won): victory_lap
```

- **Answers:** `on EVENT [ "(" key ")" ] ":" path { "or" path }`. Inside a character block
  the subject is that character; at folder scope the key names a prop, an item (`happen`), or
  a character declared in another level (§4.7). The first area that would draw a card starts
  a run; an area with nothing to show is skipped, which is how a standoff steps aside once
  played. One line per key per folder. (A4, D3)
- A non-bark event during a run **waits** until the run ends, then is answered. A moment that
  must play at once is a bark. (N4, Q6)

### 4.7 Actors, props and levels

- `actor "Wren"` in a character block names the Godot group of its node; `actor gate
  "MarketGate"` at folder scope declares a prop. (D4)
- **Per-level answers:** a level folder may answer a character declared elsewhere:
  `on talk(harbour.pip): pip_at_fair` in `fair/fair.krt`. Names resolve by path as
  everywhere, also in spoken lines (`harbour.pip: (eager) | …`). While that level's scene
  (`fair.tscn` for `fair/`) is loaded, the level answers the character **alone**: its own
  `on` lines don't apply there, for any event. (N2, Q5, Y1)
- A level may declare its own items (`enum FairGoods: .lantern`).

### 4.8 Barks

- `area NAME bark [ @shuffle ]` plays one card per bark, also while a run waits. Its cards
  hold only text, tags, `if`/`also` and variation rows: no effects, routine calls, moves,
  options, `with` or `ask`. Other cards may read its history (`needs fireworks_show`), and a
  character may bark while it speaks in the waiting run. An `on` line names only bark areas
  or only others. (A1, round 7)
- `@shuffle` (area, row, inline) plays every playable choice once per round, in a new
  random order each round, never the same choice twice in a row across rounds. (A9, Y2)

### 4.9 Text and translation

- All `{@…}` forms reach translators as placeholders they keep; the words inside
  `{@plural(n): …}` and `{@em: …}` are translated. (Q9)
- Guide rule: write whole sentences, not glued parts; one unit each for translators.
- Line IDs live in `lines.lock` and the PO catalog, never in the source.

## 5. Details round 7 had to invent, now rules

Options inside `ask` belong to the area; an empty `ask` is skipped; an event without an actor
is answered by a folder line; the host sends a story item by path; other cards may read a
bark's history; a character may bark while it speaks in the waiting run. Guide example: a
card whose only choice is an `ask` plays once per visit; a card with options keeps its menu
until `finish`.

## 6. Not adopted

Group = path; dropping `ask` or `also`; `near` as the bark event; `needs` on an area instead of
the would-draw dry-run; areas inside characters; one-line extern routines; a game-set `level`
variable; `@level`; an area kind that interrupts a waiting run; a named shared question; the
project-wide grey setting; renaming `area`.

## 7. goals.md changes this design needs (exact text comes one at a time)

1. Screenplay+'s 13 pending changes, with 4-5 (built-ins), 8-10, 12 and 13 reworded here.
2. Decided questions, ink features: `ask … end ask` replaces the `then`/`followup` sentence;
   option lifetimes as in §4.2; running out ends a run (§4.5).
3. Decided questions, Namespaces: "qualities, fixed values, formulas" become "variables,
   constants, functions"; characters,
   props and per-level answers as in §4.6-4.7.
4. Built-ins: `@name:` variations and `{@…}` inline forms besides `@name(…)` calls; count
   built-ins replace reserved member names.

## 8. Answers

| Q | Question | Answer |
|---|---|---|
| Q1 | Option lifetime when an option says nothing | once per visit (D1 b) |
| Q2 | A story's own events | items of an enum, built-in `happen` |
| Q3 | A question asked from two places | written twice |
| Q4 | Options shown but refused | `wants` per option, `else:` answers the pick |
| Q5 | A character answering differently per level | `on talk(harbour.pip)` in the level folder |
| Q6 | A non-bark event during a run | waits until the run ends |
| Q7 | Cues | free words, the dock lists them |
| Q8 | Running out of cards | ends quietly, logged, the dock marks such areas |
| Q9 | `plural` and inline effects | `@` built-ins |
| Q10 | `say` | kept |
| Q11 | Variation words | `@` built-ins (`@once` `@stopping` `@cycle` `@shuffle`) |
| Q12 | Counts | `@times(x)`, `@this_visit(x)`, `@picks_since(x)` |
| Q13 | Rename `area` | kept |
| Q14 | Declaration words (maintainer's own change) | `const`, `var`, `function` (Zig's words); `routine` kept |
| Y1 | A level answering a visiting character | replaces the character's own lines there |
| Y2 | `@shuffle` after the first round | a new random order each round, no repeat |
| Y3 | Item names | unique in the whole story |
| Y4 | `once` where the story's shape makes it true | write it anyway (guide rule) |
| Q15 | Parentheses on built-ins | values always `( )`; text forms `:` and `( )` only with inputs |
| Q16 | Fold `function` into `const` or `routine` | no: `const`, `var`, `function`, `routine` stay four words |
| Q17 | Zig's words for two more keywords | `host` → `extern`, `kind` → `enum`; still 34 keywords |
| Q18 | How samples are checked | story tests: `tests/<name>.krtest`, a tool file format run by `kreate test`, no keyword (spec §11.2) |
| Q19 | Booleans | `true`/`false`, predeclared names as in Zig; `yes`/`no` are no longer keywords (32); guide: prefer a history (`bought_ticket`) to a flag variable |
| Q20 | Keep `wants` | yes, unchanged |
| Q21 | What a constant may compute | anything reaching only constants, literals and parameters (functions and value built-ins included), worked out at link time with step and depth limits; folder and character variables' starting values alike |
| Q22 | An extern routine without a fallback | `extern routine NAME(params)` alone does nothing when unbound; the block form keeps its fallback rows; one token decides |
| Q23 | Greyed options and the fallback | greyed options are shown; the fallback is taken only when no option is shown; a card that can show only greyed options needs a titled exit, or the dock warns |
| Q24 | Extern routines and state | a bound one may `set_value` during the call; the next row reads it; never run in a trial run |
| Q25 | Enum keys and specificity | confirmed: enum keys in `on` lines; the most specific matching line answers alone, no fall-through |
