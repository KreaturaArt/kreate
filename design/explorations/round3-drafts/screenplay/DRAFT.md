# Draft: screenplay

**Focus.** A game's dialog is many short conversations between characters, so this draft makes
a conversation read like a script: `mara: (stern) | You're late.`, one character per area per
level, menus that stay by themselves, and a translator file that is the same script in German.
It takes the most writer-friendly option on every topic and pays in keywords (35), implicit
defaults and a few new rules.

Files: [01](01_last_ferry.krt), [02](02_market_days.krt), [03](03_lighthouse_night.krt), the
showcase in [showcase/ferry/](showcase/ferry/) (start with
[harbour/mara.krt](showcase/ferry/harbour/mara.krt)) and its German mirror in
[showcase/l10n/de/](showcase/l10n/de/), [summary.json](summary.json).

No parser exists. The only check is re-reading each file against the ink originals and the
showcase spec, line by line. Lookahead claims are by inspection.

## 1. Changes against cards.md

Section numbers are cards.md's. Every rule of the round-3 option NOTES applies unless said
otherwise; this lists what the draft takes and what it changes.

### 1.1 Dialogs: speakers, files, ending (round3/dialogs A3, B2, C2, D2, E5, F2)

- **Spoken line** (new §5.8): a path to a character, `:`, an optional cue `(NAME)`, then one
  PROSE line with its tags and notes. A `|` line without a head is narration. A spoken line may
  be a branch (`if c: mara: | …`). A `say` title is the player's and has no speaker. Glue
  between two speakers' lines is a run-time error.
- **Character** (new §4.8): `character NAME (cues) … end character`, at folder scope. Body: one
  text line (the on-screen name, **required** here, see R8), tags, notes, starting values
  (`trust: 0`). Its qualities live as long as the story: `mara.trust`. A character is not a
  value: `mara` alone is an error. At most 16 cues, 256 characters.
- **`finish` ends the run** (new §8.5), not the story: the story idles with all its state. The
  host calls `start(path, settings)`, `stop()`, `idle()`, `peek(path)` (the card a new visit
  would draw first). A stand-alone reader treats the first `finish` as the end, so 01–03 keep
  their behaviour and ink's `-> END` and `-> DONE` are both `finish`.
- **A story is a file or a folder** (new §3.5) holding `story.krt`. Files in one folder share
  its scope; each subfolder is a namespace named by the folder (`harbour.talk_mara`). No line
  names a file. Lookup: area or character, folder, enclosing folders, root, built-ins.
- **Layout convention**: a folder per level, an area per character in it (`area talk_mara`), the
  cast and shared state at the root. The pile is the character's priority list.
- Limits: areas 1024, variation sites 16384, files 1024, folder depth 8.

```ebnf
top       = quality | fixed | kind | formula | routine | area | character .
character = "character" IDENT [ "(" IDENT { "," IDENT } ")" ] PROSE { TAG | NOTE }
            { quality } "end" "character" .
path_row  = path ( ( "=" | "+" | "-" ) expr | args | spoken ) .   (* was `change` *)
spoken    = ":" [ "(" IDENT ")" ] PROSE { TAG | NOTE } .
move      = "go" path [ "(" setting { "," setting } ")" ] | "finish" .
```

After a row's path one token decides: `= + -` effect, `(` use, `:` spoken line (k = 1).

### 1.2 i18n: mirror scripts as the translator's file (round3/i18n B, with the kit K1–K9)

- **Kit.** Text the reader sees is only in `|` and `?` lines; a formula value may be a text
  line (`formula stall_name = | Wren's Spice Stall`); quoted strings are code and never
  translated (K1). `{plural n: one / other}` picks a form by CLDR category; a new keyword (K2).
  `///` is a note for translators and voice actors, attached to the line or header above (K3).
  Tags are data, translated only for keys in `# translated_tags:` (K4). Values print in the
  line's language (K5); a run of spaces prints as one (K6); K7's rules on what a translation
  may change; language files (K8).
