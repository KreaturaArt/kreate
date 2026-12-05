# Lean: the card design with only the traps fixed

**Focus.** Lean keeps [cards.md](../../../cards.md) as it is and changes only what a round-3
topic found to be a trap or a gap no script can work around. It answers how far the card
design goes with one new keyword and no new block, sigil or declaration form.

**Check.** No parser exists. The only check of this draft is re-reading each sample against
its ink original and the showcase against the brief's spec.

Files:

- [01_last_ferry.krt](01_last_ferry.krt), [02_market_days.krt](02_market_days.krt),
  [03_lighthouse_night.krt](03_lighthouse_night.krt): the samples, as deltas on
  [e-cards/](../../e-cards/).
- [showcase/harbour/mara.krt](showcase/harbour/mara.krt): the showcase conversation; read it
  first.
- [showcase/story.krt](showcase/story.krt): the story file, with on-screen names and shared
  state.
- [showcase/l10n/de.po](showcase/l10n/de.po): what the translation office gets, filled in.

---

## 1. Changes against cards.md

Section numbers are cards.md's. Anything not named here stays as written.

### 1.1 Dialogs

**Speakers: tag convention (status quo).** No syntax. §5.1 gains a list of tag keys the tools
know:

- `# speaker: id` after a text line names who says it; a line without one is narration.
- `# mood: word` after a text line is its cue (face, tone).
- `# note: text` after a line or title is a note for translators and voice actors (§1.2).
- The story tag `# name_<id>: text` is the on-screen name of speaker `id`.

The compiler checks none of them. The host reads them like any tag.

**Files: a folder is a story, subfolders are namespaces** (round-3 dialogs E5, without the
`character` parts).

- New §3.5: a story is one file, or a folder holding a story file `story.krt` (or
  `story.kreate`) and any other `.krt`/`.kreate` files in it and its subfolders. No line names a
  file. Files directly in the story folder declare into the root scope. Each subfolder is a
  namespace named by the folder, which must be an identifier; a file's own name means nothing.
  A folder's name is a name in its parent's scope, so a subfolder `dock` and an area `dock` side
  by side are a duplicate.
- Story tags are the `#` lines at the top of the story file; at the top of any other file they
  are an error.
- §3.1: the File scope row becomes "Folder (the root or a subfolder) | qualities, fixed values,
  formulas, routines, areas, and its subfolders".
- §3.3: lookup goes parameters, area, the file's folder, each enclosing folder up to the root,
  the outer scope. A routine sees its folder's names and those above it.
- §4.1: starting values are worked out each after the values it reads, in written order within
  a file; a cycle is an error.
- Every file is tokenized and parsed alone; names are resolved after all files are parsed.
- §11.1 adds "Files per story; folder depth | 1024; 8".
- Grammar: `go` takes a path, so a conversation can move to another level's area.

```ebnf
move = "go" path [ "(" setting { "," setting } ")" ] | "then" IDENT | "finish" .
```

§12.7 adds "`go` path goes on | `.` or not | 1".

**Ending: `finish` ends the run, the story idles** (round-3 dialogs D2).

- §5.4: "`finish` ends the run (§8.5): the story hands control back to the host and keeps all
  its state."
- New §8.5 Runs: `start(A, settings)` starts a visit to `A` and steps; `finish` ends the run and
  the story is idle (no current area; qualities, counts, variation counters and RNG kept);
  `stop()` ends a run between steps as if the shown card said `finish`; starting a run while one
  is going ends the old one; a stand-alone reader treats the first `finish` as the end.
- §8.1: "the current area, or none while idle". §10: `start` replaces "`go(area)` between
  steps".
- Not taken: `character`, spoken lines, the `arrival` tweak, area visit counts, `peek`.

### 1.2 i18n: line catalog, minimal kit

- **`{plural n: …}`** (kit K2). §6.2 adds the row "`{plural n: a / b}` | the choice for the
  plural category of `n` in the line's language". One choice per CLDR category of the line's
  language, in CLDR order; the writer writes English's two (`one / other`). Another count is an
  error. The category is worked out from `n` as it prints.

