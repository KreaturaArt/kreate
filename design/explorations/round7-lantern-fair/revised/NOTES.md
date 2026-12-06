# Round 7, `revised/`: the lantern fair in Stage plus the round-6 changes

[story/story.krt](story/story.krt) (49 lines) and [story/fair/fair.krt](story/fair/fair.krt)
(326 lines; 147 code lines without text in both files). Checked by reading only: no parser
exists, and the actions file was walked by hand (below). Reference output: the ink harness run
of `04_lantern_fair.actions`.

## Rule sheet: the revised rules used

Stage (round5/DRAFT.md on Screenplay+) holds unless a line below changes it.

| Id | Rule | Grammar |
|---|---|---|
| A1 | An area marked `bark` plays one card per bark, also while a run waits. Its cards hold only text, tags, `if`/`also` and variation rows: no effects, uses, moves, options, `with` or `ask`. An `on` line names bark areas only, or none. | `area = "area" IDENT [ "bark" ] [ "shuffle" ] { quality } { card } "end" "area" .` |
| A2, D5 | A run with nothing left to draw ends, as at `finish`, and the debugger logs "run ended: nothing left in X". `finish` only cuts a run short. | unchanged: `move = "go" path [ settings ] \| "finish" .` |
| A3 | `ask … end ask` is a row of a card or an option. Its options are offered at once; after the picked option's rows, play goes on after `end ask` (the gather). A move inside ends everything. `followup` and `ask NAME` are gone. | `ask = "ask" option { option } "end" "ask" .` and `row = … \| ask .` |
| A4 | Every `on` line names its actor: in a character block the subject is that character; at folder scope the key names a prop. One line per key in the story. | `answer = "on" IDENT [ "(" key ")" ] ":" path { "or" path } .` |
| A5 | `talk`, `near`, `enter`, `use` are built in and not declared; `use` takes any item. | none |
| A6 | A visit is one stay in one area: it begins when an answered event, a bark, `start` or `go` enters the area, and ends when the run leaves it; a bark's visit is its one card. `x.this_visit` counts `x` in the latest visit of `x`'s own area. | unchanged |
| A7 | No `fixed`, `mod` or `@event_item()` (use `formula`, `@mod`). Not needed here. | removed |
| A8 | An option whose `needs` fail reaches the game with `available = false`; the project setting `kreate/unavailable_options` (hide or grey) decides. Used-up options are never sent. | none |
| A9 | `shuffle` (area, row, inline form) takes the playable choice played least recently, ties at random. | unchanged |
| A10 | Guide rule: name an option for what the player did (`bought_lantern`, `haggled`, `promised_wave`, `laughed`, `pinned_wish`). | none |
| D1 (b) | A card's text and each option show once per visit to their area; `once` makes either once in the story, `again` every time. An area draws the top card that still has something to show. | `card = "card" IDENT [ "once" \| "again" \| "side" ] …`, `option = ("do" \| "say") [ IDENT ] [ "once" \| "again" ] [ PROMPT ] …` |
| D2 | A cue is any name after the speaker. The link collects at most 16 per character; the dock lists them. | `character = "character" IDENT PROSE { TAG \| NOTE } [ "actor" STRING ] { quality \| answer } { card } "end" "character" .` |
| D3 | `or` between the areas of an `on` line: the first that would draw a card answers. | as A4 |
| D4 | Keep `actor` for props. | `actor = "actor" IDENT STRING .` |
| D6 | Keep `event` for a game's own events; `bark` leaves it. | `event = "event" IDENT [ "(" subject { "," subject } ")" ] .` |
| D7 | Keep `area`. | unchanged |
| D8 (proposal) | `{@pause(0.5)}` is an inline call of a host text effect that prints nothing; `{@em: text}` wraps one text choice in a host style. Translators see both in the unit. | `inline = "{" ( expr \| "if" expr ":" choices \| VARIATION ":" choices \| BUILTIN ":" choice ) "}"` |

## Details I had to choose

1. **Ask options belong to the area.** An option inside an `ask` is a member of its area like
   any option (`fenn_stall.promised_wave`, `tam_show.laughed`); names are unique per area.
2. **An empty ask is skipped.** With nothing available and no fallback, play goes on after
   `end ask`, as at ink's gather (Tam's Laugh and Clap after both were used).
3. **A greyed option can't be picked,** and doesn't count as offered: a fallback runs and
   "nothing left" holds as if it were absent. The game refuses the pick.
4. **An event without `actor`** (`event fireworks`) is answered by one folder-scope line with
   no key (`on fireworks:`). A4 speaks only of events with an actor.
5. **A level event's name for the host is its path:** `Kreate.send(&"fair.fireworks")`.
6. **A bark is read like any area:** others read its history (`needs fireworks_show`), and a
   character may bark while it speaks in the waiting run (Fenn in the fireworks).
7. **Project setting `grey`,** because S13 needs it. It applies to every option (see below).
8. **Pip and Wren** are declared minimally at the root, as Screenplay+ says for characters of
   several levels; `pip_tip_taken` and `sided_with_wren` are root qualities standing in for
   round 5's harbour and market state. Coins start at 8, as in the ink.
