# Draft: explicit

**Focus.** Everything a line means is written on that line: who speaks, which file a name comes
from, whether a card stays, what is a built-in, where a branch ends. Nothing is implied, so a
compiler, an editor and a translation office can read every script without guessing, and the
draft shows what that costs the writer.

A delta against [cards.md](../../../cards.md), options as in [BRIEF.md](../BRIEF.md). No
parser exists: the only check was re-reading each file against the ink original and the
showcase spec. Files: [01](01_last_ferry.krt), [02](02_market_days.krt),
[03](03_lighthouse_night.krt), [showcase/](showcase/) (read [harbour.krt](showcase/harbour.krt)
first; German in [l10n/story.de.xlf](showcase/l10n/story.de.xlf) and
[preview/harbour.de.krt](showcase/preview/harbour.de.krt)).

## 1. Changes against cards.md

### 1.1 Dialogs: speakers, files, ending

**Spoken line** (dialogs A3, B2). `mara: (stern) | You're late.` A path to a character, `:`, an
optional cue, one PROSE line with its tags and notes. The speaker must be a character, the cue
one of its cues. A `|` line without a head is narration; the next PROSE line is never
attributed. A spoken line may be a branch of `if`, a variation row or a `when` block. `say`
titles are the player's and have no head. Glue between two speakers' lines is a run-time error.

**Character** (dialogs F2), at file scope:

```ebnf
character = "character" IDENT [ "(" IDENT { "," IDENT } ")" ] [ PROSE { NOTE } ] { TAG }
            { quality } "end" "character" .
path_row  = path ( "=" expr | ( "+" | "-" ) product | args | spoken ) .
spoken    = ":" [ "(" IDENT ")" ] PROSE { TAG | NOTE } .
```

The PROSE line is the name on screen (translated); tags are data for the game; `quality`
lines live as long as the story (`mara.trust`). A character is not a value. At most 16 cues.

