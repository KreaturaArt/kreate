# Round 6, minimal lens: Stage Mini

**Lens.** Cut Screenplay+ Stage down to the smallest language that still tells the showcase
story with the same text and the same player-visible behaviour, then check whether the cut
version is better or only shorter. Every cut is listed with what it did, what does it now, and
what behaviour changed.

Checked by reading only: no parser exists. The rewrite is in [story/](story/), the same layout
as round 5: [story.krt](story/story.krt), [harbour/harbour.krt](story/harbour/harbour.krt),
[harbour/pip.krt](story/harbour/pip.krt), [market/market.krt](story/market/market.krt),
[l10n/lines.lock](story/l10n/lines.lock). Text and title lines were compared with round 5 by a
sorted diff: identical, except that "Think on it." is now written twice (B2).

## 1. Numbers

| | Stage | Stage Mini |
|---|---|---|
| Keywords in the language | 40 | **35** (−`event` −`bark` −`ask` −`followup` −`also`; `actor` → `prop`) |
| Keywords the showcase uses | 32 | **26** (the floor: a showcase-only language) |
| Concepts (list below) | 35 | **31** |
| Keyword tokens in the story's code lines | 240 | 211 |
| `again` written in the story | 15 | 0 |
| Non-comment lines (4 files) | 228 | 219 |
| goals.md changes on top of today's file | 15 (Screenplay+ 13, Stage 2) | 13 |

Concepts counted (Stage): folders and paths, character, spoken line, quality, fixed, kind and
items, formula, routine and host routine, area, card, the shape rule, `once`/`again` cards,
options and fallbacks, option once-for-good vs `again`, `needs`, histories (`times`, `ago`,
`this_visit`), conditional rows, `also` rows, variations, shuffled area, `plural`, `go` and
`finish`, `ask` with its waiting question, side cards and `with`, `@` built-ins, tags and notes,
actor handle, prop, offstage, event declarations, `on` and the answer pile, would-draw
dispatch, bark, busy, event item. Mini drops `also`, the waiting question, offstage and the
event item; it shrinks event declarations to a fixed table and the answer pile to one line.

## 2. Stage Mini in one page

**Keywords (35).**

| Group | Words |
|---|---|
| Structure | `area` `card` `end` `do` `say` `with` `needs` |
| Declarations | `quality` `character` `formula` `routine` `host` `fixed` `kind` `prop` |
| How often | `once` `again` `side` |
| Rows | `if` `else` `go` `finish` `stopping` `cycle` `shuffle` |
| Text | `plural` |
| Conditions and values | `and` `or` `not` `has` `lacks` `mod` `yes` `no` |
| Events | `on` |

Not keywords: the four events `talk` `near` `enter` `use` (looked up only after `on`), the
members `times` `ago` `this_visit`, `@` built-ins.

**Line forms.** Every code line starts with a keyword, a path or a sigil (k = 1), as in Stage.

```
// folder scope
quality NAME = EXPR                      fixed NAME = EXPR
kind NAME: .a, .b                        formula NAME[(p, …)] = EXPR
[host] routine NAME[(p, …)] … end routine
area NAME [shuffle] … end area           // quality lines, then cards
character NAME [(cue, …)] … end character // `| Name`, tags, `///`, quality, side cards
prop NAME                                // a scene node the story names; group = its path
on EVENT(ACTOR [, .item]): AREA {, AREA} // EVENT: talk near enter use; near is a bark
// in an area or character
card NAME [once | again | side [again]] … end card
    needs COND
    with PATH {, PATH}
    do|say [NAME] [once] ? TITLE         // stays unless `once`; `do` alone is a fallback