- **The mirror.** `kreate translate de` writes one `.krt` per source file and language, with
  the same areas, cards, characters, options and guards in the same order and only text;
  effects, moves, `needs`, `ask` and `with` lines are left out. Tool comments give `// en:`,
  `// note:`, `// when:` and `// CHANGED`. Speaker heads and cues stay on the line, read-only.
- **Where.** Mirrors live in `l10n/<code>/` next to the story folder, never in it (R7), in the
  same folder tree: `l10n/de/harbour/mara.de.krt` translates `harbour/mara.krt`. Their top
  tags are `translation_of` and `language`.
- **Shape rule** (a check after parsing, like name resolution): same declarations, kinds,
  names and order; same text rows and guards, same branch counts. IDs are structural
  (`harbour.talk_mara.chat.3`); staleness and fallback are per card; a lock file keeps
  fingerprints. PO and XLIFF exist only as exports (`--xliff`, `--import`) for offices whose
  tools can't read a mirror.

```ebnf
NOTE          = "///" text .                    (* exactly three slashes; kept by the parser *)
inline        = "{" ( expr | inline_if | inline_vary | inline_plural ) "}" .
inline_plural = "plural" expr ":" choice { "/" choice } .
formula       = "formula" IDENT [ params ] ( "=" value | table "end" "formula" ) .
value         = expr | PROSE { NOTE } .         (* table lines take `value` too *)
```

### 1.3 Declarations: starting values with `:` (round3/decl-vs-effect D)

