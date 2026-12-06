# Round 6: review of Screenplay+ Stage

Made on 2026-12-06 from the six lens reviews in this folder ([BRIEF](BRIEF.md)).
Built by `build_report_round6.py` from `synthesis.json` and each lens's
`findings.json`; edit those, not this file. Checked by reading only.

Six reviewers read Screenplay+ Stage through six lenses: keywords, concepts, a writer who never programmed, locality of behavior, prior art, and a minimal rewrite of the whole story. They agree that what a line says is clear; the costs are in when things play and end. A writer simulation made 8 wrong guesses and 31 look-ups, and 17 comments in the story explain a rule the line under them doesn't show. Ten changes converge across lenses and need no goals.md change beyond pending Screenplay+ changes. They bring the keywords from 40 to 37 (36 if games never declare events of their own). The biggest open choice is how often an option is offered: five of six lenses want to change today's default, but they split on the new one.

## Counts

| What | Today | After the adopt list | Source |
|---|---|---|---|
| Keywords | 40 | 37 (36 without `event`) | adopt list |
| Concepts a writer meets in the showcase | 58 | 45 | concepts lens |
| `again` in the round-5 story | 15 | 4 to 5 | D1, option (b) |
| Wrong guesses on a cold read | 8 | 3 left (W2 area, W4 naming, W8 `.ago`) | writer lens |
| Smallest talkable NPC | 12 lines, 8 keywords | 10 lines, 6 keywords | A2 + A5 |

## Where the lenses agree

| Topic | keywords | concepts | writer | locality | prior-art | minimal |
|---|---|---|---|---|---|---|
| How often an option is offered | stay unless `once` | once per visit | once per visit | once per visit | keep: once for good | stay unless `once` |
| Running out of cards ends the run |  | yes | yes | link error instead | yes |  |
| Ask a nested question in place |  | `ask … end ask` | `ask` as card row | `ask` as card row | `ask … end ask` | keep `ask`, rewrite standoff |
| `bark` belongs on the area | yes | yes |  | yes, and barks only speak | bark = variation row | bark = `near` |
| Plugin events are built in |  | yes, `event` for own |  |  | yes (low) | yes, drop `event` |
| Every `on` line names its actor | `on talk(else)` | most specific answers alone |  | drop actor-less lines |  | one form at level scope |
| Visit and `.this_visit` |  | drop `.this_visit` | removed by option rule | define visit, anchor count |  |  |
| Priority in `on` lists |  |  | `or` between areas | keep dry-run (low: `needs` on area) |  | keep dry-run |
| Props | keep `actor` | a character without a name line |  |  |  | `prop`, group = path |
| Cues |  |  | free words, dock lists them |  |  |  |
| Areas inside characters |  | yes (low) | yes (low) |  |  |  |

## Adopt: converging, cheap, no new goals.md change

### A1. `bark` marks the area, and a bark only speaks

Today a flag on `event near` in story.krt decides what an area in market.krt may hold. On the area, the rule is visible where the cards are, and `near` may also start a real conversation (a guard stopping the player). A bark that changes qualities under a waiting menu can make that menu wrong, so bark areas get no effects and no routine calls.

- **Saves:** two rules and one cross-file dependency; keyword count unchanged
- **goals.md:** none
- **Note:** Guide rule from prior art: write a bark as one card with a `shuffle:` row (Yarn line groups); Oskar's barks go from 14 lines to 10.
- **From:** [keywords/bark-on-area](keywords/REVIEW.md), [locality/bark-on-area](locality/REVIEW.md), [concepts/bark-on-the-pile](concepts/REVIEW.md)

Before and after (keywords):

```
event near(actor) bark
    on near: oskar_calls
area oskar_calls shuffle
```

```
event near(actor)
    on near: oskar_calls
area oskar_calls bark shuffle
```

### A2. A run ends when nothing is left to draw; `finish` only cuts a run short

