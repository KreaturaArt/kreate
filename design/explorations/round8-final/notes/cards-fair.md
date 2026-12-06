# cards-fair: 04_lantern_fair in the card design (cards.md as it stands)

Output: [cards/04_lantern_fair.krt](../cards/04_lantern_fair.krt), from
`design/04_lantern_fair.ink`, in the style of `explorations/e-cards/*.kr`. I checked it by
reading only, since no parser exists. I walked `04_lantern_fair.actions` by hand against the
ink harness's transcript of the same actions (ink v1.2.1).

Size: 550 lines (the ink has 384): 322 code and text lines, 122 comment lines, 106 blank.
Code lines stay within 100 columns. Only text lines are longer, as in the e-cards samples.

## Differences from the ink

### Mechanical

- Knots → areas; each event knot keeps its name, so the host's go(area) uses ink's paths.
- `VAR x = true` → `x = yes`; `LIST` → `kind`; `x ? y` → `has`, `not (x ? y)` → `lacks`;
  `++`, `-=` → effect rows; `{c: a|b}` → `{if c: a / b}`; `{~a|b}` → `{shuffle: a / b}`;
  `<>` → a final `\`; `-> DONE` → `finish`; `+` → `do again`, `*` → `do`, `+ ->` → `do`.
- `EXTERNAL give_item(item)` → `host routine give_item(goods)`: `item` is a built-in.
- Greetings by visit count → `stopping:` rows (Coll, Fenn).
- `[/em]` inside an inline choice → `[\/em]` (haggle line, Tam's sulky bark).

### Structure (same output)

- **Routers.** `talk_fenn`, `talk_ada` and `enter_gate` are piles with a `standoff` card on
  top (`needs quarrel_ready`). Ada's conversation moved to `ada_gate`: a standoff card in it
  would be drawn after every pick and could start the quarrel mid-conversation.
- **The stall is three areas** (S18): `talk_fenn` routes, `fenn_stall(haggles, asked_tonight)`
  is the visit (intro, greeting), `fenn_menu` is the menu. The menu needs an area with nothing
  to reset so the host can go() back to it after a bark or the fireworks (S15).
- **Per-visit state** (S1, S9): ink's two `_this_visit` globals and their reset rows are
  `fenn_stall`'s qualities. The board reads `fenn_stall.haggles` from outside the visit.
- **Brother** (S3): three follow-up cards (`brother`, `wave`, `anyway`) linked by `then`.
- **Shared question** (S4): ink's tunnel `lights_question(who)` holds options, which a routine
  can't, so it is `area lights(who, back_to_stall)`: an `arrival` question card, then a `back`
  card the pile brings, which goes to `fenn_menu` or finishes.
- **Quarrel gather** (S7): the next card of the pile (`coll_interrupts`), no `then`.
- **Load:** a first area `waiting` that only finishes, since the story starts in the first
  area written (ink: `-> DONE` at the top).
- **Glue** (S17): `| You paid … coins\` then `, your last.` or `{" "}and kept {coins}.`
- Tam's `reaction` card got a titleless `do` + `finish` (ink's `- - -> DONE`).

### Walking the actions

Every printed line, tag and offered option matches the transcript, with these differences:

1. `# available:` prints `yes`/`no`, not `true`/`false` (§9.4): 11 menus.
2. Bark at line 25 and fireworks at line 138: no flows, so the host notes the current area
   (`fenn_menu`), go()es to `near_tam` / `fireworks`, steps to `finish`, then go()es back to
   `fenn_menu`. The menu card is drawn again; it prints nothing, so the player sees the same
   menu. Its count goes up; nothing reads it.
3. `save` / `load_fresh` at line 30: §8.1 doesn't hold the shown card or offered options.
   After load the host steps, and the menu card is drawn again: same options, no text.
4. ink's empty `text: ""` results are no lines. Shuffled lines (barks, the fortune) follow
   cards' RNG, so they may differ from ink's.
5. Final state matches; ink's `haggles_this_visit` and `asked_tonight_this_visit` are
   `fenn_stall.haggles = 0` and `fenn_stall.asked_tonight = no`. `Goods` and `FairGoods` are
   kinds, not qualities, so they are gone from the globals.

Off this playthrough, behaviour changes:

