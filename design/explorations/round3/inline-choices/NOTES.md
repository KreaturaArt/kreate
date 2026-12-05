# Inline text choices

Round-3 exploration of one shortcoming of the card design ([cards.md](../../../cards.md) §2.3,
§6.2, §12.2). Every inline form of the three samples is rewritten under each option in
[forms/](forms/): `o1_status_quo.krt` … `o8_marks.krt`. Line references like `01:34` point at
the E samples in [e-cards/](../../e-cards/).

## Problem

E writes a small variation inside a line as `{head: choice / choice}`. Five things about that
are hard for a writer who has never programmed:

1. **Spacing.** Each choice is trimmed, so a choice can't start or end with a space. A word
   shared by both cases has to be repeated (`The church bell {if day > 1: rang again / rang}`,
   `Look out to {if look.ago == 0: sea again / sea}`), and an addition works only when it
   starts with punctuation (`booth{if booth > 1: , still}`). The natural way to write it,
   `rang {if day > 1: again}.`, prints `rang .` when the condition fails.
2. **`/` is special in one place only.** It separates choices and needs `\/` inside a choice,
   but is literal everywhere else in text, and `\/` outside a choice is an error. A writer
   who types `{if wet: and/or / nor}` gets three choices. goals §2.6 allows this as its one
   exception, but it is still a rule tied to position.
3. **Length.** `{shuffle: lamps swinging / horn sighing / ropes creaking}` against ink's
   `{~lamps swinging|horn sighing|ropes creaking}`.
4. **No nesting.** A choice may hold `{expr}` but not another `{if}` or variation. Writers
   hit the ban and have to copy the whole line into two rows.
5. **Once-only is cryptic.** `{stopping: a / b / }`: an empty last choice, with a trailing
   ` / ` that looks like a typo.

Plurals sit next to this: `{measures} {if measures == 1: measure / measures}` (02:85) and
`{if count(people_here) == 1: was / were}` (03:237) read fine in English but write an English
plural rule into the story. A sibling exploration covers i18n; this one only notes the
interaction.

The inline forms in the samples, which every option below must handle:

| Site | E today | What it tests |
|---|---|---|
| 01:28 | `{shuffle: lamps swinging / horn sighing / ropes creaking}` | variation, length |
| 01:34, 03:162 | `booth{if booth > 1: , still}` | addition starting with punctuation |
| 01:37 | `from {if booth > 1: the same / a} crossword` | two-way choice mid-sentence |
| 01:66 | `{stopping: … / Slap. Slap. / …}` | whole-line variation |
| 01:125 | `{if …: … / …} The gangway {cycle: creaked / groaned} under…` | two forms in one line |
| 01:126, 03:140, 03:265 | `{if pier.gulls > 0: Behind me, …}` | one-way choice |
| 01:134 | `{stopping: … / The lights were gone now. / }` | once-only |
| 01:157, 02:251, 03:246 | `{if …: … / …}` sentences | sentence choices, quotes inside |
| 02:85, 03:237 | `{if measures == 1: measure / measures}` | plural |
| 02:117, 03:221 | `{if day > 1: rang again / rang}` | shared word, spacing |
| 02:171, 02:251 | `{if greet.ago > 2: {who} was …}` | value inside a choice |

## Spacing rules

Spacing is a separate axis from the separator. Three rules are in play; the options below
pick one.

- **S0, trim (E today).** Each choice is trimmed at both ends. The line is trimmed and an
  empty line dropped. A shared word has to be repeated (problem 1).
- **S1, as typed (ink, F).** Spaces are kept as written, except next to a separator, and a
  run of spaces prints as one. `rang{if day > 1: again}` works, because the space after `:`
  is kept. But the writer must not put a space before `{` (`rang {…: again}.` prints
  `rang .`), and must not put one after `:` before punctuation (`{if c:, still}`). The space
  after `:` counts but the space after `/` doesn't, which is two rules for one look.
