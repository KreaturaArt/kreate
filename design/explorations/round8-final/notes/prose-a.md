# prose-a: 01_last_ferry and 02_market_days in the final design

Files: [01_last_ferry.krt](../samples/01_last_ferry.krt) (215 lines, 101 without blanks and
comments; Screenplay+ 204 and 102), [02_market_days.krt](../samples/02_market_days.krt)
(319 lines, 172; Screenplay+ 303 and 174). Started from `round3-drafts/screenplay-plus/`,
checked against `design/01_last_ferry.ink` and `design/02_market_days.ink`. Checked by reading
only: no parser exists. I walked 01's two main paths (with and without the pier) by hand
against the ink; the counts and texts match.

## Mechanical changes

- `x.times` → `@times(x)`; `customer.ago` → `@picks_since(customer)` (Q12).
- `{shuffle: …}`, `{cycle: …}`, `{stopping: …}`, `{once: …}` → `{@shuffle: …}` and so on;
  rows `stopping:`, `cycle:`, `shuffle:`, `once:` → `@stopping:` and so on (Q11).
- `{plural n: a / b}` → `{@plural(n): a / b}` (Q9, three places).
- `day mod 2` → `@mod(day, 2)` (A7; same result, `day` is never negative).
- `fixed DAYS`, `fixed START_COINS` → `formula DAYS = 3`, `formula START_COINS = 20`.
- `fixed PEPPER = 1`, `fixed SAFFRON = 2` → `kind Spice: .pepper, .saffron` (A7: an
  enumeration is a kind). `base_price` loses ink's `else: 1`, which no item can reach now.
- `area next_customer shuffle` → `area next_customer @shuffle`.
- 01's `ask return_ticket` plus `card return_ticket followup` → `ask … end ask` inside the
  ticket option (A3). The glued "She raised an eyebrow, \" now sits 4 lines above the line it
  joins, not 22; the `followup` card and its comment are gone.
- Header comments: "How it runs" rewritten for visits, `again`/`once` and `ask`.

## Real changes: how often options and cards show

Every option checked against ink's `*` (once in the story) and `+` (sticky). Under Q1 an
option without a word shows once per visit, so a `*` option needs `once` when its card can be
drawn in a later visit before or after it is picked.

| Sample | Option or card | ink | Screenplay+ | Final | Why |
|---|---|---|---|---|---|
| 01 | `wander` Walk along the pier | `*` | none | `once` | the harbour is visited again after the pier |
| 01 | Stand at the rail | `*` | none | `once` | "Go back up" starts a new boarding visit |
| 01 | Go back up (cabin) | `*` | none | `once` | a second trip below offers only "Sit down" in ink |
| 01 | Go below | `+` | `again` | none | it leaves; each return is a new visit |
| 01 | Knock, gulls question, all clerk options, pier options, Sit down, Watch the island, docking | `*` | none | none | a pick leaves for good (Knock, Sit down, Watch, docking) or no later visit can show it again (pier and clerk have one visit; the gulls question shows only in the harbour's last) |
| 01 | Listen to the sea | `+` | `again` | `again` | repeats within one visit |
| 01 | `card booth`, `card counter` | gather text reprinted | reprinted (shape rule) | `again` | keep the reprint after each pick |
| 02 | Show the saffron, `haggled`, Wave on | `*` | none | `once` | each customer is a new visit |
| 02 | Sell | `+` | `again` | none | every pick leaves the area |
| 02 | Wait | `+` | `again` | `again` | repeats within one visit |
| 02 | `card talk` | gather passed each pick | reprinted (shape rule) | `again` | see below |

Totals: 01 gains 3 `once` and 2 card `again`, loses 1 option `again`; 02 gains 3 `once` and 1
card `again`, loses 1 option `again`. `dusk`, `gangway`, `start` keep `once`; the other passages
need no word.

**`card talk again` is required, not cosmetic.** Its text holds
`{if @picks_since(customer) > 2: … lose patience.}`. Without `again` the text shows once per
visit, at the first step, when no pick has happened yet, so the line could never print.

**`once` on Show the saffron and Wave on keeps ink's latent bug** (round 6: only the first
customer is offered them). Dropping the word would fix it, but the brief keeps the starting
version's behaviour. `haggled` keeps `once` too, so the good ending's haggle line stays dead.

## Behaviour changes

