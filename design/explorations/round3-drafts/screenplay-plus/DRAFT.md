# Draft: Screenplay+

**Focus.** A game's dialog is many short conversations between characters, so a conversation
reads like a script: `mara: (stern) | You're late.`, a file per character with its
conversation, menus that stay by themselves. This revision of the screenplay draft keeps
that and takes the cheapest fix for each of its downsides: a line catalog for translators,
keyword-led declarations, side characters that keep their own lines, and a harmless `ask`.

Files: [01](01_last_ferry.krt), [02](02_market_days.krt), [03](03_lighthouse_night.krt);
the story folder [showcase/](showcase/) with two levels, the Mara scene in
[harbour/](showcase/harbour/) (read [mara.krt](showcase/harbour/mara.krt) first) and the
market in [market/](showcase/market/) (read [square.krt](showcase/market/square.krt) first);
the German in [showcase/l10n/](showcase/l10n/): [de.po](showcase/l10n/de.po) (the source of
truth), [story.pot](showcase/l10n/story.pot) (excerpt), [lines.lock](showcase/l10n/lines.lock),
an [XLIFF excerpt](showcase/l10n/export/de/story.de.xlf) and the read-only previews in
[preview/de/](showcase/l10n/preview/de/); [summary.json](summary.json).

No parser exists. The only check is re-reading each file against the ink originals, the
showcase spec and the market brief, line by line; lookahead claims are by inspection. The
l10n files were written by a throwaway script from one table, so IDs, line numbers and
contexts agree with the sources; the IDs are made up.

## 1. Changes against cards.md

In the order of the round-3 topics. Every rule of the chosen option's NOTES applies unless
this says otherwise.

### 1.1 Dialogs (round3/dialogs A3, B2, C2, D2, E5, F2)

- **Spoken line** (new §5.8): a path to a character, `:`, an optional cue `(NAME)`, one PROSE
  line with its tags and notes. A `|` line without a head is narration. It may be a branch
  (`if c: mara: | …`). `say` titles are the player's and have no speaker. Glue between two
  speakers' lines is a run-time error.
- **Character** (new §4.8): `character NAME (cues) … end character`, at folder scope: a
  required name line (the on-screen name, translated like any line), tags, notes, `quality`
  lines (`quality trust = 0`, alive for the whole story) and `side` cards (§1.10). It is
  declared in the folder of the level it belongs to, in its own file next to its conversation
  area; a character who speaks in cards of several levels goes to the root. `mara` alone is
  not a value. At most 16 cues, 256 characters.
- **`finish` ends the run**, not the story (new §8.5): the story idles with all its state. The
  host calls `start(path, settings)`, `stop()`, `idle()`, `peek(path)`. A stand-alone reader
  treats the first `finish` as the end, so ink's `-> END` and `-> DONE` are both `finish`.
- **A story is a file or a folder** with `story.krt` (new §3.5). Files in one folder share its
  scope; each subfolder is a namespace (`market.square`). No line names a file. A subfolder
  named `l10n` is not part of the story: it holds the translation files (§1.2).
- Layout convention: a folder per level; per character a file with its character block and
  its conversation area. Limits: areas 1024, variation sites 16384, files 1024, depth 8.

```ebnf
top       = quality | fixed | kind | formula | routine | area | character .
character = "character" IDENT [ "(" IDENT { "," IDENT } ")" ] PROSE { TAG | NOTE }
            { quality } { card } "end" "character" .        (* only side cards *)
path_row  = path ( "=" expr | ( "+" | "-" ) product | args | spoken ) .
spoken    = ":" [ "(" IDENT ")" ] PROSE { TAG | NOTE } .
move      = "go" path [ "(" setting { "," setting } ")" ] | "finish" .
```

### 1.2 i18n: the line catalog (round3/i18n A, the full kit, B's mirror as a preview)

- **Kit** (K1–K9): reader-visible text only in `|` and `?` lines, a formula value may be a
  text line; `{plural n: one / other}` (keyword `plural`); `///` notes attached to the line or
  header above; tags data except keys in `# translated_tags:`; values print in the line's
  language; spaces collapse; K7's rules on what a translation may change; language files.