**Files** (dialogs E3, Zig's `@import`). A file is a namespace, and nothing crosses files
unless a file says so:

- `fixed cast = @import("cast.krt")` at file scope binds a file (a path relative to the
  importer) as a namespace; `@import` may appear nowhere else. Its names are reached only
  through the binding (`cast.mara`). A file imported twice is one namespace, one state.
- `fixed mara = cast.mara` is an alias, as Zig's `const mara = cast.mara;`. A `fixed` whose
  value is a path to a namespace, character, area, formula or routine names that declaration.
  A path to a quality is already an error (a fixed value must be computable at start).
- The **root file** is the one the host loads. Its `#` lines are the story's tags; `#` lines
  at the top of any other file are an error. A file nobody imports is not part of the story.
- Each file is tokenized and parsed alone; names are resolved after all imports are parsed.
  Starting values are worked out in dependency order; a cycle among them is an error.
- `go harbour.talk_mara` and the host's `start("harbour.talk_mara")` use the same paths.

**Ending** (dialogs D2). `finish` ends the **run**: the story idles with all its state. The
host calls `start(path, settings)`, `step()`, `pick(i)`, `stop()`, `idle()` and `peek(path)`
(what a new visit would draw). A stand-alone reader ends at the first `finish`. Each line
carries speaker, name on screen, cue and line ID. Limits: files 1024, areas 1024, characters
256.

### 1.2 Translation (i18n A with the full kit, B's mirror as a preview)

The kit of [i18n NOTES §2](../../round3/i18n/NOTES.md#2-shared-language-kit), every item:

- **K1.** Reader text is only in `|` and `?` lines. A formula value may be a text line:
  `value = expr | PROSE { NOTE }`, so `if n == 0: | no coins`. Quoted strings are never
  translated. This draft makes K1 a check: a `{expr}` in text whose value is a string literal,
  or a quality whose starting value is one, is a compile-time error.
- **K2.** `{plural n: one coin}{else: {n} coins}`: one choice per CLDR category of the line's
  language, in CLDR order. In brace-chain form (1.11).
- **K3.** `///` (exactly three slashes) is a NOTE token for translators and voice actors. It
  belongs to the line or header just above it: a text line, a title, a tag, an area, card or
  menu header, a formula's value line, a character's name. `NOTE = "///" { byte } .`
- **K4–K9** as in the NOTES: tags are data except `# translated_tags: title`; values print in
  the line's language; runs of spaces print as one; what a translation may change; language
  files (`# language: de`, found by the build); `# option_length_max: 48`. Speaker and cue need
  no tag. Plus i18n G2: invisible direction controls are errors in line tokens.

**Workflow (A).** `kreate lines` keeps generated five-character IDs in `story.pot`, committed,
never edited. Catalogs `l10n/<code>.po`; `kreate export de xliff|po|csv` writes what the office
gets: one `<file>` per source file, one `<group>` per card or menu, one `<unit>` per line, with
the compiler's context in notes (path, speaker, cue, when it shows, the `///` note, the line
before) and code as protected tags. A whole-line plural is one unit per category. Changed lines
go fuzzy with the old English; fallback per line; `kreate build --strict` refuses gaps.

**Preview (B).** `kreate preview de harbour.krt` writes a read-only mirror: the source's shape
in German with `// en:`, `// id:`, `// note:`, `// when:` lines. Nobody edits or imports it.

### 1.3 Declarations (decl-vs-effect B)

```ebnf
quality = "quality" IDENT "=" expr .            (* file scope, area top, character body *)
area    = "area" IDENT [ "shuffle" ] [ "with" IDENT { "," IDENT } ] { NOTE } { quality }
          { card | menu } "end" "area" .         (* path_row (1.1) replaces change *)
```

Every declaration starts with its keyword. A line that starts with a name is an effect, a use
or a spoken line, and only bodies hold those. Area qualities are `quality` lines at the area's
top (the parenthesised header is gone); `go customer(who = .ned)` still sets them after the
reset. `x + v` and `x - v` take one term: `stock - price - 1` is an error.

### 1.4 Counts (counts-vs-qualities E)

`@times(x)` is how often card, option or area `x` has played (been picked, been visited), this
time included. `@ago(x)` is 1.8. `x` is a path. A card's, option's or area's name alone in an
expression is an error that names the fix (`booth` → `@times(booth)`). The name still follows
`go` and starts paths.

### 1.5 Nested questions (then-jump C)

```ebnf
ask_block = "ask" option { option } "end" "ask" .   (* only in an option's rows *)
move      = "go" path [ "(" setting { "," setting } ")" ] | "finish" .
```

Reaching `ask` collects its options (side cards don't join), offers them and waits for a pick.
After the picked option's rows, the rows after `end ask` run: ink's gather. Inner options are
used up once picked unless `again`; an ask with nothing to offer is skipped (after its
fallback, if any). A move inside ends the ask, the option and the card. Asks nest 3 deep. An
`ask` in a card's or menu's own rows or in a routine is an error. Saved state gains "the ask on
offer", one fixed place. `then`, `followup` and the pending `then` are gone; a stitch reached
from several places is an area (then-jump E's rule; 01's `arrive`). A menu, the card's or an
ask's, ends the current line: glue still pending there is dropped.

### 1.6 `card` and `menu` (again-default F)

```ebnf
card = "card" IDENT [ "once" | "again" | "side" ] { NOTE } { needs } { row } "end" "card" .
menu = "menu" IDENT [ "once" | "side" ] { NOTE } { needs } { row } option { option }
       "end" "menu" .
```

| Header | Plays |
|---|---|
| `card x` (no options) | once per visit to its area |
| `card x once` | once in the whole story |
| `card x again` | every time it is drawn (03's `tick`) |
| `menu x` (one option or more) | every time it is drawn, until an option moves on |
| `menu x once` | used up after its first pick that doesn't move |
| `card x side`, `menu x side` | never drawn; joins the area's menus (1.10) |

An option in a `card`, or a `menu` without one, is a syntax error. Options keep "once unless
`again`", for good. `arrival` is gone: it is the `card` default. State per card: the visit
number at which it last played.

### 1.7 Reserved words (dot names 7, `@` built-ins 8)

```ebnf
DOT_NAME  = "." ( letter { letter | digit } | '@"' { char } '"' ) .   (* never a keyword *)
BUILTIN   = "@" letter { letter | digit } .
path      = IDENT { DOT_NAME } .
item      = DOT_NAME [ DOT_NAME ] .
kind_item = DOT_NAME [ "=" [ "-" ] INT ] .
primary   = … | path [ args ] | BUILTIN args .
simple    = text_run | TAG { NOTE } | path_row | BUILTIN args | move .
```

`.` leaves PUNCT. Items are declared with their dot (`kind Room: .kitchen, .stairs`), so any
word names an item (`.end`). Built-ins are `@times @ago @import` and cards.md §7 with an `@`:
`@turns @choice_count @random @min @max @int @floor @float @count @lowest @highest @range
@random_item @value @item @seed_random`. They reserve no names; the outer scope is gone, and
`ago` is no longer a member. An `@` name that isn't a built-in is an error. Keywords are
lowercase and case matters.

### 1.8 Time (ago-semantics B and C, written with `@`)

- `@times(area)` is the area's visit count, this visit included; `@ago(area)` the picks since
  its latest visit began (0 in the step of the `go` or `start`; -1 if never).
- `@ago(x)` where it can't change is a compile-time error naming the fix: inside card `x` (but
  not its own `needs`), and in the rows of option `x`, inside an ask too (its title and `needs`
  are fine: 03's `look`).
- A fallback is not a pick; a host `start` is not a pick. Picks per story: at most 2^31 - 1.

### 1.9 Two-row branches (one-row-branches C)

```ebnf
when_block = "when" expr { simple } { "else" "when" expr { simple } } [ "else" { simple } ]
             "end" "when" .
```

`when c` opens a block; `else when` and `else` separate it (goals §3.6); `end when` closes
it. The first branch whose condition holds runs all its rows; text lines inside form runs.
Rows inside are simple rows only: no `if`, variation, `when` or `ask`. `if c: row` stays for
one row.

### 1.10 Side cards (side-card-order D)

`area lighthouse with company, mara, tobin, exits`. The listed side cards join every `menu` of
the area while their `needs` hold, in list order, after the menu: their text after its text,
their options after its options. A side card the list doesn't name, or a listed name that isn't
a side card of the area, is an error. Pile position of side cards means nothing. Side cards
join neither `card`s nor asks.

### 1.11 Inline choices (inline-choices 5, brace chains)

```ebnf
line_text   = { text_byte | escape | chain } [ glue ] .
escape      = "\{" | "\}" | "\\" .
chain       = "{" ( expr | head ":" choice ) "}" { "{" "else" [ "if" expr ] ":" choice "}" } .
head        = "if" expr | "plural" expr | "stopping" | "cycle" | "shuffle" | "once" .
choice      = { choice_byte | escape | chain } .       (* trimmed; braces nest 3 deep *)
vary_group  = vary_kind ":" branch { "else" ":" branch } .  (* vary_kind adds "once" *)
```

A group whose head is `else` must follow the previous group's `}` with no byte between; anywhere
else it is an error. `{else if}` only continues an `if` chain. `once` shows each choice once,
then nothing (ink's `{!a|b}`). Spacing rule S2: a form that prints nothing takes one space
next to it along. `/` is plain text everywhere; `\/` is gone.

### 1.12 Lookahead

New decisions, all k ≤ 2 (cards.md §12.7 otherwise stands):

| Decision | Deciding tokens | k |
|---|---|---|
| Top-level | adds `quality`, `character` | 1 |
| Area body | NOTE, `quality`, `card`, `menu`, `end` | 1 |
| Card kind word, or a `once:` row | `once` then `:` (row) or not (kind) | 2 |
| Row after its path | `=`, `+` `-`, `(`, `:` | 1 |
| Spoken line: cue or text | `(` or PROSE | 1 |
| Row kind | adds BUILTIN, `when`, `ask`, `once` | 1 |
| `when` goes on | `else` `when`, `else` + row start, `end` `when` | 2 |
| Option name or fallback row | IDENT, then `=` `+` `-` `(` DOT_NAME `:` (row) | 2 |
| Inline chain goes on | `{` directly after `}`, then `else` | 1 |

## 2. How the options combine

- **`once`, one word in three places:** a card kind (`card dusk once`), a variation row
  (`once: | …`) and an inline head (`{once: …}`). One meaning: used up, then never again.
- **`else` in four places:** `if` groups, variation rows, `when` blocks, brace chains. It is
  always "the next case", always at its group's depth.
- **F with C, D and dialogs.** Only menus have options and asks live only in options, so a
  nested question is always in a menu; `followup` goes with `then`. A side `card` adds text, a
  side `menu` options. A greeting is a `card` (once per visit) and "first time ever" is
  `@times(talk_mara) == 1`, so dialogs' arrival tweak isn't needed.
- **One `@` family.** `@times`, `@ago`, `@import` and §7 share one rule: `@` is the language's
  own. That is why E3 needs no `import` keyword.
- **E3 with speakers.** Each file that has spoken lines imports the cast and aliases each
  character (`fixed mara = cast.mara`): one line per character per file, or `cast.mara:` on
  every line. A file's names never leak: a stray `.krt` (like the preview) is not in the story.
- **Depth.** menu > option > ask (≤ 3) > option > `when`: five levels at worst. The parser's
  stack (32) holds; a form editor draws a tree.
- **Brace chains, 100 columns and translation.** Chains are longer than `/`. Long sentences
  with a variation became variation rows of whole sentences (01's dusk) or two lines glued at a
  sentence boundary (01's gangway, 03's Mara). Whole sentences are better units for a
  translator; the writer pays in repeated words.
- **D with the showcase and 03.** A side card's text prints on every step it joins, so Pip's
  narration is a guarded line in the greeting, not in his side card. D puts side options last:
  "Wave at Pip" after "Leave", and 03's menus change order against ink (a NOTE in the file).

## 3. Keywords

**36** (cards.md: 31). Added 8: `character`, `quality`, `menu`, `once`, `ask`, `when`, `with`,
`plural`. Removed 3: `arrival`, `followup`, `then`.

- Structure (14): `area` `card` `menu` `character` `end` `do` `say` `needs` `formula`
  `routine` `host` `fixed` `quality` `kind`
- Card kinds (3): `again` `once` `side`
- Rows and blocks (11): `if` `else` `when` `ask` `with` `go` `finish` `stopping` `cycle`
  `shuffle` `plural`
- Conditions and values (8): `and` `or` `not` `has` `lacks` `mod` `yes` `no`

Plus 19 `@` built-ins, which reserve nothing. Words a writer can't use bare: 36 (cards.md: 48).

## 4. goals.md changes needed

Nine, each for the maintainer's yes ("old" is quoted from goals.md). E3 needs none: it is
Zig's own mechanism. decl B, counts E's built-ins and D2 need none either.

1. **§1.6** (i18n G2). After "tabs, other control bytes" insert ", Unicode's invisible
   direction controls (U+061C, U+200E, U+200F, U+202A to U+202E, U+2066 to U+2069)".
2. **§2.5** (reserved 7, 8). After "`@"name"` escapes a keyword or any other string for use as a
   name." add: "A word written right after a `.` is part of that name's token, so it is never a
   keyword. Built-ins are written `@name(...)`, as in Zig, so they reserve no names."
3. **§2.6** (brace chains). Old: "…syntax in another. The one exception is `/` between the text
   choices of inline logic: it is literal everywhere else in prose, and `\/` escapes it." New:
   "…syntax in another." (the exception goes).
4. **§2 Comments, item 2** (i18n G1). Old: "`///` (exactly three slashes) and `//!` are
   reserved. …" (the whole item). New: "`///` (exactly three slashes) starts a note for
   translators and voice actors, belonging to the line or header above it; the parser keeps it,
   but it never changes what the story does. `//!` stays reserved: a tokenizer error."
5. **§3.6.** Old: "Option headers inside a card (`do`, `say`) are separators like `else`." New:
   "Option headers inside a menu or an ask (`do`, `say`) are separators like `else`. A `when`
   block and an `ask` block are blocks, with their own closers."
6. **Departures from Zig.** Comments row, old: "`//` only; `///` and `//!` reserved as errors |
   No tooling reads doc comments yet; …". New: "`//` comments; `///` notes on the line above;
   `//!` reserved | A note explains the line above it, as a tag does". New row: "`.` and the
   name are two tokens | `.name` is one token, never a keyword | Items are a story's nouns".
7. **Decided questions, Namespaces.** Old: "Globals (qualities, fixed values, formulas,
   routines, areas) share the file's scope" → add "characters" to the list and "; another file
   is reached only through `fixed name = @import("file.krt")`, as in Zig". Old: "`f(...)` a
   call," → "`f(...)` a call, `@f(...)` a built-in, `mara:` before a text line its speaker,".
   Old: "`then c` a card," → delete. Old: "A card or option name read as a value is its play
   count, and `x.ago` the picks since it last played." → "`@times(x)` is the count of a card,
   option or area (plays, picks or visits) and `@ago(x)` the picks since it last played, or
   since the area's latest visit began; a name alone is never a count."
8. **Decided questions, Sigils.** First bullet: append "`///` marks a note for translators and
   voice actors." Second, old: "Areas, cards, formulas and routines open with a keyword line …
   Inside a card, conditionals and variations are one-row groups (`if c: row`, `else: row`),
   not blocks." New: "Areas, cards, menus, characters, formulas, routines, `when` and `ask`
   blocks open with a keyword line and close with `end` plus that keyword (`end menu`). A
   conditional or variation is a one-row group (`if c: row`), or a `when` block for more rows."
   Third, old: "…are special, plus `/` between the text choices of an inline form
   (`{shuffle: a / b}`)." New: "…are special; an inline form's choices are a chain of brace
   groups (`{shuffle: a}{else: b}`)."
9. **Decided questions, ink features.** Old: "a card plays once unless it says `again`." New: "a
   `card` plays once per visit unless it says `once` or `again`, and a `menu`, a card with
   options, stays." Old: "`then` to a `followup` card replaces the nested weave;" New: "an
   `ask … end ask` block in an option replaces the nested weave; the rows after it are ink's
   gather;". Old: "`side` cards replace threads;" New: "`side` cards, listed on their area's
   header, replace threads;".

## 5. Upsides and downsides

Measured here (lines that aren't `//` comments; `///` notes counted):

| | cards.md samples | explicit | |
|---|---|---|---|
| 01 code lines | 99 | 112 | 6 notes, glued and row-form sentences |
| 02 code lines | 162 | 191 | 7 notes, `name_of` table, 4 area `quality` lines, 3 `when` |
| 03 code lines | 185 | 189 | two routines gone, two `when` blocks in |
| `end …` closers | 15 / 26 / 21 | 15 / 30 / 21 | |
| `@` in code | 0 | 10 / 11 / 26 | 47 in all; 8 in the 73-line showcase |
| Lines over 100 columns | 3 / 2 / 1 | 0 | |

**Upsides.**

- Every line says what it is: `quality`, `@times(x)`, `@` built-ins, `menu`, the speaker. A
  reviewer of a diff, a regex highlighter and a CAT tool's notes get it without a resolver.
- The translation office gets the most context of any setup: speaker, cue, card path, "when it
  shows" worked out from the guards, the writer's note, plural units per category, length
  limits ([story.de.xlf](showcase/l10n/story.de.xlf)). The preview shows the scene in German.
- The compiler catches more: an option in a `card`, an unlisted side card, `@ago(x)` inside
  `x`, a bare card name as a value, a printed quoted string, a missing `end when`.
- Branches stay on the card in ink's order (02's restock, 03's gallery); the nested question
  is in one place (01's clerk, the ferry question). Imports make every dependency visible.

**Downsides.**

- More to learn for a writer who never programmed: 36 keywords, two card templates, a block
  form beside the one-row `if`, `@` calls, imports. harbour.krt opens with three lines of Zig.
- `@` noise in the writer's own lines: `if @ago(talk_mara) > 2: mara: | Finally.` has three
  colons and an `@`; `needs @times(pier.gulls) > 0` is a call for a fact.
- Cards are trees again (menu, option, ask, option, when), with closers. Turning a passage into
  a menu edits two lines; adding a second row under an `if` turns it into a `when` block.
- Brace chains and the 100-column limit cost lines: whole-sentence rows repeat words (01's
  dusk), long sentences are glued at a boundary (03's Mara and Tobin).
- D puts side options last everywhere: "Wave at Pip" after "Leave", and 03's menus reorder.
- goals.md needs nine changes, most of them to its Decided questions.

## 6. Unsure

- "More than 2 picks were made in this conversation": read as `@ago(talk_mara) > 2` with the
  Leave pick included. Without it, the test is `> 3`.
- Mara as a woman who says "du" to the player is a note I wrote; German needs a choice
  ("Kapitänin", "du"), and the brief doesn't give one.
- `fixed` binds values, files and aliases, as Zig's `const` does; "fixed cast" may puzzle.
- Whether `once` in three places reads as one idea or three rules.
- D's side text repeats every step; a real game may want a side card that speaks once a visit.
- Dropping glue before a menu (1.5) is then-jump's suggestion; no sample needs it.
- The K1 check (no quoted string printed) is static only where a value's type is known at
  compile time; dynamic values slip through to a run-time error.
- XLIFF details (`slr:sizeRestriction`, plural units) are the i18n exploration's, untested in
  real CAT tools.
