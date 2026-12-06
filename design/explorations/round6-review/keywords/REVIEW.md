# Round 6 review: keywords

**Lens.** Every one of Screenplay+ Stage's 40 keywords is reserved everywhere, so each one costs a
word to learn and a name writers lose; I ask of each whether it carries meaning that nothing
cheaper can carry without hiding a rule. Result: **38 keywords** (drop `fixed` and `mod`), one
keyword moved to where its rule applies (`bark`), one default flipped so the most-typed modifier
(`again`) leaves the options, and two places where an existing keyword makes a hidden rule visible.

Checked by reading only: no parser exists. Counts: a throwaway script over each line's code part
(no text, comments, tags or notes) and each inline `{…}` head; closers count (`end card` is one
`end`, one `card`). **Story**: round 5's `story/`, 465 lines; **samples**: 01–03, 807 lines.

## 1. The audit

W = a writer types it, D = a level or systems designer, P = the programmer. `+n` = inside `{…}`.

| Keyword | What it does | Story | Samples | Who | Verdict |
|---|---|---|---|---|---|
| `area` | opens a pile of cards, a place | 16 | 26 | W | keep |
| `card` | opens a card | 44 | 68 | W | keep |
| `end` | closes a block with its keyword | 37 | 62 | W | keep (goals §3) |
| `do` | option header; untitled = fallback | 22 | 33 | W | keep (goals §3.6 names it) |
| `say` | option whose title is echoed as the player's line | 0 | 4 | W | keep (§3) |
| `with` | joins named side cards to a menu | 2 | 4 | W | keep |
| `needs` | a card's or option's requirement | 17 | 36 | W | keep |
| `quality` | declares state: folder, area (per visit), character | 5 | 23 | W | keep |
| `character` | opens a character | 10 | 0 | W | keep |
| `formula` | a value worked out when read | 1 | 24 | W/D | keep; absorbs `fixed` |
| `routine` | a named list of rows | 4 | 14 | D | keep |
| `host` | a routine the game binds | 2 | 1 | P | keep; one-line form (P5) |
| `fixed` | a constant | 0 | 4 | P | **remove** → `formula` or `kind` (P3) |
| `kind` | declares a kind and its items | 2 | 7 | W/D | keep; see Q3 |
| `once` | card once in the story; variation `once:` | 4 | 4 +1 | W | keep; also on options (P4) |
| `again` | passage on every draw; option that stays | 15 | 12 | W | keep for cards; off options (P4) |
| `followup` | a card only `ask` shows | 2 | 1 | W | keep (§3) |
| `side` | a card only `with` joins | 2 | 4 | W | keep (§3) |
| `if` | conditional row, inline `{if}` | 8 | 46 +11 | W | keep |
| `else` | next branch; next variation choice | 9 | 42 | W | keep; also the fallback key (P6) |
| `also` | second row of one branch | 1 | 6 | W | keep (§3) |
| `go` | move to an area | 0 | 18 | W | keep |
| `ask` | play a followup's options, then resume | 2 | 1 | W | keep |
| `finish` | end the run | 8 | 7 | W | keep |
| `stopping` | variation: in turn, then the last | 0 +2 | 3 +1 | W | keep |
| `cycle` | variation: round and round | 0 +1 | 1 +1 | W | keep |
| `shuffle` | variation: random; random-draw area | 2 | 2 +1 | W | keep |
| `plural` | `{plural n: coin / coins}` | 0 +3 | 0 +4 | W | keep (§3) |
| `and` `or` | logic | 0, 0 | 6, 2 | W/D | keep |
| `not` | logic, binds looser than comparisons | 1 | 1 | W/D | keep |
| `has` | set (or text) contains | 0 | 17 | D | keep |
| `lacks` | `not (a has b)` | 0 | 3 | D | keep (§3, rejected removal) |
| `mod` | remainder | 0 | 2 | P | **remove** → `@mod(a, b)` (P2) |
| `yes` `no` | booleans | 1, 1 | 2, 1 | W | keep |
| `actor` | character's handle line; prop; event subject | 10 | 0 | W/D/P | keep, also for props (§3) |
| `on` | answers an event with areas, in order | 7 | 0 | W | keep |
| `event` | declares an event and its shape | 4 | 0 | P | keep |
| `bark` | event flag; makes its answer areas barks | 1 | 0 | P | **move** to the area (P1) |

