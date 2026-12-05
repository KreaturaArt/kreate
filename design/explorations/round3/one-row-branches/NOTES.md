# One-row branches

Round 3 exploration of one shortcoming of the card design ([cards.md](../../../cards.md)), from
the trade-offs of [e-cards/SPEC.md](../../e-cards/SPEC.md#trade-offs). Nothing here is decided.
[goals.md](../../../../goals.md) is authoritative; every goals change below is a proposal that
needs the maintainer's yes.

Files in this directory:

| File | Holds |
|---|---|
| `a_status_quo.krt` … `f_pile_branches.krt` | each option applied to the five sites of the brief |
| `02_market_days.krt`, `03_lighthouse_night.krt` | the full samples rewritten with the recommended option B |
| `summary.json` | the summary for the report |

## Problem

A conditional or variation row holds exactly one row per branch (cards.md §5.5, §5.6), and a
text branch is one PROSE line. goals.md §3.6 relies on this: "A one-row group (`if c: row`,
`else: row`) is not a block: each branch holds one row, so it needs no closer." That rule keeps
cards free of blocks: no nesting, no `end if`, a flat list of rows a form editor can draw. It
costs three things, all visible in the samples:

1. **Logic moves away from the card.** A branch of two rows becomes a routine at the top of the
   file. 03's "Look out to sea" option calls `see_drifting()` and `see_ship()`, two routines
   that exist only to hold a line of text and a `learn(...)` each. A reader of the gallery card
   has to scroll 100 lines up to see what happens.
2. **Repeated conditions.** Two rows under one condition repeat it word for word: 02's warm
   weather (`if day mod 2 == 0 and sold_out_once == no:` twice), the spice restock in `tally`
   (`if stall_name has "Spice" and stock < 3:` twice), `check_stock` (`if stock <= 0:` twice),
   03's `light_lamp` (`if lamp == .bright:` twice). A writer who edits one copy and not the
   other gets a silent bug.
3. **Order is forced.** Each `if` row works out its condition again, so a writer must put the
   text before an effect that changes the condition. The restock must print "I bought more
   spices" before `stock = min(stock + 1, 5)`, or the raised stock makes `stock < 3` false and
   the text vanishes. ink wrote it effect first; the card version flips it and needs a comment
   to explain why. The rule is invisible, and breaking it gives no error.

What a fix has to keep:

- **No code feel.** The card design removed blocks inside cards on purpose (cards.md §1 note:
  "Cards hold no programs"). A writer who has never programmed must still read every line of a
  card on its own.
- **The card template and form editors.** A card is header, `needs`, rows, options, `end card`.
  A form editor shows rows as a flat list; groups should stay drawable as one table.
- **goals.md**: line-independent lexing (§1), first token decides a line's kind (§2.4),
  explicit closers for every block (§3.1), separators only inside a block (§3.6), LL(k ≤ 3)
  with no backtracking (§4.1–4.2), no row starting with a token that can continue an
  expression (§4.7), a small language (§5.1).
- **Limits** (TigerStyle): whatever a branch holds, it holds a bounded number of rows.

## Options

Six options, from no change to restructuring. Each is applied to the five sites in its `.krt`
file. Short forms of the deciding tokens: "k" is the number of tokens the parser looks at.

### A. Status quo, with house techniques

**Idea.** Keep one row per branch. Teach two techniques that remove most of the repetition with
what the design already has.

**Syntax** (`a_status_quo.krt`):

```
formula restock_due = stall_name has "Spice" and stock < 3

    if restock_due: | I bought more spices from the wholesaler.
    if restock_due: stock = min(stock + 1, 5)

routine check_stock
    if stock <= 0: go sold_out
end routine
card crate again
    sold_out_once = yes
    ...
```

**Semantics.** Unchanged. A formula without inputs names a shared condition (`warm_day`,
`restock_due`); it is still worked out on every row, so the order rule stays. An effect that
always goes with a move is written at the destination: `sold_out_once = yes` moves into the
`crate` card, since `go sold_out` is the only way there. Branches of more than one row stay
routines (`see_drifting`, `see_ship`).

**Goals fit.** Meets goals.md as written (cards.md §13). LL(2); the group goes on on `else if`
or `else :` (k = 2). §4.7 holds by cards.md §5.7.

**Writer view.** Simple rule ("one line per case"), but the writer has to know the two
techniques and the invisible order rule.

