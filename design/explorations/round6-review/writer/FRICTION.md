# Writer friction log, round 6

Checked by reading only: no parser exists, so every "works" or "error" below follows
the rules as the drafts write them, not a run.

The persona is a game writer who has never programmed. They have read screenplays and
maybe some ink, and they know what a game menu looks like.

## Pass 1: reading cold

**Method.** I read `round5/story/market/market.krt`, then `harbour/harbour.krt` and
`harbour/pip.krt`, before any DRAFT.md. I wrote each guess to a scratch file before
opening the drafts. The comments in these files are a tutorial: a colleague's real script
would carry far fewer. So each row says whether the guess held **with** the comment, and
what I would have guessed **without** it. Then I checked every guess against round5
DRAFT.md, Screenplay+ DRAFT.md and cards.md §4.7, §8.

### Wrong guesses

| # | Line | My guess | What the drafts say | Comment saved me? |
|---|---|---|---|---|
| W1 | market 40 `on enter(gate): standoff, square`; 141 `on talk: standoff, wren_stall` | Both play, in that order: the standoff, then the square. | Only the first area that has a card to draw plays (round5 C3). It is a priority list. | Yes, the comment at 37 says so. Without it, wrong. |
| W2 | market 49 `area square`, 97 `area standoff`, 186 `area wren_herring` | An area is a place in the world. | cards.md §1 and its writer's guide (§17) say "a place". In round 5 most areas are conversations or event answers. `wren_herring` is "Wren reacts to a fish". | No. The word keeps saying "place". |
| W3 | market 63 `wren: (sharp) \| …` | `(sharp)` is a free parenthetical for the voice actor, as in a screenplay. I could write `(quietly)` on any line. | A cue must be one of the cues in the character's header (round3 dialogs B2, "a cue the character lacks" is a compile error). It is also the name of an animation (round5 A1). | No. The comment at 134–135 says cues are animation names, not that they must be declared. |
| W4 | market 159 `needs oskar_stall.herring` | The player carries a herring. | The option named `herring` was picked at least once, ever (Screenplay+ §1.4). It stays true after the fish is eaten, sold or held out to Wren. | No. The comment ("what was bought at Oskar's") fits both readings. |
| W5 | market 191 `finish` as the last row of `shoo`; 113 at the end of `face_off` | A conversation ends when its last card has played, so `finish` there is only for clarity. | Without it the next step draws nothing: "the story ran out", a run-time error (cards.md §8.3 step 1, §11.3). In a bark area `finish` is a compile error instead (round5 C4). | No comment says so anywhere. |
| W6 | pip 38 `do ? Ask Pip for a tip`; harbour 57 `do ? Show the gull feather` | A plain option is offered again next time, or at worst once per conversation. | Once for good, in the whole story (cards.md §4.7). Pip's tip is gone forever after one pick. | Harbour's comments at 44 and 56 say so. Market has no such comment, and I read it first. |
| W7 | harbour 33 `card chat` | After a pick the story moves on to the next card. | A card with options comes back after every pick (Screenplay+ §1.6). | Yes, comment at 32. Without it, wrong. |
| W8 | harbour 67 `if talk_mara.ago > 2` | "More than two visits ago", or a time. | The number of picks since this conversation began, the nested answer and this pick included (Screenplay+ §1.8). | Yes, comment at 65. Without it, wrong. `ago` names no unit. |

Eight wrong guesses. Five of them (W1, W2, W5, W7, W8) are rules that live in no line of
the script: the priority rule, the run-out rule, the shape rule, and the word `ago`. Three
(W3, W4, W6) were wrong even with the tutorial comments next to them.

### Could not tell without the manual or a comment

| Line | What I couldn't tell |
|---|---|
| market 28 `kind Side: .undecided, …` and 31 `quality sided = .undecided` | What ties `sided` to `Side`. The value's type comes from its first value (goals, Departures). |
| market 44–45 `host routine leave_market` / `end routine` | What an empty block does. It is a hook the game fills; the empty body runs when no game does (round5 §4.4). |
| market 77 `with harbour.pip.at_market` | That Pip's narration and option join this menu. |
| market 107 a bare `do` | That an untitled option runs by itself (a fallback). The comment explains it; the Screenplay+ draft calls it a trick (I7). |
| market 138 `\| Wren` inside the character | Whether it is her name or a line she says. Only harbour's comment says it is the name. |
| market 146 `formula pepper_price = @max(5 - 2 * wren_stall.haggle.this_visit, 1)` | All of it. Left to a technical collaborator by design. |
| market 166 `needs coins >= pepper_price` | Whether a poor player sees the option greyed out or not at all. It is hidden (cards.md §8.3 step 5). |
| market 167 `coins - pepper_price` | Where `coins` comes from. It is in story.krt. |
| market 165/168 `do pepper …`, `give(.pepper)`, `pepper_price` | That one word names three different things: an option count, an item, a formula. |
| market 173 haggle line shows `{pepper_price}` | Whether the price shown is before or after this haggle. After: the count goes up before the rows run (cards.md §8.3 step 6). |
| market 241 `area oskar_calls shuffle` vs 54 `shuffle:` | Same word, two levels: a random card per visit, or a random line. Consistent, but not obvious. |
| market 267 `///` vs `//` | That one more slash makes a comment into a note for the translator. |
| market 282–283 `do gossip again` + `needs gossip.this_visit == 0` | It means "once per conversation". It reads as "always … but only if never this time". |
| harbour 52 `/// Nautical and curt; …` | Which line it belongs to. I guessed the line above, which is right (Screenplay+ §1.2). |
| pip 25 `card on_pier side` | What "side" means. |