- **S2, write it as it reads.** Choices are trimmed as in S0. When an inline form prints
  nothing, one space next to it goes too: the one just before it, or if there is none, the
  one just after it. The writer types the line the way it reads with the words in.

  | Source | Prints |
  |---|---|
  | `The church bell rang {if day > 1: again}.` | `… rang again.` / `… rang.` |
  | `The {if storm: drenched} ferryman waved.` | `The drenched ferryman waved.` / `The ferryman waved.` |
  | `booth{if booth > 1: , still}.` | `booth, still.` / `booth.` |
  | `{if gulls > 0: Behind me,} the boat left.` | `Behind me, the boat left.` / `the boat left.` |
  | `Il a sonné {if jour > 1: encore} !` | `Il a sonné encore !` / `Il a sonné !` |

  It applies to every inline form that prints nothing, `{expr}` included (`{[]}`, an empty
  text), and inside choices before they are trimmed. It is an output rule: the scanner and
  parser don't change. Exactly one space goes, so French spacing before `!` survives and
  languages written without spaces are unaffected.

S2 fixes problem 1 for every separator, so options 2, 5, 6 and 8 use it. Option 3 keeps S1
because that is what ink users expect of `|`; option 4 doesn't need either, since quotes hold
the spaces exactly.

## Options

### Option 1: status quo

**Idea.** Keep cards.md §6.2 as it is.

```
| … the pier, {shuffle: lamps swinging / horn sighing / ropes creaking}.
| … the ticket booth{if booth > 1: , still}.
| … looked up from {if booth > 1: the same / a} crossword.
| The church bell {if day > 1: rang again / rang}.
| {stopping: The mainland shrank to a line of lights. / The lights were gone now. / }
| I weighed out {measures} {if measures == 1: measure / measures} …
```

**Semantics.** As §6.2: S0 trimming, one nesting level (`{expr}` in a choice), empty last
choice for once-only.