- A bark or event while Ada's, Coll's, Tam's or Pip's menu waits: go() back is a new visit.
  Ada's arrival greeting replays; Coll's `stopping` greeting advances and prints. A follow-up
  card that was showing (Fenn's brother question) is lost; ink keeps its place.
- If the first gate walk starts the quarrel, ink never prints the gate text (its count is
  then 2); here `first_walk` still prints on the next walk.

## Design gaps (cards.md didn't say)

- **End of a run** (§5.4, §8.3, §10): `finish` "ends the story"; nothing says the host may
  go() after it. Chose: `finish` ends the run; the host starts the next with go().
- **Nothing at load** (§4.5, §8.3): the story always starts in the first area. Chose: a first
  area that only finishes.
- **go() while a menu waits** (§10 "between steps"): chose that a waiting menu is between
  steps and go() drops its options. Resuming a conversation is not in the design at all.
- **Save while a menu waits** (§8.1): the shown card isn't state. Chose: after load the host
  steps and the pile draws again. Safe only when the menu card prints nothing.
- **A continued line can't start with a space** (§2.2 drops the spaces after `|`, §9.2 keeps
  only spaces before `\`). S17 needs `coins, your last.` and `coins and kept 3.` from one
  head. Chose `{" "}`; that assumes §9.1's trim applies to the joined output line, not to the
  continuation. If it trims each part, the line prints `coinsand kept 3.`.
- **Marking a bark read-only** (S8): nothing can say a card changes no quality. Left as a
  comment.
- **Several levels** (§3.1): one file, no includes, area names story-wide. Kept ink's names;
  a real story would need level-prefixed areas (`fair_talk_pip`), and the host maps
  "talk to Pip" per level.
- **Tags on an option title**: indentation isn't stated (§4.7, §12.4 only order). Chose the
  option header's indent for `# available:`.

## Where cards reads worse than ink

- Fenn's stall: one knot in ink, three areas here, only so the host can come back.
- The brother question: ink shows three levels where they are asked; here a `then` graph
  over three follow-up cards (§15.3).
- The shared question: an 8-line tunnel in ink; here an area with two settings, an arrival
  card, a back card and `go lights(…)` written twice in Fenn's follow-ups.
- `{" "}and kept` and `[\/em]`: noise in text lines, aimed at writers.
- The buy option: a branch holds one row, so the purchase moves to a routine far from the
  menu. Both `if coins < lantern_price` rows of ink become `if` / `else: buy_lantern()`.
- Three standoff cards, one per router; ink's routing is three short `{ }` blocks.
- Better than ink: visit resets are free, and the board's price names its source.

## S1–S18 in cards.md

- S1 awkward: once and every time are `do` / `do again`; once per visit is `do again` plus a
  `needs` on a visit quality plus an effect; the exit is `do again ? Leave`.
- S2 clean: `stopping:` greeting in a visit area; the menu card has no text.
- S3 awkward: three follow-up cards and `then`s; the nesting isn't visible where it's asked.
- S4 workaround: routines can't hold options, so the question is an area with settings.
- S5 awkward: both endings are `finish`, which cards.md defines as the end of the story.
- S6 clean: router areas whose pile is the priority list; a formula reads `quarrel.argument`.
- S7 clean: the shared continuation is the next card of the pile.
- S8 workaround: the bark itself is clean; playing it while a menu waits means leaving and
  re-entering the area, and read-only can't be said.
- S9 clean: `fenn_stall.haggles` keeps the last visit's value, readable by path.
- S10 workaround: one file, globals; the host picks a per-level area for the same character.
- S11 clean: a prop is an area like any other.
- S12 clean: two kinds in one set; `lanterns_bought` vs `carrying lacks .lantern`.
- S13 awkward: one option, but its `else` needs a routine; the tag prints `yes`/`no`.
- S14 workaround: cues are line tags (clean); effects are host-parsed markup, and `[/em]` in
  an inline choice needs `\/`.
- S15 workaround: the host leaves and comes back; lossless only for a text-free menu area.
- S16 clean: titleless `do` fallback; an event with nothing to say is a card with `finish`.
- S17 awkward: glue can't start the continuation with a space (`{" "}`); plurals are English
  `{if n == 1: …}`; cards.md has no translation support at all.
- S18 workaround: the stall is three areas (router, visit, menu).

Tally: 7 clean, 5 awkward, 6 workaround, 0 impossible.