Also reserved: the members `times`, `ago`, `this_visit`; built-ins (`@max`) reserve nothing. In
the game story `again` (15, all on options) is the most-typed modifier; `go`, `say`, `fixed`,
`mod`, `has`, `lacks` never appear; `actor`, `on`, `event`, `bark` cost 22 tokens in 465 lines.

### Names a writer loses

| Keyword | Plausible name it blocks | Likelihood |
|---|---|---|
| `kind` | a cue: `character hilde (dry, stern, kind)`; a trait quality | high: cues are adjectives |
| `host` | a character: the inn's host, a party host | high |
| `end` | a card: `card end` in an `ending` area | medium |
| `side` | a quality: the market wrote `quality sided` next to `kind Side` | medium |
| `finish` `event` `card` `quality` `actor` `bark` | a race's finish, "the event", a card game, goods' quality, a theatre troupe, a dog | medium |
| `ask` `go` `yes` `no`; `fixed` `cycle` | options `do yes ? 'Yes.'`, `do ask ? …`; the boat is `fixed`, a moon `cycle` | medium, low |

The rest, `with`, `also`, `again` and `on` included, block nothing plausible. Items and path steps
after a dot never collide (`.side`, `harbour.pip.host`).

## 2. Proposals, ranked by value

### P1. `bark` moves from the event to the area

Whether `oskar_calls` may hold options is decided by a flag on `near` in `story.krt`, through an
`on` line in Oskar's block: three places from the area it restricts, typed by the programmer, binding
the writer.

```
// before: story.krt:38, market.krt:206, market.krt:241
event near(actor) bark
    on near: oskar_calls
area oskar_calls shuffle
// ----- after
event near(actor)
    on near: oskar_calls
area oskar_calls bark shuffle
```

- Rules: a `bark` area has no card with options, `with`, `ask` or move, checked at the area. It
  may stand in any `on` line. Dispatch: the first area in the pile that would draw wins; a bark
  area barks, any other starts a run. During a run non-bark areas are skipped, so a bark can
  still play; if none would draw, `busy`.
- Saves: the rules "every area in a bark event's line is a bark area" and "a bark area appears
  in no non-bark line"; the plugin's shape check loses its bark flag. Gains: `on talk:
  oskar_calls` (a busy NPC answers a click with one line) and `on near: halt, oskar_calls` (a
  guard who stops the player) become writable; today `near` can never start a conversation.
- Costs: dispatch now asks each area its kind (one bit). Same keyword count. goals.md: none.

### P2. `mod` becomes `@mod(a, b)`, as in Zig

```
// before: 02:152, 03:95
    if day mod 2 == 0 and not sold_out_once: weather_mood + 0.25
    tide = @item(.Tide, @value(tide) mod @count(.Tide) + 1)
// ----- after
    if @mod(day, 2) == 0 and not sold_out_once: weather_mood + 0.25
    tide = @item(.Tide, @mod(@value(tide), @count(.Tide)) + 1)
```

- Saves: a keyword, an infix word in precedence level 6, and a sign question: cards.md §6.4 gives
  `mod` the sign of the left operand (Zig's `@rem`); Zig's `@mod` takes the right's, which is what
  cycling a kind wants (`@mod(-1, 4)` is 3). `@min`, `@max`, `@int` already live there.
- Costs: 4 more characters per use; 2 uses in 1272 lines, both systems code. goals.md: none.

### P3. `fixed` goes: a constant is a formula without inputs, an enum is a kind

Two of the four `fixed` lines in the corpus are a missing kind.

```
// before: 02:28–31, 02:183, 02:52
fixed DAYS = 3
fixed START_COINS = 20
fixed PEPPER = 1
fixed SAFFRON = 2
    quality spice = PEPPER
    if spice == PEPPER: 2
// ----- after
formula DAYS = 3
formula START_COINS = 20
kind Spice: .pepper, .saffron
    quality spice = .pepper
    if spice == .pepper: 2
