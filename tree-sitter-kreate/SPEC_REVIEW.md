# tree-sitter-kreate against the spec

A review of the grammar (`grammar.js`, `src/scanner.c`) and its queries against
[design/spec.md](../design/spec.md), made on 2026-12-06 at commit `edec814`. Two reviews went
into it: one probe set written from the spec rule by rule, and a second review made
separately from the grammar and spec only. Every row was checked by parsing a small input with
`tree-sitter parse` unless it says *reasoned* or *reported*. Probe IDs (L1, A2, …) name the
inputs in [Probes](#probes).

## Resolution

All open points below were settled with the maintainer on 2026-12-06 and fixed under issue
`a499e5f`. The tables keep the state found by the review.

| Point | Decision and fix |
|---|---|
| 1, 2 | The scanner keeps one byte of state, the inline forms open on the current line, and reads `{` and `}` itself: inline logic ends at its line wherever it stands, and a `{` on the next line no longer joins the text above (reverses the plan's "stateless scanner" decision, for the editor only) |
| 3 | Only a text line keeps trailing tags and notes in a branch; a spoken line holds its own |
| 4 | `on @"talk": …` parses |
| 5, 6 | Tabs and control bytes in line tokens and strings, and a bare `\r`, are errors |
| 7 | Glue on a tag or a `do` title and a fourth `also:` row are grammar errors |
| 8 | Line token length is the linker's: long comments parse, as long text does |
| 9 | `indents.scm` indents under `function_declaration` |
| 10 | A title and a spoken line hold their tags and notes |
| 11 | Choice fragments in titles and tags are coloured; fragments are trimmed |
| 12 | `true`/`false` stay a `boolean` node; the README describes it |
| 13 | `//` in inline code is an error, not a comment |
| 14 | An unclosed string becomes `unclosed_string` and stays on its line |
| 15 | No `body` node in `extern_routine` |
| 16, 17 | More scanner assertions; README corrected |
| Q-a | `\` followed only by trailing spaces is glue (spec §2.3.3) |
| Q-b | `{@em}` without `( )` or `:` is a syntax error (spec §6.2.1) |
| Q-c | Tags at the top of a file other than `story.krt` are a linker error (spec §13.2.4.1) |

Status:

- **✓** the grammar does what the spec says;
- **≈** the grammar accepts more than the spec, on purpose; the linker reports it (the
  README lists these);
- **✗** a mismatch: the grammar rejects valid input, accepts invalid input it could reject
  cheaply, or builds a wrong tree.

## Open points

Ordered by how much they matter. The first four give wrong trees or reject valid input; the
next five accept invalid input that the grammar could reject cheaply; the rest are tree shape,
highlighting and housekeeping. Three questions belong to the spec, not the grammar.

### Wrong trees, valid input rejected

1. **A line that starts with `{` joins the text line above** (A2). `| a`⏎`{x} b` parses as one
   `prose` across two lines; no row starts with `{`, so it should be an error. The scanner
   refuses to read text past a line break, but `{` is lexed by tree-sitter's own lexer after
   the newline was skipped as whitespace. Fix: make `{` an external token, emitted only when no
   line break lies between it and the text before it.
2. **Inline logic crosses the line when the line ends inside its head** (L17, A1). An unclosed
   `{` closes at the line end only where `}` could stand. After an operator, inside `( )`, or
   after `if c`, the expression goes on to the next line: `| Hello {name +`⏎`coins + 1`
   swallows the next line into the text line. This is what a writer has on screen halfway
   through typing. The stateless scanner can't know it is inside inline code. Fix options:
   (a) a scanner with one byte of state, the brace depth of the current line, which ends the
   inline form at the line break wherever it stands; it gives up the "stateless" decision (D2
   of the plan) for the editor's sake, not the language's; (b) keep it and correct the README,
   which today claims an unclosed `{` always ends at its line. I recommend (a).
3. **Tags and notes after a branch's effect, use or move join the branch**, and an `also:`
   after them is accepted (A5). `if a: x = 1`⏎`# t`⏎`also: y + 1` puts the tag and the
   `also:` row in the branch. Per §14.5 only a text line or a spoken line takes its tags and
   notes; after an effect, a tag belongs to the next printed line (§5.1.2), and the `also:`
   is then a syntax error. Fix: allow trailing tags and notes only after `prose` and
   `spoken_line` in `_branch_row`.
4. **`on @"talk": a` is rejected** (D1). The event is an IDENT, which includes `@"…"`; the
   grammar takes a plain identifier only. Fix: `field("event", $._name)`.

### Invalid input accepted, cheap to reject

5. **Tabs and control bytes inside line tokens and strings** (L1, L2, L5, L7, L8; §2.1.4,
   §13.2.1). Text, strings, comments and notes all accept them, and a tab right after a sigil
   is skipped as a space. Fix: stop text fragments and comments at a control byte in the
   scanner, and exclude control bytes from the `string` and `note` patterns.
6. **A stray `\r`** (L3, L3b; §2.1.2). `extras` takes `\r` anywhere, and the scanner ends text
   at any `\r`. Fix: `extras` with `\r?\n`, and a `\r` counts as a line end only before
   `\n`.
7. **Glue on a TAG or a `do` title, and more than three `also:` rows**: the README leaves them
   to the linker, but each is a small grammar change: a glue-free text rule for `tag` and for
   the title of a `do` option, and three nested optionals for `also:`.
8. **The 1024-byte token limit is applied two ways**: a longer text line is split into two
   fragments and parses; a longer comment is an error. Pick one: both parse (the linker counts)
   or both fail.
9. **`indents.scm`** (*reasoned*): `(function_table) @indent` starts on the table's first `if`
   line, so Helix gives that line no indent. Capture `(function_declaration)`, as for routines.

### Tree shape, highlighting, housekeeping

10. **A title's tags and notes, and a spoken line's tags, are siblings** of the title and the
    spoken line, not their children (A12). Queries and tools have to look at the next siblings
    to find them. Spec §14.4 puts them in the option header, §14.5 in the spoken line.
11. **Highlighting**: in a title or a tag, only the plain text is captured
    (`@markup.heading`, `@attribute`), not the `choice_fragment`s of its inline forms, so
    `do ? Buy {@plural(n): coin / coins}` colours "Buy" but not "coin". Text fragments also
    include trailing spaces.
12. **`true.y` and `true(1)` are syntax errors** (A9), where the spec makes `true` a path and
    leaves both to name resolution. The README's description of `true`/`false` is also
    imprecise: they are a `boolean` node only where a value stands; `var true = 1` parses with
    an identifier.
13. **`//` inside inline code is read as a comment** (A10): marked as an error, but the
    comment swallows the rest of the line, so the reported error is the wrong one.
14. **An unclosed string's error spills onto the next line** inside rows (*reported* by the
    second review; at top level it stayed on its line, S4).
15. **Node naming**: only `extern_routine` wraps its rows in a `body` node; `item` has no
    fields for its enum and item parts.
16. **TigerStyle**: the scanner averages about 1.2 assertions per function; TigerStyle asks for
    two.
17. **README**: the recovery section overstates point 2, and the `true`/`false` line needs
    point 12's correction.

### Questions for the spec

- **Q-a. Glue followed by trailing spaces** (L18). §2.2.1 drops trailing spaces "except before
  a final glue", which suggests `\` plus spaces is glue; §2.3.2 says any byte after `\` but the
  end of the token is an error. The grammar follows the second reading.
- **Q-b. `{@em}`, a built-in with neither arguments nor `:`** (A6). The grammar rejects it as
  syntax. §14.2's `BUILTIN [ args ] ( ":" choices | expr_tail )` and §13.2.3.7 ("a text form
  without `:`" is a name error) suggest it should parse and fail at name resolution.
- **Q-c. Tags and notes at the top of files other than `story.krt`**: §14.3 allows them only
  in the story file; the grammar accepts them in every file, since a file doesn't know it is
  the root.


## §2 Lexical structure

### §2.1 Source

| Requirement | Status | Evidence |
|---|---|---|
| Files end in `.krt` or `.kreate` | ✓ | `tree-sitter.json` file types |
| UTF-8; a line ends at `\n`, `\r\n` accepted | ✓ | L4 (CRLF throughout) parses |
| A `\r` anywhere else is an error | ✗ | L3: `\| a\rx = 1` parses as text and an effect; L3b: `var x\r= 1` parses. `extras` takes `\r` anywhere, and the scanner ends text at any `\r` |
| Spaces, tabs and newlines only separate tokens | ✓ | `extras` |
| Tabs and control bytes inside line tokens and strings are errors | ✗ | L1 (tab in text), L2 (byte 0x01 in text), L5 (tab in a string), L7 (tab in a comment), L8 (tab in a note) all parse |
| After an invalid token, resume at the next newline; every line starts in code | ✓ | errors.txt: each error stays on its line; `//!` (lexical.txt) |

### §2.2 Line tokens

| Requirement | Status | Evidence |
|---|---|---|
| `\|` PROSE, `?` PROMPT, `#` TAG, `///` NOTE, `//` comment, each to the end of the line | ✓ | lexical.txt, inline.txt |
| Text starts after the sigil and its spaces; trailing spaces dropped except before glue | ✓ | the scanner skips leading spaces; trailing spaces stay in the fragment, which only matters to the compiler |
| `///` exactly three slashes is a NOTE; `//!` is an error; `////`+ is a comment | ✓ | lexical.txt; the scanner refuses `//!` |
| In code, `\|`, `?`, `#` have no other meaning | ✓ | L15 (a sigil inside inline code is an error) |
| A line token may follow code on the same line (`do ? Knock`, `if c: \| …`, `mara: \| …`) | ✓ | rows.txt, cards_options.txt |
| A line token never contains the `\n` | ✗ | a `{` at the start of the next line joins the text line above (A2). Open point 1 |

### §2.3 Text inside line tokens

| Requirement | Status | Evidence |
|---|---|---|
| Only `{`, `}`, `\` are special; `#`, `\|`, `?`, `[`, `]`, `->`, `<-`, `//`, quotes, URLs are literal | ✓ | L19, inline.txt "Special characters are literal in text" |
| A NOTE holds no inline logic | ✓ | `note` is one regex token |
| Escapes `\{` `\}` `\\` `\/` anywhere in text; any other byte after `\` is an error | ✓ | inline.txt "Escapes", "Bad escape" |
| A final `\` on PROSE or a `say` title is glue | ✓ | inline.txt "Glue at the end of a line"; cards_options.txt |
| Glue on a TAG or a `do` title is an error | ≈ | accepted; README lists it |
| `\` followed only by trailing spaces | open | L18 is an error here; spec question Q-a |
| `{@builtin}` with neither arguments nor `:` | open | rejected as syntax (A6); spec question Q-b |
| `{` opens inline logic: `{expr}`, `{if c: …}`, `{@builtin(args): …}`, `{@builtin(args) + 1}` | ✓ | inline.txt, I4 |
| Text choices separated by `/`; `/` literal elsewhere; `\/` escapes it | ✓ | L20, inline.txt |
| Inline logic nests up to 3 braces | ≈ | any depth parses; README lists it |
| Inline logic can't cross the end of its line | ✗ (partly) | an unclosed `{` closes at the line end (`unclosed_inline`) only where `}` could stand; inside `( )`, after an operator or after `if c`, the expression goes on to the next line (L17, A1). Open point 2 |
| In its code parts, `\|`, `?`, `#`, `//` are errors | ✓ | L15, L16; `//` is reported as a comment plus an unclosed form, not as a misplaced `//` (open point 13) |

### §2.4 Code tokens

| Requirement | Status | Evidence |
|---|---|---|
| Identifier `[A-Za-z_][A-Za-z0-9_]*`, ASCII only, never starting with a digit | ✓ | L12 (non-ASCII), L11 (`1e3`) are errors |
| `@"…"` escapes any string as a name | ✓ | lexical.txt; but see the `on` event below |
| Dot name `.x`, `.@"end"` as one token | ✓ | L13 |
| Built-in `@name` | ✓ | lexical.txt |
| Integer `[0-9]+`, decimal `[0-9]+.[0-9]+` (`1.`, `.5` are not numbers) | ✓ | L9, L10 |
| String closed on its line, escapes `\"` `\\` only, no interpolation | ✓ | L6, L6b; except tabs (L5, above) |
| Punctuation set; `!`, `&&`, `\|\|` are not operators | ✓ | expressions.txt `&&` |

### §2.5 Keywords

| Requirement | Status | Evidence |
|---|---|---|
| The 31 keywords are reserved everywhere | ✓ | `reserved` set; `scripts/check_spec.py` compares it with §2.5 and §14.1 |
| Event names are not keywords (`card talk` is legal) | ✓ | L21 |
| `true`/`false` are predeclared names, not keywords; declaring one is a *name* error | ✓ / ✗ | the grammar gives them a `boolean` node where a value stands, and `var true = 1` still parses (S1), leaving the error to the linker as §13.2.3.5 says. But `true.y` and `true(1)` are syntax errors (A9), not name errors. Open point 12 |

### §2.6 Line length

| Requirement | Status | Evidence |
|---|---|---|
| 100 columns for code, none for text lines; 1024-byte token limit | ≈ | layout, not grammar. The scanner stops a text fragment at 1024 bytes and starts another, so a long line parses; a comment longer than 1024 bytes is an error. The two disagree (see improvements) |

## §3 Names (only what parsing touches)

| Requirement | Status | Evidence |
|---|---|---|
| Parsing never depends on declarations; each reference's kind shows in its syntax (§3.3, goals §4.4) | ✓ | paths, calls, built-ins, items, `go`, `with`, `on` and speakers are distinct nodes |
| Paths `a.b.c` step with dot names; items `.x`, `.Enum`, `.Enum.x` | ✓ | E2 (`.a.b.c` is an error) |

## §4 Declarations and §14.3

| Rule | Status | Evidence |
|---|---|---|
| `story = { TAG \| NOTE } { top }` | ✓ / ≈ | tags and notes only before the first declaration (D2); accepted at the top of every file, not only `story.krt` (spec question Q-c) |
| `var IDENT = expr` (`const` was dropped later, spec §4.2) | ✓ | declarations.txt |
| `enum IDENT : item { , item }`, `item = DOT_NAME [ = [-] INT ]` | ✓ | declarations.txt |
| `function` one-line `= value`, or a table ending in `else:` closed by `end function`; `( )` optional and may be empty | ✓ | declarations.txt, D3 |
| A function's value is an expression or a text line with its notes | ✓ | S2 |
| `routine … end routine`, parameters optional, no `ask` inside | ✓ | declarations.txt, D5 |
| `extern routine` header alone, or with rows and `end routine`; `end routine` right after the header is an error | ✓ | declarations.txt, D4 |
| `area NAME [bark] [BUILTIN] { var } { card } end area` | ✓ | declarations.txt, D6 |
| `character NAME PROSE { TAG \| NOTE } [ actor STRING ] { var \| answer } { card } end character` | ✓ | declarations.txt, D7, D8 |
| `actor NAME STRING` (prop) | ✓ | declarations.txt |
| `on IDENT [ ( key ) ] : path { or path }`; key `path [, item] \| item` | ✗ (small) | answers.txt, D9. The event is an IDENT, which includes `@"…"`; the grammar takes only a plain identifier, so `on @"talk": a` is rejected (D1) |

## §4.7–4.8 Cards, options and §14.4

| Rule | Status | Evidence |
|---|---|---|
| `card NAME [once \| again \| side [again]] { NOTE }` | ✓ | cards_options.txt, C1, C2 |
| Card order: `needs` lines, then rows, then options and `with` lines | ≈ | `needs` and rows may mix; README lists it |
| `with path { , path }` among the options; not inside `ask` | ✓ | cards_options.txt, C6 |
| Option: `do`/`say`, [name], [`once`/`again`], [title with its tags and notes], `needs`/`wants`, [refusal], rows | ✓ / ≈ | cards_options.txt, S3, C3; the order of `needs`, `wants`, refusal and rows is not enforced (README); the title's tags and notes are the option's children, not the title's (open point 10) |
| Option name or a fallback's first row, decided by the token after the IDENT (§15, k = 2) | ✓ | C4, C5, cards_options.txt |
| `say` without a title; fallback with `wants`; refusal without `wants` | ≈ | placement errors (§13.2.4.1), left to the linker |
| `ask` holds one or more options and nothing else | ✓ | C6, C7 |

## §5 Rows and §14.5

| Rule | Status | Evidence |
|---|---|---|
| Text runs: PROSE with its TAG and NOTE lines | ✓ | flat siblings; runs are left to the compiler (README) |
| Spoken line `path : [ ( cue ) ] PROSE { TAG \| NOTE }`; a cue can't be a keyword, `(@"bark")` works | ✓ | rows.txt, R8, errors.txt; its tags are siblings, not children (open point 10) |
| Effects `=`, `+ product`, `- product`; `x - a - b` is an error | ✓ | rows.txt, R1 |
| Uses `path(args)`, `@builtin(args)`; a built-in without `( )` is no row | ✓ | rows.txt, R6 |
| Moves `go path [ ( name = expr, … ) ]`, `finish` | ✓ | rows.txt |
| `if` groups with `else if` and `else`; the row may start on the next line | ✓ | rows.txt, R7 |
| A branch holds one row plus `also:` rows; never a conditional, variation or `ask` | ✓ | R2, R3 |
| Only a text or spoken branch row takes its tags and notes | ✗ | after an effect, use or move, tags and notes and a following `also:` still join the branch (A5). Open point 3 |
| At most 3 `also:` rows | ≈ | limit, README |
| Variation rows `@builtin: row { else: row }` | ✓ | rows.txt |
| Row boundaries (§5.9): an expression goes on only with an operator, `(`, a dot name, `and`, `or`, `has`, `lacks` | ✓ | rows.txt (`x = a`⏎`-1` is `x = a - 1`), R4 (`(b)` is a call), R5 (`[c]` is an error) |

## §6 Expressions and §14.6

| Rule | Status | Evidence |
|---|---|---|
| Precedence `or` < `and` < `not` < comparisons < `+ -` < `* /` < prefix `-` < primary | ✓ | expressions.txt |
| Comparisons non-associative (`a < b < c` is an error) | ✓ | expressions.txt |
| `not` binds looser than comparisons; a comparison's operands are sums (`a == not b` is an error) | ✓ | expressions.txt, E1 |
| Primaries: numbers, strings, items, sets, `( )`, paths, calls, built-in calls | ✓ | expressions.txt, E3, E4 |
| Inline forms (§6.2) | ✓ | inline.txt, I1–I5 |

## §7 Built-ins

| Rule | Status | Evidence |
|---|---|---|
| Three classes: values take `( )`, text forms `:`, markers `( )` without `:` | ≈ | the grammar knows the shapes, not the names: `{@times: a}` parses. Which built-in has which class is a name check (§13.2.3.7) |

## §13.2 Lexical and syntax errors

| Error | Status |
|---|---|
| `//!` | ✓ |
| A tab or control byte in a line token or string | ✗ (L1, L2, L5, L7, L8) |
| An unclosed string | ✓ (L6) |
| A bad escape | ✓ |
| Glue on a TAG or a `do` title | ≈ |
| A line sigil inside inline code | ✓ (L15) |
| Inline logic deeper than 3 braces | ≈ |
| A stray `\r` | ✗ (L3, L3b) |
| An unclosed string (stays on its line) | ✓ at top level (S4); spills into the next line inside rows (*reported*, open point 14) |
| Anything §14 rejects | ✓, apart from the rows above marked ✗ and ≈ |

## §15 Lookahead

Every decision in the table holds with no declared conflicts. Three `prec.right` settle the
ones where tree-sitter's LR(1) needs a hint: an `else` after a branch goes on with its group
(rather than starting a refusal), and tags and notes after a branch's row belong to that
branch. The `k = 2` decisions (option name or fallback row, built-in use or variation,
`else if` or `else:`) parse as the table says (C4, C5, rows.txt).

## Queries

| Query | Status | Evidence |
|---|---|---|
| highlights.scm: no predicates, leaf captures, no capture inside another | ✓ | the package test `highlight captures don't overlap`; 79 highlight assertions |
| highlights.scm: titles and tags coloured as a whole | ✗ (cosmetic) | choice fragments inside a title's or tag's inline forms stay uncaptured (open point 11) |
| locals.scm, tags.scm, folds.scm, textobjects.scm | ✓ | compile in Helix 25.07 and in the package test |
| indents.scm | ✗ (*reasoned*) | `(function_table) @indent` starts on the table's first `if` line, so that line gets no indent; the capture should be `(function_declaration)`, as for routines. Not checked in an editor: typing into Helix through a fake terminal didn't deliver keys |

## Probes

| ID | Input (⏎ = newline) | Result |
|---|---|---|
| L1 | `\| a<TAB>b` | parses (should be an error) |
| L2 | `\| a<0x01>b` | parses (should be an error) |
| L3 | `\| a<CR>x = 1` | parses (should be an error) |
| L3b | `var x<CR>= 1` | parses (should be an error) |
| L4 | a file with CRLF line ends | parses |
| L5 | `var x = "a<TAB>b"` | parses (should be an error) |
| L6, L6b | unclosed string; `"a\nb"` | errors |
| L7, L8 | a tab in a comment, in a note | parse (should be errors) |
| L9–L11 | `1.`, `.5`, `1e3` | errors |
| L12 | `var café = 1` | error |
| L13 | `.@"end"` | parses |
| L14 | `\| a } b` | error |
| L15, L16 | `{b \| c}`, `{b // c}` | errors |
| L17 | `\| a {f(x,`⏎` y)}` | parses (should be an error) |
| L18 | `\| a \<spaces>` | error (spec unclear) |
| L19, L20 | URL and `#` in text; `and/or` outside choices | parse |
| L21 | `area talk` / `card happen` | parses |
| S1 | `var true = 1` | parses; a name error for the linker |
| D1 | `on @"talk": a` | error (should parse) |
| D2 | a tag after a declaration | error |
| D3 | `function f()` with a table | parses |
| D4 | `extern routine p(x)` ⏎ `end routine` | error |
| D5 | `ask` in a routine | error |
| D6 | `var` after a card in an area | error |
| D7, D8 | character without name line; two `actor` lines | errors |
| D9 | `on use(board, .lantern): a or b` | parses |
| C1, C2 | `side again`; `again side` | parses; error |
| C3 | `do once x ? t` | error |
| C4, C5 | fallback starting with `mara: \| hi`, with `m.x = 1` | parse |
| C6, C7 | `with` inside `ask`; empty `ask` | errors |
| R1 | `x - a - b` | error |
| R2, R3 | `if a: if b: …`, `if a: ask …` | errors |
| R4, R5 | `x = a`⏎`(b)`; `x = a`⏎`[c]` | call; error |
| R6 | `@seed_random` without `( )` | error |
| R7 | `if c:`⏎`finish` | parses |
| R8 | `mara: (@"bark") \| hi` | parses |
| I1–I3 | `{@em}`, `{x: a / b}`, `{}` | errors |
| I4, I5 | `{@times(x) + 1}`; inline logic in a tag and a title | parse |
| E1–E3 | `a == not b`, `.a.b.c`, `[a, ]` | errors |
| E4 | `a * -b` | parses |
| S2, S3 | notes and tags after a function value, a card header, a title, a refusal | attach as the spec says |
| S4 | `var x = "abc`⏎`var y = 1` | error on line 1 only |
| A1 | `\| Hello {name +`⏎`coins + 1`⏎`\| next` | the next line joins the inline expression (should end at the line) |
| A2 | `\| a`⏎`{x} b` | one `prose` across two lines (should be an error) |
| A5 | `if a: x = 1`⏎`# t`⏎`also: y + 1` | tag and `also:` join the branch (should be an error) |
| A6 | `\| {@em}` | error (spec question Q-b) |
| A9 | `var x = true.y` | syntax error (spec: a name error) |
| A10 | `\| a {x // c}` | comment plus `unclosed_inline` |
| A12 | a title with tags; a spoken line with tags | tags are siblings |