`name: expr` writes a starting value: at folder scope, in an area header, in a character.
`name = expr` always changes something and appears only in bodies and in `go` settings.
`fixed NAME: expr`. Kind items and formulas keep `=`. A top-level `coins = 7` is an error that
names the fix. The one-term rule for `+`/`-` (that NOTE's §5 companion) is not part of D and
is not taken (see §6).

```ebnf
quality = IDENT ":" expr .
fixed   = "fixed" IDENT ":" expr .
area    = "area" IDENT [ "shuffle" ] [ "(" quality { "," quality } ")" ] { card } "end" "area" .
setting = IDENT "=" expr .                      (* go lines only *)
```

### 1.4 Histories: a bare name is yes/no, `x.times` the count (round3/counts-vs-qualities C)

A card, option or area name read as a value is `yes` once it has played, been picked or been
visited (this time included). `x.times` is how often; `x.ago` stays. So `needs pier.gulls`,
`{if listened: …}`, `booth.times > 1`, `talk_mara.times == 1`. No grammar change: `.times` is a
path step. `times` and `ago` can't name a card, option or area quality (R10). Reading a card's,
option's or area's bare name inside itself is an error, as it is always yes there (R4).

### 1.5 `ask` replaces `then` (round3/then-jump D, with E's rule for places)

`ask C` (a row of an option) plays the `followup` card `C`, offers its options, and once one is
picked, the option that asked carries on with its next row: ink's gather. A move inside ends
everything. `C` is written below every card that asks it, so asks can't loop. At most 8 asks
wait. A stitch that is a place becomes an area (01's `below`, `arrive`). `ask` in a card's own
rows, a routine or a side card is an error. The saved state gains the waiting asks.

```ebnf
simple = text_run | TAG | path_row | move | ask .
ask    = "ask" IDENT .
```

### 1.6 The card's shape decides how often it plays (round3/again-default E)

| Card | Plays |
|---|---|
| no kind word, no options and no `with` line (a passage) | once per visit to its area |
| no kind word, with options or a `with` line | every time it is drawn: it stays |
| `once` | once in the whole story |
| `again` | every time it is drawn; only on a passage |
| `followup`, `side` | as today |

Options are unchanged: once for good unless `again`. `arrival` is gone. `again` on a card with
options is an error. `card_kind = "once" | "again" | "followup" | "side" .`

### 1.7 Dot names (round3/reserved-words 7)

`.` directly followed by a name is one token, DOT_NAME, and the word in it is never a keyword.
Items are declared with their dot (`kind Room: .kitchen, .stairs`); path steps are dot names
(`look.times`, `inn.shuffle`). Built-ins stay bare (`turns()`): option 8 is not taken.

```ebnf
DOT_NAME  = "." ( letter { letter | digit } | '@"' { char } '"' ) .
path      = IDENT { DOT_NAME } .
item      = DOT_NAME [ DOT_NAME ] .
kind_item = DOT_NAME [ "=" [ "-" ] INT ] .
```

### 1.8 Areas count too; a card can't time itself (round3/ago-semantics B + C)

An area counts its visits (`talk_mara.times`, `talk_mara`), and `area.ago` is the picks since
its latest visit began: 02's patience line is `customer.ago > 2`, the showcase's "more than 2
picks" is `talk_mara.ago > 2`. `x.ago` inside card `x` (except in its `needs`) or inside the
rows of option `x` is a compile error. A fallback and a host `start` are not picks. Picks per story
are limited to 2^31 − 1.

### 1.9 `also:` lines (round3/one-row-branches B)

A branch is a row plus up to three `also: ROW` lines. The condition is worked out once. The
formatter indents `also` one step. `branch = branch_row { "also" ":" branch_row } .`

### 1.10 `with` lines (round3/side-card-order C)

A card names the side cards that join it: `with pip_on_pier`, among its options. Their text
follows the card's text; their options stand where the line stands. A side card nobody names
is an error. `card = "card" IDENT [ card_kind ] { needs } { row } { option | join } "end" "card" .`
and `join = "with" IDENT { "," IDENT } .`

### 1.11 Inline choices tidied (round3/inline-choices 2)

Spacing rule S2 (an inline form that prints nothing takes one space along: `rang {if day > 1:
again}.`); `once` as a variation word, inline and in rows (`{once: a / b}`); inline logic nests
up to 3 braces deep, read with an explicit stack; `\/` valid anywhere in text.
`vary_kind = "stopping" | "cycle" | "once" | "shuffle" .`

The largest lookahead stays 2 (option name or fallback: IDENT, then `= + - ( : DOT_NAME`).

## 2. How the options interact

- **R1. `once` twice.** again-default E and inline-choices 2 both add `once`. It is one
  keyword with one meaning, "this, and then no more": a card kind, a variation word.
- **R2. No arrival tweak.** dialogs fixes greetings with "`arrival` only at the start of a
  visit"; E removes `arrival`, and a passage plays once per visit. A greeting is therefore one
  passage at the top that branches on the visit count (showcase `greeting`). A separate first
  meeting (`card meet once` above `card hello`) needs `needs talk_mara.times > 1` on `hello`,
  or the first talk prints both. Recorded as a deviation.
- **R3. Area name as a value.** dialogs makes it the visit count; counts C makes every bare
  history name yes/no. C wins for one rule: `talk_mara` is "visited", `talk_mara.times` the
  count. Deviation.
- **R4. The self-name trap.** Under C a card's own name is always yes inside it (`{if booth:
  , still}` prints the first time). ago-semantics C already makes self-timing an error; this
  draft extends it to a bare self-read, for areas too. Deviation (an added error).
- **R5. Shape and `with`.** E's "has options" counts `with` lines, since side C says such a card
  waits for a pick. So 03's rooms lose `again`, and `again` on them is an error.
- **R6. `ask` and `with`.** then-jump D says side cards never join an asked card. With side C
  they join only cards that name them, so the rule becomes "a follow-up gets what its own
  `with` names". Deviation (simpler, same effect when no `with` is written).
- **R7. Mirrors and folder stories.** Every `.krt` in a story folder joins the story, so the
  mirrors can't sit in it. They live in a sibling `l10n/<code>/` tree.
- **R8. On-screen names.** dialogs makes a character's name line optional (the identifier
  shows instead); K1 says everything the reader sees is a text line. The line is required.
- **R9. Colons.** D's `coins: 7` and the spoken `mara: | …` are both IDENT `:`. Position
  decides (folder scope, area header and character body against bodies), so the grammar holds,
  but §15.1's "same line, two meanings" returns in a new form, and `:` now has eight uses: `if
  c:`, `else:`, `also:`, `stopping:`, `kind X:`, `{… :`, starting values, speakers.
- **R10. Reserved members.** Areas now have members (`.times`, `.ago`) in the same scope as
  their cards, options and qualities, so none of those may be called `times` or `ago`.
- **R11. Places as areas, passages per visit.** 01's boarding area is entered again from the
  cabin, so its gangway passage would replay; it says `once`.
- **R12. Once per conversation.** E leaves options once for good (its open question). The
  showcase's "Ask about the ferry" is once per conversation: `do again` plus an area quality
  `asked_ferry`, three lines. Its follow-up's options must be `again` too.
- **R13. Side text repeats.** A side card's text prints on every step it joins. Pip's "fishing
  off the pier" is guarded with `if talk_mara.ago == 0:` (no pick yet in this talk).
- **R14. Side characters live in someone else's file.** `with` names side cards of the current
  area only, so Pip's line and option sit in `harbour/mara.krt`, not in a Pip file; and the side
  card can't be called `pip` (the character's name), so `pip_on_pier`.
- **R15. `ask` and time.** An answer to an asked card is a pick, so `talk_mara.ago` counts it.
- **R16. 100 columns.** A text line can't wrap. Four sample lines are split with glue, which
  prints them as one line but gives the mirror two lines for one sentence.

## 3. Keywords

**35** (cards.md: 31). Added 6: `character`, `plural`, `ask`, `once`, `also`, `with`. Removed 2:
`then`, `arrival`.

| Group | Words |
|---|---|
| Structure | `area` `card` `end` `do` `say` `with` `needs` |
| Declarations | `character` `formula` `routine` `host` `fixed` `kind` |
| How often a card plays | `once` `again` `followup` `side` |
| Rows | `if` `else` `also` `go` `ask` `finish` `stopping` `cycle` `shuffle` (and `once`) |
| Text | `plural` |
| Conditions and values | `and` `or` `not` `has` `lacks` `mod` `yes` `no` |

Not keywords, but unusable as names: the 16 built-ins, and `times` and `ago` as card, option
and area-quality names. Items and path steps are free of all of them (dot names).

## 4. goals.md changes needed

Each needs the maintainer's yes; the exact wording of 1–3 is in round3/i18n §10, of 4–5 in
round3/reserved-words, of 6–7 in round3/one-row-branches, of 8 and 11 in round3/dialogs §7.

1. **§2 Comments, item 2.** "`///` … and `//!` are reserved … A possible later use of `///` is
   notes …" → "`///` (exactly three slashes) starts a note: a line token for translators and
   voice actors … It belongs to the line or header just above it … `//!` stays reserved."
2. **Departures, `//` row.** "`//` only; `///` and `//!` reserved as errors" → "`//`
   comments; `///` notes attached to the line above them; `//!` reserved as an error".
3. **Decided, Sigils, first bullet.** Append "`///` marks a note for translators and voice
   actors."
4. **§2.5.** Append: "A word written right after a `.` is part of that name's token, so it is
   never a keyword."
5. **Departures.** Add: "`.` and the name after it are two tokens | `.name` is one token, never
   a keyword | Items carry most of a story's nouns".
6. **§3.6, last sentence.** "A one-row group … each branch holds one row, so it needs no
   closer." → "A row group (`if c: row`, `also: row`, `else: row`) is not a block: each row in
   it follows a keyword of its own (§2.1), so it needs no closer."
7. **Decided, Sigils, second bullet.** "conditionals and variations are one-row groups (`if c:
   row`, `else: row`), not blocks" → "… are row groups, not blocks: each row follows its own
   keyword (`if c: row`, `also: row`, `else: row`)".
8. **Decided, Namespaces.** "Globals (qualities, fixed values, formulas, routines, areas)
   share the file's scope" → "Globals (…, areas, characters) share the scope of the folder they
   are written in. A story is one file, or a folder whose files share its scope; each subfolder
   is a namespace (`harbour.talk_mara`), and no line names another file."
9. **Decided, Namespaces.** "`go a` an area, `then c` a card," → "`go a` an area, `ask c` a
   follow-up card, `mara:` before a text line its speaker,".
10. **Decided, Namespaces.** "A card or option name read as a value is its play count, and
    `x.ago` the picks since it last played." → "A card, option or area name read as a value is
    `yes` once it has played, been picked or been visited; `x.times` is how often, and `x.ago`
    the picks since it last played, or since the area's latest visit began."
11. **Departures.** Add: "A file is a struct, reached with `@import` | A folder is a
    namespace; nothing is imported | Writers split and move files freely; no line names a file".
12. **Decided, ink features.** "a card plays once unless it says `again`." → "a card without
    options plays once per visit to its area, a card with options comes back after every pick,
    and `once` or `again` on a card says otherwise."
13. **Decided, ink features.** "`then` to a `followup` card replaces the nested weave;" →
    "`ask` of a `followup` card replaces the nested weave: its options are asked there, and the
    option that asked carries on after the answer, as at ink's gather;".

Optional: §3.6 "Option headers inside a card (`do`, `say`)" → "(`do`, `say`) and `with`
lines".

## 5. Upsides

- **A conversation reads as a script.** In the showcase, every line says who speaks and how
  (`mara: (warm) | Glad it's you.`), and the compiler checks speaker and cue. Voice-over and
  translation get both per line without a convention.
- **Few words where writers spend their time.** The menu card has no `again`, the greeting no
  `arrival`, the nested question no gather card or `then` graph, the two-row branch no
  routine, `needs pier.gulls` no `> 0`, `rang {if day > 1: again}` no repeated word.
- **One file per character per level** is the unit for writer, voice director and translator,
  and the game starts it by its path.
- **Translators read scenes.** The German mirror is the conversation itself, in order, with the
  speaker, cue, conditions and note on each line; per-card fallback never mixes languages in
  a scene.
- **Safety nets.** `ask` can't loop; self-timing and self-naming are compile errors; a side
  card joins only where it is named; items can use any word.

## 6. Downsides

- **35 keywords**, the most of the three drafts, and `with`, `once`, `also`, `character` are
  words a writer might want as names.
- **Implicit defaults.** How often a card plays depends on whether it has options or a `with`
  line; adding the first option to a passage changes it. A one-time event in a revisited area
  replays quietly unless it says `once` (01's gangway needed it).
- **Hidden reading position.** `ask` puts waiting asks into the saved state; cards.md §1's
  "nothing tracks a reading position" no longer holds.
- **Translators work in script copies.** CAT tools need a regex filter or the XLIFF export;
  structural IDs shift when a line is inserted (voice-over needs a frozen map); one changed
  word flags a whole card; translators edit next to code (`if talk_mara.times == 1:`).
- **`:` is overloaded** (R9), and `name: value` and `name = value` differ by one character.
- **Workarounds the focus doesn't remove**: once-per-conversation options (R12), side text
  guarded by `ago == 0` (R13), a side character's lines in another character's file (R14),
  naming habits (`talk_mara`, `pip_on_pier`), and the `stock - price - 1` trap, unfixed.
- **The samples don't show the focus.** 01–03 are first-person prose; their quoted speech
  stays narration, so speaker heads appear only in the showcase.

## 7. Unsure

- "Ask about the ferry (once)" read as once per conversation, against "once in the whole
  story" for the feather. If it means once ever, it becomes a plain `do` and `asked_ferry` and
  the follow-up's `again`s go.
- "More than 2 picks": `talk_mara.ago` counts the nested answer and the Leave pick itself.
- The player's answers ("Can I come along?") are `do` options, so their titles aren't printed;
  `say` would echo them as the player's line, the screenplay habit, but adds output.
- Whether to also take the one-term rule for `+`/`-` (lean does); D doesn't include it.
- Whether the bare-self-name error (R4) is worth one more rule, and whether dot names' departure
  from Zig's tokenizer is acceptable.
- Whether mirrors scale past a handful of languages, and whether the kit's tag rule should send
  `ned` (02's `# customer:` tag now does, where ink sent "Ned the sailor").