```ebnf
inline        = "{" ( expr | inline_if | inline_vary | inline_plural ) "}" .
inline_plural = "plural" expr ":" choice { "/" choice } .
KEYWORD       = ... | "plural" | ... .
```

  §12.7's inline-form row reads "after `{`: `if`, a variation word, `plural`, or an expression
  start | 1".
- **Tags (kit K4).** Tags are data and are not translated, except keys listed in the story tag
  `# translated_tags: title, name_mara`. Of those, the text after the key is translated. A
  convention, no syntax; beyond the minimal kit (see Deviations in §2).
- **New §18 Translation**, short form of round-3 i18n §18.1–18.6:
  - Translated: text lines, option titles, and the tags K4 names. Nothing else: quoted strings,
    names, items and other tags are the same in every language.
  - `kreate lines` gives each translated line a five-character ID, kept in the registry
    `story.pot` and matched by line diff; `# id: K7Q2M` pins one.
  - Each language has a catalog `l10n/<code>.po`. PO is the one exchange format. The tool writes
    the context into `#.` comments: path, card kind, the condition that shows the line, and the
    `speaker`, `mood` and `note` tags.
  - Import checks each line: same variations with the same number of choices, final glue kept,
    the language's plural count. `{if}` and `{expr}` may move or be dropped.
  - Fallback per line (`de_AT` → `de` → source); a changed English line turns its entry fuzzy.
  - A language pack holds one compiled line per message; `set_language` between steps keeps all
    state.
- Not taken: `///` notes (goals keeps it reserved), text lines as formula values, values printed
  in the language (decimal sign, item names), runs of spaces collapsed, language files, XLIFF,
  CSV.

### 1.3 Declaration or effect: status quo, `+`/`-` take one term

`name = expr` keeps declaring at file scope and in area headers, and setting in bodies. In an
effect, `+` and `-` take one term, a product: `stock - price - 1` and `coins + offer > 3` are
syntax errors that suggest parentheses or two rows. §5.2 says so.

```ebnf
change = path ( "=" expr | ( "+" | "-" ) product | args ) .
```

No sample changes.

### 1.4 Counts: `x.times` and `x.ago`, a bare name is never a value

Round-3 counts-vs-qualities D, as proposed there (its cards.md items 1–18).

- `x.times` is how often card or option `x` has played or been picked, this time included.
  `x.ago` is unchanged.
- A card's or option's name alone in an expression is an error whose message proposes
  `x.times`. The name follows `then` and starts `x.times` and `x.ago`.
- `times` and `ago` are built-in member names, not keywords; no declaration may use them.
- The grammar doesn't change; the resolver checks the last path step.

### 1.5 `then`: forward only

`then C` stays a move. Three name checks join §11.2 Placement:

- the target is a `followup` card;
- it is written below the card that holds the `then`;
- every `followup` card is named by at least one `then`.

Follow-ups then form a graph that flows down the page, without cycles. 01 compiles unchanged.

### 1.6 Again: status quo

A card plays once unless it says `again`; `arrival` once per visit; an option is used up for
good unless it says `again`. No change.

### 1.7 Reserved words: status quo, better error

- §2.5 adds: "Keywords are lowercase and case matters, so `Host` and `End` are names."
- §11.2 Names adds: "a keyword where a name is expected: the message names the keyword and
  suggests `@"word"` or another name (`the_end`)".
- §17's `card arrival` becomes `card dusk` (already done in the working copy of cards.md).

### 1.8 `ago`: status quo, plus a card can't time itself

Round-3 ago-semantics A plus C.

- Counts and `ago` keep today's values: the play in progress counts, `ago` is 0 until the next
  pick, -1 if never.
- New §11.2 Placement error: `x.ago` inside card `x`, other than in its own `needs` lines, and
  `x.ago` inside the rows of option `x`. There the value never changes. The message names the
  fix: read the `ago` of what started it.
- Not taken: area counts, the fallback rule (a fallback still raises the pick number).

### 1.9 One-row branches: status quo, house techniques

The grammar stays. §17 teaches two techniques:

- a condition that two rows share gets a formula without inputs (`warm_day`, `restock_due`);
- an effect that always comes with a move is written where the move lands (02's
  `sold_out_once = yes` moves into the crate card).

The order rule stays: each `if` row works out its condition again, so text comes before an
effect that changes it. Nothing checks this.