// rows
| text                 # tag             /// note
SPEAKER: [(cue)] | text
PATH = EXPR            PATH + TERM       PATH - TERM
PATH(args)             @builtin(args)
go AREA[(name = EXPR, …)]                finish
if C: ROW              else if C: ROW    else: ROW
stopping|cycle|shuffle|once: ROW         else: ROW
// inside text
{EXPR}  {if C: a / b}  {stopping|cycle|shuffle|once: a / b}  {plural N: one / other}
```

```ebnf
top    = … | prop | answer .                       (* Screenplay+'s top, plus *)
prop   = "prop" IDENT .
answer = "on" IDENT "(" path [ "," DOT_NAME ] ")" ":" path { "," path } .
option = ( "do" | "say" ) [ IDENT ] [ "once" ] [ PROMPT { TAG } ] { needs } { row } .
```

Largest k stays 2 (option name vs fallback row), as in Stage. No new token or sigil.

## 3. The cuts

M1–M6 ranked by value; M7 and M8 cost more than they save; M9 is housekeeping. Each: Stage →
Mini; behaviour; saves; costs; goals.md.

**M1. Options stay by default; `once` marks a one-time option.** Stage: an option is used up
when picked unless it says `again`. Mini: it stays unless it says `once`, the word and meaning
a card already has. Behaviour: none ("Pay the fare" hides by `needs not ticket`; "Show the
gull feather" and "Ask Pip for a tip" say `once`; the standoff's answers sit in a `once` card).

```
do again ? Back to the square                // Stage, wren_stall.counter
do ? Back to the square                      // Mini
```

Saves 15 `again` in the story for 2 `once`. Costs: a one-time option written without `once`
repeats, which a playtest shows at once; Stage's failure is a soft lock (an exit without
`again` vanishes, the next visit can't end). goals: none (optional, Screenplay+ change 12
appends "An option stays unless it says `once`.").

**M2. The four events are the plugin's; nothing declares them.** Stage: four `event` lines in
story.krt, a subject grammar (`actor`, a kind), a shape check after each link. Mini: `on`
names one of `talk near enter use`, whose shapes the compiler knows. Behaviour: none. Lost:
game-specific events (`market.bell`), the `Goods` restriction on `use`. goals §5.1 ("added
only when a dialogue use case needs it") argues for it: no sample or showcase line has an
event of its own. Saves 1 keyword, 4 lines, the subject grammar, the shape check. goals:
Stage change 1, "(…, areas, characters, props, events)" → "(…, areas, characters, props)".

**M3. One `on` form, at folder scope, actor in parentheses.** Stage: `on` in a character
(subject implied), or at folder scope for a prop or any actor (the fallback); a folder-scope
line naming a character is an error; lines join by specificity (actor+item, actor+kind,
any+item, any+kind). Mini: one form; the one matching line is the list. Behaviour: none.
Lost: the fallback and kind keys (`.Goods`), both unused.

```
    on use(.herring): wren_herring           // Stage, inside `character wren`
on use(wren, .herring): wren_herring         // Mini, with the level's other `on` lines
```

Saves a form, an error rule, the join order. The level's `on` lines stand together as a cue
sheet: where the standoff cuts in is one place, not three blocks (Stage con 2). Costs: what
Wren answers is not in Wren's block; a character split into its own file doesn't take its
`on` lines along by itself. goals: none (Stage change 2's wording fits).

**M4. `bark` goes: `near` is the bark event.** Stage: a flag on an event declaration. Mini:
`near` always barks; the bark-area checks stay. Behaviour: none. Saves 1 keyword. Costs:
nothing in the story says `near` barks. Only with M2 (no declaration left to carry it).
Alternative, more local than Stage: `area oskar_calls shuffle bark`.

**M5. A character's group is its path; `actor STRING` goes; props say `prop`.** Stage: three
names per character (`wren`, `| Wren`, `actor "Wren"`), handle rules (1–64 bytes, unique),
offstage without `actor`. Mini: the node is the one in group `market.wren`; with no node in the
scene, lines go to the box (offstage is now a fact of the scene). `actor gate "MarketGate"` →
`prop gate` (group `market.gate`): with characters gone, `actor` would only mean "prop".
Behaviour: none. Saves 5 lines, the handle, offstage, a lock column; Link writes no line.
Costs: renaming a character or moving it to another level changes its group; the lock keeps
the ID, so the plugin can offer [Rename group] (Stage's flow for a changed handle), but it is
a scene edit Stage avoided. Designers type `market.wren`; `.` in Godot group names is
unverified. goals: none.

**M6. The standoff asks from `face_off`; Hilde's gather is the next card.** A story change,
not a language change: it works in Stage today. Stage: `face_off` ends in an untitled `do`
(a fallback taken by itself) that `ask`s `take_sides` (a `followup` card) and then runs the
gather; Screenplay+ I7 called it "a trick". Mini: `face_off` has the three titled options;
after the pick the pile moves on to `card hilde_steps_in once` with `needs face_off`. Side by
side in §6. Behaviour: none; the pick count is the same (a fallback is no pick). Saves the
fallback trick and one card's indirection; the scene reads in story order. Costs: two guard
lines on the gather card (`once`, else it replays on each gate visit; `needs face_off`, else
it plays before the face-off); line IDs move between owners (B5).

**M7. `ask` and `followup` go: a follow-up menu is a card in the pile.** Stage: `ask C` waits
on a `followup` card and carries on after the answer, at most 8 waiting, saved as option path
and `ask` ordinal, with a patch rule on load and a hot-reload rule. Mini: the follow-up is an
ordinary card above the menu, guarded by "no pick since that option":

```
do ferry again ? Ask about the ferry
    needs ferry.this_visit == 0
    mara: | Leaves at dusk.
    ask come_along
    mara: | Think on it.
--
card come_along                              // above `chat`: the pile is drawn from the top
    needs ferry.ago == 0
    do ? Can I come along?
        mara: (warm) | If you pay.
        mara.trust + 1
        mara: | Think on it.
    do ? Never mind.
        mara: | Think on it.
end card
```

Saves 2 keywords and the only reading position in saved state (with its 8-limit, saved form,
patch fallback, hot-reload rule and the bark rule "never touches waiting asks"). Costs, all
real: the `x.ago == 0` idiom is a programmer's; the gather is copied into each answer (or a
routine: 01's ticket would need one, for its glue); the follow-up reads before its question;
and a follow-up written below its menu is never drawn, silently, since the menu stays. goals:
"Decided questions, ink features": "`then` to a `followup` card replaces the nested weave;" →
"the pile replaces the nested weave: a card that needs `x.ago == 0` offers its options right
after option `x`;" (instead of Screenplay+ change 13); change 9 drops "`ask c` a follow-up
card,".

**M8. `also` goes: a second `if` with the same condition.** One use in the story:

```
if mara.trust >= 1: mara: (warm) | Glad it's you.
    also: mara.trust + 1
--
if mara.trust >= 1: mara: (warm) | Glad it's you.
if mara.trust >= 1: mara.trust + 1
```

Same behaviour here, because the first row doesn't change the condition. Saves 1 keyword and
Screenplay+ goals changes 6 and 7 (§3.6 and Sigils stay as they are). Costs: the pitfall
`also` was added to remove comes back (cards.md §5.5); 02's tally (the effect makes `stock < 3`
false) needs its rows swapped, 03's `look` has `also` inside an `else if` chain and needs a
routine per branch.

**M9. `@event_item()` goes.** Unused; the `on` line's item key already says which item. Saves
a built-in and a field in saved runs. goals: none.

**Considered and kept.** `host` (without it a reader can't tell an empty routine is the
game's), `formula` (`pepper_price` is used four times), `side` inside characters (implying it
saves 2 words and adds a second rule), the shuffled area (02 and the bark need it), `plural`
(i18n), `this_visit`, the shape rule, the would-draw dispatch. `say`, `go`, `fixed`, `has`,
`lacks`, `mod`, `or`, `and`, `again` are unused by the showcase but used by samples 01–03
(§8).

## 4. Behaviour changes, all of them

1. **B1. A stopped run while Mara's question waits.** If the game ends a run while
   `come_along` is offered, `ferry.ago` stays 0, so the next talk offers "Can I come along?"
   after the greeting. Stage drops the waiting question (assumed: Screenplay+ doesn't say what
   `stop()` does to it). A second `needs` line, `needs ferry.this_visit == 1`, fixes it.
2. **B2. "Think on it." is two lines:** two IDs, two translation units, two voice takes the
   player may hear differently.
3. **B3. Steps.** Mara's follow-up and Hilde's gather play one step later, with no pick
   between: invisible to the player; `@turns()`, `ago` and `talk_mara.ago > 2` count the same
   picks. A hot reload while `come_along` waits keeps it only if the card still sits above
   `chat` and still needs `ferry.ago == 0`.
4. **B4. Renames reach scenes (M5).** A renamed or moved character has a new group; until the
   dock's [Rename group] runs, the character has no body: lines in the box, no `talk`.
5. **B5. Line IDs.** `take_sides`' lines join `face_off`, Hilde's join `hilde_steps_in`. Round
   5's move rule matches a gone owner only to a new one, so it must also match into an existing
   owner, or these lines lose their translations.
6. **B6. A check lost:** an item of the wrong kind in `on use` (`.wren` is a `Side`) is
   accepted, and the answer can never play.
7. **B7. Capabilities lost, no showcase behaviour:** custom events, any-actor fallback answers,
   kind keys, `@event_item()`, the waiting question in saves and its patch rule, `also` under
   one evaluation. In every play-through where the game doesn't stop a run mid-question, the
   player sees and hears the same story.

## 5. Stage Mini against Stage

| Criterion | Mini | Why |
|---|---|---|
| Writer ergonomics | **+** | No `again` on menus, no `actor` lines, no event lines. Against it: M7's guard and copied tails, M8's repeated condition |
| Readability | **0** | The cue sheet and the standoff in story order read better; `come_along` above its question and `needs ferry.ago == 0` read worse |
| Locality | **−** | `near` barks by definition (M4); the follow-up's link sits on the follow-up, not on the option (M7); Wren's answers leave her block (M3). Only M5 gains (the group is visible in the path) |
| Learnability | **+** | 31 concepts for 35, `once` means once on cards and options, no waiting question, no event grammar, one `on` form |

Verdict: Mini as a package is shorter, not better. M7 and M8 are where it starts to force
boilerplate and hide sequencing; without them, the rest (M1–M6, M9: 38 keywords, 33 concepts)
wins on ergonomics and learnability and costs locality only through M4 and half of M3.

## 6. Side by side: the standoff and Wren

```
// Stage: market.krt                            │ // Stage Mini: market.krt
actor gate "MarketGate"                         │ prop gate
on enter(gate): standoff, square                │ on enter(gate): standoff, square
                                                │ on talk(wren): standoff, wren_stall
                                                │ on use(wren, .herring): wren_herring
area standoff                                   │ area standoff
card face_off once                              │ card face_off once
    needs feud >= 3                             │     needs feud >= 3
    | Wren and Oskar both came out …            │     | Wren and Oskar both came out …
    wren: (sharp) | You've bought from …        │     wren: (sharp) | You've bought from …
    oskar: (booming) | Go on. Whose …           │     oskar: (booming) | Go on. Whose …
    do                                          │
        ask take_sides                          │
        | Old Hilde pushed between …            │
        hilde: (stern) | Enough, the …          │
        feud = 0                                │
        finish                                  │
end card                                        │
card take_sides followup                        │
    do ? Side with Wren                         │     do ? Side with Wren
        sided = .wren                           │         sided = .wren
        oskar: (sulking) | Fine. See if …       │         oskar: (sulking) | Fine. See if …
    do ? Side with Oskar                        │     do ? Side with Oskar
        sided = .oskar                          │         sided = .oskar
        wren: (hurt) | Herring over …           │         wren: (hurt) | Herring over …
    do ? Stay out of it                         │     do ? Stay out of it
        sided = .neither                        │         sided = .neither
        | You held up both hands …              │         | You held up both hands …
end card                                        │ end card
                                                │ card hilde_steps_in once
                                                │     needs face_off
                                                │     | Old Hilde pushed between …
                                                │     hilde: (stern) | Enough, the …
                                                │     feud = 0
                                                │     finish
                                                │ end card
end area                                        │ end area
character wren (sharp, warm, hurt, disgusted)   │ character wren (sharp, warm, hurt, disgusted)
    | Wren                                      │     | Wren
    actor "Wren"                                │ end character
    on talk: standoff, wren_stall               │
    on use(.herring): wren_herring              │
end character                                   │
```

## 7. Which cuts to take

**Cheap wins, worth it even if Stage stays:**

- **M1:** options stay unless `once`: 15 fewer words, a milder failure, one meaning of `once`.
- **M6:** write the standoff with titled options and a gather card: no language change.
- **M9:** drop `@event_item()`: unused.
- **M3:** one `on` form at folder scope; drop the any-actor fallback and kind keys until used.
- **M2:** the plugin's four events, undeclared: no story needs its own yet (goals §5.1).

**Only as a package:**

- **M4** needs M2 (no declaration left to carry `bark`); or move `bark` to the area.
- **M5** is separable but trades Stage's rename safety for one name less; `prop` only makes
  sense with it. Maintainer's call.
- **M7** and **M8** pay off only when the goal is the smallest language. I would not take
  them: they move work from the language to every writer.

## 8. The floor: what samples 01–03 add back

The showcase alone needs 26 keywords. Samples 01–03 (goals §5.3) add 9 back, counted in code
lines: `say` 4 (01), `go` 18 (01, 02), `fixed` 4 (02), `has` 17 and `lacks` 3 (03), `mod` 2,
`and` 6, `or` 2, and `again` (03's `card tick again`, `card company side again`). Some could be
emulated (`fixed` as a `quality`, `say` as `do` plus a copied text line), each at the price of
a lost check or a copied line, so 35 is Mini's real size. M7 costs 01 a routine and a guard
card (the ticket's nested weave carries glue into its gather); M8 costs 02 a row swap and 03 a
routine per `else if` branch of `look`. Not rewritten here; checked by reading.

## 9. Keep

The would-draw dispatch (the standoff steps aside with no flag); scenes holding only groups;
one import unit per file; the shape rule and `with` paths; layout 4.

## 10. Questions for the maintainer

1. Does any game planned before 1.0 need an event of its own? If not, M2 and M4.
2. Handle or path (M5): is "renaming `wren` touches no scene" worth a second name per
   character and a handle rule?
3. Bark: implied by `near` (M4) or a word on the area (`area oskar_calls shuffle bark`)?
4. Should `on` lines live in the character's block (Stage) or on the level's cue sheet (M3)?
5. Options: is a one-time option that repeats (M1's failure) better than an exit that
   vanishes (Stage's)?
6. Keep `ask` (my advice) for nested weaves, or accept guard cards and lose the only reading
   position in saves (M7)?
7. Should the lock's move rule also match lines into an existing owner (B5)?
