# Internationalization for kreate

**Status:** round-3 exploration, 2026-11-28. Three designs for translating kreate stories, on
three levels: single lines in a catalog (A), whole scripts mirrored per language (B), and
translations written in the script itself (C). Recommendation: **A, together with the shared
language kit and B's mirror as a read-only preview** (§8). [goals.md](../../../../goals.md)
is authoritative. Every design here needs one goals change, giving `///` its planned meaning
(§10). There is no implementation. The CAT-tool claims come from general knowledge of the
tools and haven't been tested against them (§11).

Files in this directory:

| File | What it is |
|---|---|
| [source/01_last_ferry.krt](source/01_last_ferry.krt) | 01's harbour and clerk, written for translation (shared by A and B) |
| [source/02_market_days.krt](source/02_market_days.krt) | 02's money and plural lines, written for translation |
| [a-catalog/story.pot](a-catalog/story.pot) | A: the line registry (IDs, context) |
| [a-catalog/de.po](a-catalog/de.po), [pl.po](a-catalog/pl.po) | A: the German and Polish catalogs kept in the repository |
| [a-catalog/export/de/story.de.xlf](a-catalog/export/de/story.de.xlf) | A: what the office receives (XLIFF 2.0) |
| [a-catalog/export/de/story.de.todo.csv](a-catalog/export/de/story.de.todo.csv) | A: the same work as a spreadsheet |
| [a-catalog/lang/de.krt](a-catalog/lang/de.krt) | A language file: a German-only formula (used by A, B and C) |
| [b-mirror/de/01_last_ferry.de.krt](b-mirror/de/01_last_ferry.de.krt), [02_market_days.de.krt](b-mirror/de/02_market_days.de.krt) | B: what the translator receives (German mirrors) |
| [b-mirror/ru/02_market_days.ru.krt](b-mirror/ru/02_market_days.ru.krt) | B: the Russian plural lines |
| [b-mirror/de/01_last_ferry.de.lock](b-mirror/de/01_last_ferry.de.lock) | B: per-card bookkeeping |
| [c-inline/01_last_ferry.krt](c-inline/01_last_ferry.krt), [02_market_days.krt](c-inline/02_market_days.krt) | C: the scripts with German and Polish lines inside |

---

## 1. Problem and requirements

kreate already does half the work. Reader-facing text sits in line tokens (`|` text, `?`
option titles, `#` tags), every line token is one line, and a second scanner reads its inline
logic. A tool can find every translatable piece without running the story. The design samples
and cards.md also show what breaks as soon as a second language exists:

