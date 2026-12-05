# Dialogs: many small conversations in a game

**Question.** The maintainer's game has levels with several characters. The player talks to
each of them in short conversations (2–15 exchanges) that the game starts, that are revisited
later, and that depend on shared state (quest progress, relationship). How do lines say who
speaks, how does a conversation fit the card model, how does it end and hand control back,
how does the game start one, and how are the files of a whole game organized?

**Answer in one paragraph.** Keep the card model and add three small things. (1) A **spoken
line** puts the speaker, and optionally a cue, in code before the text sigil:
`mara: (stern) | Ferry's not running.` The speaker is a **character**, declared once with its
cues, its on-screen name (a text line) and the qualities the story remembers about it.
(2) **`finish` ends the run, not the story.** The game starts any area by its path
(`start("dock.talk_mara")`), the story plays until `finish`, then idles with all its state.
An area per character per level is a conversation, and its pile is the priority list of what
that character has to say. (3) **A story is a file or a folder.** Files in one folder share
its scope, each subfolder is a namespace (`dock`, `island`), and no line names a file. One
keyword (`character`) and no new sigils. Two semantic tweaks: an `arrival` card plays only at
the start of a visit, and an area's name read as a value is its visit count.

Example story: [ferry_town/](ferry_town/) (recommended layout, two levels, four characters),
[alt_level_area.krt](alt_level_area.krt) (one area per level, for comparison).

## Contents

