# Round 6, prior-art lens: Screenplay+ Stage against what writers use

**Lens.** For ten everyday writer tasks I set the round-5 story's kreate next to the simplest way
in Ink, Yarn Spinner, Dialogic 2, Harlowe, Chapbook, ChoiceScript, Ren'Py, Fountain and the
storylet systems. Where a tool reaches the same result with fewer concepts or lines without
breaking goals.md, I propose stealing it; where kreate is already simplest, I say what to keep.

Checked by reading only: no parser exists. Prior-art facts were checked against official docs
on 2026-12-06; **(U)** marks what I could not confirm.

Sources: Ink 1.2.1 (WritingWithInk.md, RunningYourInk.md); Yarn Spinner 3.3.0
(yarnspinner.dev/docs); Dialogic 2.0 Alpha 20, no stable 2.0 (docs.dialogic.pro); Harlowe 3.3.9;
Chapbook 2.3.1; ChoiceScript (choiceofgames.com, no version); Ren'Py 8.6.3; Fountain 1.1;
Failbetter's blog, emshort.blog (2016, 2019), Ruskin's GDC 2012 slides.

## 1. Ten tasks side by side

**T1. A line with speaker and emotion.** A tie.

```
wren: (sharp) | Oskar! Your ice is melting into my saffron again.     // kreate
w sharp "Oskar! Your ice is melting into my saffron again."           # Ren'Py
Wren (sharp): Oskar! Your ice is melting into my saffron again.       # Dialogic .dtl
Wren: Oskar! Your ice is melting into my saffron again. #tone:sharp   // Yarn
```

kreate types one sigil more than Dialogic. Only kreate, Ren'Py (image attributes) and Dialogic
(portraits) check the emotion; Yarn and Ink take the speaker as text before `:` and the emotion
as a free tag. Fountain has the same three parts in the same order, on three lines.

**T2. A choice.** A tie, plus the card around it.

```
card counter                              // kreate
    do again ? Back to the square
        finish
end card
-> Back to the square                     // Yarn; body by indentation
+ [Back to the square]                    // Ink; + is sticky
```

`do … ?` costs what `->` and `+ [ ]` cost. kreate needs no indentation; in Yarn, Dialogic,
ChoiceScript and Ren'Py indentation is grammar.

**T3. A choice that disappears after use.** kreate is simplest, with Ink. `do ? Show the gull
feather` is once by default, as Ink's `*`. Yarn 3 needs `-> … <<once>>`, ChoiceScript
`*hide_reuse #…`, Ren'Py `set menuset` in the menu, Dialogic a variable you keep yourself plus
`[if {Asked} == false] [else="hide"]`. Once per *conversation* (`do gossip again ?` plus `needs
gossip.this_visit == 0`) costs two words, but no tool has a word for it at all.

**T4. A line only on the second visit.** A tie.

```
if talk_mara.times == 2: mara: | Back again?        // kreate
(if: visits is 2)[Back again?]                      // Harlowe: `visits` = this passage
{talk_mara > 1: Back again?}                        // Ink: a knot name is its read count
<<once>> Hail! <<else>> Welcome back. <<endonce>>   // Yarn 3 (one line per part in reality)
```

kreate names its own area; Harlowe and Chapbook (`passage.visits`) have a word for "here". Not
worth stealing: inside a side card "here" would change with the card that joins it.

**T5. A variable check and change.** kreate is the shortest of all. Keep it.

```
quality feud = 0    needs feud >= 3    feud + 1                          // kreate
<<declare $feud = 0>>   <<if $feud >= 3>>   <<set $feud to $feud + 1>>   // Yarn
if {Feud} >= 3:     set {Feud} += 1                                      # Dialogic
*set feud +1                                                             # ChoiceScript
```

**T6. An NPC with several conversations; the game picks one.** kreate types more.

```
event talk(actor)                      // kreate; story.krt, once per story
character wren (sharp, warm, hurt, disgusted)
    | Wren
    actor "Wren"
    on talk: standoff, wren_stall      // explicit rank; standoff shared with oskar, gate
end character                          // plus: area standoff, card face_off, needs feud >= 3

title: Wren                            // Yarn 3 node group: same title, `when:` headers
when: once
when: $feud >= 3
---
...
===                                    // the game calls RunDialogue("Wren")
```

