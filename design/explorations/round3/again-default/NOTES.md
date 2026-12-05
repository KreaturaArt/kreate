# Round 3: which cards come back by default (`again`)

Exploration of [cards.md §15.4](../../../cards.md#154-simulations-say-again-everywhere),
"Simulations say `again` everywhere". It covers the samples of
[e-cards/](../../e-cards/), read against [goals.md](../../../../goals.md) and the card design.
The recommended option is applied to all three samples in this directory:
[01_last_ferry.krt](01_last_ferry.krt), [02_market_days.krt](02_market_days.krt),
[03_lighthouse_night.krt](03_lighthouse_night.krt). They are the e-cards samples with only the
kind words (and the comments about them) changed. Nothing else in the repository was edited.

## 1. Problem

A card plays once unless it says `again` (cards.md §4.6). That default suits a linear scene,
but most cards in the samples are not linear scenes:

| Sample | `again` on cards | `again` on options | Other kind words | Total |
|---|---|---|---|---|
| 01 Last Ferry | 4 (booth, look, counter, rail) | 2 | none | 6 |
| 02 Market Days | 7 (bell, ned, pip, lady_ash, talk, crate, tally) | 2 | 1 `arrival` (greet) | 10 |
| 03 Lighthouse | 5 (tick and the four rooms) | 6 | none | 11 |
| **All** | **16** | **10** | **1** | **27** |

(03's rooms are kitchen, stairs, lamp_room and gallery. `followup` and `side` are not
counted: they say what a card *is*, not how often it repeats, and no option changes them.)

What the 17 drawn cards with a kind word have in common is more telling than their number.
Every drawn card in the samples is one of four shapes:

| Shape | Cards | Needs to |
|---|---|---|
| **Card with options** (a conversation or a room) | 01: booth, look, counter, rail · 02: talk · 03: kitchen, stairs, lamp_room, gallery | come back after every pick, or the area runs out after the first pick that doesn't move |
| **Passage that moves on** (ends with `go`) | 02: bell, ned, pip, lady_ash, crate, tally | play once *each visit*; the area is visited again and again |
| **Passage that falls through** | 01: dusk, walk, gangway · 02: start, greet · 03: intro, tick | dusk, start: once in the story; walk, gangway, intro: once (their area is visited once); greet: once per visit; tick: every step |
| **Ending** (ends with `finish`) | 02: three endings · 03: rescue, dawn | nothing: the story ends, so the kind word changes nothing |

So every card with options carries `again` (9 of 9). Of the other 7 `again` cards, 6 are
passages in an area that is visited again and again, as is the `arrival` card; the seventh is
tick. The kind word is almost
always predictable from the card's own shape. Writers pay for a default chosen for the one shape
(a passage in an area visited once) where any default works.

Options are different: of the 37 options in the samples, 10 say `again` and 27 don't. Once is
the right default there (it is ink's `*`).

**Two hidden facts the count turned up:**

- 02's `customer.haggled > 1` (good ending) can never hold, and *Show the saffron* and *Wave
  {who} on* are offered to the first customer only: an option is used up for good, not per
  visit, so it never comes back for the next customer. The ink original has the same latent bug
  (`*` choices are once per story). It bears on whether options should follow a per-visit rule
  (§3.2).
- cards.md §17's first example, `card arrival`, is a syntax error today: `arrival` is a reserved
  word.

## 2. Options

Counts are for the samples with their current behaviour kept exactly, unless a row says
otherwise. "Words" are all kind words that say how often something plays (`again`, `once`,
`arrival`, or a header word that carries it).

| Option | 01 again | 02 again | 03 again | Other words | Total words |
|---|---|---|---|---|---|
| A Status quo | 6 | 9 | 11 | 1 arrival | 27 |
| B Area default | 6 | 7 | 7 | 1 arrival, 1 once | 22 |
| C Flip: cards stay unless `once` | 2 | 2 | 6 | 5 once, 1 arrival | 16 |
| D Always say it | 6 | 9 | 11 | 10 once, 1 arrival | 37 |
| **E Shape decides, passages once per visit** | **2** | **2** | **7** | **2 once** | **13** |
| E′ Shape decides, passages once for good | 2 | 2 | 7 | 7 arrival | 18 |
| F Two card words (`card`, `menu`) | 2 | 2 | 7 | 2 once (15 `menu` headers) | 13 |
| G No kinds, counts in `needs` | 2 | 2 | 6 | 6 `needs` lines, 1 area quality, 1 effect | 10 + 8 lines |

### A. Status quo: once unless `again`

**Idea.** Keep cards.md as it is.

```
card dusk
    | The wind came off the water in long, cold breaths.
end card

card booth again
    | A clerk sat behind the glass of the ticket booth{if booth > 1: , still}.
    do ? Knock on the glass
```

**Semantics.** A plain card is used up for good after it plays; `again` never; `arrival` once
per visit.

**Goals fit.** Meets all of goals.md as cards.md §13 shows: `card_kind` is one keyword after the
name (k = 1), keywords aren't row starts (§4.7).

**Writer view.** One rule ("a card plays once"), but in practice the first thing a writer learns
is that every conversation and every room needs `again`, and that a missing `again` makes the
story stop with "ran out of cards" after the first pick that doesn't move.

**Pros.** One sentence to learn. A missing `again` is a loud run-time error, never a quiet
repeat. Linear stories write nothing.

**Cons.** 27 words in three samples, 16 on cards. The word is boilerplate on the card shape that
always needs it (cards with options), so it carries no information there. 02 says `again` on
passages that really mean "once per visit" (`arrival`), because both work.

### B. Area default: `area lighthouse again` (or kinds of areas)

**Idea.** An area can set the default for its cards. A new kind word `once` marks the
exceptions. A variant names two kinds of area instead: `scene` (cards play once) and `place`
(cards stay).

```
area lighthouse again

card intro once
    seed_random(7)
    | The storm had been building since noon.
end card

card kitchen
    needs here == .kitchen
```

**Semantics.** In an `again` area, a card without a kind word behaves as `again`; `once` makes
it play once. Options: B1 leaves them alone; B2 flips them too, so 03 needs `once` on *Listen*,
*Ask Tobin about the bell*, *Show Tobin*, *Tell Mara about the ship* and `intro` (6 words, but
the area's header now changes the meaning of every option in it).

**Counts (B1).** 01: 6 (every 01 area mixes a once passage with a card with options, so no area
header saves anything). 02: 7, with `area next_customer shuffle again` replacing three words.
03: 7 `again` plus `once` on intro.

**Goals fit.** Lexing and sigils unchanged. `area IDENT [shuffle] [again] [( … )]`: two optional
keywords after the name, k = 1. §4.7 holds. The area-kind variant adds two keywords and two
closers (`end scene`, `end place`).

**Writer view.** To know whether a card repeats, a writer must look up to the area header, which
may be a hundred lines away. `card intro` means "plays once" in one area and "comes back" in the
next.

**Pros.** Fixes 03's card headers. Small grammar change. Reads well on a shuffled deck
(`area next_customer shuffle again`).

**Cons.** Saves 5 of 27 words. The data says why: the split is between cards, not between areas.
Every area of 01 and two of 02 hold a once passage *and* a card with options. It makes a card's
meaning non-local, which cuts against the card design's "order is always local" and "a card is
the unit of everything". A second word (`once`) for the opposite of the default.

### C. Flip the default: cards stay unless `once`

**Idea.** Every card comes back unless it says `once`. Options are unchanged (once unless
`again`). `arrival` stays.

```
card dusk once
    | The wind came off the water in long, cold breaths.
end card

card walk once
    | The planks were slick. Somewhere below, the sea talked to itself.
end card

card look
    do gulls ? Watch the gulls
```

**Semantics.** A card without a kind word is never used up (today's `again`). `once`: used up
for good. `arrival`, `followup`, `side` as today.

**Counts.** 01: `once` on dusk, walk, gangway; 02: `once` on start, `arrival` on greet; 03:
`once` on intro. Options keep their 10 `again`. Flipping options too (C′) makes things worse: 01
then needs `once` on 7 options, for 20 words in all.

**Goals fit.** Same grammar as A with `once` in place of `again` in `card_kind` (k = 1).

**Writer view.** One rule ("a card comes back"), but the wrong one for the most common script:
every opening passage of a scene needs `once`, or it is printed again after every pick. Cards
and options then have opposite defaults with opposite words: `card x once`, `do again ?`.

**Pros.** Simple to state. 16 words. Simulations are almost free.

**Cons.** Linear stories pay, and 01 is "the kind of script most ink is". Forgetting `once`
fails quietly: the passage text repeats after each pick instead of a clear error. Two words for
one idea, used on opposite sides.

### D. Always say it: a kind word on every drawn card

**Idea.** No default at all, the Zig way of making every choice visible (`var`/`const`). Every
drawn card says `once`, `again` or `arrival`. Renaming the kinds fits here (`always`,
`each_visit`, `first_time`), but a rename changes neither the count nor the rule.

```
card dusk once
card booth again
card bell arrival
card good_ending once
```

**Counts.** 7 + 12 + 8 card words, plus the 10 on options: 37.

**Goals fit.** `card IDENT card_kind`, the kind no longer optional; k = 1.

**Writer view.** Nothing to remember, everything to write. Endings must say `once` though it
means nothing for them.

**Pros.** Fully explicit. No default to misunderstand.

**Cons.** The most words of all options. Boilerplate on every card, including those where the
word changes nothing. Doesn't fit goals §5.1's "fewest new … keywords" spirit for writers.

### E. Shape decides, passages once per visit (ink's defaults) — recommended

**Idea.** Read the default from the card's own shape, as ink does:

- a **card with options** comes back after every pick, until an option moves on (ink's gather
  loop);
- a **card without options**, a passage, plays once each time the reader comes to its area
  (ink's knot text, which plays on every divert into the knot);
- `once` (only once in the whole story) and `again` (every time the pile is looked at) say
  otherwise;
- **options don't change**: picked once unless `again` (ink's `*` and `+`).

`arrival` goes away: it is the passage default now. `once` takes its keyword slot, so there are
still 31 keywords.

```
card dusk once                 // the harbour is visited again; read this only once
    | The wind came off the water in long, cold breaths.
end card

card booth                     // has options: comes back after every pick
    | A clerk sat behind the glass of the ticket booth{if booth > 1: , still}.
    do ? Knock on the glass
        go clerk
    do ? Ask the clerk about the gulls
        needs pier.gulls > 0
        | 'They know when the boat leaves,' she said.
end card
```

From 02 and 03:

```
card start once                // seed the dice once, not every morning
    seed_random(42)
end card

card bell                      // a passage: once each morning
    play_sound("bell")
    ...
    go next_customer
end card

card tick again                // a passage that plays on every step
    needs turns() > 0
    advance_world()
end card

card kitchen                   // a room with options: no `again`
    needs here == .kitchen
```

**Semantics.**

| Card | Plays |
|---|---|
| no kind word, no options (a passage) | once per visit to its area |
| no kind word, with options | every time it is drawn |
| `once` | once in the whole story |
| `again` | every time it is drawn; only on a passage |
| `followup`, `side` | as today |

- "Has options" is read from the card as written: at least one `do` or `say`, a fallback
  included. It never depends on which options can be offered at run time.
- `again` on a card with options is a compile-time error ("this card has options, so it already
  comes back; remove `again`"), so there is one way to write each behaviour.
- `once` on an option is a syntax error: options already play once.
- Run-time state: per card, the visit number at which it last played replaces the per-visit
  flag of `arrival` cards. A passage is used up while that number equals its area's visit
  number.

**Counts.** 01: `once` on dusk, 2 option `again`. 02: `once` on start, 2 option `again`. 03:
`again` on tick, 6 option `again`. 13 words, 3 of them on cards (from 17). Behaviour of all
three samples is unchanged; the full rewrites are in this directory, and `diff` against e-cards
shows only kind words and comments.

Checked step by step:

- 01: back from the pier, harbour's passage dusk is `once`, so booth comes up with ", still".
  walk, gangway play once because pier and boarding are visited once. Every card with options
  comes back as before.
- 02: each morning start is used up, bell plays and moves on. Each next_customer visit deals one
  random passage. Each customer's greet plays once, then talk stays. crate and tally play once
  per visit, and `crate == 1` still reads the story-wide count.
- 03: lighthouse is visited once, so intro behaves as before. tick keeps `again`.

**Goals fit.**

- §1 lexing: unchanged; `once` is an ordinary keyword token.
- §2 sigils: no new sigil; `once` replaces `arrival` in the reserved words (§2.5: reserved
  everywhere, `@"once"` escapes it).
- §3 nesting: unchanged.
- §4 parsing: `card_kind = "once" | "again" | "followup" | "side"`, decided by the one token
  after the card's name (k = 1). Kind words are keywords, so none of them starts a row or
  continues an expression, and the §4.7 boundary rule holds. The default is worked out after
  parsing, from the parsed card. The parser sets no mode and never looks at it. The Zig
  mechanism is the inferred error set: `fn f() !void` lets the compiler work out the set from the
  function's own body.
- §5 small: keyword count unchanged; one kind word fewer to learn.
- goals.md's Decided questions state the old default and need one sentence changed (§6).

**Writer view.** The rule has a reason a writer can say aloud: *the menu stays while you're
there; the description is read each time you come.* It is visible on the card itself, because
the options are written at its bottom. `once` is the plain word for a one-time event, and it
marks exactly the cards that matter. Writers coming from ink find ink's behaviour without
writing anything.

**Pros.**

- 17 card words become 3, and each of the 3 says something a reader needs to know.
- Fixes 02 as well as 03 (an area default saves only 2 words in 02).
- The rule is local to the card (unlike B).
- It matches ink, so ink scripts translate with fewer surprises.
- It drops `arrival`, and with it `card arrival` in the guide becomes valid.
- Options and cards fit one picture: the menu stays, the items on it get used up.

**Cons.**

- Two cases to learn instead of one, and adding the first option to a passage (or removing the
  last) changes how it plays. The change sits on the card itself, and an editor's card table
  can show "plays: each visit / stays / once / every step" per card.
- A one-time event passage (`card found_key` with `needs has_key`) in an area that is visited
  again replays on each visit unless it says `once`. That failure is quiet (repeated text),
  where today's mirror failure (a per-visit passage marked once) is a loud "ran out" error. This
  is the main uncertainty: the samples' revisited areas want per-visit passages 7 times
  (bell, ned, pip, lady_ash, greet, crate, tally) and once-only twice (dusk, start), but a
  larger multi-area world could have more one-time events.
- A passage that should play every step still needs `again` (03's tick).
- A per-visit card *with options* (today's `arrival` on a card with options) can't be written
  directly. No sample uses it; an area quality does it (`area shop(greeted = no)` plus
  `needs greeted == no`).

### E′. Shape decides, passages once for good

**Idea.** Same as E, but a passage plays once in the whole story, as today. `arrival` stays for
per-visit passages; `once` isn't needed.

```
card dusk
    | The wind came off the water in long, cold breaths.
end card

card bell arrival
    play_sound("bell")
    go next_customer
end card
```

**Counts.** 01: 2. 02: 2 `again`, plus `arrival` on bell, ned, pip, lady_ash, crate, tally and
greet. 03: 7. 18 words.

**Goals fit.** As E, with `card_kind = "again" | "arrival" | "followup" | "side"`.

**Writer view.** "Things happen once; a card with options is where you choose, so it stays."
"Once" means the same for passages and options.

**Pros.** Linear stories and one-time events need nothing, and a missing `arrival` fails loudly
("ran out"). Fixes 01 and 03 completely.

**Cons.** Leaves 02 as it is: 7 of its 12 drawn cards still need a word. Loses ink's knot-entry
behaviour.

### F. Two card words: `card` and `menu` (bold)

**Idea.** The explicit form of E: the writer names the shape, the compiler checks it. A `card`
has no options and plays once per visit. A `menu` has options and stays. "Menu" is already the
guide's word for the offered options.

```
card dusk once
    | The wind came off the water in long, cold breaths.
end card

menu booth
    | A clerk sat behind the glass of the ticket booth{if booth > 1: , still}.
    do ? Knock on the glass
        go clerk
end menu
```

**Semantics.** As E. Options in a `card`, or a `menu` without options, are syntax errors
("a card has no options; make it a menu"). `followup` and `side` combine with both
(`menu return_ticket followup`, `card company side`).

**Goals fit.** Context-free and k = 1: an area holds `card` or `menu`, decided by the first
token; `end card` or `end menu` closes it. One keyword more (`menu`, plus `once` for
`arrival`): 32.

**Writer view.** The header says how the card behaves, and an option added to a passage is a
compile error, not a silent change.

**Pros.** E's counts without E's hidden rule. A board can draw two kinds of tile.

**Cons.** Two templates instead of one, which breaks the "one card template" and the
pile-of-cards metaphor. Turning a passage into a menu edits two lines. An extra keyword and
closer. 15 of the samples' cards change their header word.

### G. No kinds: everything stays, counts in `needs` (bold)

**Idea.** Remove `once`/`again`/`arrival`: every card comes back, and repetition is controlled
with what already exists, counts and `needs`.

```
card dusk
    needs dusk == 0
    | The wind came off the water in long, cold breaths.
end card
```

**Counts.** 01: `needs` on dusk, walk, gangway. 02: on start; greet needs an area quality
(`greeted = no`), a `needs` line and an effect, since counts don't reset per visit. 03: on
intro. Options keep `again`.

**Goals fit.** Smallest grammar: `card_kind = "followup" | "side"`.

**Writer view.** A beginner must write a condition on their own counter to say "only once",
which is programming.

**Pros.** Fewest keywords; one mechanism.

**Cons.** Puts logic in cards for the most basic behaviour, against the card design's "cards
hold no programs". The per-visit case needs three lines.

Also considered and dropped: deriving the default from a card's *moves* ("a passage that ends
with `go` comes back"). It fits the samples with a single word (tick), but it depends on the
last row, a row inside a routine (`customer_done()`) hides it, and appending a `go` silently
changes how a card plays.

## 3. Interactions

### 3.1 With the card kinds

- `followup` and `side` keep their meaning in every option. They aren't drawn, so the default
  never applies to them, whatever their shape.
- In E, `once` works on both shapes: `card intro once` (a passage) and a one-time choice card
  (`card crossroads once` with options) that is used up after any pick that doesn't move.
- `arrival` disappears in E and F. Its only use in the samples (greet) is the new default.

### 3.2 With options and `do again`

- Options keep "once unless `again`" in every option except B2 and C′. The data supports it:
  27 of 37 options are once, and a conversation is exactly a card that stays with options that
  get used up.
- Options are used up for good, not per visit. A per-visit rule for options would break 01:
  after the pier, booth would offer *Walk along the pier first* again. But for good is what
  makes 02's *Show the saffron* first-customer-only and `customer.haggled > 1` dead. Neither
  default suits both, so this is proposed as a new open question (§5) rather than solved here.
- An exhausted card with options (all options used up, no fallback, no side options) comes
  back, prints its text, offers nothing and falls through, as an `again` card does today. A
  refinement ("a card with options stays while it has an option to offer", side options
  included) would hide it, but it evaluates option `needs` at draw time, and no sample needs it.

### 3.3 With shuffled areas

- In E, a shuffled area whose cards are passages deals one random card per visit with no kind
  words (02's next_customer). A deck that must not repeat across visits writes `once` on each
  card, explicitly.
- Cards with options in a shuffled area are picked at random on every step, as `again` cards are
  today.

### 3.4 With the step rule

- A card plays at most once per step (§8.2 rule 4) in every option. That is what lets a card
  with options, or an `again` passage, stay without looping within a step. It is unchanged.
- After a pick, the pile is drawn from the top again. In E, the area's passages have played this
  visit and are skipped, so the card with options comes up, as with `again` today.

### 3.5 With `then`, `go` and counts

- `then C` shows C whatever its kind and whether it is used up, as today.
- `go` to the current area is a new visit, so in E its passages play again (as `arrival` cards
  do today).
- Counts and `ago` are unchanged: a card's count is every play in the story. 02's `crate == 1`
  ("the first time ever") still works on a per-visit passage.

### 3.6 Will writers understand which default applies?

- A: yes, but they learn it as "remember `again`", and the loud failure teaches it.
- B: hard; the answer is in another place (the area header).
- C: yes, but its silent failure (repeated passages) hits the most common script.
- E: yes, if the guide gives the reason: options keep you there, a passage is read once each time
  you come. The cards that need a word are the unusual ones, and the word is the obvious one
  (`once`, `again`). The tooling can always print the derived kind.

## 4. Recommendation

**E: the card's shape decides, passages play once per visit, options unchanged.**

- It removes the boilerplate where it is (14 of 17 card words, among them all seven of 02's
  card `again`s) without moving the rule away from the card.
- It is ink's own behaviour, so ink writers' intuitions carry over: a knot's text plays on entry,
  a gather loops, `*` is once.
- It keeps the keyword count, drops a kind word, and changes no lexing, sigil, nesting or
  lookahead rule.
- The remaining words (`card dusk once`, `card start once`, `card tick again`) each say
  something a reader needs.

Combine it with the error for `again` on a card with options, so each behaviour has one
spelling, and with a card table in the tools that prints how each card plays.

**Fallback.** If the maintainer judges the quiet replay of one-time events in revisited areas
(E's main con) worse than 02's words, take E′. It keeps "once for good" for passages and
`arrival` for per-visit ones, and still fixes 01 and 03 completely.

**Not recommended.** B (the area default named in §15.4): the samples show the split is between
cards in one area, not between areas, so it saves 5 words and makes cards non-local.

## 5. Proposed changes to cards.md (exact)

Each item names the place and gives the new text. Apply them only after the goals.md change in
§6 is confirmed.

1. **§1, paragraph after the bullets.** Replace
   "A card plays once unless it says `again`, so a linear scene is its cards in reading order."
   with
   "A card without options plays once each time the reader comes to its area, and a card with
   options comes back after every pick until an option moves on. So a linear scene is its cards
   in reading order, and a conversation is one card with options."

2. **§2.5, keyword table.** Replace the row
   "| How often a card plays | `again` `arrival` `followup` `side` |" with
   "| How often a card plays | `once` `again` `followup` `side` |". The count stays 31.

3. **§4.6.** In the example, replace `card booth again` with `card booth`. Replace the sentence
   "The card kind says how often it plays:" and the table after it with:

   > The card kind says how often it plays. Without a kind word, the card's shape decides:
   >
   > | Kind | Plays |
   > |---|---|
   > | none, without options (a **passage**) | once per visit to its area |
   > | none, with options | every time it is drawn: it comes back after each pick, until an option moves on |
   > | `once` | once in the whole story; then it is used up for good |
   > | `again` | every time it is drawn; only on a passage |
   > | `followup` | only when a `then` names it; never drawn |
   > | `side` | never drawn; joins every card with options while its `needs` hold (§8.3) |

   and add these bullets before "A `followup` card must not have `needs`":

   > - A card has options when at least one `do` or `say` is written in it, a fallback included.
   >   The shape is read from the card as written, never from which options can be offered.
   > - `again` on a card with options is an error: such a card already comes back.
   >
   > Note: these are ink's defaults. A knot's text plays every time a divert enters it, a gather
   > with choices loops until a choice leaves, and a `*` choice is gone once picked. As with
   > Zig's inferred error sets, the rule is worked out from the card's own body, so a reader
   > finds it on the card.

4. **§4.7.** After "- An option can be picked once. `again` makes it stay." add:
   "Options don't follow their card's rule: an option is used up for good once picked, even
   when its card comes back or its area is visited again."

5. **§6.5.** Replace "02's patience line reads `greet.ago`, the arrival card of the current
   customer." with "02's patience line reads `greet.ago`, the passage that opens the current
   customer's visit."

6. **§8.1.** Replace "- per `arrival` card: whether it has played in the current visit;" with
   "- per card: the visit number of its area at which it last played;".

7. **§8.2, rule 3.** Replace it with:
   "3. it is not used up: a `once` card that has played is used up for good; a passage without a
   kind word that has played in this visit is used up until the next visit; a card with options
   and an `again` card are never used up;"

8. **§8.4.** Replace "(and, for an `arrival` card, marks it played in this visit)" with "(and
   its last visit to its area's visit number)". Replace step 5 "`A`'s `arrival` cards are fresh
   again." with "`A`'s passages are fresh again: none of them has played in this visit."

9. **§11.2, Placement.** Add the bullet "- `again` on a card with options;".

10. **§12.1.** In `KEYWORD`, remove `"arrival"` and add `"once"` between `"not"` and `"or"`.

11. **§12.4.** Replace `card_kind = "again" | "arrival" | "followup" | "side" .` with
    `card_kind = "once" | "again" | "followup" | "side" .`

12. **§12.7.** Replace the row "| Card kind word | `again` `arrival` `followup` `side`, or not |
    1 |" with "| Card kind word | `once` `again` `followup` `side`, or not | 1 |".

13. **§14.** Add a decision (once confirmed):

    > 5. **How often a card plays (§4.6).** The card's shape decides: a card with options comes
    >    back after every pick, a passage plays once per visit, and `once` or `again` says
    >    otherwise. Options still play once unless `again`. `arrival` is gone; `once` takes its
    >    keyword slot. The alternatives were a default per area (`area lighthouse again`), which
    >    saved 5 of the samples' 27 kind words because their areas mix both shapes, and a flipped
    >    default, which made every opening passage say `once`. The samples drop from 27 kind
    >    words to 13, and from 17 on cards to 3.

14. **§15.4.** Replace the heading and body with the open question this exploration found
    (keeps §15.5 and §15.6 numbered as they are):

    > ### 15.4 Options are used up for good
    >
    > An option picked once never comes back, even in an area visited again with fresh
    > qualities. That suits a conversation (01's booth must not offer *Walk along the pier first*
    > twice), but in 02 *Show the saffron* and *Wave {who} on* are offered to the first customer
    > only, and the good ending's `customer.haggled > 1` can never hold. The ink original
    > behaves the same. A per-visit option needs either a word or an area quality.

15. **§16.** Replace the row "| Gathers | A card the pile brings back (`card booth again`), or
    the follow-up the inner options lead to |" with "| Gathers | A card with options, which
    comes back after every pick (`card booth`), or the follow-up the inner options lead to |",
    and add after it the rows "| Knot or stitch text, played on each divert into it | A card
    without options: once per visit |" and "| Text only on the first entry (diverting past it,
    `{x == 1: …}`) | A `once` card: `card dusk once` |".

16. **§17.** Replace the paragraph starting "**A card plays once**" with:

    > **A card without options is read once each time the reader comes to its place**, and then
    > the next card in the pile comes up. A linear scene is just its cards in reading order.
    > **A card with options stays**: after each pick the story looks at the pile again and the
    > same card comes back, until an option moves the story on. Write `once` after the name for a
    > card that should only ever play once in the whole story (`card dusk once`), and `again` for
    > a card without options that should play every time the pile is looked at
    > (`card tick again`). A `followup` card only appears when an option asks for it.

    The example above it, `card arrival`, becomes valid, since `arrival` is no longer reserved.

17. **Samples.** Apply the kind-word changes of this directory's `.krt` files to
    `e-cards/01_last_ferry.kr`, `02_market_days.kr` and `03_lighthouse_night.kr`: `once` on
    dusk and start, `arrival` and nine card `again`s removed, and the header comments of 01 and
    03 updated.

## 6. Proposed goals.md changes (exact)

One sentence in **Decided questions → Which ink features to keep**, which states the current
default. Replace

> A story is qualities plus areas, each a pile of cards drawn from the top; a card plays once
> unless it says `again`.

with

> A story is qualities plus areas, each a pile of cards drawn from the top; a card without
> options plays once per visit to its area, a card with options comes back after every pick,
> and `once` or `again` on a card says otherwise.

No numbered rule of goals.md §1–§5 changes. For the fallback E′, the replacement would be: "a
card with options comes back after every pick, and any other card plays once unless it says
`arrival` (once per visit) or `again`."
