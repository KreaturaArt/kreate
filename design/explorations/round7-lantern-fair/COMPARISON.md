# Round 7: the lantern fair, Stage vs revised

Made on 2026-12-06 ([BRIEF](BRIEF.md)). Built by `build_report_round7.py` from
`takeaways.json` and the two `scores.json`; edit those, not this file.

The lantern fair (design/04_lantern_fair.ink) was written twice: in Screenplay+ Stage as it is today, and in Stage with the round-6 adopt list and recommended decisions. Two agents wrote one version each and scored the 18 weak spots. Checked by reading only; each version was walked by hand against the ink harness playthrough. Stage today: 6 clean, 6 awkward, 6 workaround. Revised: 14 clean, 2 awkward, 2 workaround. Neither has a spot it can't write. The round-6 changes did what they promised on S1, S3, S5, S7, S8, S9 and S12. Four spots stay weak in both, and they point to gaps round 6 did not cover: a question asked from two places, a character answering differently per level, an option shown but refused, and an event arriving mid-conversation.

## Numbers

| What | Stage | Revised |
|---|---|---|
| Code lines (both files, no blanks or comments) | 282 | 256 |
| Code lines with no text | 180 | 147 |
| `finish` | 17 | 3 |
| `again` / `once` | 12 / 3 | 3 / 15 |
| `followup` cards | 6 | 0 |
| Keywords used | 30 | 30 |
| Differences from the ink | 10 | 8 |
| Clean / awkward / workaround | 6 / 6 / 6 | 14 / 2 / 2 |

## The 18 spots

