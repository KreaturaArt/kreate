# Side-card order

Round 3 exploration of one shortcoming of the card design ([cards.md](../../../cards.md)),
named in the trade-offs of [e-cards/SPEC.md](../../e-cards/SPEC.md#trade-offs): side cards add a
second order to learn.

Files:

- [03_lighthouse_night.krt](03_lighthouse_night.krt): sample 03 rewritten with the
  recommendation (option C), in ink's menu order, so its behaviour is unchanged.
- [options/](options/): the lighthouse area under each option, A to F. Each file starts with
  what the reader sees, in order, in the kitchen at turn 0 with Tobin there.

## Problem

Today (cards.md §4.6, §8.3) a `side` card is never drawn. While its `needs` hold, it joins every
card of its area that has options written: its text prints after the card's text, and its
options are offered **before** the card's own, side cards in written order.

The rule comes from ink. In ink's 03 every room knot writes `<- people_present(…)` and
`<- exits(…)` between its text and its choices, so thread text and thread choices both appear
where the `<-` lines stand: one order, the order written. kreate dropped the `<-` lines and
kept ink's resulting order, so what was a position became a rule. That has four costs for a
writer:

1. **Two orders inside one step.** Side text comes after the card's text, side options before
   the card's options. Nothing on the page shows either.
2. **Two orders inside one area.** Where a card stands in the pile decides when it is drawn.
   Where a side card stands decides something else: its place in the menu, relative to the
   other side cards. Moving `card exits side` above `card kitchen` changes no drawing but does
   change every menu.
3. **Invisible at the card, and area-wide.** `card kitchen` doesn't say that `company`,
   `mara`, `tobin` and `exits` will join it. Every card with options gets them: a writer who
   adds a `storm_warning` card with one option ("Brace yourself") gets Mara's questions and the
   exits in that menu too, unless every side card grows a `needs` against it.
4. **Only cards with options.** A room card with no options of its own is a passage: nothing
   joins it, no exits are offered, the next card is drawn and, in 03, the story runs out (a
   run-time error). A writer adding `card cellar again` with only a description falls into
   this trap. The rule exists so that passages like `intro` and `tick` stay silent; the writer
   has to know that.

A side effect of the order: in 03's lamp room the room's own key action, "Light the lamp", is
offered last, below Mara and both exits.

A writer should be able to read one card and know what the reader will see, in what order.

## Options

Every option is shown on 03's lighthouse area. "Reader sees" uses two moments:

- **K**, turn 0 in the kitchen, Tobin there: text "The kitchen." "Tobin was here."
- **L**, the lamp room, lamp dark, Mara there, carrying matches: text "The lamp room." "The
  great lens sat dark and cold." "Mara was here."

The text is the same under every option except E, where it prints where `company()` is
written (the same place in the samples). Only the menus differ.

### A. Status quo

**Idea.** Keep cards.md as it is. [options/a_status_quo.krt](options/a_status_quo.krt)

```
card kitchen again
    needs here == .kitchen
    | The kitchen{if tide >= .high: , loud with rain against the shutters}.
    do ? Take the oil can
        ...
end card

card mara side
    needs people_here has .Mara
    do again ? Ask Mara what to do
        ...
end card
```

**Semantics.** §8.3 steps 3 to 5 as written.

**Goals fit.** Meets every goal; cards.md §13 holds. k ≤ 2.

**Reader sees.** K: 1 Ask Tobin about the bell, 2 Go up to the stairwell, 3 Take the oil can,
4 Read the logbook. L: 1 Ask Mara what to do, 2 Go up to the gallery, 3 Go down to the
stairwell, 4 Light the lamp.

**Pros.** No new syntax. Rooms are short. Same menu as ink.

**Cons.** All four costs above. The order can only be learned, never seen.

**Verdict.** Rejected.

### B. One order: side cards come after

**Idea.** No syntax change. Fix the rule instead: everything of a side card comes after the
card's own part, text after text, options after options.
[options/b_side_after.krt](options/b_side_after.krt)

**Semantics.** §8.3 step 5 becomes "the card's own options, then the side cards' options in
written order". Everything else stays.

A variant lets each side card pick its slot (`card exits side after`, `card mara side
before`). It brings the two orders back, per card, so it is not pursued.

**Goals fit.** Meets every goal; nothing in the grammar changes.

**Reader sees.** K: 1 Take the oil can, 2 Read the logbook, 3 Ask Tobin about the bell, 4 Go
up to the stairwell. L: 1 Light the lamp, 2 Ask Mara what to do, 3 Go up, 4 Go down.

**Pros.** One rule ("side cards come after") in place of two. The room's own actions come
first, which suits most games. Costs nothing to implement or to write.

**Cons.** Costs 2, 3 and 4 remain: the written position of side cards still orders the menu,
nothing at the card shows what joins, joining is still area-wide, and an option-less room is
still a trap. The writer can't put a side card's options first. 03's menu order differs from
ink's, a second behaviour change in the samples (cards.md §15.6 lists the first).

**Verdict.** Viable, as a fallback if no new word is wanted.

### C. A `with` line at the card (recommended)

**Idea.** The card says what joins it, and where. A `with` line names side cards; their
options are offered right where the line stands, among the card's own options. This is ink's
`<-` placed at the card again, as a list of names instead of a divert.
[options/c_with.krt](options/c_with.krt), [03_lighthouse_night.krt](03_lighthouse_night.krt)

```
card lamp_room again
    needs here == .lamp_room
    | The lamp room.
    if lamp == .dark: | The great lens sat dark and cold.

    with company, mara, tobin

    do ? Light the lamp
        needs lamp == .dark
        needs carrying has .matches
        light_lamp()

    with exits
end card

card exits side
    do again ? Go up to the {room_name(room_above)}
        needs room_above != []
        here = room_above
    ...
end card
```

**Semantics.**

- A `with` line is `with` and one or more names of `side` cards of the same area, separated by
  commas. It stands among the card's options: before the first, between two, or after the
  last. It ends the option before it, like `do` and `say`.
- A side card joins only the cards that name it, and only while its `needs` hold. It joins in
  the order the card names it: its rows run then, so its text follows the card's text.
- Options are collected in the order the card is written, top to bottom. A `with` line stands
  for the options of the side cards it names that joined, in the order it names them.
- A card with no options and no `with` line is a passage. A card with a `with` line waits for
  a pick even if it has no options of its own.
- Errors: a `with` naming anything but a side card of the current area; a `with` line in a side
  card (no nesting, so nothing recursive to bound); a side card named twice in one card; a
  side card no `with` line names (an unused side card, as Zig rejects an unused local).

The rule for the reader is one sentence: **all the text comes first, then the menu, and both
follow the card top to bottom**. Since a `with` line always stands below the card's rows,
"side text after the card's text" is the written order too.

**Goals fit.**

- §1 lexing: unchanged. `with` is an ordinary code token; no new sigil, no new mode.
- §2.4, §2.5: the line's first token, the keyword `with`, decides its kind. `with` is reserved
  everywhere (31 to 32 keywords); `@"with"` escapes it.
- §3: a `with` line is one line, not a block, and needs no closer. Inside a card it is a
  separator like `do`/`say` (§3.6): it ends the previous option, sits at the card's own depth,
  and closes nothing outside the card. Side cards can't contain `with`, so nesting can't grow.
- §4: in a card or option body the deciding tokens are `needs`, a row start, `do`/`say`/`with`
  and `end`, k = 1. The name list goes on while `,` follows, k = 1. The largest k stays 2.
  `with` names are card references with their own form, like `then C` (§4.4). No row starts
  with `,`, and no row may follow a `with` line before the next `do`, `say`, `with` or `end`,
  so the line's end is always visible (§4.7).
- §5.1: one new keyword. It replaces three rules (area-wide joining, side options first, joining
  only cards with options) with one visible line.

**Reader sees.** In ink's layout (`with company, mara, tobin, exits` before the options, as in
[03_lighthouse_night.krt](03_lighthouse_night.krt)) the menus are A's, so 03's behaviour is
unchanged. In the layout above, exits last: K: 1 Ask Tobin about the bell, 2 Take the oil can,
3 Read the logbook, 4 Go up to the stairwell. L: 1 Ask Mara what to do, 2 Light the lamp, 3 Go
up, 4 Go down. Either way, the menu is the card read top to bottom.

