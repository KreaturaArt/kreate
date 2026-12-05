# cards.md vs Screenplay+

Round 4, part 1 ([BRIEF](../BRIEF.md)). A topic-by-topic comparison of today's reference
design, [cards.md](../../../cards.md), with the
[Screenplay+ draft](../../round3-drafts/screenplay-plus/DRAFT.md) ("Plus" below). Plus is
cards.md with changes. Where this file says nothing, Plus keeps cards.md's rule.

The same content in both: the Plus showcase is in
[showcase/](../../round3-drafts/screenplay-plus/showcase/), and the same story in today's
cards.md is in [cards/harbour.krt](cards/harbour.krt) and [cards/market.krt](cards/market.krt),
with a `// GAP:` comment at each place where cards.md can't say what Plus says, and a
`// NOTE:` at each workaround that keeps the behaviour.

No parser exists. Every claim here, the two `.krt` files included, was checked by reading
only. Status words: **unchanged**, **changed**, **new** (Plus adds it), **removed** (Plus
drops it).

---

## 1. Files and namespaces — changed

- **cards.md:** a story is one file. The file is the root scope; areas, formulas and routines
  are its children (§3.1). No line names another file, because there is no other file.
- **Plus:** a story is one file or a folder marked by `story.krt`. Files in one folder share
  its scope; each subfolder is a namespace (`market.square`). No line names a file. A
  subfolder `l10n/` is skipped. Limits: 1024 files, folder depth 8.

```
// cards.md: everything in one file (market.krt appended to harbour.krt)
go square                       needs talk_mara.wave > 0
// Plus: a folder per level, paths cross levels
go square                       with harbour.pip.at_market
```

- **Gain:** a level, or a character, is a file of its own. Writers split and move files
  without editing any line. Two writers rarely touch the same file.
- **Cost:** a new scope rule, a magic file name and a magic folder name. A path can now reach
  into another level, so one level's content can sit in another level's folder (Pip's market
  lines). cards.md has none of these rules, and a one-file story needs none. In the rewrite,
  the level's four files become one and every name is global to both levels.

## 2. Characters and speakers — new

- **cards.md:** no characters. A speaker can only be a tag after the line, a convention the
  compiler doesn't know. A character's state is a global with a prefix.
- **Plus:** `character NAME (cues) … end character` declares the on-screen name (a translated
  line), cues, `quality` lines and side cards. A spoken line is `path: (cue) | text`. A `|`
  line without a head is narration. Speaker and cue are checked.

```
// cards.md (quarrel)                     // Plus (quarrel)
| Oskar! Your ice is melting into…         wren: (sharp) | Oskar! Your ice is melting into…
# speaker: wren
# cue: sharp
```

- **Gain:** the script reads like a screenplay. A misspelt speaker or cue is a compile error.
  The game, the voice studio and the translator all get the speaker. The market's 25 spoken
  lines cost 25 lines in Plus and 85 in cards.md (29 text lines, since Hilde's two inline
  forms became rows, plus 56 tag lines).
- **Cost:** one keyword, one block kind and its closer, a 256-character limit, and a name
  clash rule: the conversation area needs its own name (`talk_mara`, not `mara`). Tags in
  cards.md are free-form: a game can add any speaker data without a language change. That
  flexibility is the one thing tags do better.

## 3. Declarations and effects — changed

- **cards.md:** `name = expr` at file scope declares; inside a body the same line is an effect
  (open question §15.1). Area qualities sit in the header: `area customer(who = "", …)`.
- **Plus:** `quality NAME = expr` declares, at folder scope, at the top of an area (reset each
  visit) and in a character. A line that starts with a name is always an effect, a use or a
  speaker. In `x + v` and `x - v`, `v` is one term: `stock - price - 1` is an error.

```
// cards.md                               // Plus
feud = 0                                  quality feud = 0
area wren_stall(haggles = 0)              area wren_stall
                                              quality haggles = 0
```

- **Gain:** §15.1 is gone. `name:` in a body can only be a speaker, never a declaration.
- **Cost:** one keyword, 8 bytes per declaration, and the area header loses its one-line
  look. The one-term rule is one more rule to learn; cards.md parses `stock - price - 1`
  fine and gives the arithmetic answer.

