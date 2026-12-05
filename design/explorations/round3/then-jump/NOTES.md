# Round 3: `then` is a named jump

Exploration of [cards.md §15.3](../../../cards.md#153-then-is-a-named-jump). Scope: how an
option goes on to a nested question (ink's weave) and to the next scene part inside an area,
without bringing back goto-style graphs. Everything else in cards.md stays as written.

Files here:

- `NOTES.md`, this note;
- `summary.json`, the machine-readable summary;
- [`01_last_ferry.krt`](01_last_ferry.krt), sample 01 rewritten with the recommendation. 02 and
  03 never use `then` and don't change.

---

## 1. Problem

### 1.1 What `then` is today

`then C` is a move row (cards.md §5.4): it ends the card or option and names the card of the
current area to play next, skipping the pile and the card's `needs`. A `followup` card is never
drawn; only a `then` reaches it. A `then` may show any non-side card again within a step, and
only the limit of 64 cards per step (§11.1) stops a loop, at run time.

### 1.2 Where it is used

Only 01 uses it, five times, for two different jobs:

```
area clerk                                   area boarding
  counter (again)                              gangway
    ticket ──then──▶ return_ticket             rail (again) ──then──▶ below
                       'No.'          ─then─┐       │                   │ Sit down ─then─┐
                       'I don't know' ─then─┤       └──── then ─────────┼────────────────┤
                     paid ◀─────────────────┘                           │ Go back up     ▼
                       go boarding                                      └─(pile)─▶ rail  arrive
```

1. **A nested question with a gather** (clerk). The clerk answers "One ticket" with a question
   of her own, and both answers flow into one shared ending (`paid`). ink writes this as a
   two-level weave with a gather. In cards it costs three cards, two `then` rows, and a gather
   that exists only as a card name. The reader of the `ticket` option sees `then
   return_ticket` and has to look elsewhere to learn that the scene goes on to `paid` and then
   to boarding.
2. **Moving between the parts of a scene** (boarding). `below` and `arrive` are ink's stitches:
   places on the boat. They are reached from two places each, one of them backwards (`Go back
   up`). This is the small graph §15.3 means: three named edges plus a pile edge, read across
   four cards.

### 1.3 What goes wrong

- **It is a divert under another name.** `go` changes state (the current area), and the pile
  reads the state. `then` names a target and bypasses the pile, which the storylet idea wanted
  to remove.
- **No structure.** A `then` can point up or down the page, at a followup or at a pile card,
  and can loop. Nothing in the source tells a reader whether control will come back.
- **The gather has no home.** ink's gather is "carry on here once the inner question is
  answered". With `then`, it has to become a card of its own (`paid`), and each inner option
  has to name it.
- **Side cards join follow-ups.** §8.3 step 4 runs side cards after every card played,
  `then` targets included. In 03 that would offer the room's exits inside a nested question;
  ink never mixes a thread's choices into an inner weave.
- **Loops are a run-time error.** `then a` in `b` and `then b` in `a` compile, and fail only at
  the 64th card.

### 1.4 The core tension

After an inner pick, the story has to know how to go on. There are only three places that
knowledge can live:

| Where the "go on" lives | Cost |
|---|---|
| a **name**: the next card is named (`then paid`) | a graph of names |
| a **position**: the story remembers where to carry on (ink's gather, C's `ask`) | a reading position in the saved state |
| **state**: a quality or count makes the next card playable | the condition must say "just picked", and the pile order must favour it |

Every option below picks one of these, or splits the jobs between them.

---

## 2. Options

Each option shows 01's clerk (§1.2, job 1) and boarding (job 2). "Goals fit" checks lexing
(goals §1), sigils (§2), explicit nesting (§3), LL(k) with the deciding tokens (§4), and the
boundary rule (§4.7).

### A. Status quo: `then` to a `followup` card

**Idea.** Keep cards.md as written.

**Example** (clerk; boarding is [e-cards/01](../../e-cards/01_last_ferry.kr) lines 121–170):

```
    do ticket ? 'One ticket.'
        | 'One ticket,' I said, 'to the island.'
        | 'Return?'
        then return_ticket
    ...
card return_ticket followup
    say ? 'No.' \
        | I didn't explain.
        | She raised an eyebrow, \
        then paid
    say ? 'I don't know yet.'
        | 'Nobody does,' she said, and \
        then paid
end card

card paid followup
    | slid a paper ticket under the glass.
    | The ticket was still warm from the printer.
    # item: ticket
    go boarding
end card
```

**Semantics.** §5.4, §8.3 as written.

**Goals fit.** Full: `then` IDENT is a move row decided by `then` (k = 1); `then` is a keyword,
so the row boundary of §4.7 holds; no blocks.

**Writer view.** "`then paid` shows the paid card next" is easy to say, but a writer has to
follow names around the area to see the scene, and must invent names for gathers.

**Pros.** Already specified; flat cards; one card shape; no reading position; any follow-up can
be shared.

**Cons.** The graph §15.3 names; gathers become cards; loops found only at run time; side cards
join follow-ups.

**Verdict.** Viable as a baseline, but it is the problem.

### B. Forward-only `then`

**Idea.** Keep `then`, but make it structured like ink's weave, which only flows down to its
gathers: a `then` may name only a `followup` card written **below** the current card. Going
back is the pile's job (an `again` card comes up again) or `go`'s.

**Example.** 01 compiles unchanged: all five `then` rows already point down. What becomes an
error:

```
card below followup
    do ? Go back up
        then rail       // error: `rail` is above `below`; the pile brings it back
end card
```

**Semantics.** As A, plus three compile-time rules: the target is a `followup` card; it is
written below the card that holds the `then`; every followup is named by at least one `then`.
Follow-ups then form a graph without cycles that flows down the page, so a chain of `then`
plays is at most as long as the area's follow-ups, and the 64-card limit can't be hit by
`then`.

**Goals fit.** Full; the grammar doesn't change, the rules are name checks.

**Writer view.** "`then` points further down. To come back, do nothing: the pile does it."
Reading order matches story order.

**Pros.** Smallest change; loops impossible; reading order is story order; keeps the runtime
free of a reading position.

**Cons.** Still named jumps: boarding is still a graph (`rail → below → arrive`,
`rail → arrive`), only now drawn downwards. Gathers are still cards. Side cards still join.

**Verdict.** Viable. The conservative fallback if a reading position is unacceptable.

### C. Inline `ask … end ask` block

**Idea.** What C, D and F did: the inner options are written inside the option that asks, in a
block with its own closer, and the rows after `end ask` are the gather.

**Example.**

```
    do ticket ? 'One ticket.'
        | 'One ticket,' I said, 'to the island.'
        | 'Return?'
        ask
            say ? 'No.' \
                | I didn't explain.
                | She raised an eyebrow, \
            say ? 'I don't know yet.'
                | 'Nobody does,' she said, and \
        end ask
        | slid a paper ticket under the glass.
        | The ticket was still warm from the printer.
        # item: ticket
        go boarding
```

Boarding (with `arrive` as an area, as in E):

```
    do again ? Go below
        | The cabin smelled of diesel and wet wool. A few passengers dozed.
        ask
            do ? Sit down
                | I sat, and must have slept.
                go arrive
            do ? Go back up
        end ask
```

**Semantics.** Reaching `ask` collects its options (side cards don't join), offers them, and
waits for a pick. After the picked option's rows, the rows after `end ask` run. A move inside
ends everything. Plain inner options are used up once picked; an ask with nothing to offer is
skipped (after its fallback, if any). An ask may hold asks, to a depth of 3. The saved state
gains "the ask on offer", a fixed place in the script, since the gather that follows it is
fixed too.

**Goals fit.** `ask` opens a block and `end ask` closes it (§3.1); inner `do`/`say` are
separators at the ask's own depth (§3.6). Deciding tokens: row kind `ask` (k = 1); inside the
block, `do`/`say` versus `end` (k = 1). `ask` and `end` are keywords, so §4.7 holds. It needs a
change to goals' Decided questions (blocks inside a card; see §6, variant C).

**Writer view.** The best reading order of all: the exchange is in one place, exactly as
spoken. Round 2's D and F both chose it.

**Pros.** No names; gather where ink has it; no graph inside the conversation; the continuation
is static, so no stack.

**Cons.** Cards are no longer flat: card > option > ask > option > rows is four indent levels,
and cards.md's "cards hold no programs, a branch is one row" gives way. The card form and the
card table become trees. A question can't be shared by two options. It brings back the block
that round 2 removed when it chose E over C.

**Verdict.** Viable; the strongest alternative to D.

### D. `ask CARD`: ask a follow-up card, then carry on

**Idea.** Replace the jump with a call. `ask return_ticket` plays the follow-up card right
there, offers its options, and once the reader has answered, the option that asked **carries
on with its next row**. The asked card is flat, like every card; the gather is the rows after
the `ask`. Control always comes back unless something moves, just as with a routine. A rule
that asks point down the page makes them a tree that reads top to bottom.

**Example** (clerk; the full sample is [01_last_ferry.krt](01_last_ferry.krt)):

```
    do ticket ? 'One ticket.'
        | 'One ticket,' I said, 'to the island.'
        | 'Return?'
        ask return_ticket
        | slid a paper ticket under the glass.
        | The ticket was still warm from the printer.
        # item: ticket
        go boarding
    ...
card return_ticket followup
    say ? 'No.' \
        | I didn't explain.
        | She raised an eyebrow, \
    say ? 'I don't know yet.'
        | 'Nobody does,' she said, and \
end card
```

The `paid` card is gone. `clerk.paid` becomes `clerk.ticket`: only that option leads there.

Boarding, when the cabin is kept as a follow-up instead of becoming an area (E):

```
    do again ? Go below
        ask below
    ...
card below followup
    | The cabin smelled of diesel and wet wool. A few passengers dozed.
    do ? Sit down
        | I sat, and must have slept.
        go arrive
    do ? Go back up      // ends the ask; the asking option ends; the pile shows rail
end card
```

This works, but "ask below" reads wrongly: the cabin is a place, not a question. The
recommendation therefore writes it as an area (E).

**Semantics.**

- `ask C` is a row of an option (of a drawn card or of an asked card), never of a card's own
  rows, a routine or a side card. `C` is a `followup` card of the current area, written below
  every card that asks it.
- It plays `C` (count + 1, last pick set, rows run), then collects `C`'s own options. Side
  cards don't join. If a titled option is collected, they are offered and the step ends at
  that menu; else the first fallback is taken; else nothing is asked.
- After the picked option's rows end without a move, the asking option carries on with the row
  after `ask C`.
- A move anywhere inside ends `C`, its option, the asking option and every waiting ask, as a
  move in a routine does.
- Saved state gains the **waiting asks**: per ask, the asking option and the row to carry on
  at. Because asks point down the page, at most one per follow-up can wait. The limit is 8.

**Goals fit.** Full, no goals §1–§5 change. `ask` IDENT is a row decided by its first token
`ask` (k = 1). It is a keyword and not an expression continuation, so §4.7 holds. No new block,
closer or sigil. `then` leaves the keyword list and `ask` joins it (still 31). The Decided
questions need two words changed (§6).

**Writer view.** "When the clerk answers with a question, put her question's options in a
follow-up card below, and write `ask return_ticket`. Once the reader has answered, your option
carries on." This is the same rule writers already know from routines: it runs, then you carry
on, unless it moves.

**Pros.** Flat cards and one card template stay; the gather reads in place; no graph inside an
area (asks form a tree, always pointing down, always returning); a question can be shared by
two options; loops are impossible; side cards no longer leak into nested questions; same
keyword count.

**Cons.** A reading position comes back into the saved state: the waiting asks, at most 8. The
inner options sit one card away, not inline as in C. A gather shared by two different
questions still needs a routine or a card.

**Verdict.** Recommended, together with E's rule for places.

### E. Go only: no `then`, no `followup`

**Idea.** The bold minimal version: drop the follow-up mechanism entirely. Everything that
isn't the pile is a place, and `go` (state) reaches it. A shared gather is a routine that ends
with the move.

**Example** (boarding, as in [01_last_ferry.krt](01_last_ferry.krt)):

```
card rail again
    do again ? Go below
        go below
    do ? Watch the island come closer
        needs rail > 1
        | A lighthouse turned slowly in the dark ahead.
        go arrive
end card
end area

area below
card cabin again
    | The cabin smelled of diesel and wet wool. A few passengers dozed.
    do ? Sit down
        | I sat, and must have slept.
        go arrive
    do ? Go back up
        go boarding
end card
end area
```

Clerk, with the question as an area and the gather as a routine:

```
    do ticket ? 'One ticket.'
        | 'One ticket,' I said, 'to the island.'
        | 'Return?'
        go return_ticket
...
area return_ticket
card answer
    say ? 'No.' \
        | I didn't explain.
        | She raised an eyebrow, \
        paid()
    say ? 'I don't know yet.'
        | 'Nobody does,' she said, and \
        paid()
end card
end area

routine paid
    | slid a paper ticket under the glass.
    | The ticket was still warm from the printer.
    # item: ticket
    go boarding
end routine
```

**Semantics.** As cards.md without `then`, the `followup` kind, and the pending `then` target.
`go` to a sub-area starts a visit there (area qualities reset), but card and option counts last
the whole story, so `boarding.rail` keeps counting across visits.

**Goals fit.** Full; two keywords fewer (29). The Decided questions lose the `then` bullets.

**Writer view.** For places it is the clearest rule there is: "a place is an area; `go` takes
you there". For a two-line question it is heavy: an area, a card, and a routine for the gather,
three of them away from the conversation.

**Pros.** Smallest language; one way to move; the whole map is areas, which an editor draws as a
map; no reading position at all.

**Cons.** Conversations are scattered: every nested question is an area, every gather a routine
at file scope, far from the scene. Routines can't hold options, so a gather followed by more
options needs yet another area. It moves the graph from cards to areas without making it
smaller.

**Verdict.** Viable for places (and adopted for them in the recommendation); rejected as the
only answer for conversations.

### F. Pile only: follow-ups are drawn by their `needs`

**Idea.** The storylet purist answer: no `then`, no `followup`, no new row. A follow-up is an
ordinary card whose `needs` say "the option before was just picked" (`x.ago == 0`), written
**above** the card it interrupts so that the pile draws it first.

**Example** (boarding):

```
area boarding
card arrive
    needs sat > 0 or watch > 0
    ...
end card
card below again
    needs down.ago == 0
    | The cabin smelled of diesel and wet wool. A few passengers dozed.
    do sat ? Sit down
        | I sat, and must have slept.
    do ? Go back up
end card
card rail again
    do down again ? Go below
    do watch ? Watch the island come closer
        needs rail > 1
end card
```

Clerk: `card paid needs no.ago == 0 or dunno.ago == 0` above `card return_ticket needs
ticket.ago == 0`, both above `counter`.

**Semantics.** Unchanged cards.md minus `then`. `x.ago` is 0 until the next pick, so "just
picked" is `x.ago == 0`.

**Goals fit.** Full; two keywords fewer.

**Writer view.** Hard. The story reads backwards (the arrival is written before the rail), the
`ago == 0` idiom is opaque, and moving a card changes the story.

**Pros.** One mechanism (state plus pile); no jumps, no names, no reading position.

**Cons.** Reverse reading order; a hidden coupling between pile order and flow; every inner
option needs a name for its condition; a hub `again` card shadows everything below it, so
follow-ups must always be written above their hub.

**Verdict.** Rejected.

### G. `after`: the follow-up names what it follows

**Idea.** Turn the edge around: the source option has no jump, and the follow-up card declares
what it comes after (`card paid after return_ticket`). Right after a pick whose option ends
without a move, the first card whose `after` names that option, or its card, plays.

**Example.**

```
    do ticket ? 'One ticket.'
        | 'One ticket,' I said, 'to the island.'
        | 'Return?'
card return_ticket after ticket
    say ? 'No.' \
    ...
end card
card paid after return_ticket
    | slid a paper ticket under the glass.
    go boarding
end card
```

**Goals fit.** A header word `after` (k = 1 in the card-kind slot), paths after it. Full.

**Writer view.** Reads well in written order ("this card comes after that one"), and a board
view can draw it. But the option that leads on shows nothing: you can't tell from `ticket` that
the scene goes on. This is COMEFROM, the joke inverse of GOTO.

**Pros.** No jump rows; follow-ups declare their trigger the way storylets declare `needs`.

**Cons.** Control flow is invisible at the source; two `after` cards for one option need a rule
for which wins; it is still a graph.

**Verdict.** Rejected.

### H. Stages: a gather separator inside a card

**Idea.** ink's flat weave is "options, gather, options, gather". Give cards a separator, say
`after`, that starts a section run after whichever option above it was picked, followed by
more options. A card becomes a column of stages. It is flat (separators, as goals §3.6 allows)
and needs no names.

**Example.**

```
card return_ticket followup
    say ? 'No.' \
        | She raised an eyebrow, \
    say ? 'I don't know yet.'
        | 'Nobody does,' she said, and \
after
    | slid a paper ticket under the glass.
    go boarding
end card
```

**Goals fit.** `after` is a separator at the card's depth, like `else` (§3.6), k = 1.

**Writer view.** Matches ink's gathers one to one.

**Pros.** No names for gathers; flat; reads top to bottom.

**Cons.** It doesn't solve 01: the clerk's question sits *inside one option*, so getting into
`return_ticket` still needs `then` or `ask`. A multi-stage card needs a reading position too
(which stage is on offer), and the card stops having one shape.

**Verdict.** Rejected. D's rows after `ask` give the same gather without a new card shape.

---

## 3. Interactions

| Concern | A status quo | B forward `then` | C inline ask | D `ask CARD` (+E) |
|---|---|---|---|---|
| **Pile drawing** | `then` bypasses the pile and `needs` | same | inner menu isn't a card; pile untouched | asked cards never drawn; after the asking option ends, the pile draws as usual |
| **`followup` cards** | reached by any `then`, from anywhere | only from above; at least one `then` each | gone | reached only by `ask`, only from above; at least one `ask` each |
| **Counts** | the gather card counts (`clerk.paid`) | same | no gather card: count the outer option (`clerk.ticket`) or name an inner one | as C; the asked card counts too (`return_ticket`) |
| **`x.ago`** | unchanged | unchanged | the inner pick is a pick, so `ago` moves | as C |
| **64 cards per step** | the only guard against `then` loops | can't be hit by `then` (no cycles) | no loops possible | no loops possible (asks point down); every ask ends its step at a menu; limit stays as a safety net |
| **Glue across cards** | works: an output instruction (`eyebrow, \` → `paid`) | same | works within one option | works across the return (`eyebrow, \` → gather line) |
| **Side cards** | join every follow-up with options (03 exits inside a question) | same | don't join an inner menu | don't join an asked card, as ink's threads don't join an inner weave |
| **`choice_count()`** | counts side and own options | same | counts the ask's options | counts the asked card's options |
| **Fallbacks** | per card | same | per ask | per asked card; none and no titles means nothing is asked |
| **Moves inside** | end the card | same | end everything | end the asked card, the asking option and every waiting ask, as in routines |
| **Routines** | may `then` | may `then` downward | `ask` in a routine: error (keeps the continuation static) | `ask` in a routine: error (keeps the stack to option rows) |
| **Saved state** | pending `then` (within a step) and the card on offer | same | the ask on offer (one fixed place) | waiting asks, at most 8, each the asking option and its row |
| **Host and editor** | card table with `then` edges | edges point down | card forms become trees | card table stays flat; `ask` edges point down and come back |
| **Keywords** | 31 | 31 | 31 (`ask` for `then`) | 31 (`ask` for `then`); 29 for E alone |

Two more interactions:

- **Shared follow-ups.** In D, two options may ask the same follow-up (two ways of buying a
  ticket, one "Return?"). C must duplicate the block. A, B and D can share it.
- **Glue before a menu.** A glue `\` on the last line printed before a menu, an ask's or a
  card's, is not specified in cards.md today. Whatever rule is chosen should apply to both
  kinds of menu. Suggested: a menu ends the line, so pending glue is dropped.

---

## 4. Recommendation

**D plus E's rule for places:**

1. Replace the move `then C` by the row `ask C`. It plays the follow-up card `C`, asks its
   options, and once one is picked the option that asked carries on with its next row (ink's
   gather). A move inside ends everything, as in a routine.
2. An asked card is written below every card that asks it, and every follow-up is asked
   somewhere. Asks therefore read top to bottom and can't loop.
3. Side cards don't join an asked card's menu.
4. A part of a scene that is a **place** (ink's stitches `below` and `arrive`) is an area,
   reached with `go`. A **question** someone asks back is a follow-up card, reached with `ask`.
   This is a writing rule, not syntax: the writer's guide teaches it.

Why:

- **It answers §15.3 directly.** Inside an area there is no jump left: the pile decides what
  comes up, and asks form a tree that always returns. Between areas, `go` is state, as goals
  already decided. The boarding "graph" becomes a map of three places, which is what it is in
  the story.
- **Cards stay flat.** One card shape, options as separators, no blocks inside cards, so the
  card form, the board and the card table keep working (cards.md §1 note). C reads slightly
  better inline but gives this up.
- **The gather is where ink has it.** The rows after `ask return_ticket` are the gather, in the
  option that asked, in reading order. `paid` and its name disappear.
- **Writers know the rule already.** "It runs, then you carry on, unless it moves" is how
  routines already behave.
- **Small.** One keyword swapped for another, one row kind, no sigil, no block, no goals §1–§5
  change, k stays 2.
- **Safer runtime.** No `then` loops to catch at run time, and side cards stop leaking into
  nested questions.

The cost, said plainly: the saved state gains the waiting asks, a small bounded reading
position, which cards.md §1 currently rules out ("nothing tracks a reading position inside a
card"). B is the fallback if the maintainer wants to keep that sentence true. B then still
leaves the graph, drawn downwards.

Effect on the samples: 01 drops the `paid` card and its two `then` rows, `then return_ticket`
becomes `ask return_ticket`, and the boarding area splits into `boarding`, `below` and
`arrive` (`clerk.paid` → `clerk.ticket`, `rail` → `boarding.rail` in `arrive`). 02 and 03 don't
change.

---

## 5. Proposed changes to cards.md (exact)

Each item gives the text to replace and its replacement. Section numbers are cards.md's.

**§1 Core idea**

1. Replace "There are no diverts, knots, labels, weave depths, threads or tunnels, and nothing
   tracks a reading position inside a card." with:
   "There are no diverts, knots, labels, weave depths, threads or tunnels. The only reading
   position the story keeps is where an option asked a question, so that it can carry on after
   the answer (§5.8)."
2. Replace "Three rows move the story, and each ends the card or option at once: `go pier`
   changes the area, `then paid` names the card to show next, `finish` ends the story." with:
   "Two rows move the story, and each ends the card or option at once: `go pier` changes the
   area, `finish` ends the story. A third asks a question: `ask return_ticket` offers a
   follow-up card's options right there, and once the reader has answered, the option carries
   on."
3. In the table, replace the row
   "| Nested weave, divert to a label | `then x`: a `followup` card holds the inner options |"
   with the two rows
   "| Nested weave and its gather | `ask x`: a `followup` card holds the inner options; the rows after `ask x` are the gather |"
   "| Divert to a stitch | `go x`: a stitch that is a place of its own is an area |"

**§2.5 Keywords**

4. In the row "| Rows | `if` `else` `go` `then` `finish` `stopping` `cycle` `shuffle` |",
   replace `` `then` `` with `` `ask` ``. The count stays 31.

**§3.2 References**

5. Replace the row "| `then C` | a card of the current area | `then paid` |" with
   "| `ask C` | a `followup` card of the current area | `ask return_ticket` |".

**§3.3 Lookup**

6. Replace "`go coins`, `then pier`," with "`go coins`, `ask pier`,".

**§4.6 Cards**

7. Replace the kind row "| `followup` | only when a `then` names it; never drawn |" with
   "| `followup` | only when an option asks it (§5.8); never drawn |".
8. Replace "- A `followup` card must not have `needs`: a `then` doesn't check them." with
   "- A `followup` card must not have `needs`: an `ask` doesn't check them. It must be written
   below every card that asks it, and at least one `ask` must name it."

**§5 Rows**

9. Replace the table row
   "| Move | `go AREA[(name = expr, …)]`, `then CARD`, `finish` | `go customer(who = "Pip")` |"
   with the two rows
   "| Move | `go AREA[(name = expr, …)]`, `finish` | `go customer(who = "Pip")` |"
   "| Ask | `ask CARD` | `ask return_ticket` |"

**§5.4 Moves**

10. Delete the bullet "- `then C` shows card `C` of the current area next, without checking its
    `needs`. `C` must not be a `side` card."
11. Replace "- A move ends the card, the option and every routine that is running." with
    "- A move ends the card, the option, every routine that is running and every ask that is
    waiting (§5.8)."

**§5.7 Row boundaries**

12. Replace "one of `go then finish if stopping cycle shuffle`" with
    "one of `go ask finish if stopping cycle shuffle`".

**New §5.8, after §5.7**

13. Add:

    ````
    ### 5.8 Asks

    ```
        do ticket ? 'One ticket.'
            | 'Return?'
            ask return_ticket
            | slid a paper ticket under the glass.
            go boarding
    ```

    - `ask C` is a row of an option, of a drawn card or of an asked card. It is an error in a
      card's own rows, in a routine and in a `side` card. `C` must be a `followup` card of the
      current area, written below every card that asks it.
    - It plays `C` (§8.4) and collects `C`'s own options as in §8.3 step 5. Side cards don't
      join.
      - If a titled option was collected, they are offered, and the step ends at that menu.
      - Otherwise the first fallback is taken as if picked. If there is none, nothing is asked.
    - When the picked option's rows end without a move, the option that asked carries on with
      the row after `ask C`. Those rows are ink's gather.
    - A move in `C` or in its picked option ends it, the option that asked, and every waiting
      ask, as a move in a routine does (§4.4).
    - Because an asked card is written below every card that asks it, asks point down the page
      and never loop. At most 8 asks wait at once (§11.1).

    Note: an ask is how a conversation nests without nesting cards. The asked card has the same
    shape as every other, and the asking option reads in story order: the question, `ask`, then
    what happens after the answer.
    ````

**§8.1 State**

14. Replace "- a pending `then` target, if any (only within a step);" with
    "- the card whose options are on offer, and the waiting asks: for each, the option that
    asked and the row it carries on at (at most 8);"

**§8.3 A step**

15. Replace "1. **Draw.** If a `then` named a card, take that card. Otherwise draw. If nothing
    is playable," with "1. **Draw.** Draw from the pile (§8.2). If nothing is playable,".
16. Replace "A move row ends it: after `go` or `then`, go to step 1;" with
    "A move row ends it: after `go`, go to step 1;".
17. Replace "Then its rows run, with moves as in step 2. When its rows end without a move, the
    step ends, and the next step starts at step 1 in the same area." with
    "Then its rows run, with moves as in step 2 and asks as in §5.8. When its rows end without
    a move, the option that asked it carries on, if it was asked (§5.8). Otherwise the step
    ends, and the next step starts at step 1 in the same area."
18. Replace the note "Note: a card is drawn at most once per step (rule 4 of §8.2), so a pile
    always runs out of passage cards. A `then` may show a card again within a step; that is
    the way to repeat on purpose. At most 64 cards play per step (§11.1), so a `then` loop is
    reported, not hung." with
    "Note: a card is drawn at most once per step (rule 4 of §8.2), so a pile always runs out of
    passage cards, and every ask ends its step at a menu. Repeating is the pile's job: an
    `again` card comes up again. The limit of 64 cards per step (§11.1) is a safety net."

**§9.2 Glue**

19. Replace "(01's `| She raised an eyebrow, \` before `then paid`)" with
    "(01's `| She raised an eyebrow, \` before the rows after `ask return_ticket`)".

**§11.1 Limits**

20. After the row "| Routine depth; formula depth | 8; 32 |", add
    "| Asks waiting at once | 8 |".

**§11.2 Compile-time errors**

21. Replace "- `then` naming a card of another area, or a `side` card;" with
    "- `ask` naming anything but a `followup` card of the current area, or one written above a
      card that asks it;
    - `ask` in a card's own rows, a routine or a `side` card;
    - a `followup` card that no `ask` names;"

**§12.1 Tokens**

22. In `KEYWORD`, delete `| "then"` and insert `| "ask"` after `"arrival"`.

**§12.5 Rows**

23. Replace `simple     = text_run | TAG | change | move .` with
    `simple     = text_run | TAG | change | move | ask .`
24. Replace `branch     = PROSE { TAG } | TAG | change | move . (* one text line, never a run *)`
    with `branch     = PROSE { TAG } | TAG | change | move | ask . (* one text line, never a run *)`
25. Replace `move       = "go" IDENT [ "(" setting { "," setting } ")" ] | "then" IDENT | "finish" .`
    with the two lines
    `move       = "go" IDENT [ "(" setting { "," setting } ")" ] | "finish" .`
    `ask        = "ask" IDENT .`

**§12.7 Lookahead**

26. In the row "Row kind", replace `` `go`, `then`, `finish` `` with `` `go`, `ask`, `finish` ``.

**§13 Conformance**

27. In the row "§5 Small", replace "seven rows" with "eight rows".

**§14 Decisions** (once confirmed; item 1's mention of `then` stays, as the record of what was
decided then)

28. Add after item 4:
    "5. **Asks replace `then` (§15.3).** `ask C` offers a follow-up card's options and carries
    on after the answer, in place of the jump `then C`. Asked cards are written below their
    askers, so asks never loop, and side cards don't join them. A stitch that is a place is an
    area. The alternatives were a forward-only `then` (no reading position, but still a graph)
    and an inline `ask … end ask` block (reads inline, but cards stop being flat)."

**§15.3**

29. Replace the section body with:
    "Resolved by §5.8: `then` is gone. Inside an area the pile decides what comes up, and asks
    form a tree that points down the page and always returns. Between areas, `go` is state.
    The cost is a bounded reading position, the waiting asks (§8.1)."

**§16 From ink**

30. Replace "| Stitches | Cards in the area's pile; a stitch reached only by divert is a
    `followup` card |" with "| Stitches | Cards in the area's pile; a stitch that is a place
    of its own is an area, entered with `go` |".
31. Replace "| Divert to a stitch or label in the same knot | `then x`, or nothing when the pile
    brings it back anyway |" with "| Divert to a stitch or label in the same knot | Nothing
    when the pile brings it back (`card booth again`); `go x` when the stitch is a place of its
    own |".
32. Replace "| Nested weave | A `then` to a `followup` card whose options are the inner choices |"
    with "| Nested weave | `ask x`: a `followup` card whose options are the inner choices |".
33. Replace "| Gathers | A card the pile brings back (`card booth again`), or the follow-up the
    inner options lead to |" with "| Gathers | A card the pile brings back (`card booth
    again`), or the rows after an `ask` |".
34. Replace the sample link to `explorations/e-cards/01_last_ferry.kr` with the rewritten 01
    once the samples are updated.

**§17 Writer's guide**

35. Replace "**Where to next.** After a pick, the pile is looked at again. Three lines move the
    story on, and each one ends the option right there:" and its three bullets with:

    ```
    **Where to next.** After a pick, the pile is looked at again. Two lines move the story on,
    and each one ends the option right there:

    - `go pier`: go to another place;
    - `finish`: the story ends.

    **When someone asks back.** Sometimes an option is answered with a question: the clerk asks
    "Return?". Write the reader's answers as options of a `followup` card, below, and `ask` it:

        do ticket ? 'One ticket.'
            | 'Return?'
            ask return_ticket
            | She slid a ticket under the glass.
            go boarding

    The answers are offered right there. Once the reader has picked one, your option carries
    on below the `ask` line. A part of a scene that is a place, like the cabin below deck, is a
    place of its own: `go below`.
    ```

---

## 6. Proposed goals.md changes (exact)

Only the **Decided questions** change. §1–§5 and the departures table don't.

1. In the **Namespaces** bullet, replace "`go a` an area, `then c` a card," with
   "`go a` an area, `ask c` a card,".
2. In **Which ink features to keep**, replace the line
   "  - `then` to a `followup` card replaces the nested weave;"
   with
   "  - `ask` of a `followup` card replaces the nested weave: its options are asked there, and
       the option that asked carries on after the answer, as at ink's gather;"

Reason: the decided list names `then` as the weave's replacement, and the recommendation
replaces `then`.

If the maintainer prefers variant C (inline `ask … end ask`) instead, the changes would be:
item 2 as "  - an `ask … end ask` block inside an option replaces the nested weave: its options
are asked there, and the rows after `end ask` are ink's gather;", item 1 as "`go a` an area,
and nothing names a card to show next,", and in **Sigils**, replace "Areas, cards, formulas and
routines open with a keyword line and close with `end` plus that keyword (`end card`)." with
"Areas, cards, formulas, routines and asks open with a keyword line and close with `end` plus
that keyword (`end card`, `end ask`)."

B (forward-only `then`) needs no goals change.

---

## 7. Uncertain

- **D versus C is a judgement about writers.** C reads best inline, and two of round 2's three
  designs chose it. D keeps flat cards. A short test with writers on 01's clerk would settle it.
- **The reading position.** D (and C) put a small bounded continuation into the saved state,
  against cards.md §1's current wording. If save files must never hold one, B is the answer.
- **`ask` only in option rows** is a deliberate restriction. A passage card that asks before
  its own options, or a routine that asks, would need more stack (routine frames). Neither
  sample needs it.
- **Glue before a menu** is unspecified today, for cards and asks alike (§3).
- **Names for split stitches.** `go arrive` reads awkwardly; `arrival` is a keyword. The sample
  keeps ink's names for traceability.