- **IDs.** `kreate lines` gives every text line, title and character name a generated ID
  (five base-32 characters) and keeps it in `l10n/lines.lock` (ID, owner, place, fingerprint,
  state) and `l10n/story.pot` (the gettext template with context). Matching is a line diff
  per owner (card, option, character, formula, routine): an unchanged or moved line keeps its
  ID, a line edited in place keeps its ID and turns *changed*, anything else is new, and a
  retired ID never returns. `# id: K7Q2M` pins one by hand. IDs never come from position.
- **Catalogs.** One `l10n/<code>.po` per language, the source of truth; `kreate export`
  writes XLIFF 2.0, PO or CSV, `kreate import` checks (K7) and merges. Staleness is per line:
  a changed line is fuzzy with the old English (`#|`) and keeps showing its old translation
  until fixed; `--strict` refuses it for a release. Fallback is per line (`de_AT` → `de` →
  source).
- **Every unit** carries its path and kind (`market › square › quarrel · text 4 of 7`), how
  often its card plays, the speaker with on-screen name and cue, the character's note, when it
  shows (conditions in words), the writer's `///` note, length limits and the line ID as the
  voice-over take name. A `///` after a character's name line is the character's note and goes
  into every unit she speaks (Hilde's "Sie").
- **Preview.** `kreate preview de` writes the source with the German in place and the ID and
  English above each line to `l10n/preview/de/`, read-only and overwritten on each run.
- Language files (K8) live in `l10n/<code>/` and only their language sees them.

### 1.3 Declarations (round3/decl-vs-effect B, with its one-term rule)

`quality NAME = expr` declares every quality: at folder scope, as lines at the top of an area
(reset each visit; they replace the header parentheses), and in a character. A line that
starts with a name is always an effect, a use or, with `:`, a speaker, and only bodies hold
them. In `x + v` and `x - v`, `v` is one term: `stock - price - 1` is an error. `go` settings
keep `name = expr`. `fixed NAME = expr` as before.

```ebnf
quality = "quality" IDENT "=" expr .
area    = "area" IDENT [ "shuffle" ] { quality } { card } "end" "area" .
```

### 1.4 Histories (round3/counts-vs-qualities C, plus `this_visit`)

A card, option or area name read as a value is `yes` once it played, was picked or visited.
`x.times` is how often, `x.ago` the picks since (§1.8), and **`x.this_visit`** how often card
or option `x` played or was picked since the current visit of the current area began
(`needs ferry.this_visit == 0`: once per conversation). Reading a card's, option's or area's
bare name inside itself is an error (always yes there). `times`, `ago` and `this_visit` can't
name a card, option or area quality. State per card and option gains the visit (area and visit
number) of its last play and a count within it.

### 1.5 `ask` (round3/then-jump D, with E's rule for places)

`ask C` (a row of an option) plays the follow-up card `C` and offers its options; once one is
picked, the asking option carries on after the `ask`: ink's gather. A move inside ends all of
it. `C` is written below every card that asks it, so asks point down and can't loop; at most
8 wait at once. A stitch that is a place is an area. `then` is gone.

- **Saved form.** Each waiting ask is the asking option's path and the ordinal of the `ask`
  among that option's `ask` rows (`market.square.standoff#1, ask 1`), never a row index. An
  unnamed option's path uses its title's line ID (§1.2); a fallback uses its card's path and
  its place among the card's fallbacks. The offered menu is saved as the asked card's path.
- **After a patch.** On load, each waiting ask resumes after the n-th `ask` of its option if
  that option exists and its n-th `ask` still names the same card; the menu is rebuilt from
  the card as it is now. Otherwise that ask and every ask inside it are dropped and the story
  draws from the pile, as if the option had ended without a move.
- **cards.md §1.** "There are no diverts, knots, labels, weave depths, threads or tunnels, and
  nothing tracks a reading position inside a card." → "There are no diverts, knots, labels,
  weave depths, threads or tunnels. The one position the story keeps is a question that
  waits: at most 8 of them, each saved as the asking option and which of its `ask` rows it is,
  never a row number, so a story edited between saving and loading still carries on after the
  same question, or drops it (§5.8)."

```ebnf
simple = text_run | TAG | path_row | move | ask .
ask    = "ask" IDENT .
```

### 1.6 The card's shape decides how often it plays (round3/again-default E)

| Card | Plays |
|---|---|
| no kind word, no options and no `with` line (a passage) | once per visit to its area |
| no kind word, with options or a `with` line | every time it is drawn: it stays |
| `once` / `again` | once in the whole story / every time it is drawn (passages only) |
| `followup`, `side`, `side again` | asked only / joins (§1.10) |

Options: once for good unless `again`. `arrival` is gone; `again` on a card with options is
an error. Editors show the derived kind next to each header (`card greeting  ‹once per
visit›`), and the card table lists it. The guide says: *an event that must never repeat says
`once`.* `card_kind = "once" | "again" | "followup" | "side" [ "again" ] .`

### 1.7 Names (round3/reserved-words 7 and 8)

`.name` is one token (DOT_NAME) and never a keyword: items are declared with their dot
(`kind Side: .undecided, .wren`), path steps are dot names. Built-ins are written `@name(…)`
(`@turns()`, `@max(a, b)`, `@seed_random(7)`) and reserve no names.

```ebnf
DOT_NAME = "." ( letter { letter | digit } | '@"' { char } '"' ) .
BUILTIN  = "@" letter { letter | digit } .
path     = IDENT { DOT_NAME } .      primary = … | BUILTIN args .      row: BUILTIN args
```

### 1.8 Areas count; a card can't time itself (round3/ago-semantics B + C)

An area counts its visits (`talk_mara.times`), and `area.ago` is the picks since its latest
visit began (`talk_mara.ago > 2`, 02's `customer.ago > 2`). `x.ago` inside card `x` (except in
its `needs`) or in the rows of option `x` is an error. A fallback and a host `start` are not
picks; at most 2^31 − 1 picks.

### 1.9 `also:` lines (round3/one-row-branches B)

A branch is a row and up to three `also: ROW` lines, under one condition worked out once.
`branch = branch_row { "also" ":" branch_row } .`

### 1.10 `with` lines and side cards (round3/side-card-order C, revised)

- A card names the side cards that join it among its options: `with pip.on_pier`. A `with`
  line takes **paths**: a side card of the same area by name, of another area, or of a
  character (`with harbour.pip.at_market`). A side card nobody names is an error.
- A side card is looked up where it is written: its `needs`, rows and options see its
  character's or area's names, then its folders, never the area it joins. Its `needs` are
  worked out on every step the joining card is drawn. A move in it works as in the card.
- **Text once per visit.** A side card's text prints the first time it joins during a visit to
  the current area; its options join on every step while its `needs` hold. `side again`
  prints the text on every step (03's company). State per side card: the visit (area, visit
  number) it last printed in.
- Options of a character's side cards share the character's scope (`pip.wave`).

`join = "with" path { "," path } .`

### 1.11 Inline choices tidied (round3/inline-choices 2)

Spacing rule S2 (`rang {if day > 1: again}.`), `once` as a variation word (`{once: a / b}`,
`once:` rows), nesting up to 3 braces deep, `\/` valid anywhere in text.

### 1.12 Line length (layout, not grammar)

Code lines stay at 100 columns. A line that ends in a text, title or note token (`|`, `?`,
`///`, with whatever code precedes it on the line) has no column limit; editors soft-wrap it.
The 1024-byte token limit stays. Generated files (catalogs, previews) are exempt. goals.md
has no column limit; this is a cards.md rule.

The largest lookahead stays 2 (option name or fallback: IDENT, then `= + - ( : DOT_NAME`).
Every top-level and area-level line now starts with a keyword (k = 1).

## 2. What changed from screenplay

Each item: the downside, the change, its cost, and whether the downside is removed, reduced
or kept.

1. **Translators edit script copies; IDs shift; one word flags a card.** i18n A: generated
   IDs in `story.pot` and `lines.lock`, a PO catalog per language, exports, per-line
   staleness, rich units, B only as a read-only preview. Cost: a tool run and two committed
   files that conflict on parallel edits; the folder name `l10n` is reserved; translators see
   lines, not scenes, except in the preview. **Removed.**
2. **`coins: 7` against `coins = 7`; eight uses of `:`.** `quality` lines everywhere, one-term
   `+`/`-`. Cost: one keyword, 8 bytes a declaration, area headers lose their one-line look.
   **Removed**: `:` keeps seven uses, and a name with `:` in a body is always a speaker.
3. **Side text repeats on every pick.** Text once per visit to the current area; `side again`
   for every step. Cost: one rule, one kind combination, per-side-card state. **Removed.**
4. **Side characters' lines live in someone else's file.** `with` takes paths; characters hold
   side cards. Cost: a lookup rule for side cards joined from elsewhere; one level's content
   can sit in another level's folder (Pip's market lines). **Removed.**
