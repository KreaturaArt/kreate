# Time measures: counts, `ago` and fidelity to ink

Round 3 exploration of [cards.md §15.6](../../../cards.md#156-one-behaviour-change-in-the-samples).
Examples are in [examples/](examples/), one `.krt` file per option, plus
[recommended.krt](examples/recommended.krt). They are fragments: names that the samples
declare elsewhere are not declared again.

## 1. Problem

### 1.1 What ink does, exactly

From the C# runtime (`inkz-reference/reference/ink/ink-engine-runtime/Story.cs`,
`StoryState.cs`):

- **Turn index.** `currentTurnIndex` starts at -1. `ChoosePath` adds one for every choice the
  player makes (`ChooseChoiceIndex`) and for every `ChoosePathString` from the host. It does
  **not** add one for the global declarations or for an invisible default (fallback) choice
  (`TryFollowDefaultInvisibleChoice` passes `incrementingTurnIndex: false`).
- **`TURNS()`** is `currentTurnIndex + 1`: the number of turns taken, 0 at the start.
- **Visiting a container** (`VisitContainer`) adds one to its read count and records
  `currentTurnIndex` as its turn index. Knots and stitches are counted each time they are
  entered from outside their own ancestry, or diverted to directly (also from inside); a gather,
  a labelled choice's body and a sequence are counted at their start each time they are reached
  (`countingAtStartOnly`).
- **Read count** (`x` as a value) is the number of visits, **including the visit in progress**.
- **`TURNS_SINCE(-> x)`** is `currentTurnIndex - turnIndexAtLastVisit`, or **-1** if `x` was
  never visited. It is **0** from the moment `x` is visited until the next turn.
- A labelled choice is visited when it is chosen, after the turn index went up, so its
  `TURNS_SINCE` is 0 in its own body and in every choice text generated before the next pick.

### 1.2 The case in 02

```ink
=== customer(who, budget, -> when_done) ===
...
- (talk)
{ TURNS_SINCE(-> customer.talk) > 2:
    {who} was starting to lose patience.
}
+   [Wait]
    ...
    -> talk
```

Every `-> talk` visits the gather again, so the test always reads `0 > 2` and the line never
prints. What the author meant is `TURNS_SINCE(-> customer) > 2`: the knot is entered once per
customer and `-> talk` doesn't re-enter it, so that value grows by one per pick. kreate's 02
writes the intent with `greet.ago > 2`, reading the arrival card that starts each customer, and
marks the difference with a `// NOTE:`.

### 1.3 The broader question

1. Which time measures do writers need? "Has X happened", "the first time", "for the third
   time", "how many picks since X", "how long have we been in this place", "did the reader just
   do X".
2. What exactly are their values during play: is the play in progress counted, is it 0 or 1,
   what is "never"?
3. How do they read in a condition a writer writes or reviews?
4. How faithful must kreate be to ink? A converter needs an exact equivalent for every ink
   measure; the hand-written samples have a different job.

### 1.4 What cards.md has today

- A card's or option's name read as a value is its count, including the play in progress
  (`booth > 1` inside `booth`: every time after the first).
- `x.ago` is the picks since card or option `x` last played: 0 while it plays and until the next
  pick, -1 if it never played.
- `turns()` is the number of picks so far.
- An area keeps a visit number in its state (§8.1), but no script can read it.

Three gaps follow, besides the 02 trap:

- **No equivalent for knots.** ink's knot read count (`{harbour > 1: …}`) and
  `TURNS_SINCE(-> knot)` have no kreate form. A converter would have to invent a hidden arrival
  card per area. 02's `greet.ago` works only because 02 happens to have an arrival card.
- **The trap is silent.** `talk.ago` inside `talk` is accepted and is always 0, exactly as in
  ink. Nothing tells the writer.
- **Fallbacks diverge.** cards.md §8.3 takes a fallback "as if picked", and step 6 raises the
  pick number. ink doesn't raise the turn index for a fallback. No sample depends on it (01's
  fallback reads no turns), but `turns()` and every `ago` differ from ink after a fallback.

## 2. Options

Seven options, from keeping everything to removing `ago`. A, B, C and G change little and can
be combined; D, E and F are the bold ones and replace the model.

### A. Status quo

**Idea.** Keep cards.md as it is. Time is read off cards and options; to time a visit, read the
`ago` of the card that starts it.