Yarn keeps the condition with its content, but the pick is hidden: the default strategy,
"Random Best Least Recently Viewed", ranks by a complexity score counted from the `when:`
conditions. Harlowe 3.3 sorts `(open-storylets:)` by `(urgency:)`, then passage name; Ruskin's
Valve rules and Emily Short's salience pick the most specific match, ties at random. kreate ranks
in one readable list, and one area answers three events; a Yarn node is in one group by its
title, so the standoff would be copied or detoured. kreate pays 3 keywords (`event`, `actor`,
`on`) and the answer-pile rule for that and for checks; Yarn's game names a group by an
unchecked string.

**T7. A bark.** kreate is 4× longer. Fixable today ([P2](#p2)).

```
area oskar_calls shuffle               // kreate: 14 non-blank lines (market.krt 241–258)
card fresh                             // plus `event near(actor) bark`, `on near: …`
    needs sided != .wren
    oskar: (booming) | Herring! Fresh herring!
end card                               // card cod, card sulk alike

=> Oskar: Herring! Fresh herring! <<if not $sided_wren>>     // Yarn line group; its docs
=> Oskar: Cod as long as your arm! <<if not $sided_wren>>    // name barks as the use case
=> Oskar: Herring. For some people. <<if $sided_wren>>
```

**T8. A multi-NPC scene.** A tie. The quarrel (market.krt 61–70) is one line per speech, as in
Yarn, Dialogic and Fountain, plus `card quarrel once … end card`; the checked cue beats Yarn and
Ink.

**T9. A localized line.** kreate is cleanest. Keep it. kreate's source is unchanged; IDs live in
`l10n/lines.lock`, text in `de.po`. Yarn writes `#line:5b6256` into the source (`ysc tag`),
Dialogic appends `#id:14` to the `.dtl` line, Ren'Py derives the ID from the label and a hash of
the line, so an edit changes it unless pinned (`id start_61b861a2`). Ink has none ("no official
tried and tested solution", inkle, issue #98).

**T10. Linking dialog to an engine node.** kreate is simplest among checked links. Keep it.

```
actor "Wren"                                   // kreate: a Godot group, checked by the dock
define w = Character("Wren", image="wren")     # Ren'Py: linked by image tag
<<move Wren 3 0>>                              // Yarn Unity: GameObject.Find("Wren")
layout.register_character(load("res://wren.dch"), $BubbleMarker)   # Dialogic, from src
```

**Tally.** kreate simplest: T3, T5, T9, T10. Tie: T1, T2, T4, T8. Longer: T6 (bought with checks
and an explicit rank) and T7 (fixable). The two biggest gaps are not among the ten tasks.

## 2. The three biggest gaps

1. **Nested choices.** Ink (`* *`), Yarn (`->` under `->`), ChoiceScript, Ren'Py and Dialogic
   write the inner question where it is asked. kreate needs a named `followup` card, `ask
   NAME`, and for the standoff an untitled `do` (Screenplay+ I7, "reads like a trick"); the
   reader jumps down and back. In 01's ticket scene, `| She raised an eyebrow, \` (line 127)
   glues to `| slid a paper ticket under the glass.` 22 lines above it. Fix: [P1](#p1).
2. **The first step.** The smallest talkable NPC is 12 lines and 8 keywords: `event talk(actor)`,
   `character … end character` with name line, `actor`, `on talk`, `area … end area`, `card …
   end card`, and `finish`, since running out is an error. Yarn: 4 lines (`title:`, `---`, a
   line, `===`) plus `RunDialogue("Wren")`; Dialogic: one `.dtl` line plus `Dialogic.start`.
   Most of the difference buys static checks; [P4](#p4) and [P6](#p6) remove 2 of the 12 lines.
3. **Presentation inside a line.** Pauses, speed and emphasis: Yarn markup `[mood=angry]…
   [/mood]`, Dialogic `[pause=0.5]` and `[speed=x]`, Ren'Py text tags **(U)**. kreate has only
   whole-line `#` tags; `[` `]` are literal prose and `{` is inline logic, so any form would be
   inline logic (`{@pause(0.5)}`). Not proposed: question 3.

## 3. Proposals, ranked by value

### P1. `ask … end ask`: the question where it is asked {#p1}

From Ink, Yarn, ChoiceScript and Ren'Py, with a closer instead of depth or indentation (goals §3).
Before (market.krt 101–128, 28 lines with blanks, two cards; two blanks dropped here):

```
card face_off once
    needs feud >= 3
    | Wren and Oskar both came out from behind their stalls and planted themselves in front of you.
    wren: (sharp) | You've bought from both of us. So say it.
    oskar: (booming) | Go on. Whose stall is the better one?
    do
        ask take_sides
        | Old Hilde pushed between them with a tray of buns.
        hilde: (stern) | Enough, the pair of you. Eat something. You too, child.
        feud = 0
        finish
end card
card take_sides followup
    do ? Side with Wren
        sided = .wren
        oskar: (sulking) | Fine. See if she'll fillet your supper.
    // … Side with Oskar, Stay out of it …
end card
```

After (21 lines, one card; read top to bottom in the order it prints):

```
card face_off once
    needs feud >= 3
    | Wren and Oskar both came out from behind their stalls and planted themselves in front of you.
    wren: (sharp) | You've bought from both of us. So say it.
    oskar: (booming) | Go on. Whose stall is the better one?
    ask
        do ? Side with Wren
            sided = .wren
            oskar: (sulking) | Fine. See if she'll fillet your supper.
        do ? Side with Oskar
            sided = .oskar
            wren: (hurt) | Herring over saffron. Remarkable.
        do ? Stay out of it
            sided = .neither
            | You held up both hands and said nothing.
    end ask
    | Old Hilde pushed between them with a tray of buns.
    hilde: (stern) | Enough, the pair of you. Eat something. You too, child.
    feud = 0
    finish
end card
```

**Saves** the keyword `followup` (40 → 39), the follow-up card as a concept, the name
`take_sides`, the rule "written below every card that asks it", the untitled-`do` trick (I7) and
7 lines here; 01's `return_ticket` and Mara's `come_along` shrink alike. It answers Screenplay+'s
open "ask in a card's own rows" with yes. **Costs:** a card is no longer a flat form (options
inside rows, up to the existing depth 8); a question asked from two places is written twice (no
card in the story or samples does that). Saved form unchanged: the asking option's or card's path
plus the `ask` ordinal. Lookahead: `ask` then `do`/`say` (k = 1 once `ask NAME` is gone); `end
ask` vs `end card` by its second token. **goals.md:** §3.6 "Option headers inside a card (`do`,
`say`) are separators like `else`." → "Option headers inside a card or an `ask … end ask` block
(`do`, `say`) are separators like `else`."; Screenplay+ change 13 "`ask` of a `followup` card
replaces the nested weave" → "an `ask … end ask` block replaces the nested weave; the rows after
`end ask` are ink's gather".

### P2. A bark is a card with a `shuffle:` row {#p2}

From Yarn's line groups, which its docs give as the way to write barks. No language change.
Before: T7's kreate block (market.krt 241–258, three cards, 14 non-blank lines).
After (10 non-blank lines, no shuffled area):

```
area oskar_calls
card sulk
    needs sided == .wren
    oskar: (sulking) | Herring. For some people.
end card
card calls
    shuffle: oskar: (booming) | Herring! Fresh herring!
    else: oskar: (laughing) | Cod as long as your arm!
end card
end area
```

Each bark is a new visit and a passage plays once per visit, so `sulk` wins while Wren was sided
with, and `calls` plays otherwise. A shuffle row plays each line once per round (cards.md §5.6),
so a call never repeats back to back; today's shuffled area draws "uniformly random" and can.
**Saves** 4 lines, a duplicated `needs`, and `area … shuffle` from the bark pattern. **Costs:**
the guide must teach this pattern. **goals.md:** none.

### P3. One meaning for `shuffle`: least recently played first

From Yarn's default "Random Best Least Recently Viewed" and Ruskin's "already said" facts.
cards.md gives `shuffle` two meanings: a row plays "every choice once per round" (§5.6), an area
draws "a uniformly random playable card" (§4.5). Proposal: a shuffled area draws, among its
playable cards, the one that played least recently, ties at random; while no `needs` changes,
that is once per round. Before and after `area next_customer shuffle` (02) reads the same.
**Saves** a second meaning of one keyword. **Costs:** a per-card play stamp from a global play
counter (barks play without picks, so §8.1's pick number can't serve): two u32 of state per
card. **goals.md:** none.

### P4. When nothing is left to draw, the run ends {#p4}

As a Yarn node ends at `===`, a Dialogic timeline at its end, a Ren'Py menu with no choice falls
through, and a Valve conversation ends by itself once its criteria stop holding (Ruskin). Before:
`card shoo` (market.krt 188–192) ends with `feud + 1` then `finish`.
After: the same card without `finish`; `face_off` (P1's after) loses its `finish` too.
**Saves** cards.md §8.3's "run out, a run-time error" and a `finish` in every conversation that
just ends (2 in market.krt, 1 in the minimal NPC). It matches round-5 C3, which already skips an
area with nothing to draw. **Costs:** a forgotten exit ends the conversation instead of erroring;
the debugger log must say "nothing left to draw: run ended". **goals.md:** none (cards.md rule).

### P5. Unavailable options reach the game, flagged

Yarn always sends options whose condition fails and lets the game decide (Unity's "Show
Unavailable Options", off by default, shows them faded); ChoiceScript has `*if` (hide) and
`*selectable_if` (grey); Dialogic `[else="disable"]` with `alt_text`. Proposal: the `options`
signal also carries options whose `needs` fail (never used-up ones) with `available = false`;
the default box hides them, a project setting greys them. The `.krt` is the same before and
after (`do pepper again ? Buy pepper …` with `needs coins >= pepper_price`, market.krt 165–166).
With the setting on, a player with 3 coins sees it greyed instead of missing. **Adds** no syntax,
one host setting. **Costs:** the setting is project-wide, so `needs not ticket` ("Pay the fare",
harbour.krt 48) would grey a bought ticket too; per-option control would take a word
(question 2). **goals.md:** none.

### P6. The plugin's four events come with the plugin {#p6}

Before: `event talk(actor)`, `event near(actor) bark`, `event enter(actor)`, `event use(actor,
Goods)` (story.krt 37–40), written by every story. After: none of these in `story.krt`; the
plugin ships a read-only `kreate_events.krt` that the linker adds like any unit and the dock
lists. `event` stays for a game's own events. `use(actor, Goods)` names the story's kind, so it
would become `use(actor, any)` or stay with the writer.
**Saves** 4 lines and a concept in the first step; the compiler and stand-alone reader still see
the declarations (round 5's unsure 2). Prior art is split: Yarn and Dialogic register commands
and signals in game code, Ink's `EXTERNAL` is declared in the script as kreate's `host routine`
is. **Costs:** declarations the writer didn't write and can't see in the story folder (locality
−). Low confidence.

### P7. A Fountain export for table reads and voice sessions

Fountain is the plain-text screenplay format (CHARACTER, (parenthetical), dialogue), and
kreate's spoken line maps to it one to one. `kreate export fountain market` writes each
conversation as a scene; `needs` and options become `[[notes]]`:

```
WREN
(sharp)
Oskar! Your ice is melting into my saffron again.
```

**Costs:** tooling only; no language change. A voice director reads it in any screenplay app.

## 4. Considered and not proposed

Yarn's `#line:` IDs in the source (rejected in round 3; the lock keeps the source clean).
Salience by "most specific wins" (Ruskin, Short, Yarn's Best): a hidden rank, where `on talk:`
is a readable one. Indentation-scoped bodies (Yarn, Dialogic, ChoiceScript, Ren'Py) break goals
§3.2; Ink's `* *` depth breaks §3.3. Yarn's `$` on variables (rejected in round 3). Unmarked
narration (every other tool) breaks goals §2.3. Harlowe's `visits` (T4). Ren'Py's `menu set` and
Yarn's `<<once>>` block: kreate's once-by-default options and `x.times` cover them. Fallen
London's hand of opportunity cards: a game mechanic, not dialog.

## 5. Keep

- `wren: (sharp) | …`: Fountain's order on one line, speaker and cue checked (Yarn, Ink: neither).
- Effect lines (`feud + 1`, `needs feud >= 3`): the shortest of every tool here.
- Options once by default, `again` to keep (Ink's `*`/`+`); Dialogic has no such default, Yarn
  added `<<once>>` only in 3.0.
- Line IDs outside the source (lock, PO); Yarn and Dialogic write them into the script, and
  Ren'Py's change when the line is edited.
- An explicit rank (`on talk: standoff, wren_stall`), one area answering several events; Yarn
  ranks by a hidden score and can't share a node between groups.
- Closers instead of indentation: five of the eight tools make whitespace grammar.
- One link line per actor, checked against scenes; prior art finds a misspelt node at run time
  (Yarn's `GameObject.Find`).

## 6. Questions for the maintainer

1. P1: inline questions only (drop `followup`), or keep `ask NAME` for a question asked from two
   places?
2. P5: is a project-wide "grey unavailable options" enough, or should an option choose, as
   ChoiceScript's `*if` and `*selectable_if` (one more word)?
3. Text effects (pause, speed, emphasis) inside a line: a language form (`{@pause(0.5)}`, with
   `@` names supplied by the host) or whole-line tags only?
4. P4: should a run with nothing left to draw end quietly or stay an error?
5. P6: should writers declare engine events (Ink's `EXTERNAL`, round 5's choice) or the host
   (Yarn, Dialogic)?