| Today | Why it breaks |
|---|---|
| Text in quoted strings is printed: `who = "Ned the sailor"`, `stall_name = "Wren's Spice Stall"`, `coin_text` returns `"no coins"` | Strings are code, so no tool can tell a name the reader sees from `play_sound("bell")`. Joining strings (`n + " coins"`) fixes English word order |
| English plurals via `{if measures == 1: measure / measures}` | Polish and Russian have four forms, Arabic six, Japanese one |
| `stall_name has "Spice"` tests text the reader sees | Translating the text changes the logic |
| Items print as their identifiers (`{tide}` prints `low`), sets joined with `, ` | Not translatable |
| Glue joins fragments across cards (`She raised an eyebrow, \` … `then paid` … `slid a paper ticket`) | A translator sees half a sentence |
| Tags mix data (`# sfx: knock`, `# customer: {who}`) with visible text (`# title: …`) | Nobody knows which to translate |
| No speaker, no notes; `///` is reserved | Translators and voice actors get no context |

The requirements, from the brief:

1. **Audiences.** Writers who never programmed should see almost nothing new. Translation
   offices should get files their CAT tools read (memoQ, Trados, Phrase, Crowdin, Lokalise;
   XLIFF 2, gettext PO, CSV/Excel). The localization lead and voice-over studio need IDs and
   reports.
2. **Stable IDs** across source edits; detecting changed (stale) lines; fallback when a
   translation is missing.
3. **Inline logic**: `{expr}` as placeholders, `{if c: a / b}`, variations, word order
   changes, glue across lines, echoed `say` titles, option titles, tags, text-returning
   formulas (`coin_text(n)`).
4. **Grammar**: CLDR plural categories, grammatical gender and case per language.
5. **Context**: speaker, card, area, notes (`///`), length limits, voice-over IDs and audio
   files, right-to-left text.
6. **Workflow**: writer → export → office → import → game, and edits after translation.
7. **goals.md**: line-independent lexing, sigil-prefixed lines, explicit nesting, LL(k ≤ 3).

---

## 2. Shared language kit

All three designs need the same small changes to the language. Without them no design can
translate 02. The kit is what the writer sees. The designs differ only in where translations
live and what the translator gets.

**K1. Text the reader sees starts with `|` or `?`; quoted strings are never translated.**
This one rule tells writers and tools what gets translated. A formula that gives back text
uses a **text line** as its value:

```
formula coin_text(n)
    if n == 0: | no coins
    else: | {plural n: one coin / {n} coins}
end formula

formula stall_name = | Wren's Spice Stall
```

Its text is worked out like a printed line (inline logic included) and is translated like
one. Strings stay for code: comparisons, sound names, tag data. 02 changes in three places:
customers become items (`kind Customer: nobody, ned, pip, lady_ash`) shown through a text
formula `name_of(who)`, `stall_name` becomes a text formula, and `stall_name has "Spice"`
becomes a yes/no quality. See [source/02_market_days.krt](source/02_market_days.krt).

**K2. `{plural n: …}` picks a form by CLDR plural category.** It has one choice per category
of the line's language, in CLDR's order (zero, one, two, few, many, other), leaving out the
categories the language doesn't have. English and German have two (`one / other`), Polish and
Russian four (`one / few / many / other`), Japanese one. The writer only ever writes the
English pair: `{plural measures: measure / measures}`. The tools label each choice for the
translator. The category is worked out from the number as it prints (`3.0` prints `3`, so it
is "few" in Polish; `1.5` is "other"). A new keyword `plural`, the 32nd.

**K3. `///` notes.** A note is for translators and voice actors. It belongs to the line just
above it, as a tag does: a text line, an option title, a header, a formula value. Notes among
the story tags belong to the story.

```
    | A clerk sat behind the glass of the ticket booth{if booth > 1: , still}.
    /// The clerk is a woman (later lines say "she said"). Tired, not unfriendly.
```

This is the use goals.md reserves `///` for. It needs a goals change (§10), because a note is
a token the parser keeps, not a comment.

**K4. Tags are data and are not translated,** except keys listed in the story tag
`# translated_tags: title`. In a translated tag only the text after the key is translated. A
value inside an untranslated tag always prints raw (`# customer: {who}` sends `ned`, never a
German name), so the game's data never depends on the language.

**K5. Values print in the line's language inside text.** A decimal uses the language's
decimal sign (`1,5`), and an item prints its translated name: its English name is its
identifier, and its ID is `item.Kind.name`. Tags print raw (K4).

**K6. Runs of spaces in an output line become one,** as in ink. Choices are trimmed, so a
moved inline form that prints nothing would otherwise leave a double space (German
`saß {if booth > 1: noch immer} eine`).

**K7. What a translation may change.** A translated line is kreate line text, read by the
same second scanner. Five rules:

1. Keep every variation (`stopping`, `cycle`, `shuffle`) with the same number of choices.
   Its counter is story state, shared by all languages. You may move it.
2. Keep a final glue `\`.
3. `{if …}`: translate the choices, move it, drop it, or add your own. A condition reads
   qualities, items and formulas and changes nothing.
4. `{expr}`: move it freely. Dropping one is reported, not refused, because a translator may
   say the value another way (German `„Für dich? {offer} {plural offer: Münze / Münzen}.“`
   instead of `{coin_text(offer)}`, to get the capital letter).
5. `{plural …}`: give your language's forms, add one where your language counts and English
   doesn't (Polish `za {offer} {plural offer: monetę / monety / monet / monety}`), drop one
   where your language has one form (German `Maß`).

**K8. Language files for grammar.** Case and gender are where composed text breaks: German
`I went home with {coin_text(coins)}` needs the dative (`mit einer Münze`), and Polish
`Wave {name_of(who)} on` needs the accusative (`Odpraw marynarza Neda`). kreate gets no case
system for this. A language may have a **language file** (`lang/de.krt`, story tag
`# language: de`) with formulas whose values are text lines in that language. That
language's lines may call them; nothing else sees them.

```
formula mit_muenzen(n)
    if n == 0: | ohne eine einzige Münze
    else: | mit {plural n: einer Münze / {n} Münzen}
end formula
```

Gender is usually a condition on what the line already knows. Russian `{name_of(who)}
заплатил{if who == .lady_ash: а}`. Polish narrator, if the story has a quality for it:
`Zapukał{if hero == .woman: am / em}.`. Otherwise the story note says which gender to use.
Fluent-style terms with case forms would do more, at the cost of a second language inside
the language. That stays an open question (§11).

**K9. Context conventions, no new syntax.** `# speaker: clerk` after a line names the voice,
`# option_length_max: 48` (story tag) and `# length_max: 24` (after a line) set length limits
in code points. A tool counts a placeholder at its longest known value in that language.

**Goals fit of the kit.** `///` is a line token: the tokenizer reads `//` then exactly one
`/` and no fourth, as Zig separates `///` from `////`. No newline is inside it. The parser
takes `{ NOTE }` after line tokens and headers (k = 1). `plural` joins the inline-head choice
after `{` (k = 1, like `if` and the variation words). A formula value is PROSE or an
expression start (k = 1). `/` between plural choices is the one exception goals §2.6 already
allows. The grammar's largest k stays 2.

---

## 3. Design A: Line catalog

**Idea.** Translation is data, as subtitles are. Every translatable line gets a short
generated ID. A tool keeps the IDs in a registry next to the source and exchanges lines with
the office in the formats its CAT tool reads. The story source stays in one language.

### What the writer writes

The source with the kit and nothing else: no IDs, no translations
([source/01_last_ferry.krt](source/01_last_ferry.krt)).

```
card booth again
    | A clerk sat behind the glass of the ticket booth{if booth > 1: , still}.
    /// The clerk is a woman (later lines say "she said"). Tired, not unfriendly.

    do ? Knock on the glass
        | I knocked. The clerk looked up from {if booth > 1: the same / a} crossword.
```

### IDs and the registry

`kreate lines` keeps **story.pot**, a gettext template that doubles as the registry. Every
entry holds an ID (`msgctxt "K7Q2M"`), the English, its place and the worked-out context
([a-catalog/story.pot](a-catalog/story.pot)). The writer commits it with the source and never
edits it. On each run it matches the current source against the registry:

1. Per owner (card, option, formula, routine), the old and new lines are aligned with a line
   diff, as `diff` does.
2. An unchanged line keeps its ID.
3. A changed line in the same place (one line of a replaced hunk) keeps its ID and is marked
   **changed** in every catalog.
4. A line moved unchanged to another card keeps its ID.
5. Anything else gets a new random ID (five characters, base 32). Unmatched old IDs become
   obsolete entries (`#~`), are never given out again, and their translations stay in the
   catalogs and in the office's translation memory.

`kreate lines` prints what it did (`K7Q2M changed · KX4R2 new · K1X9Z retired`), so the writer
can check before committing. Two escape hatches: a tag `# id: K7Q2M` pins an ID by hand (when
splitting a card), and `kreate lines --minor K7Q2M` marks an edit as not needing a new
translation (a typo fix). Item names get structural IDs (`item.Tide.low`).

### What the translator receives

The catalogs per language are PO files in the repository
([a-catalog/de.po](a-catalog/de.po)). PO is the most widely read format, diffs well and has
change tracking built in (`#, fuzzy` and `#|` for the previous English). The office gets
what its tool reads best:

- **XLIFF 2.0** ([story.de.xlf](a-catalog/export/de/story.de.xlf)) for memoQ, Trados and
  Phrase. One `<file>` per source file, one `<group>` per card, one `<unit>` per line. Code
  is protected: `{if booth > 1:` … `}` becomes a paired code (`<pc>`), `{offer}` a
  placeholder (`<ph>`), `/` between choices and a final glue `\` placeholders with
  `canDelete="no"`. Notes carry the context, `slr:sizeRestriction` the length limit.
- **PO** for Crowdin, Lokalise, Weblate and Poedit. `#.` holds the context and notes, `#:`
  the source line, `msgctxt` the ID.
- **CSV/Excel** ([story.de.todo.csv](a-catalog/export/de/story.de.todo.csv)) for small
  offices: id, where, kind, max_chars, note, status, english, english_before, target.
- **ICU JSON** (optional) for tools that render ICU plural and select: `{plural n: a / b}`
  becomes `{n, plural, one {a} other {b}}`, an `{if}` becomes a `select` on a hidden argument,
  and the import converts back.

The XLIFF unit for the booth line, after the writer added "rain-streaked":

```xml
<unit id="K7Q2M" name="harbour.booth: text 1 of 1">
 <notes>
  <note category="writer">The clerk is a woman (later lines say "she said"). …</note>
  <note category="code">[1]: its text is added from the 2nd visit on (if booth &gt; 1). …</note>
  <note category="changed">The English changed after translation. Before: "…" </note>
 </notes>
 <originalData><data id="d1">{if booth &gt; 1:</data><data id="d2">}</data></originalData>
 <segment state="initial">
  <source>A clerk sat behind the rain-streaked glass of the ticket booth<pc id="1"
    dataRefStart="d1" dataRefEnd="d2">, still</pc>.</source>
  <target>Hinter der Scheibe des Fahrkartenschalters saß <pc id="1" dataRefStart="d1"
    dataRefEnd="d2">noch immer</pc> eine Angestellte.</target>
 </segment>
</unit>
```

The Polish plural in PO, a line that is one `{plural}` and so becomes gettext's own plural
([a-catalog/pl.po](a-catalog/pl.po)):

```
#. Value of formula coin_text when n is not 0; {n} is the number of coins.
#. Forms: [0] one · [1] few · [2] many · [3] other (fractions; coins never are).
msgctxt "M3K8F"
msgid "one coin"
msgid_plural "{n} coins"
msgstr[0] "jedna moneta"
msgstr[1] "{n} monety"
msgstr[2] "{n} monet"
msgstr[3] "{n} monety"
```

A line with two counts (`weigh`) keeps its plurals inline, and the note lists the four
categories. In XLIFF, a plural line becomes one unit per category of the target language
(`M3K8F.one`, `M3K8F.other` in German; four units in Polish).

### How A handles each requirement

| Requirement | A |
|---|---|
| Stable IDs | Generated, in story.pot, matched by line diff; pinned by `# id:` when needed |
| Changed lines | Per line: fuzzy in PO with `#\|` previous English, `state="initial"` plus a "changed" note in XLIFF, status `changed` with `english_before` in CSV |
| Fallback | Per line: `de_AT` → `de` → source. A changed but valid translation is shown until fixed (a German reader is better served by slightly old German than by English); `kreate build --strict` refuses missing or changed lines for a release |
| Placeholders, `{if}`, variations | XLIFF inline codes: placeholders deletable, variations and glue not. PO/CSV: kreate syntax as written, checked on import |
| Word order | Tags move in the CAT tool (`saß <pc>noch immer</pc> eine`) |
| Glue | Each fragment is a line. The tool works out where a glued line continues, also across `then` and routines, and writes it into both notes: "ends mid-sentence, continues with KS7A9: …" and "starts mid-sentence, comes after KP4X2 or KR6Z3". German solves 01's split by putting `und` into the first fragments |
| `say` titles | One line, used for the menu and the printed echo. The note says so, and the length limit applies |
| Option titles | Their own units with the option-title limit; `do` titles are marked "menu only" |
| Tags | Only `translated_tags` (`title`): the value is a line, the key isn't exported |
| Text formulas | Each value line is a line. Its note lists every line that calls the formula, so the translator sees where `no coins` lands |
| Plurals | PO `msgid_plural` and XLIFF units per category for whole-line plurals; inline `{plural}` with labelled notes otherwise |
| Gender, case | K8: translator-written `{if}`, language files |
| Context | Story, area and card notes; card kind ("comes up on every visit"); the line before; `needs` written for people (`pier.gulls > 0` becomes "after 'Watch the gulls'"); the speaker tag |
| Length limits | `slr:sizeRestriction`, PO note (Weblate: `#, max-length:48`), CSV column; checked on import |
| Voice-over | The line ID is the take name: `vo/de/K7Q2M.ogg`. A line with inline choices has a take per variant (`K9X3D.1`, `K9X3D.2`), listed per language because the German may vary differently. A line that shows a free value (`{offer}`) is flagged as not recordable in one take |
| Right-to-left | The CAT tool edits RTL text with the code as tags, the safest place for it. The runtime marks each line's direction and isolates every inserted value (U+2068 … U+2069), so translators type no direction marks |

### Runtime and tooling

- **Compile.** The compiled story has a message table, one entry per line (u32 index). A
  language pack is a table of the same length: per message, the compiled line text or
  "none". Plus the language's plural rules, decimal sign, list separator, direction and its
  language-file formulas. `kreate build --lang de` compiles de.po and lang/de.krt with the
  same second scanner and checks each line against its source (K7). A line that fails never
  goes into the pack and falls back to English, with an error in the import report.
- **Run.** `set_language("de")` between steps. All state is the source's: qualities, counts
  and variation counters (a translated variation is matched to its source site by its XLIFF
  code ID, or by order of appearance). Switching languages mid-game keeps every counter.
- **Workflow.** Write → `kreate lines` (commit story.pot) → `kreate export de xliff` (new and
  changed lines only, or everything) → office → `kreate import de story.de.xlf` (checks and
  merges into de.po) → `kreate build --lang de` → game. When the writer edits after
  translation, the next `kreate lines` marks the line changed. The game keeps showing the old
  German, the next export sends it to the office with the old and new English, and the TM
  offers the old translation as a fuzzy match.
- **Extras the format gives for free.** A termbase (TBX or CSV) from item names and
  `name_of`-style formulas; pseudo-localization (`kreate export qps`: accented, 30% longer
  text, to find untranslated and overflowing lines); a read-only preview of a whole card in
  two languages (§8).

### Goals fit

Only the kit touches the language (§2). Catalogs aren't kreate source, but each translated
line is one line of line text read by the same second scanner. The import refuses a newline
inside a line, so a translation can't break line independence (§1), and `{…}` can't cross a
line. Nesting and the grammar are unchanged; deciding tokens are the kit's (`NOTE`, `plural`,
PROSE as a formula value; all k = 1).

