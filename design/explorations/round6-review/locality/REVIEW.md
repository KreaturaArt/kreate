# Round 6 review: locality

**Lens.** For every construct of Screenplay+ Stage I asked what a reader must know, beyond the
line and its enclosing block, to say what the line does at run time. Lexical lookup into
another file is cheap; the worst cases are lines whose meaning is set by a line elsewhere that
does not name them, or by run-time state the reader can't see.

Checked by reading only: no parser, runtime or plugin exists. Sources: round5/DRAFT.md and its
story, round3-drafts/screenplay-plus/DRAFT.md and samples 01–03, goals.md, cards.md §3–§8,
round3/again-default and round3/side-card-order NOTES.

## 1. The evidence in one count

The round-5 story explains its own semantics in comments. Each exists because the line it
sits on does not say what it does:

| Comment (file:line) | Hidden rule it explains |
|---|---|
| market:37, 95 "the standoff while it has a card to play"; "has nothing to draw, so the standoff stops answering" | dispatch dry-run (C3) |
| market:38, 184 "Coming back through the gate is a new visit"; "every `use` is a new visit" | what a visit is |
| market:51, 275; harbour:32 "A passage: once per visit"; "It has options, so it comes back after every pick" | shape rule |
| market:99 "an option without a title runs by itself when nothing else is offered" | fallback trick (I7) |
| market:145, 281; harbour:34 "`this_visit` counts the picks in this visit" | `this_visit` |
| market:238 "A bark area: passages only, no options, `with`, `ask` or move" | bark rules from story.krt |
| harbour:23, 65 "this one included"; "the nested answer and this pick included" | `.times`, `.ago` |
| harbour:44, 56 "Plain options are picked once for good" | option default |
| pip:12 "A side card is looked up where it is written" | side-card lookup |

Seventeen comments in 420 lines. Some are tutorial, but nine explain a default a writer meets
on every card or conversation: the shape rule (3), the option default (2), what a visit is (2)
and the dispatch dry-run (2).

## 2. Every construct, rated

**L** the line; **B** its block (card, option, character, area); **X** another block or file,
found by following a name; **A** a line elsewhere that does *not* name this one (action at a
distance); **R** run-time or engine state. The rating is the worst thing the reader needs.

| Construct | Example | Rating | What else the reader needs |
|---|---|---|---|
| Text, `also:`, `if`/`else`, `{plural}`, `///`, `finish`, `event`, `needs`, `.times`, `actor`; `once`/`again`/`followup`/`side` on a card | `card quarrel once` | L | the line above; values; "this one included"; the scene |
| Variation rows and forms | `shuffle: \| A boy ran…` | B | pace = how often the card plays |
| Spoken line | `wren: (sharp) \| Oskar!…` | X, R | cue list in `character wren`; node in group "Wren" |
| Card with no kind word | `card noise`, `card counter` | B | shape rule: scan the card for `do`/`with` |
| Card's own text in a card with options | 03 `card kitchen` | B | prints on *every* step, unlike side text |
| Option with no `again` | `do ? Show the gull feather` | L* | *by absence: gone for the whole story |
| Untitled `do` (fallback) | `face_off`'s `do` | B, R | runs only if no titled option, side cards' included, is offered |
| History name | `needs oskar_stall.herring` | X | that `herring` is an option there, not the item `.herring` |
| `.ago` | `talk_mara.ago > 2` | R | global pick clock; ask answers count; pick counted before rows |
| `.this_visit` | `wren_stall.haggle.this_visit` | **R** | the area current *where the formula is read* |
| What a visit is | `card noise` per visit | **R** | every event, `start`, `go` and bark starts one; the game decides |
| Pile order, draw from the top after each pick | `fish_smell` above `counter` | B | a passage above a menu fires mid-conversation once its `needs` turn true |
| `ask C` and its gather | `ask come_along` | X | a move in `C` ends the gather |
| A missing `finish` | area `wren_herring` | **R** | run out is a run-time error, found only by playing |
| Bare quality, dot paths across folders | `feud + 1`, `harbour.pip.at_market` | X | where declared; lexical, and shadowing is an error, so one meaning |
| `quality` line | `quality trust = 0` | B | lifetime: the story in a character, one visit in an area |
| `with` side card | `with pip.on_pier` | X, R | its `needs`, text, options; text once per visit *of the joining area* |
| Prop and its `on` | `on enter(gate): standoff, square` | X | the `on` line may be in any file of the folder |
| `on` priority, "first area that would draw" | `on talk: standoff, wren_stall` | **X, R** | every card of each area, at C3's assumed state (qualities reset, per-visit cards fresh) |
| Answer pile merge, any-actor `on` | `on talk: x` at folder scope | **A** | any file of the story can add to Wren's pile, or answer Pip |
| `on near:` is a bark | `on near: oskar_calls` | **A** | `bark` is on `event near` in story.krt |
| Bark-area restrictions | `area oskar_calls shuffle` | **A** | the area doesn't say it is one; story.krt does, via an `on` line |
| Bark while a run waits | `oskar_calls` during the standoff | **R** | a bark may change qualities under a menu already offered |
| Busy events, `@event_item()`, host routines | `give(.pepper)` | R | engine rules and bindings |