5. **Sentences split with glue to fit 100 columns.** Text lines are exempt; four sentences
   rejoined. Cost: long lines in diffs; editors must soft-wrap. **Removed.**
6. **48 words a writer can't use.** `@` built-ins. Cost: an `@` on every built-in, about 30 in
   the samples. **Reduced**: 36 keywords and 3 member names remain.
7. **Once per conversation needs a flag plus `again`.** `x.this_visit`. Cost: one member name,
   per-option state. **Removed.**
8. **`ask` saves a reading position.** At most 8, downward, saved as option path plus `ask`
   ordinal, with a defined fallback on load. Cost: the position is still saved, and a patch
   can drop a waiting question. **Reduced.**
9. **How often a card plays is implicit.** Tools show the derived kind; the guide rule; no
   cheap compile check found. Cost: nothing in the language. **Reduced.**
10. **Character and area names clash.** Characters hold their side cards (no `pip_on_pier`);
    conversations stay `talk_mara`. Cost: covered by 4. **Reduced.**

Notes on the choices:

- **7, the word.** `this_visit` says what is counted in the model's own word (a visit) and
  can't be misread: `x.here` reads like 03's quality `here` or a place, `x.now` like "this
  very moment" (that is `x.ago == 0`), `x.visit` like a visit number. It is longer and has an
  underscore; `.times` and `.this_visit` read as a pair.
