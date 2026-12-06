# Round 8, job `story`: the showcase story in the final design

Files in [../story/](../story/): `story.krt` (63 lines, 10 code), `harbour/harbour.krt` (83, 41),
`harbour/pip.krt` (51, 16), `market/market.krt` (286, 155), `fair/fair.krt` (347, 236),
`l10n/lines.lock` (68). Starting versions: round5/story/ and round7-lantern-fair/revised/story/.
Checked by reading only: no parser exists. The actions file was walked by hand (below).

## Mechanical changes

- `x.times` → `@times(x)`, `x.this_visit` → `@this_visit(x)`, `x.ago` → `@picks_since(x)`.
- `{plural n: a / b}` → `{@plural(n): a / b}`; `shuffle:` → `@shuffle:`; `{stopping: …}`,
  `{cycle: …}`, `{shuffle: …}` → `{@stopping: …}`, `{@cycle: …}`, `{@shuffle: …}`;
  `area oskar_calls shuffle` → `area oskar_calls bark @shuffle`.
- `on talk: standoff, wren_stall` → `on talk: standoff or wren_stall` (and every `on` list).
- Cue lists leave the character headers (`character mara (stern, tired, warm)` → `character mara`).
- `event talk(actor)` … `event use(actor, Goods)` deleted from story.krt: built in now; the root
  comment lists the five. `event fireworks` / `on fireworks:` → `kind Moment: .fireworks` /
  `on happen(.fireworks):`.
- `followup` cards → `ask … end ask` in place: Mara's `come_along` into the ferry option, the
  standoff's `take_sides` straight into `face_off`'s rows (the untitled `do` trick is gone).
- Option words for the new default (once per visit): `again` dropped where it only kept an exit
  or a per-visit option (Leave, Look around, Back to the square, ferry, gossip, `come_along`'s
  answers); the `needs x.this_visit == 0` guards dropped with it. `once` added where round 5's
  "once for good" mattered: Show the gull feather, Ask Pip for a tip.
- `finish` dropped where the run now ends by running out: the standoff, `wren_herring`.

## Real changes

1. **One story, three levels.** Round 7's root Pip and Wren are gone; the fair answers the real
   `harbour.pip` and `market.wren` with folder-scope lines: `on talk(harbour.pip): pip_at_fair`,
   `on talk(market.wren): wren_at_fair` (areas renamed from `pip_chat`/`wren_chat` to match the
   ink and DESIGN §4.7).
2. **Stand-in qualities become reads.** `pip_tip_taken` → `harbour.pip.asked_tip` (Pip's market
   option, now named, `once`). `sided_with_wren` → `market.sided == .wren`. Text kept, but it
   no longer fits: Pip's round-5 tip is about Hilde's rolls and Wren, while the fair says "my tip
   about the ferry". A writer should change one of the two.
3. **Root merged.** `coins = 7` (round 5; the ink and round 7 have 8). `kind Goods` gains
   `.ribbon`; `quality carrying = .ribbon` and `take` come from round 7; `give` now adds to
   `carrying` (round 5's body was empty). Round 7's `# title`/`# author` tags dropped: they named
   the fair, not the story.
4. **Fenn's Buy is `wants` with `else:`** (DESIGN §4.3's own example): greyed when poor, and a
   pick says "You're short, love." Every other guard is `needs` again, hidden as in the ink.
5. **The fireworks stay a bark**, answered by `happen`. Q6 lets a non-bark event wait, but then
   the rockets would go off after "Mind the candles."; the ink plays them while Fenn waits.
6. **lines.lock**: `take_sides`'s line moves into `face_off` (n renumbered), the four built-in
   event rows are retired, and the fair's characters, props and `fair.fireworks` get rows.

## Design gaps (rule, place, my choice, why)

1. **§4.7, per-level key by path.** The example writes `on talk(pip)`, but lookup is lexical
   (folder, then root), and Pip is `harbour.pip`. I wrote `on talk(harbour.pip)` and
   `on talk(market.wren)` (fair.krt, end). Bare `pip` would need Pip at the root.