```

- Saves: a keyword, a declaration kind and its rule ("computable at start"). A formula without
  `( … )` is read like a quality and can't be assigned (cards.md §4.3, §5.2), so `DAYS` behaves
  as before; nothing in the grammar needs a compile-time constant.
- Costs: `formula DAYS = 3` reads heavier than `fixed`; the "computable at start" check is gone,
  so a "constant" may read a quality. Frees `fixed` as a name.
- goals.md: **Decided questions, Namespaces**: "Globals (qualities, fixed values, formulas,
  routines, areas)" → "Globals (qualities, formulas, routines, areas)" (Screenplay+ change 8 edits
  the same sentence; fold it in there).

### P4. Options stay by default; `once` marks the one-time option; `again` leaves the options

In the game story, 15 of 21 titled options say `again`; of the other 6, only 2 rely on "used up
for good" (`Show the gull feather`, `Ask Pip for a tip`); the rest are asked once or guarded.

```
// before: market.krt:171, 177; harbour.krt:57
    do haggle again ? Haggle
    do again ? Back to the square
    do ? Show the gull feather
// ----- after
    do haggle ? Haggle
    do ? Back to the square
    do once ? Show the gull feather
```

- Saves: 15 `again` in the story for 2 `once`. One rule instead of two: "what has options stays,
  and so do options; a passage plays once per visit; `once` is once in the story; `again` is a
  passage on every draw" (`card tick again`, `side again`: 2 uses left, both in 03).
- Costs: ink-style prose goes the other way: 01–03 lose 10 `again` and gain 13 `once` (01: 7,
  e.g. `wander`, both clerk `say`s; 02: `Show the saffron`, `haggled`; 03: 4). An option missing
  its `once` repeats instead of vanishing, which the first test shows.
- goals.md: **Decided questions, ink features** (Screenplay+ change 12's text): append "An option
  stays until a move ends the card; `once` on an option uses it up for good." See Q1.

### P5. `host routine` is one line, with no body

All three host routines in the corpus have empty bodies (story.krt:44, market.krt:44, 02:101):
`host routine leave_market` + `end routine` becomes `host routine leave_market` alone.

- Saves: one line and two keyword tokens per host routine, and the concept "fallback body". The
  header decides (a `host routine` never has a body), so no block closes implicitly (goals §3.3).
  Unbound, the call does nothing; Try and the stand-alone reader log it.
- Costs: no stand-in rows for tests (a fake `give` that sets a quality). Low value. goals.md:
  none.

### P6. The story-wide fallback answer says `else`, as Zig's `switch` does

Round 5 C2: a folder-scope `on` without an actor answers any actor in the whole story that has
no line of its own. The same text means two things by position:

```
    on talk: standoff, wren_stall          // market.krt:141, in character wren: Wren only