- **9, a compile check.** None found that is sound and cheap: a replaying one-time passage
  looks exactly like an intended per-visit one (02's bell), and telling them apart needs the
  per-visit word E removed. With no warnings allowed (TigerStyle), the card table marks
  passages in areas a `go` re-enters ("replays on each visit").
- **10.** A character's own area (`area mara.talk`) or a file that is its area would put two
  kinds of declarations under one name or nest areas in characters. Characters holding their
  side cards is the cheap part; conversation areas keep a different name (`talk_mara`).

## 3. How the options interact

- **I1. `once`** is one keyword for the card kind (E) and the variation word (inline 2).
- **I2. No arrival tweak.** dialogs' "arrival only at the start of a visit" has no `arrival`
  to apply to. A greeting is one passage branching on the visit count (`greeting`); a
  separate `meet once` above `hello` needs `needs talk_mara.times > 1` on `hello`. Deviation.
- **I3. Area names.** dialogs reads a bare area name as its visit count; C makes every bare
  history name yes/no. C wins: `talk_mara` is "visited", `talk_mara.times` the count.
- **I4. Self-names.** Under C a card's own name is always yes inside it; this draft makes that
  an error, as ago C does for self-timing. Deviation.
- **I5. Shape and `with`.** A `with` line counts as options for E, so 03's rooms and the
  market's `around` stay without `again`.
- **I6. `ask` and `with`.** then-jump D keeps side cards out of asked menus; with C they join
  only where named, so a follow-up gets just what its own `with` names. Deviation.
- **I7. `ask` only in options.** The market's standoff asks at once from a passage-like card
  through an untitled `do` (a fallback, taken by itself). It works, but reads like a trick.
- **I8. Side text once per visit vs 03.** 03's people line must print every step (people
  move without a new visit), so it says `side again`. Deviation from revision 3's "no syntax".
- **I9. Places as areas, passages per visit.** 01's gangway is re-entered from the cabin and
  says `once`.
- **I10. Time.** An answer to an ask is a pick: `talk_mara.ago` counts it and the Leave pick.
- **I11. Character scopes.** Options in Pip's side cards belong to Pip (`pip.wave`); his
  market card reads `wave` bare. A character's side card can join any level's cards, so
  `with harbour.pip.at_market` puts market content in the harbour folder.