**Pros.**
- No change to the language, the grammar or goals.md.
- The named condition reads better than the expression (`if warm_day:`).
- Moving the effect to the destination is good practice anyway.

**Cons.**
- Fixes problem 2 only in part (the name is still repeated) and problems 1 and 3 not at all.
- A formula per shared condition fills the top of the file with one-use names, which is
  problem 1 again.
- The order rule stays invisible and unchecked.

**Verdict.** Viable as the fallback. Its two techniques are worth keeping as guidance whatever
is chosen.

### B. `also:` lines (recommended)

**Idea.** A branch may hold a few rows, and every row after the first gets its own keyword:
`also:`. The group stays what it is now, a run of lines that each start with their own word
(`if`, `else if`, `else`, `also`), like a run of `|` lines or Zig's `\\` lines (goals §2.1). It
is not a block and needs no closer.

**Syntax** (`b_also_rows.krt`, and the full `02_market_days.krt`, `03_lighthouse_night.krt`):

```
    if stall_name has "Spice" and stock < 3: stock = min(stock + 1, 5)
        also: | I bought more spices from the wholesaler.

        if lamp < .lit: | Only darkness and spray.
        else if known has .ship_signalling: | The ship was drifting toward the rocks.
            also: learn(.ship_drifting)
        else if known has .heard_bell: | There: a ship, riding low. Its bell had carried this far.
            also: learn(.saw_ship)
        else: | Black waves, catching the beam.
```

**Semantics.**
- `also: ROW` adds a row to the branch just above it: the `if`, `else if`, `else` or variation
  choice it follows. A branch holds at most 4 rows (its first row and three `also` lines);
  anything longer is a routine.
- A branch's condition is worked out once, when the group is reached. If the branch is taken,
  all its rows run in order; the condition is not worked out again. So the effect may come
  before the text, as in ink.
- A row of a branch is never a group: `also: if c: …` is an error, as `if a: if b: …` is now.
  An `also` always belongs to the nearest branch above it; nothing dangles.
- Each `also` row is one row: a text row is one PROSE line with its tags, as for the first
  row of a branch (cards.md §5.5). Two guarded text lines are `if c: | one` and
  `also: | two`.
- A move may be the last row of a branch. A row after a move in the same branch is an error
  (unreachable), as in any body (cards.md §5.4).
- Variation choices take `also` the same way. The site's counter goes up once per reach.
- `also` after anything that isn't a branch row (plain text, an effect, an option header) is a
  syntax error: "`also:` adds a row to the `if`, `else` or variation line above it".
- Layout: indentation means nothing to the parser (goals §3.2). The formatter indents `also`
  lines one step under their branch, so the line that belongs and the line that doesn't are
  told apart at a glance, and a wrongly indented row is moved back by the formatter.

**Goals fit.**
- §1 lexing: unchanged; `also` is an identifier-shaped keyword.
- §2.4, §2.5: the line's first token (`also`) decides its kind. `also` is reserved everywhere,
  not only at line start. One new keyword (32).
