# Round 7, `stage/`: the lantern fair in Screenplay+ Stage as it stands

Files: [story/story.krt](story/story.krt) (root), [story/fair/fair.krt](story/fair/fair.krt)
(the level), [scores.json](scores.json). Checked by reading only: no parser exists. The
actions file was walked by hand against the rewrite (§4).

## 1. Rules used

Screenplay+ Stage exactly as [round5/DRAFT.md](../../round5/DRAFT.md) defines it, on top of
[Screenplay+](../../round3-drafts/screenplay-plus/DRAFT.md) and
[cards.md](../../../cards.md). No round-6 proposal is applied. In particular:

- an option is once for good unless `again`; once per visit is `again` plus
  `needs x.this_visit == 0`;
- a passage plays once per visit, a card with options stays, `once` means once in the story;
- a run that draws nothing more "runs out", a run-time error, so every conversation ends in
  `finish`; a bark may not hold a move, so barks don't;
- a nested question is `ask C`, with `C` a `followup` card written below the asker in the
  same area; asking at once needs an untitled `do` (Screenplay+ I7);
- `bark` is on the event declaration (`event near(actor) bark` in story.krt);
- cues are declared in the character header; text effects have no syntax;
- events are declared by the story; `on` lines name areas in priority order, and the first
  area that would draw a card starts; a character's answers live in its own block.

Conventions copied from [round5/story/](../../round5/story/): one level file named after its
folder, characters with `actor` handles next to their areas, section rules, a comment on
each declaration that says what a reader needs.

## 2. Choices made

1. **Pip and Wren at the root.** Screenplay+ §1.1 says a character who speaks in several
   levels goes to the root. Round 5 put Pip in `harbour/pip.krt` instead. With three levels
   I followed the Screenplay+ rule. Their round-5 lines would move into these blocks.
2. **Stand-ins.** `pip_tip_taken` and `sided_with_wren` are root qualities. In the full story
   they would be a harbour history and `market.sided == .wren` (with `kind Side` read from
   another folder, which nothing defines yet).
3. **A level quality.** `kind Level` and `quality level`, set by the game on each scene
   change. Pip's and Wren's `on talk` lines answer in every level; the fair's cards check
   `needs level == .fair`. Without it, talking to Pip at the harbour would start his fair
   conversation (§3, S10).
4. **The lantern in the root kind.** `event use(actor, Goods)` takes one kind, and the board
   answers `use(board, .lantern)`, so `.lantern` joins `Goods`. The fair has no kind of its
   own (S12).
5. **`carrying` kept by host routines with fallback rows**, as the ink's EXTERNAL fallbacks.
   A game that binds `give_item` must set `carrying` itself.
6. **Histories instead of flags.** `promised_wave` is `fenn_stall.wave`, `laughed_at_tam`
   is `tam_show.laugh`, `wish_pinned` is `notice.pin`, `fireworks_seen` is the bark area
   `fireworks_show` having been visited, `asked_tonight_this_visit` is
   `tonight.this_visit`. `lanterns_bought` stays a quality: the buy option is also picked
   when the player is short.
7. **Per-visit haggles as an area quality** (`quality haggles = 0` in `fenn_stall`), not
   `haggle.this_visit`, because the board reads it from outside the stall (S9).
8. **Fenn's intro** is a `once` card at the top of `fenn_stall`, not an area of its own.
9. **The fireworks are a bark event of the fair** (`event fireworks bark`), the only way for
   an event to play while a conversation waits.
10. **Inline effects** stay host markup in the text (`[pause=0.5]`, `[em]…[/em]`), as in the
    ink. Stage has no form for them.

## 3. Differences from the ink

Player-visible text is the same on every path I walked. The differences:

1. The game must set `level = .fair` when the fair scene loads; otherwise Pip and Wren
   answer `unanswered`. The ink has no such quality.
2. `.lantern` is a `Goods` item, not a `FairGoods` item.
3. The saved state has no `promised_wave`, `laughed_at_tam`, `fireworks_seen`,
   `wish_pinned`, `asked_tonight_this_visit` or `haggles_this_visit`; histories and an area
   quality hold the same facts.