**Pros.**

- One order, and it is the one on the page: what the card says, in the order it says it.
- The writer sees at the card everything that can join it; an editor's form shows the `with`
  list, and the debugger can say which side cards joined and which `needs` failed.
- The writer chooses the menu order per card (people first, exits last), which B and D can't.
- Joining is no longer area-wide: a `storm_warning` card gets nothing it doesn't name, and a
  follow-up conversation keeps or drops the exits by saying so.
- The option-less room is no longer a trap: `with company, exits` makes it wait.
- Pile order goes back to meaning one thing: when a card is drawn. A side card's position in
  the area means nothing.
- 03 keeps ink's behaviour exactly; 01 and 02 don't change.

**Cons.**

- One more keyword (32), and `with` is a word writers might want as a name (rare in practice).
- Repetition in simulations: 03's four rooms repeat the same line (4 lines in ink's layout, 8
  with exits last). ink repeated two `<-` lines per room, so this is no worse than the source.
  A story with 20 rooms and 5 characters repeats it 20 times (see Interactions).
- A side card's text still prints after the card's rows even when its `with` line stands after
  the options; the "text first, then menu" sentence covers it, but it is one sentence to learn.

**Verdict.** Recommended.

A variant puts one `with` line right under `needs`, as a cast list at the top of the card, and
keeps B's rule (side cards come after). It reads well as "who is here" but brings back one
rule to learn and loses the writer's control of the menu order, so C places the line where the
options go.