1. **02, `area next_customer @shuffle`** (A9: least recently played, ties at random). The
   first three customers are a random order of Ned, Pip and Lady Ash; the next three repeat
   that order. ink rolled `RANDOM(1, 3)` and Screenplay+ drew at random on each visit, so a
   customer could come twice in a row; now each comes exactly twice in 6 customers.
2. **02, `greet`'s `@shuffle:` row** (A9): after the first three greetings the order repeats;
   ink reshuffles each round. 01's `{@shuffle: …}` in `dusk` plays once, so nothing shows.
3. Nothing else visible: the `once` words and card `again` keep ink's and Screenplay+'s
   behaviour.

## Design gaps

1. **§4.2, a card's word and its options.** Does `again` on a card also cover its options,
   and may a card with options say `again` (Screenplay+ made that an error)? Chose: the card's
   word covers only the card's own rows; each option keeps its own word; `again` on a card
   with options is allowed (the grammar admits it). Used on booth, counter, talk.
2. **§4.2, what "text" is.** A card of rows without `|` lines (`start once` with
   `@seed_random(42)`; next_customer's cards, a `go` each). Chose: all of a card's own rows are
   its "text": they run once per visit, and the card has something to show until they ran.
3. **§4.2 and Q12, what `@times(card)` counts** when a card is drawn again in the same visit
   only for its options (01's `look` and `rail`, no text, no word). Chose: every draw is a
   play and counts, as in cards.md §8.4 and ink's gather. The other reading breaks 01: `look`
   would count 1 per visit, so after the gulls "Listen to the sea" (`again`) never runs out,
   the fallback is never taken and the player can't leave the pier; and "Watch the island"
   (`@times(rail) > 1`) would need a trip below.
4. **Q12, `@picks_since(area)`.** DESIGN renames `.ago` but doesn't restate Screenplay+ §1.8:
   for an area it counts picks since the area's latest visit began. Assumed kept, and with it
   the error for a card timing itself (`@picks_since(talk)` inside `talk`, kept as a note).
5. **§4.5, `again` cards and running out.** A card `again` always has something to show, so
   its area never runs out. Harmless here (booth, counter, talk always leave by `go` or
   `finish`), but the dock's "can end by running out" mark should skip such areas.
6. **Where a story without `on` lines starts.** DESIGN only describes events. Chose: the
   host's `start(path)` (round 5 §2.1); a stand-alone reader starts the first area written
   (cards.md §8.3). Both samples say so in the header.
7. **`@once` (Q11).** DESIGN lists it but not its meaning. Assumed Screenplay+ §1.11:
   `{@once: a / b}` prints `a`, then `b`, then nothing; an `@once:` row with one choice plays
   once in the story, not once per visit (variation counters are per site, story-wide).
8. **Glue across `end ask`.** Not stated; assumed cards.md §9.2 ("glue works across rows,
   routines, moves and cards") covers it: "She raised an eyebrow, \" joins "slid a paper
   ticket…" after `end ask`.
9. **`formula` constants as starting values.** `quality coins = START_COINS`: with `fixed` gone
   the "computable at start" check went too (round 6 P3). Assumed a formula without inputs may
   give a quality its starting value, worked out at story start.
10. **`area x @shuffle` (§4.8).** "The playable choice played least recently" is written for
    barks and variations; assumed for a plain area the choice is a card, and that
    `@seed_random` also drives the ties.

## Where the final design reads worse

- **`once` needs the visit graph.** Whether a `*` option needs `once` depends on whether its
  card can come back in a later visit (wander, Stand at the rail, Go back up; the three in
  02). That is a fact about other areas' `go` lines, not the option. A missed `once` shows no
  error: the option just comes back. Screenplay+ needed no word on any of them.
- **Menu text once per visit.** ink's gather reprints its text; here that takes `again` on the
  card, and in `talk` a forgotten `again` silently kills a conditional line. Screenplay+'s
  shape rule did this with no word (though it had its own hidden rule).
- **`@shuffle` on an area is no longer a roll.** A9 makes the customer order a cycle after the
  first three. A true roll needs a different shape (an item from `@random_item` and a budget
  formula), which the sample didn't need before.
- **Small:** `formula DAYS = 3` reads heavier than `fixed DAYS = 3`;
  `@times(boarding.rail) > 2` is longer than `boarding.rail.times > 2`.

Better: the nested weave reads in place with its glue next to it; `kind Spice` makes the
spices names, not numbers; `again` is gone from Go below and Sell, where it only copied ink.
