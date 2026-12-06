# Round 6 review: the writer lens

**Lens.** I judge Screenplay+ Stage as a game writer who has never programmed. I read the
round-5 story cold, then wrote a new level from the drafts alone, and counted every wrong
guess, look-up and remembered rule.

Checked by reading only: no parser exists. The log of both passes is in
[FRICTION.md](FRICTION.md). The new level is [tavern/tavern.krt](tavern/tavern.krt), and the
same level under P1, P2, P3 and P6 is [tavern/tavern_proposed.krt](tavern/tavern_proposed.krt).

## Numbers

- **Pass 1: 8 wrong guesses** in 420 lines of market, harbour and Pip. Five come from rules
  that live in no line of the script: the `on` priority list, "ran out", the shape rule,
  `ago`, and "area means place". Three were wrong even with the tutorial comments right
  beside them: `(sharp)` is a declared cue, `oskar_stall.herring` is an option history, and
  a plain option is gone for good. The comments carried about a dozen more guesses; a
  colleague's real script would not have them.
- **Pass 2: 31 look-ups** while writing a 224-line tavern: 27 in drafts, 4 copied from
  examples. Ten were about **when something plays or ends**, six about names and paths,
  four about the game side.
- **10 rules remembered from elsewhere.** Three of them fail silently: a replaying event
  without `once`, a menu's way out without `again`, and `.times` off by one.

The script reads well; what a line *says* is rarely the problem. What goes wrong is *how
often* a line plays and *when a conversation ends*. Those are decided by defaults the line
doesn't show. P1, P2 and P4 target that.

## Findings, ranked by how often a writer hits them

### P1. Options play once per visit, like passages (every menu option)

A plain option is used up **for good**; a passage plays **once per visit**. So a menu needs
`again` on nearly every option. In the round-5 story 15 of 22 titled options say `again`,
and "once per conversation" takes a name plus a `needs … this_visit == 0` line. Forgetting
`again` on a way out ("That's all") is silent until a later visit. Then the menu has no
exit, and if nothing else is offered, the story "ran out", a run-time error. This was wrong
guess W6 and remembered rule R4.

Before (harbour.krt 36–37, 57, 64; market.krt 282–283):
```
    do ferry again ? Ask about the ferry
        needs ferry.this_visit == 0
    do ? Show the gull feather
        needs mara.trust >= 2
    do again ? Leave
    do gossip again ? Ask Hilde what's new
        needs gossip.this_visit == 0
```
After:
```
    do ? Ask about the ferry
    do once ? Show the gull feather
        needs mara.trust >= 2
    do ? Leave
    do ? Ask Hilde what's new
```

- **Rule.** "An option can be picked once per visit to its area; `again` lets it be picked
  again in the same visit; `once` makes it once in the whole story." One rule for cards and
  options: everything plays once per visit unless it says `again` or `once`.