```
card talk again
    | {if greet.ago > 2: {who} was starting to lose patience.}
...
    do look again ? Look out to {if look.ago == 0: sea again / sea}
...
    | A clerk sat behind the glass of the ticket booth{if booth > 1: , still}.
```

**Semantics.** As in §1.4; [a_status_quo.krt](examples/a_status_quo.krt).

**Goals fit.** Meets goals.md as it stands: `x.ago` is a path, a value read (§4.4), no new
sigil or keyword (§5.1).

**Writer view.** "`look.ago` is how many picks ago `look` last happened." Clear for options.
For an `again` card that comes up every step it is a trap: "picks since talk" is always 0, and
a writer has to know to look for some other card that started the scene.

**Pros.** Nothing to change. ink's numbers exactly, so `TURNS_SINCE(-> x)` maps to `x.ago` one
to one for cards and options.

**Cons.** No equivalent for knot counts and `TURNS_SINCE(-> knot)`. Timing a visit depends on an
arrival card existing. The 02 mistake is silent. The fallback divergence stays.

**Verdict.** Viable: its numbers are kept in the recommendation.

### B. Areas count too

**Idea.** An area counts itself like a card does. Its name read as a value is the number of
visits, including the current one; `area.ago` is the picks since its latest visit began. These
are ink's knot read count and `TURNS_SINCE(-> knot)`, which is what 02's author meant. Both
round-2 alternatives had this: F's `since #customer` and D's `turns since customer was
visited`.

```
card talk again
    | {if customer.ago > 2: {who} was starting to lose patience.}
...
card crate again
    if sold_out == 1: | 'Come back tomorrow,' I said.
```

**Semantics.** [b_area_counts.krt](examples/b_area_counts.krt).

- `customer` (read as a value) is the area's visit number. It starts at 1 for the first area
  and goes up with every `go` to it, a `go` to the current area included (§8.4).
- `customer.ago` is `turns()` minus the pick number at which the latest visit began: 0 during
  the step of the `go`, then one more per pick while the reader stays, and still growing after
  they leave ("since you last arrived", not "since you left"). -1 if never visited.
- State: one more pick number per area (256 areas at most). The visit number is already state.
- `then` doesn't start a visit, so it changes neither. ink's `-> talk` inside a knot doesn't
  re-enter the knot either.

**Goals fit.** `customer` as a value is a value read, `go customer` a move: the forms stay
apart (§4.4). No new keyword or sigil (§5.1); `ago` is already a member. An area read this way
is a count, not an area value, so "areas are places, not values" holds. The goals.md sentence
in *Decided questions → Namespaces* only names card and option counts, so it needs a wording
change (§6).

**Writer view.** "Every card, option and place counts itself." `customer.ago > 2` reads as
"more than two picks since we came to the customer", which is the question the writer asked.
`harbour == 1` is "the first time here".

**Pros.** The obvious spelling of "how long in this scene" is also the exact ink equivalent.
Fills the converter gap for knot counts. Removes the dependence on an arrival card. Small: one
rule, no new words.

**Cons.** One more thing a name can mean: an area name is now a count as well as a `go`
target and a scope (`customer.who`). §15.2 ("counts read like qualities") gets one more case.
"Since the latest visit began" must be learned; some writers will expect "since I left".

**Verdict.** Recommended.

### C. A card can't time itself

**Idea.** Make the 02 mistake a compile-time error. Reading `x.ago` where its value can't change
is rejected, with a message that teaches the fix.

```
card talk again
    // error: `talk.ago` is always 0 here: talk is the card playing now.
    //        To time how long something has gone on, read the `ago` of
    //        what started it, such as the area: `customer.ago`.
    | {if talk.ago > 2: {who} was starting to lose patience.}
```

**Semantics.** [c_self_timing_error.krt](examples/c_self_timing_error.krt). The rule is lexical:

- `x.ago` inside card `x` is an error, except in `x`'s own `needs` lines (worked out before it
  plays, so they see the previous play). In the card's rows and in its options' titles and
  `needs` it is always 0; in its options' rows it is always 1 (0 for a fallback under §4's
  fallback rule).
- `o.ago` inside the rows of option `o` is an error: always 0. In `o`'s title and `needs` it is
  allowed: that is 03's `look.ago == 0`.
- Counts are not affected: `booth > 1` inside `booth` is meaningful.
- A routine is outside every card, so `x.ago` in a routine is never flagged, even when it is
  only used from `x`.

