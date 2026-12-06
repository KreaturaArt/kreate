# prose-b: 03_lighthouse_night in the final design

Output: [samples/03_lighthouse_night.krt](../samples/03_lighthouse_night.krt), from
`round3-drafts/screenplay-plus/03_lighthouse_night.krt`, checked against
`design/03_lighthouse_night.ink`. I checked it by reading only, since no parser exists. I
walked the ink and the new file side by side: the turn knot, the four rooms, the thread order,
the two endings and every option's lifetime.

Size: 312 lines (Screenplay+ had 300). There are 183 code lines (not blank, not comments),
the same number as before, and 11 of them changed. The file grew by 12 lines, all comments: the
header's "How it runs" and the notes on `again` on rooms, the tick and the endings. Code
lines stay within 100 columns. Only text lines (`|`) are longer.

## Differences from Screenplay+

### Mechanical (6 lines)

- `@value(tide) mod @count(.Tide)` → `@mod(@value(tide), @count(.Tide))` (A7). The values
  are positive, so Zig's sign rule makes no difference here.
- `stopping:` rows → `@stopping:` rows: the logbook (3 choices) and the stairs (2 choices,
  each with its tag) (Q11).
- `look.ago == 0` → `@picks_since(look) == 0` in the title of `look` (Q12).
- `{plural @count(people_here): was / were}` → `{@plural(@count(people_here)): was / were}`
  (Q9).

### Real changes (5 lines)

- **`again` on the four room cards** (`kitchen`, `stairs`, `lamp_room`, `gallery`). Under
  Screenplay+'s shape rule, a card with options or a `with` line came back after every pick,
  text included. Under §4.2 a card's text shows once per visit. So without `again` the room
  text ("The kitchen.", the lens line, the stairs' `@stopping:`) would print once in the
  story, and only the menu would come back. ink prints the room on every turn, so each room
  says `again`. The options keep their own words.
- **No `once` anywhere.** ink has eight `*` options. In this sample every room is a value of
  `here`, not an area, so the run never leaves `lighthouse` and the story is one visit (§4.2,
  A6). Once per visit is therefore once in the story, exactly ink's `*`, and no option needs
  `once`. The header says this once, under "How it runs".
- No `with`, side card, kind or effect changed. `side again` on `company` keeps its meaning:
  §4.2's general rule (text once per visit, `again` every time) now covers it, not a rule of
  its own.
- Nothing used `fixed`, `followup`, `event`, `shuffle`, `cycle`, `this_visit`, `.times` or
  `ask`, so there was nothing else to change. Mara and Tobin stay items of `Person`, not
  characters: the story is first-person prose, as in ink.

## Behaviour changes

- None against Screenplay+ or against the ink. One difference was already in Screenplay+ and
  is kept with its note: ink's `LIST_INVERT(known)` is empty while nothing is known, but
  `.Clue - known` lists every clue.
- This rests on two of my readings below (gaps 1 and 2). If the tick card doesn't count as
  "something to show", the world stops moving. If `again` on a card with options is refused,
  the room text prints once.

## Design gaps

1. **§4.2, "draws the top card that still has something to show".** It doesn't say whether
   a card with rows but no text and no options has something to show. `card tick again` has
   only `advance_world()`. My choice: a card with rows that hasn't used up its lifetime is
   drawable, and `again` never uses it up. So the tick plays on every step after the first,
   as ink's turn knot does. Otherwise the world model has no way to run every step.
2. **§4.2, `again` on a card with options.** Screenplay+ §1.6 made this an error. DESIGN's
   grammar allows it (`card IDENT [ "once" | "again" | … ]`), but no rule says what it does
   to the options. My choice: it changes only the card's text, which then prints on every
   draw, and each option keeps its own lifetime ("Take the oil can" is still offered once).
   The spec should say this in one sentence.
3. **§4.2 and cards.md §8.2 rule 4, "at most once per step".** DESIGN doesn't repeat this
   rule, but the sample relies on it: `tick` and the room are both `again`, and neither may
   be drawn twice in one step. I took the rule as still holding, from cards.md.
4. **§1 and §4.6, starting a run without an event.** DESIGN says the game starts a run by
   sending an event. A stand-alone prose story has no actor and no story item to answer, and
   DESIGN doesn't name `start` or "the first area written". My choice: the host's
   `start(lighthouse)` (round 5 §2.1), and a stand-alone reader starts the first area
   (cards.md §4.5). I wrote no `on` line.
5. **§4.2, once per visit in a one-visit story.** The rule is defined, but the brief expects
   ink's `*` to become `once` when an option is "seen on later visits". There are none here,
   so I wrote no `once`. The alternative is `once` on the four options that rely on their
   lifetime and not on `needs` (Listen, Ask Tobin about the bell, Show Tobin what I was
   carrying, Tell Mara about the ship). That would state the intent where the option is
   written, and it would survive splitting the rooms into areas. I'd ask the maintainer
   which one the guide should recommend.
6. **§3, `@picks_since(x)`.** DESIGN says it replaces `.ago` but doesn't restate two rules:
   the value when `x` was never picked (cards.md §6.5: -1), and the self-timing error
   (Screenplay+ §1.8: `x.ago` in `x`'s rows is an error, in its title it is fine). I kept
   both. The title of `look` relies on the second one.
7. **§4.5, the dock's "can end by running out" mark.** DESIGN doesn't say how the dock
   decides. Every card in `lighthouse` has `needs`. Running out would need `here` to name no
   room, which can't happen, but a static check likely can't prove that. My reading: the
   dock marks `lighthouse`, and the writer dismisses the note. I added a comment on the
   endings saying the rooms always have something left.
8. **§4.2, a side card's options and "their area".** Options show once per visit "to their
   area". For a side card that is the side card's own area, not the area it joins. Here both
   are `lighthouse`, so nothing turns on it, but the spec should say which area counts.
   I assumed the side card's own area, as `ask` options belong to theirs (§4.4).
9. **§3, `inline = "{" BUILTIN [ args ] ":" choices "}"`.** It doesn't say whether `args`
   may hold another built-in call. I wrote `{@plural(@count(people_here)): was / were}` and
   read args as any expression. The other option is a `formula people_count`, which would
   cost a declaration.

## Where it reads worse than Screenplay+

- **Four `again`s on the room cards.** The shape rule gave a simulation room for free. Now
  each room must say it, and a forgotten `again` fails quietly: the room text shows once,
  then only menus come back. This is cards.md §15.4 ("simulations say `again` everywhere")
  coming back for card text. The option side got better (no `again`s were added there), but
  this sample had no option `again`s to remove.
- **Once in the story depends on a fact far from the line.** `do ? Ask Tobin about the bell`
  is once only because nothing ever moves the run to another area. A reader has to know
  that. Screenplay+ said "once for good" on every unmarked option.
- **More sigils in dense lines.** `@mod(@value(tide), @count(.Tide)) + 1` has three `@`
  calls nested. `{@plural(@count(people_here)): was / were}` puts a built-in inside a
  built-in inside braces. `{if @picks_since(look) == 0: again}` is longer than
  `look.ago == 0`, though it reads more clearly.
- Nothing reads better here except `@stopping:`, which now looks like the other built-ins.
  The sample exercises little that the round-8 decisions improved: no conversation, no
  speakers, no `ask`, no events.