### Pros

- Fits every CAT tool and TMS through formats they read natively, with translation memory,
  repetitions, QA and termbases.
- Writers see only the kit. The source stays one readable script.
- Staleness and fallback per line, with the previous English shown: the change-tracking
  model of gettext, which translators already know.
- IDs survive edits, moves and reordering, so voice-over file names stay put.
- Scales to many languages: a language is one more catalog, never a longer script.
- Code is protected in XLIFF (and in tools that know ICU), the safest way to edit RTL text.

### Cons

- A tool and a registry (story.pot) must run and be committed. Two writers editing the same
  card in parallel branches get a merge conflict in story.pot (rerunning `kreate lines` after
  the merge resolves it).
- ID matching is a heuristic: a big rewrite of a card retires IDs, which voice-over has to
  re-record anyway.
- Translators see lines, not scenes. Notes, groups per card and the preview soften this.
- In PO and CSV the code isn't protected; the import check catches mistakes after the fact.

---

## 4. Design B: Mirror scripts

**Idea.** A translation is the same script in another language: a `.krt` file per source
file and language that mirrors its areas, cards and options in the same order but holds only
text. The card is the unit of translation, of staleness and of fallback. Translators read
scenes the way the reader meets them.

### What the writer writes

The same as in A: the kit and nothing else. The source never sees a translation.