1. [Problem](#1-problem)
2. [What cards.md already gives](#2-what-cardsmd-already-gives)
3. [Options](#3-options)
   - [A. Who speaks](#a-who-speaks)
   - [B. Cues: emotion, portrait, voice](#b-cues-emotion-portrait-voice)
   - [C. What a conversation is](#c-what-a-conversation-is)
   - [D. Ending a conversation, starting one](#d-ending-a-conversation-starting-one)
   - [E. Files and names](#e-files-and-names)
   - [F. Character state](#f-character-state)
4. [Interactions](#4-interactions)
5. [Recommendation](#5-recommendation)
6. [Proposed changes to cards.md](#6-proposed-changes-to-cardsmd)
7. [Proposed changes to goals.md](#7-proposed-changes-to-goalsmd)
8. [Uncertain](#8-uncertain)

---

## 1. Problem

The three design samples are stories that run from a first area to `finish`, written as
first-person prose (`'Only in winter,' she said.`). A game's dialog is different:

- **Many short runs.** The game, not the story, decides when a conversation starts (the player
  clicks an NPC) and gets control back when it ends. Between runs the game plays; the story's
  state (quest, relationships, what was said) must live on, and be saved with the game.
- **Lines belong to speakers.** The game UI shows a name and a portrait, voice-over needs one
  recorded file per line per actor, and translators need to know who says a line (and to whom,
  and how) to translate it: gender agreement, register, tone.
- **Revisits.** The first talk differs from later ones; a topic already discussed should vanish
  or answer differently; a character with nothing new says a one-liner (a bark).
- **Shared state across conversations and levels.** Talking to Pip depends on what Tobin said;
  Mara in level 2 remembers how the player treated her in level 1.
- **Scale.** Dozens of characters across many levels: one file can't hold it, and writers,
  voice directors and translators work per level or per character.

Constraints: [goals.md](../../../../goals.md), in particular prose that can say anything
literally (§2.6, §2.8: only `{ } \` and inline `/` are special in text), no line-start
keywords (§2.5, ink's `INCLUDE`), explicit nesting (§3), LL(k ≤ 3) without declarations
(§4.4) and the no-terminator boundary rule (§4.7). And the language stays small (§5.1).

## 2. What cards.md already gives

A lot of what dialogs need is already in the card model; the gaps are narrow.

| Need | Already there | Gap |
|---|---|---|
| A conversation's beats | A pile of cards; options; `then` to follow-up cards | none |
| First talk vs later | A plain card plays once; `arrival` once per visit | an `arrival` card can come up mid-visit (§4.6) |
| Already asked | Once-only options vanish; `again` options with a count (`where == 1`) | the host can't see counts of offered options |
| Per-conversation scratch | Area qualities, reset every visit | none |
| Persistent state | Global qualities | no grouping per character |
| Game reacts | Host routines; host reads qualities by path | none |
| Who speaks | Tags (`# speaker: mara`) by convention | unchecked, after the line, two lines per line |
| Ending a conversation | `finish` | ends the whole story |
| Starting a conversation | `go(area)` between steps (§10, "a hub or a debugging aid") | not a real entry point |
| Several files | none | everything |

---

## 3. Options

Each option lists: the idea, an example, semantics, how it meets goals.md, how a writer sees
it, pros and cons. "Bold" marks the deliberately far-out ones.

### A. Who speaks

#### A1. Speaker tag (status quo)

```
| Ferry's not running.
# speaker: mara
```

- **Semantics.** A tag after the line, by convention. The host reads `speaker`.
- **Goals.** Nothing new; fits everything.
- **Writer.** The speaker comes after the words, on a line of its own: a dialog reads
  backwards and is twice as long.
- **Pros.** Zero language changes; works today; free-form (`# speaker: crowd`).
- **Cons.** Unchecked (`# speaker: mrra` is fine to the compiler); tags are runtime strings, so
  a translation tool must know the convention; easy to forget, and a forgotten tag silently
  makes a line narration.

#### A2. Speaker prefix inside the text

```
| Mara: Ferry's not running.
```

- **Semantics.** The host (or the runtime) splits a line at its first `:` (Yarn Spinner's
  rule).
- **Goals.** Breaks §2.8 in spirit: `:` near the start of a text line becomes syntax, so
  `| Note: the ferry was late.` turns into a line spoken by "Note". Escaping it would add a
  fifth special character to text, against §2.6 and the decided sigils.
- **Writer.** The most familiar look (screenplays, chat logs).
- **Pros.** Short; familiar.
- **Cons.** Ambiguous prose; unchecked names; the display name is written into every line, so
  renaming a character or translating the name means editing every line; translators may
  translate "Mara:" by accident. **Rejected.**

#### A3. Spoken line: speaker head in code before the sigil (recommended)

```
mara: (stern) | Ferry's not running.
mara: | Not until someone finds me a rope.
| She looked back at the water.
if errand == .asked: mara: | Any luck with that rope?
```

- **Semantics.** A row form: a path to a character, `:`, an optional cue in parentheses, then
  one PROSE line with its tags. The line is delivered with its speaker and cue. A `|` line
  without a head is narration. Exactly one PROSE line per head, like a branch (cards §5.5), so
  narration after a spoken line is never attributed by accident.
- **Goals.**
  - Lexing (§1): no new tokens. The line is IDENT, `:`, optionally `(` IDENT `)`, then a PROSE
    token, like `if c: | text` today (cards §2.2 lets a line token follow code on its line).
  - Sigils (§2): none new. The speaker is outside the text, so prose stays fully literal
    (§2.6, §2.8): `| Note: the ferry was late.` is narration.
  - Nesting (§3): not a block; one line.
  - LL(k) (§4): a row starting with IDENT parses its path first, as an effect or use does today
    (Zig's `parseAssignExpr` also parses the left side before it sees `=`). After the path one
    token decides: `=` `+` `-` effect, `(` use, `:` spoken line. After the `:`: `(` cue, or
    PROSE. In an option header, `do` IDENT `:` is a fallback whose first row is a spoken line
    (k = 2, `:` joins the set `= + - ( .` of cards §12.7). The cue comes *after* the colon so it
    never shares the call syntax `mara(stern)`: a forgotten colon gives a clear error instead
    of a valid use row.
  - §4.4: the head is its own syntactic form, so the parser needs no declarations; the speaker
    is resolved later and must be a character, the cue one of its cues.
  - §4.7: a spoken line starts with an identifier, which is already a row start, and neither an
    identifier nor `:` continues an expression. `coins + offer` then `mara: | Hi` splits in one
    place only.
- **Writer.** A screenplay column: name, colon, how it's said, the line. Everything before
  `|` is "who and how", everything after is the words. Reads in both orders the writer
  expects: `if met: mara: | Back again?`.
- **Pros.** Checked speakers and cues; one line per spoken line; prose stays literal; the
  display name lives in one place (the character); translators and VO tools get speaker and
  cue per line from the compiler, not from a convention.
- **Cons.** Two colons in a guarded line (`else: mara: | ...`); every spoken line repeats the
  name (as in a screenplay); the player's own lines are `say` titles and have no head (see
  [§8](#8-uncertain)).

Variant **A3b**, cue before the colon (`mara (stern): | ...`): the screenplay's character cue
order, but `mara (stern)` parses as a use row until the `:` arrives, and a missing colon is a
valid routine use of a character, so the error comes late and reads oddly. A3 is preferred.

#### A4. Speaker row (sticky)

```
speaker mara
| Ferry's not running.
| Not until someone finds me a rope.
speaker none
| She looked back at the water.
```

- **Semantics.** A row sets "who speaks" for every following line until the next `speaker`
  row; output state, like glue.
- **Goals.** Fits §1–§4 (keyword-led row, k = 1), one new keyword. But the attribution of a
  line is not visible on it; it depends on rows above, possibly in another card or a routine.
- **Writer.** Less typing in monologues; easy to forget `speaker none` before narration, and
  the mistake is silent.
- **Pros.** Compact for long speeches.
- **Cons.** Hidden state; a line moved between cards changes speaker; a debugger has to
  explain *why* a line is Mara's. **Rejected.**

#### A5. Default speaker per card or area

```
area talk_mara by mara
card meet
    | Ferry's not running.        // Mara's, because of the area
    narration: | She looked away.
```

- **Semantics.** Lines without a head belong to the area's (or card's) partner.
- **Goals.** Fits the grammar (a header word), but `|` would mean "Mara speaks" in one area and
  "narration" in another: the meaning of a line depends on the enclosing block.
- **Writer.** Short for one-on-one talks; confusing in group scenes and in routines (whose is a
  routine's line?).
- **Pros.** Least typing.
- **Cons.** Context-dependent meaning; narration needs its own marker; a card copied to another
  area changes speakers. **Viable** as a later shorthand, not now.

#### A6. Bold: screenplay lines without a sigil

```
mara: Ferry's not running.
```

- **Semantics.** A line that starts with an identifier and `:` is a spoken line; the rest of
  the line is text.
- **Goals.** The tokenizer would switch to text after `IDENT :` at line start only (§1.5 allows
  a switch decided by the bytes read so far), but `:` would then open text in one place and be
  punctuation in `if c: x` elsewhere, against §2.6, and the guarded form `if c: mara: ...` would
  have to differ (mid-line). It also needs keyword knowledge to keep `else:` code. **Rejected**,
  though it is the nicest to read.

#### A7. Bold: a spoken-line sigil

```
> mara: Ferry's not running.
```

- **Semantics.** A fifth line sigil for dialogue, with the speaker inside the line token.
- **Goals.** Every candidate character is taken in code (`>` compares, `-` subtracts and breaks
  §4.7, `@` escapes names); and a speaker inside the token gives line text internal structure,
  ink's choice-line problem (ink-shortcomings §2.5). **Rejected.**

### B. Cues: emotion, portrait, voice

#### B1. Tag after the line (status quo)

```
mara: | Get out.
# mood: angry
```

Free text for the host. **Viable** for anything the language need not check (sound, camera,
lip-sync hints), and it stays available beside B2.

#### B2. Parenthetical cue, declared on the character (recommended)

```
character mara (calm, smiling, stern, tired)
...
mara: (stern) | Let's see it, then.
```

- **Semantics.** A cue is one name from the character's cue list, delivered with the line.
  The game maps it to a portrait or a voice take; translators and voice actors see it as
  direction. A cue is fixed per line.
- **Goals.** As A3; the cue is `(` IDENT `)` after the `:`, resolved in the character's scope
  (§4.4: a distinct position, no declaration needed to parse).
- **Writer.** A screenplay parenthetical: "Mara (stern)". The header lists the faces the artists
  drew, so `mara: (smug)` is an error that names the faces Mara has.
- **Pros.** Checked against the game's real assets; one word per line; the header documents the
  cast for artists and the voice director.
- **Cons.** One cue per line; adding a face means editing the cast file (which is the point).

#### B3. Cue as a path

```
mara.stern: | Let's see it, then.
```

Reads like a quality (`mara.trust`), so `mara.trust: |` would be a confusing error. **Rejected**
in favour of B2.

#### B4. Mood as a character quality (complement)

```
mara.mood = .upset          // lasts until changed
```

For a state that lasts (an upset character looks upset in every scene, including idle
animations the game shows), a quality of a kind the game reads. It complements B2: a cue is how
*this line* is delivered; a mood is how the character *is*. Nothing new is needed.

#### B5. Notes for actors and translators on `///`

```
mara: (stern) | Let's see it, then.
/// She knows it's Tobin's rope and is pretending not to.
```

goals.md reserves `///` and names this use. A note would attach to the line before it and go
to the string table, never to the runtime. It needs a goals change (lifting the reservation),
so it is **deferred**; until then `# note: ...` tags work. Proposed wording, if wanted later, in
[§7](#7-proposed-changes-to-goalsmd).

#### B6. Parenthetical inside the text

`| (sternly) Let's see it.` — host-parsed prose, against §2.8. **Rejected.**

### C. What a conversation is

#### C1. An area per conversation (status quo use)

```
area mara_first_talk ... end area
area mara_rope_reminder ... end area
```

The game picks which conversation to start, so the game must replicate the story's conditions
("has the player asked Mara yet?"). Many entry points per character. **Viable** for cutscenes
the game triggers at a fixed moment; wrong as the default for "talk to NPC".

#### C2. An area per character per level (recommended)

```
area talk_mara
card rope_brought          // quest beat: needs carrying has .rope
card meet                  // first talk ever (plays once)
card hello arrival         // start of every later talk
card waiting again         // after the errand: one line, finish
card chat again            // the topic menu, with Leave → finish
end area
```

- **Semantics.** The game starts the character's area; the pile, read from the top, *is* the
  priority list of what the character has to say right now. Quest beats sit on top and play
  when their `needs` hold; the first meeting is a plain card (once ever); later greetings are
  an `arrival` card; the topic menu is an `again` card whose once-only options vanish when
  asked; a bark is an area whose card holds a `shuffle:` row and `finish`.
- **Goals.** No new syntax beyond A3 and D2.
- **Writer.** "This is Mara at the dock": open the file, read top-down to see what she'll say.
  The game designer only maps the NPC to `dock.talk_mara`.
- **Pros.** The card model's strength (state picks the content) does the work the game would
  otherwise do; one entry point per NPC per level; counts read naturally
  (`talk_tobin.rope > 0`: "Tobin has been asked about rope").
- **Cons.** A character and its area can't share a name (shadowing, cards §3.1), so the
  area is `talk_mara`, the character `mara` ([§4](#names)); the arrival rule needs the tweak
  below.

Greeting pattern and the **arrival tweak.** Today an `arrival` card plays "once per visit", so
in the first talk, after the first pick, `hello` would still come up ("Back again?" in the
middle of the first meeting). Three fixes:

1. **Arrival only at the start of a visit** (recommended): an `arrival` card can be drawn only
   until a card of another kind has played in that visit. `meet` (plain) on top of `hello`
   (arrival) then just works, and several arrival cards at the top still all play. 02's
   `greet` is the first card of its visit, so nothing changes there.
2. **Area visit counts** (`needs talk_mara > 1`): an area's name read as a value is its number
   of visits. Useful anyway ("the third time you come by"), and recommended as well, but as the
   only fix it puts a needs line on every greeting.
3. **One card with a branch** (`if hello == 1: ... else: ...`): works today, but a first
   meeting of several lines becomes a routine.

"Already talked about this": once-only `say` options vanish; an `again` option answers by its
count (`if where == 1: ... else: ...`) and can change its title
(`{if rope == 0: 'Mara needs a rope.' / 'About that rope.'}`); and the host gets each offered
option's count, so a UI can grey out topics already asked (D, host interface).

#### C3. One area per level, cards per character

The literal version of the brief's question, written out in
[alt_level_area.krt](alt_level_area.krt): `area dock(partner = "")`, every card
`needs partner == "mara"`, started with `start("dock", partner = "mara")`.

- **Pros.** One file and one entry point per level.
- **Cons.** A `needs partner` on every card, and a missing one shows Mara's card to Ned's
  player; the partner is text, so typos aren't caught; one name scope for the whole level
  (`mara_meet`, `ned_doze`); counts, arrival cards and the 256-card limit are shared by every
  character. **Rejected** as the pattern; still expressible.

#### C4. Bold: the character is the area

```
character mara (calm, stern)
    trust = 0
    card meet ... end card
    card chat again ... end card
end character
```

All of Mara's lines in the whole game in one block; the game always starts `mara`; level
becomes a `needs level == .dock` on her cards. Lovely for voice sessions and voice
consistency, but one block can't span files, the 256-card limit is hit in a long game, a level
designer loses "everything in this level", and the character's qualities would persist while
an area's reset, so the same header would follow two rules. **Rejected.**

#### C5. A new `talk` block

```
talk mara at dock ... end talk
```

An area variant whose running out returns to the game and whose lines default to the partner.
Duplicates `area` with different rules (A5, D4). **Rejected:** §5.1, the language stays small.

### D. Ending a conversation, starting one

#### D1. `finish` ends the story (status quo)

The first conversation that ends would end the game's story. The host could `go` elsewhere
between steps, but nothing in the script says "this talk is over". **Rejected.**

#### D2. `finish` ends the run; the story idles (recommended)

```
do ? Leave her to it
    finish
```

- **Semantics.** A **run** starts when the host starts an area and lasts until `finish`. Then
  the story is **idle**: no current area, every quality, count, variation counter and the RNG
  kept. The host starts the next run whenever it likes, in any area. A stand-alone reader
  treats the first `finish` as the end, so the three samples don't change. `stop()` lets the
  host end a run from outside (the player walked away), as if the shown card had said
  `finish`.
- **Goals.** No syntax change.
- **Writer.** One word: "`finish`: this is over, back to the game." No END-versus-DONE.
- **Pros.** Merges ink's `-> END` and `-> DONE`, whose difference is a classic source of bugs;
  whether the *game* is over is game state, which the host reads from qualities.
- **Cons.** A story that wants to say "the whole game ends here" says it with a quality
  (`game_over = yes`) the host reads.

#### D3. `done` beside `finish`

ink's pair: `done` back to the game, `finish` the end. One more keyword, and writers must pick
the right one every time; the wrong one is silent in a game. **Rejected.**

#### D4. Running out returns to the game

A conversation that has nothing more to show just ends. No `finish` lines at all, but a
forgotten exit and a real bug look the same, and "ran out" is cards.md's safety net (§8.3).
**Rejected**; running out stays an error that names the area.

#### D5. A move back to the game (`go back`, `go game`)

A built-in area name. Magic, and `go` means "change place". **Rejected.**

#### Entry points

- **Any area by path** (recommended): `start("dock.talk_mara")`, optionally with settings for
  its qualities (`start("dock", partner = "mara")`, like `go customer(who = "Pip")`). Paths are
  the script's own names, so a diagnostic can quote what the game asked for.
- **Marked entry areas** (`area talk_mara entry`): a list the host can trust, and the
  compiler could flag unmarked areas nobody reaches. One more word for little gain: the card
  table already lists areas. **Viable later.**
- **One dispatcher area** reading a host-set quality and `go`-ing on (ink's `-> talk(who)`):
  boilerplate the host call already removes. **Rejected.**
- **Peek** (recommended, host interface): `peek("dock.talk_mara")` returns the card a new visit
  would draw first, with its tags, or nothing, and changes nothing (`needs` can't). The game can
  put a "!" over Mara when that card is `rope_brought` or carries `# marker: quest`, and hide
  the talk prompt when nothing is playable.

### E. Files and names

#### E1. One file (status quo)

Fine for the samples; a game's dialog is thousands of lines, edited by several people.
Stays valid: a single file is a story of one file.

#### E2. `include "dock.krt"`

A keyword reserved everywhere would satisfy §2.5 to the letter, but textual inclusion brings
back C's problems: order-dependent, one global scope, included twice by accident, and a file
that can't be checked on its own. **Rejected.**

#### E3. Zig's way: a file is a namespace, imported explicitly

```
cast = import("../cast.krt")
dock = import("dock/mara.krt")
...
cast.mara: | Ferry's not running.
```

- **Semantics.** As Zig's `@import`: a file is a struct of declarations, reached only through
  the name it is imported as. Nothing is global.
- **Goals.** Follows Zig exactly; `import` is a keyword (or built-in) reserved everywhere, so
  §2.5 holds.
- **Writer.** A technical line at the top of every file, and either `cast.mara:` on every
  spoken line or an alias line per character per file. Renaming a file renames the namespace.
- **Pros.** Every dependency is written down; a file can be understood alone.
- **Cons.** Ceremony in every file of a writer's work, for a story whose files are all one
  story anyway. **Viable**, not recommended.

#### E4. A folder is a story, one flat scope

All files of the story folder share one scope, as if concatenated. Simplest rule there is,
but every name in the game must be unique (`dock_talk_mara`, `island_talk_mara`), and the
paths the game uses can't group by level. **Viable** for small stories; E5 contains it.

#### E5. A folder is a story; subfolders are namespaces (recommended)

```
ferry_town/
    story.krt      story tags, shared state     root scope
    cast.krt       characters                   root scope
    dock/          level 1                      namespace dock
        mara.krt   area talk_mara               dock.talk_mara
        pip.krt    area talk_pip                dock.talk_pip
    island/        level 2                      namespace island
        mara.krt   area talk_mara               island.talk_mara
```

- **Semantics.**
  - A story is a file, or a folder holding a **story file** `story.krt` (or `story.kreate`) and
    any other `.krt`/`.kreate` files in it and its subfolders.
  - Files directly in the story folder declare into the **root** scope; files in a subfolder
    declare into that folder's namespace, named by the folder (an identifier). A file's own
    name means nothing.
  - Lookup goes on outward: area, file's folder, parent folders, root, built-ins. A sibling is
    reached through its folder name: `dock.talk_mara.where` from `island/`. Shadowing a name of
    an enclosing folder is an error, as everywhere (cards §3.1).
  - Every file is tokenized and parsed alone; names are resolved once all files are parsed (as
    Zig's AstGen is per file and Sema is not). Starting values are worked out in dependency
    order, and a cycle is an error.
  - Story tags are the `#` lines at the top of the story file; the story file's first area is
    where `start()` begins if the host names none.
- **Goals.**
  - §1: each file is lexed alone; nothing crosses files.
  - §2.5: no line names a file, so there is no line-start keyword and no keyword at all.
  - §3.5 ("where a declaration is written decides its scope"): the folder it is written in.
  - §4: parsing never sees other files (§4.4: no declarations needed).
  - It departs from Zig, whose unit is the file plus `@import`; this is Go's package rule. It
    needs a goals.md change: the Namespaces decision says globals share "the file's scope", and
    the Departures table should list it ([§7](#7-proposed-changes-to-goalsmd)).
- **Writer.** "Your story is a folder. Files in the same folder can use each other's names. A
  folder inside is a group, like a level: it sees everything above it, and from outside you
  write its name first." Splitting a long file in two, or moving Pip to his own file, changes
  nothing.
- **Pros.** No ceremony; the folder tree is the declaration tree; level folders give the game
  stable, grouped paths; per-level and per-character files are both possible and can be mixed;
  merge conflicts shrink when each writer owns files.
- **Cons.** A file can't be read in isolation (where does `errand` come from? the editor and
  the card table answer); a stray `.krt` in the folder joins the story; a magic file name.

#### E6. A manifest

`story.zon` (Zig's `build.zig.zon`) or a `files` list in the story file. Explicit order and
membership, but one more file to keep in sync, and the list in kreate syntax would need a
keyword. **Rejected**; E5's story file is the manifest, minus the list.

#### E7. A file is a namespace, without imports

`dock.krt` is the namespace `dock`; the story file is global. One file per level is natural,
but splitting a level into `dock/mara.krt` makes `dock.mara.talk_mara`, and the file `mara`
collides with the character `mara`. File names become part of every path. **Rejected** for E5.

### F. Character state

#### F1. Globals (status quo)

`mara_trust = 0`. Works; no grouping; the host must know the naming convention.

#### F2. Qualities on the character (recommended)

```
character mara (calm, smiling, stern, tired)
    | {if met: Mara / The ferrywoman}
    met = no
    trust = 0
end character
...
mara.trust + 1
needs mara.trust >= 3
```

Qualities declared in the character block live as long as the story, like globals, and are
read and changed by path everywhere (`mara.trust` in level 2 is the same one). The text line is
the name on screen, worked out each time a line of the character is shown, so it can depend on
`met`. Goals: a keyword-led block closed by `end character` (§3.1); its body is a text line,
tags and quality lines, each decided by its first token (k = 1); `trust = 0` then `end`
splits by §4.7 as at file scope.

#### F3. Item sets over a kind of people

`kind Person: mara, tobin` and `met = []`, `met + .mara`, `needs met has .mara` (03 does this
with `told`). Good for questions over everyone ("met anyone?", `count(met)`); combines with F2
for numbers. **Viable** alongside.

#### F4. Area qualities

`area talk_mara(asked = no)`: reset on every visit, so right for "said in *this* talk" and wrong
for anything that must last. Stays as is.

---

## 4. Interactions

<a id="names"></a>**Names.** A character and an area visible from the same place can't share a
name (shadowing is an error, cards §3.1). The samples name areas after what the player does:
`talk_mara`, `bark_ned`. Alternatives: give characters their own namespace, as kinds and items
have (`mara:` would look up only characters). That makes `mara: |` and an area `mara` coexist,
but `mara.trust` is an ordinary value path and would collide again, unless character state got
its own reference form. Not worth a second item-like namespace; a naming habit suffices.

**Text runs (cards §5.1, §5.5).** A spoken line holds one PROSE line, like a branch. Adjacent
`|` lines after it are narration. This keeps the attribution of every line visible on that
line, at the cost of repeating the name in a speech.

**Options.** `say` titles stay the player's line, with no speaker head: the host knows them as
the player's. `do` titles are menu-only, and the response is a spoken line
(`do ? Not now` → `pip: (sulking) | Your loss.`).

**Glue (§9.2)** works across spoken lines unchanged, but gluing two different speakers' lines
is an error worth adding (the joined line would have two speakers).

**Side cards (§8.3)** can hold spoken lines; a side card in a talk area is a way to add, say, a
"Show an item" option to every card of that conversation.

**`then` (§15.3)** stays inside one area, so a conversation's follow-ups stay inside the
character's area: one file shows the whole talk.

**Area default `again` (§15.4, a sibling round-3 question).** Talk areas are mostly `again`
cards except `meet`; whichever way that is decided, conversations are fine.

**Counts and `ago`.** `turns()` and `x.ago` count picks across runs. "You asked me that a minute
ago" works across conversations; time spent in the game between conversations is not counted
(the host can write a `day` or `hour` quality).

**Save and load (§8.1).** Unchanged, plus "idle or the current area". Saving between runs is
the normal case for a game.

**Limits (§11.1).** 256 areas per story is small for a game: 20 levels × (5 talks + 3 barks +
2 scenes) is 200. Proposed: 1024 areas, 256 characters, 16 cues each, 1024 files, folder depth
8, and variation sites 16384 (a guess; to be sized against a real game).

**i18n.** Spoken lines give the string table what translators need per line: the speaker's id
and current display name, the cue, the card and area path (context: `dock.talk_tobin.shell`),
and whether it is narration, a `say` title or a `do` title. Display names are text lines, so
they are translated like any line, including `{if met: Mara / The ferrywoman}`. Two things stay
open for the i18n question: stable line ids for voice files and translation memory (paths shift
when lines are inserted; a formatter-written `# line: ...` tag is one answer), and addressee
(to whom a line is said), which some languages need and which the area's partner could supply.

**Host interface (sketch).** Each delivered line: text, tags, speaker path or none, speaker
name, cue or none. Each offered option: title, tags, path, `do`/`say`, its count. Calls:
`start(path, settings)`, `step()`, `pick(i)`, `stop()`, `idle()`, `ran_out()`, `peek(path)`,
plus qualities by path (`mara.trust`) and the character table (ids, cues, tags).

---

## 5. Recommendation

1. **Spoken lines (A3 + B2):** `mara: (stern) | text`, one PROSE line per head, speaker and cue
   checked against a `character` declaration. Tags (B1) for anything unchecked.
2. **Characters (F2):** `character NAME (cues) … end character` with an optional display-name
   text line, tags for the game, and persistent qualities (`mara.trust`). One new keyword.
3. **Runs (D2):** `finish` ends the run; the story idles with its state; the host starts any
   area by path, can `stop()` a run and `peek()` at what an area would show.
4. **Conversations (C2):** an area per character per level, its pile the priority list: quest
   beats, `meet`, `hello arrival`, a topic menu `again`, a bark area for one-liners. With the
   **arrival tweak** (only at the start of a visit) and **area visit counts** (`talk_mara > 1`).
5. **Files (E5):** a story is a file or a folder with a `story.krt`; files in a folder share its
   scope; subfolders are namespaces; no imports, no include. Recommended layout: a folder per
   level, a file per character in it (one file per level is equally valid and can be split
   later without renaming anything); the cast and the shared quest state at the root.

So, to the maintainer's question: **not one file per level with cards per character, but a
folder per level with an area per character** (in one file or one per character; the folder
is what matters). The area is the conversation's entry point and its pile is what makes "talk
to Mara" pick the right thing; the folder gives the level its namespace.

Cost: one keyword (32 total), no sigils, one row form, two small semantic tweaks, one changed
meaning (`finish`), and a goals.md wording change for multi-file stories.

---

## 6. Proposed changes to cards.md

Each item names the place and gives the new text. Section numbers are cards.md's.

**6.1 §1 Core idea.** Replace the sentence "Three rows move the story, and each ends the card or
option at once: `go pier` changes the area, `then paid` names the card to show next, `finish`
ends the story." with:

> Three rows move the story, and each ends the card or option at once: `go pier` changes the
> area, `then paid` names the card to show next, `finish` ends the run and hands control back
> to the game. A **character** is a speaker: `mara: (stern) | Ferry's not running.`

**6.2 §2.5 Keywords.** "These 31 words" → "These 32 words"; add `character` to the Structure
group. In §12.1 add `"character"` to KEYWORD. In §13 "31 keywords" → "32 keywords", in §15.5
"31 words" → "32 words".

**6.3 §3.1 The declaration tree.** Replace the first paragraph and the table with:

> A story is a tree of declarations. The story folder (or the story's one file) is the root;
> subfolders, areas, characters, formulas and routines are its children; an area's cards are its
> children, and a card's options are the card's children.
>
> | Scope | Holds |
> |---|---|
> | Outer | built-ins (§7) |
> | Folder (the root or a subfolder) | qualities, fixed values, formulas, routines, areas, characters, and its subfolders |
> | Items | kinds and their items (§3.4), a namespace of its own |
> | Area | the area's qualities, its cards, and every named option of its cards |
> | Character | its qualities and its cues |
> | Formula, routine | its parameters |

**6.4 §3.2 References.** In the table, change the `go A` row to
`| go PATH | an area | go pier, go dock.talk_mara |`, and add after the `name, a.b` row:

> | `area`, `a.area` read as a value | its visit count | `talk_mara > 1` |
> | `NAME:` before a text line | the line's speaker, a character | `mara: (stern) \| Ferry's not running.` |

**6.5 §3.3 Lookup.** Replace "parameters, then the enclosing area, then the file, then the outer
scope. Lookup is lexical. A routine is written at file scope, so it sees globals and its
parameters" with "parameters, then the enclosing area or character, then the folder the file is
in, then each enclosing folder up to the root, then the outer scope. Lookup is lexical. A routine
is written at folder scope, so it sees its folder's names, those above it and its parameters".
Add to the error examples: "`mara` alone as a value, for a character".

**6.6 New §3.5 Stories of several files.**

> ### 3.5 Stories of several files
>
> A story is one file, or a folder of files.
>
> - A **story folder** holds a **story file** named `story.krt` or `story.kreate`, and any number
>   of other `.krt` and `.kreate` files, in it and in its subfolders. All of them belong to the
>   story; no line names a file.
> - Files directly in the story folder declare into the root scope, as if they were one file.
> - Each subfolder is a namespace in the folder that holds it, named by the subfolder's name,
>   which must be an identifier (§2.4). Every file in it declares into that namespace. A file's
>   own name means nothing: moving a declaration to another file of the same folder changes no
>   name.
> - A folder's name is a name in its parent's scope: a subfolder `dock` and an area `dock` in
>   the same folder are a duplicate.
> - The story tags (§5.1) are the `#` lines at the top of the story file. `#` lines before the
>   first declaration of any other file are an error.
> - Every file is tokenized and parsed on its own; names are resolved after all files are
>   parsed.
> - A file compiled on its own is a story of one file and its own story file.
>
> Note: Zig's unit is the file, reached with `@import`. kreate's is the folder, as in Go's
> packages, so writers can split and merge files freely and no line names a file (goals §2.5
> rules out ink's `INCLUDE`).

**6.7 §4.1 Qualities.** Replace "Starting values are worked out in written order, at start."
with "Starting values are worked out at start, each after the values it reads, and in written
order within a file. A starting value that depends on itself, directly or through others, is an
error." Add: "`name = expr` inside a `character` block declares a quality of that character
(§4.8)."

**6.8 §4.5 Areas.** Replace "The story starts in the first area written." with:

> - The host starts a run in any area by its path (§8.5). When it names none, the run starts in
>   the first area of the story file.
> - An area's name read as a value is its visit count: how many times a run or a `go` has
>   started a visit to it, including the current one.

**6.9 §4.6 Cards.** In the card kind table replace the `arrival` row with
`| arrival | once per visit, at its start: only until a card of another kind has played in that
visit |`, and add after the table:

> Note: a plain card above an `arrival` card is a first meeting; the `arrival` card greets every
> later visit and never cuts into the first one:
>
> ```
> card meet                 // the first talk, once ever
>     mara: (stern) | Ferry's not running.
> end card
> card hello arrival        // the start of every later talk
>     mara: | Back again?
> end card
> ```

**6.10 New §4.8 Characters.**

> ### 4.8 Characters
>
> ```
> character mara (calm, smiling, stern, tired)
>     | {if met: Mara / The ferrywoman}
>     # portrait: mara
>     met = no
>     trust = 0
> end character
> ```
>
> - A character is a speaker (§5.8), declared at folder scope and closed with `end character`.
> - The names in parentheses are its **cues**: the ways its lines can be delivered (a face, a
>   tone). A spoken line may name one. At most 16.
> - The optional text line is the name the reader sees, worked out each time a line of the
>   character is printed. Without it, the name is the identifier. A second text line is an
>   error.
> - The tags after it belong to the character: data for the game, read through the host
>   interface (§10), never printed.
> - `name = expr` lines declare the character's qualities. They live as long as the story, like
>   globals, and are read and changed by path: `mara.trust + 1`.
> - A character is not a value: reading `mara` on its own is an error.

**6.11 §5 Rows.** Add to the row table:

> | Spoken line | `NAME: [(CUE)]` and one PROSE line with its tags | `mara: (stern) \| Ferry's not running.` |

In §5.2, "global, of the current area, or of another area by path" → "global, of the current
area, of another area by path, or of a character (`mara.trust`)". In §5.4 change "`go A`" to
"`go PATH`" and replace "`finish` ends the story." with "`finish` ends the run (§8.5): the story
hands control back to the host and keeps all its state."

**6.12 §5.7 Row boundaries.** Append: "A spoken line starts with a path, like an effect or a
use; after the path, `:` makes it a spoken line. Neither an identifier nor `:` continues an
expression, so a spoken line never joins the row before it."

**6.13 New §5.8 Spoken lines.**

> ### 5.8 Spoken lines
>
> ```
>     mara: (stern) | Ferry's not running.
>     mara: | Not until someone finds me a rope.
>     | She looked back at the water.
>     if errand == .asked: mara: | Any luck with that rope?
> ```
>
> - A spoken line is a path to a character, `:`, an optional cue in parentheses and one PROSE
>   line with the TAG lines after it. The cue must be one of the character's cues.
> - It holds one PROSE line, as a branch does (§5.5). The next PROSE line is a row of its own,
>   and a text line without a speaker is narration.
> - A spoken line may be the branch of a conditional or variation row.
> - Inline logic and tags work as in any text line. Glue (§9.2) between lines of two different
>   speakers is a run-time error.
> - A `say` title is the player's line and has no speaker.

**6.14 §8.1 State.** Replace "the current area and, per area, its visit number;" with "the
current area, or none while the story is idle, and, per area, its visit number;" and "every
quality, global and per area;" with "every quality: global, per area and per character;".

**6.15 §8.3 A step.** Replace the first paragraph with "A run starts with a visit to its area
(§8.4, §8.5), with the pick number where the last run left it (0 at the start of the story).
Then it runs in **steps**. A step ends at a pick or at `finish`." In step 2 replace "after
`finish`, the story ends" with "after `finish`, the run ends (§8.5)".

**6.16 New §8.5 Runs.**

> ### 8.5 Runs
>
> The story runs only when the host starts it. A **run** lasts from `start` to `finish`.
>
> - `start(A, settings)` starts a visit to `A` (§8.4), with the settings applied as a `go` line's
>   are, then steps.
> - `finish` ends the run. The story is **idle**: no area is current, and every quality, count,
>   variation counter and the RNG keep their state. The host may start the next run later, in
>   any area.
> - `stop()` ends a run between steps, as if the shown card had said `finish`.
> - Starting a run while one is going ends the old one first.
> - A stand-alone reader treats the first `finish` as the end of the story.
>
> Note: ink's `-> END` and `-> DONE` are both `finish`. Whether the game is over is game state,
> kept in a quality.

**6.17 §9.1 Lines.** Append: "Each line carries its speaker (the character's path, or none), the
speaker's name as worked out from its text line, and its cue, or none."

**6.18 §10 Host interface.** Replace the Driving bullet with:

> - **Driving.** `start(area, settings)` starts a run (§8.5); `step()` returns the printed lines
>   (text, tags, glue, speaker, speaker name, cue) and the offered options (title, tags, `do` or
>   `say`, the option's path, and its count, so a game can mark topics already asked);
>   `pick(i)`; `stop()`; `idle()` and `ran_out()`.
> - **Peek.** `peek(area)` returns the card a new visit to `area` would draw first, with its
>   tags, or none. It changes nothing (`needs` lines can't), so a game can mark characters that
>   have something new to say and hide the talk prompt of those with nothing.
> - **Characters.** Each character's path, cues and tags; its name and qualities by path.

Delete "`go(area)` between steps is allowed, as a hub or a debugging aid; it starts a visit like
a `go` row." (replaced by `start`).

**6.19 §11.1 Limits.** Change "Areas per story | 256" to "1024", "Variation sites" to "16384",
and add:

> | Files per story; folder depth | 1024; 8 |
> | Characters per story; cues per character | 256; 16 |

**6.20 §11.2 Compile-time errors.** Add to Names: "a speaker that isn't a character; a cue the
character doesn't have; a character read as a value; a folder name that isn't an identifier".
Add a group **Files:** "a story folder without a story file; `#` lines at the top of a file other
than the story file; a starting value that depends on itself". Add to §11.3: "glue between lines
of two speakers; `pick` or `step` while idle".

**6.21 §12 Grammar.** Change:

```ebnf
top       = quality | fixed | kind | formula | routine | area | character .
character = "character" IDENT [ "(" IDENT { "," IDENT } ")" ] [ PROSE ] { TAG } { quality }
            "end" "character" .
simple    = text_run | TAG | path_row | move .
branch    = PROSE { TAG } | TAG | path_row | move .   (* one text line, never a run *)
path_row  = path ( ( "=" | "+" | "-" ) expr | args | spoken ) .
spoken    = ":" [ "(" IDENT ")" ] PROSE { TAG } .
move      = "go" path [ "(" setting { "," setting } ")" ] | "then" IDENT | "finish" .
```

(`change` is renamed `path_row`, since a spoken line shares its start.)

**6.22 §12.7 Lookahead.** Add rows:

> | Top-level declaration | adds `character` | 1 |
> | Character: cues, name line, tags, quality, close | `(`, PROSE, TAG, IDENT, `end` | 1 |
> | Row after its path: effect, use, spoken line | `=` `+` `-`, `(`, `:` | 1 |
> | Spoken line: cue or text | `(` or PROSE | 1 |
> | `go` path goes on | `.` or not | 1 |

and in the row "Option: name, or a fallback whose first row starts with a name" add `:` to the
set `= + - ( .`.

**6.23 §13 Conformance.** Add rows: "§1 Files | each file is tokenized and parsed alone; names are
resolved across files afterwards" and "§2.5 Files | a folder is a story and no line names a
file". In "§5 Small", "31 keywords, one card template, seven rows" → "32 keywords, one card
template, eight rows".

**6.24 §16 From ink.** Add rows: "`INCLUDE` | the story folder: every file in it belongs to the
story", "`Mara: text` or `# speaker:` by convention | spoken line `mara: \| text`",
"`ChoosePathString` from the game | `start(\"dock.talk_mara\")`". Change "`-> END`, `-> DONE` |
`finish`" to "`-> END`, `-> DONE` | `finish`: ends the run; the game decides what's next".

**6.25 §17 Writer's guide.** Add after the Options part:

> **Who speaks.** Put the speaker's name and a colon before the `|`: `mara: | Back again?`. Add
> how it is said in brackets: `mara: (tired) | Back again?`. A `|` line with no name is
> narration. Your characters, and the faces each one has, are listed once with
> `character mara (calm, smiling, stern, tired)`.
>
> **Conversations in a game.** Give each character an area per level: `area talk_mara`. The
> game starts it when the player talks to her. Put what matters most on top: the pile shows the
> first card that can be played. `finish` ends the conversation and hands back to the game;
> everything the story remembers stays.
>
> **Your story as a folder.** Put `story.krt` and your other files in one folder. Files in the
> same folder can use each other's names. A folder inside, like `dock/`, is a group: it sees
> everything above it, and from outside you write its name first: `dock.talk_mara`.

**6.26 §15 Open questions.** Add:

> ### 15.7 The player's voice
> A `say` title has no speaker. A game with a voiced, named protagonist may want `say` titles
> attributed and cued; a `player` mark on one character would do it.
>
> ### 15.8 Stable line ids
> Voice files and translation memory need ids that survive edits. Paths shift when lines are
> inserted; a formatter-written tag is one answer (see the i18n question).

---

## 7. Proposed changes to goals.md

Needed only if E5 (folders) is adopted; A3, D2 and F2 need no goals change. Each is a separate
change for the maintainer to approve.

**7.1 Decided questions → Namespaces.** Replace

> Globals (qualities, fixed values, formulas, routines, areas) share the file's scope; an area's
> qualities, cards and named options share the area's.

with

> Globals (qualities, fixed values, formulas, routines, areas, characters) share the scope of
> the folder they are written in. A story is one file, or a folder whose files share its scope;
> each subfolder is a namespace of its own (`dock.talk_mara`), and no line names another file.
> An area's qualities, cards and named options share the area's; a character's qualities and
> cues share the character's.

and in the next sentence add "`mara:` before a text line its speaker" to the list of reference
forms, after "`.Kind` every item of a kind".

**7.2 Departures from Zig.** Add a row:

> | A file is a struct, reached with `@import` | A folder is a namespace; every file in it shares its scope, and nothing is imported | Writers split and move files without renaming anything, and no line names a file (§2.5 rules out ink's `INCLUDE`) |

**7.3 (deferred, only if B5 is wanted later) Comments §2.** Replace "`///` (exactly three
slashes) and `//!` are reserved. They are tokenizer errors, not comments, so giving them a
meaning later can't change existing scripts. A possible later use of `///` is notes for
translators and voice actors attached to a line." with "`///` (exactly three slashes) starts a
note for translators and voice actors, attached to the text line before it. The runtime never
sees it. `//!` is reserved: a tokenizer error, not a comment." Not recommended now.

---

## 8. Uncertain

- **Folders as namespaces** depart from Zig and need goals 7.1 and 7.2. E3 (Zig-style imports)
  is the conforming fallback, at the cost of an import line per file.
- **The arrival tweak** changes a decided rule. No sample changes, but a writer who wanted an
  `arrival` card to come up mid-visit when its `needs` turn true loses that.
- **`finish` as end of run** merges ink's END and DONE. If the maintainer wants the script to be
  able to end the *game*, that is a quality today; a second word would bring the confusion back.
- **Naming:** a character and its conversation area can't share a name, so `talk_mara`. A
  separate speaker namespace was considered and rejected (§4).
- **The player's lines** (`say` titles) have no speaker; fine for silent protagonists, open for
  voiced ones (15.7).
- **Limits** for a full game are guesses.
- None of this has been run through a parser; the lookahead claims are by inspection, like the
  earlier explorations'.
