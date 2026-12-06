# Round 6 review: concepts

**Lens.** I listed every idea a writer must hold to read and write the round-5 showcase
(`story.krt`, `market/market.krt`, `harbour/`), drew which idea needs which, and hunted for
ideas that answer the same question or exist only to patch another idea's rule. A concept is
anything with a rule of its own a writer must know: a keyword, a default, or an idea no line
names (the visit).

Checked by reading only: no parser exists, so "the story still works" means I walked each card
and option by hand against round5/DRAFT.md, Screenplay+ and cards.md §8.

**Result.** 58 concepts before, 45 after; they group into a 20-concept model taught in 12
lessons (§5). Most of the saving is where eight rules answer "how often does this show?".

## 1. Inventory: what the showcase makes a writer learn (58)

✂ = removed or merged by the proposal named.

- **Structure (11):** 1 story root `story.krt` · 2 folder = namespace, files don't count ·
  3 paths and lookup (`harbour.pip.at_market`) · 4 area · 5 card · 6 pile: the first
  playable card from the top · 7 shuffled area · 8 visit · 9 run and `finish` · 10 running
  out is an error ✂P6 · 11 `needs`.
- **How often (8):** 12 passage: once per visit · 13 a card with options or `with` stays ·
  14 `once` card · 15 `again` card, passages only · 16 option default: once in the story ·
  17 option `again` · 18 the `x.this_visit == 0` idiom · 19 side text once per visit, `side
  again`. All eight ✂P1, into three.
- **Choices (6):** 20 option `do ? title` · 21 option name · 22 untitled `do`, here only to
  ask at once ✂P2 · 23 `followup` card ✂P2 · 24 `ask` and its gather (P2 merges 22–24) ·
  25 side card and `with`.