**Goals fit.** As cards.md §13. §1.5: in line text `{` switches to code, the head's `:` to
choice text, `{` in a choice to code again; only bytes read so far decide. §2.6: `/` is the
one named exception. §2.7: a flat second scanner with two fixed levels, no recursion. §2.8:
`{ } \` plus `/` in choices.

**Writer view.** Learnable, but the spacing trap shows up in the first afternoon, and
`/ }` looks like a mistake.

**Pros.** No change. Short, unquoted, one shape for `if` and variations.

**Cons.** All five problems stay.

### Option 2: slash, tidied

**Idea.** Keep the `/` shape and fix what hurts around it: S2 spacing, a `once` word,
nesting with a fixed depth, and `\/` valid everywhere in text.

```
| … the pier, {shuffle: lamps swinging / horn sighing / ropes creaking}.
| … the ticket booth{if booth > 1: , still}.
| … looked up from {if booth > 1: the same / a} crossword.
| The church bell rang {if day > 1: again}.
| {once: The mainland shrank to a line of lights. / The lights were gone now.}
| I weighed out {measures} {if measures == 1: measure / measures} …
| The {if night: {shuffle: owls / wind} / gulls} kept me awake.
```

All other sites are unchanged ([o2_slash_tidied.krt](forms/o2_slash_tidied.krt)); 02:117 and
03:221 lose their repeated word (`Look out to sea {if look.ago == 0: again}`).

**Semantics.**

- Spacing S2.
- `once` is a variation word, inline and in rows: the choices in turn, then nothing.
  `{once: a / b}` is ink's `{!a|b}`. Empty choices stay legal (`{if c: / b}`), but nothing
  needs them.
- A choice may hold inline logic again, `{expr}` or another form, up to 3 braces deep. A
  `/` belongs to the innermost open form. A nested form is its own site; its counter moves
  only when its choice is shown.
- `\/` prints `/` anywhere in text, so a writer needs no knowledge of where they are to
  escape it. A plain `/` outside a choice stays literal.
- The words stay (`shuffle`, `cycle`, `stopping`, `once`); no short marks.

**Goals fit.** §1.5: unchanged switches. The scanner's stack of open braces is built from
the bytes read so far on the line, so it is not parser state. §2.6: the `/` exception as
goals words it; making `\/` valid everywhere narrows it (the escape no longer depends on
position, only the separator does). §2.7: the second scanner is one loop over the token's
bytes with an explicit stack of at most 3 frames (goals §4.6: explicit stack, fixed limit);
no recursion. §2.8: special set unchanged. §4: `once` after `{` is one more head word, still
LL(1); rows gain one start keyword, still LL(1). §5.1: one keyword (32 instead of 31).

**Writer view.** "Write the sentence as it reads; put the words that change in braces;
separate the choices with `/`." `once` says what it does. Nesting is there when wanted and
rare in practice.

**Pros.** Smallest change that fixes problems 1, 2 (mostly), 4 and 5. Keeps E's decision 2
(`/` reads most naturally). The samples barely change. No goals change.

**Cons.** `/` is still special inside choices (`and/or` in a choice needs `\/`). `shuffle`
stays longer than `~`. One more keyword. Nesting adds a limit and an error message, and no
sample needs it (see Recommendation).

**Variant considered: spaced slash.** Only ` / ` with a space on each side separates;
`and/or` inside a choice is literal. More forgiving, but it makes spacing meaningful for one
character, and `a /b` would need its own error. Set aside: `\/` is one rule, this is two.

### Option 3: ink's separator `|`

**Idea.** Separate choices with `|`, as ink and round-2 direction F did, escape `\|`. Spacing
S1, as ink users expect. `once` and nesting as option 2.

```
| … the pier, {shuffle: lamps swinging | horn sighing | ropes creaking}.
| … the ticket booth{if booth > 1:, still}.
| … looked up from {if booth > 1: the same | a} crossword.
| The church bell rang{if day > 1: again}.
| {once: The mainland shrank to a line of lights. | The lights were gone now.}
| I weighed out {measures} {if measures == 1: measure | measures} …
```

**Semantics.** As option 2 with `|` for `/`, and S1 spacing.

**Goals fit.** §1.5 as option 1. §2.6 bends the same way, with `|` as the exception: goals
must name `|` instead of `/`. §2.8 says prose must say `|` literally; it still can outside
choices, and with `\|` inside. §2.7 as option 2.

**Writer view.** Familiar to ink users. For everyone else, `|` is the text-line sigil that
starts the same line (`| {cycle: creaked | groaned}`), so one character means two things on
one line. S1's "no space after the colon, sometimes" is a trap.

**Pros.** ink familiarity; `/` becomes plain text everywhere (dates, `and/or`, `24/7`).

**Cons.** Visual clash with the PROSE sigil. S1 spacing is fussier than S2. Needs a goals
change for no gain in rule count.

### Option 4: quoted choices

**Idea.** Round-1 direction C: everything after `{` is code. A choice is a string, `else:`
separates choices as in rows, and `+` joins text and values.

```
| … the pier, {shuffle: "lamps swinging" else: "horn sighing" else: "ropes creaking"}.
| … the ticket booth{if booth > 1: ", still"}.
| … looked up from {if booth > 1: "the same" else: "a"} crossword.
| The church bell rang{if day > 1: " again"}.
| {once: "The mainland shrank to a line of lights." else: "The lights were gone now."}
| {if greet.ago > 2: who + " was starting to lose patience."}
```

**Semantics.** Spaces are exactly what's in the quotes. `{expr}` inside a choice becomes
concatenation (or strings would need interpolation, which E rules out). Nesting a variation
inside a choice is impossible, since a variation is not an expression.

**Goals fit.** §1.5: `"` switches to string mode inside inline code, already allowed. §2.6:
no exception left; goals must drop it. §2.7: the second scanner reads code only, flatter
than today. §2.8: `{ } \` only.

**Writer view.** Two kinds of text, one with quotes and one without, on the same line.
Writers who use `"` for dialogue escape it twice per line. `who + " was starting…"` is
programming.

**Pros.** Exact spacing. No context-dependent character. The cleanest lexing.

**Cons.** The hardest to write and read for the target audience; longest of all; values in
choices need `+`; no nesting. E chose against it for these reasons, and nothing has changed.

### Option 5: brace chains

**Idea.** Each choice is its own brace group, and `{else: …}` straight after a group adds
the next one, exactly as `else:` does in rows. `{else if c: …}` works too. No separator
character. Spacing S2, `once`, nesting.

```
| … the pier, {shuffle: lamps swinging}{else: horn sighing}{else: ropes creaking}.
| … the ticket booth{if booth > 1: , still}.
| … looked up from {if booth > 1: the same}{else: a} crossword.
| The church bell rang {if day > 1: again}.
| {once: The mainland shrank to a line of lights.}{else: The lights were gone now.}
| I weighed out {measures} {if measures == 1: measure}{else: measures} …
| It was the {if day == 1: first}{else if day == DAYS: last}{else: next} morning.
```

**Semantics.** A group whose head is `else` must follow the previous group's `}` with no
byte between; otherwise it is an error. The chain is one site. Nesting is ordinary brace
nesting (3 deep).

**Goals fit.** §1.5: after `}` the scanner checks whether the next bytes are `{else`, which
is bytes on the line; the parser of the line text decides continuation by the `else` token
(LL(1) in the inline's token stream). §2.6: no exception; goals must drop it. §2.7: explicit
stack as option 2. §2.8: `{ } \` only.

**Writer view.** One idea, the same as rows: "`else` gives the next choice." But it is
long, `}{` is fiddly to type, and `shuffle … else` reads oddly in English.

**Pros.** Removes the §2.6 exception without quotes. Inline and row forms match word for
word. `else if` comes for free. Nesting needs no extra rule about which `/` belongs where.

**Cons.** Each extra choice costs `}{else:` (7 characters) instead of ` / ` (3): 01:28
grows from 55 to 65 characters inside the braces, so problem 3 gets worse. Adjacency of `}{` is a whitespace rule
in disguise. E rejected the related `{shuffle: {a} {b}}` as harder to read than `/`.

### Option 6 (bold): choice lines

**Idea.** Take the choices out of the line. The text line keeps a slot (`{shuffle}`,
`{if c}`), and each choice is its own line token, starting with `/`, right after the text
line and before its tags. At most one slot per text line; longer lines split with glue.

```
| The last ferry of the day rocked at the end of the pier, {shuffle}.
/ lamps swinging
/ horn sighing
/ ropes creaking
| A clerk sat behind the glass of the ticket booth{if booth > 1}.
/ , still
| The church bell rang {if day > 1}.
/ again
```

**Semantics.** The parser joins a PROSE line and the CHOICE lines after it by adjacency (goals
§2.2), as it attaches tags. An `if` slot takes one or two choice lines, a variation one to
16. A choice line holds `{expr}` but no slot. Spacing S2.

**Goals fit.** §1.1–1.5: a new line token, decided by the first non-space byte being `/`
not followed by `/`, which Zig's tokenizer does the same way for `/`, `//`, `/=`. That gives
`/` two code meanings (line sigil at line start, division elsewhere), and an expression can
no longer wrap onto a line that starts with `/` (§4.7 still holds: the tokens differ).
A sigil with no code meaning (`~`) would avoid that, at the cost of being cryptic. §2.6: the
exception goes; `/` is literal in every line token. §2.7: the second scanner becomes flatter
(no choice mode at all). §2.1–2.2: choices are a run of prefixed line tokens, the purest
reading of the goals.

**Writer view.** Long choices read like a list, which is pleasant. Word-level choices
(`was` / `were`, `measure` / `measures`) become three lines for one word, and the reader
of the source has to look down to see what fills the slot. A line with two variations
(01:125) has to be split with glue.

**Pros.** No in-line separator, no escape, exact control of each choice's text. Diffs and
translation tools see one choice per line.

**Cons.** A fifth line sigil. Heavy for the common short case. One slot per line. No nesting.
`/ ` versus `// ` is one keystroke between a choice and a comment. Whole-line choices
already have a better home: variation rows.

### Option 7 (bold): no inline choices

**Idea.** Inside text only `{expr}` remains. Every choice is a conditional or variation row.
A choice in the middle of a sentence splits the sentence with glue; a word that depends only
on values comes from a formula.

```
| The last ferry of the day rocked at the end of the pier, \
shuffle: | lamps swinging.
else: | horn sighing.
else: | ropes creaking.
if booth > 1: | A clerk sat behind the glass of the ticket booth, still.
else: | A clerk sat behind the glass of the ticket booth.
if day > 1: | The church bell rang again.
else: | The church bell rang.
| I weighed out {measures} {measure_word(measures)} on the brass scale: …
```

**Semantics.** Rows as today, plus `once` as a row word for 01:134. Formulas such as
`measure_word(n)`, `was_were(n)` and `look_title` move outside the areas.

**Goals fit.** §2.6: no exception; goals must drop it. §2.7: inline logic is `{expr}` only;
the second scanner is at its simplest. §2.8: `{ } \` only. §5.1: the smallest language of
all options.

**Writer view.** Every choice is a whole thought, which suits translators. But writers lose
ink's signature feature. 01:125 becomes six lines, and a conditional addition with glue
(03:265) is a trap: when the condition fails, the glue joins whatever prints next.

**Pros.** Simplest scanner and rules. Whole-sentence variants are the most translation-
friendly form.

**Cons.** Duplication or glue on 9 of the 18 sites, formulas on 3 more; the glue trap; titles
need formulas (03:221); word-level variation (`{shuffle}` mid-sentence) has no good form.

### Option 8: short marks

**Idea.** ink's marks for the variation head: `{~ …}` shuffle, `{& …}` cycle, `{! …}` once.
Stopping keeps its word, because a bare `{a / b}` is the expression `a / b`. Otherwise as
option 2.

```
| … the pier, {~ lamps swinging / horn sighing / ropes creaking}.
| … The gangway {& creaked / groaned} under my feet.
| {! The mainland shrank to a line of lights. / The lights were gone now.}
| {stopping: The water slapped the pilings. / Slap. Slap. / The rhythm never changed.}
```

**Semantics.** As option 2; the marks are new code tokens valid only right after `{`.

**Goals fit.** §1.5: unchanged. §2.6: `~` `&` `!` are code tokens, special only in code, so
no prose exception; but E says `!` on its own is not a token, which changes. §4: still LL(1)
after `{`. Zig's own taste ("only one obvious way") argues against two spellings, since
rows keep `shuffle:` and `cycle:`.

**Writer view.** Short for those who know ink; opaque for everyone else (`!` reads as
"not" or emphasis, `&` as "and").

**Pros.** Fixes problem 3 for ink users.

**Cons.** Three symbols to memorise, two spellings for one thing, and stopping still has no
mark. A shorter word (`random`) saves little over `shuffle`.

## Interactions

- **i18n (sibling exploration).** Inline choices split a sentence into pieces, and a plural
  written as `{if n == 1: … / …}` hardcodes English's two forms; many languages have three
  to six (CLDR's one, few, many, other). Option 2 keeps the whole line in one token, so the
  line with its choices stays the translation unit. The `/` shape leaves room for a head word
  such as `{plural n: … / …}` (LL(1) after `{`) if i18n wants one; this exploration doesn't
  design it. `measure{if measures != 1: s}` works under S2 and ink, and should be
  discouraged in the writer's guide for the same reason. Option 7 is the most translation-
  friendly and option 6 the most tool-friendly (one choice per line).
- **S2 spacing and glue.** The two compose: in `| foo {x} \`, an empty `{x}` takes the space
  before it and the space before the `\` is kept, so glue still joins with one space.
- **S2 and line trimming.** Unchanged: the line is trimmed after inline forms print, and a
  line that renders empty is dropped with its tags (01:126).
- **Variation rows.** `once` joins `stopping`, `cycle` and `shuffle` as a row word, so 01:134
  can be a row (`once: | …` / `else: | …`). The guide should say that a choice of whole
  lines reads best as a row (01:66, 01:134). The one-row-branches sibling may change row
  groups; `once` follows whatever they become.
- **Reserved words (sibling).** `once` is the 32nd keyword. It is a natural English word,
  but as with every keyword it is reserved in code only; prose like `all at once` (01:126)
  is unaffected. `card rail once` is a syntax error, not a silent card kind, since a card
  plays once by default.
- **Limits (§11.1).** Nesting adds one limit (3 braces deep). Variation sites and choices
  per site stay (4096; 16); a nested form counts as a site.
- **Escapes.** `\/` everywhere (option 2) removes the one escape whose validity depends on
  position. `\{ \} \\` are unchanged.
- **Formatter.** It can normalise ` / ` spacing and flag `/ }`-style empty last choices,
  suggesting `once`.

## Recommendation

**Option 2, slash tidied:** keep `/` and the word heads, and add

1. spacing rule S2, "write it as it reads": an inline form that prints nothing takes one
   space next to it along;
2. `once` for once-only, inline and as a row word;
3. nesting of inline logic up to 3 braces deep, read with an explicit stack;
4. `\/` valid anywhere in text.

Reasons:

- It fixes the two problems writers hit first (spacing, `/ }`) with rules that can be said
  in one sentence each, and the samples get shorter, not longer (02:117, 03:221).
- E's decision 2 still holds: `/` reads the most naturally of the separators tried
  (options 3–6). The options that remove the §2.6 exception (4–7) all pay for it in
  writing comfort, which is this design's first audience.
- Length (problem 3) is accepted: `shuffle` is a word a writer can read without a manual,
  and ink itself spells it out in its long forms. Editors can offer snippets.
- No goals change, and the scanner and parser stay LL(1) at the inline head and
  recursion-free.

Uncertain:

- **Nesting (item 3).** No sample needs it, and goals §5.1 adds features only for a use
  case. It is listed because "a choice can't hold another choice" is a rule writers hit, and
  the explicit stack is cheap. It can be left out without affecting items 1, 2 and 4.
- **`once` as a keyword.** It costs a reserved word; keeping `{stopping: a / b / }` costs
  nothing but stays cryptic.
- **S2's exact wording** ("the space before, else the space after") has been checked on the
  samples and the cases above, not against a corpus of real scripts.

## Proposed changes to cards.md (exact)

Each change replaces the quoted text exactly. Line numbers refer to cards.md at commit
05c6063.

1. §2.3, line 120. Replace

   ```
   - Escapes: `\{`, `\}` and `\\`. Inside the text choices of an inline form (§6.2), `\/` too.
     Any other byte after `\` is an error, except at the end of the token.
   ```

   with

   ```
   - Escapes: `\{`, `\}`, `\\` and `\/`. `\/` is needed only inside the text choices of an
     inline form (§6.2), but prints `/` anywhere. Any other byte after `\` is an error, except
     at the end of the token.
   ```

2. §2.3, line 126. Replace `unquoted text, separated by `/`, in which `{` opens an expression
   again.` with `unquoted text, separated by `/`, in which `{` opens inline logic again (up to
   3 braces deep, §6.2).`

3. §2.5, line 149. Replace `These 31 words are reserved everywhere` with `These 32 words are
   reserved everywhere`, and in the Rows group (line 156) replace
   `` `if` `else` `go` `then` `finish` `stopping` `cycle` `shuffle` `` with
   `` `if` `else` `go` `then` `finish` `stopping` `cycle` `once` `shuffle` ``.

4. §5 table, line 393. Replace ``likewise `cycle` and `shuffle` `` with ``likewise `cycle`,
   `once` and `shuffle` ``.

5. §5.6 table, after the `cycle` row (line 471), add

   ```
   | `once` | the choices in turn, then nothing: ink's once-only `{!}` |
   ```

6. §5.7, line 480. Replace `` `go then finish if stopping cycle shuffle` `` with
   `` `go then finish if stopping cycle once shuffle` ``.

7. §6.2, lines 515–522. Replace the table's last row and the four bullets with

   ```
   | `{stopping: a / b / c}` | as the variation rows of §5.6; likewise `cycle`, `once` and `shuffle` |

   - Text choices are unquoted, and `/` separates them; `\/` prints a slash inside a choice.
   - Each choice is trimmed at both ends. Write the line as it reads with the words in:
     `The church bell rang {if day > 1: again}.` An inline form that prints nothing takes one
     space next to it along (§9.1), so that line prints `The church bell rang.` when `day` is 1.
   - A choice may hold inline logic again, an `{expr}` or another inline form, up to 3 braces
     deep: `{if night: {shuffle: owls / wind} / gulls}`. A `/` belongs to the innermost open
     form. The second scanner keeps an explicit stack of open braces and needs no recursion.
   - `{once: a / b}` shows each choice once, in turn, then nothing: ink's once-only `{!a|b}`.
     An empty choice is allowed and prints nothing.
   - Each inline form is its own site, with its own counter. A form inside a choice counts
     only the times that choice is shown.
   ```

8. §9.1, before `- Lines are trimmed at both ends, as in ink.` (line 692), add

   ```
   - An inline form or `{expr}` that prints nothing takes one space along: the space just
     before it, or if there is none, the space just after it. `rang {if day > 1: again}.`
     prints `rang.`, and `The {if storm: drenched} ferryman` prints `The ferryman`. All other
     spaces print as written.
   ```

9. §11.1 table, after the `Variation sites; choices per site` row (line 766), add

   ```
   | Inline logic depth (braces inside braces) | 3 |
   ```

10. §11.2, lines 775–776. Replace `an inline form inside a text choice` with `inline logic
    more than 3 braces deep`.

11. §12.1, line 828. Replace
    `        | "lacks" | "mod" | "needs" | "no" | "not" | "or" | "routine" | "say" | "shuffle"`
    with
    `        | "lacks" | "mod" | "needs" | "no" | "not" | "once" | "or" | "routine" | "say" | "shuffle"`

12. §12.2, lines 836–847. Replace the grammar block and the sentence after it with

    ```ebnf
    line_text   = { text_byte | escape | inline } [ glue ] .
    escape      = "\{" | "\}" | "\\" | "\/" .
    glue        = "\" .                (* last byte; PROSE, or the PROMPT of a say option *)
    inline      = "{" ( expr | inline_if | inline_vary ) "}" .   (* at most 3 deep *)
    inline_if   = "if" expr ":" choice [ "/" choice ] .
    inline_vary = vary_kind ":" choice { "/" choice } .
    vary_kind   = "stopping" | "cycle" | "once" | "shuffle" .
    choice      = { choice_byte | escape | inline } .   (* ends at "/" or "}"; trimmed *)
    ```

    The head of an inline form (up to its `:`) and every `{expr}` are read with the code
    tokens. The scanner is one loop over the token's bytes with an explicit stack of open
    braces (at most 3); a `/` or `}` in choice text acts on the innermost open form.

13. §12.7, line 916. Replace `` `stopping`/`cycle`/`shuffle` `` with
    `` `stopping`/`cycle`/`once`/`shuffle` ``.

14. §13 table. In the §1.5 row (line 939) replace `and `{` in a choice to code again. Only
    the bytes already read on the line decide` with `` `{` in a choice to code again, and
    `}` back to the enclosing choice, tracked by a stack of at most 3 open braces. Only the
    bytes already read on the line decide``. In the §2.5 row (line 943) and the §5 row
    (line 952) replace `31 keywords` with `32 keywords`. In the §2.6 row (line 944) replace
    `and `/` inside text choices, the one exception §2.6 allows` with `and `/` inside text
    choices, the one exception §2.6 allows; its escape `\/` is valid anywhere`.

15. §14, after item 4, add (once the maintainer confirms):

    ```
    5. **Inline choices tidied.** Choices keep `/` (decision 2). An inline form that prints
       nothing takes one space along (§9.1), so a line is written as it reads; `once` replaces
       the empty last choice; inline logic nests up to 3 braces deep; `\/` is valid anywhere in
       text. See [explorations/round3/inline-choices](explorations/round3/inline-choices/NOTES.md).
    ```

16. §15.5, line 1023. Replace `31 words are reserved` with `32 words are reserved`.

17. §16 table, lines 1067–1068. Replace

    ```
    | Once-only `{!a\|b}` | `{stopping: a / b / }`, an empty last choice |
    | Multiline sequences | Variation rows: `stopping: ROW`, then `else: ROW` lines |
    ```

    with

    ```
    | Once-only `{!a\|b}` | `{once: a / b}` |
    | Multiline sequences | Variation rows: `stopping: ROW` (or `cycle`, `once`, `shuffle`), then `else: ROW` lines |
    ```

18. §17, lines 1193–1202. Replace the text from `**Small variations inside a line**` up to
    and including `` `{coins}` prints a quality. `` (the rest of line 1202 stays) with

    ~~~
    **Small variations inside a line** go in curly braces, with the choices separated by `/`.
    Write the line the way it reads with the words in; if they drop out, the spare space goes
    with them:

    ```
    | The church bell rang {if day > 1: again}.
    | The ferry rocked, {shuffle: lamps swinging / horn sighing / ropes creaking}.
    ```

    `{if ...: a / b}` picks `a` or `b`. `{stopping: a / b / c}` shows them in turn and then keeps
    the last one. `{once: a / b}` shows each once and then nothing. `{cycle: a / b}` goes round
    and round. `{shuffle: a / b}` picks at random. To write a slash inside a choice, type `\/`.
    `{coins}` prints a quality.
    ~~~

## Proposed goals.md changes

**None** for the recommendation. goals §2.6 already names `/` between text choices as its one
exception with the escape `\/`, and §2.7 and §4.6 allow a second scanner with an explicit,
limited stack.

If another option were chosen instead, it would need these (not proposed):

- **Option 3.** §2.6: replace "The one exception is `/` between the text choices of inline
  logic: it is literal everywhere else in prose, and `\/` escapes it." with "The one
  exception is `|` between the text choices of inline logic: it is literal everywhere else in
  prose, and `\|` escapes it." Decided questions, Sigils: replace "plus `/` between the text
  choices of an inline form (`{shuffle: a / b}`)" with "plus `|` between the text choices of
  an inline form (`{shuffle: a | b}`)".
- **Options 4, 5, 6, 7.** §2.6: delete "The one exception is `/` between the text choices of
  inline logic: it is literal everywhere else in prose, and `\/` escapes it." Decided
  questions, Sigils: replace "Inside line tokens only `{`, `}` and `\` are special, plus `/`
  between the text choices of an inline form (`{shuffle: a / b}`). A final `\` on a text line
  is glue." with "Inside line tokens only `{`, `}` and `\` are special. A final `\` on a text
  line is glue."
- **Option 6, additionally.** Decided questions, Sigils: replace "Four line-token sigils, one
  per kind of text: `|` text, `?` option title, `#` tag, `//` comment." with "Five line-token
  sigils, one per kind of text: `|` text, `?` option title, `/` text choice, `#` tag, `//`
  comment."