The five least local: the any-actor `on` line (A), `bark` on the event (A), bark state during
a waiting run (R), the dispatch dry-run (X, R), `this_visit` and "visit" (R). P1, P2, P6 and P7
address them. P3–P5 fix smaller hidden rules that writers meet more often; P8 is minor.

## 3. Proposals, ranked by value

### P1. Answers live with their actor: drop any-actor `on` lines

C2 lets a folder-scope `on` with no actor answer "any actor without a line of its own"; C3
joins "any" lines into every pile, most specific first. The two disagree (does `on talk: x`
join Wren's pile or only answer Pip?), C3's list (actor+item, actor+kind, any+item, any+kind)
has no actor-only or any-only level, and since a key exists once in the whole story, a line in
`harbour.krt` answers actors in the market. It reaches the whole story and names nothing it
affects. The story doesn't use it.

```
// before: market/market.krt, folder scope (C2's fallback; the story has none yet)
on talk: square                // answers Pip in the harbour too, and maybe joins Wren's

// after: that line is an error, "name a prop, or write it in the character"
character pip (cheerful)
    | Pip
    actor "Pip"
    on talk: pip_chat
```

- Saves: a concept (the "any" key), two of C3's four levels, a spec contradiction. A pile is
  built from lines that name the actor: the character's block, or the prop's line.
- Costs: no catch-all. The game handles `unanswered` (C5 already returns it). If a default is
  wanted later, it goes on the event, the one place that names it: `event talk(actor): shrug`.
- goals.md: none.

### P2. `bark` is a word of the area, and a bark only speaks

Whether `on near: oskar_calls` waits, whether `oskar_calls` may hold an option, and whether it
plays during a run are all decided by `bark` on `event near` in story.krt. The area, where the
restrictions bite and the error is reported, doesn't say it. And C4 lets a bark card change
qualities while a run waits, under a menu whose `needs` were worked out before.

```
// before
event near(actor) bark         // story.krt
    on near: oskar_calls       // market.krt, character oskar
area oskar_calls shuffle       // market.krt: nothing here says "bark"

// after
event near(actor)
    on near: oskar_calls
area oskar_calls bark shuffle
```

- Rules: `area = "area" IDENT [ "bark" ] [ "shuffle" ] …` (k = 1). A bark area holds passages
  of text, tags, `if` and variation rows only: no effects, uses, moves, options, `with` or
  `ask`. An `on` line names bark areas only or none. A pile of bark areas plays one card even
  during a run; any other pile during a run is `busy`.
- Saves: the area says what it is; a conversation reads the same whether or not barks fire.
  Keywords stay 40 (`bark` moves). Oskar's barks change only in the header.
- Costs: a bark changes nothing but its own histories (`fresh.times`). The plugin's shape
  check no longer sees `bark`; the runtime answers `barked` from the pile.
- goals.md: none.

### P3. `ask` as a row of a card (removes the untitled-`do` trick)

To ask at once, `face_off` wraps its question in a fallback `do`. A fallback runs only when no
titled option is collected, side cards' included, so adding a `with` line or a titled option
silently turns the question into a menu entry that never runs. Screenplay+ I7 and its Unsure
list name this already.

```
// before (market.krt:101, shortened)
card face_off once
    oskar: (booming) | Go on. Whose stall is the better one?
    do
        ask take_sides
        | Old Hilde pushed between them with a tray of buns.
        finish
end card

// after
card face_off once
    oskar: (booming) | Go on. Whose stall is the better one?
    ask take_sides
    | Old Hilde pushed between them with a tray of buns.
    finish
end card
```

- Saves: one line, one hidden dependency, one trick in the guide.
- Costs: a waiting ask is saved as a card path *or* an option path, plus the `ask` ordinal.
- goals.md: Screenplay+ change 13 (proposed): "the option that asked carries on after the
  answer" → "the card or option that asked carries on after the answer".

### P4. Options: no word means once per visit; `once` marks once for good

An option without a word is used up for the whole story: the strongest effect an option can
have, written as the absence of a word, while on a card the absence means "once per visit".
Round 5's conversations say `again` on 15 of 21 options and write "once per conversation" as
a counter (`needs ferry.this_visit == 0`). round3/again-default found the other side: 02's
*Show the saffron* and *Wave {who} on* reach only the first customer, a latent bug (shared
with ink) that "for good" causes and "per visit" fixes.

```
// before (harbour.krt:36, 57, 64)
    do ferry again ? Ask about the ferry
        needs ferry.this_visit == 0
    do ? Show the gull feather
    do again ? Leave

// after
    do ? Ask about the ferry
    do once ? Show the gull feather
    do ? Leave
```

- Saves in round 5: 11 of 15 `again` (the three purchases and haggle keep it), both
  `needs x.this_visit == 0` lines and the names they needed; adds 2 `once` (gull feather,
  Pip's tip). Cards and options then read alike: no word = once per visit, `once` = once in
  the story, `again` = every time.
- Costs: ink's `*` is once for good. 01 needs `once` where it re-enters an area (by my reading
  3: the clerk's gulls question, *Walk along the pier first*, *Stand at the rail*). 03 visits
  its one area once: no change. 02 changes behaviour, to what it means.
- Grammar: `("do" | "say") [ IDENT ] [ "once" | "again" ] …`; k stays 2.
- goals.md: Screenplay+ change 12 (proposed), append: "An option is offered once per visit
  unless it says `once` (once in the story) or `again`."

### P5. A link error for an area that can only run out

`shoo` must end in `finish`, or the run runs out of cards after it: a run-time error, found by
playing. An area (not a bark) with no option, `with`, `ask`, move or use of a moving routine in
any card can only run out, and that is decidable from the source.

```
// before: without its `finish`, this compiles and fails on the first herring
area wren_herring
card shoo
    wren: (disgusted) | Get that fish away from my saffron!
    feud + 1
end card
end area
// after: link error at `area wren_herring`: "nothing here offers a choice or moves,
// so the run would run out; end a card with `finish`"
```

- Saves: a run-time error class, for the common one-reaction area. Costs: one check.
- goals.md: none.

### P6. Define a visit, and anchor `this_visit` to its own area

`x.this_visit` counts since "the current visit of the current area". So the folder-scope
`pepper_price` read anywhere but at Wren's stall is always 5: a formula's value depends on
where it is read. "Visit" is defined in no one place: `go`, `start`, every answered event and
every bark begin one. Inside a bark, which "never touches the current area", `this_visit` has
no stated meaning.

```
// the same lines, a different meaning. The spoken line is made up; under today's rule it
// always says 5, because Oskar's stall is the current area.
formula pepper_price = @max(5 - 2 * wren_stall.haggle.this_visit, 1)
oskar: | Wren's asking {pepper_price} for pepper today.
```

- Rule: "A visit is one stay in one area: it begins with an answered event, a bark, `start`
  or `go`, and ends at the next of those or `finish`. `x.this_visit` counts x's plays in the
  latest visit of the area x belongs to." Options of a character's side cards belong to no
  area; `this_visit` on them is an error (unused in the samples).
- Saves: a formula means the same everywhere. Costs: one rule reworded, one new error.
- goals.md: Screenplay+ change 10 (proposed): "`x.this_visit` how often in the current visit"
  → "`x.this_visit` how often in the latest visit of its area".

### P7. Areas say when they answer (`needs` on an area) instead of the dry-run

`on talk: standoff, wren_stall` hides when the standoff steps aside: the reader must read every
card of `standoff`, know `face_off` is `once`, and know C3's dry-run state (area qualities
reset, per-visit cards fresh, `this_visit` 0). Round 5 sells "no flag" as a pro; through this
lens it is the rule a writer can't see.

```
// before (market.krt:97)
area standoff
card face_off once
    needs feud >= 3

// after
area standoff
    needs feud >= 3
    needs not face_off
card face_off once
```

- Rule: an event starts the first listed area whose `needs` hold; an area without `needs`
  always answers; drawing nothing then is the run-out error. Area `needs` are checked when any
  visit begins, `go` included.
- Saves: the dry-run and its three assumptions; the condition sits at the area's top.
- Costs: one more line here; "steps aside by itself" is gone, and a forgotten
  `needs not face_off` makes the standoff answer, draw nothing and fail. Medium-low confidence.
- goals.md: none.

### P8. Drop `side again`; text that repeats every step is a row of the card

Side text prints once per visit, `side again` text every step, a card's own text every time
the card is drawn: three frequencies for `|` lines, two set far from the card they follow.
Only 03's `company` uses `side again`.

```
// before (03_lighthouse_night.krt:160, 250)
card kitchen
    with company, mara, tobin, exits
card company side again
    needs people_here != []
    | {list_people(people_here)} {plural @count(people_here): was / were} here.

// after
card kitchen
    show_company()
    with mara, tobin, exits
routine show_company
    if people_here != []: | {list_people(people_here)} {plural @count(people_here): was / were} here.
end routine
```

- Saves: one kind combination and its rule. Costs: one row in each of 03's four rooms.
- goals.md: none.

## 4. Too explicit, and not

- **Noise:** `again` on 15 of 21 options, in the menus writers read most (`do again ? Back to
  the square` three times); `needs x.this_visit == 0` to say "once per conversation". P4
  removes both.
- **Keep the repetition:** `do again ? Back to the square` + `finish` in each stall (a shared
  `exits` side card saves 4 lines and moves each exit out of its block); `standoff` in both
  Wren's and Oskar's `on talk` (each block says all that answers that character).
- **Rejected:** a required frequency word on every card (`per visit`, `stays`). The shape is
  in the card's own block, rarely 20 lines; the editor shows the derived kind.
- **Rejected:** writing a quality's scope at every use (`market.feud`). Shadowing is an error,
  so a bare name has one meaning; its declaration is one jump away.
- **Borderline, keep:** the four plugin events declared in story.krt: they show each event's
  shape to compiler and reader (minus `bark`, P2).

## 5. Keep

- `on` lines inside the character block; a folder `on` naming a character is an error.
- A `with` line stands where its options appear and names exactly what joins; side cards are
  looked up where they are written. `followup` and `side` mark never-drawn cards at the card.
- Shadowing is an error; no line names a file; `ask` points down only.

## 6. Questions for the maintainer

1. If P1 is rejected: does an any-actor line *join* every actor's pile (C3) or answer only
   actors without a line of their own (C2)? The draft says both.
2. May a character bark while it speaks in the current run (Oskar shouting "Herring!" during
   the standoff)? Nothing forbids it.
3. Which style sets the option default: event-driven stalls (round 5: 15 of 21 `again`) or
   ink's once choices (01: 16 of 18 plain)? P4 rests on this.
4. Is "the standoff steps aside by itself" worth a dispatch rule the writer can't see (P7)?
5. `.ago` counts picks; in a walking game most time passes without one. Still the right clock?
6. One `on talk` per actor in the whole story: Pip, in two levels, can answer differently per
   level only through `needs` on a quality the game sets. Intended?