### What the translator receives

`kreate translate de` writes and updates `de/01_last_ferry.de.krt`
([b-mirror/de/01_last_ferry.de.krt](b-mirror/de/01_last_ferry.de.krt)). It keeps the
headers, option headers and guards of the source, and leaves out effects, moves, `needs` and
untranslated tags. The tool adds comment lines with the English (`// en:`), the writer's
notes (`// note:`), when an option is offered (`// when:`) and glue neighbours (`// glue:`):

```
// CHANGED on 2026-12-02. Text 1 was: A clerk sat behind the glass of the ticket booth{if booth > 1: , still}.
card booth again
    // en: A clerk sat behind the rain-streaked glass of the ticket booth{if booth > 1: , still}.
    // note: The clerk is a woman (later lines say "she said"). Tired, not unfriendly.
    | Hinter der Scheibe des Fahrkartenschalters saß {if booth > 1: noch immer} eine Angestellte.

    // en: Ask the clerk about the gulls
    // when: after "Watch the gulls" on the pier (pier.gulls > 0)
    do ? Die Angestellte nach den Möwen fragen
        // en: 'They know when the boat leaves,' she said. 'Better than the timetable does.'
        | „Die wissen, wann das Boot ablegt“, sagte sie. „Besser als der Fahrplan.“
```

Formulas with text values come with their conditions, read-only, and a mirror may start with
its own language formulas ([02_market_days.de.krt](b-mirror/de/02_market_days.de.krt)). The
Russian plural ([02_market_days.ru.krt](b-mirror/ru/02_market_days.ru.krt)):

```
routine weigh(measures)
    // en: I weighed out {measures} {plural measures: measure / measures} on the brass scale: …
    | Я отвесил на медных весах {measures} {plural measures: меру / меры / мер / меры}: {measures * 1.5} {plural measures * 1.5: унцию / унции / унций / унции}.
end routine
```

An office with a CAT tool gets either the mirror through a regex filter (memoQ's Regex Text
filter, Trados's regular-expression file type: translatable text after `| ` and `? `, `{…}`
tagged) or `kreate translate de --xliff`. That is XLIFF with one group per card, which is A's
format with structural IDs.

### Shape rule

A mirror must have the source's shape. The same areas, cards and options (kind, name, order;
unnamed options by position). The same text-bearing rows in the same order, the same number
of lines per text run. The same guards, with the same number of branches. The checker
compares them. Text and inline logic follow K7. Names in a mirror's expressions resolve in
the source's scopes: a mirror translates its source and declares nothing except its language
formulas.

### How B handles each requirement

| Requirement | B (where it differs from A) |
|---|---|
| Stable IDs | Structural: `clerk.counter.ticket:1` (area, card, option, text row). Inserting a line shifts the rows after it in that body, which is harmless for text (the card turns stale and the tool realigns it) but not for voice-over (below) |
| Changed lines | Per card. The lock file ([01_last_ferry.de.lock](b-mirror/de/01_last_ferry.de.lock)) keeps each card's fingerprint. When the English card changes, the tool updates the `// en:` lines, inserts empty `\|` lines for new English lines, adds a `// CHANGED` comment with the old text and marks the card. The mark clears when the German card changes, or with `--keep` |
| Fallback | Per card: a missing card, or one whose shape no longer matches, plays in English. A scene is never half German, half English. A stale card with a matching shape shows its old German |
| Placeholders, `{if}`, variations, word order | Raw kreate syntax in the file; the checker enforces K7 |
| Glue | Within a card the fragments are adjacent. Across `then`, the target card is usually right below, and `// glue:` names it |
| `say` and option titles | The option header line: `say ? „Nein.“ \` |
| Tags | Translated tags appear in the mirror, the others don't |
| Text formulas, plurals, gender, case | As A (K1, K2, K8); language formulas may sit at the top of the mirror |
| Context | The scene itself, in reading order, with the English above each line |
| Length limits | Checked by `kreate check`; the mirror shows `// max 48` on titles |
| Voice-over | Structural IDs move when the writer inserts a line, so recorded takes need a frozen ID map, written at recording time. That is A's registry again |
| Right-to-left | The translator edits RTL text with kreate code in it, in a plain editor, where the bidi algorithm reorders `{if booth > 1:` visually. This is the weakest case |