**Goals fit.** A name-resolution check after parsing; the grammar and lookahead don't change
(§4). TigerStyle has no warnings, so it is an error, as the other placement errors of cards.md
§11.2 are.

**Writer view.** The mistake is caught on the line where it is made, with the fix in the
message. Nothing new to learn until the writer makes it.

**Pros.** Turns ink's silent bug into a teaching moment. Costs nothing at run time. Fits the
existing list of placement errors.

**Cons.** One more error rule to specify and test. Exact ink code that reads `TURNS_SINCE` of
its own container doesn't compile as written: a converter must fold it to the constant (§3.3).
Only the lexical case is caught; a side card or routine reading `talk.ago` during talk's step
still reads a silent 0.

**Verdict.** Recommended, with B.

### D. Time words (bold)

**Idea.** Writers say what they mean in fixed phrases instead of comparing numbers: `first`,
`seen x`, `just x`, `waited N picks`.

```
| A clerk sat behind the glass of the ticket booth{if not first: , still}.
    needs seen pier.gulls
| {if waited 3 picks: {who} was starting to lose patience.}
    do look again ? Look out to {if just look: sea again / sea}
```

**Semantics.** [d_time_words.krt](examples/d_time_words.krt). `first` is "this card or option
plays for the first time"; `seen x` is `x > 0`; `just x` is `x.ago == 0`; `waited N picks` is
"N or more picks since this visit began".

**Goals fit.** Bends §5.1 (fewest new keywords): five new reserved words, and goals §2.5
reserves keywords everywhere, so `first`, `seen` and `just` are lost as names. The grammar stays
LL(2). Each phrase needs its own production and lookahead entry.

**Writer view.** The best-reading conditions of all options, for the cases they cover. But 01's
`look < 4` ("fewer than four times") and `rail > 2` have no phrase, so the numbers come back
beside the words: two ways to say `seen x` (`seen x`, `x > 0`).

**Pros.** Reads like prose. "Never" disappears as a value: `just x` is no when `x` never played.

**Cons.** Grows the language for sugar. Doesn't cover arithmetic on time or an exact
`TURNS_SINCE` translation, so it can't replace the numbers. Words that read well in English
(`first`) are ambiguous in code (first of what: card, option, visit?).

**Verdict.** Rejected.

### E. No hidden clocks (bold)

**Idea.** Remove `x.ago`. Counts stay. A writer who wants to time something stamps the pick
number into a quality where it happens. This already works in cards.md: area qualities are
worked out at the start of every visit.

```
area customer(who = "", budget = 0, arrived = turns())
...
    | {if turns() - arrived > 2: {who} was starting to lose patience.}
...
looked_at = -1
    do look again ? Look out to {if looked_at == turns(): sea again / sea}
        looked_at = turns()
```

**Semantics.** [e_explicit_clocks.krt](examples/e_explicit_clocks.krt). Only `turns()` is
built in; every other clock is a quality the writer keeps.

**Goals fit.** Smallest language (§5.1): a member and a column of state go away. Zig's "no
hidden state" in spirit. Bends cards.md's own rule that a card holds no programs: subtraction
of pick numbers is arithmetic in a condition, and the stamp is bookkeeping a writer must not
forget.

**Writer view.** Explicit but technical. Two lines (stamp and test) where A needs one, and
"what pick number is it" is a programmer's question.

**Pros.** Nothing hidden, nothing to explain about 0 and -1. The area-quality stamp is a good
pattern to document even if `ago` stays.

**Cons.** Converter output is noisy: one quality, one effect line per visited container and one
formula per `TURNS_SINCE` target. Easy to stamp in the wrong place. 03's title needs a global
quality for a local question.

**Verdict.** Rejected as the model; the stamp is worth a line in the writer's guide.

### F. `ago` counts from the start of a run

**Idea.** Make the literal ink line mean what its author meant: for something that played at
every step in a row, `x.ago` counts from the first play of that unbroken run.

```
card talk again
    | {if talk.ago > 2: {who} was starting to lose patience.}
```

**Semantics.** [f_run_ago.krt](examples/f_run_ago.krt). A run is a sequence of steps in which `x`
played at every one; `x.ago` is the picks since the run began.

**Goals fit.** No syntax change. Bends nothing in goals.md, but it is a new hidden rule of the
runtime and adds state (a run start per card and option).

**Writer view.** Hard to explain ("since it started being shown without a break"), and it
changes options too: in 03, after looking twice in a row, `look.ago` is 1 at the next title,
so "Look out to sea again" turns back into "Look out to sea".