- **I12. `l10n/` and folders.** Previews and language files are `.krt` but live in `l10n/`,
  which the story skips. One magic folder name.

## 4. Keywords

**36** (cards.md: 31). Added 7: `character`, `plural`, `ask`, `once`, `also`, `with`,
`quality`. Removed 2: `then`, `arrival`.

| Group | Words |
|---|---|
| Structure | `area` `card` `end` `do` `say` `with` `needs` |
| Declarations | `quality` `character` `formula` `routine` `host` `fixed` `kind` |
| How often a card plays | `once` `again` `followup` `side` |
| Rows | `if` `else` `also` `go` `ask` `finish` `stopping` `cycle` `shuffle` (and `once`) |
| Text | `plural` |
| Conditions and values | `and` `or` `not` `has` `lacks` `mod` `yes` `no` |

Built-ins reserve nothing (`@`). Card, option and area-quality names can't be `times`, `ago`
or `this_visit`. Items and path steps can be any word.

## 5. goals.md changes needed (13)

Each needs the maintainer's yes. Exact wording for 1–3 is in round3/i18n §10, for 4–5 in
round3/reserved-words, for 6–7 in round3/one-row-branches, for 8 and 11 in round3/dialogs §7.

1. **§2 Comments, item 2:** `///` stops being reserved and starts a note for translators and
   voice actors, attached to the line or header above; `//!` stays reserved.
2. **Departures, comments row:** "`//` only; `///` and `//!` reserved as errors" → "`//`
   comments; `///` notes attached to the line above them; `//!` reserved as an error".
3. **Decided, Sigils, first bullet:** append "`///` marks a note for translators and voice
   actors."
4. **§2.5:** append "A word written right after a `.` is part of that name's token, so it is
   never a keyword. Built-ins are written `@name(...)`, as in Zig, so they reserve no names."
5. **Departures:** add "`.` and the name after it are two tokens | `.name` is one token, never
   a keyword | Items carry most of a story's nouns".
6. **§3.6, last sentence:** "A one-row group … each branch holds one row, so it needs no
   closer." → "A row group (`if c: row`, `also: row`, `else: row`) is not a block: each row in
   it follows a keyword of its own (§2.1), so it needs no closer."
7. **Decided, Sigils, second bullet:** "one-row groups (`if c: row`, `else: row`)" → "row
   groups, not blocks: each row follows its own keyword (`if c: row`, `also: row`, `else:
   row`)".
8. **Decided, Namespaces:** "Globals (qualities, fixed values, formulas, routines, areas)
   share the file's scope" → "Globals (…, areas, characters) share the scope of the folder they
   are written in. A story is one file or a folder; each subfolder is a namespace
   (`market.square`), and no line names another file. A character's qualities, cues and side
   cards share the character's scope."
9. **Decided, Namespaces:** "`f(...)` a call, `go a` an area, `then c` a card," → "`f(...)` a
   call, `@f(...)` a built-in, `go a` an area, `ask c` a follow-up card, `with p` a side card,
   `mara:` before a text line its speaker,".
10. **Decided, Namespaces:** "A card or option name read as a value is its play count, and
    `x.ago` the picks since it last played." → "A card, option or area name read as a value is
    `yes` once it has played, been picked or been visited; `x.times` is how often,
    `x.this_visit` how often in the current visit, and `x.ago` the picks since it last played,
    or since the area's latest visit began."
11. **Departures:** add "A file is a struct, reached with `@import` | A folder is a namespace;
    nothing is imported | Writers split and move files freely; no line names a file".
12. **Decided, ink features:** "a card plays once unless it says `again`." → "a card without
    options plays once per visit to its area, a card with options comes back after every pick,
    and `once` or `again` on a card says otherwise."
13. **Decided, ink features:** "`then` to a `followup` card replaces the nested weave;" →
    "`ask` of a `followup` card replaces the nested weave: its options are asked there, and the
    option that asked carries on after the answer, as at ink's gather;".