Writer W5: `finish` looks optional, yet without it the story 'runs out', a run-time error, while in a bark it is a compile error. Yarn, Dialogic and Ren'Py end a conversation when it falls off the end. The debugger log says which area ran out, so the bug stays findable.

- **Saves:** one run-time error, one rule, `finish` in every conversation that just ends; barks and conversations end alike
- **goals.md:** none (cards.md §8.3 changes)
- **From:** [writer/end-without-finish](writer/REVIEW.md), [prior-art/run-out-ends-run](prior-art/REVIEW.md), [concepts/nothing-left-ends-run](concepts/REVIEW.md)

Before and after (writer):

```
card shoo
    wren: (disgusted) | Get that fish away from my saffron!
    feud + 1
    finish
end card
```

```
card shoo
    wren: (disgusted) | Get that fish away from my saffron!
    feud + 1
end card
```

### A3. `ask … end ask` holds the nested question where it is asked; drop `followup`

Every prior-art tool asks in place. Today a nested question is a named `followup` card written below, plus an untitled `do` trick when the question comes straight after a line; in 01 a glued line sits 22 lines from the line it joins. The corpus never asks one follow-up from two places (`ask take_sides`, `ask return_ticket`, `ask come_along` are each used once).

- **Saves:** `followup` keyword, the untitled-`do` trick, rules I6 and I7; the standoff goes from 28 to 21 lines
- **goals.md:** Decided questions, ink features: the `followup` sentence is reworded (exact text in concepts/REVIEW.md)
- **Note:** Cost: options nest inside cards again (cards.md avoided ink's weave look). The depth limit of 8 stays. A question asked from two places is written twice or becomes a side card.
- **From:** [concepts/ask-block](concepts/REVIEW.md), [prior-art/ask-block](prior-art/REVIEW.md), [writer/ask-in-card](writer/REVIEW.md), [locality/ask-as-card-row](locality/REVIEW.md)

Before and after (concepts):

```
card face_off once
    needs feud >= 3
    oskar: (booming) | Go on. Whose stall is the better one?

    do
        ask take_sides
        | Old Hilde pushed between them with a tray of buns.
        feud = 0
        finish
end card

card take_sides followup
    do ? Side with Wren
        sided = .wren
        oskar: (sulking) | Fine. See if she'll fillet your supper.
    do ? Stay out of it
        sided = .neither
end card
```

```
card face_off once
    needs feud >= 3
    oskar: (booming) | Go on. Whose stall is the better one?
    ask
        do ? Side with Wren
            sided = .wren
            oskar: (sulking) | Fine. See if she'll fillet your supper.
        do ? Stay out of it
            sided = .neither
    end ask
    | Old Hilde pushed between them with a tray of buns.
    feud = 0
    finish
end card
```

### A4. Every `on` line names its actor

A folder-scope `on talk: square` answers actors anywhere in the story and may join Wren's own list; the draft states two different join rules (C2, C3). Answers then live in the actor's block, or on a prop's line `on enter(gate): …`. A story-wide fallback, if a game needs one, is spelled `on talk(else): …`.

- **Saves:** the any-actor lookup, the join rule, a two-meaning `on talk:`
- **goals.md:** none
- **From:** [locality/drop-any-actor-answers](locality/REVIEW.md), [minimal/on-one-form-folder-scope](minimal/REVIEW.md), [keywords/on-else-fallback](keywords/REVIEW.md)

Before and after (locality):

```
// market/market.krt, folder scope
on talk: square                // answers Pip in the harbour too, and maybe joins Wren's
```

```
// error: "name a prop, or write it in the character"
character pip (cheerful)
    | Pip
    actor "Pip"
    on talk: pip_chat
```

### A5. The plugin's four events (`talk`, `near`, `enter`, `use`) are built in

No line of the showcase or samples declares an event of its own; the four declarations in story.krt are boilerplate every story copies. Built-in events take event declarations and subject shapes out of the writer's first lesson.

- **Saves:** four declarations per story, one concept in lesson 1; `event` stays only if games need their own (D6)
- **goals.md:** edits round-5 change 1 (pending)
- **From:** [minimal/fixed-host-events](minimal/REVIEW.md), [concepts/builtin-events](concepts/REVIEW.md), [prior-art/plugin-ships-events](prior-art/REVIEW.md)

Before and after (minimal):

```
event talk(actor)
event near(actor) bark
event enter(actor)
event use(actor, Goods)
```

```
// nothing: `on` names one of talk, near, enter, use
```

### A6. Define a visit in one sentence; anchor `.this_visit` to its own area

'Visit' carries seven rules and is never defined in one place. `pepper_price` reads `wren_stall.haggle.this_visit`, which is always 0 outside Wren's stall because the count is taken against whatever area is current. If D1 picks once per visit, `.this_visit` can go entirely (concepts).

- **Saves:** a hidden dependency on the current area
- **goals.md:** rewords Screenplay+ change 10 (pending)
- **From:** [locality/define-visit-anchor-this-visit](locality/REVIEW.md), [concepts/drop-this-visit](concepts/REVIEW.md)

Before and after (locality):

```
formula pepper_price = @max(5 - 2 * wren_stall.haggle.this_visit, 1)
oskar: | Wren's asking {pepper_price} for pepper today.   (always 5 today)
```

```
formula pepper_price = @max(5 - 2 * wren_stall.haggle.this_visit, 1)
oskar: | Wren's asking {pepper_price} for pepper today.   (the price of Wren's latest visit)
```

### A7. Small cuts: drop `fixed`, `mod` becomes `@mod`, drop `@event_item()`

`fixed` is a formula with no inputs, and two of its four uses should be a `kind`. `mod` appears twice in 1272 lines and today behaves like Zig's `@rem`; `@mod(a, b)` settles the sign as Zig does. Nothing uses `@event_item()`; the `on` line already names the item.

- **Saves:** two keywords, one built-in
- **goals.md:** Decided questions, Namespaces: 'fixed values' leaves the list of globals (inside Screenplay+ change 8)
- **From:** [keywords/fixed-to-formula](keywords/REVIEW.md), [keywords/mod-to-builtin](keywords/REVIEW.md), [minimal/drop-event-item](minimal/REVIEW.md)

Before and after (keywords):

```
fixed DAYS = 3
fixed START_COINS = 20
fixed PEPPER = 1
fixed SAFFRON = 2
    quality spice = PEPPER
    if spice == PEPPER: 2
```

```
formula DAYS = 3
formula START_COINS = 20
kind Spice: .pepper, .saffron
    quality spice = .pepper
    if spice == .pepper: 2
```

### A8. Options whose `needs` fail reach the game flagged unavailable

Yarn, ChoiceScript (`*selectable_if`) and Dialogic let the UI grey out what the player can't afford yet. No syntax: the options signal carries `available = false`, and a project setting chooses hide or grey.

- **Saves:** nothing in the language; a common UI request answered without a workaround
- **goals.md:** none
- **From:** [prior-art/unavailable-options-flagged](prior-art/REVIEW.md)

Before and after (prior-art):

```
do pepper again ? Buy pepper for {pepper_price} {plural pepper_price: coin / coins}
    needs coins >= pepper_price
```

```
do pepper again ? Buy pepper for {pepper_price} {plural pepper_price: coin / coins}
    needs coins >= pepper_price
// unchanged; the options signal carries it with available = false
```

### A9. `shuffle` has one meaning: least recently played first

A shuffled area draws uniformly at random while a `shuffle:` row plays each line once per round. One meaning, Yarn's default, stops back-to-back repeats in barks.

- **Saves:** one of two shuffle meanings
- **goals.md:** none
- **From:** [prior-art/shuffle-least-recent](prior-art/REVIEW.md)

Before and after (prior-art):

```
area next_customer shuffle   // a uniformly random playable card (cards.md §4.5)
```

```
area next_customer shuffle   // the playable card played least recently, ties at random
```

### A10. Guide rule: name an option for what the player did

Writer W4: `needs oskar_stall.herring` reads as 'the player has a herring'. It means the option was picked, and stays true after the fish is gone. `bought_herring` says that.

- **Saves:** a common misread, no language change
- **goals.md:** none
- **From:** [writer/name-what-happened](writer/REVIEW.md)

Before and after (writer):

```
    needs oskar_stall.herring
    do herring again ? Buy a herring for 2 coins
```

```
    needs oskar_stall.bought_herring
    do bought_herring again ? Buy a herring for 2 coins
```

## Decide: the lenses disagree or only you know

### D1. How often is an option offered when it says nothing?

| Option | Lenses | For | Against |
|---|---|---|---|
| (a) once in the story (today) | prior-art keeps it | ink's `*`; prose samples 01-03 need it (16 of 18 options in 01 say nothing) | 15 of 21 game options in round 5 say `again`; a forgotten `again` on an exit makes the menu lose its way out (writer W6) |
| (b) once per visit; `once` = once in the story; `again` = every time | concepts, writer, locality | one rule for card text and options; 11 of 15 `again` and both `this_visit == 0` guards go; fixes 02's saffron bug | 01 and 03 need `once` on about 4 to 8 options; menu text no longer reprints after each pick by default |
| (c) options stay; `once` marks a one-time option | keywords, minimal | removes all 15 `again`; a forgotten word repeats an option instead of trapping the player | prose samples gain 13 `once`; two rules again (cards vs options) |

**Recommended: (b).** It is the only option that gives cards and options the same rule and the same two words, which three lenses reached independently; its failure mode is mild.
- **From:** [concepts/one-how-often-rule](concepts/REVIEW.md), [locality/option-default-per-visit](locality/REVIEW.md), [minimal/options-stay-once-marks](minimal/REVIEW.md)

Before and after (concepts):

```
do ferry again ? Ask about the ferry
    needs ferry.this_visit == 0
do again ? Leave
do gossip again ? Ask Hilde what's new
    needs gossip.this_visit == 0
do ? Ask Pip for a tip
card company side again
```

```
do ferry ? Ask about the ferry
do ? Leave
do gossip ? Ask Hilde what's new
do once ? Ask Pip for a tip
card company side again
```

### D2. Are cues checked against a list in the character header, or free words?

| Option | Lenses | For | Against |
|---|---|---|---|
| declared (today) | - | a typo is a compile error | writer W3: `(sharp)` looks free; the list sits far from the line |
| free words; the dock lists each character's cues | writer | nothing to declare; the dock flags a cue with no animation, which also catches typos | a typo becomes a new cue until someone looks at the dock |

**Recommended: free words.** The engine check (cue without an animation) catches the same typos, and the header list is the most-looked-up thing in the writer simulation.
- **From:** [writer/free-cues](writer/REVIEW.md)

Before and after (writer):

```
character wren (sharp, warm, hurt, disgusted)
    | Wren
```

```
character wren
    | Wren
```

### D3. How is the priority of an `on` list shown?

| Option | Lenses | For | Against |
|---|---|---|---|
| comma (today) | minimal, locality keep | short | writer W1: reads as a sequence |
| `or` between areas | writer | 'standoff or wren_stall' reads as 'whichever can' | `or` gets a second place; may read as random |

**Recommended: `or`.** W1 was a wrong guess about the most important line of the dispatch design, and `or` costs no keyword.
- **From:** [writer/on-or](writer/REVIEW.md)

Before and after (writer):

```
on enter(gate): standoff, square
    on talk: standoff, wren_stall
```

```
on enter(gate): standoff or square
    on talk: standoff or wren_stall
```

### D4. How is a prop (a gate, a sign) declared?

| Option | Lenses | For | Against |
|---|---|---|---|
| keep `actor`: `actor gate "MarketGate"` (today) | keywords | one word for everything on stage, matches `event talk(actor)` | `actor` has two arities |
| a character without a name line | concepts | drops `actor` | 'character gate' reads as if the gate talks |
| `prop gate`, the group is the path | minimal | no handle strings | renaming a character renames its Godot group in every scene |

**Recommended: keep `actor`.** Rename safety (handles) was a deliberate round-5 choice and the other options trade readability for one keyword.
- **From:** [concepts/prop-is-a-character](concepts/REVIEW.md), [minimal/group-is-path](minimal/REVIEW.md)

Before and after (concepts):

```
actor gate "MarketGate"
on enter(gate): standoff, square
character wren (sharp, warm, hurt, disgusted)
    | Wren
    actor "Wren"
    on talk: standoff, wren_stall
```

```
character gate "MarketGate"
    on enter: standoff, square
end character
character wren "Wren" (sharp, warm, hurt, disgusted)
    | Wren
    on talk: standoff, wren_stall
```

### D5. A running out of cards: end quietly (A2) or keep it an error?

| Option | Lenses | For | Against |
|---|---|---|---|
| end quietly, log it | concepts, writer, prior-art | no `finish` boilerplate | a wrong `needs` ends a conversation silently |
| error, plus a link check for areas that can only run out | locality | catches mistakes at link time | keeps `finish` everywhere |

**Recommended: end quietly, log it.** Writers hit the boilerplate on every conversation; the debugger log and the dock show the rare bug.
- **From:** [locality/link-error-run-out](locality/REVIEW.md)

Before and after (locality):

```
area wren_herring
card shoo
    wren: (disgusted) | Get that fish away from my saffron!
    feud + 1
end card
end area
```

```
// link error at `area wren_herring`: "nothing here offers a choice or moves,
// so the run would run out; end a card with `finish`"
```

### D6. Will any game before 1.0 need an event of its own?

| Option | Lenses | For | Against |
|---|---|---|---|
| no: drop `event` | minimal | 36 keywords | a custom trigger needs a language change later |
| yes: keep `event` for a game's own events | concepts | custom triggers stay checked | one keyword for a rare case |

**Recommended: your call.** It depends on the games planned, which only you know.

### D7. Should `area` be renamed now that the game reaches areas as conversations?

| Option | Lenses | For | Against |
|---|---|---|---|
| keep `area` | - | cards.md's pile model still holds for places | writer W2: `wren_herring` is 'Wren reacts to a fish', not a place; the showcase comments say 'conversation' 15 times |
| rename (`talk`? `conversation`?) | concepts, writer ask | matches what writers call it | `scene` clashes with Godot; `talk` is an event name |

**Recommended: your call.** A naming choice for the guide; no other proposal depends on it.

### D8. Text effects inside a line (pause, speed, emphasis)?

| Option | Lenses | For | Against |
|---|---|---|---|
| whole-line tags only (today) | - | nothing new | Yarn, Dialogic and Ren'Py all have in-line effects |
| an inline built-in, e.g. `{@pause(0.5)}` | prior-art asks | fits the `{…}` inline forms | translators see markup inside text |

**Recommended: your call.** A real gap against prior art, but no reviewer had enough evidence to push it.

## Not recommended

| Proposal | From | Why not |
|---|---|---|
| Drop `ask` and `followup`; guard cards with `needs x.ago == 0` | minimal | Its own author advises against it: it hides the sequence and loses the reading position in saves. |
| Drop `also:` rows | minimal | Writers repeat a condition, which drifts. |
| Group = path (no handle strings) | minimal | Renaming a character would rename its group in every scene. |
| `near` is the bark event | minimal | Couples an event to a behavior; A1 is more local. |
| `needs` on an area instead of the would-draw dry-run | locality (low) | Loses the standoff stepping aside by itself; A3 and D3 make the dry-run readable enough. |
| Drop `side again` | locality (low) | Folds into D1 (b) anyway. |
| Areas inside characters (`wren.stall`) | concepts, writer (both low) | Not now: revisit after D1 and A3, which remove most of the naming pressure. |
| One-line host routines without a fallback body | keywords (low) | Fallback bodies may be wanted for tests; decide when the test runner exists. |

Later, tooling only: Fountain export of conversations for table reads and voice sessions (prior-art).

## Keep

- The spoken line `wren: (sharp) | text`, `|` narration, `?` titles: no lens found a wrong guess about who says what.
- Effect lines (`feud + 1`) and `needs` lines: simpler than every prior-art tool.
- Line IDs outside the source (`lines.lock`, PO).
- Folders as namespaces; no line names a file.
- Explicit closers (`end card`), no indentation grammar.
- `with` standing where its options appear.
- `on` lines inside the character block; the `actor` handle checked against scenes.

## The lens reviews

- [keywords](keywords/REVIEW.md): Most of the 40 keywords earn their reservation: each carries a meaning that a sigil, a magic name or a rule derived from elsewhere would hide. Two can go (fixed, mod) for 38, one sits in the wrong place (bark binds an area from an event declaration in another file), and the most-typed modifier in the game story (again, 15 times, all on options) points to an option default that fits prose IF rather than game dialog. The real name cost is concentrated in kind (a likely cue), host (a likely character) and event; with, also, again and on block nothing plausible.
- [concepts](concepts/REVIEW.md): A writer must learn 58 concepts to read and write the showcase, and the costliest are hidden: eight overlapping rules with four defaults answer 'how often does this show?', the visit carries seven rules yet is never written, and a bark's restrictions live two files away from the bark. Nine proposals bring it to 45, which group into a 20-concept model learnable in 12 lessons with no forward references.
- [writer](writer/REVIEW.md): Screenplay+ Stage reads like a script: in a cold read I made no wrong guess about who says what, and the tavern's argument was easy to write. Its cost is in when things play and end. Eight wrong guesses and 31 look-ups came mostly from defaults that no line shows: options used up for good, `finish` required in conversations but forbidden in barks, cues declared far from the line, and `on` lists that read as sequences. Fix those defaults and a writer's first level stops depending on the manual.
- [locality](locality/REVIEW.md): Inside a card or a character block Screenplay+ Stage is mostly local: keyword-led lines, `with` standing where its options appear, answers in the character's block, lexical lookup with no shadowing. The non-local behaviour sits in round 5's dispatch layer (any-actor `on` lines, `bark` declared on the event, the would-draw dry-run, barks that may change state under a waiting menu) and in two defaults that the story's own comments keep explaining: options used up for good, and `this_visit`/'visit' measured against whatever area is current. Seventeen of the story's comments exist only to explain a rule the line doesn't show.
- [prior-art](prior-art/REVIEW.md): Against Ink, Yarn Spinner, Dialogic, Twine, ChoiceScript, Ren'Py and Fountain, kreate is already the simplest at effects, once-only options, localization and engine linking, and ties on spoken lines, choices and multi-speaker scenes. It is clearly worse at nested choices (every other tool asks in place; kreate needs a named followup card) and at the first step (12 lines and 8 keywords for a talkable NPC against Yarn's 4 lines), and its bark pattern is four times longer than Yarn's line groups. The cheapest gains are an ask … end ask block, writing barks as a variation row, and ending a run when nothing is left to draw.
- [minimal](minimal/REVIEW.md): Stage Mini tells the whole showcase with 35 keywords (the showcase alone needs 26) and 31 concepts against Stage's 40 and 35, with identical text and one edge-case behaviour change. As a package it is shorter, not better: dropping `ask` and `also` moves work and hidden sequencing onto writers. Without those two, the rest (options stay unless `once`, fixed host events, one `on` form, group = path, no `@event_item`) is a better Stage at 38 keywords.