9. **Pattern, not rule:** a card whose only choice is an `ask` has no options of its own, so
   it plays once per visit and the run ends after the answer (Coll, Pip, Tam, the board). A
   card with options keeps its menu until `finish` (Fenn, Ada). Both follow from D1 (b), A2
   and A3.

## Differences from the ink

1. Fenn's "You're short, love. Haggle, or come back richer." is gone: the Buy option is greyed
   (A8) and a greyed option can't be picked. In the third visit the actions' `choose 0` is
   refused and the menu keeps waiting.
2. With `grey`, options the ink hides are shown greyed: Ada's "Ask if the gate is closing"
   before the fireworks (both talks), the board's "Pin a wish" without a lantern, Coll's "Ask
   why the lanterns are all white" on the second visit (asked at Fenn's). Off the walk the same
   holds for Tam's show when poor, a third haggle and Pip's two gifts.
3. The lantern question's speaker: the ink picks it with `{talk_coll: Coll|Fenn}`, which says
   "Coll" at Fenn's once Coll was ever visited (a bug). Each copy here speaks for its owner.
4. Tam's barks and the fireworks arrive as bark output, not as lines of the waiting run; the
   game shows them its own way (the ink used flows). Same text.
5. Random picks (Tam's barks, Coll's fortune) need not match the ink's seed. A9 never repeats
   a bark back to back; ink's `{~}` can.
6. A gate walk with nothing to say returns `unanswered` instead of an empty run.
7. The ink's flags are histories here: `lanterns_bought` is `fenn_stall.bought_lantern.times`,
   `haggles_this_visit` is `fenn_stall.haggled.this_visit`, `asked_tonight_this_visit` is the
   per-visit default, `promised_wave`, `laughed_at_tam`, `wish_pinned` and `fireworks_seen`
   are option and area histories. The save holds no copies of them.

## The actions file, walked by hand

Same as the ink output unless noted. (1) Gate: quarrel can't draw, `gate_walk.first`. (2) Fenn:
intro, "Take your time", menu Buy 3 / Haggle / Tonight / Brother / Leave. (3) Buy: "You paid 3
coins and kept 5." (4) Haggle: "Fine. 2 coins.", feud 1. (5) Tam barks (`calls`); the menu is
untouched. (6) Save and load: the menu is rebuilt from `counter`, same five. (7) Tonight; it
leaves the menu for this visit. (8) Brother, come tonight, wave, "…He'd like that", "Anyway.",
the lantern ask, white; menu Buy 2 / Haggle / Leave. (9) Leave, `finish`. (10) Fenn again:
"Back again?", Tonight is back, Haggle (feud 2), Buy ("paid 2, kept 3"), Leave. (11) Gate: the
quarrel draws; Watch, Coll, feud 0. (12) Ada: "Gate closes…", menu permit / *greyed* closing /
Leave (difference 2); permit (feud 1); Leave. (13) Pip: gives the lantern. (14) Ada: "Still
here?", "You bought a lantern. Where is it?", *greyed* closing / Leave. (15) Board: "LANTERNS, 2
COINS." (the last stall visit, A6), *greyed* Pin / Leave it. (16) Coll three times: fortune and
the promise line; then *greyed* white / where; then the fallback. (17) Tam: no repeat line, Pay,
Laugh, "It's a tragedy." (18) Tam barks from `sulky`. (19) Fenn: "Back again?", *greyed* Buy 3
/ Haggle / Tonight / Leave; the pick of Buy is refused (difference 1). (20) Fireworks bark: the
rocket, the wave, Fenn's line. (21) Leave. (22) Wren: "I'm not selling tonight." (23) Gate:
"The fair was emptying toward the harbour." End state matches: coins 1, two lanterns bought,
carrying the ribbon, feud 1, the wave promised, Tam laughed at, nothing pinned.

## The spots

**S1 (clean).** `again` on Buy and Haggle, no word on "Ask what's on tonight" (once per visit),
`once` on the brother. Leave needs no word: it is offered every visit and ends with `finish`, so
it can't vanish. Hidden: the default is per visit, and a visit is one conversation here.

**S2 (clean).** The greeting is a passage, so it plays once per visit and the menu loop never
repeats it; `fenn_stall.times == 1` picks the second-visit text. Hidden: `.times` counts this
visit; the intro is a separate `once` card above it.

**S3 (clean).** Three nested `ask … end ask` blocks inside the option, gathers as rows after
each `end ask`. Reads top to bottom as it plays. Cost: rows at 24 columns.

**S4 (workaround).** A3 drops named follow-ups, so the lantern question is written twice (Fenn,
Coll), and each copy needs `needs not <other>.asked_white` to share the "once in the story".
Four extra `needs` lines, two copies to keep in step. With A8 `grey`, the guard shows a greyed
copy at Coll's second visit. Worse than a named question.