- **Text (10):** 26 text line `|` · 27 character block, name line, cue list · 28 spoken
  line `wren:` · 29 cue `(sharp)` · 30 character scope (`mara.trust`, Pip's `wave`) · 31
  `///` note, character note · 32 `//` comment · 33 variation rows (`shuffle:` … `else:`) ·
  34 inline forms (`{coins}`, `{plural}`, `{stopping}`, `{cycle}`) · 35 a branch guards one row:
  the next `|` line always runs.
- **State (13):** 36 quality · 37 kind and items · 38 effect rows, one-term `-` · 39
  expressions · 40 `if` rows · 41 `also:` · 42 bare history name = yes · 43 `.times` · 44
  `.ago` · 45 `.this_visit` ✂P8 · 46 formula · 47 host routine and its call · 48 `@` built-ins.
- **Stage (9):** 49 `actor "Wren"`; offstage without it · 50 prop `actor gate "MarketGate"`
  ✂P5 · 51 event declaration and subjects ✂P4 · 52 `on` list in priority order · 53 keys
  (`.herring`, `(gate)`, folder fallback) · 54 an area with nothing to draw is skipped ·
  55 answer pile joined by specificity ✂P7 · 56 `bark` on an event · 57 bark-area rules
  (56–57 ✂P3, into one).
- **Tools (1):** 58 line IDs in `lines.lock`: never typed, but `kreate lines` must run.

## 2. Concept map

An arrow means "needed to understand".

```
text | // ///                       character ─► name line ─► spoken line ─► cue
  │                                     ├─► character scope ─► side card ◄── with
  ▼                                     └─► actor handle ─► prop
card ─► area ─► pile ─► shuffled area                       │
  │       │                                                 ▼
  │       ▼                                event ─► subject ─► bark flag ─► bark area
  │     VISIT ─┬─► passage rule                                  (no option, ask, with,
  │            ├─► menu rule ◄── "with counts as options"         move; plays one card)
  │            ├─► side text rule ─► side again                        │
  │            ├─► this_visit ◄── option default (once ever)           │
  │            ├─► area .ago, area qualities                           │
  │            └─► "a bark is a new visit" ◄───────────────────────────┘
  ▼                                        on list ─► keys ─► specificity join
option ─┬─► name ─► history: bare, .times, .ago   └─► "first area that would draw"
        ├─► again (on 15 of 21 options)
        ├─► untitled do ─► "ask at once"
        └─► ask ─► followup card, "written below its asker"
needs · if / else / also · quality · kind · effects · formula · host routine · @built-ins
```

1. **Visit is the keystone, and no line writes it.** Seven rules hang off it. In the showcase
   a visit, a run and a conversation are always the same thing (there is no `go`); the
   comments say "conversation" 15 times, the keyword says `area`.
2. **The deepest chain is the bark.** Why may `oskar_calls` (market.krt:241) not have an
   option? Follow `on near` (market.krt:206) to `event near(actor) bark` (story.krt:38) to
   DRAFT C4. Four concepts, two files, nothing at the area.
3. **How-often is a cluster, not a concept:** eight nodes, four defaults.

## 3. Overlaps, patches and distinctions nobody feels

| Writer question | Answered today by |
|---|---|
| How often does this show? | passage rule, menu rule, `with` counts as options, card `once`, card `again`, option default, option `again`, `x.this_visit == 0`, side text rule, `side again`, bark "one card" |
| How do I add choices here? | option, side card + `with`, `ask` + `followup`, untitled `do` |
| How does a conversation end? | `finish`, running out (an error), an empty area skipped |
| What plays when the player acts? | event, `bark` flag, `on`, keys, specificity join, would-draw |
| What is this node? | character, `actor` line, prop, offstage |

**Patches.** `again` on 15 of 21 options patches the once-ever option default. `needs
ferry.this_visit == 0` (harbour.krt:37, market.krt:283) patches the missing once-per-visit
option. `side again` patches the side-text rule; "`with` counts as options" (Screenplay+ I5)
patches the shape rule. The untitled `do` in `face_off` (market.krt:107) patches "ask only from
an option" (I7). "A follow-up is written below its asker" patches loops. The bark's "one card"
patches "a visit plays every passage". `needs not ticket` on the plain "Pay the fare"
(harbour.krt:48) double-encodes the once-ever default: the writer didn't trust it.

**Distinctions writers won't feel.** Passage vs menu card: one `do` line flips how often the
text plays. Bark vs area: decided in another file. Actor vs prop: one keyword, two arities.
Follow-up card vs card. Run vs visit (equal throughout the showcase). `else:` after `if`
("otherwise") vs after `shuffle:` ("or this one"); no cheap fix: `or:` can't start a row,
since `or` continues an expression (goals §4.7).

## 4. Proposals, ranked by value

### P1. One rule for how often: once per visit, `once`, `again` (collapse)

```
// before (harbour.krt, market.krt, pip.krt)  // after
do ferry again ? Ask about the ferry          do ferry ? Ask about the ferry
    needs ferry.this_visit == 0
do again ? Leave                              do ? Leave
do again ? Can I come along?                  do ? Can I come along?
do gossip again ? Ask Hilde what's new        do gossip ? Ask Hilde what's new
    needs gossip.this_visit == 0
do ? Ask Pip for a tip                        do once ? Ask Pip for a tip
do pepper again ? Buy pepper for …            do pepper again ? Buy pepper for …
```

The rule replaces Screenplay+ §1.6's table, I5 and the side-text rule of §1.10: **a card shows
its text and offers each option once per visit; `once` makes either once in the story, `again`
every time; an area draws the top card that still has something to show.** A side card
follows it too, so `side again` is plain `again`, and `again` on a menu card means "reprint the
text every step" instead of an error.

- **Saves:** 8 concepts → 3; 4 rules; 15 `again` → 5 `again` + 2 `once`; 2 `needs` lines.
- **Loses:** a menu's text no longer reprints after each pick by default (01's `booth` and
  03's four rooms need `again`); a plain option is no longer ink's `*` (01's "Walk along the
  pier first" needs `once`).
- **Story:** works. All 21 options walked: ferry and gossip get per visit from the default,
  "Pay the fare" stays hidden by `needs not ticket`, feather and tip say `once`, the six exits
  `finish`, `take_sides` sits in a `once` card; pepper, haggle, herring, roll and wave keep
  `again`.
- **goals.md:** Decided questions, ink features: "a card plays once unless it says `again`." →
  "a card's text and each option show once per visit to their area; `once` makes it once in
  the story, `again` every time." (Replaces Screenplay+ change 12.)

### P2. `ask … end ask`: the question where it is asked (collapse)

```
// before (market.krt:101–128, abridged)      // after
card face_off once                            card face_off once
    needs feud >= 3                               needs feud >= 3
    oskar: (booming) | Go on. Whose …             oskar: (booming) | Go on. Whose …
                                                  ask
    do                                                do ? Side with Wren
        ask take_sides                                    sided = .wren
        | Old Hilde pushed between them …                 oskar: (sulking) | Fine. …
        feud = 0                                      do ? Stay out of it
        finish                                            sided = .neither
end card                                          end ask
                                                  | Old Hilde pushed between them …
card take_sides followup                          feud = 0
    do ? Side with Wren                           finish
        sided = .wren                         end card
        oskar: (sulking) | Fine. …
    do ? Stay out of it
        sided = .neither
end card
```

- **Saves:** keyword `followup`; 3 concepts → 1; rules "written below its asker", "a
  follow-up has no `needs`", I6, I7; a name per question; about 9 lines over the showcase's two
  questions (Mara's `come_along` the same way). It reads like the screenplay: question,
  answers, then what happens anyway.
- **Costs:** options nest in a card or option (indent 12), which cards.md's flat cards avoided;
  a question can't be reused by two asks (no sample does). The saved form is the asking card
  or option plus its `ask` ordinal, which Screenplay+ already keys on.
- **Smaller step if refused:** allow `ask take_sides` as a card row; that alone removes the
  untitled `do` and I7.
- **goals.md:** Decided questions, ink features: "`then` to a `followup` card replaces the
  nested weave;" → "an `ask … end ask` block in a card or option replaces the nested weave; the
  rows after `end ask` are its gather;". §3.6: "Option headers inside a card (`do`, `say`)" →
  "Option headers inside a card or an `ask` block (`do`, `say`)". `ask` then `do`/`say`: k = 2.

### P3. A bark says so where it is written (restructure)

```
// before (story.krt:38, market.krt:206, 241) // after
event near(actor) bark                        event near(actor)
    on near: oskar_calls                          on near: oskar_calls
area oskar_calls shuffle                      bark oskar_calls shuffle
…                                             …
end area                                      end bark
```

- **Saves:** bark event + bark area → one concept: a pile that plays one card over the scene,
  with no option, `ask`, `with` or move, checked at its own lines. `near` can now start a
  guard's conversation and Oskar's bark alike. Same keyword count.
- **Costs:** a second pile kind and a new closer `end bark`; "barks and areas don't mix in one
  `on` line" is checked per line instead of per event. **Story:** works. **goals.md:** none.

### P4. The plugin's four events are built in (remove from the writer's model)

Before, story.krt:37–40: `event talk(actor)`, `event near(actor) bark`, `event enter(actor)`,
`event use(actor, Goods)`. After: no lines; the four exist as `@max` does. `event` stays for a
game's own events (`event bell`).

- **Saves:** event declarations, subject shapes and `actor` as a subject word.
- **Costs:** the compiler knows the Godot plugin's vocabulary; `use` takes any item, not only
  `Goods`; the names shadow a writer's `talk` (or are spelled `@talk`, see questions).
  **Story:** works. **goals.md:** none (round 5's change 1: built-in events live in the root).

### P5. A prop is a character that doesn't speak (collapse)

```
// before (market.krt:35, 40, 137–141)       // after
actor gate "MarketGate"                       character gate "MarketGate"
on enter(gate): standoff, square                  on enter: standoff, square
                                              end character
character wren (sharp, warm, hurt, disgusted) character wren "Wren" (sharp, warm, hurt, disgusted)
    | Wren                                        | Wren
    actor "Wren"
    on talk: standoff, wren_stall                 on talk: standoff, wren_stall
```

- **Saves:** keyword `actor`; the prop concept; the folder-scope keys `(gate)` and `(gate,
  .roll)`; the rule "a folder-scope `on` naming a character is an error". Every `on` line sits
  in the block of what it answers; the handle sits on the header, where the dock writes it.
  A character without a `|` name line can't speak (`gate:` is an error).
- **Costs:** "character gate" reads oddly (DRAFT unsure 1); the dock's Cast lists the gate.
  **Story:** works. **goals.md:** none (edits round 5's changes 1 and 2).

### P6. "Nothing left" ends the run (collapse)

```
// before (market.krt:188–192)                // after
card shoo                                     card shoo
    wren: (disgusted) | Get that fish away …      wren: (disgusted) | Get that fish away …
    feud + 1                                      feud + 1
    finish                                    end card
end card
```

- **Rule:** an area with nothing left to show is done. First in an `on` list, it is skipped
  (DRAFT C3); during a run, the run ends. One rule instead of "skip" plus "running out is an
  error"; `finish` stays for leaving a menu. `face_off` loses its `finish` too.
- **Loses:** the run-out error that flags a missing exit; the debugger can log "ended: nothing
  left". **Story:** works. **goals.md:** none (cards.md §8.3 step 1).

### P7. One `on` line answers, no join (collapse)

DRAFT C3 joins the actor+item, actor+kind, any+item and any+kind lines into one pile. With
Wren's `on use(.herring): wren_herring` and a folder line `on use(.Goods): no_thanks`
(hypothetical: the showcase never joins), a herring would queue both. After: the most specific
line answers alone; whoever wants the fallback writes `on use(.herring): wren_herring,
no_thanks`. Saves the join and de-duplication rules; costs repeating a fallback per character.
Story unaffected; goals.md none.

### P8. Per-visit counts are area qualities (remove `.this_visit`)

After P1, market.krt:146 is the last use.

```
// before                                     // after
formula pepper_price =                        formula pepper_price =
    @max(5 - 2 * wren_stall.haggle.this_visit, 1) @max(5 - 2 * wren_stall.haggles, 1)
area wren_stall                               area wren_stall
                                              quality haggles = 0
    do haggle again ? Haggle                      do again ? Haggle
        needs pepper_price > 1                        needs pepper_price > 1
                                                      haggles + 1
```

Saves a member name reserved in every card, option and area-quality name, and one of four
history readings; area qualities already reset each visit (Screenplay+ §1.3). Costs two lines.
goals.md: none (drops `x.this_visit` from Screenplay+ change 10, not yet in goals.md).

### P9. A character may hold its areas (restructure, low confidence)

`area stall … end area` inside `character hilde`, path `market.hilde.stall`, answered by `on
talk: stall`, instead of `on talk: hilde_stall` and a separate `area hilde_stall`. Removes the
naming workaround Screenplay+ §8 admits (`talk_mara`, `wren_stall`) and puts an `on` line next
to its area. Costs deeper nesting and areas in two kinds of scope. goals.md: Namespaces
(Screenplay+ change 8): "A character's qualities, cues and side cards share the character's
scope." → "… qualities, cues, side cards and areas …".

## 5. The smallest model I can defend (20)

1. **Text:** a `|` line is what the player reads; `//` is for you, `///` for translators.
2. **Character:** `character wren "Wren" (sharp, warm)` names something in the scene; a `|` name line lets it speak, the string links its node.
3. **Spoken line:** `wren: (sharp) | …` says who speaks and with which face.
4. **Card:** a named group of lines between `card` and `end card`.
5. **Area:** a pile of cards; each start is a visit, and it shows the top card with something left to show.
6. **Once per visit:** a card's text and each option show once per visit; `once` means once in the story, `again` every time.
7. **Option:** `do ? title` is a choice; `finish`, or nothing left to show, ends the conversation.
8. **Ask:** `ask … end ask` asks inside a card or option; what follows `end ask` plays whatever was picked.
9. **Conditions:** `needs c` says when a card or option may show; `if c:`, `else:`, `also:` pick lines.
10. **Quality:** something the story remembers (`quality coins = 7`), changed by effect rows.
11. **Kinds and items:** named values with a dot (`.wren`), grouped by `kind`.
12. **History:** a card, option or area name is yes once it happened; `.times` counts, `.ago` counts picks since.
13. **Side card:** a character's card that joins another card's choices where that card says `with`.
14. **Variation:** `{…}` prints a value or picks among alternatives; row forms do it for whole lines.
15. **Formula:** a named value worked out from qualities.
16. **Game call:** `host routine give(what)` declares what the game does; `give(.pepper)` asks for it.
17. **Built-ins:** `@` names come with kreate (`@max`).
18. **Answer:** `on talk: standoff, wren_stall` lists what answers; the first with something to show plays.
19. **Bark:** a pile that plays one card over the scene without stopping the player.
20. **Folders:** a folder is a namespace reached with dots; files don't matter.

**Lessons.** (1) Text and comments: one area, one card. (2) Characters and spoken lines,
offstage. (3) The pile and the visit: rule 6 is the only how-often rule. (4) Options and
`finish`. (5) Qualities, kinds, effects, `needs`, `if`. (6) Histories. (7) `ask`. (8) Variation
and `{plural}`. (9) Into Godot: the handle and `on talk`. (10) Barks, `near`, `use`, `enter`.
(11) Side cards, `with`, folders. (12) Formulas, game calls, built-ins. No lesson needs a later
one. Today lesson 3 needs four rules, and lesson 10 needs `event` and a rule from two other
files.

## 6. Keep

- `wren: (sharp) | …`: one line, one speaker, one face. The screenplay read.
- "The first area that would draw a card" (C3): `on` lists reuse the pile rule, no new idea.
- Folders as namespaces; no line names a file.
- Side cards and `with`: they answer "who owns these lines", which an option doesn't.

## 7. Questions for the maintainer

1. Is a per-visit default for options (P1) acceptable, given that ink's `*` is once ever?
2. Are cards.md's flat follow-up cards a principle or a means? P2 nests options again.
3. One word for everything on stage (P5): `character` for a gate, or `actor` for Wren?
4. Built-in events: plain `talk` from a root prelude, or `@talk` like other built-ins?
5. Rename `area`, now that the game reaches areas only as conversations? (Not `scene`: Godot.)
6. Is a run that ends silently when nothing is left (P6) fine for debugging?