`quality` (decl-vs-effect B), the text-line exemption, the `ask` saved form and the side-card
rules need no goals change.

## 6. The market

`showcase/market/` is level 2 of the same story as the harbour; 131 code lines in four files,
plus Pip's 7 market lines in `harbour/pip.krt`.

- A square the game starts, a passage once per visit with a shuffled crowd line:
  `square.noise`.
- Three merchants, each a character and an area in a file of their own (`wren.krt`,
  `oskar.krt`, `hilde.krt`); their `signpost` side cards join `square.around` by `with`.
- A multi-speaker exchange, four alternating spoken lines with cues, narration and Hilde:
  `square.quarrel`.
- Cross-character state: herring at Oskar's makes Wren comment, pepper at Wren's makes Oskar
  comment, and `feud` rises: `wren_stall.fish_smell`, `oskar_stall.pepper_nose`.
- A group decision once in the story, an `ask` with three answers, Hilde as the gather, the
  outcome kept as a kind value: `square.standoff`, `take_sides`, `sided`; reacted to in
  `wren_stall.hello` and `oskar_stall.hello`.
- Haggling with a price formula and a plural: `pepper_price`, `wren_stall.counter`.
- A per-character variation and a character note ("Sie"): `hilde_stall.hello`, Hilde's `///`.
- Once per visit with `this_visit`: `hilde_stall.gossip` (and `pepper_price`).
- Pip from the harbour level, joining by path: `with harbour.pip.at_market`.
- Leaving ends the run: `around`, `finish`.

## 7. Upsides

- **A conversation reads as a script,** and a multi-character scene too: the quarrel is
  seven lines, each saying who speaks and how, from three characters in three files.
- **A file per character** holds the character, its conversation and everything it adds to
  other scenes, Pip's lines in two levels included.
- **Translators get their own tools** (PO, XLIFF, CSV) with stable IDs, per-line staleness and
  every unit's speaker, cue, character note and condition; the preview gives them the scene.
- **Few words where writers spend their time:** no `again` on menus, no gather cards, no flags
  for once per visit, no `> 0` on "has it happened", no guards against repeated side text.
- **Every declaration starts with its keyword;** a name with `:` in a card is a speaker.
- **Safety nets:** `ask` can't loop and survives patches, self-timing and self-naming are
  errors, a side card joins only where named, a one-term `-` can't misread.

## 8. Downsides

- **36 keywords,** the most so far, and `with`, `once`, `also`, `quality`, `character` are
  words a writer might want as names; three more member names are blocked in areas.
- **Implicit defaults stay:** how often a card plays depends on its shape, tools only show it,
  and a one-time event in a revisited area replays quietly unless it says `once`.
- **A reading position stays** in saved games, bounded and patch-safe but real.
- **Tooling is mandatory:** `kreate lines` must run before every commit that touches text, and
  `story.pot`/`lines.lock` conflict on parallel edits until it reruns. Translators see lines;
  scenes only through a generated preview.
- **New rules:** foreign side-card lookup, text once per visit plus `side again`, `this_visit`
  state, the `l10n/` folder, the `ask` fallback on load, the text-line column exemption.
- **Workarounds left:** asking at once needs an untitled `do` (I7); a side character's lines
  for one level can sit in another level's folder; conversation areas still need names
  distinct from their characters (`talk_mara`, `wren_stall`).
- **The samples don't show the focus:** 01–03 are first-person prose, so speakers appear only
  in the showcase and the market.

## 9. Unsure

- The market sits in `showcase/market/`, not `screenplay-plus/market/`: a level must be inside
  its story's folder, and the brief makes market and harbour levels of one story.
- "Ask about the ferry (once)" read as once per conversation; "more than 2 picks" counts the
  nested answer and the Leave pick.
- Whether a `///` after a character's name line should be the character's note (my choice)
  or the name line's.
- Whether `ask` should also be allowed in a card's own rows, which would remove I7 at the
  cost of a wider saved form.
- Whether dropping a waiting ask after a patch is better than refusing the save.
- Whether `this_visit` should also exist for areas (it would always be 1) and for side cards
  joined from several areas (it counts per current area, as defined).
- The German is mine, not a translator's; `de.po` marks one line fuzzy on purpose.