| Spot | What | Stage | Revised | Revised note |
|---|---|---|---|---|
| S1 | three option lifetimes in one menu: once in the story, once per visit, every time, plus an exit that must never vanish (review D1) | awkward | clean | Three lifetimes are three words (again, none, once) and the exit needs no word. D1 (b) does what it promised here. |
| S2 | a menu loop that doesn't repeat the greeting, and a second-visit greeting (D1) | clean | clean | The greeting is a passage above the menu card; the menu card has no text, so nothing repeats. |
| S3 | a question nested three deep where it is asked, with gathers (A3) | awkward | clean | Reads in the order it plays. The cost is depth: rows of the third level sit at 24 columns. |
| S4 | one question asked from two places, by two characters (A3's cost) | workaround | workaround | Written twice with four guard lines; two copies to keep in step. Worse than a named question. |
| S5 | conversations that just end, next to one cut short (A2, D5) | awkward | clean | Conversations that end need no line; finish marks only the cut-short ones. Which kind of menu loops is a rule the line doesn't show. |
| S6 | the game picks a conversation: priority lists, a standoff that steps aside once played, one conversation answering three different events (A4, D3) | clean | clean | Three events, one conversation, priority readable as 'or'. Stepping aside is still the dry-run rule. |
| S7 | an argument between two characters while the player watches, a third interrupts, one shared continuation after the pick | workaround | clean | The screenplay form at its best: who speaks, how, and one continuation after the pick, in one card. |
| S8 | barks: shuffled, chosen by state, never changing state, played while a conversation waits (A1, A9) | awkward | clean | A1 puts the bark rule on the area, A9 stops back-to-back repeats; state picks the card. |
| S9 | a per-visit count read outside the visit: the board shows a price that depends on haggling at the stall (A6) | clean | clean | With A6 the board shows the last stall visit's price, as the ink does; under round 5's rule it would show 3. |
| S10 | cross-level characters and state: Pip from the harbour, Wren from the market, story-wide coins; Pip answers differently here than at the harbour | workaround | workaround | Works here only because the stand-ins have no other answer. Merged with round 5, Wren's stall would always answer first. |
| S11 | props: a gate and a notice board that never speak but answer events (D4) | clean | clean | Unchanged from Stage (D4). 'actor board' reads like a person. |
| S12 | items: the fair adds its own item kind; "bought a lantern" is not "has a lantern" (A10, writer Q4) | workaround | clean | A10's naming makes bought-versus-carried read right; A5 lets the fair add its own item. |
| S13 | an option the player can see but not afford yet (A8) | workaround | awkward | The line is clean, but the setting greys every guard, and Fenn's 'You're short' reply is lost. |
| S14 | cues on spoken lines, and text effects inside a line: a pause, emphasis (D2, D8) | workaround | clean | Clean as written, but D8 is a proposal, not an adopted rule. |
| S15 | a game event of this level only, which can arrive mid-conversation (D6) | awkward | awkward | Works, but 'bark' now names narration, and A1 forces the flag to become a history read. |
| S16 | a fallback when nothing is left to ask, and an event with nothing to say (A2, D5) | clean | clean | The fallback reads as in ink; the empty gate walk is quiet by D5. |
| S17 | translation: plurals, a sentence built from parts (glue) | awkward | clean | Whole sentences instead of glued parts: one unit each for translators. Same in Stage. |
| S18 | a place that is also a conversation: the stall (D7) | clean | clean | The area model fits a stall that is a place and a talk; only the word 'area' still says place (D7). |

## What the rewrites showed

- D1 (b) did not reduce typing here: the fair is ink-like, so `once` replaced `again` (15 against 3). It still removed the failure mode: no exit can vanish, and the per-visit option needs no guard.
- A2 with A3 did the most visible work: `finish` from 17 to 3, and a conversation reads top to bottom with its nested question in place.
- A6 fixed a silent bug: under Stage's rule the board shows 3 coins, because `haggle.this_visit` reads 0 outside the stall. Stage's writer avoided it only by using an area quality instead of the obvious idiom.
- S17 is the same text in both versions (whole sentences, no glue); the verdicts differ by grader, not by design.
- The ink sample had a bug that both rewrites caught: Fenn's copy of the lantern question said 'Coll' once Coll had been visited. Fixed in the ink with a speaker parameter; the playthrough output is unchanged.

## Gaps round 6 did not cover

### N1. A question asked from two places (S4)

Stage's `ask` names only a follow-up card of its own area, and a spoken line's speaker is fixed. The revised rules remove named follow-ups entirely (A3). Both versions write the question twice, with cross guards so the copies share 'once in the story'; translators get the lines twice.

- (a) Keep A3's in-place `ask … end ask` and also allow `ask NAME` for a question card at folder scope; the speaker of a reused line can be the actor whose `on` line started the run.
- (b) Let `ask … end ask` live in a routine, so one question is called from two places (revised's open question).
- (c) Accept the copy: shared questions are rare.

**Recommended: (a).** In-place stays the common case, which A3 was about; reuse is opt-in and named. It needs a way to say 'whoever is talking': a built-in speaker, which is itself a decision.

### N2. A character answering differently per level (S10)

Every actor has one `on talk` line in the whole story, in its own block. Pip lives at the root or in the harbour, so the fair's answer for Pip sits outside the fair, and both versions need a `level` quality the game sets on every scene change. Merged with round 5, Wren's market stall would always answer first.

- (a) A level folder may hold `on talk(pip): pip_chat` for a character declared elsewhere; it answers only while that level's scene is loaded, before the character's own line.
- (b) A built-in `@level` (the folder of the loaded scene) that `needs` lines can test.
- (c) Keep the game-set quality.

**Recommended: (a).** The fair's behaviour then lives in the fair. It reverses the locality lens's 'a folder `on` naming a character is an error', for a reason that lens didn't have: travelling characters.

### N3. An option shown but refused (S13)

Stage hides any option whose `needs` fail; showing it means an `# available:` tag the game must know plus an `if` refusal, and the purchase leaves the card for a routine. A8's project-wide grey setting greys every guard (options the ink hides show up greyed) and a greyed option can't answer 'You're short, love'.

- (a) Keep A8 project-wide; write a refusal as an `if` row in the option, as Stage does.
- (b) A per-option form: `needs` hides, a second guard word greys and lets the option answer the pick.
- (c) Grey by default, hide with a word.

**Recommended: (b).** Hide and grey answer different writer questions ('is this possible here?' against 'can you afford it?'); one setting for both lost a line in the first level that used it. Costs one keyword.

### N4. An event arriving mid-conversation (S15)

A non-bark event during a run is dropped as busy, so the fireworks must be a bark. Under A1 a bark may not set state, so 'fireworks seen' becomes a read of the bark area's history, and 'bark' now names narration.

- (a) Keep it: a level event that must play at once is a bark; state comes from its history (what revised did).
- (b) Queue non-bark events until the run ends.
- (c) A third kind of area that plays while a run waits and may set state; the waiting menu is checked again after it.

**Recommended: (a) plus (b).** Revised's solution works and adds nothing; queuing covers events that can wait. (c) brings back the stale-menu risk A1 removed.

## Details the revised rewrite had to invent

| Detail | Adopt? |
|---|---|
| Options inside an `ask` belong to the area (`fenn_stall.promised_wave`). | yes |
| An `ask` with nothing available and no fallback is skipped; play goes on after `end ask`. | yes |
| A greyed option can't be picked and counts as absent for fallbacks. | decide with N3 |
| An event without an actor is answered by one folder-scope `on` line with no key. | yes |
| The host sends a level's own event by its path (`fair.fireworks`). | yes |
| Other cards may read a bark's history; a character may bark while it speaks in the waiting run. | yes |
| Pattern: a card whose only choice is an `ask` plays once per visit; a card with options keeps its menu until `finish`. | yes, as a guide example |

## Open questions

- Where does a character of several levels live: the root (Screenplay+) or its first level's folder (round 5's harbour/pip.krt)? N2 (a) makes this matter less.
- May a level add items to the kind `use` carries? Revised says yes (A5: `use` takes any item); Stage forces one root kind.
- May a bound host routine set a quality (`carrying`) during the step, before the next row reads it?
- How does the plugin show a bark with no speaker (the fireworks narration)?
- Should options inside `ask … end ask` default to once in the story, as ink's nested choices do? It would save most of revised's 15 `once`, at the price of a second default.
- Do D8's inline effects reach translators as markup to keep, or as placeholders?

## Files

- [stage/NOTES.md](stage/NOTES.md), [stage/story/](stage/story/)
- [revised/NOTES.md](revised/NOTES.md) (starts with the revised rule sheet),
  [revised/story/](revised/story/)