### 1.10 Side cards: one order, side parts after the card's own

§8.3 step 5 becomes: "Collect options, in this order: the card's own, then the side cards' in
written order." Side text still follows the card's text. Nothing else changes. 03's menus
change order (marked with a `// NOTE:` there).

### 1.11 Inline choices: status quo, `\/` anywhere

§2.3: "Escapes: `\{`, `\}`, `\\` and `\/`. `\/` is needed only inside the text choices of an
inline form, but prints `/` anywhere."

```ebnf
escape = "\{" | "\}" | "\\" | "\/" .
choice = { choice_byte | escape | "{" expr "}" } .
```

Trimming, one level of nesting and the empty last choice for once-only stay.

### 1.12 A pinned rule

§8.2 rule 4, "it has not played yet in the current step", must count from the last pick: a
pick starts a new step, also when the picked option goes on with `then`. Without that, the
showcase runs out: after the ferry question's `then think_on_it`, the menu card counts as
already played in that step, and nothing else is playable. cards.md's wording allows both
readings; 01 never hits the difference.

---

## 2. How the options interact

- **Forward `then` and side cards.** Side cards still join every card with options, follow-ups
  included. Pip's "Wave at Pip" would appear inside the ferry question. The showcase guards it
  with `needs ferry_question.ago != 0`, which is true except while that card is on show. It
  works, but a reader has to be told why.
- **Options used up for good.** "Ask about the ferry" is once per conversation, so it is a
  `do again` option with an area flag (`asked_ferry`) that every visit resets. The two answers
  of the ferry question need `again` too, or the second conversation offers only the answer
  not yet picked. That is three `again`s, an area flag and two rows the spec doesn't ask for.
- **Counts and time.** `greet.times` (an arrival card counts every visit) gives the three-way
  greeting; `greet.ago` gives "picks in this conversation", as 02's patience line does. Both
  depend on the conversation having an arrival card. Rule C doesn't touch them: they read
  another card.
- **Tags and one-row branches.** A branch holds one text line with its tags, so each branch of
  the greeting carries its own `# speaker: mara`. The guarded two rows of "Pay the fare" repeat
  the condition; their order is free only because the effect keeps it true.
- **Folders without characters.** Nothing declares Mara, so the area can be called `mara`
  (`harbour.mara`) with no clash. Her trust is a global, `mara_trust`. Pip's option lives in
  Mara's file, since a side card belongs to the area it joins.
- **Pip's narration** goes into the greeting card: side text prints after every pick.
- **i18n and strings.** The minimal kit has no text-only-in-text-lines rule. 02's customer
  names, `coin_text`, `spice_name` and `summary`, and 03's `room_name` and `list_people`, print
  quoted strings, which are never translated. Lean leaves them English and says so in `NOTE`s.
- **Speakers and translators.** The PO context comes from tags. A forgotten `# speaker:` sends
  the line to the office as narration, and a misspelt `# speaker: mrra` names nobody; neither
  is an error.
- **100 columns.** A text line can't continue on the next line, so seven long lines in the
  samples are split with glue or turned into `if` rows. The output is the same, but the
  catalog gets two fragments where there was one sentence.
- **`plural` and status-quo choices.** `{plural}` uses the same `/` choices, trimming and
  one-level nesting as `{if}`, so it adds a head word, not a new shape.
- **`finish` and the samples.** A stand-alone reader ends at the first `finish`, so 01–03 read
  as before; 01's END/DONE note now says `finish` ends the run.

**Deviations** (also in summary.json):

- i18n takes the kit's tag rule K4 beside the minimal kit. Without it no tag is translated,
  and the showcase's on-screen names live in tags. It is a convention with no syntax.
- Translator notes are a `# note:` tag, not `///`, so goals.md keeps `///` reserved.
- §1.12 pins the step rule; forward `then` back to an `again` card needs it.
- Side cards after the card's own change 03's menu order against ink; a `NOTE` marks it.

---

## 3. Keywords

**32 in all.** Added: `plural`. Removed: none.

```
area card end do say needs formula routine host fixed kind
again arrival followup side
if else go then finish stopping cycle shuffle plural
and or not has lacks mod yes no
```

Names a writer can't use: the 32 keywords, the 16 built-ins and the members `ago` and `times`,
50 words, 32 of them also blocked as item names.