4. The `# available:` tag prints `yes`/`no`, not `true`/`false`.
5. The fireworks reach the game as a bark (the `bark` signal), not as a separate flow; the
   game must show narration in a bark.
6. The gate's first line plays on the first walk that doesn't start the quarrel. The ink
   plays it only if the very first walk isn't the quarrel (`enter_gate == 1`). Same in the
   playthrough.
7. A non-bark event during a run is dropped (`busy`); in the ink the host may jump anywhere.
   Not in the playthrough.
8. The lantern question is written twice (Fenn's and Coll's copy), so its titles and the
   fallback line get two line IDs each and are translated twice.
9. "You paid … your last" / "… and kept …" are two whole lines, not a sentence glued from
   parts. Same output.
10. Tam's third show, if both reactions are used up: the ink's weave and Stage's `ask` of an
    empty follow-up are both unclear. Not in the playthrough.

## 4. The playthrough, by hand

Walked against [04_lantern_fair.actions](../../../04_lantern_fair.actions), assuming the game
set `level = .fair` and left `give_item`/`take_item` unbound. Every step gives the ink's
lines and the ink's options in the ink's order: gate (first line); Fenn 1 (intro, greeting,
buy 3 → "kept 5", haggle → "Fine. 2 coins.", Tam's bark while the menu waits, save and load
with no ask waiting, tonight, brother → come tonight → wave → "Anyway." → lights: why white,
leave); Fenn 2 ("Back again?", tonight is back, haggle, buy 2 → "kept 3", Leave is index 3);
gate → quarrel (feud 2) → Watch → Coll's line; Ada 1 (permit, leave); Pip (lantern); Ada 2
("Where is it?"); board (price 2 from Fenn 2's haggle; pin hidden, Leave it); Coll 1, 2
(only "where" left), 3 (the fallback line); Tam's show → Laugh; Tam's sulky bark; Fenn 3
(buy shown, `# available: no`, "You're short"); the fireworks bark while the menu waits
(wave line, Fenn's line); Leave; Wren ("I'm looking"); gate ("emptying").

It would play differently only if the game didn't set `level`, or bound the host routines
without setting `carrying` (Ada's "Where is it?" would never play).

## 5. The weak spots

**S1, three option lifetimes (awkward).** Every time: `do buy again`; once per visit:
`do tonight again` plus `needs tonight.this_visit == 0`; once in the story: plain `do`; the
exit: `do again ? Leave`. It works, but four of five options say `again`, once per visit is
a word plus a guard that repeats the option's name, and an exit without `again` vanishes
after one use with no error.

**S2, menu without the greeting, second-visit greeting (clean).** The greeting is a passage
(once per visit) and the menu a card with options (stays). The writer must know the shape
rule, which no line shows, and that `fenn_stall.times` counts the visit in progress.

**S3, three deep with gathers (awkward).** `ask about_tobin` in the option, `ask
wave_or_not` in the follow-up, two `followup` cards below; the gathers ("Anyway.", the
lantern question) are rows after each `ask`. It reads in three places, and the order of
cards matters (each follow-up below its asker).

**S4, one question from two places, two speakers (workaround).** `ask` names a card of its
own area, and a speaker is fixed, so the question is written twice. Each copy hides the
options the other copy had picked (`needs not coll_tent.white`). A 10-line card is repeated,
and the two copies can drift.

**S5, conversations that end, one cut short (awkward).** Both are `finish`: 17 of them. A
missing `finish` is a run-time error (ran out), a `finish` in a bark a compile error. The
"three lanterns" ending is `also: finish` inside a routine, which ends the option too.

**S6, the game picks (clean).** `on talk: quarrel, fenn_stall`, `on talk: quarrel,
ada_gate`, `on enter(gate): quarrel, gate_walk`. The quarrel steps aside once `argue`
(`once`) has played: the would-draw dry run. One area answers three events with no flag.
Hidden: the dry run, and that the comma means "the first that can".

**S7, an argument, a third voice, one continuation (workaround).** The spoken lines read as a
script. To ask right after them, the card holds an untitled `do` (taken by itself) whose
rows are `ask take_sides` and the shared ending. That is Screenplay+'s I7 trick.

**S8, barks (awkward).** One card with two shuffled lines under one condition; short. But
`bark` sits on `event near` in story.krt, not on the area; nothing stops an effect in a bark
("must only speak" is a comment); a shuffle avoids repeats only within a round.

**S9, a per-visit count read outside the visit (clean).** `quality haggles = 0` in the
stall, `haggles + 1`, `formula lantern_price = @max(3 - fenn_stall.haggles, 1)`. Hidden: an
area quality keeps its value until the next visit. The Stage idiom for per-visit counts,
`haggle.this_visit`, would read 0 at the board, silently.

**S10, cross-level characters and state (workaround).** `coins` is read bare: clean. But
Pip's and Wren's answers must be in their character blocks, one line per event for the
whole story, so the fair's entry point to Pip sits in story.krt (or in another level's
file), and his fair-only cues go into his header there. `on` lines answer in every level,
so the fair's cards need `needs level == .fair` and the game must set `level`.

**S11, props (clean).** `actor gate "FairGate"`, `on enter(gate): …`; `actor board
"NoticeBoard"`, `on use(board, .lantern): notice`. "actor gate" reads oddly (round 5 unsure 1).

**S12, items (workaround).** "Bought" is `lanterns_bought`, "has" is `carrying has .lantern`:
clean. But the fair can't add its own kind for `use` (one kind per event), so `.lantern` is
in the root `Goods`; and the inventory copy depends on a bound host routine also setting
`carrying`.

**S13, seen but not affordable (workaround).** `needs` hides an option, so the buy option
has none: a `# available:` tag the game must know, and an `if`/`else` whose `else` calls a
routine, because a branch holds one row (plus three `also:`) and the purchase is six. The
purchase leaves the card.

**S14, cues and text effects (workaround).** Cues are clean (`fenn: (warm) |`), declared in
the header (7 for Fenn). A pause or emphasis inside a line has no form: `[pause=0.5]` and
`[em]` are text the host parses; kreate, the line catalog and translators see plain text.

**S15, a level's own event mid-conversation (awkward).** `event fireworks bark` in fair.krt.
Only a bark plays while a run waits; a plain event is dropped as `busy`. So the fireworks
take the bark rules (no options, no move) and the bark presentation, though they are
narration.

**S16, nothing left to ask, an event with nothing to say (clean).** An untitled `do` in the
follow-up prints "You had nothing more…". Later gate walks draw nothing, so the event is
`unanswered`. Hidden: an untitled `do` is a fallback (the same form as S7's trick).

**S17, plurals and a built sentence (awkward).** `{plural lantern_price: coin / coins}` is
clean. Glue can't build "coins, your last." and "coins and kept 5." from one stem: lines are
trimmed, so the space must sit before the `\` or not at all. The sentence is written whole
twice, which translators prefer, but the price and plural repeat.

**S18, a place that is a conversation (clean).** `area fenn_stall` is the conversation, its
quality `haggles` is the stall's state the board reads, and `fenn_stall` (visited) is what
the fireworks check. The area needs a name other than its character's.

## 6. Open questions

1. Where does a character of several levels live: the root (Screenplay+) or the level it
   started in (round 5's `harbour/pip.krt`)?
2. How should a level answer an actor only in that level? Today an `on` line answers
   everywhere and folder-scope `on` naming a character is an error; I used a game-set
   `level` quality.
3. How does the game send a level's own event: by path (`fair.fireworks`)?
4. Can a level add items to the kind the `use` event carries, or must every usable item be
   in one root kind?
5. When a game binds `give_item`, may its handler set `carrying` during the step, before the
   next row reads it?
6. What does `ask` do when the follow-up has no option left and no fallback?
7. How does the plugin show a bark with no speaker (the fireworks narration)?