- §3 nesting: no new block. The group still ends when no `else` or `also` follows, the way it
  ends now. **But** goals §3.6 justifies "needs no closer" by "each branch holds one row", and
  that is no longer true. It needs one sentence changed (see
  [Proposed goals.md changes](#proposed-goalsmd-changes)): the group needs no closer because
  every row in it carries its own keyword, the §2.1 mechanism.
- §4.1–4.2 LL(k): after a branch row, `also` → another row of this branch (k = 1); `else` `if`
  → next branch, `else` `:` → last branch (k = 2); anything else → the group has ended. Still
  LL(2). No backtracking, no modes.
- §4.7 boundary: `also` is a keyword, not an operator, so it can't continue an expression;
  `stock = min(stock + 1, 5)` followed by `also` ends in one place only. It also can't start a
  row of its own, like `else`. The rejected spelling `and:` would break §4.7, since `and`
  continues an expression.
- §5.1 small: one keyword, no sigil, no new row kind (a group gains a line form).

**Writer view.** "Put `if …:` in front of a line. If more lines belong to the same case, start
each with `also:`." Every line still says what it is in its first word, so a card still reads
line by line with no blocks to track. The commonest case, one row, doesn't change at all.

**Pros.**
- Solves all three problems at the sites of the brief: the conditions are written once, the
  branches stay on the card (03 loses `see_drifting` and `see_ship`, 10 lines), and ink's
  effect-first order comes back without a comment explaining why the text must come first.
- No closer to forget and no nesting: the parser stack, the card template and the
  form editor's table of cases stay flat (one more cell per case).
- The smallest change that works: one keyword, one grammar rule, one limit.
- A misplaced line is visible: either it starts with `also` or it isn't in the branch.

**Cons.**
- `also` after `else:` can be misread as "in every case". The word and the formatter's indent
  reduce the risk; diagnostics can't catch it, because both readings are valid scripts.
- A 32nd reserved word.
- Branches stay short on purpose. The fourth `also` is an error, which a writer may find
  arbitrary (the limit's value is a guess; see [Recommendation](#recommendation)).
- Long text in a branch is `also: |` on every line, which is heavier than a plain run.

**Verdict.** Recommended.

### C. A `when` … `end when` block

**Idea.** Keep `if c: row` for one row, and add a real block for more: `when C` opens it,
`else when C` and `else` separate its branches, `end when` closes it.

**Syntax** (`c_when_block.krt`):

```
        when lamp < .lit
            | Only darkness and spray.
        else when known has .ship_signalling
            | The ship was drifting toward the rocks.
            learn(.ship_drifting)
        else
            | Black waves, catching the beam.
        end when
```

**Semantics.** The first branch whose condition holds runs all its rows. Inside a branch,
adjacent text lines form a run (goals §2.2), as outside a group. Rows inside a `when` must not
be groups (no `if`, variation or nested `when`): this keeps nesting one level deep and keeps
`else` unambiguous (an `if` group inside a `when` branch would make `else if` mean two things).

**Goals fit.** Meets goals.md as written: an explicit opener and closer (§3.1), `else` as a
separator at the block's own depth (§3.6), nesting only inside its parent (§3.4). LL: `when`
starts a row (k = 1); `else` `when` vs `else` plus a row start, and `end` `when` vs another
closer (k = 2). §4.7: `when`, `else`, `end` are keywords and can't continue an expression; the
condition ends at the first row start on the next line. One new keyword. It bends nothing in
goals.md, but it breaks the card design's own principle that cards hold no blocks.

**Writer view.** Two ways to say "if", and the writer must know which to pick. When a one-row
branch grows a second row, the whole chain changes from `if … :` lines to a `when` block
(`light_lamp`). The block is the familiar programming shape: indented body, closing line.

**Pros.**
- The cleanest fit with goals.md: a block is a block, with its closer.
- No limit on the rows of a branch beyond the body limit; long branches stay on the card.
- A forgotten `end when` is reported at the next `do` or `end card`, with a clear message.

**Cons.**
- Brings back the code feel the card design removed: nesting inside options, closing lines,
  indentation that carries meaning for the reader.
- Two conditional forms with different rules (one-line branch vs run of text).
- A form editor has to draw nested sections (card, option, case); the host's card table gains
  a level.
- Nothing stops branches from growing into programs, which moves the technical work back into
  the writer's cards.

**Verdict.** Viable. The choice if the maintainer prefers goals §3.6 as it is over a flat card.

Variant rejected: the same block with `if` instead of `when`, told apart from a one-row group
by a missing `:`. Newlines aren't grammar (goals §1.9), so `if c` and `if c:` would differ by
one character, and a writer can't see that.

### D. A bracketed branch: `if c: (` … `)`

**Idea.** Zig's braces in kreate: after the `:` of a branch, `(` opens a list of rows, `)`
closes it. The rest of the group is unchanged.

**Syntax** (`d_bracket_group.krt`):

```
    if day mod 2 == 0 and sold_out_once == no: (
        weather_mood + 0.25
        | It was warm, and people were in a spending mood.
    )
```

**Semantics.** As C: the rows of a bracketed branch run in order; one-row and bracketed
branches mix in one chain (`light_lamp`). No groups inside brackets.

**Goals fit.** An explicit closer (§3.1). LL: no row starts with `(` (cards.md §5.7), so `(`
after a branch's `:` is decided with one token; `)` can't start or continue a row. §4.7 holds.
But `(` in code then means grouping, arguments and a list of rows, against cards.md §13's
"in code, each character has one meaning". And a text line runs to the end of its line, so `)`
always stands alone.

**Writer view.** A lone `)` on a line is the most programming-looking thing a card could hold,
and a missing one is a classic beginner's error.

**Pros.**
- Mechanically the closest to Zig; no new keyword.
- One-row and many-row branches share one chain.

**Cons.**
- Maximum code feel; the brief's reason for the card design.
- A third meaning for `(`.
- The same nesting cost as C for editors and the parser stack.

**Verdict.** Rejected.

### E. Guarded sections, separators like `do`

**Idea.** Split a card's own rows into sections the way options split its end: `when C` starts
a section that runs while C holds, and it ends at the next `when`, `always`, `do`, `say` or
`end card`. No `end when`.

**Syntax** (`e_sections.krt`):

```
    when stall_name has "Spice" and stock < 3
        stock = min(stock + 1, 5)
        | I bought more spices from the wholesaler.
    always
        day + 1
        if day > DAYS: go ending
        go morning
```

**Semantics.** Each section is worked out on its own, in order; there is no `else when`. Rows
after a section need `always`, or they would belong to it. Sections exist only in a card's (or
routine's) own rows; inside an option they would be a second level of separators.

**Goals fit.** LL(1) (`when`, `always`). §4.7 holds. But it bends §3.3: a section is closed by
a later header, which goals.md forbids. §3.6 allows separators "between the branches of a
conditional"; `always` separates nothing of the kind, it resumes the card. Two new keywords.

**Writer view.** Close to a form ("when this, then these lines"), but `always` is a trap: a
forgotten one silently guards the move at the end of the card.

**Pros.**
- No closers, no nesting, and it maps to a form editor's sections.

**Cons.**
- Breaks §3.3; a forgotten `always` changes behaviour without an error.
- Doesn't work inside options, where 03's case is, so `see_drifting` and `see_ship` stay
  routines.
- No chain: `light_lamp` works only because the second test reads the new lamp.

**Verdict.** Rejected.

### F. Bold: the pile is the branch

**Idea.** No new syntax. A card without options is a passage: after it plays, the next
playable card is drawn in the same step (cards.md §8.3). So a branch of several rows is a card
of its own, guarded by `needs`, in the pile between the card before it and the card after it.
Inside an option, a branch is a `then` to a `followup` card written next to its card. The
boldest form drops `if` rows from cards altogether: every condition is a `needs` line, as in
Fallen London.

**Syntax** (`f_pile_branches.krt`):

```
card bell again
    | The church bell {if day > 1: rang again / rang}.
end card

card warm_day again
    needs day mod 2 == 0 and sold_out_once == no
    weather_mood + 0.25
    | It was warm, and people were in a spending mood.
end card

card open_stall again
    go next_customer
end card
```

**Semantics.** As now. A `needs` is checked once, when the card is drawn, so effect-first
works. In 03's option: `else if known has .ship_signalling: then ship_drifts`, with
`card ship_drifts followup` holding the two rows. `then` ends the option, so this works only
for a branch that is the option's last row, and only if a pick starts a new step (otherwise
rule 4 of §8.2 skips `tick` and `gallery` after the follow-up and the story runs out; §8.3
says "a step ends at a pick", which suggests it does, but doesn't say so for this case).
Routines used inside options (`check_stock`, `light_lamp`) can't draw cards and stay as in A.

**Goals fit.** Meets goals.md with no change. No new tokens or decisions.

**Writer view.** Pure card thinking: "a case that needs more than a line is a card". But a
scene splits into several named cards whose order in the pile is now the logic, and an
`else if` chain becomes cards with negated `needs`.

**Pros.**
- The language gets no bigger; the bold variant even makes it smaller (no `if` rows).
- Each branch is a named card: countable, visible on a board, explainable by the debugger.
- Fixes order (problem 3) and repetition (problem 2) where it applies.

**Cons.**
- Three lines of header and closer per branch, plus a name; `tally` would become four cards.
- Doesn't reach routines or the middle of an option, where three of the six sites are.
- Moves logic into the pile order, which is as far from the card as a routine.
- Relies on step semantics that cards.md doesn't pin down.

**Verdict.** Rejected as the fix. Kept as a technique for a big branch that is a scene of its
own.

### Smaller variants considered

- **`and:` as the continuation word.** Reads best, but `and` continues an expression, so
  `weather_mood + 0.25` followed by `and: …` breaks the §4.7 boundary rule.
- **A sigil such as `+` or `&` at the start of a continuation line.** `+` continues an
  expression (§4.7); `&` would be a new special character in code for one use (§5.1).
- **`then:` as the continuation word.** `then` is already a move (`then paid`); two meanings
  for one keyword, decided by the next token, is legal LL(2) but confusing.
- **A frozen named condition in the card** (`given warm = …`, worked out once at the top of the
  card). Fixes problems 2 and 3 but not 1, and brings card-local variables (ink's `temp`) back.

## Interactions

| Concern | A status quo | B `also:` | C `when` block | D brackets | E sections | F pile |
|---|---|---|---|---|---|---|
| Card template | unchanged | unchanged: a group is still a row | a row can be a block | a row can be a block | the rows part gains sections | unchanged; more cards |
| Form editor | flat rows; a group is a table of cases | flat rows; a case cell holds up to 4 rows | nested sections per case | nested sections per case | sections in the rows part | one form per card |
| Variation rows | one row per choice | `also` works the same | needs a `stopping … end stopping` block too, or stays one-row | `stopping: (` works | not covered | not covered |
| Move ending a body | allowed in a branch | allowed as a branch's last row; a row after it is an error | allowed as a block's last row | same as C | a move in a section ends the card | `go`/`then` in their own card |
| Text runs (§5.5) | one line per branch | one line per row; `also: \|` for more | text runs inside a block | text runs inside brackets | text runs inside sections | ordinary runs |
| Routines | hold long branches | used for reuse and branches over 4 rows | for reuse only | for reuse only | for reuse, and options' branches | for reuse and mid-option branches |
| Order rule (problem 3) | stays | gone inside a branch | gone | gone | gone | gone (needs checked once) |
| Parser stack | flat | flat | +1 level | +1 level | flat | flat |
| Lookahead | LL(2) | LL(2) | LL(2) | LL(2) | LL(2) | LL(2) |
| New words | 0 | 1 (`also`) | 1 (`when`) | 0 | 2 (`when`, `always`) | 0 |
| goals.md | as is | §3.6 sentence and one decided-questions bullet | as is | as is | breaks §3.3 | as is |

Other interactions of B:

- **Tags and glue.** A tag after a text row of a branch belongs to that line, as now. Glue is an
  output instruction and works across `also` lines.
- **Table formulas.** `also` is not allowed in a table formula: each line gives one value.
- **Inline forms.** Unchanged: `{if c: a / b}` stays one level deep.
- **Side cards.** Their rows are rows; `also` works there too.
- **Host card table and debugger.** A branch exposes its rows as a list; the debugger can say
  which branch ran.
- **Diagnostics.** A stray `also` gets a message that names the fix. A fifth row gets "a branch
  holds at most 4 rows; move them into a routine".
- **Wrapped conditions.** A long condition may wrap and its first row may sit on the next line
  after the `:` (cards.md §5.5); the formatter puts `also` lines at the same step as that row.

## Recommendation

**B, `also:` lines, with a limit of 4 rows per branch, the formatter indenting `also` lines one
step, and A's two techniques kept as guidance** (name a condition that several groups share with
a formula; write an effect that always comes with a move at the destination).

Reasons:

1. It solves all three problems where they occur. In the samples the four duplicated conditions
   are written once, 03's `see_drifting` and `see_ship` routines go back into the gallery card,
   and the restock and warm-weather lines return to ink's order, without comments explaining an
   invisible rule. 03 shrinks by 10 lines. 02 grows by one: the two comments that explained the
   order workaround go, and one comment explains the new rule at the restock.
2. It keeps what the card design is for. There are still no blocks, no closers and no nesting
   in a card. Every line still starts with the word that says what it is, so the rule a writer
   learns is one sentence, and the common one-row case doesn't change.
3. It is the smallest change: one keyword, one grammar rule, LL(2) as before, the §4.7 boundary
   rule untouched. It copies a Zig mechanism (a run of lines, each with its own prefix, as
   `\\` strings) rather than Zig's braces, which suits a dialogue language.
4. The limit keeps branches small, so long logic still has one home (routines), and the split
   between writer and technical collaborator holds.

C is the alternative if the maintainer won't change goals §3.6. It is sound, but it brings
blocks back into cards.

Uncertain:

- **The limit's value.** 4 rows is a guess: the samples need 2. 3 would keep branches tighter, 8
  would rarely bite. The limit is TigerStyle's, not the grammar's.
- **The word.** `also` is short and reads naturally after `if`, but after `else:` some writers
  may read it as "in every case". A writers' test would settle it; `plus` and `with` are the
  fallbacks considered.
- **The formatter's indent.** The samples show `also` lines indented one step. Flat lines would
  make a group a plain table; indented lines make belonging visible. This is a formatter
  choice, not grammar.

## Proposed changes to cards.md

Exact, in document order. Each replaces the quoted text.

1. **§1, the note under the table.** Replace

   > Cards hold no programs: a condition is one comparison, an effect is a ledger entry
   > (`coins + offer`), and a branch is one row long. Anything longer gets a name and moves into
   > a routine or formula, where a technical collaborator can own it.

   with

   > Cards hold no programs: a condition is one comparison, an effect is a ledger entry
   > (`coins + offer`), and a branch is at most four rows, each on a line that says it belongs
   > (`also:`). Anything longer gets a name and moves into a routine or formula, where a
   > technical collaborator can own it.

2. **§2.5, first sentence.** Replace "These 31 words are reserved everywhere" with "These 32
   words are reserved everywhere". In the table, replace the Rows row
   "`if` `else` `go` `then` `finish` `stopping` `cycle` `shuffle`" with
   "`if` `else` `also` `go` `then` `finish` `stopping` `cycle` `shuffle`".

3. **§5, the rows table.** Replace the Conditional and Variation rows with

   > | Conditional | `if C: BRANCH` { `else if C: BRANCH` } [ `else: BRANCH` ], where a BRANCH is a row and up to three `also: ROW` lines | `if offer >= 8: best_buyer = who` |
   > | Variation | `stopping: BRANCH` { `else: BRANCH` }, likewise `cycle` and `shuffle` | `cycle: \| I said nothing.` |

4. **§5.1, first bullet, last sentence.** Replace "A branch of a conditional or variation row
   is the exception: it holds one PROSE line (§5.5)." with "A row of a conditional or variation
   branch is the exception: it holds one PROSE line, and `also:` adds the next (§5.5)."

5. **§5.4, last bullet.** Replace "a move that isn't the last row of its body is an error unless
   it is inside a conditional or variation row." with "a move that isn't the last row of its
   body is an error unless it is inside a conditional or variation branch, and there it must be
   the branch's last row."

6. **§5.5.** Replace the example and the first bullet

   > - A conditional row holds exactly one row per branch, never another conditional or
   >   variation. A branch that needs more is a routine (03's `see_drifting`).

   with

   ```
       if day == 1: | The first morning of the fair.
       else if day == DAYS: | The last morning.
       else: | Day {day}. The sign swung in the breeze.

       if stall_name has "Spice" and stock < 3: stock = min(stock + 1, 5)
           also: | I bought more spices from the wholesaler.
   ```

   > - A branch is a row, followed by up to three `also: ROW` lines, each adding a row to the
   >   branch above it. A row of a branch is never another conditional or variation. A branch
   >   that needs more than four rows is a routine.
   > - `also` must follow a row of a branch; anywhere else it is an error. Every line of a
   >   group starts with its own word (`if`, `else`, `also`), so the group is not a block and
   >   has no closer (goals §3.6). The formatter indents `also` lines one step under their
   >   branch.

   In the second bullet, replace "A text branch is **one** PROSE line, with the TAG lines after
   it. The next PROSE line is a row of its own and always runs:" with "A text row of a branch is
   **one** PROSE line, with the TAG lines after it. The next PROSE line is a row of its own and
   always runs, unless it follows `also:`:".

   Replace the bullets

   > - The conditions are worked out when the row is reached, in order; only the first branch
   >   whose condition holds runs.
   > - Two separate `if` rows are separate: `if c: | text` then `if c: effect` works out `c`
   >   twice. A writer puts the text before an effect that changes `c` (02's warm weather).

   with

   > - The conditions are worked out when the group is reached, in order; only the first branch
   >   whose condition holds runs, and then all its rows run in order. The condition is not
   >   worked out again for its `also` rows, so an effect may change what the condition reads
   >   (02's spice restock).
   > - Two separate `if` rows are separate: `if c: | text` then `if c: effect` works out `c`
   >   twice. Write `if c: effect` then `also: | text` instead.

7. **§5.6, last paragraph.** Replace "A variation row holds one row per choice, as a conditional
   does, and a text choice is one PROSE line with its tags." with "A choice of a variation row
   is a branch, as in a conditional: a row and up to three `also: ROW` lines, each text row one
   PROSE line with its tags. The counter goes up once each time the group is reached."

8. **§5.7.** Replace "`else` continues a group; it can't start a row of its own." with "`else`
   and `also` continue a group; neither can start a row of its own, and neither can continue an
   expression."

9. **§11.1.** Add the row "| Rows per branch | 4 |" after "Rows per card, option or routine".

10. **§11.2, Placement.** Add the bullets "an `also` line that doesn't follow a row of a
    branch;" and "a row after a move in the same branch;" (the second next to "a row after a
    move in the same body").

11. **§12.5.** Replace

    ```ebnf
    branch     = PROSE { TAG } | TAG | change | move . (* one text line, never a run *)
    ...
    if_group   = "if" expr ":" branch { "else" "if" expr ":" branch } [ "else" ":" branch ] .
    vary_group = vary_kind ":" branch { "else" ":" branch } .
    ```

    with

    ```ebnf
    branch     = branch_row { "also" ":" branch_row } .   (* at most 4 rows (§11.1) *)
    branch_row = PROSE { TAG } | TAG | change | move .     (* one text line, never a run *)
    ...
    if_group   = "if" expr ":" branch { "else" "if" expr ":" branch } [ "else" ":" branch ] .
    vary_group = vary_kind ":" branch { "else" ":" branch } .
    ```

    and in §12.1 add `"also"` to KEYWORD, after `"again"`.

12. **§12.7.** Add the row "| Branch goes on | `also` or not | 1 |" before "`if` group goes on".

13. **§13.** Replace the §2.5 cell's "31 keywords" and the §5 cell's "31 keywords" with "32
    keywords". Replace the §3.6 row's cell with "`do`/`say` inside a card and `else` inside a
    row group are separators at their block's own depth; a row group is not a block, since
    every row in it follows its own keyword (`if`, `else`, `also`)".

14. **§14.** Add a decision (when confirmed): "5. **Branches of a few rows (goals §3.6).** A
    branch holds up to four rows, each after the first on an `also:` line. The alternatives were
    a `when` … `end when` block, a bracketed branch and guarded sections; `also` keeps cards
    free of blocks. See
    [round3/one-row-branches](explorations/round3/one-row-branches/NOTES.md)."

15. **§15.5.** Replace "31 words are reserved" with "32 words are reserved".

16. **§16.** Replace the row "| if, else-if, switch | `if C: ROW` / `else if C: ROW` /
    `else: ROW`; a longer branch is a routine |" with "| if, else-if, switch | `if C: ROW` /
    `else if C: ROW` / `else: ROW`, with `also: ROW` for a branch's next rows; a branch of more
    than four rows is a routine |".

17. **§17, after the paragraph "Lines that depend on something" and its example.** Add

    > If more than one line belongs to the same case, start each of the others with `also:`.
    > They run only when that case does:
    >
    > ```
    >     if stall_name has "Spice" and stock < 3: stock = min(stock + 1, 5)
    >         also: | I bought more spices from the wholesaler.
    > ```
    >
    > A case holds at most four lines. Anything longer gets a name of its own, a `routine`.

18. **Samples.** 02 and 03 change as in `02_market_days.krt` and `03_lighthouse_night.krt`
    here: `check_stock`, the warm weather, the restock, `light_lamp` and the gallery's look
    option use `also`, and `see_drifting` and `see_ship` are removed.

## Proposed goals.md changes

Two sentences. Both are proposals; goals.md must not change without the maintainer's yes.

1. **§3.6, last sentence.** Replace

   > A one-row group (`if c: row`, `else: row`) is not a block: each branch holds one row, so it
   > needs no closer.

   with

   > A row group (`if c: row`, `also: row`, `else: row`) is not a block: each row in it follows
   > a keyword of its own, as each line of a run carries its own prefix (§2.1), so it needs no
   > closer.

   Why: the current sentence justifies "no closer" by "one row per branch". With `also`, a branch
   holds several rows, so the justification must be the one that still holds: every row is
   marked by its own keyword, the mechanism of §2.1.

2. **Decided questions, Sigils, second bullet, last sentence.** Replace

   > Inside a card, conditionals and variations are one-row groups (`if c: row`, `else: row`),
   > not blocks.

   with

   > Inside a card, conditionals and variations are row groups, not blocks: each row follows its
   > own keyword (`if c: row`, `also: row`, `else: row`).

   Why: it records the same decision as change 1.

If option C were chosen instead, goals.md would need no change.