### Runtime and tooling

The same language pack as A, compiled from mirrors instead of PO. `kreate translate <lang>`
writes and updates mirrors, `kreate check` checks shapes, and `--xliff`/`--import` converts
for offices. Workflow: write → `kreate translate de` → translator edits the mirror (or the
office gets XLIFF) → `kreate check` → build. After an edit, the next `kreate translate` marks
the changed cards. The translator sees the old and the new English in the file and fixes the
card.

### Goals fit

A mirror is an ordinary kreate file: the same tokenizer, the same grammar, the same
`.krt` ending (goals §1.7), with story tags `translation_of` and `language`. The shape rule
is a check after parsing, like name resolution, so the grammar stays context-free and LL(2).
Its deciding tokens are those of cards.md §12.7. Comments carry the English, so the parser
never sees it. Nothing is bent.

### Pros

- Translators see scenes in reading order, with the conditions under which lines appear:
  the best context of the three.
- No registry for text: the structure is the ID. Diffs of a translation read like diffs of
  the story.
- In-house and community translators use the writers' editor, syntax highlighting and
  checker.
- Per-card fallback never mixes languages inside a scene.

### Cons

- CAT tools don't read it natively. Offices need a regex filter (fragile) or the XLIFF
  conversion, and then B becomes A with coarser IDs.
- Structural IDs are unstable for voice-over and for translation memory alignment.
- Per-card staleness is coarse: one changed word flags the whole card.
- Translators edit next to code and can break it. The checker catches it, but they have to
  read kreate's code words.
- Translators can't merge or split lines, because the shape is fixed (leaving a line empty
  drops it, which breaks its voice-over take).
- RTL editing of mixed code and text in plain editors is error-prone.

---

## 5. Design C: Languages in the script

**Idea.** Translation is part of the language. A **language line**, a language code before a
line token, translates the line above it: `de | …`, `de ? …`, `de # …`. All languages live in
one script, are parsed and checked together, and pair by adjacency, so text needs no IDs.

### What the writer writes, and what the translator receives

The in-house translator works in the script itself
([c-inline/01_last_ferry.krt](c-inline/01_last_ferry.krt)). `kreate show pl` prints only
English and Polish, and an editor can fold the others:

```
    do again ? Sell the {spice_name(spice)} for {offer}
    de ? Den {spice_name(spice)} für {offer} verkaufen
    pl ? Sprzedaj {spice_name(spice)} za {offer} {plural offer: monetę / monety / monet / monety}
        needs offer <= budget
        ...
        | {name_of(who)} paid and left.
        de | {name_of(who)} zahlte und ging.
        pl | {name_of(who)} {if who == .lady_ash: zapłaciła i odeszła / zapłacił i odszedł}.
        # coins: {coins}
```

The story tag `# languages: en, de, pl` lists the codes; the first is the source. An office
gets XLIFF exported from the script (A's format, with the current language lines as
targets), and the import writes the language lines back under their English lines.

### Grammar

```ebnf
lang_line = IDENT ( PROSE | PROMPT | TAG ) .   (* after the line token it translates *)
text_run  = PROSE { TAG | NOTE | lang_line } { PROSE { TAG | NOTE | lang_line } } .
option    = ( "do" | "say" ) [ IDENT ] [ "again" ] [ PROMPT { TAG | NOTE | lang_line } ] … .
value     = expr | PROSE { NOTE | lang_line } .
```

Deciding tokens: an IDENT followed by a line token is a language line; an IDENT followed by
`=`, `+`, `-`, `(` or `.` is a change row (k = 2, the same pair as cards.md's "change"
decision). At file top, `IDENT TAG` (a translated story tag) and `IDENT =` (a quality) also
split at k = 2. The codes are not looked up while parsing (goals §4.4). The language line's
kind must match the line above (`de ?` under a title); otherwise it is an error.

### How C handles each requirement

| Requirement | C (where it differs from A) |
|---|---|
| Stable IDs | None for text: adjacency pairs the lines. Exports and voice-over use A's registry |
| Changed lines | A lock file maps the hash of each language line to the hash of the English it was made from. If the English above has changed, the line is stale. Editing the language line updates the mapping. The writer also sees the German right under the line being edited |
| Fallback | Per line |
| Placeholders, `{if}`, variations, word order, plurals, gender, case | Raw kreate syntax (K7, K2, K8) |
| Glue | Adjacent within a card, like the source |
| Titles, tags | `de ? …` under the title, `de # title: …` under the tag (only `translated_tags`) |
| Text formulas | Language lines under each value line. A formula only one language needs goes into its language file, because in the script it would be English that every language must translate |
| Context | The whole story |
| Voice-over | A's registry IDs (`# id:` tags for voiced lines) |
| Right-to-left | RTL text inside the source: worst for the writer and the translator |

### Goals fit

No new sigil. A language line starts with a name, so it is a code line (goals §2.4), and the
line token after the name decides its kind. The grammar stays context-free and LL(2). Two
frictions. Language codes are identifiers, so codes that are keywords need escaping: `no`
(Norwegian; use `nb`) and `or` (Odia; `@"or"`). And goals §5.1 (small language): every
translated line costs a construct in the source, which is the opposite of keeping the
writer's script small.

### Pros

- One place: a bilingual writer sees and edits both languages together and can't forget
  the translation.
- Everything is checked in one pass, and no IDs are needed for text.
- An edit to the English sits right above the line it makes stale.
- Ideal for one or two languages in a small team.

### Cons

- The script grows by one line per language for every text line. 01 in eight languages
  would be about nine times as much text, and writers are the main audience.
- Offices still need an export, and the import edits the writer's files while they are being
  written: merge conflicts in the story itself.
- Translators need write access to the story source, and every language is in every commit.
- RTL text inside the source, keyword clashes with language codes, and a lock file anyway.