---

## 4. goals.md changes needed

Each needs the maintainer's yes before any edit.

**G1. Decided questions → Namespaces** (folders, and history members). Replace

> dotted paths (`customer.who`, `pier.gulls`). Globals (qualities, fixed values, formulas,
> routines, areas) share the file's scope; an area's qualities, cards and named options share
> the area's. Each kind of reference has its own form: `a.b` is a value, `f(...)` a call,
> `go a` an area, `then c` a card, `.x` an item and `.Kind` every item of a kind. A card or
> option name read as a value is its play count, and `x.ago` the picks since it last played.

with

> dotted paths (`customer.who`, `harbour.mara`). Globals (qualities, fixed values, formulas,
> routines, areas) share the scope of the folder they are written in: a story is one file, or
> a folder whose files share its scope, each subfolder is a namespace of its own, and no line
> names another file. An area's qualities, cards and named options share the area's. Each
> kind of reference has its own form: `a.b` is a value, `f(...)` a call, `go a` an area,
> `then c` a card, `.x` an item and `.Kind` every item of a kind. A card's or option's history
> has its own form too: `x.times` is how often it has played, this time included, and `x.ago`
> the picks since it last played; its name alone is never a value.

**G2. Departures from Zig**, add a row:

> | A file is a struct, reached with `@import` | A folder is a namespace; every file in it
> shares its scope, and nothing is imported | Writers split and move files without renaming
> anything, and no line names a file (§2.5 rules out ink's `INCLUDE`) |

Nothing else. `///` stays reserved; the translator note is a tag.

---

## 5. Upsides and downsides

**Upsides.**

- One new keyword and no new block, sigil, row kind or declaration form. A writer who learned
  cards.md knows lean after one page: `.times`, `{plural}`, folders, and what `finish` does now.
- Every round-2 decision stands, so cards.md needs edits, not a rewrite, and goals needs two.
- The traps that produce wrong programs silently are closed: `stock - price - 1`, counts that
  read like qualities, `talk.ago` inside `talk`, `then` loops, the two side-card orders.
- Games work: many files, levels as namespaces, conversations that end without ending the story.
- The translation office gets ordinary PO with plurals, notes and speakers, from a source that
  looks no different.

**Downsides.**

- Boilerplate stays and grows with dialog. The showcase writes 8 kind words, 12 speaker tags,
  a reset flag and a side-card guard. Speakers and cues come after their lines and double a
  dialog's length.
- Nothing checks speakers, cues, on-screen names or notes. A typo is a silent bug, and a
  forgotten speaker tag turns a line into narration in the game and in the catalog.
- Traps left in place: side cards still join follow-ups (Pip in the ferry question), options are
  used up for good (02's dead `haggled` branch, the ferry question's `again`s), the one-row order
  rule, `x.ago < n` before `x` ever played, and the fallback that counts as a pick.
- Gathers are still cards with names (`paid`, `think_on_it`), and boarding is still a graph of
  `then`s, now drawn downwards.
- Translation is half done: printed strings and item names stay English, there is no `///`,
  `# note:` tags ship in the compiled story, and offices without PO tools convert it themselves.
- 03's menus change order, against ink, as the price of one side-card order.

---

## 6. Unsure

- **"Once" in the showcase.** I read "Ask about the ferry (once)", next to "once in the whole
  story", as once per conversation. If it means once ever, the area flag goes and it is a plain
  `do`.
- **"More than 2 picks".** I count Leave itself (`greet.ago > 2`). Without Leave it is
  `greet.ago > 3`.
- **The step pin (§1.12)** may be what cards.md meant; it should be stated either way.
- **K4 beyond the minimal kit.** On-screen names have to be translated somewhere. The other
  answer is the game's own string table, which keeps the names away from the office.
- **The side-card guard** reads `ferry_question.ago`, which is clever. A plain `do again ? Wave
  at Pip` in the menu card with `needs greet.times > 1` would avoid the leak and the order
  question, but then the showcase wouldn't use a side card at all.
- **Limits.** 256 areas per story may be small for a game with folders; lean doesn't raise it.
- **`go` with a path** lets any card move to another level's area; nothing here says whether
  that should be allowed or only the host may start other levels.