**Pros.** 02's literal translation works.

**Cons.** Breaks 03. Not ink's semantics, so the converter loses its one-to-one mapping. A
magic rule to rescue one mistake.

**Verdict.** Rejected.

### G. Never is an error, not -1

**Idea.** Drop the -1. Reading `x.ago` before `x` ever played is a run-time error, as an
optional read without `orelse` would be in Zig. "Did it ever happen" is asked with the count.

```
    do look again ? Look out to {if look > 0 and look.ago == 0: sea again / sea}
...
card gallery_echo again
    needs look > 0 and look.ago < 3
```

**Semantics.** [g_never_error.krt](examples/g_never_error.krt). `and` short-circuits (cards.md
§6.4), so the guard protects the read.

**Goals fit.** In line with cards.md's "no truthiness" (an error over a silent value) and
TigerStyle's asserts. No goals.md rule bent.

**Writer view.** Removes the one real trap of -1: "looked within the last three picks",
`look.ago < 3`, is wrongly yes before the first look, because -1 < 3. But 03's natural title
line, as written today, would stop the story on the reader's first visit to the gallery.

**Pros.** No sentinel number; the trap of `<` with -1 can't happen.

**Cons.** Punishes the common, correct `x.ago == 0` (03), which -1 already gets right. Every
converted `TURNS_SINCE` needs a guard or a formula. Errors in play-testing are harder on
writers than a documented value.

**Verdict.** Rejected. A third choice, "never compares greater than any number", fixes `<` and
`>` at once but needs a value that isn't a whole number, so it fails §6.3's types; also rejected.

## 3. Interactions

### 3.1 "Now counts"

Counts and `ago` share one rule: **the play in progress counts**. A card is at 1 the first time
it shows (`booth == 1`: the first time; `booth == 3`: the third), and its `ago` is 0 while it
shows. This is ink's rule for both, and it gives writers one sentence for both. Option B
extends it to areas: `harbour == 1` on the first visit, `harbour.ago == 0` in the step of the
arrival.

### 3.2 What counts as time

Only the reader's picks move time. Passage cards, `then`, `go` and side cards play inside one
step and share its pick number, as ink's content between two choices shares a turn index. Two
places in cards.md need pinning so this holds:

- **Fallbacks.** ink doesn't count an invisible default choice as a turn. cards.md does. The
  writer's word is "pick", and a fallback is "taken by itself", not picked, so ink's rule is
  also the one that reads right. Proposed: a fallback raises its own count and sets its last
  pick, but not the pick number.
- **Host `go`.** ink's `ChoosePathString` is a turn. kreate's host `go(area)` is a hub or a
  debugging aid, not a reader pick; proposed: not a pick, listed in §16 as a difference. This
  is the host API, not script translation, so the converter is unaffected.

`turns()` is a whole number, and so is every `ago`, so the pick number needs a limit
(TigerStyle: a limit on everything). Proposed: 2^31 - 1 picks per story.

### 3.3 How faithful to ink

Two different jobs, two different answers:

- **A converter must be exact.** For every ink story in the supported feature set, the kreate
  output must print the same lines for the same picks. This needs a mapping for every measure,
  not identical primitives. With A + B + C and the fallback rule, the mapping is a table:

  | ink | kreate, exactly |
  |---|---|
  | `TURNS()` | `turns()` |
  | read count of a knot | the area's count (B) |
  | read count of a stitch or gather | the card's count |
  | read count of a labelled choice | the option's count |
  | `TURNS_SINCE(-> knot)` | `area.ago` (B) |
  | `TURNS_SINCE(-> stitch / gather / choice)` | `card.ago`, `option.ago` |
  | `TURNS_SINCE(-> x)` inside `x` | the constant (0, or 1 in a choice body after the pick), with a `// NOTE:` (C) |
  | -1 for never | -1 for never |
  | fallback choice, no turn | fallback, no pick |

  Without B, the knot rows have no target. Without the fallback rule, every `ago` after a
  fallback is off by one. Exactness of the converter also depends on cards matching ink's
  containers one to one, which is a flow question outside this note: an ink divert into a
  stitch of another knot counts the knot as entered, and kreate can't `then` into another area.

- **Samples are not converter output.** They judge the design by showing how a writer would
  write each story. Where ink's code contradicts its evident intent, a sample writes the intent
  and marks it with a `// NOTE:` that names the exact translation. 02 is the only such case for
  time.