## 4. Counts and history — changed

- **cards.md:** a card or option name read as a value is its count (`pier.gulls > 0`);
  `x.ago` is the picks since it last played. Areas aren't values. One concept: a number.
- **Plus:** a bare card, option or area name is `yes` once it played, was picked or was
  visited. `x.times` is how often, `x.this_visit` how often in the current visit of the
  current area, `x.ago` the picks since. Areas count visits (`talk_mara.times`), and
  `area.ago` is the picks since the latest visit began. A bare self-name, and `x.ago` inside
  `x` (except in its `needs`), are errors.

```
// cards.md                               // Plus
card greeting arrival                     card greeting
    if greeting == 1: | You're late.          if talk_mara.times == 1: mara: (stern) | …
needs asked_ferry == no                   needs ferry.this_visit == 0
if greeting.ago > 2: | Finally.           if talk_mara.ago > 2: mara: | Finally.
```

- **Gain:** "has it happened" reads as a fact (`needs oskar_stall.herring`). Once per
  conversation is one `needs` line instead of an area flag, a `needs` and an effect
  (cards.md needs three flags in the showcase: `asked_ferry`, `gossiped`, `haggles`). The
  visit count is the area's, not a stand-in arrival card.
- **Cost:** three member names no card, option or area quality may use; two new errors; per
  card and option a visit stamp and a count within it in the saved state. cards.md's single
  number is easier to explain, and a reader never wonders whether a name is yes/no or a count.

## 5. How often a card plays — changed

- **cards.md:** the kind word says it. None: once for good. `again`: every draw. `arrival`:
  once per visit. `followup`: only by `then`. `side`: joins. Explicit on every card.
- **Plus:** the shape says it. No kind word and no options or `with` (a passage): once per
  visit. No kind word with options or `with`: every draw. `once` / `again`: once in the story
  / every draw (passages only). `followup`, `side`, `side again`. `arrival` is gone; `again`
  on a card with options is an error. Editors show the derived kind.

```
// cards.md                               // Plus
card noise arrival                        card noise
card quarrel                              card quarrel once
card around again                         card around
```

- **Gain:** fewer words where writers spend time: the market writes 8 kind words on 16 cards
  in Plus (3 of them `side`), 10 on 14 in cards.md. 03 stops saying `again` everywhere
  (open question §15.4).