---

## 6. Rejected alternatives

- **ICU MessageFormat in the source** (`{n, plural, one {# coin} other {# coins}}`). Nested
  braces, `#` and `{n, plural,` are code that writers don't read, and they break kreate's
  one-level inline rule. A still exports ICU for tools that render it.
- **IDs written on every line** (Yarn Spinner's `#line:a1b2c3`). Robust, but it doubles the
  script's line count and puts machine noise in front of writers. A allows it only where it
  pays: `# id:` on a line that must keep its take.
- **Fluent (Mozilla) as the translation format.** The best model for gender and case (terms
  with variants and attributes), but CAT-tool support beyond Pontoon and Crowdin is thin, and
  it is a second language to learn. K8's language files borrow its idea in kreate syntax.
- **Expanding every inline form into full sentences** for translators. Full sentences
  translate best, but variants multiply (01's gangway line alone has four). Used for voice-over
  scripts only.

---

## 7. Comparison

| | A · Line catalog | B · Mirror scripts | C · In the script |
|---|---|---|---|
| Writer sees | the kit only | the kit only | every translation under every line |
| Translator receives | XLIFF 2 / PO / CSV segments with notes | a `.krt` per file and language, English in comments | the script (filtered view), or XLIFF |
| memoQ, Trados, Phrase | native (XLIFF 2) | regex filter or conversion | conversion |
| Crowdin, Lokalise | native (PO, ICU JSON) | conversion | conversion |
| Excel offices | CSV | conversion | conversion |
| IDs | generated, story.pot; `# id:` to pin | structural (path and row) | none for text; A's registry for exports and voice-over |
| Stale detection | per line, old English shown | per card | per line (lock of hashes) |
| Fallback | per line | per card | per line |
| Context | notes, card groups, neighbours, glue, call sites | the scene in reading order | the whole story |
| Inline code | protected (XLIFF, ICU) | raw, checked | raw, checked |
| Voice-over | stable take names | needs a frozen map | needs A's registry |
| Right-to-left | in the CAT tool, code as tags | mixed code in an editor | mixed code in the source |
| Languages it scales to | many | a handful | one or two |
| Language change | kit | kit | kit + language lines |
| Largest k | 2 | 2 | 2 |
| Verdict | **recommended** | viable (as preview) | rejected as the main system |

---

## 8. Recommendation

**Use A, with the shared language kit, and generate B's mirror as a read-only preview.**

- The kit (K1–K9) is what makes translation possible at all: text in line tokens only,
  `{plural}`, `///` notes, the tag rule, language files. It costs writers one rule ("what
  the reader sees starts with `|` or `?`"), one inline form and an optional note line.
- A's catalog is the source of truth because it meets translation offices where they are.
  Every CAT tool reads XLIFF or PO, translation memory and QA work, staleness is per line
  with the old English shown, and IDs stay stable for voice-over. Writers never see an ID.
- A's weak spot is context, and that is B's strength. `kreate preview de` renders the mirror
  of each card (English and German side by side, `// when:` and glue notes included) as a
  read-only page or `.krt`. Reviewers, the writer and the office's proofreader read scenes;
  nobody edits two sources.
- C's insight survives without its cost: translations are compiled and checked by the same
  scanner and rules as the source (K7), so a broken translation is an error at build time,
  never at play time.

Order of work: the kit in cards.md and the parser; `kreate lines` with story.pot; PO import
and export with the K7 checks; the language pack in the runtime; XLIFF and CSV; the
preview; voice-over scripts.

---

## 9. Proposed changes to cards.md (exact)

These implement the kit and A. Section numbers are cards.md's.

**1. Contents.** After `17. [Writer's guide](#17-writers-guide)` add
`18. [Translation](#18-translation)`.

**2. §2.2 Line tokens.** In the table, before the `//` row, add:

```
| `///` | NOTE | a note for translators and voice actors, kept by the parser (§2.6) |
```

Replace the bullet "`///` (exactly three slashes) and `//!` are errors, reserved for later
use (goals §2, Comments). `////` and longer runs are plain comments." with:

```
- `///` (exactly three slashes) starts a NOTE (§2.6). `//!` is an error, reserved for later
  use (goals §2, Comments). `////` and longer runs are plain comments.
```

**3. §2.5 Keywords.** "These 31 words" becomes "These 32 words". In the Rows group, after
`` `shuffle` `` add `` `plural` ``.

**4. New §2.6**, after §2.5:

```
### 2.6 Notes

A NOTE (`///`) is text for the people who translate or voice the story. It never changes what
the story does, and the reader never sees it.

- A note belongs to the line just above it: a text line, an option title, a tag, an area or
  card header, or a formula's value line. Notes among the story tags belong to the story. A
  note anywhere else is an error.
- Notes in a row belong to the same line and are joined with spaces.
- A note's text is plain: `{`, `}` and `\` mean nothing in it.
- The parser keeps notes for the card table (§10) and the line registry (§18.2). The compiled
  story doesn't contain them.
```

**5. §4.3 Formulas.** Replace the `coin_text` example with:

```
formula coin_text(n)
    if n == 0: | no coins
    else: | {plural n: one coin / {n} coins}
end formula
```

and add after the bullet "A **table formula** is …":

```
- A formula's value may be a **text line** instead of an expression: `if n == 0: | no coins`,
  `formula stall_name = | Wren's Spice Stall`. The line is worked out like a printed line,
  inline logic included (§6.2), and its text is the value. Text lines are translated (§18);
  quoted strings never are, so text the reader sees must not come from a quoted string.
```

**6. §4.4 Routines.** In the example, replace `{if measures == 1: measure / measures}` with
`{plural measures: measure / measures}`.

**7. §5.1 Text and tags.** Add:

```
- Tags are data for the game and are not translated, except tags whose key the story tag
  `translated_tags` lists (`# translated_tags: title`). Of those, only the text after the key
  is translated.
```

**8. §6.2 Inline logic.** Add to the table:

```
| `{plural n: a / b}` | the choice for the plural category of `n` in the line's language |
```

and add these bullets:

```
- `{plural n: …}` has one choice per plural category of the line's language, in the order
  zero, one, two, few, many, other, leaving out the categories the language doesn't have
  (Unicode CLDR plural rules). English and German have two (one / other), Polish and Russian
  four (one / few / many / other), Japanese one. Another number of choices is an error. The
  category is worked out from `n` as it prints (§9.4): `1.5` is other in English.
- Use `plural` for everything counted. `{if n == 1: … / …}` works in English but can't be
  translated into a language with more forms.
```

**9. §9.1 Lines.** Add:

```
- Runs of spaces inside a line become one space, as in ink, so an inline form that prints
  nothing leaves no double space.
```

**10. §9.4 Printing values.** Add after the table:

```
- In text lines and titles, values print in the line's language (§18): a decimal uses its
  decimal sign (`1,5` in German), an item prints its translated name (its English name is its
  identifier), and an item set joins names with its list separator.
- In tags that are not translated, values print as in the table, in every language, so the
  game always receives `ned` and `1.5`.
```

**11. §10 Host interface.** Add:

```
- **Language.** `languages()` lists the story's language packs. `set_language(code)` between
  steps switches the text and keeps all state (§18.6). Each printed line and option carries
  its line ID (for voice-over), its variant key and its direction (left-to-right or
  right-to-left).
```

**12. §11.2 Compile-time errors.** In Lexical, replace "`///` or `//!`" with "`//!`". In
Placement, add "a note that follows no line or header".
Add a group:

```
- **Translation (§18):** a translated line that drops a variation, changes its number of
  choices or drops glue; a `plural` with the wrong number of choices for its language; a name
  in a translated line that doesn't resolve; a newline in a translated line.
```

**13. §12 Grammar.**

- §12.1: add `NOTE    = "///" { byte } .           (* exactly three slashes; "////" is a comment *)`.
  Change the comment's note to `(* skipped; "///" (exactly 3) is a NOTE, "//!" an error *)`.
  Add `| "plural"` to KEYWORD.
- §12.2: `inline = "{" ( expr | inline_if | inline_vary | inline_plural ) "}" .` and
  `inline_plural = "plural" expr ":" choice { "/" choice } .`
- §12.3: `file = { TAG | NOTE } { top } .`;
  `formula = "formula" IDENT [ params ] ( "=" value | table "end" "formula" ) .`;
  `table = "if" expr ":" value { "else" "if" expr ":" value } "else" ":" value .`;
  `value = expr | PROSE { NOTE } .`;
  `area = "area" IDENT [ "shuffle" ] [ "(" setting { "," setting } ")" ] { NOTE } { card } "end" "area" .`
- §12.4: `card = "card" IDENT [ card_kind ] { NOTE } { needs } { row } { option } "end" "card" .`;
  `option = ( "do" | "say" ) [ IDENT ] [ "again" ] [ PROMPT { TAG | NOTE } ] { needs } { row } .`
- §12.5: `simple = text_run | TAG { NOTE } | change | move .`;
  `text_run = PROSE { TAG | NOTE } { PROSE { TAG | NOTE } } .`;
  `branch = PROSE { TAG | NOTE } | TAG { NOTE } | change | move .`
- §12.7: change the "Inline form" row to "after `{`: `if`, a variation word, `plural`, or an
  expression start | 1", and add the rows
  `| Note after a line or header | NOTE or not | 1 |` and
  `| Formula value: text or expression | PROSE, or an expression start | 1 |`.

**14. §13 Conformance.** Replace the Comments row with

```
| Comments, notes | `//` only; `///` is a NOTE that the parser keeps and attaches to the line above; `//!` reserved; `////` plain |
```

and replace "31 keywords" with "32 keywords" in the §2.5 row, and "4 line sigils, 31
keywords" with "4 line sigils and the note, 32 keywords" in the §5 row.

**15. §15 Open questions.** "31 words" becomes "32 words" in §15.5, and add:

```
### 15.7 Case and gender of values

`{name_of(who)}` and `{coin_text(n)}` give one form, but German and Polish need others after
some words ("mit einer Münze", "Odpraw marynarza Neda"). Today a translator writes the line
around it or calls a formula of the language file (§18.7). Terms with case forms and a
gender, as in Project Fluent, would be more general, at the cost of a second mechanism.

### 15.8 Voice-over for lines with values

A line that shows a free value (`{offer}`) can't be recorded as one take. The tools flag
such lines; whether the game assembles takes or the writer avoids them is open.
```

**16. New §18 Translation**, after §17:

```
## 18. Translation

### 18.1 What is translated

Text lines, option titles, text lines used as formula values, item names, and tags whose key
`translated_tags` lists. Nothing else: quoted strings, names, untranslated tags and notes are
the same in every language.

### 18.2 Line IDs

`kreate lines` gives every translated line an ID of five base-32 characters (`K7Q2M`) and
keeps the IDs in the line registry `story.pot`, a gettext template committed with the source.
On every run it aligns each card's, option's, formula's and routine's lines with the
registry, as a line diff does: an unchanged or moved line keeps its ID, a line changed in
place keeps its ID and is marked changed, every other line gets a new ID, and an ID that
matches nothing is retired for good. A tag `# id: K7Q2M` after a line pins its ID. Item names
have the IDs `item.Kind.name`.

### 18.3 Catalogs

Each language has a catalog `l10n/<code>.po` merged from the registry. `kreate export <code>
<format>` writes the lines to translate as XLIFF 2.0, PO, CSV or ICU JSON, with the context
the tools work out: area, card and option, how often the card plays, the notes, the line
before, when an option is offered, where a glued line continues, the lines that use a
formula, the speaker tag and the length limit. `kreate import` checks what comes back (§18.4)
and merges it into the catalog.

### 18.4 What a translation may change

A translated line is line text (§2.3), read by the same scanner. It must keep every variation
with the same number of choices, and a final glue `\`. It may move, drop or add `{if …}` and
`{expr}` forms (a dropped `{expr}` is reported), and gives each `plural` the choices of its
language. Its conditions read the story's qualities, items and formulas and the formulas of
its language file.

### 18.5 Changes and fallback

When the English of a line changes, the line is changed in every catalog, which keeps its
old translation and the English it was made from. A changed translation that still passes
§18.4 is shown until a translator updates it. A line with no translation in `de_AT` is looked
up in `de`, then shown in the source language. `kreate build --strict` refuses missing and
changed lines.

### 18.6 Runtime

A language pack holds, per line of the compiled story, its translated line or nothing, plus
the language's plural rules, decimal sign, list separator, direction and language-file
formulas. Switching packs between steps changes no state: qualities, counts and variation
counters belong to the story, and every language reads the same ones.

### 18.7 Language files

A file with the story tag `# language: <code>` holds formulas whose values are text lines in
that language. That language's lines may call them; the source and other languages can't. A
name in a language file must not clash with a name of the story.

### 18.8 Voice-over, length and direction

- A line's ID names its take: `vo/<code>/<ID>.ogg`. A line with inline choices has one take
  per combination, named by the choices' positions (`K9X3D.2`), worked out from each
  language's own line.
- `# option_length_max: N` (story tag) and `# length_max: N` (after a line) limit a line to N
  code points, counted with each value at its longest known form in that language.
- In a right-to-left language, the runtime marks the line's direction and isolates every
  inserted value (U+2068 … U+2069). Translators never type direction marks.
```

**17. §17 Writer's guide.** Add before "**What you can leave to someone else.**":

```
**Writing for translation.** Everything the reader sees starts with `|` or `?`; text in
quotes is for the machine and is never translated. For anything counted, write
`{plural coins: coin / coins}`, not an `if`: other languages have more forms. A line starting
with `///` under a text line is a note for the translator or the voice actor: who speaks, the
tone, what a word refers to. Try not to split a sentence across cards with `\`; when you do,
the translator is told where it continues.
```

The samples change as in [source/02_market_days.krt](source/02_market_days.krt)
(customers as items, text formulas, `plural`, `sells_spice`). 03's `room_name` already has the
right shape; its string values become text lines.

---

## 10. Proposed goals.md changes (exact)

**G1, needed by all three designs: `///` becomes a note.**

In §2 Comments, replace item 2:

> 2. `///` (exactly three slashes) and `//!` are reserved. They are tokenizer errors, not
>    comments, so giving them a meaning later can't change existing scripts. A possible later
>    use of `///` is notes for translators and voice actors attached to a line.

with:

> 2. `///` (exactly three slashes) starts a note: a line token for translators and voice
>    actors, like Zig's doc comments. It belongs to the line or header just above it, and the
>    parser keeps it, but it never changes what the story does. `//!` stays reserved: a
>    tokenizer error, so giving it a meaning later can't change existing scripts.

In Departures from Zig, replace the row

> | `//`, `///`, `//!` comments | `//` only; `///` and `//!` reserved as errors | No tooling reads doc comments yet; tags carry file metadata |

with:

> | `//`, `///`, `//!` comments | `//` comments; `///` notes for translators and voice actors, attached to the line above them; `//!` reserved as an error | Zig's doc comment documents the declaration below it; a kreate note explains the line above it, as a tag does, so everything about a line sits under it. Tags carry file metadata |

In Decided questions, Sigils, replace the first bullet

> - Four line-token sigils, one per kind of text: `|` text, `?` option title, `#` tag, `//`
>   comment.

with:

> - Four line-token sigils, one per kind of text: `|` text, `?` option title, `#` tag, `//`
>   comment. `///` marks a note for translators and voice actors.

The note's direction is a choice for the maintainer. Below the line (proposed) is
consistent with kreate's tags. Above the line follows Zig and the screenplay habit of
directions before dialogue. Either works for the grammar (k = 1).

**G2, recommended: invisible direction controls are errors.** In §1, replace item 6:

> 6. Inside line tokens (comments, prose lines, strings), tabs, other control bytes and a `\r`
>    not followed by `\n` are errors. Every byte of a line is visible and means one thing.

with:

> 6. Inside line tokens (comments, prose lines, strings), tabs, other control bytes, Unicode's
>    invisible direction controls (U+061C, U+200E, U+200F, U+202A to U+202E, U+2066 to
>    U+2069) and a `\r` not followed by `\n` are errors. Every byte of a line is visible and
>    means one thing.

Translations of right-to-left languages are where these characters would first appear. The
runtime isolates values itself (§18.8), so no script needs them, and invisible reordering is
a known way to hide code (Trojan Source).

---

## 11. Open and uncertain

- **CAT-tool details are untested.** memoQ and Trados read XLIFF 2.0, but support for its
  modules (size restriction, `canDelete`) varies, and some offices still want XLIFF 1.2. The
  export should offer both. PO with four plural forms for Polish and Russian matches CLDR
  (and Crowdin, as far as I know), but classic gettext headers use three; tools that insist
  need a mapping. The custom flag `kreate-format` should be harmless in PO tools; if a tool
  objects, it can be dropped.
- **Stale translations shown by default** (A, §18.5) is a policy choice. gettext hides fuzzy
  entries. Showing them keeps the reader in one language; hiding them is safer when an edit
  changes meaning. `--minor` and `--strict` cover both ends.
- **ID matching** is a heuristic. A big rewrite of a card retires IDs; `# id:` pins the ones
  that matter.
- **Positional plural choices.** The writer writes `one / other` positionally, and the tools
  label the forms. Labelled choices in the source (`one = …`) would be clearer for Polish
  translators who edit kreate syntax directly (B, C), but they make `=` special in text.
- **Case and gender** (cards.md §15.7): language files and translator-written `{if}` cover
  the samples; a term system would cover more.
- **Voice-over of lines with values** (§15.8), ordinal plurals (`1st`, `2nd`), and
  capitalizing a value at the start of a sentence (`'For you? {coin_text(offer)}.'` prints
  `one coin.` in English too) are not designed. A locale-aware `capitalized(text)` built-in is
  the obvious fix for the last one.