### 3.4 Never and -1

Keeping -1 (A's numbers) has one trap: `x.ago < n` and `x.ago <= n` are yes before `x` ever
played. `== 0`, `> n` and `>= n` read correctly. The guide teaches "to ask whether something
happened at all, use its count", and the trap needs `x > 0 and` in front. G removes the trap
but breaks the `== 0` case writers use most. The -1 stays; this is the least certain call of
this note.

### 3.5 Other notes in round 3

- *Counts read like qualities* (§15.2): B adds areas to the names that are counts. If round 3
  marks counts in the syntax, areas get the same mark.
- *Simulations say `again` everywhere* (§15.4): unaffected. An area-level `again` would only
  change which cards are used up, not how they count.
- *Side cards*: a side card plays at step 4 with the step's pick number, so its `ago` is 0 for
  the rest of the step. C doesn't flag reads of other cards, so a side card reading `talk.ago`
  is still a silent 0; its options read 1 after a pick.

## 4. Recommendation

**B + C, with A's numbers and the fallback pinned to ink.**

1. Keep counts and `x.ago` as they are for cards and options: the play in progress counts;
   `ago` is 0 until the next pick and -1 if never. These are ink's values, so the converter maps
   them one to one.
2. **B.** Areas count too: `harbour` is the visit count, `customer.ago` the picks since the
   latest visit began. It is the writer's spelling of "how long in this scene" and ink's
   `TURNS_SINCE(-> knot)`, so 02 becomes `customer.ago > 2`, which is both the intent and the
   exact translation of the ink its author meant.
3. **C.** `x.ago` read where it can't change is a compile-time error with a message that names
   the fix. ink's mistake becomes impossible to make silently.
4. A fallback is not a pick, as in ink. A host `go` is not a pick. Picks per story are limited
   to 2^31 - 1.
5. Fidelity: the converter is exact by the table in §3.3; samples write intent with a `NOTE`.

The writer's model is three sentences: *every card, option and place counts itself, and this
time counts; `x.ago` is how many picks ago `x` last happened, 0 meaning this turn; if something
never happened its `ago` is -1, so ask with its count.*

Rejected: D (more keywords for sugar that can't replace the numbers), E (writers keep their own
clocks; worth documenting as a pattern), F (magic, breaks 03), G (breaks 03's correct `== 0`).

## 5. Proposed changes to cards.md

Exact replacements. Section numbers are cards.md's.

**§3.2, table.** Replace the rows

```
| `name`, `a.b` | a value: a quality, a fixed value, a formula without inputs, or the count of a card or option | `coins`, `customer.who`, `pier.gulls` |
| `x.ago` | picks since card or option `x` last played | `look.ago`, `customer.greet.ago` |
```

with

```
| `name`, `a.b` | a value: a quality, a fixed value, a formula without inputs, or the count of a card, option or area | `coins`, `customer.who`, `pier.gulls`, `harbour` |
| `x.ago` | picks since card or option `x` last played, or since area `x`'s latest visit began | `look.ago`, `customer.ago` |
```

**§3.3, second bullet.** Replace "`x.ago` steps into a card or option." with "`x.ago` steps into
a card, option or area."

**§6.5.** Replace the section body with:

```
Every card, option and area counts itself. The play in progress counts: a card is at 1 the
first time it shows, and its `ago` is 0 while it shows.

| Read | Card | Option | Area |
|---|---|---|---|
| `x` | times played | times picked | visits |
| `x.ago` | picks since it last played | picks since it was last picked | picks since its latest visit began |

- Counts include the play, pick or visit in progress. `booth == 1` is the first time, `booth ==
  3` the third, `booth > 1` every time after the first.
- `x.ago` is 0 from the moment `x` plays, is picked or is visited, until the next pick. It is -1
  if `x` never did; to ask whether something happened at all, use its count (`look > 0`), since
  `look.ago < 3` is yes before the first look.
- Only picks move time. Passage cards, side cards, `then`, `go` and fallbacks don't (§8.3).
- To time how long something has been going on, read the `ago` of what started it, usually the
  area: `customer.ago > 2` is "more than two picks since this customer arrived".
- `x.ago` inside card `x`, other than in its `needs` lines, and `x.ago` inside the rows of
  option `x`, are errors (§11.2): there the value never changes.
- Counts and `ago` are read-only.
```

**§8.1, second bullet.** Replace "the current area and, per area, its visit number;" with "the
current area and, per area, its visit number and the pick number at which its latest visit
began;".

**§8.3, step 5, second sub-bullet.** Replace "Otherwise, if a fallback was collected, take the
first one as if picked." with "Otherwise, if a fallback was collected, take the first one. It
runs as in step 6, but it is not a pick: the pick number stays, as ink's fallback choice leaves
`TURNS()` alone."

**§8.3, step 6.** Replace "The pick number goes up by one." with "The pick number goes up by one,
except for a fallback (step 5)."

**§8.4, `go` list, item 2.** Replace "`A` becomes the current area, and its visit number goes up
by one;" with "`A` becomes the current area, its visit number goes up by one, and its visit
starts at the current pick number;".

**§10, State by path.** Replace "read counts and `ago` (`pier.gulls`, `look.ago`)" with "read
counts and `ago` (`pier.gulls`, `look.ago`, `harbour`, `customer.ago`)", and "it starts a visit
like a `go` row." with "it starts a visit like a `go` row and is not a pick (ink's
`ChoosePathString` is a turn)."

**§11.1, table.** Add the row `| Picks per story | 2^31 - 1 |` after "Cards played per step".

**§11.2, Placement.** Add the bullet "`x.ago` inside card `x`, other than in its `needs` lines, or
inside the rows of option `x`: its value is fixed there (§6.5);" after the `needs` bullet.

**§15.6.** Replace the body with:

```
ink's 02 tests `TURNS_SINCE(-> customer.talk) > 2`, which is 0 while `talk` plays, so ink never
prints the patience line. The literal translation, `talk.ago > 2`, is an error here (§6.5): a
card can't time itself. 02 writes the intent, `customer.ago > 2`, which is also the exact
translation of the line its author meant, `TURNS_SINCE(-> customer) > 2`. A `// NOTE:` marks
it. A converter emits ink's value there, the constant 0, and keeps a note.
```

Once confirmed, it moves to §14 as a decision.

**§16, table.** Replace

```
| Labels, read counts | Named options and cards, read as values: `pier.gulls > 0` |
| `TURNS_SINCE(-> x)` | `x.ago` |
```

with

```
| Read counts | Knots are areas, stitches and gathers cards, labelled choices named options; each read as a value is its count: `harbour > 1`, `pier.gulls > 0` |
| `TURNS_SINCE(-> x)` | `x.ago` of the area, card or option `x` became, with -1 for never; inside `x` itself, the fixed value it has there (0, or 1 in a choice's body) |
```

and replace the row "| Fallback choice `* ->` | An option without a title |" with "| Fallback
choice `* ->` | An option without a title; like ink's, it is not a pick and leaves `turns()`
alone |".

**§17, What the story remembers.** Replace the paragraph from "Every card and every named option
also counts itself" to "`look` last happened." with:

```
Every card, every named option and every place also counts itself, and this time counts:

- `booth` is how often the booth card has been shown. `booth == 1` is the first time,
  `booth == 3` the third, `booth > 1` every time after the first.
- `pier.gulls` is how often the reader picked "Watch the gulls" at the pier; `pier.gulls > 0`
  means they did.
- `harbour` is how often the reader has come to the harbour.
- `look.ago` is how many picks ago `look` last happened: 0 means just now, in this turn.
  `customer.ago` is how many picks ago the reader arrived at the customer. If something never
  happened, its `ago` is -1, so ask with its count first: `look > 0`.
```

**Sample [02_market_days.kr](../../e-cards/02_market_days.kr), card `talk`.** Replace the
`// NOTE:` and the line under it with:

```
    // NOTE: ink tested TURNS_SINCE(-> customer.talk) > 2, which is 0 while
    // talk plays, so ink never printed this line; `talk.ago` is an error
    // here. The test is the intent, ink's TURNS_SINCE(-> customer): more
    // than two picks since this customer arrived.
    | {if customer.ago > 2: {who} was starting to lose patience.}
```

## 6. Proposed goals.md changes

One sentence, in *Decided questions → Namespaces*. It needs the maintainer's confirmation.

Replace

> A card or option name read as a value is its play count, and `x.ago` the picks since it last
> played.

with

> A card, option or area name read as a value is its count (plays, picks or visits), and
> `x.ago` the picks since it last played, or since the area's latest visit began.

Why: B makes an area's name a count, which the current sentence excludes by naming only cards
and options. C and the fallback rule need no goals change.