**S5 (clean).** The quarrel, Coll, Pip, Wren, Tam and the board just end (A2). Fenn's Leave,
the third lantern (`if …` plus `also: finish`) and Ada's Leave cut short. Hidden: a card with
options keeps its menu until `finish`; a passage with an `ask` ends after the answer.

**S6 (clean).** `on talk: quarrel or fenn_stall` in Fenn and Ada, `on enter(gate): quarrel or
gate_walk`; the `once` card makes the quarrel step aside. Hidden: "would draw" is a dry run with
fresh per-visit state; `or` says "the first that can", but not how that is decided.

**S7 (clean).** One card: four spoken lines, an `ask` with three answers, then narration and
Coll's interruption after `end ask`. Two characters argue and a third cuts in, all in place.

**S8 (clean).** `area tam_calls bark`, two cards with `shuffle:` rows, `needs tam_show.laughed`
picks the mood. The bark can't change state: the area says so, and the link checks it.

**S9 (clean).** `formula lantern_price = @max(3 - fenn_stall.haggled.this_visit, 1)`; with A6
the board reads the last stall visit (2 coins), as the ink does. Under round 5's rule it would
read 0 outside the stall and show 3. Hidden: "latest visit of its own area".

**S10 (workaround).** Pip and Wren sit in the root with `on talk: fair.pip_chat`. A4 and the
"one line per key in the story" rule put the fair's answer in the character's block, far from
the fair. In the merged story Wren's one line would read `on talk: standoff or wren_stall or
fair.wren_chat`, and `wren_stall` always draws, so the fair's answer is never reached unless
each level's area tests a quality the game sets (`needs level == .fair`). No rule gives that.

**S11 (clean).** `actor gate "FairGate"`, `actor board "NoticeBoard"`, and their `on` lines at
folder scope. Odd only in that `actor board` reads like a person.

**S12 (clean).** `kind FairGoods: .lantern` in the fair; built-in `use` takes any item, so the
root needs no edit. `fenn_stall.bought_lantern` (what happened, A10) against `carrying lacks
.lantern` (what is held). Hidden: `carrying` is kept in step by the game.

**S13 (awkward).** `needs coins >= lantern_price` greys the option. But the setting is
project-wide: every guard greys, so options the ink hides show (difference 2), and a greyed
option can't answer a pick, so Fenn's "You're short" line is lost.

**S14 (clean, proposal).** Free cues `(sly)` with nothing to declare (D2); `{@pause(0.5)}` and
`{@em: Fine.}` inside the line (D8, a proposal). Hidden: what `@em` and `@pause` do is the
host's; a mistyped cue is only a dock entry.

**S15 (awkward).** `event fireworks` in the fair (D6). To play while Fenn's menu waits, its area
must be a `bark`, and a bark can't set `fireworks_seen`, so readers test the area's history
(`needs fireworks_show`). It works, but "bark" now names narration, and A1 made the flag go.

**S16 (clean).** An untitled `do` is the ask's fallback; a gate walk with nothing to draw is
`unanswered`, quietly. Hidden: a greyed option doesn't stop the fallback (detail 3).

**S17 (clean).** `{plural lantern_price: coin / coins}`; the glued sentence becomes two whole
sentences on `if`/`else` rows, each one translation unit. Glue can't do it: the space before
`\` is kept for both branches, and ", your last" needs none.

**S18 (clean).** `area fenn_stall` is the place and the conversation; each visit is one talk,
and its per-visit state (haggles, tonight) lives with the visit. `area` still reads as a place
when the writer means "Fenn's conversation" (D7).

## Where the revised rules did not help, or hurt

- **S4, A3:** asked once in each place is clean; asked from two places is now worse (copies plus
  cross-guards).
- **S13 with S4 and S16, A8:** one project-wide setting can't tell "can't afford" from "doesn't
  apply"; four guards in the walk grey that the ink hides.
- **S15, A1:** a level event that must speak during a conversation has to be a bark, and barks
  may not set state; the history trick works only because the event's one effect was a flag.
- **D1 (b):** this sample is ink-like, so it needs 12 `once` and 3 `again` on options (ink's
  `*` everywhere). Several `once` only copy ink; a `needs` already hides them (Pip's gifts, the
  pin). The default saved marks on the exits and the per-visit "tonight".
- **S10, A4:** no change from Stage, but no help either: per-level answers need game state.
- **Neutral:** D3 `or`, D4 `actor`, D7 `area`, A7, A10 (naming only).

## Open questions

1. Should a greyed option be able to answer a pick (Dialogic's `alt_text`, ChoiceScript's
   `*selectable_if`), and should an option choose hide or grey itself (one word)?
2. May an `ask` live in a routine, so one question can be asked from two places (the saved
   form would then need the routine's call site)?
3. How does a story tell which level the player is in, so one actor answers per level?
4. Is `bark` the right word for any "plays while a run waits" area, or should a level event
   get its own word, and may it set state then?
5. Do D8's inline effects reach translators as markup to keep, or as placeholders?
6. Should ink-like stories keep `once` as the default for options inside `ask` blocks?