2. **Speakers from another level.** The same lookup makes the fair's lines `harbour.pip: (eager)
   | …` and `market.wren: (sharp) | …`. Nothing says a per-level answer brings the character's
   name into scope. I wrote the paths.
3. **§4.7, "that level's scene is loaded".** Not said how the runtime knows. I assumed the scene
   whose file is named after the folder (`fair.tscn` ↔ `fair/`), as round 5's layout says.
4. **§4.7, "comes before the character's own line".** A level can't switch the own lines off:
   at the fair, a herring held out to Wren plays market's `wren_herring` (saffron, `feud + 1`),
   and if `wren_at_fair` ever had nothing to show, `standoff or wren_stall` would answer. I left
   it (off the walk) and flag it: maybe a per-level line for an event should replace, not precede.
5. **§4.3, where `else:` goes.** The grammar `{ needs | wants } { row }` has no slot for it; the
   text says it "follows the wants lines". I wrote one `else:` right after the last `wants`.
6. **§4.3, is a refused pick a pick?** Not said. I chose: not for the option (its count,
   `@times(bought_lantern)` and lifetime stay; Ada and the end state read 2 lanterns), yes for
   the story's pick number (`@turns()`, `@picks_since`). After the `else:` row the step ends and
   the menu comes back, as ink's `-> menu`.
7. **§4.3, a greyed option and "nothing left".** Not said whether a greyed option keeps its card
   drawable or blocks a fallback. I chose: it is shown, so it counts (it can answer a pick).
   Round 7 chose the opposite when greyed options couldn't answer. Off the walk.
8. **Items of a sibling level.** cards.md §3.4 has one item namespace ("a bare `.x` must name
   exactly one item"); DESIGN §4.7 lets a level declare items but not who sees them. I read
   `.wren` in the fair as market's item. But `Kreate.happen(&"fair.fireworks")` names an item
   with a folder, which suggests per-folder items; then the fair needs a form the grammar lacks.
9. **A9 `@shuffle` on rows and inline forms.** "Least recently played, ties at random": when every
   choice stays playable, after the first round this is a cycle in a fixed random order
   (market's `noise`, Coll's fortune, Tam's calls). cards.md's shuffle reshuffled each round.
   I kept the rule as written; it may want "new order each round" for rows.
10. **lines.lock.** Not said: (a) a row for `fair.fireworks`: I gave one (kind `event`, handle
    = the name game code sends), so a rename is caught; (b) the owner of lines in an unnamed
    option inside `ask`: the card holding the `ask`, so the move rule keeps `take_sides`'s IDs;
    (c) the built-in events' IDs: retired, as nothing declares them.

## The actions file, walked by hand

Assumed: the fair played on its own (harbour and market untouched), the harness sets `coins` to 8
first, as the ink starts. Same as the ink output unless noted.

(1) Gate: `gate_walk.first`. (2-4) Fenn: intro, "Take your time", Buy ("paid 3 coins and kept
5"), Haggle ("Fine. 2 coins."). (5) Tam's bark from `calls`. (6) Save, load: the menu is rebuilt
from `counter`. (7-9) Tonight; Brother three deep, white; Leave. (10) "Back again?", Haggle, Buy
("paid 2, kept 3"), Leave. (11) Gate: the quarrel, Watch, Coll. (12) Ada: permit / Leave (closing
hidden, as the ink). (13) Pip via `on talk(harbour.pip)`: `asked_tip` 0, "Lanterns! Have you got
one?"; the lantern. (14) Ada: "Where is it?". (15) Board: "2 COINS" (A6), pin hidden. (16) Coll ×3:
fortune; only "where"; the fallback. (17-18) Tam: Pay, Laugh; bark from `sulky`. (19) Fenn: *greyed*
Buy; its pick plays "You're short, love…", the menu comes back. (20) `happen(.fireworks)`, a bark:
rocket, wave, Fenn. (21) Leave. (22) Wren via `on talk(market.wren)`: "I'm not selling tonight."
(23) Gate: "emptying". End state as the ink: coins 1, 2 lanterns bought, the ribbon, feud 1.

**Differences from the ink:** (a) Tam's barks and the fireworks arrive as bark output, not lines
of the waiting run (as round 7). (b) Random picks need not match the ink's seed, and `@shuffle`
never repeats back to back. (c) From a fresh story `coins` is 7: (3) reads "kept 4", (10) "paid 2
coins and kept 2", Tam leaves 0, end coins 0; nothing else changes. (d) Off the walk: an empty gate
walk returns `unanswered` instead of an empty run. Round 7's differences 1 and 2 (lost "You're
short", greyed options the ink hides) are gone.

## Behaviour changes

- **Against round 5:** Pip answers `talk` at the fair (still nothing at harbour and market). A
  non-bark event during a run waits instead of being dropped as `busy`. `oskar_calls` and
  `noise` take the least recently played choice instead of a random one (gap 9). Unbound `give`
  now fills `carrying`. The standoff and `wren_herring` end by running out (same output).
- **Against round 7:** Fenn's refusal line is back; options the ink hides are hidden again; Pip's
  and Wren's greetings read real harbour and market state; coins start at 7; market purchases
  join the bag; Pip and Wren keep their own-level lines as fallbacks at the fair (gap 4); Pip
  gains three cues (`eager`, `thrilled`, `shy`), collected by the link, no header to edit.

## Where the final design reads worse

- `harbour.pip: (eager) | …` and `market.wren: (sharp) | …` (gaps 1-2); round 7 had `pip:`.
- `else:` under `wants` has no `if` above it and reads like a dangling branch.
- `@times(talk_mara)` and `@this_visit(wren_stall.haggle)` are longer than the member forms,
  and a formula nests parentheses: `@max(5 - 2 * @this_visit(wren_stall.haggle), 1)`.
- The lantern question is still written twice with cross guards (Q3: by decision).
- The fireworks must still be a bark to play at once, so "seen" is a history read (S15 as before).
- Counts: `once` 21 and `again` 8 (round 5 4/15, round 7 15/3); `finish` 9 (round 5 8).