### Right guesses

`|` is narration, and `name: |` is a spoken line. `feud + 1`, `once` and `needs` all meant
what I guessed. `if … / else if … / else` on one-line rows read right, as did `ask` plus the
lines after it ("whatever they answered, this follows"). `{stopping:}` and `{cycle:}` were
right because I know ink. `also:` belongs to the `if` above it. `…` in Pip's line is
literal text. `followup` cards are used only by `ask`.

## Pass 2: writing the tavern

**Task.** A tavern with Bruna (the bartender) and two patrons, Old Fenn and Ida. The level
has a fetch quest: Fenn's cider is in the cellar. One choice changes how Fenn treats the
player: give the cider freely, or charge two coins. Fenn and Ida argue while the player
watches. There is a line for the second visit only, a bark from Ida, and cross-level
references to `coins` and to Pip's wave.

Result: [tavern/tavern.krt](tavern/tavern.krt), 224 lines, 143 of them neither comment nor
blank. The same level under this review's proposals is in
[tavern/tavern_proposed.krt](tavern/tavern_proposed.krt).

### Look-ups: 31

S is a look-up in a draft or spec. E is copying a pattern from an example file without
being sure of the rule.

| # | Kind | What I needed | Where |
|---|---|---|---|
| 1 | S | Where the level file goes and what to call it | round5 §7.4 |
| 2 | E | The order of lines in a character block | market 137–143 |
| 3 | S | May `quality` sit between `actor` and `on`? (Fenn has both) | round5 §2.7 grammar |
| 4 | S | Must a cue be declared? (yes, else a compile error) | round3/dialogs NOTES B2 |
| 5 | S | Can a handle have a space ("Tavern Door")? No: `[A-Za-z0-9_]` | round5 A3 |
| 6 | S | Can the prop and its area both be called `cellar`? No: a prop shares the folder scope with areas | round5 A2 |
| 7 | S | The syntax `on enter(door): taproom` | round5 C2 |
| 8 | S | Which events exist; does `enter` work for a door? (only if it's an Area2D) | story.krt, round5 §2.4 |
| 9 | S | Does a conversation end by itself? (no: "ran out" is an error, so `finish`) | cards.md §8.3, §11.3 |
| 10 | S | A passage plays once per visit; the quarrel needs `once` | Screenplay+ §1.6 |
| 11 | S | Does `.times` count the current visit? (yes, so `== 2`) | Screenplay+ §1.8, harbour 23 |
| 12 | E | May I read `taproom.times` inside `taproom`? (a bare self-name is an error) | harbour 26 does it |
| 13 | E | Kind syntax with dots and commas | market 28 |
| 14 | S | A quality inside a character; its path `fenn.mood` | Screenplay+ §1.3, harbour 16 |
| 15 | S | `use` takes only Goods: `.cider` must go into story.krt | story.krt, round5 C1–C2 |
| 16 | S | How to take an item away: no `take`; declare a host routine, ask the programmer | round5 §4.4 |
| 17 | S | What an empty `host routine` body means | round5 §4.4, 02_market_days |
| 18 | S | An option's name is a history; its path skips the card (`fenn_table.asked`) | Screenplay+ §1.4, market 159 |
| 19 | S | A plain option is once for good; `again` keeps it | cards.md §4.7, Screenplay+ §1.6 |
| 20 | S | Word order `do NAME again ?` | cards.md §4.7 |
| 21 | S | A broke player: is "Play a hand" hidden or greyed? (hidden) | cards.md §8.3 step 5 |
| 22 | S | Is `once` allowed on a card with options? (the table is ambiguous; only `again` is an error) | Screenplay+ §1.6 |
| 23 | S | Path to Pip's option from another level: `harbour.pip.wave` | Screenplay+ §1.10, I11 |
| 24 | S | Bark rules: no move, so no `finish` | round5 C4 |
| 25 | S | `near` is a bark event; the scene needs a `kreate_near` Area2D | story.krt, round5 §2.4 |
| 26 | S | May I read `caught` bare in its own area, from another option? | Screenplay+ §1.4 |
| 27 | S | A `///` after the name line is the character's note | Screenplay+ §1.2 |
| 28 | S | `coins + 2` is fine; `coins + 2 - 1` is an error (one term) | Screenplay+ §1.3 |
| 29 | S | What if the player clicks Bruna during the quarrel? (busy, dropped) | round5 C5 |
| 30 | S | Do I need `ask` for the hand-over choice? (no: options in the card) | Screenplay+ §1.5, I7 |
| 31 | E | The one-line `if …: fenn: (warm) \| …` with `else if` | market 152–154 |

27 spec look-ups and 4 pattern copies. Ten were about *when something plays or ends* (9,
10, 11, 19, 21, 22, 24, 29, 30, and 12 in part). Six were about *names and paths* (6, 12,
18, 23, 26, 28). Four were about *the game side* (8, 15, 16, 25).

### Rules I had to remember from elsewhere

| # | Rule | Where it bit | Cost of forgetting |
|---|---|---|---|
| R1 | Declare a cue in the character header before using it. | I went back up three times, for `angry`, `sly` and `flustered`. | Compile error, far from the line. |
| R2 | End every answer area that has no menu with `finish`, but never write `finish` in a bark. | `taproom`, `cellar`; `ida_calls` must not have it. | Run-time error ("ran out"), or a compile error in a bark. |
| R3 | A one-time event in a revisited area needs `once`. | `quarrel`, `bottle`, `hand_over`. | Silent. Without `once` on `bottle`, every trip to the cellar gives another cider. |
| R4 | A plain option is used up for good, so a menu's way out needs `again`. | "That's all", "Leave him to his thoughts", "Leave the table". | Silent at first. Next visit the menu has no way out. A broke player with Bruna's other options used up gets no menu at all, the step draws again, nothing is left, and the story "ran out", a run-time error (cards.md §8.3 step 5, then step 1). |
| R5 | New items go into `kind Goods` in story.krt. | `.cider`. | Link error at `on use(.cider)`. |
| R6 | A prop's name and an area's name share one scope. | `cellar` became `hatch`. | Link error. |
| R7 | Option names live in the area, not the card, and in the character for side cards. | `fenn_table.asked`, `harbour.pip.wave`. | Link error. |
| R8 | `.times` includes the current visit. | `taproom.times == 2`. | Silent: off by one visit. |
| R9 | `=` sets and `==` compares. | `fenn.mood = .grateful` three lines from `fenn.mood == .grateful`. | A parse error either way, by the grammar (a row takes `=`, a condition takes `==`). It's caught, but it's one more look-up. |
| R10 | Items take a dot, qualities don't. | `.grateful`, `.cider`. | Link error ("unknown name grateful"). |

### Typo-prone constructs

- `fenn: (warm) | text`: four marks in a row (`:`, `(`, `)`, `|`). Drop the `|` and the text
  is read as code. Drop the `:` and `fenn` is an effect row.
- `do caught ? …` against `do again caught ? …`: the name must come before `again`.
- `on use(.cider)` against `on enter(hatch)`: a dot or none, by whether it's an item or a prop.
- `actor "Fenn"` inside a character against `actor hatch "CellarHatch"` outside: two forms.
- `end card`, `end area`, `end character`: a missing `end area` is reported at the next
  `area`, far from the mistake.
- `needs not caught` against `needs caught == no`: both are right, and the writer doesn't
  know which is house style.
- `ida_table.caught` in `hello` but bare `caught` in `table` (my own file does both): both
  resolve, so nothing pushes toward one form.

### Places where something simple was hard

- **"That's the end of this conversation."** Say it with `finish`, but only in areas
  without a menu, and never in a bark (R2).
- **"Take the cider out of the bag."** No word for it. I declared a host routine and left
  a note for the programmer.
- **"(under his breath)".** A parenthetical takes one declared word. A real direction has
  to go into a `///` note after the line, which is meant for translators.
- **"Fenn remembers what I did."** I needed a kind at folder scope (a character can't hold
  one), a quality in the character, and a three-way `if` in `hello`. That is fine, but the
  option history (`fenn_cider.…`) could have said it too, so there are two ways to choose
  from.
- **"First the argument, then the room."** One area with ordered cards. Two areas can't
  follow each other from one `on` line, because the list is a priority list (W1).
- **"Fenn's conversation."** It needs a name that isn't `fenn`: `fenn_table`, plus
  `fenn_cider` for the hand-over. That makes five conversation names for three people.
- **"A drink costs coins"** was easy: `coins` resolves from any level.
- **"Only the second time"** was easy: `needs taproom.times == 2`.
