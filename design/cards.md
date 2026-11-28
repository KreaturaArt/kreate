# kreate: the card design

**Status:** chosen direction, 2026-11-28. It is direction E ("Cards") of the second round of
syntax explorations (see [explorations/](explorations/README.md)), spelled out here as the
reference design. It replaces the storylet design (direction C,
[c-storylets/DESIGN.md](explorations/c-storylets/DESIGN.md)), which E refines for writers who
have never programmed. [goals.md](../goals.md) is authoritative: where the two disagree,
goals.md wins and this document is wrong. The decisions that touched goals.md are listed under
[Decisions](#14-decisions), and what is still open under [Open questions](#15-open-questions).

Normative wording: **must** and **error** are requirements on scripts and implementations.
**Note** marks a rationale or a consequence.

## Contents

1. [Core idea](#1-core-idea)
2. [Lexical structure](#2-lexical-structure)
3. [Files, scopes and names](#3-files-scopes-and-names)
4. [Declarations](#4-declarations)
5. [Rows](#5-rows)
6. [Expressions and values](#6-expressions-and-values)
7. [Built-ins](#7-built-ins)
8. [Runtime model](#8-runtime-model)
9. [Output](#9-output)
10. [Host interface](#10-host-interface)
11. [Limits and errors](#11-limits-and-errors)
12. [Grammar](#12-grammar)
13. [Conformance with goals.md](#13-conformance-with-goalsmd)
14. [Decisions](#14-decisions)
15. [Open questions](#15-open-questions)
16. [From ink](#16-from-ink)
17. [Writer's guide](#17-writers-guide)

---

## 1. Core idea

A story is a set of **areas**, and each area is a **pile of cards**. State is a sheet of
**qualities**. The story shows the top card of the current area's pile that may be played.
There are no diverts, knots, labels, weave depths, threads or tunnels, and nothing tracks a
reading position inside a card.

- A **quality** is a named value the story remembers: `coins = 20`. Every card and every named
  option is also a quality: its name, read as a value, is how often it has played.
- An **area** is a place. It may have its own qualities, which start again on every visit.
- A **card** has the same few parts in the same order: a header with its name and how often it
  plays, `needs` lines, rows (text, tags, effects, moves), options, and `end card`.
- An **option** is something the reader can choose. `do` options show their title in the menu
  only; `say` options also print it when picked.
- A **formula** is a value worked out from the qualities, like a spreadsheet cell. A
  **routine** is a named list of rows, used in many places. Both live outside the areas.

A card plays once unless it says `again`, so a linear scene is its cards in reading order.
Three rows move the story, and each ends the card or option at once: `go pier` changes the
area, `then paid` names the card to show next, `finish` ends the story.

ink's flow constructs come back as uses of these mechanisms:

| ink | kreate |
|---|---|
| Linear diverts between stitches | The pile: the next card that may be played comes up |
| Divert between knots `-> x` | `go x`: change the current area |
| Nested weave, divert to a label | `then x`: a `followup` card holds the inner options |
| Thread `<- x` | `side` cards: their text and options join the shown card |
| Tunnel `-> t ->`, override `->-> x` | A routine; its moves end the caller too |
| Function returning a value | A formula |

Note: a card is the unit of everything. An editor can show it as a form, a board can show an
area's pile, and a debugger can say for every card why it was or wasn't playable. Cards hold no
programs: a condition is one comparison, an effect is a ledger entry (`coins + offer`), and a
branch is one row long. Anything longer gets a name and moves into a routine or formula, where
a technical collaborator can own it.

---

## 2. Lexical structure

The tokenizer follows Zig's model ([goals §1](../goals.md#1-line-independent-modal-lexing)):
every line can be tokenized on its own.

### 2.1 Source

- A source file ends in `.kreate` or the short form `.krt` (goals §1.7). Both mean the same
  language; tools must accept both. The exploration samples predate this and end in `.kr`.
- Source is UTF-8. A line ends at `\n`; `\r\n` is accepted, and a `\r` anywhere else is an
  error.
- Between tokens, spaces, tabs and newlines only separate tokens. They are not part of the
  grammar.
- Inside line tokens and strings, tabs and other control bytes are errors.
- After an invalid token, the tokenizer resumes at the next newline. Every line starts in code
  mode.

### 2.2 Line tokens

A line token runs from its sigil to the end of its line. It never contains the `\n`.

| Sigil | Token | Holds |
|---|---|---|
| `\|` | PROSE | one output line, with inline logic |
| `?` | PROMPT | an option's title, with inline logic |
| `#` | TAG | one tag, with inline logic |
| `//` | comment | ignored; the tokenizer skips it, so the parser never sees it |

- A line token's text starts after the sigil and the spaces that follow it. Trailing spaces
  are dropped, except before a final glue `\`.
- `///` (exactly three slashes) and `//!` are errors, reserved for later use (goals §2,
  Comments). `////` and longer runs are plain comments.
- In code, `|`, `?` and `#` have no other meaning.
- A line token may follow code on the same line: a PROMPT ends an option header
  (`do ? Knock`), and a PROSE ends a guarded row (`if day == 1: | The first morning.`). The
  formatter keeps these on one line.

### 2.3 Text inside line tokens

The tokenizer only finds where a PROSE, PROMPT or TAG token starts and ends. A second scanner
then reads the token's bytes, as Zig decodes string escapes after tokenizing.

- Only `{`, `}` and `\` are special. Everything else is literal, including `#`, `|`, `?`, `[`,
  `]`, `->`, `<-`, `/`, `//`, quotes and URLs.
- Escapes: `\{`, `\}` and `\\`. Inside the text choices of an inline form (§6.2), `\/` too.
  Any other byte after `\` is an error, except at the end of the token.
- A `\` as the last byte of a PROSE token, or of the PROMPT of a `say` option, is **glue**
  (§9.2). Glue at the end of a TAG or of a `do` option's PROMPT is an error.
- `{` opens inline logic. Its head (an expression, or `if` and a condition, or a variation
  word, up to the `:`) is code (§2.4). After the `:` of an inline form come **text choices**:
  unquoted text, separated by `/`, in which `{` opens an expression again. Inline logic can't
  cross the end of the line. Inside its code parts, `|`, `?`, `#` and `//` are errors.

Note: `/` inside text choices is the one character whose meaning depends on where it stands in
a line token. It is literal everywhere else in text. goals §2.6 allows this one exception.

### 2.4 Code tokens

| Token | Form |
|---|---|
| Identifier | `[A-Za-z_][A-Za-z0-9_]*`, or `@"..."` for any string, keywords included |
| Integer | `[0-9]+` |
| Decimal | `[0-9]+ "." [0-9]+` |
| String | `"..."` closed on the same line; escapes `\"` and `\\`; no interpolation |
| Punctuation | `( ) [ ] , . : = == != < <= > >= + - * /` |

- An identifier never starts with a digit, so `1e3` is never a name.
- Strings exist for code: comparisons, joining text in formulas, starting values. Text lines
  never need quotes, and neither do inline choices.
- `!` on its own is not a token. `&&`, `||` and `!` are not operators.

### 2.5 Keywords

These 31 words are reserved everywhere, not only at line start. Use `@"word"` to name
something with one of them.

| Group | Words |
|---|---|
| Structure | `area` `card` `end` `do` `say` `needs` `formula` `routine` `host` `fixed` `kind` |
| How often a card plays | `again` `arrival` `followup` `side` |
| Rows | `if` `else` `go` `then` `finish` `stopping` `cycle` `shuffle` |
| Conditions and values | `and` `or` `not` `has` `lacks` `mod` `yes` `no` |

Built-in names (§7) and the member `ago` are not keywords. They live in an outer scope and
can't be redeclared.

---

## 3. Files, scopes and names

### 3.1 The declaration tree

A file is a tree of declarations. The file is the root; areas, formulas and routines are its
children; an area's cards are its children, and a card's options are the card's children.

| Scope | Holds |
|---|---|
| Outer | built-ins (§7) |
| File | qualities, fixed values, formulas, routines, areas |
| Items | kinds and their items (§3.4), a namespace of its own |
| Area | the area's qualities, its cards, and every named option of its cards |
| Formula, routine | its parameters |

- A name is unique within its scope. Shadowing a visible name is an error: an area quality
  can't be called like a global, and a parameter can't be called like a quality.
- Cards and named options share their area's scope, so two cards of one area can't both have
  an option called `look`.
- Where a declaration is written decides its scope (goals §3.5): an area's qualities belong to
  the area.

### 3.2 References

Each kind of reference has its own form, so parsing never needs declarations (goals §4.4).

| Form | Means | Example |
|---|---|---|
| `name`, `a.b` | a value: a quality, a fixed value, a formula without inputs, or the count of a card or option | `coins`, `customer.who`, `pier.gulls` |
| `x.ago` | picks since card or option `x` last played | `look.ago`, `customer.greet.ago` |
| `f(…)` | a call: a formula with inputs, a routine, or a built-in | `price_of(spice)`, `learn(.heard_bell)` |
| `go A` | an area | `go pier` |
| `then C` | a card of the current area | `then paid` |
| `.x`, `.Kind`, `.Kind.x` | an item, every item of a kind, a qualified item | `.kitchen`, `.Room`, `.Tide.low` |

### 3.3 Lookup

- A bare name is looked up from the inside out: parameters, then the enclosing area, then the
  file, then the outer scope. Lookup is lexical. A routine is written at file scope, so it sees
  globals and its parameters, never the area it is used from.
- A path `a.b` starts at a name visible from here and steps into its scope: `customer.who` is
  the quality `who` of the area `customer`. `x.ago` steps into a card or option.
- A reference whose form doesn't match the declaration's kind is an error: `go coins`,
  `then pier`, `price_of` without `(…)`, `profit()` for a formula without inputs.

### 3.4 Kinds and items

- `kind Room: kitchen, stairs` declares a kind and its items. Kinds and items share one
  namespace, separate from every other name, so the card `kitchen` and the item `.kitchen`
  never collide.
- A bare `.x` must name exactly one item or kind. An item name used by two kinds must be
  written `.Kind.x`.

---

## 4. Declarations

### 4.1 Qualities and fixed values

```
coins = START_COINS
stall_name = "Wren's Spice Stall"
fixed DAYS = 3
```

- `name = expr` at file scope declares a global quality with its starting value. Starting
  values are worked out in written order, at start.
- `fixed NAME = expr` declares a value that never changes. It must be computable at start,
  from literals and other fixed values. Assigning to it is an error.
- A quality keeps the type of its starting value (§6.3).

Note: `coins = 20` at file scope declares, and the same line inside a card is an effect. The
grammar position decides, not a mode (§15.1).

### 4.2 Kinds

```
kind Lamp: dark, lit, bright
kind Tide: low = 1, rising = 2, high = 3, falling = 4
```

- Items without a value are numbered 1, 2, 3 … in written order, as in ink. A written value
  may be negative.
- Duplicate values in one kind are an error. A kind has at most 64 items.
- A kind is not a quality. `lamp = .dark` declares the quality separately.

### 4.3 Formulas

```
formula price_of(spice) = base_price(spice) + day + int(weather_mood * 2)

formula coin_text(n)
    if n == 0: "no coins"
    else if n == 1: "one coin"
    else: n + " coins"
end formula
```

- A **one-line formula** is `formula name [params] = expr`.
- A **table formula** is a list of `if C: VALUE` / `else if C: VALUE` lines that must end in
  `else: VALUE`, closed by `end formula`. Its value is the first line whose condition holds.
- A formula changes nothing and prints nothing. Using a routine inside a formula is an error.
- A formula declared without `( … )` has no inputs and is read like a quality (`profit`),
  worked out each time it is read. One declared with `( … )` is called with `( … )`.
- Formulas may call themselves (`triangle`), up to the depth limit (§11.1).

### 4.4 Routines

```
routine weigh(measures)
    | I weighed out {measures} {if measures == 1: measure / measures} on the brass scale.
end routine

host routine play_sound(name)
end routine
```

- A routine is a named list of rows (§5), closed by `end routine`. It is always used with
  `( … )`, as a row: `weigh(2)`, `check_stock()`. Its parentheses may be left out where it is
  declared, when it has no parameters.
- Its rows run as if they were written where it is used. A move row in it ends the routine
  **and** the card or option that used it (ink's `->-> sold_out`).
- Routines may use other routines, up to a depth of 8, but never themselves, directly or
  through others.
- Parameters are values: assigning to one is an error.
- A **host routine** is bound by the game (§10). Its rows are the fallback, run when the host
  doesn't bind it. A bound host routine receives its arguments and returns nothing.

### 4.5 Areas

```
area customer(who = "", budget = 0, spice = PEPPER, offer = price_of(PEPPER))
    ...cards...
end area

area next_customer shuffle
    ...cards...
end area
```

- An area holds cards, in pile order, and nothing else. It closes with `end area`.
- `( name = expr, … )` declares the area's qualities with their starting values. They exist all
  the time; every visit resets them (§8.4).
- `shuffle` makes a **shuffled area**: drawing takes a random playable card instead of the top
  one (§8.2).
- The story starts in the first area written.

### 4.6 Cards

```
card booth again
    needs here == .harbour
    | A clerk sat behind the glass{if booth > 1: , still}.
    do ? Knock on the glass
        ...
end card
```

A card has this shape, in this order. Every part but the first and the last line may be left
out.

| Part | Form |
|---|---|
| Header | `card NAME [KIND]` |
| Requirements | `needs CONDITION`, one per line; all must hold |
| Rows | text, tags, effects, uses, moves, conditional and variation rows (§5) |
| Options | `do` or `say` options (§4.7) |
| Closer | `end card` |

The card kind says how often it plays:

| Kind | Plays |
|---|---|
| none | once; then it is used up for good |
| `again` | every time it is drawn |
| `arrival` | once per visit to its area |
| `followup` | only when a `then` names it; never drawn |
| `side` | never drawn; joins every card with options while its `needs` hold (§8.3) |

- A `followup` card must not have `needs`: a `then` doesn't check them.
- A card's name, read as a value, is its count (§6.5).

### 4.7 Options

```
    do wander ? Walk along the pier first
        go pier

    say ? 'The gulls seem restless.'
        needs harbour.wander > 0
        | 'They always are,' she said, 'before the last boat.'

    do again ? Listen to the sea
        needs look < 4
        | {stopping: The water slapped the pilings. / Slap. Slap. / The rhythm never changed.}

    do
        | There was nothing more to see out here.
        go harbour
```

An option is `do` or `say`, then an optional name, an optional `again`, a title (a PROMPT and
the TAG lines after it), its `needs` lines and its rows.

- `do`: the title shows in the menu only.
- `say`: the title shows in the menu and is printed when picked, as the reader's line. A final
  `\` on the title glues it to the next text. A `say` without a title is an error.
- An option can be picked once. `again` makes it stay.
- A name (`do wander ?`) makes the option a quality of its area: `harbour.wander` is how often
  it was picked.
- A `do` option without a title is a **fallback**: never offered, taken by itself when nothing
  titled is left (§8.3).
- Each `do` or `say` ends the previous option, and `end card` closes the last one. Option
  headers are separators like `else` (goals §3.6).

---

## 5. Rows

Rows are the only thing in the body of a card, an option or a routine. They run top to bottom.

| Row | Form | Example |
|---|---|---|
| Text | a run of PROSE lines, each with the TAGs after it | `\| {who} paid and left.` |
| Tag | a TAG not after text | `# scene: morning` |
| Effect | `path = expr`, `path + expr`, `path - expr` | `coins + offer` |
| Use | `path(args)`: a routine or built-in routine | `weigh(2)` |
| Move | `go AREA[(name = expr, …)]`, `then CARD`, `finish` | `go customer(who = "Pip")` |
| Conditional | `if C: ROW` { `else if C: ROW` } [ `else: ROW` ] | `if offer >= 8: best_buyer = who` |
| Variation | `stopping: ROW` { `else: ROW` }, likewise `cycle` and `shuffle` | `cycle: \| I said nothing.` |

### 5.1 Text and tags

- Each PROSE line prints one output line (§9.1). Adjacent PROSE lines form one text row
  (goals §2.2); a blank line or comment between them doesn't end it. A branch of a conditional
  or variation row is the exception: it holds one PROSE line (§5.5).
- A TAG after a PROSE line belongs to that line. A TAG after a title belongs to the option. A
  TAG anywhere else belongs to the next printed line. The `#` lines at the top of the file are
  the story's tags.
- One tag per line: ink's `# a # b` becomes two lines.

### 5.2 Effects

- `x = v` sets the quality `x`. `x + v` and `x - v` mean `x = x + v` and `x = x - v`, with the
  operators of §6.4 (a number, a text, or a set of items: `carrying + .oil_can`).
- The target must be a quality: global, of the current area, or of another area by path.
  Assigning to a fixed value, a parameter, a formula or a count is an error.
- The new value must have the quality's type (§6.3).

### 5.3 Uses

`name(args)` as a row runs a routine or a built-in routine (`seed_random`). Using a formula
as a row is an error: it would change nothing.

### 5.4 Moves

- `go A` makes `A` the current area and starts a new visit there (§8.4). Settings in
  parentheses name `A`'s qualities and set them after the reset: `go customer(who = "Pip",
  budget = 4)`. Their values are worked out before the move.
- `then C` shows card `C` of the current area next, without checking its `needs`. `C` must not
  be a `side` card.
- `finish` ends the story.
- A move ends the card, the option and every routine that is running. Rows after it in the
  same body are unreachable; a move that isn't the last row of its body is an error unless it
  is inside a conditional or variation row.

### 5.5 Conditional rows

```
    if day == 1: | The first morning of the fair.
    else if day == DAYS: | The last morning.
    else: | Day {day}. The sign swung in the breeze.
```

- A conditional row holds exactly one row per branch, never another conditional or variation.
  A branch that needs more is a routine (03's `see_drifting`).
- A text branch is **one** PROSE line, with the TAG lines after it. The next PROSE line is a row
  of its own and always runs:

  ```
      if booth > 1: | The clerk didn't look up.
      | The booth smelled of ink and wet coats.
  ```

  Note: goals §2.2 joins adjacent text lines into one run. Without this rule the second line
  above would be guarded too, which nothing in the layout shows.
- The conditions are worked out when the row is reached, in order; only the first branch whose
  condition holds runs.
- Two separate `if` rows are separate: `if c: | text` then `if c: effect` works out `c` twice.
  A writer puts the text before an effect that changes `c` (02's warm weather).
- Newlines are not grammar, so a long condition may wrap, and the row may start on the next
  line after the `:`.

### 5.6 Variation rows

```
    stopping: | The square was still empty.
    else: | A few early stalls were already open.
    else: | The square was full before I had even unpacked.
```

Each `else:` adds the next choice. The site keeps a counter that goes up each time the row is
reached.

| Word | Shows |
|---|---|
| `stopping` | the choices in turn, then the last one forever |
| `cycle` | the choices in turn, round and round |
| `shuffle` | a random choice; every choice once per round, in a new random order each round, as ink's `{~}` |

A variation row holds one row per choice, as a conditional does, and a text choice is one
PROSE line with its tags.

### 5.7 Row boundaries

No terminator ends a row (goals §4.7). Rows start with PROSE, TAG, an identifier, or one of
`go then finish if stopping cycle shuffle`. Expressions continue only with an operator, `(`,
`.`, `and`, `or`, `mod`, `has` or `lacks`. No row starts with `-`, `(`, `.` or `[`, so
`coins + offer` followed by `stock - 1` splits in one place only. `else` continues a group; it
can't start a row of its own.

---

## 6. Expressions and values

### 6.1 Precedence

From loosest to tightest. All binary operators are left-associative.

| Level | Operators |
|---|---|
| 1 | `or` |
| 2 | `and` |
| 3 | `not` (prefix) |
| 4 | `==` `!=` `<` `<=` `>` `>=` `has` `lacks` (non-associative: `a < b < c` is an error) |
| 5 | `+` `-` |
| 6 | `*` `/` `mod` |
| 7 | `-` (prefix) |
| 8 | primary: literal, item, set, `(expr)`, `path`, `path(args)` |

Note: `not` binds looser than comparisons, as in Python, so `not x == y` means
`not (x == y)`.

### 6.2 Inline logic

Inside `{ }` in a line token:

| Form | Prints |
|---|---|
| `{expr}` | the value of `expr` (§9.4) |
| `{if c: a / b}` | text `a` if `c` holds, else `b`; with no `/ b`, nothing |
| `{stopping: a / b / c}` | as the variation rows of §5.6; likewise `cycle` and `shuffle` |

- Text choices are unquoted. Each is trimmed at both ends, so the spaces it needs go inside it:
  `{if day > 1: rang again / rang}`.
- A choice may hold `{expr}`, but not another inline `if` or variation, so the second scanner
  nests one level and needs no recursion.
- An empty last choice prints nothing: `{stopping: a / b / }` is ink's once-only `{!a|b}`.
- Each inline form is its own site, with its own counter.

### 6.3 Types

Values are dynamically typed at run time. Each quality keeps its starting value's type.

| Type | Values |
|---|---|
| whole number | 32-bit signed integers, as in ink |
| decimal | 32-bit floats, as in ink |
| `yes`/`no` | the two truth values |
| text | immutable text |
| item set | a set of items, possibly of several kinds. `.x` is a one-item set, `.Kind` the set of every item of a kind, `[]` the empty set |

The universe of a set operation is always written where it is used (`.Clue - known`,
`item(.Tide, n)`), never taken from a value.

### 6.4 Operators

| Operator | Operands | Result |
|---|---|---|
| `+ - * /` | whole, whole | whole; `/` truncates toward zero, as in ink |
| `+ - * /` | numbers, at least one decimal | decimal |
| `mod` | whole, whole | whole, with the sign of the left operand |
| `+` | text with anything | text; the other side converts to text (§9.4) |
| `+` | set, set | union |
| `-` | set, set | difference |
| `+` `-` | set, whole | each item moved by n values within its kind; items with no such neighbour are dropped (`lamp + 1`) |
| `== !=` | same types; numbers compare numerically | yes/no |
| `< <= > >=` | numbers; or sets, as in ink (below) | yes/no |
| `has` | set, set | yes if the left set holds every item of the right |
| `has` | text, text | yes if the left contains the right |
| `lacks` | as `has` | `not (a has b)` |
| `and or not` | yes/no | yes/no; `and` and `or` short-circuit |
| `-` (prefix) | number | negation |

Sets compare by item values, as ink's lists: `a < b` when every item of `a` is below every item
of `b`; `a <= b` when `highest(a) <= highest(b)` and `lowest(a) <= lowest(b)`; `>` and `>=`
mirror them. A comparison with an empty set is `no`.

Errors: any other combination of types, division by zero, and a condition or operand of `and`,
`or` or `not` that isn't yes/no. There is no truthiness: write `pier.gulls > 0` and
`known != []`.

### 6.5 Counts and `ago`

- A card's or option's name, read as a value, is its **count**: how many times it has played,
  including the play in progress, as ink's read counts. `booth > 1` inside the booth card means
  "the second time or later".
- `x.ago` is the number of picks since `x` last played: 0 while it plays and until the next
  pick, -1 if it never played.
- To measure how long something has been going on, read the `ago` of what started it: 02's
  patience line reads `greet.ago`, the arrival card of the current customer.
- Counts and `ago` are read-only.

---

## 7. Built-ins

Formulas:

| Name | Result |
|---|---|
| `turns()` | the number of picks so far |
| `choice_count()` | the number of options collected before the current one (§8.3) |
| `random(lo, hi)` | a uniform whole number in `lo..hi`, inclusive |
| `min(a, b)`, `max(a, b)` | the smaller or larger number |
| `int(x)` | decimal to whole, truncating |
| `floor(x)` | decimal rounded down, as a decimal |
| `float(x)` | whole to decimal |
| `count(s)` | the number of items in `s` |
| `lowest(s)`, `highest(s)` | the item of `s` with the lowest or highest value, as a one-item set (`[]` if `s` is empty) |
| `range(s, lo, hi)` | the items of `s` whose values lie between `lo` and `hi`, inclusive; `lo` and `hi` are whole numbers or one-item sets |
| `random_item(s)` | a uniformly chosen one-item subset of `s` (`[]` if `s` is empty) |
| `value(x)` | the value of a one-item set; an error otherwise |
| `item(.Kind, n)` | the item of that kind with value `n`, or `[]` if there is none |

Routines:

| Name | Does |
|---|---|
| `seed_random(n)` | reseeds the random number generator |

Note: ink's `LIST_ALL(x)` and `LIST_INVERT(x)` are `.Kind` and `.Kind - x`.

---

## 8. Runtime model

### 8.1 State

The story's state is exactly this, and saving a story saves exactly this:

- every quality, global and per area;
- the current area and, per area, its visit number;
- per card and per option: its count, and the pick number at which it last played;
- per `arrival` card: whether it has played in the current visit;
- per variation site (row or inline form): its counter and its shuffle order;
- a pending `then` target, if any (only within a step);
- the pick number (`turns()`) and the RNG state.

### 8.2 Playable cards and drawing

A card is **playable** when all of these hold:

1. it is in the current area and is not `side` or `followup`;
2. every `needs` line holds;
3. it is not used up: a plain card that has played is used up for good; an `arrival` card that
   has played in this visit is used up until the next visit; an `again` card is never used up;
4. it has not played yet in the current step.

**Drawing** takes the first playable card in pile order, the order the cards are written. In a
shuffled area it takes a uniformly random playable card instead.

`needs` lines are worked out when needed, in written order, and must not print or change
anything.

### 8.3 A step

The story starts in the first area written, at visit 1, with its area qualities at their
starting values and the pick number at 0. Then it runs in **steps**. A step ends at a pick or
at `finish`.

1. **Draw.** If a `then` named a card, take that card. Otherwise draw. If nothing is playable,
   the story has **run out**, a run-time error; `finish` is the clean ending.
2. **Play the card** (§8.4). A move row ends it: after `go` or `then`, go to step 1; after
   `finish`, the story ends.
3. **Passage.** If the card has no options written, go to step 1: the card is read and the
   story moves on, with no pick.
4. **Side cards join.** Each `side` card of the current area whose `needs` hold plays, in
   written order, as in step 2. Its text follows the card's text; a move in it works as in
   step 2.
5. **Collect options**, in this order: the side cards' options in written order, then the
   card's own. An option is collected when its `needs` hold and it is not used up (a plain
   option is used up once picked; an `again` option never is). Each title is worked out once,
   here. `choice_count()` is the number collected before the current one.
   - If at least one titled option was collected, offer the titled ones and wait for a pick.
   - Otherwise, if a fallback was collected, take the first one as if picked.
   - Otherwise go to step 1; the card counts as read.
6. **Pick.** The pick number goes up by one. The picked option's count goes up and its last
   pick is set. A `say` option prints its title first. Then its rows run, with moves as in
   step 2. When its rows end without a move, the step ends, and the next step starts at step 1
   in the same area.

Note: a card is drawn at most once per step (rule 4 of §8.2), so a pile always runs out of
passage cards. A `then` may show a card again within a step; that is the way to repeat on
purpose. At most 64 cards play per step (§11.1), so a `then` loop is reported, not hung.

### 8.4 Playing a card, visiting an area

Playing a card adds one to its count, sets its last pick to the current pick number (and, for
an `arrival` card, marks it played in this visit), then runs its rows top to bottom.

`go A(settings)` starts a visit to `A`:

1. the settings' values are worked out, in the area that is being left;
2. `A` becomes the current area, and its visit number goes up by one;
3. `A`'s qualities are reset to their starting values, worked out in written order;
4. the settings are applied;
5. `A`'s `arrival` cards are fresh again.

`go` to the current area is a new visit too.

---

## 9. Output

### 9.1 Lines

- Each PROSE line produces one output line, after its inline logic is worked out.
- Lines are trimmed at both ends, as in ink.
- A line that renders empty is dropped, with its tags.

### 9.2 Glue

A final `\` on a PROSE line, or on a `say` title, glues it to the next printed text. The next
line continues the current one, and the spaces before the `\` are kept: `say ? 'No.' \` then
`| I didn't explain.` prints `'No.' I didn't explain.`

Glue is an output instruction, not syntax, so it works across rows, routines, moves and cards
(01's `| She raised an eyebrow, \` before `then paid`).

### 9.3 Tags

- Each tag is delivered with the line it belongs to (§5.1).
- An option's tags are delivered with the option when it is offered.
- The story's tags are available to the host before `start()`. They are also delivered with
  the first printed line, as in ink.
- Inline logic in a tag is worked out when the tag is delivered: `# coins: {coins}`.

### 9.4 Printing values

| Type | Prints as |
|---|---|
| whole number | decimal |
| decimal | shortest decimal that round-trips, with no trailing `.0` (`3.0` prints as `3`), as ink does |
| `yes`/`no` | `yes` or `no` |
| text | its text |
| item set | its items' names, ordered by value with ties broken by kind name, separated by `, `; `[]` prints nothing |

---

## 10. Host interface

The host sees the same cards the writer does. This is a sketch; the API is not designed yet.

- **Driving.** `start()`; `step()` returns the printed lines (text, tags, glue) and the
  offered options (title, tags, and the option's path, e.g. `customer.talk.haggled`);
  `pick(i)`; `finished()` and `ran_out()`.
- **State by path.** Read and write qualities (`coins`, `customer.who`); read counts and `ago`
  (`pier.gulls`, `look.ago`); read the current area. `go(area)` between steps is allowed, as a
  hub or a debugging aid; it starts a visit like a `go` row.
- **Host routines.** The host binds `host routine` names by path. A bound routine receives its
  arguments and returns nothing: the host acts (sounds, achievements) but changes the story
  only through qualities. An unbound one runs its rows.
- **The card table.** The compiled story exposes, per area, its cards in pile order, each with
  its kind, its `needs` lines as source text, its options and their `needs`, and source spans.
  An editor can draw a board or a form from this without parsing prose, and a debugger can show
  why each card was or wasn't playable.
- **Save and load** exactly the state of §8.1. Story tags are readable before `start()`.

Every name the host uses is the same path the script uses, so a diagnostic can always quote it.

---

## 11. Limits and errors

### 11.1 Limits

Every size is fixed, per TigerStyle ("put a limit on everything"). An exceeded limit is an
error, at compile time where it can be known.

| Limit | Value |
|---|---|
| Areas per story | 256 |
| Cards per area | 256 |
| Options per card | 16 |
| Side cards per area | 16 |
| Options offered per step | 32 |
| Cards played per step | 64 |
| `needs` lines per card or option | 16 |
| Rows per card, option or routine | 256 |
| Qualities (global and area) | 4096 |
| Kinds; items per kind | 64; 64 (a set is one 64-bit mask per kind) |
| Variation sites; choices per site | 4096; 16 |
| Routine depth; formula depth | 8; 32 |
| Line token length; tags per line | 1024 bytes; 8 |
| Text value length | 1024 bytes |
| Parser nesting (explicit stack) | 32 |

### 11.2 Compile-time errors

- **Lexical:** `///` or `//!`; a tab or control byte in a line token or string; an unclosed
  string; a bad escape; glue on a TAG or a `do` title; a line sigil inside inline code; an
  inline form inside a text choice; a stray `\r`.
- **Syntax:** anything the grammar of §12 rejects.
- **Names:**
  - a duplicate name in one scope, including two options of one area;
  - an unresolved name or path;
  - a reference whose form doesn't match the declaration's kind (§3.3);
  - an ambiguous bare `.x`;
  - shadowing a visible name;
  - redeclaring a built-in.
- **Placement:**
  - `needs` on a `followup` card;
  - `then` naming a card of another area, or a `side` card;
  - a `go` setting that doesn't name a quality of the target area;
  - a `say` option without a title;
  - a formula used as a row, or a routine used inside an expression;
  - a routine that uses itself, directly or through others;
  - an effect on a fixed value, a parameter, a formula or a count;
  - a row after a move in the same body.
- **Kinds:** more than 64 items; duplicate values or item names in one kind.
- **Fixed values:** a value that isn't computable at start.
- **Limits:** any limit of §11.1 that is known at compile time.

### 11.3 Run-time errors

- A type error (§6.4), including a condition that isn't yes/no.
- Division by zero; `value` of a set that isn't a one-item set.
- A quality assigned a value of a different type.
- A limit exceeded (cards per step, depth, sizes).
- The story ran out (§8.3).

---

## 12. Grammar

EBNF: `{ x }` means zero or more, `[ x ]` optional, `|` alternation. Newlines and spaces only
separate tokens.

### 12.1 Tokens

```ebnf
PROSE   = "|" line_text .
PROMPT  = "?" line_text .
TAG     = "#" line_text .
comment = "//" { byte } .                  (* skipped; "///" (exactly 3) and "//!" are errors *)
STRING  = '"' { char | '\"' | "\\" } '"' .  (* closes on its line *)
IDENT   = letter { letter | digit } | '@"' { char } '"' .   (* letter = A-Z a-z _ *)
INT     = digit { digit } .
FLOAT   = digit { digit } "." digit { digit } .
PUNCT   = "(" | ")" | "[" | "]" | "," | "." | ":" | "=" | "==" | "!=" | "<" | "<=" | ">"
        | ">=" | "+" | "-" | "*" | "/" .
KEYWORD = "again" | "and" | "area" | "arrival" | "card" | "cycle" | "do" | "else" | "end"
        | "finish" | "fixed" | "followup" | "formula" | "go" | "has" | "host" | "if" | "kind"
        | "lacks" | "mod" | "needs" | "no" | "not" | "or" | "routine" | "say" | "shuffle"
        | "side" | "stopping" | "then" | "yes" .
```

### 12.2 Line text (second scanner)

Over the bytes of one PROSE, PROMPT or TAG token:

```ebnf
line_text   = { text_byte | escape | inline } [ glue ] .
escape      = "\{" | "\}" | "\\" .
glue        = "\" .                (* last byte; PROSE, or the PROMPT of a say option *)
inline      = "{" ( expr | inline_if | inline_vary ) "}" .
inline_if   = "if" expr ":" choice [ "/" choice ] .
inline_vary = vary_kind ":" choice { "/" choice } .
vary_kind   = "stopping" | "cycle" | "shuffle" .
choice      = { choice_byte | escape | "\/" | "{" expr "}" } .  (* ends at "/" or "}"; trimmed *)
```

The head of an inline form (up to its `:`) and every `{expr}` are read with the code tokens.

### 12.3 Declarations

```ebnf
file      = { TAG } { top } .
top       = quality | fixed | kind | formula | routine | area .
quality   = IDENT "=" expr .
fixed     = "fixed" IDENT "=" expr .
kind      = "kind" IDENT ":" kind_item { "," kind_item } .
kind_item = IDENT [ "=" [ "-" ] INT ] .
formula   = "formula" IDENT [ params ] ( "=" expr | table "end" "formula" ) .
table     = "if" expr ":" expr { "else" "if" expr ":" expr } "else" ":" expr .
params    = "(" [ IDENT { "," IDENT } ] ")" .
routine   = [ "host" ] "routine" IDENT [ params ] { row } "end" "routine" .
area      = "area" IDENT [ "shuffle" ] [ "(" setting { "," setting } ")" ]
            { card } "end" "area" .
setting   = IDENT "=" expr .
```

### 12.4 Cards and options

```ebnf
card      = "card" IDENT [ card_kind ] { needs } { row } { option } "end" "card" .
card_kind = "again" | "arrival" | "followup" | "side" .
needs     = "needs" expr .
option    = ( "do" | "say" ) [ IDENT ] [ "again" ] [ PROMPT { TAG } ] { needs } { row } .
```

### 12.5 Rows

```ebnf
row        = simple | if_group | vary_group .
simple     = text_run | TAG | change | move .
text_run   = PROSE { TAG } { PROSE { TAG } } .     (* adjacent text lines form one run *)
branch     = PROSE { TAG } | TAG | change | move . (* one text line, never a run *)
change     = path ( ( "=" | "+" | "-" ) expr | args ) .
move       = "go" IDENT [ "(" setting { "," setting } ")" ] | "then" IDENT | "finish" .
if_group   = "if" expr ":" branch { "else" "if" expr ":" branch } [ "else" ":" branch ] .
vary_group = vary_kind ":" branch { "else" ":" branch } .
```

### 12.6 Expressions

```ebnf
expr       = and_expr { "or" and_expr } .
and_expr   = not_expr { "and" not_expr } .
not_expr   = { "not" } comparison .
comparison = sum [ ( "==" | "!=" | "<" | "<=" | ">" | ">=" | "has" | "lacks" ) sum ] .
sum        = product { ( "+" | "-" ) product } .
product    = unary { ( "*" | "/" | "mod" ) unary } .
unary      = { "-" } primary .
primary    = INT | FLOAT | STRING | "yes" | "no" | item | set | "(" expr ")" | path [ args ] .
path       = IDENT { "." IDENT } .
args       = "(" [ expr { "," expr } ] ")" .
item       = "." IDENT [ "." IDENT ] .                (* .x, .Kind, .Kind.x *)
set        = "[" [ expr { "," expr } ] "]" .
```

### 12.7 Lookahead

| Decision | Deciding tokens | k |
|---|---|---|
| Top-level declaration | IDENT, `fixed`, `kind`, `formula`, `host`, `routine`, `area` | 1 |
| Area: shuffled, settings | `shuffle`, `(` | 1 |
| Card kind word | `again` `arrival` `followup` `side`, or not | 1 |
| Card or option body: requirement, row, next option, close | `needs`, a row start, `do`/`say`, `end` | 1 |
| Option: name, or a fallback whose first row starts with a name | IDENT, then `=` `+` `-` `(` `.` (a row) or anything else (a name) | 2 |
| Option: titled or fallback | PROMPT or not | 1 |
| Row kind | PROSE, TAG, IDENT, `go`, `then`, `finish`, `if`, `stopping`/`cycle`/`shuffle` | 1 |
| Change: set, add, take away, use | after the shared `path`: `=` `+` `-` vs `(` | 1 |
| `if` group goes on | `else` `if`, `else` `:`, or anything else (the group has ended) | 2 |
| Variation group goes on | `else` or not | 1 |
| Formula: one line or table | `=` vs `if` | 1 |
| Table line | `else` `if` vs `else` `:` | 2 |
| `go` with settings | `(` or not | 1 |
| Inline form | after `{`: `if`, a variation word, or an expression start | 1 |
| Item plain or qualified, path goes on | `.` IDENT again, or not | 1 |
| Text run goes on | PROSE or TAG next (in a branch: TAG only) | 1 |
| Closer | `end`, then the expected word (`area`, `card`, `formula`, `routine`) | 1 |

The largest k is 2; goals §4.1 allows 3. The parser never backtracks, sets no modes, reads
each token once, and keeps an explicit stack (area, card, option, row group, expressions) with
a limit of 32.

---

## 13. Conformance with goals.md

| Goal | How |
|---|---|
| §1 Line-independent lexing | Every line starts in code mode. Long tokens (line tokens, strings) end on their line. No block comments; recovery at the next newline |
| §1.5 Modes | Code switches to a line token on `\|` `?` `#` `//` and to a string on `"`. In line text, `{` switches to code, the `:` of an inline head to choice text, and `{` in a choice to code again. Only the bytes already read on the line decide |
| §1.6–1.9 | Tabs and control bytes in line tokens and strings are errors; `\r\n` accepted; identifiers ASCII, never starting with a digit; whitespace is not grammar |
| §2.1–2.3 Prefixed runs | Text is a run of `\|` lines joined by adjacency. A title is its own token kind, so it never joins the option's first text line |
| §2.4 First token decides | A line starting with a line sigil is that token; any other line is code, read by its first keyword or name |
| §2.5 Keywords | 31 keywords, reserved everywhere, escaped with `@"..."`. Code lines may start with a keyword, since text always has its sigil |
| §2.6 Special characters | In code, each character has one meaning (`/` is division, `.` a path or item). In line text, `{ } \` are special everywhere, and `/` inside text choices, the one exception §2.6 allows |
| §2.7–2.8 Inline logic, literal text | A second scanner inside the token, which can't cross the line end. URLs, `#`, `\|`, `[ ]`, arrows are literal |
| Comments | `//` only; `///` and `//!` reserved errors; `////` plain |
| §3.1–3.5 Explicit nesting | Areas, cards, formulas and routines open with a keyword line and close with `end` plus that keyword. Nothing closes implicitly: an area doesn't end at the next area, a card not at the next card. Options exist only in cards, cards only in areas. Scope follows position |
| §3.6 Separators | `do`/`say` inside a card and `else` inside a row group are separators at their block's own depth; one-row groups are not blocks |
| §4 Predictive, context-free | LL(2), no backtracking, no modes. Reference kinds are visible in the syntax (§3.2) |
| §4.6 TigerStyle | Explicit stack with a nesting limit; every runtime structure has a limit (§11.1) |
| §4.7 No terminator | The boundary rule of §5.7 |
| §5 Small | 4 line sigils, 31 keywords, one card template, seven rows, one inline shape |

---

## 14. Decisions

The maintainer confirmed these on 2026-11-28, and goals.md records them:

1. **Decided questions.** goals.md's namespaces, sigils and ink features now describe this
   design instead of the storylet design: kinds and items in their own namespace, counts and
   `x.ago` in place of C's `seen` and `since`, `end` plus a keyword as closers, one-row groups
   inside cards, and piles, `go`, `then`, `side` cards, routines and formulas in place of C's
   state assignment, eligible decks, `ask` and rules.
2. **`/` in inline choices (goals §2.6).** `/` separates the text choices of an inline form and
   is literal everywhere else in text; `\/` escapes it. goals §2.6 names it as its one exception.
   The alternatives were C's quoted strings and braces around each choice
   (`{shuffle: {lamps swinging} {horn sighing}}`); `/` reads the most naturally.
3. **Options and one-row groups (goals §3.6).** `do`/`say` are separators inside a card, like
   `else`, and a one-row group is not a block, so neither needs a closer. A stricter reading
   would have needed an `end do` per option, about one line in six of 01.
4. **A text branch is one line (§5.5).** A conditional or variation branch holds one PROSE line
   with its tags; the run rule of goals §2.2 applies to unguarded text only. No sample
   changes.

Details pinned while spelling out exploration E, which its
[SPEC](explorations/e-cards/SPEC.md) leaves open or states differently:

- the operator, type and printing rules of C carry over (§6.3, §6.4, §9.4), renamed for writers
  (whole number, decimal, `yes`/`no`, text, item set), with `lacks` added;
- `shuffle` is a permutation per round, in rows and inline, as in ink;
- a `go` line's settings are worked out in the area being left, before the reset;
- `go` to the current area is a new visit;
- `needs` lines must not print or change anything;
- a `say` option must have a title;
- a row after a move in the same body is an error;
- a routine's parentheses may be left out where it is declared, never where it is used;
- a line that renders empty is dropped with its tags;
- a text branch is one line (item 4 above).

---

## 15. Open questions

Each of these is a known weak spot of the design. None blocks writing scripts; each needs a
decision before the parser is built, or a conscious choice to keep it.

### 15.1 Same line, two meanings

`coins = 20` at file scope declares; inside a card it is an effect. The grammar position
decides, not a mode, so goals §4 holds, but a reader must know where they are.

### 15.2 Counts read like qualities

A reader can't tell `booth` (a card) from `coins` (a quality) by its form. Parsing doesn't
depend on it (both are value reads), and the card table and the editor can show the
difference.

### 15.3 `then` is a named jump

`go` sets the current area, which is state, but `then` names the card to show next: a local
divert, limited to one area and to the end of a card or option. 01's boarding area is a small
graph of follow-ups again.

### 15.4 Simulations say `again` everywhere

The default (a card plays once) suits linear stories. 03 writes `again` on nearly every card.
An area-level default (`area lighthouse again`) would remove that, at the cost of one more
rule.

### 15.5 Reserved words

31 words are reserved, among them `end`, `area`, `card`, `side`, `kind`, `if` and `do`, which a
writer might want as names. `@"…"` escapes them.

### 15.6 One behaviour change in the samples

ink's 02 tests `TURNS_SINCE(-> customer.talk) > 2`, which is 0 while `talk` plays, so ink never
prints the patience line. 02 here tests the intent (`greet.ago > 2`), so the line shows. A
`// NOTE:` marks it.

---

## 16. From ink

Each ink capability that the design samples use, and what it becomes:

| ink | kreate |
|---|---|
| Plain text | `\|` text line, one output line each |
| `//`, `/* */` | `//` only; a block comment becomes a run of `//` lines |
| Global tags | `#` lines at the top of the file: story tags, also given to the first printed line |
| Knot tags | `#` lines at the top of the area's first card |
| Line tags | A `#` line after the text line; `# a # b` becomes two lines |
| Choice tags | `#` lines after the option title |
| Dynamic tags | `{expr}` inside a tag |
| Knots | Areas (`area pier` … `end area`) |
| Stitches | Cards in the area's pile; a stitch reached only by divert is a `followup` card |
| First stitch as default | The pile's order: the first playable card comes up |
| Divert to a knot `-> x` | `go x`; it ends the card or option at once |
| Divert to a stitch or label in the same knot | `then x`, or nothing when the pile brings it back anyway |
| Same-line divert | The move row as the option's only row |
| `-> END`, `-> DONE` | `finish` |
| Glue `<>` | A final `\` on a text line, or on a `say` title |
| Once-only `*`, sticky `+` | `do ?`, `do again ?` (and `say`) |
| Suppressed `[text]` | `do ? text`: the title is never printed |
| Echoed choice text | `say ? text`: printed when picked |
| Mixed `a[b]c` | `do ? menu text` plus a text line with the printed version |
| Conditional choice | `needs` lines after the title |
| Fallback choice `* ->` | An option without a title |
| Nested weave | A `then` to a `followup` card whose options are the inner choices |
| Gathers | A card the pile brings back (`card booth again`), or the follow-up the inner options lead to |
| Labels, read counts | Named options and cards, read as values: `pier.gulls > 0` |
| `TURNS_SINCE(-> x)` | `x.ago` |
| `TURNS()`, `CHOICE_COUNT()` | `turns()`, `choice_count()` |
| Sequence `{a\|b}`, cycle `{&}`, shuffle `{~}` | `{stopping: a / b}`, `{cycle: a / b}`, `{shuffle: a / b}` |
| Once-only `{!a\|b}` | `{stopping: a / b / }`, an empty last choice |
| Multiline sequences | Variation rows: `stopping: ROW`, then `else: ROW` lines |
| Inline conditional `{x: a\|b}` | `{if x: a / b}` |
| if, else-if, switch | `if C: ROW` / `else if C: ROW` / `else: ROW`; a longer branch is a routine |
| `VAR`, `CONST` | `name = value`, `fixed NAME = value` |
| `temp` | A formula without inputs, or an area quality when it must outlive a pick |
| Arithmetic, `mod`, comparisons, `and or not` | The same |
| `&& \|\| !` | Dropped |
| `++`, `+=`, `-=` | Effect rows `x + 1`, `x + n`, `x - n` |
| String `?` substring | `has` |
| Function returning a value | `formula` (one line, or a table of `if` lines) |
| Function printing text | A formula returning text, or a routine |
| `ref` parameters | Dropped: two effect rows where the change happens |
| Recursion | Formulas only, up to the depth limit |
| Knot parameters | Area qualities: `go customer(who = "Pip", budget = 4)` |
| Divert-target values and parameters | Dropped: areas are places, not values; an `ending` area's `needs` pick the ending |
| Tunnels, chained tunnels | Routines, used one after the other |
| Tunnel override `->-> x` | `go x` inside the routine: it ends the caller too |
| `EXTERNAL` with fallback | `host routine` with the fallback as its rows |
| `RANDOM`, `SEED_RANDOM`, `MIN`, `MAX`, `INT`, `FLOOR`, `FLOAT` | Built-ins (§7); a random branch may be a shuffled area |
| `LIST`, explicit values | `kind Tide: low = 1, …`; the quality is separate (`tide = .low`) |
| List as state machine, set, knowledge chain | Item sets with `+ -`, `has`, `lacks`, `range` |
| `? has`, `!? hasnt`, `^` | `has`, `lacks`; intersection is `has` joined with `or` |
| `LIST_COUNT MIN MAX RANDOM VALUE RANGE` | `count lowest highest random_item value range` |
| `LIST_ALL(x)`, `LIST_INVERT(x)` | `.Kind`, `.Kind - x` |
| `Room(n)` cast | `item(.Room, n)` |
| Threads `<-` with parameters | `side` cards whose `needs` read the state |
| Thread return points, `-> DONE` in threads | Dropped: every pick ends the step, and the pile decides what follows |
| Choice order across threads | Side cards' written order, then the card's own options |

The three design samples, written in this design, are
[01_last_ferry.kr](explorations/e-cards/01_last_ferry.kr),
[02_market_days.kr](explorations/e-cards/02_market_days.kr) and
[03_lighthouse_night.kr](explorations/e-cards/03_lighthouse_night.kr).

---

## 17. Writer's guide

*This page is for writers. You don't need to have programmed before.*

**Your story is made of places, and each place is a pile of cards.**

```
area harbour
    ...cards...
end area
```

The story begins in the first place you write. When the reader is in a place, the story looks
through that place's cards **from the top down** and shows the first one that can be played.

**A card** has a name and ends with `end card`. Lines starting with `|` are the text the reader
sees, one line each. A `#` line is a **tag**, a note for the game (a sound, a mood, a picture);
it belongs to the text line just above it. A `//` line is a note to yourself.

```
card arrival
    | The wind came off the water in long, cold breaths.
    # mood: cold
end card
```

**A card plays once**, and then the next card in the pile comes up. A linear scene is just its
cards in reading order. Write `again` after the name to let a card come up again:
`card booth again`. An `arrival` card plays once every time the reader comes to the place. A
`followup` card only appears when an option asks for it.

**Options** are what the reader can choose. Write them at the end of a card:

```
    do ? Knock on the glass
        | I knocked. The clerk looked up.
        go clerk

    say ? 'Is it always this empty?'
        | 'Only in winter.'
```

- `do ? title`: the title shows in the menu only. Use it for actions.
- `say ? title`: the title shows in the menu and is printed when picked, as the reader's
  spoken line. You write it once.
- Each option can be picked once. Write `do again ?` for one that stays.
- An option with nothing after `do` is the way out: it's taken by itself when nothing else is
  left to offer.
- Give an option a name to ask about it later: `do wander ? Walk along the pier`.

**Where to next.** After a pick, the pile is looked at again. Three lines move the story on,
and each one ends the option right there:

- `go pier`: go to another place;
- `then paid`: show the card called `paid` next;
- `finish`: the story ends.

**What the story remembers.** At the top of the file, list what you want to keep track of,
with its starting value: `coins = 20`, `stall_name = "Wren's Spice Stall"`,
`sold_out_once = no`. Change it inside cards and options:

```
        coins + offer
        stock - 1
        best_buyer = who
```

Every card and every named option also counts itself: `booth` is how often the booth card was
shown, `pier.gulls` how often the reader picked "Watch the gulls" in the pier.
`look.ago` is how many picks ago `look` last happened.

**Requirements.** A `needs` line says when a card or option is allowed. Write one per
condition; all of them must hold:

```
    do ? Ask the clerk about the gulls
        needs pier.gulls > 0
```

Compare with `==` (is), `!=` (is not), `<`, `<=`, `>`, `>=`, and join with `and` and `or`.

**Lines that depend on something.** Put `if ...:` in front of a line. `else if` and `else`
lines right after it are the other cases; only the first case that holds is used:

```
    if day == 1: | The first morning of the fair.
    else: | Day {day}. The sign swung in the breeze.
```

**Small variations inside a line** go in curly braces, with the choices separated by `/`:

```
| A clerk sat behind the glass{if booth > 1: , still}.
| The ferry rocked, {shuffle: lamps swinging / horn sighing / ropes creaking}.
```

`{if ...: a / b}` picks `a` or `b`. `{stopping: a / b / c}` shows them in turn and then keeps
the last one. `{cycle: a / b}` goes round and round. `{shuffle: a / b}` picks at random.
`{coins}` prints a quality. A `\` at the very end of a text line joins the next line to it.

**What you can leave to someone else.** Numbers that have to be worked out (`formula`), lists
of effects used in many places (`routine`), and kinds of things (`kind Room: kitchen, stairs`)
are written outside the places, by you or by a technical collaborator. In a card you just use
their names.