- **Saves.** In the round-5 story, 10 of 15 `again` (only pepper, haggle, herring, roll and
  wave keep it), both `this_visit` lines and two option names. It adds 2 `once` (the
  feather, Pip's tip). `this_visit` stays for formulas (`pepper_price`) and leaves the
  writer's path. In the tavern, `again` goes from 5 to 2 and `once` is added on 3. No
  new state: options already keep the visit of their last pick (Screenplay+ §1.4).
- **Costs.** `once` gains a third place (card, variation, option). Exploration stories with
  re-entered rooms need `once` where an option must never return: by reading, about 4 to 8
  in 01 and 03 (most of 03's are already guarded by `needs … has`). In 02 the customer's
  "Offer a discount" becomes once per customer, not once in the game; probably closer to
  the intent, though ink's once-only choice was once per game.
- **Why the default flips this way.** A missing mark under P1 replays an option next visit,
  which is visible in a playtest and harmless in saves. A missing `again` today removes the
  option forever, out of sight, and saved games keep that.
- **goals.md.** None; cards.md §4.7 and Screenplay+ §1.6 change. A cheaper fallback, "an
  option ending in `finish` or `go` stays", fixes only the exit trap and adds a hidden rule.

### P2. A conversation ends when nothing is left to show (every answer area without a menu)

Today an answer area whose last card has no menu must end in `finish`, or the next step
draws nothing and the story "ran out", a run-time error (cards.md §8.3 step 1, §11.3). A
bark area must **not** say `finish` (round5 C4). The same last line is required in one kind
of area and an error in the other. No comment in the story says so (W5, R2).

Before (market.krt 188–192; the same in tavern.krt `smoke`, `dark`, `hand_over`):
```
card shoo
    wren: (disgusted) | Get that fish away from my saffron!
    feud + 1
    finish
end card
```
After:
```
card shoo
    wren: (disgusted) | Get that fish away from my saffron!
    feud + 1
end card
```

- **Rule.** cards.md §8.3 step 1, "If nothing is playable, the story has run out, a
  run-time error", becomes "If nothing is playable, the run ends, as at `finish`." `finish`
  keeps one job: ending from inside a menu, or cutting a visit short (`bottle` in the
  cellar).
- **Saves.** One rule and the bark/conversation asymmetry. Lines: 2 of 8 `finish` in the
  round-5 story (`shoo`, the end of `face_off`), 4 of 8 in the tavern. Barks and answers now
  end the same way.
- **Costs.** A card whose `needs` fail by mistake ends the conversation quietly instead of
  failing loudly. The debugger log and the dock's Try already say why each area was skipped;
  they would add "run ended: nothing left in `standoff`". The stand-alone reader also ends
  quietly; 01–03 end with `finish` anyway.
- **goals.md.** None. "Ran out" leaves cards.md §11.3.

### P3. Cues are words, not declarations (every line with a mood)

`wren: (sharp) | …` reads like a screenplay parenthetical, so a writer writes `(amused)`
or `(quietly)` on the fly. Each one is a compile error until it is added to the header
four to forty lines up (W3, R1). While writing the tavern I went back three times. The
header list also doesn't say what the dock already knows better: which cues have an
animation.

Before (market.krt 137):
```
character wren (sharp, warm, hurt, disgusted)
    | Wren
```
After:
```
character wren
    | Wren
```

with every spoken line unchanged.

- **Rule.** A cue is any name after the speaker. The link collects each character's cues,
  at most 16 (an error past that, as now). The dock's Cast row lists them with line counts
  and animation status, for example "sharp 4 ✔, warm 3 ✔, sahrp 1 ✘ no animation", as
  information.
- **Saves.** The rule "a cue must be in the header", a trip up the file per new mood, and
  the header's cue list. Locality: a line's cue is decided at the line.
- **Costs.** A typo is a new cue, not a compile error. It shows in the dock, in the
  Inspector's ✘ for a cue with no animation (round5 §8), and in the voice director's unit.
  Screenplay+ counted "a misspelt cue is a compile error" as a gain; this gives it up.
- **Alternative.** Keep the check and have the language server offer "Add `amused` to wren's
  cues". That is cheaper to adopt but keeps the rule elsewhere.
- **goals.md.** None (round3/dialogs B2, Screenplay+ §1.1).

### P4. `ask` may be a row of a card (every "NPC asks, then the scene goes on")

The most common shape in NPC dialog is a question, the player's answer, and a shared
continuation. Today that takes an untitled `do` as a wrapper. The Screenplay+ draft itself
calls this "a trick" (I7, unsure item 4), and pass 1 couldn't read it without the comment.

Before (market.krt 101–114):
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
```
After (with P2):
```
card face_off once
    needs feud >= 3
    | Wren and Oskar both came out from behind their stalls and planted themselves in front of you.
    wren: (sharp) | You've bought from both of us. So say it.
    oskar: (booming) | Go on. Whose stall is the better one?
    ask take_sides
    | Old Hilde pushed between them with a tray of buns.
    hilde: (stern) | Enough, the pair of you. Eat something. You too, child.
    feud = 0
end card
```

- **Saves.** The fallback-as-wrapper pattern (fallbacks stay for their own use), a level of
  indentation, and 3 lines here.
- **Costs.** The saved form widens: a waiting ask may belong to a card (its path plus the
  ordinal of its `ask` rows) as well as an option. Same scheme, same patch rule.
- **goals.md.** Screenplay+ change 13 (pending), "the option that asked carries on after the
  answer" → "the card or option that asked carries on after the answer".

### P5. Say the priority in the `on` line (every character with two conversations)

`on talk: standoff, wren_stall` reads as a sequence: first the standoff, then the stall. It
means "the first that has something to say" (W1). The comma hides the rule; the line can
say it.

Before (market.krt 40, 141):
```
on enter(gate): standoff, square
    on talk: standoff, wren_stall
```
After:
```
on enter(gate): standoff or square
    on talk: standoff or wren_stall
```

- **Saves.** One misreading per `on` line, and the rule moves to the line.
- **Costs.** `or` gets a second place, though with its own meaning: like a short-circuit
  `or`, the first that holds wins. There is no new keyword and the grammar stays LL(1)
  (`path { "or" path }`). An alternative is `else`, which reads "otherwise" but sits oddly
  mid-line.
- **goals.md.** Round 5's change 2, which edits pending Screenplay+ change 9: "`on e(g): a,
  b` the areas that answer" → "`on e(g): a or b` the areas that answer, the first that has
  a card".

### P6. Name options for what the player did (every cross-reference)

`needs oskar_stall.herring` reads as "the player has a herring" (W4). It means "the option
`herring` was picked at least once, ever". The same word is also the item `.herring`, and
in Wren's stall `pepper` names an option, an item and (in `pepper_price`) a formula.

Before (market.krt 159, 226):
```
    needs oskar_stall.herring
    do herring again ? Buy a herring for 2 coins
```
After:
```
    needs oskar_stall.bought_herring
    do bought_herring again ? Buy a herring for 2 coins
```

- **Rule.** A guide rule, not a grammar rule: name an option for what the player did, in
  the past tense. The editor's hover on a history read says "picked 'Buy a herring' at least
  once".
- **Saves.** A misreading, and the clash of one word across three namespaces.
- **Costs.** Longer names. Nothing in the language enforces it.
- **goals.md.** None.

### P7. A character may hold its conversation areas (every character; low confidence)

Each character needs conversation names that aren't its own: `wren_stall`, `talk_mara`, and
in the tavern `bar`, `fenn_table`, `fenn_cider`, `ida_table` and `ida_calls`, five names
for three people. The `on` line in the block points outside the block.

Before (market.krt 137–141, 148):
```
character wren (sharp, warm, hurt, disgusted)
    | Wren
    actor "Wren"
    on talk: standoff, wren_stall
end character
area wren_stall
```
After:
```
character wren
    | Wren
    actor "Wren"
    on talk: standoff or stall
    area stall
    …
    end area
end character
```

- **Saves.** The naming workaround (Screenplay+ downside "conversation areas still need
  names distinct from their characters"). Wren's block holds all of Wren.
- **Costs.** One more nesting level, so option rows sit at 16 columns. Screenplay+ §2 note 10
  rejected this ("nest areas in characters"). Shared beats such as the standoff stay outside.
  Paths become `market.wren.stall`.
- **goals.md.** Screenplay+ change 8 (pending), "A character's qualities, cues and side
  cards share the character's scope" → "… qualities, cues, side cards and areas …".

### Smaller findings

- **`else:` after `shuffle:`** (market 54–56) reads as a fallback. It's rare in dialog, and
  `{shuffle: a / b}` covers most uses. Keep it.
- **`.ago` names no unit** (W8): it counts picks since the conversation began. It's used
  once, so leave it to the hover.
- **Items belong to the root.** `event use(actor, Goods)` takes the root kind, so `.cider`
  means editing story.krt (R5). There is no `take` beside `give` either. That's content, not
  language, but every fetch quest hits it.
- **A one-time event without `once` replays silently** (R3): the cellar gives a cider on
  every trip. This is Screenplay+'s known downside, and P1 doesn't worsen it.
- **The tutorial comments did the teaching** (about a dozen guesses). The editor should
  show the derived rules inline: ‹once per visit›, ‹once for good›, ‹first that answers›.
- **`actor hatch "CellarHatch"`** reads as a person (round5 unsure 1). It's mild: keep one
  word.

## Keep

- **`wren: (sharp) | …`, `|` and `?`.** A voice director follows the quarrel and the tavern
  argument without the manual; pass 1 had no wrong guess about who says what.
- **`on` lines in the character block**, **`needs` lines and one-row `if`**: all read as
  English and were guessed right.
- **`end card`, `end area`, `end character`.** They give a 300-line file an outline.
- **Root names resolve everywhere.** `coins`, `harbour.pip.wave` and `taproom.times == 2`
  were the easy part of the tavern.

## Questions for the maintainer

1. **P1:** may options change from "once for good" to "once per visit, `once` for good"?
   It changes 02's discount to once per customer and needs `once` on a few options in 01
   and 03.
2. **P3:** do cues stay compile-checked (safety), or become free words that the dock lists
   (writer)? Or keep the check and add an LSP quick-fix?
3. **P2:** should running out of cards end a run quietly, logged, or stay a run-time error
   that catches a bug?
4. **Items:** may a level add its own items to `Goods` (or may `use` take any item), and
   should the root ship `take` beside `give`?
5. **Areas:** is an area still "a place"? In round 5 most are conversations. If not, the
   writer's guide needs new words, and P7 becomes more natural.