on talk: wren_stall                        // at folder scope: every actor in the story
```

A folder-scope line in `market.krt` would answer a click on Mara in the harbour. After,
`on talk(else): square`: any actor without an `on talk` of its own.

- Saves: the misread; `on talk:` without a key is then always "this character". No new keyword:
  `else` already means "everything not listed" in kreate rows and in Zig's prongs. A bare
  folder-scope `on talk:` becomes an error ("write `on talk(else)`, or put it in a character").
- Costs: one grammar alternative in `key`; no line in the corpus uses the fallback yet. goals.md:
  none.

## 3. The reverse check: where a keyword removes a hidden rule

| Hidden rule | Keyword fix | Verdict |
|---|---|---|
| A bark area is one an event elsewhere says it is | `bark` on the area | **do it** (P1) |
| Folder-scope `on talk:` answers every actor | `(else)` key | **do it** (P6) |
| Passage once per visit, menu stays (shape rule) | `arrival` (cards.md) on passages | no: 9 of the story's 12 passages want the default |
| The standoff asks at once through an untitled `do` (market.krt:99–100) | none needed | allow `ask` as a card row (Screenplay+ unsure 4) |
| Formula vs routine by body | already a keyword | keep both: 02's `coin_text` body `if n == 0: \| no coins` returns as a formula and prints as a routine |
| A card is never drawn because `ask`/`with` names it | `followup`, `side` already | keep both; deriving them from the use site is action at a distance |
| A routine the game may replace | `host` already | keep; binding any routine by name would let the game override writers' rows |

The shape rule needs four explaining comments (harbour.krt:32, market.krt:51, 184, 275), and
under round 5 every `talk` is a new visit, so a beat missing `once` replays on every click. Still
no word on every passage: the editors' derived-kind label and the dock's Try matter more now.

### Considered and rejected

- `lacks` → `not … has`: `needs not known has .ship_drifting` reads "needs (not known) has",
  English for "unknown". `lacks` reads right and blocks no name. Keep.
- `also` → `and:`, variation `else:` → `or:`: `and`/`or` continue an expression (goals §4.7).
- `say` → `do` plus a `|` line: the title is written and translated twice and can drift.
- `followup` + `side` → one "never drawn" word, or derived from `ask`/`with`: the use site would
  decide whether `needs` hold and whether text prints once per visit.
- `kind` dropped (`Side: .undecided, .wren`): reads as a speaker line `wren: …`, needs k = 3.
- `plural` and the variation words → `@plural:` etc.: a call's clothes on a non-call form.
- `formula` + `routine` → Zig's one `fn`: see `coin_text` above. `event` → a fixed host
  vocabulary (DRAFT's 38): no check without the host, no level events (`market.bell`).
- The handle in the header (`character wren "Wren"`): an unexplained string beside `| Wren`.
- `yes`/`no` → items `.yes`/`.no`: booleans become a kind; `needs not ticket` loses its type.
- `prop` for props (DRAFT unsure 1): `actor gate` reads oddly, but `event talk(actor)` already
  names characters and props as one thing, and to game developers an actor is any scene object
  (Unreal). A second word splits that concept and costs a keyword. Keep `actor`.

## 4. Proposed keyword set: 38

| Group | Words |
|---|---|
| Structure (7) | `area` `card` `end` `do` `say` `with` `needs` |
| Declarations (6) | `quality` `character` `formula` `routine` `host` `kind` |
| The game (3) | `actor` `on` `event` |
| How a card or area plays (5) | `once` `again` `followup` `side` `bark` |
| Rows (9) | `if` `else` `also` `go` `ask` `finish` `stopping` `cycle` `shuffle` |
| Text (1) | `plural` |
| Conditions and values (7) | `and` `or` `not` `has` `lacks` `yes` `no` |

Removed: `fixed`, `mod`. Moved: `bark` (event → area). Reused: `once` on options, `else` as the
fallback key. goals.md changes: P3's Namespaces wording, P4's ink-features sentence; both edit
sentences Screenplay+'s changes 8 and 12 already rewrite.

## 5. The market with this set (excerpt, ~40 lines)

story.krt changes one line: `event near(actor)`, no `bark`. market.krt lines 33–45 and Oskar
(196–258), with `hello`, `pepper_nose`, `cod` and `sulk` unchanged and left out:

```
// The market's entrance: an Area2D in the scene, in the group "MarketGate".
actor gate "MarketGate"
on enter(gate): standoff, square

// The game walks the player out and loads the next scene. A host routine has
// no body; without a game (Try, the reader) the call is only logged.
host routine leave_market

character oskar (booming, laughing, sulking)
    | Oskar
    actor "Oskar"

    on talk: standoff, oskar_stall
    on near: oskar_calls
end character

area oskar_stall

// Options stay until a move ends the card; nothing here says `again`.
card counter
    do herring ? Buy a herring for 2 coins
        needs coins >= 2
        coins - 2
        give(.herring)
        oskar: | Wrapped in yesterday's news. Enjoy.

    do ? Back to the square
        finish
end card

end area

// A bark area: each answer plays one card and never waits. No options,
// `with`, `ask` or move, checked here, not in story.krt.
area oskar_calls bark shuffle

card fresh
    needs sided != .wren
    oskar: (booming) | Herring! Fresh herring!
end card

end area
```

Whole market file: 10 `again` removed, no `once` added, `end routine` gone, `bark` moved in.
Harbour: 4 `again` out, 1 `once` in (the gull feather); Pip: 1 out, 1 in (the tip).

## 6. Questions for the maintainer

1. **Option default (P4).** Game menus repeat (15 : 2 in the story), ink-style prose doesn't
   (13 : 10 the other way in 01–03). Which genre sets the default?
2. **`bark` on the area (P1).** May a `near` answer start a full conversation (a guard who stops
   the player), and may `talk` answer with a bark? P1 allows both.
3. **`kind` and `host` as names.** Both block likely names (a cue `kind`, a character `host`).
   Accept the `@"kind"` escape, or rename (`enum` from Zig; `game routine`)? I'd keep both words.
4. **Host routine fallbacks (P5).** Are stand-in bodies for tests wanted? If yes, keep the block.