### D. Per-area layout: `with` on the area header

**Idea.** The area says once, in order, which side cards join its cards. Combined with B's rule
so there is one order. [options/d_area_with.krt](options/d_area_with.krt)

```
area lighthouse with company, mara, tobin, exits
    ...
end area
```

**Semantics.** The listed side cards join every card of the area that has options, in the
listed order, after the card: text after its text, options after its options. A side card the
list doesn't name is an error. The pile position of side cards stops mattering.

**Goals fit.** `with` after the area's name, `shuffle` and settings, k = 1. One keyword. The
list names cards declared later in the area, which parsing doesn't need to know (§4.4). No
block, no sigil.

**Reader sees.** As B: K: 1 Take the oil can, 2 Read the logbook, 3 Ask Tobin, 4 Go up. L: 1
Light the lamp, 2 Ask Mara, 3 Go up, 4 Go down.

**Pros.** One line for the whole area, no repetition; the join order is a list, not a pile
position (cost 2 gone); one order (cost 1 gone).

**Cons.** Still invisible at the card (it is at the area header, possibly hundreds of lines
up), still area-wide, still joins only cards with options (costs 3 and 4 stay). No per-card
control of the menu. Changes 03's menu order.

**Verdict.** Viable, but only as a later shorthand on top of C if real stories show the
repetition hurts; on its own it fixes the least of the four.

### E. Option groups: no side cards

**Idea.** Split the side card into what it is made of. Shared text is a routine used in the
card's rows (`company()`), where it should print. Shared options are a named group, `options
NAME … end options`, offered where the card's `with` line stands. The `side` kind goes away.
[options/e_option_groups.krt](options/e_option_groups.krt)

```
card kitchen again
    needs here == .kitchen
    | The kitchen{if tide >= .high: , loud with rain against the shutters}.
    company()
    with mara, tobin, exits
    do ? Take the oil can
        ...
end card

options mara
    needs people_here has .Mara
    do again ? Ask Mara what to do
        ...