- **Cost:** the rule is implicit. A writer who forgets `once` on `quarrel` gets the argument
  on every visit, quietly; Plus found no cheap compile check. In cards.md, a forgotten
  `again` on a menu shows up at once (the menu doesn't come back), and a forgotten `arrival`
  plays the card once, which is the safe failure. cards.md is safer here.

## 6. Options: once and again — unchanged

- **cards.md:** an option can be picked once; `again` makes it stay. A fallback is a `do`
  without a title.
- **Plus:** the same. Plus only adds that `again` on a card with options is an error.

```
do again ? Back to the square             do again ? Back to the square
```

- **Gain / cost:** none. The market writes `again` on 12 options in both (of 16 in cards.md,
  17 in Plus, which adds the standoff's untitled `do`).

## 7. `then` vs `ask`, and saved state — changed

- **cards.md:** `then C` is a move: card `C` shows next, and the option ends. An answer can't
  come back, so ink's gather is a second `followup` card that every answer names. The saved
  state holds "a pending `then` target, only within a step" and no reading position.
- **Plus:** `ask C` (a row of an option) offers follow-up card `C`'s options; after the pick,
  the asking option carries on after the `ask`. `C` is written below every card that asks it,
  so asks can't loop; at most 8 wait. Saved as the option's path plus which `ask` it is; on a
  patch that breaks that, the ask is dropped and the pile draws. `then` is gone.

```
// cards.md                               // Plus
    then come_along                           ask come_along
card think_on_it followup                     mara: | Think on it.
    | Think on it.
```

- **Gain:** an option's story reads top to bottom, gather included. No graph of follow-up
  cards; asks can't loop (cards.md relies on the 64-cards-per-step limit to catch loops).
- **Cost:** a reading position in saved games, bounded but real, and a patch can drop a
  waiting question silently. `ask` works only from options, so the standoff asks through an
  untitled `do` (DRAFT I7). cards.md's `then` is a row of a card too, so its standoff is more
  direct. Unsure: cards.md §8.1 doesn't say how a save made while a follow-up's menu waits
  restores that menu, and §8.3 doesn't say clearly whether the pick in a follow-up starts a
  new step, which decides whether the menu card may be drawn again after `think_on_it`. The
  rewrite assumes it may.

## 8. Side cards and `with` — changed

- **cards.md:** a `side` card joins every card with options in its own area while its `needs`
  hold, follow-ups included. Its text prints on every step it joins, its options come before
  the card's own. It is looked up in its area.
- **Plus:** a card names the side cards that join it, where they go among its options: `with
  pip.on_pier`. `with` takes paths, so a side card may live in another area or a character.
  It is looked up where it is written. Its text prints once per visit; `side again` prints it
  every step. A side card nobody names is an error.

```
// cards.md (in the square's menu)         // Plus
do ? Ask Pip for a tip                     with wren.signpost, oskar.signpost, hilde.signpost
    needs talk_mara.wave > 0               with harbour.pip.at_market
```

- **Gain:** each merchant's sign and all of Pip's lines live in their own files. No guard
  flag against repeated side text. Option order is where the `with` stands.
- **Cost:** a second lookup rule (a side card sees its home, not the card it joins), side
  text state per side card, `side again`, and cross-level content. In the showcase, cards.md
  side cards would have joined the follow-up menus too, so the rewrite drops them and writes
  the signs and Pip as plain options of the menu card, plus a `pip_seen` flag. For one menu
  card in one file that is simpler than any side card; it fails when many cards share them
  (03's rooms), where cards.md's "joins every card" is exactly right.

## 9. Conditionals and `also:` — changed

- **cards.md:** a branch is one row. Two rows under one condition repeat the `if`, worked out
  twice, so text must come before an effect that changes the condition. Longer: a routine.
- **Plus:** a branch is a row plus up to three `also: ROW` lines, under one condition worked
  out once.

```
// cards.md                               // Plus
if mara_trust >= 1: | Glad it's you.      if mara.trust >= 1: mara: (warm) | Glad it's you.
if mara_trust >= 1: mara_trust + 1            also: mara.trust + 1
```

- **Gain:** effect-first branches keep ink's order (02's warm weather); no double test.
- **Cost:** one keyword, a goals §3.6 rewording, and `also` after `else:` can read as
  "always". cards.md's rule is shorter, and its trap (the second test sees a changed value)
  is avoided by ordering.

## 10. Inline choices and plural — changed

- **cards.md:** `{if c: a / b}`, `{stopping|cycle|shuffle: a / b}`; choices are trimmed, so
  spaces go inside them; one nesting level (`{expr}` inside a choice); `\/` only in choices.
  Once-only is an empty last choice. Plural is an `if`.
- **Plus:** spacing rule S2 (an empty form takes one space with it: `rang {if day > 1:
  again}.`), `once` as a variation word, nesting up to 3 braces, `\/` anywhere, and
  `{plural n: one / other}`, where each language gives its own forms.

```
// cards.md                               // Plus
{coins} {if coins == 1: coin / coins}     {coins} {plural coins: coin / coins}
{stopping: a / b / }                      {once: a / b}
```

- **Gain:** plurals that Polish or Russian can translate; lines typed as they read.
- **Cost:** a keyword, a space rule writers must trust, and a second scanner with a 3-deep
  stack instead of one level. cards.md's trimming is one rule with no exceptions.

## 11. Text, column limit, glue — changed

- **cards.md:** no column rule of its own; TigerStyle's 100 columns would apply. The cards
  samples break it in 6 text lines. Inline logic can't cross a line end, so a long sentence
  is split with glue, and a long variation becomes variation rows. Glue works everywhere.
- **Plus:** code lines stay at 100 columns; a line ending in a `|`, `?` or `///` token has no
  limit (editors soft-wrap). Glue between two speakers' lines is a run-time error.

```
// cards.md (Hilde, kept under 100)       // Plus
stopping: | Good morning, young one. …    hilde: (warm) | {stopping: Good morning, young one.
# speaker: hilde                              Mind the step. / Back again? … / Ah, … }
```

(Plus's line is one line of 144 columns; it is wrapped here only.)

- **Gain:** a sentence is one line, one catalog entry, one voice take.
- **Cost:** long lines in diffs and reviews. The rewrite needed two variation rows (6 lines
  plus 12 tag lines for Hilde) and one guarded row split after its `:`, which cards.md §5.5
  allows but §2.2 says the formatter undoes: an open point in cards.md either way.

## 12. i18n and what a translation office gets — new

- **cards.md:** nothing is specified. Text sits in line tokens, so a tool can find it, but
  quoted strings also print (`"Ned the sailor"`), plurals are English `if`s, `///` is an
  error, and there are no IDs, no speakers and no notes.
- **Plus:** the kit (visible text only in `|` and `?` lines, `plural`, `///` notes, tags are
  data, K7's rules on what a translation may change) plus a line catalog: `kreate lines`
  gives every text line, title and character name a generated ID kept in `l10n/lines.lock`
  and `l10n/story.pot`; one `l10n/<code>.po` per language is the source of truth; export to
  XLIFF 2.0, PO or CSV; per-line staleness; fallback per line; a read-only preview per
  language.

```
// cards.md: what a tool can extract      // Plus: de.po entry
| You're late.   (no ID, no speaker)      msgctxt "PKAC1"  speaker: Captain Mara, cue: stern
# speaker: mara  (only by convention)     msgid "You're late."   msgstr "Du kommst spät."
```

- **Gain:** an office works in memoQ or Trados with stable IDs, speaker, cue, character note
  ("Sie"), condition in words and length limits per unit; one edited line flags one entry.
  The ID doubles as the voice-over take name.
- **Cost:** a mandatory tool run before each commit that touches text; `story.pot` and
  `lines.lock` conflict on parallel edits until it reruns; a reserved folder; translators see
  lines, and scenes only in a generated preview. cards.md costs nothing today, but every one
  of these problems is still ahead of it.

## 13. Reserved words, dot names, `@` built-ins — changed

- **cards.md:** 31 keywords, reserved everywhere; built-ins (`max`, `count`, `turns`) live in
  an outer scope and can't be redeclared; `.x` is `.` plus a name, so `.end` is an error.
- **Plus:** 36 keywords (adds `character plural ask once also with quality`, drops `then
  arrival`). `.name` is one token, never a keyword: items are declared with their dot. Built-
  ins are `@name(…)` and reserve nothing. `times`, `ago`, `this_visit` are blocked as names.

```
// cards.md                               // Plus
kind Side: undecided, wren, oskar, neither    kind Side: .undecided, .wren, .oskar, .neither
formula pepper_price = max(5 - …, 1)          formula pepper_price = @max(5 - …, 1)
```

- **Gain:** items and built-in names never block a writer's word (`.end`, a card `count`).
- **Cost:** five more keywords, among them `with`, `once`, `also`, `quality`, `character`,
  which writers may want as names; an `@` on 33 built-in calls in the Plus files. Net, Plus
  blocks fewer words (36 + 3 member names against 31 + 16 built-ins + `ago`) but has more
  keywords to learn.

## 14. Ending a run and the host API — changed

- **cards.md:** `finish` ends the story. The host has `start()`, `step()`, `pick(i)`,
  `finished()`, `ran_out()`, and `go(area)` between steps "as a hub or a debugging aid".
- **Plus:** `finish` ends the run; the story idles with all its state. The host calls
  `start(path, settings)`, `stop()`, `idle()`, `peek(path)`. A stand-alone reader treats the
  first `finish` as the end.

```
// cards.md: a convention                 // Plus
go idle      // area idle: a lone `do again`   finish
host: go(talk_mara)                       host: start("harbour.talk_mara")
```

- **Gain:** a game's many short conversations are the model, not a workaround. In cards.md
  the rewrite needs an `idle` area with a self-taken fallback; the story never finishes, the
  host must watch the current area, and each return costs one pick that `turns()` and every
  `.ago` count.
- **Cost:** a run/idle state and four host calls to specify; `finish` means two things
  depending on the host. cards.md's model is the simpler one for a stand-alone story.

## 15. Limits — changed

| Limit | cards.md | Plus |
|---|---|---|
| Areas; variation sites | 256; 4096 | 1024; 16384 |
| Files; folder depth | 1 | 1024; 8 |
| Characters; cues each | none | 256; 16 |
| Waiting asks | none (no `ask`) | 8 |
| `also` lines per branch | none | 3 |
| Inline nesting | 1 level | 3 braces |
| Picks | not stated | 2^31 − 1 |

Everything else is unchanged. Both stay TigerStyle: every new structure has a bound.

## 16. Lexing and lookahead — changed, within goals

- **Line independence (goals §1):** kept. Plus adds three tokens, each decided by bytes on
  the line: `///` (a note line token, today an error), `.name` (DOT_NAME, after `.` a letter;
  `1.5` is still a decimal), `@name` (BUILTIN; `@"…"` stays the identifier escape, told
  apart by the next byte).
- **First token decides (goals §2.4):** kept. A spoken line starts with an identifier, as an
  effect does; the token after the path (`:` vs `= + - (`) decides, k = 1 after the path.
- **Explicit nesting (§3):** `end character` is a new closer; `also:` is a row like `else`,
  and needs the §3.6 rewording.
- **LL(k):** Plus stays at k = 2 (option name or fallback: IDENT, then `= + - ( : DOT_NAME`).
  Every top-level and area-level line now starts with a keyword (k = 1); cards.md's top
  level starts quality lines with IDENT, still k = 1.
- **No terminator (goals §4.7):** kept. No row starts with `-`, `(`, `.`, `[` or DOT_NAME, and
  `:` after a path can't continue an expression.
- **Parsing never depends on declarations (§4.4):** kept. `ask c`, `with p`, `mara:` and `@f`
  are visible forms.
- **Not grammar but state:** `ask`'s saved position and shape-derived kinds are run-time and
  semantic rules. They touch no parsing goal.

## 17. goals.md changes needed

cards.md needs none: goals.md describes it. Plus needs 13, each with the maintainer's yes
(DRAFT §5). Grouped:

1. **`///` notes** (3 changes): §2 Comments item 2, the Departures comments row and the
   Sigils bullet: `///` becomes a note attached to the line above; `//!` stays reserved.
2. **Names** (2): §2.5 and a Departures row: a word after `.` is part of its token and never
   a keyword; built-ins are `@name(…)`.
3. **Row groups** (2): §3.6 and the Sigils bullet: a row group (`if`, `also`, `else`) is not a
   block because each row follows its own keyword.
4. **Namespaces** (3): folders as scopes and characters; the reference forms (`@f`, `ask c`,
   `with p`, `mara:`; no `then c`); bare names as yes/no with `.times`, `.this_visit`, `.ago`.
5. **Departures** (1): a folder is a namespace and nothing is imported, against Zig's
   `@import`.
6. **ink features** (2): the shape rule for how often a card plays, and `ask` with its
   gather replacing `then`.

None touches §1 or §4 (lexing, LL(k)). All are in "Decided questions", the comment rules,
§2.5 and §3.6.

---

## 18. Measured numbers

Code lines are lines that are neither blank nor only a comment; tags count. Counted with a
throwaway script over the files as they are now.

| What | cards.md | Plus |
|---|---|---|
| Sample 01 / 02 / 03 code lines | 99 / 162 / 185 (446) | 102 / 174 / 183 (459) |
| Harbour code lines | 76 (5 cast tags, 3 the market's) | 52 (story 2, mara 41, pip 9) |
| Market code lines | 186 | 137 (131 in four files plus Pip's 6) |
| Speaker and cue tag lines (harbour; market) | 17; 56 | 0; 0 |
| Spoken lines (harbour; market) | 12; 29 (Hilde's 2 inline forms split into rows) | 12; 25 |
| `then` / `ask` rows in the showcase | 7 | 2 |
| Kind words on cards (harbour; market) | 5 on 5 cards (1 is `idle`); 10 on 14 | 2 on 4; 8 on 16 |
| Keywords | 31 | 36 |
| Card kind words; behaviours | 4 (`again arrival followup side`); 5 | 4 (`once` for `arrival`); 7 |
| Closers | 4 (`end area card formula routine`) | 5 (adds `end character`) |
| Built-in calls with `@` | 0 (32 plain calls in the samples) | 33 |
| Lines over 100 columns | samples 6, rewrite 0 | samples 4, showcase 4 (allowed) |
| Flags for `this_visit` or side text | 5 (`asked_ferry haggles gossiped pip_seen ×2`) | 0 |
| `// GAP` in the rewrite (harbour; market) | 14 (8; 6) | n/a |
| `// NOTE` workarounds in the rewrite | 13 (6; 7) | n/a |

Read the code-line numbers with care. Without speaker tags, the cards.md market is 130 code
lines against Plus's 137: the structure costs about the same. Nearly all of the difference
is speakers.

## 19. Risks of switching

1. **Silent replays.** The shape rule makes "once per visit" the default for passages. A
   one-time event without `once` repeats on every visit with no error. cards.md fails loud
   or safe here.
2. **Saved-game positions.** `ask` puts a reading position into saves. The patch rule is
   defined, but a patch may drop a waiting question without telling anyone.
3. **Mandatory tooling.** Text edits need `kreate lines` before commit, and two generated
   files conflict on parallel edits. A team without the tool in CI gets stale IDs.
4. **More rules at once.** Folder scopes, character scopes, foreign side-card lookup, side
   text once per visit, `this_visit`, `also`, S2 spacing, 3-deep inline nesting, the column
   exemption: each is small, together they are a second design to specify and test.
5. **Keywords.** 36 reserved words, with common ones (`with`, `once`, `also`), plus three
   member names.
6. **goals.md churn.** 13 changes need approval; if some are refused (say `///`), parts of
   Plus (character notes, i18n context) lose their footing.
7. **Unproven size.** No parser exists for either; Plus has the larger surface to build and
   to get wrong. The samples 01–03 are first-person prose and don't exercise speakers.

## 20. Migration note

Kept verbatim from cards.md (Plus changes nothing): the lexer's four line sigils and the
inline `{ }` and `\` rules; `|`, `?`, `#`, `//`; areas, cards, options, `do`/`say`, titles,
fallbacks, `needs`; effects `= + -`; `go` with settings; `finish` as a word; formulas (one-line
and table) and routines, `host routine`; kinds and item sets with their operators; types,
precedence, printing; the pile, drawing, steps, side-card join order inside a step; most limits;
`end` plus keyword closers; `fixed`; `@"…"`.

Rewritten in a cards.md script moving to Plus:

- `name = v` at file scope → `quality name = v`; area header settings → `quality` lines.
- Card kinds: drop `again` on cards with options; `arrival` → no word; a plain passage that
  must not repeat on a revisit → `once`; a plain card with options that should be used up
  needs a rethink (it now stays).
- Counts: `x > 0` → `x`; `x == 0` → `not x`; other count uses → `x.times`; arrival-card
  counts used as visit counts → `area.times`; `x.ago` inside `x` → the area's `.ago`.
- Flags for once per visit → `x.this_visit`; side-text guards → nothing.
- `then` → `ask` plus moving the gather card's rows after the `ask`; `then` to a place →
  `go` to an area.
- Side cards: add `with` lines where they join; `side` that must print each step → `side
  again`.
- Built-ins → `@name(…)`; items → declared with their dot.
- Speaker tags (if a project used them) → `name: (cue) |`; `// note` → `///`.
- English `{if n == 1: …}` plurals → `{plural n: …}`; quoted printed strings → `|` lines in
  formulas.
- One file → a folder with `story.krt`, if wanted; a one-file story stays valid as it is.