end options
```

**Semantics.** As C for the options. A group has `needs` and options, no rows, no count, and
is never drawn. Text comes only from the card's own rows, so every line prints exactly where it
is written.

**Goals fit.** A new block `options NAME … end options` with an explicit closer (§3.1); in an
area, `card` vs `options` decides at k = 1; closers stay k = 2. Two new keywords (`options`,
`with`), one gone (`side`): 32. goals.md's decided questions say "`side` cards replace
threads", so E needs a goals change: replace `- `side` cards replace threads;` with
`- option groups (`options … end options`, offered by `with`) and routines replace threads;`.

**Reader sees.** As C in ink's layout: K: 1 Ask Tobin, 2 Go up, 3 Take the oil can, 4 Read the
logbook. L: as A.

**Pros.** Everything appears exactly where it is written, text included. No "text first" rule.

**Cons.** A second kind of block in areas, which is not a card (the design's strength is "the
card is the unit of everything"). A character is split in two: Mara's presence line in a
routine at file scope, her options in a group in the area. Routines can't see area qualities,
so area-scoped shared text has nowhere to go. A goals change.

**Verdict.** Rejected: C gets the same placement for options with fewer concepts and no goals
change.

### F. Characters as menus

**Idea.** A side card with a title (`card mara side ? Talk to Mara`) joins as one menu entry;
picking it opens its options as the next menu. Untitled side cards (`company`, `exits`) join
flat, as in B. [options/f_side_menus.krt](options/f_side_menus.krt)

**Semantics.** The title entry is collected after the card's own options. Picking it is a pick,
and its options are offered in the next step, as a `then` to a follow-up card would.

**Goals fit.** A PROMPT after a card header is a line token after code, as on an option header
(cards.md §2.2); k = 1. No new keyword.

**Reader sees.** K: 1 Take the oil can, 2 Read the logbook, 3 Talk to Tobin, 4 Go up; then,
after "Talk to Tobin", 1 Ask Tobin about the bell, 2 Never mind. L: 1 Light the lamp, 2 Talk to
Mara, 3 Go up, 4 Go down.

**Pros.** Short menus with many people around; a real pattern for conversation-heavy games.

**Cons.** It changes the pick model: opening the menu is a pick, so 03's `tick` card runs, the
world moves, and Tobin may have left the kitchen before his menu shows. Making it "not a pick"
adds a runtime concept (`turns()`, `ago` and the pile would skip it). Exits stay flat, so the
order rule of B remains. Every character needs a "Never mind". Changes 03's behaviour.

**Verdict.** Rejected for this problem. Worth handing to the sibling exploration on dialogs
with characters, built on C (`with mara` naming a menu card) rather than replacing it.

### Comparison

| | Orders to learn | Seen at the card | Joins | Option-less card | Menu order control | New words | 03 behaviour |
|---|---|---|---|---|---|---|---|
| A status quo | 2 + pile position | no | area-wide | trap | none | 0 | same |
| B after | 1 + pile position | no | area-wide | trap | none | 0 | changed |
| C `with` at card | 0 (top to bottom) | yes | named | waits | per card | 1 | same |
| D area `with` | 1 | at area | area-wide | trap | none | 1 | changed |
| E option groups | 0 | yes | named | waits | per card | +2 −1 | same |
| F menus | 1 + pile position | no | area-wide | trap | none | 0 | changed |

## Interactions

- **Passages.** C replaces "has options written" with "has options or a `with` line", which a
  writer can see. `intro`, `tick`, `rescue` and `dawn` stay passages because they name nothing.
- **Follow-ups and `then`.** Under A, side cards join any follow-up card with options, so a
  conversation's inner menu would get the exits. Under C a follow-up shows only what it names.
- **Fallbacks and `choice_count()`.** Both follow the collection order. Under C that is the
  written order, so "the first fallback" and `choice_count()` mean what the page shows.
- **Moves in side cards.** Unchanged: a move in a joined side card's rows ends the step, and
  the side cards after it don't join.
- **One-row branches (sibling exploration).** `with` is not a row, so `if c: with mara` is a
  syntax error. Conditions belong in the side card's `needs`, where they already are.
- **Card table and editor (§10).** The `with` list is static: an editor can show "joins:
  company, mara, tobin, exits" on the card, and draw it on a board as edges from cards to side
  cards. The debugger can list, per step, which side cards joined and which `needs` failed.
- **Limits.** A card names at most 16 side cards (the per-area limit). Options offered per step
  stays 32.
- **State and saving.** No change: `with` is static.
- **People in the room, generally.** Under C a character is a side card whose `needs` say
  whether they are present, and a `with` line is the scene's cast list: a supper scene writes
  `with mara, tobin` and gets exactly them, in that order, and only if they are there. Two
  extensions, not proposed here: an area-level default (D) once stories with many rooms show
  the repetition, and `with` naming a side card of another area (`with cast.mara`) so a
  character is written once for the whole story. The sibling exploration on dialogs with
  characters can build on either; F's menus fit on top of C as well.
- **Samples.** 01 and 02 have no side cards and don't change. 03 gains one `with` line per
  room and a reworded comment; its behaviour is unchanged.

## Recommendation

**Option C: a `with` line at the card, placed among its options.**

- It removes the second order instead of renaming it. The writer learns nothing new about
  ordering: the reader gets the text, then the menu, each in the order the card is written.
- It answers all four costs: one order, pile order means only drawing, the card shows what
  joins it, and an option-less card can still wait for a pick.
- It costs one keyword and one line per card, and it is ink's own model (`<-` at the place it
  joins) without ink's diverts and return points.
- It fits goals.md with no change: no sigil, no mode, no block, k = 1 for the new decision,
  largest k still 2.
- It keeps 03 behaviour-identical and leaves 01 and 02 alone.

B is the fallback if a new keyword is unwanted; it fixes cost 1 only. D is a possible later
shorthand on top of C; it is not proposed now.

Uncertain: whether real simulations repeat `with` lines enough to want D's area default, and
whether "a side card nobody names is an error" is too strict while a writer is drafting (Zig
accepts this cost for unused locals; kreate could make it a lint first).

## Proposed changes to cards.md (exact)

Each item is old text → new text, or an insertion with its anchor.

1. §1, the card bullet. Old: ``options, and `end card`.`` New:
   ``options and `with` lines, and `end card`.``
2. §1 table. Old: ``| Thread `<- x` | `side` cards: their text and options join the shown card |``
   New: ``| Thread `<- x` | A `side` card, named by a card's `with` line: its text and options join that card |``
3. §2.5. Old: `These 31 words are reserved everywhere` New: `These 32 words are reserved
   everywhere`. Old: ``| Structure | `area` `card` `end` `do` `say` `needs` `formula` `routine` `host` `fixed` `kind` |``
   New: ``| Structure | `area` `card` `end` `do` `say` `with` `needs` `formula` `routine` `host` `fixed` `kind` |``
4. §4.6 parts table. Old: ``| Options | `do` or `say` options (§4.7) |`` New:
   ``| Options | `do` or `say` options (§4.7), and `with` lines among them (§4.8) |``
5. §4.6 kind table. Old: ``| `side` | never drawn; joins every card with options while its `needs` hold (§8.3) |``
   New: ``| `side` | never drawn; joins the cards whose `with` lines name it, while its `needs` hold (§4.8) |``
6. §4.7, last bullet. Old: ``- Each `do` or `say` ends the previous option, and `end card` closes the last one. Option
   headers are separators like `else` (goals §3.6).`` New: ``- Each `do`, `say` or `with` ends the previous option, and `end card` closes the last one.
   Option headers and `with` lines are separators like `else` (goals §3.6).``
7. New section after §4.7 (and in Contents nothing changes, since §4 is listed as a whole):

   ~~~
   ### 4.8 Side cards and `with`

   ```
   card kitchen again
       needs here == .kitchen
       | The kitchen.

       with company, mara, tobin

       do ? Take the oil can
           ...

       with exits
   end card

   card exits side
       do again ? Go up to the {room_name(room_above)}
           needs room_above != []
           here = room_above
   end card
   ```

   A `side` card holds text and options that several cards share: the people in a room, the
   ways out. It is never drawn. A card brings it in with a `with` line.

   - A `with` line is `with` and one or more names of `side` cards of the same area, separated
     by commas. It stands among the card's options: before the first, between two, or after
     the last.
   - While a named side card's `needs` hold, it joins the card: its text is printed after the
     card's text, and its options are offered where the `with` line stands, in the order the
     line names them (§8.3).
   - A card with a `with` line waits for a pick even when it has no options of its own.
   - A side card must not have `with` lines, and a card must not name the same side card
     twice.
   - A side card that no `with` line names is an error, as an unused local is in Zig.

   Note: the reader gets all the text first, then the menu, and both follow the card top to
   bottom. ink's 03 wrote `<-` lines at the same place, between a room's text and its choices.
   ~~~

8. §8.3, steps 3 to 5. Old:

   ~~~
   3. **Passage.** If the card has no options written, go to step 1: the card is read and the
      story moves on, with no pick.
   4. **Side cards join.** Each `side` card of the current area whose `needs` hold plays, in
      written order, as in step 2. Its text follows the card's text; a move in it works as in
      step 2.
   5. **Collect options**, in this order: the side cards' options in written order, then the
      card's own. An option is collected when its `needs` hold and it is not used up (a plain
      option is used up once picked; an `again` option never is). Each title is worked out once,
      here. `choice_count()` is the number collected before the current one.
   ~~~

   New:

   ~~~
   3. **Passage.** If the card has no options and no `with` line written, go to step 1: the
      card is read and the story moves on, with no pick.
   4. **Side cards join.** Each side card the card's `with` lines name, in written order, whose
      `needs` hold plays as in step 2. Its text follows the card's text; a move in it works as
      in step 2.
   5. **Collect options** in the order the card is written, top to bottom: a `with` line
      stands for the options of the side cards it names that joined, in the order it names
      them. An option is collected when its `needs` hold and it is not used up (a plain option
      is used up once picked; an `again` option never is). Each title is worked out once,
      here. `choice_count()` is the number collected before the current one.
   ~~~

9. §10, the card table bullet. Old: ``its options and their `needs`, and source spans.`` New:
   ``its options and their `needs`, the side cards its `with` lines name, and source spans.``
10. §11.1, after ``| Side cards per area | 16 |`` insert ``| Side cards named per card | 16 |``.
11. §11.2, Placement, after ``  - `then` naming a card of another area, or a `side` card;`` insert:

    ~~~
      - a `with` line naming anything but a `side` card of the current area, or naming one
        twice in one card;
      - a `with` line in a `side` card;
      - a `side` card that no `with` line names;
    ~~~

12. §12.1. Old: `        | "side" | "stopping" | "then" | "yes" .` New:
    `        | "side" | "stopping" | "then" | "with" | "yes" .`
13. §12.4. Old: `card      = "card" IDENT [ card_kind ] { needs } { row } { option } "end" "card" .`
    New: `card      = "card" IDENT [ card_kind ] { needs } { row } { option | join } "end" "card" .`
    and after the `option` line insert `join      = "with" IDENT { "," IDENT } .`
14. §12.7. Old: ``| Card or option body: requirement, row, next option, close | `needs`, a row start, `do`/`say`, `end` | 1 |``
    New: ``| Card or option body: requirement, row, next option or `with`, close | `needs`, a row start, `do`/`say`/`with`, `end` | 1 |``
    and after it insert ``| `with` list goes on | `,` or not | 1 |``
15. §13. Old: `| §2.5 Keywords | 31 keywords,` New: `| §2.5 Keywords | 32 keywords,`. Old:
    ``| §3.6 Separators | `do`/`say` inside a card`` New: ``| §3.6 Separators | `do`/`say`/`with` inside a card``.
    Old: `| §5 Small | 4 line sigils, 31 keywords,` New: `| §5 Small | 4 line sigils, 32 keywords,`
16. §15.5. Old: ``31 words are reserved, among them `end`, `area`, `card`, `side`, `kind`, `if` and `do`,``
    New: ``32 words are reserved, among them `end`, `area`, `card`, `side`, `kind`, `if`, `do` and `with`,``
17. New §15.7 after §15.6:

    ~~~
    ### 15.7 `with` lines repeat

    A simulation names its side cards in every room card: 03 writes the same `with` line four
    times, as ink wrote the same two `<-` lines. An area-level default
    (`area lighthouse with company, mara, tobin, exits`) would remove that, at the cost of a
    second way to join. A cast shared by several areas would need `with` to name a side card
    of another area (`with cast.mara`).
    ~~~

18. §16. Old: ``| Threads `<-` with parameters | `side` cards whose `needs` read the state |`` New:
    ``| Threads `<-` with parameters | `side` cards, named by a `with` line where the `<-` stood, whose `needs` read the state |``.
    Old: ``| Choice order across threads | Side cards' written order, then the card's own options |``
    New: ``| Choice order across threads | The card's written order: a `with` line's options stand where the line stands |``
19. §17, after the bullet ``- Give an option a name to ask about it later: `do wander ? Walk along the pier`.``
    insert:

    ~~~
    **Options many cards share**, like the people in a room or the ways out, go in a `side`
    card. It is never shown on its own. Bring it into a card with a `with` line among the
    card's options:

    ```
        with mara, exits
    ```

    While the side card's `needs` hold, its text comes after the card's text, and its options
    appear right where the `with` line is. Put the line first to offer them first, or last to
    offer them last.
    ~~~

20. §14, once the maintainer confirms, append to the numbered list:

    ~~~
    5. **Side cards join by `with` (round 3).** A card names the side cards that join it in
       `with` lines among its options; their options stand where the line stands. This
       replaced joining every card with options, side options first, which made writers learn
       a second order and hid at the card what joined it.
    ~~~

The sample [e-cards/03_lighthouse_night.kr](../../e-cards/03_lighthouse_night.kr) would become
[03_lighthouse_night.krt](03_lighthouse_night.krt) (four `with` lines, two reworded comments).

## Proposed goals.md changes

None required. goals §3.6 allows separators inside a block in general, and a `with` line is one
at the card's depth.

One optional clarification, since §3.6 names the card's separators: in goals §3.6, replace
"Option headers inside a card (`do`, `say`) are separators like `else`." with "Option headers
inside a card (`do`, `say`) and `with` lines are separators like `else`." This needs the
maintainer's explicit yes before anyone edits goals.md.
