# kreate: the storylet design

**Status:** chosen direction, 2026-11-28. It is direction C of the three syntax explorations
(see [explorations/](explorations/README.md)), spelled out here as the reference design.
[goals.md](../goals.md) is authoritative: where the two disagree, goals.md wins and this
document is wrong. The decisions that touched goals.md are listed under
[Decisions](#14-decisions).

Normative wording: **must** and **error** are requirements on scripts and implementations.
**Note** marks a rationale or a consequence.

## Contents

1. [Core idea](#1-core-idea)
2. [Lexical structure](#2-lexical-structure)
3. [Files, scopes and names](#3-files-scopes-and-names)
4. [Declarations](#4-declarations)
5. [Statements](#5-statements)
6. [Expressions and values](#6-expressions-and-values)
7. [Built-in rules](#7-built-in-rules)
8. [Runtime model](#8-runtime-model)
9. [Output](#9-output)
10. [Host interface](#10-host-interface)
11. [Limits and errors](#11-limits-and-errors)
12. [Grammar](#12-grammar)
13. [Conformance with goals.md](#13-conformance-with-goalsmd)
14. [Decisions](#14-decisions)
15. [From ink](#15-from-ink)

---

## 1. Core idea

A story is **state** plus **storylets**. There are no diverts, knots, labels, weave depths,
threads or tunnels. Nothing tracks a reading position.

- **State** is every variable, plus the history the runtime records: how often each storylet
  has played and on which turn it last played.
- A **storylet** is a unit of content. It has a guard (`when`), optionally `once` and a
  `priority`, and a body that prints text and changes state. There are two kinds:
  - a **beat** plays by itself when it is eligible;
  - a **choice** is offered to the player.
- A **deck** groups storylets. Its guard applies to everything inside it, and its name is a
  scope (`pier.gulls`).
- A **rule** computes a value, or prints text when called as a statement.

Each turn, the runtime plays the beats that the state allows, then offers the choices that
the state allows. The player picks one, its body changes the state, and that change decides
what comes next.

ink's flow constructs come back as uses of four mechanisms:

| ink | kreate |
|---|---|
| Divert `-> x` | State assignment: `stage = .clerk` |
| Thread `<- x` | A deck whose guard holds; every eligible choice is offered |
| Tunnel `-> t ->` | A rule call |
| Nested weave | `ask`, the one place a body waits for the player |

Note: this keeps the control-flow core tiny. What happens next is always "whatever the state
now allows", so a debugger needs to show only state and eligibility.

## 2. Lexical structure

The tokenizer follows Zig's model ([goals §1](../goals.md#1-line-independent-modal-lexing)):
every line can be tokenized on its own.

### 2.1 Source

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
| `?` | PROMPT | a choice's menu text, with inline logic |
| `#` | TAG | one tag, with inline logic |
| `//` | comment | ignored; the tokenizer skips it, so the parser never sees it |

- A line token's text starts after the sigil and the spaces that follow it. Trailing spaces
  are dropped, except before a final glue `\`.
- `///` (exactly three slashes) and `//!` are errors, reserved for later use (goals §2,
  Comments). `////` and longer runs are plain comments.
- In code, `|`, `?` and `#` have no other meaning.
- A line token may follow code on the same line (a PROMPT ends a choice header). The formatter
  puts every statement on its own line.

### 2.3 Text inside line tokens

The tokenizer only finds where a PROSE, PROMPT or TAG token starts and ends. A second scanner
then reads the token's bytes, as Zig decodes string escapes after tokenizing.

- Only `{`, `}` and `\` are special. Everything else is literal, including `#`, `|`, `?`, `[`,
  `]`, `->`, `<-`, `//`, quotes and URLs.
- Escapes: `\{`, `\}` and `\\`. Any other byte after `\` is an error, except at the end of a
  PROSE token.
- A `\` as the last byte of a PROSE token is **glue** (§9.2). Glue at the end of a PROMPT or
  TAG is an error.
- `{` opens inline logic, which is code (§2.4 and §6) until the matching `}`. Inline logic
  can't cross the end of the line. Inside it, `|`, `?`, `#` and `//` are errors, not text.

### 2.4 Code tokens

| Token | Form |
|---|---|
| Identifier | `[A-Za-z_][A-Za-z0-9_]*`, or `@"..."` for any string, keywords included |
| Integer | `[0-9]+` |
| Float | `[0-9]+ "." [0-9]+` |
| String | `"..."` closed on the same line; escapes `\"` and `\\`; no interpolation |
| Punctuation | `( ) [ ] , . : = += -= == != < <= > >= + - * / &` |

- An identifier never starts with a digit, so `1e3` is never a name.
- Strings exist for code: comparisons, concatenation and the branches of inline `when` and
  sequences. Prose never needs quotes.
- `!` on its own is not a token. `&&`, `||` and `!` are not operators: `|` is the prose sigil.

### 2.5 Keywords

These 30 words are reserved everywhere, not only at line start. Use `@"word"` to name
something with one of them.

```
and     ask     beat    choice  const   cycle   deck    else    end     enum
false   finish  has     host    let     mod     not     once    or      priority
ref     return  rule    seen    shuffle since   stopping true   var     when
```

Built-in rule names (§7) are not keywords. They live in an outer scope and can't be
redeclared.

## 3. Files, scopes and names

### 3.1 The declaration tree

A file is a tree of declarations. The file is the root, and decks, storylets and rules nest
inside it. `var`, `const` and `let` names are scoped to where they are written:

| Declared in | Scope |
|---|---|
| the file | the whole story (global) |
| a deck | that deck's state, visible from anywhere as `deck.name` |
| a body (`let`) | that body only, from the `let` on |
| a parameter list | that rule's body |

A name must be unique within its scope, whatever its kind. So a path names exactly one
thing.

Note: scope follows position (goals §3.5). ink's `VAR` inside a knot is still global; here a
`var` inside a deck belongs to the deck.

### 3.2 References

There are four reference forms. Each accepts exactly one kind of declaration, so the parser
never needs to know what a name was declared as (goals §4.4).

| Form | Refers to | Example |
|---|---|---|
| `a.b` | a value: variable, constant, parameter or local | `customer.who`, `day` |
| `a.b(...)` | a call: rule, host rule or built-in | `customer.meet("Pip", 4, .after_customer)` |
| `seen a.b`, `since a.b` | a storylet | `seen pier.gulls > 0` |
| `.x`, `.Enum.x` | an enum item | `stage = .clerk`, `.Room.kitchen` |

### 3.3 Lookup

- A path's first name is looked up outward, innermost scope first: locals and parameters, the
  storylet, the enclosing decks, the file, then the built-ins.
- The rest of the path walks down the tree from there.
- So `seen booth` inside the harbour deck means `harbour.booth`. From anywhere else, write
  `seen harbour.booth`.
- An unresolved path is an error, as is a path that resolves to the wrong kind for its form
  (for example `seen day`).

### 3.4 Enum items

- Enum items live under their enum, not in the scopes. So the deck `kitchen` and the item
  `.kitchen` never collide.
- `.x` must name exactly one item across all enums. When two enums share an item name, a bare
  `.x` is an error and `.Enum.x` is required.
- An enum's name appears only in its declaration and in `.Enum.x`. It is not a value.

## 4. Declarations

Declarations appear at the top of the file and inside decks. A deck holds declarations only,
never statements.

### 4.1 Variables and constants

```
var day = 1
var stall_name = "Wren's Spice Stall"
var carrying = [.matches]
const DAYS = 3
```

- A `var` must have an initial value. Its type is that value's type (§6.3), and every later
  assignment must keep the same type.
- A `const` can't be assigned. Its value must be computable when the story starts: literals,
  items, sets, other constants and operators.
- Variables are initialised in source order when the story starts, before the first turn.

### 4.2 Enums

```
enum Lamp: dark, lit, bright end
enum Tide: low = 1, rising = 2, high = 3, falling = 4 end
```

- An item without an explicit value takes the previous item's value plus 1. The first item
  defaults to 1, as in ink.
- Values must be unique within the enum.
- An enum has at most 64 items, so a set is one 64-bit mask per enum (§6.3).
- A declaration may wrap over several lines. Newlines aren't grammar.

### 4.3 Rules

```
rule price_of(spice):
    let base = 0
    ...
    return base + day + int(weather_mood * 2)
end

rule weigh(measures):
    | I weighed out {measures} measures on the brass scale.
end
```

- A rule returns a value with `return expr`, or returns nothing by reaching `end`. `return`
  always takes an expression.
- A **printing rule** contains prose or tags. It must be called as a statement, never inside
  an expression or inline logic. To compute text for `{...}`, return a string instead
  (`coin_text`).
- A parameter written `ref name` is passed by reference. The argument must also be written
  `ref path`, and the path must name a variable.
- Recursion is allowed, up to the call-depth limit (§11).
- Rules exist independently of their deck's guard and can be called from anywhere by path
  (`customer.meet(...)`).

**Host rules:**

```
host rule play_sound(name):
end
```

The host may bind a host rule by its path (§10). When it does, calls go to the host. When it
doesn't, the body runs as the fallback. An empty body means "do nothing".

### 4.4 Decks

```
deck customer when stage == .customer:
    var who = ""
    rule meet(name, money, then): ... end
    beat greet when arrived: ... end
    choice once ? Show the saffron ... end
end
```

Header: `deck name [priority N] [when guard]:`, closed by `end`.

- A deck can hold `var`, `const`, `enum`, `rule`, `deck`, `beat` and `choice` declarations.
  Nested decks replace ink's stitches.
- The deck's guard is ANDed into the eligibility of every storylet inside it, at any depth. It
  doesn't affect the deck's variables or rules, which always exist.
- A storylet takes the priority of its nearest enclosing deck that sets one, unless it sets
  its own. The default is 0.
- A deck has no entry point. Its guards decide what plays.

### 4.5 Beats and choices

```
beat booth:
beat tick priority 2 when turns() > 0:
choice haggled once when offer > 2 ? Offer a discount
choice once:
```

Header, in this fixed order:
`beat|choice [name] [once] [priority N] [when guard]`, then:

- for a beat: `:`;
- for a choice: either a PROMPT (a prompted choice), optionally followed by TAG lines (the
  choice's tags), or `:` (a fallback choice, without a prompt).

The body follows, closed by `end`.

| Part | Meaning |
|---|---|
| name | Makes the storylet addressable: `seen name`, `since name`. Unnamed storylets can't be referenced |
| `once` | The storylet is eligible only until it has played once |
| `priority N` | Salience: higher plays or is listed first (§8.2). `N` is an integer literal, possibly negative |
| `when guard` | Must be true for the storylet to be eligible |
| PROMPT | The menu text. It is never printed when the choice is picked: the body prints what follows. A choice header may wrap onto a new line before its prompt |

- Storylets may appear at the file's top level, in decks, and (choices only) in `ask` blocks.
- A beat without `once` replays every turn in which it is eligible. ink's looping gathers are
  such beats.
- A choice without `once` is ink's sticky choice.

## 5. Statements

Statements appear in beat, choice and rule bodies, and in the blocks inside them.

### 5.1 Prose and tags

```
| The wind came off the water in long, cold breaths.
# mood: cold
| The last ferry of the day rocked at the end of the pier, \
| {shuffle: "lamps swinging" else: "horn sighing" else: "ropes creaking"}.
```

- Each PROSE token prints one output line (§9).
- Consecutive PROSE tokens form one run, joined by token adjacency as Zig joins `\\` lines
  (goals §2.2). A blank line or a comment between them doesn't end the run, and each token is
  still its own output line.
- **Tag attachment.** A TAG belongs to:
  - the prose line or PROMPT directly before it, if there is one;
  - otherwise the next line printed;
  - at the top of the file, the story (§9.3).
- One tag per TAG line: ink's `# a # b` is two lines.

### 5.2 Locals and assignment

```
let roll = random(1, 3)
stage = .customer
coins += offer
stock -= 1
```

- `let` declares a local for the rest of the body. Its name must not shadow another name
  visible at that point.
- Assignments take `=`, `+=` or `-=`. The target is a path naming a variable or a `ref`
  parameter. Locals can be assigned; constants and plain parameters can't.
- There is no `++`; write `+= 1`.

### 5.3 Calls

`take(ref kitchen_holds, ref carrying, .oil_can)` calls a rule as a statement. A value it
returns is discarded.

### 5.4 Conditional blocks

```
when spice == PEPPER:
    base = 2
else when spice == SAFFRON:
    base = 6
else:
    base = 1
end
```

- The guard expressions are tested in order, and the first true branch runs. At most one
  `else:` may come, and it must be last.
- Guards must be `bool` (§6.4): there is no truthiness.
- ink's switch is a `when` chain over `==`.

### 5.5 Sequence blocks

```
stopping:
    | The square was still empty.
else:
    | A few early stalls were already open.
else:
    | The square was full before I had even unpacked.
end
```

Each sequence site (block or inline) has its own play counter. It goes up by one each time
the site is evaluated. Which branch runs:

| Kind | Branch |
|---|---|
| `stopping` | branch `n`, then the last branch forever |
| `cycle` | branch `n mod count`, round and round |
| `once` | branch `n` while there is one; afterwards nothing |
| `shuffle` | a random branch; every run of `count` plays is a permutation of all branches, as in ink |

Note: the RNG is kreate's, so shuffles don't reproduce ink's output for the same seed.

### 5.6 `ask`

```
ask:
    choice once ? 'No.'
        | 'No.' I didn't explain.
    end
    choice once ? 'I don't know yet.'
        | 'Nobody does,' she said, and \
    end
end
| slid a paper ticket under the glass.
```

- `ask` offers its own choices by the rules of the choice phase and the pick (§8.3). Picking
  one counts as a turn.
- The picked choice's body runs, then the enclosing body continues after `end`. That is
  ink's gather.
- No beat phase runs between the `ask` and the rest of the body.
- An `ask` with nothing to offer is skipped.
- `ask` choices are scoped under the enclosing storylet: `seen clerk.ticket.no`.
- `ask` may appear only in beat and choice bodies, nested at most 8 deep.

### 5.7 `finish` and `return`

- `finish` ends the story at once. It may appear only in beat and choice bodies.
- `return expr` leaves a rule with a value. It may appear only in rules.

### 5.8 Statement boundaries

There is no statement terminator. Boundaries stay predictive because no statement starts with
a token that could continue an expression:

- Statements and declarations start with PROSE, TAG, an identifier, or one of these keywords:
  `let`, `when`, `stopping`, `cycle`, `once`, `shuffle`, `ask`, `finish`, `return`, `var`,
  `const`, `enum`, `rule`, `host`, `deck`, `beat`, `choice`.
- Expressions continue only with operators, `(`, `.`, `and`, `or`, `mod` and `has`, none of
  which start a statement.
- Blocks end at `end` or `else`.

Every new statement form must keep this property (see [Decisions](#14-decisions)).

## 6. Expressions and values

### 6.1 Precedence

From loosest to tightest. All binary operators are left-associative.

| Level | Operators |
|---|---|
| 1 | `or` |
| 2 | `and` |
| 3 | `not` (prefix) |
| 4 | `==` `!=` `<` `<=` `>` `>=` `has` (non-associative: `a < b < c` is an error) |
| 5 | `+` `-` |
| 6 | `*` `/` `mod` `&` |
| 7 | `-` (prefix) |
| 8 | primary: literal, item, set, `(expr)`, `seen path`, `since path`, `path`, `path(args)` |

Note: `not` binds looser than comparisons, as in Python, so `not x == y` means
`not (x == y)`.

### 6.2 Inline logic

Inside `{ }` in a line token:

| Form | Prints |
|---|---|
| `{expr}` | the value of `expr` (§9.4) |
| `{when c: a else when d: b else: e}` | the first branch whose guard holds; nothing if none does and there is no `else` |
| `{stopping: a else: b}` | as the sequence blocks of §5.5; likewise `cycle`, `once` and `shuffle` |

The branches of inline forms are expressions, usually strings: `{when seen booth > 1: ", still"}`.

### 6.3 Types

Values are dynamically typed at run time. Each variable keeps its initial value's type.

| Type | Values |
|---|---|
| `int` | 32-bit signed integers, as in ink |
| `float` | 32-bit floats, as in ink |
| `bool` | `true`, `false` |
| `string` | immutable text |
| `set` | a set of enum items, possibly from several enums. `.x` is a one-item set, and `[]` is the empty set |

A set records the enums its items come from. `all` and `invert` use those enums, so `[]` has
none, as ink's `()` has none.

### 6.4 Operators

| Operator | Operands | Result |
|---|---|---|
| `+ - * /` | int, int | int; `/` truncates toward zero, as in ink |
| `+ - * /` | int or float, with at least one float | float |
| `mod` | int, int | int, with the sign of the left operand |
| `+` | string with anything | string; the other side converts to text (§9.4) |
| `+` | set, set | union |
| `+` `-` | set, int | each item shifted by n values within its enum; items that fall off are dropped |
| `-` | set, set | difference |
| `&` | set, set | intersection |
| `== !=` | same types; int and float compare numerically | bool |
| `< <= > >=` | numbers; or sets, comparing values as ink does | bool |
| `has` | set, set | true if the left set holds every item of the right |
| `has` | string, string | true if the left contains the right |
| `and or not` | bool | bool; `and` and `or` short-circuit |
| `-` (prefix) | int or float | negation |

Errors: any other combination of types, division by zero, and a non-`bool` guard or operand of
`and`, `or` or `not`. There is no truthiness: write `count(s) > 0` and `s != []`.

### 6.5 Storylet queries

- `seen s` is how many times storylet `s` has played: 0 if never.
- `since s` is the number of turns since `s` last played. It is 0 during the turn in which `s`
  played, and -1 if `s` never played.

## 7. Built-in rules

| Rule | Result |
|---|---|
| `turns()` | number of picks so far |
| `choice_count()` | number of choices collected so far in the current choice phase (§8.3) |
| `random(lo, hi)` | uniform int in `lo..hi`, inclusive |
| `seed_random(n)` | reseeds the RNG |
| `min(a, b)`, `max(a, b)` | the smaller or larger number |
| `int(x)` | float to int, truncating |
| `floor(x)` | float rounded down, as a float |
| `float(x)` | int to float |
| `count(s)` | number of items in set `s` |
| `lowest(s)`, `highest(s)` | the item of `s` with the lowest or highest value, as a one-item set (`[]` if `s` is empty) |
| `all(s)` | every item of `s`'s enums |
| `invert(s)` | `all(s) - s` |
| `range(s, lo, hi)` | the items of `s` whose values lie between `lo` and `hi`, inclusive; `lo` and `hi` are ints or one-item sets |
| `random_item(s)` | a uniformly chosen one-item subset of `s` (`[]` if `s` is empty) |
| `value(x)` | the int value of a one-item set; an error otherwise |
| `item(like, n)` | the item of `like`'s enum with value `n`, or `[]` if there is none |

## 8. Runtime model

### 8.1 State

The story's state is:

- every `var`;
- for each storylet: its play count and the turn it last played;
- for each sequence site: its play counter, and its shuffle order;
- the turn number;
- the RNG state.

Saving a story saves exactly this. Loading restores it.

### 8.2 Eligibility and salience

A storylet is **eligible** when all of these hold:

- the guard of every enclosing deck is true;
- its own guard is true;
- it is not a `once` storylet that has already played.

Guards are evaluated when needed (§8.3) and must not print. A guard that prints, or calls a
printing rule, is an error.

The **salience order** is:

1. priority, highest first;
2. then source order: position in the file, in document order.

### 8.3 Turns

The story starts at turn 0, with the **beat phase**. Then it loops:

1. **Beat phase.** Find the first eligible beat, in salience order, that hasn't played in this
   phase, and play it. Repeat, re-evaluating eligibility after every beat, until no such beat
   is left. A beat plays at most once per phase, so the phase always ends.
2. **Choice phase.** Collect the eligible prompted choices, in salience order. Evaluate each
   guard and then each prompt once. `choice_count()` is the number collected before the
   current one.
   - If at least one choice was collected, offer them.
   - If none was, take the first eligible fallback choice (one without a prompt) without
     asking. It counts as a pick.
   - If there is no fallback either, the story has **run out**. That is a runtime error;
     `finish` is the clean ending.
3. **Pick.** The player picks one choice. The turn number goes up by one, then the choice
   plays. Go back to step 1.

A beat's body may make other beats eligible within the same phase. 02 plays
`evening → morning → next_customer → customer.greet → customer.talk` in one phase.

Note: one consequence of "at most once per phase" is that a beat can't play twice between
two picks. A body that needs a repeat must loop inside the body, or use a second beat.

### 8.4 Playing a storylet

Playing a storylet:

1. adds one to its play count and records the current turn as its last play;
2. runs its body from top to bottom.

A body never jumps. It prints, changes state, calls rules, and may `ask` (§5.6) or `finish`
(§5.7). When the body ends, control returns to the phase that played it.

## 9. Output

### 9.1 Lines

- Each PROSE token produces one output line, after its inline logic is evaluated.
- Lines are trimmed at both ends, as in ink.
- A line that renders empty is dropped.

### 9.2 Glue

A final `\` on a PROSE token glues it to the next printed text. The next line continues the
current one, and the spaces before the `\` are kept.

Glue is an output instruction, not syntax, so it works across `when` blocks, sequence blocks,
`ask`, rule calls and beats (01's `| She raised an eyebrow, \` before the `ask` gather).

### 9.3 Tags

- Each tag is delivered with the line it belongs to (§5.1).
- A choice's tags are delivered with the choice in the choice phase.
- The story's tags (the `#` lines at the top of the file) are available to the host before
  the first turn. They are also delivered with the first printed line, as in ink.
- Inline logic in a tag is evaluated when the tag is delivered: `# coins: {coins}`.

### 9.4 Printing values

| Type | Prints as |
|---|---|
| `int` | decimal |
| `float` | shortest decimal that round-trips, with no trailing `.0` (`3.0` prints as `3`), as ink does |
| `bool` | `true` or `false` |
| `string` | its text |
| `set` | its items' names, ordered by value with ties broken by enum name, separated by `, `; `[]` prints nothing |

## 10. Host interface

This section is a sketch; the API is not designed yet.

- **Driving the story:** start; continue to the next line; read the line, its tags and its
  glue; read the offered choices with their tags; pick a choice by index; ask whether the
  story has finished or run out.
- **State by path:** read and write `var`s (`customer.who`), and read play counts
  (`seen pier.gulls`).
- **Host rules:** bind a host rule by its path (`play_sound`). An unbound host rule runs its
  fallback body.
- **Save and load** exactly the state of §8.1.
- **Story tags:** readable before the first turn.

Every name the host uses is the same path the script uses. A diagnostic can always quote it.

## 11. Limits and errors

### 11.1 Limits

Fixed, per TigerStyle ("put a limit on everything"):

| Limit | Value |
|---|---|
| Plays per beat per phase | 1 |
| `ask` nesting | 8 |
| Rule call depth | 64 |
| Items per enum | 64 |
| Block nesting in the parser (explicit stack) | 32 |

Not sized yet, but each needs a fixed bound before implementation: choices per phase, beats
per phase, output line length, tags per line, string length, number of storylets, variables
and sequence sites.

### 11.2 Compile-time errors

- **Lexical:** `///` or `//!`; a tab or control byte in a line token or string; an unclosed
  string; a bad escape; glue outside PROSE; a line sigil inside `{ }`; a stray `\r`.
- **Syntax:** anything the grammar of §12 rejects.
- **Names:**
  - a duplicate name in one scope;
  - an unresolved path;
  - a reference whose form doesn't match the declaration's kind (`seen day`, `price_of`
    without `(`);
  - an ambiguous bare `.x`;
  - a `let` that shadows a visible name;
  - redeclaring a built-in.
- **Placement:**
  - a statement directly in a deck;
  - `ask` or `finish` outside a beat or choice body;
  - `return` outside a rule;
  - a printing rule inside an expression or inline logic;
  - `ref` on an argument whose parameter isn't `ref`, or the reverse;
  - assignment to a constant or a plain parameter.
- **Enums:** more than 64 items; duplicate values; duplicate item names in one enum.
- **Constants:** a `const` whose value isn't computable at start.

### 11.3 Run-time errors

- A type error (§6.4), including a non-`bool` guard.
- Division by zero; `value` of a set that isn't a one-item set.
- A variable assigned a value of a different type.
- A guard that prints.
- A limit exceeded.
- The story ran out (§8.3).

## 12. Grammar

EBNF: `{ x }` means zero or more, `[ x ]` optional, `|` alternation. Newlines and spaces only
separate tokens.

### 12.1 Tokens

```ebnf
PROSE   = "|" line_text .
PROMPT  = "?" line_text .
TAG     = "#" line_text .
comment = "//" { byte } .                 (* skipped; "///" (exactly 3) and "//!" are errors *)
STRING  = '"' { char | '\"' | "\\" } '"' .   (* closes on its line *)
IDENT   = letter { letter | digit } | '@"' { char } '"' .   (* letter = A-Z a-z _ *)
INT     = digit { digit } .
FLOAT   = digit { digit } "." digit { digit } .
```

### 12.2 Line text (second scanner)

```ebnf
line_text       = { text_byte | escape | inline } [ glue ] .
escape          = "\{" | "\}" | "\\" .
glue            = "\" .                   (* last byte of a PROSE token only *)
inline          = "{" ( expr | inline_when | inline_sequence ) "}" .
inline_when     = "when" expr ":" expr { "else" "when" expr ":" expr } [ "else" ":" expr ] .
inline_sequence = sequence_kind ":" expr { "else" ":" expr } .
sequence_kind   = "stopping" | "cycle" | "once" | "shuffle" .
```

### 12.3 Declarations

```ebnf
file        = { TAG } { declaration } .
declaration = var_decl | const_decl | enum_decl | rule_decl | deck_decl | beat_decl
            | choice_decl .
var_decl    = "var" IDENT "=" expr .
const_decl  = "const" IDENT "=" expr .
enum_decl   = "enum" IDENT ":" enum_item { "," enum_item } "end" .
enum_item   = IDENT [ "=" [ "-" ] INT ] .
rule_decl   = [ "host" ] "rule" IDENT "(" [ parameter { "," parameter } ] ")" ":"
              { statement } "end" .
parameter   = [ "ref" ] IDENT .
deck_decl   = "deck" IDENT [ priority ] [ guard ] ":" { declaration } "end" .
beat_decl   = "beat" [ IDENT ] [ "once" ] [ priority ] [ guard ] ":" { statement } "end" .
choice_decl = "choice" [ IDENT ] [ "once" ] [ priority ] [ guard ]
              ( PROMPT { TAG } | ":" ) { statement } "end" .
priority    = "priority" [ "-" ] INT .
guard       = "when" expr .
```

### 12.4 Statements

```ebnf
statement      = prose_run | TAG | let | assign_or_call | when_block | sequence_block
               | ask_block | "finish" | "return" expr .
prose_run      = PROSE { TAG } { PROSE { TAG } } .
let            = "let" IDENT "=" expr .
assign_or_call = path ( ( "=" | "+=" | "-=" ) expr | arguments ) .
when_block     = "when" expr ":" { statement }
                 { "else" "when" expr ":" { statement } }
                 [ "else" ":" { statement } ] "end" .
sequence_block = sequence_kind ":" { statement } { "else" ":" { statement } } "end" .
ask_block      = "ask" ":" { choice_decl } "end" .
```

### 12.5 Expressions

```ebnf
expr       = and_expr { "or" and_expr } .
and_expr   = not_expr { "and" not_expr } .
not_expr   = { "not" } comparison .
comparison = sum [ ( "==" | "!=" | "<" | "<=" | ">" | ">=" | "has" ) sum ] .
sum        = product { ( "+" | "-" ) product } .
product    = unary { ( "*" | "/" | "mod" | "&" ) unary } .
unary      = { "-" } primary .
primary    = INT | FLOAT | STRING | "true" | "false" | item | set | "(" expr ")"
           | ( "seen" | "since" ) path
           | path [ arguments ] .
path       = IDENT { "." IDENT } .
arguments  = "(" [ argument { "," argument } ] ")" .
argument   = [ "ref" ] expr .
item       = "." IDENT [ "." IDENT ] .
set        = "[" [ expr { "," expr } ] "]" .
```

### 12.6 Lookahead

Every decision needs at most 2 tokens (goals §4.1 allows 3). The parser never backtracks,
sets no modes, and reads each token once.

| Decision | Deciding tokens | k |
|---|---|---|
| Declaration or statement kind | the first keyword, PROSE, TAG or IDENT | 1 |
| Storylet name present | IDENT vs `once` / `priority` / `when` / `:` / PROMPT | 1 |
| Prompted or fallback choice | PROMPT vs `:` | 1 |
| Assignment or call | after the shared `path` prefix: `=` `+=` `-=` vs `(` | 1 |
| Another guarded branch or the last | `else` `when` vs `else` `:` | 2 |
| Inline form | after `{`: `when` or a sequence kind vs an expression start | 1 |
| Plain or qualified item | `.` IDENT, then `.` again or not | 1 |
| Path or call | `(` after the path or not | 1 |
| Empty or filled set | `[` `]` vs `[` expr | 1 |
| Prose run continues | the next token is PROSE or TAG | 1 |
| End of a block's statements | `end` or `else` | 1 |

## 13. Conformance with goals.md

| Goal | How |
|---|---|
| §1 Line-independent lexing | Every line starts in code mode. Long tokens (line tokens, strings) end on their line. No block comments; recovery at the next newline. Tabs and control bytes are rejected inside text |
| §1.5 Modes | Code switches to a line token on `\|` `?` `#` `//` and to a string on `"`. Line text switches to code on `{`, and code inside it to a string on `"`. Only characters already read decide |
| §1.8 Identifiers | ASCII, never starting with a digit |
| §2.1–2.3 Prefixed runs | Prose is a run of `\|` tokens joined by adjacency. A prompt is its own token kind, so it never joins the body's prose |
| §2.4 First token decides | A line starting with `\|` `?` `#` `//` is that token; any other line is code, read by its first keyword or name |
| §2.5 Keywords | 30 keywords, reserved everywhere, escaped with `@"..."`. Code lines may start with a keyword, since prose always has its sigil |
| §2.6 Special characters | In code, each character has one meaning. In line text, only `{ } \` are special, the same in prose, prompts and tags |
| §2.7–2.8 Inline logic, literal prose | A second scanner inside the token, which can't cross the line end. URLs, `#`, `\|`, `[ ]`, arrows are literal |
| Comments | `//` only; `///` and `//!` reserved errors; `////` plain |
| §3 Explicit nesting | Every block opens with its header and closes with `end`; inline logic closes with `}`. No implicit closing, no depth counting, indentation is the formatter's. Scope follows position |
| §4 Predictive, context-free | LL(2), no backtracking, no modes. Reference kinds are visible in the syntax (§3.2), and there are no diverts at all |
| §4.6 TigerStyle | Explicit stack with a nesting limit; every runtime structure has a limit (§11) |
| §5 Small | 4 line sigils, 30 keywords, one block shape, one inline shape, no flow construct |

## 14. Decisions

These follow from the design and touch goals.md. The maintainer confirmed all of them on
2026-11-28, and goals.md records items 1 to 5 (§2.5, §3.6, §4.7, the departures table, and
"Decided questions").

1. **Keyword-led code lines (goals §2.5).** Code lines start with keywords (`deck`, `beat`,
   `when`, ...). Every keyword is reserved everywhere and prose always has a sigil, so a code
   line can't be mistaken for prose. The reading here is that §2.5 bans keywords that act
   only at line start (ink's `VAR`, `INCLUDE`), not keyword-led lines. A stricter reading would
   force a sigil on every code line.
2. **`else` between branches (goals §3.1, §3.3).** `else` ends one branch and starts the next
   within the same block, which `end` closes. It is an explicit separator at the same depth,
   like Zig's `else`, not a shallower marker. But a branch has no closer of its own.
3. **No statement terminator.** Zig uses `;`. Here the boundary rule of §5.8 does the job, as
   in Lua. It holds for this grammar, but every new statement form must preserve it.
4. **Departures from Zig worth recording** in goals.md's table:
   - `not` binds looser than comparisons;
   - values are dynamically typed, as in ink;
   - `+` converts to text when one side is a string.
5. **goals.md's open questions** can be answered from this document:
   - namespaces: §3;
   - sigils: §2;
   - which ink features to keep: §1 and §15.
6. **Details added while spelling out exploration C.** These aren't in its
   [SPEC](explorations/c-storylets/SPEC.md):
   - guards must be `bool`, with no truthiness (as in Zig);
   - a variable keeps its initial value's type;
   - `let` may not shadow a visible name;
   - `shuffle` is a permutation per round, as in ink (the exploration said "random");
   - int `/` truncates and `mod` takes the left operand's sign, as in ink;
   - "a beat plays at most once per turn" is pinned to once per *beat phase*;
   - a guard that prints is an error;
   - an `ask` pick counts as a turn, and `ask` choices are scoped under their storylet;
   - priorities and enum values may be negative;
   - the host interface sketch (§10) and the error lists (§11).

## 15. From ink

Each ink capability that the design samples use, and what it becomes:

| ink | kreate |
|---|---|
| Plain text | `\|` prose line |
| `//`, `/* */` | `//` only; a block comment becomes a run of `//` lines |
| Global, knot, line, choice tags | `#` lines (§5.1, §9.3); one tag per line |
| Dynamic tags | `{expr}` inside a tag |
| Knots, stitches | Decks, nested decks |
| First stitch as default | Dropped: decks have no entry point |
| Divert, dotted divert, same-line divert | State assignment (`stage = .below`) |
| `-> END` | `finish` |
| `-> DONE` | `finish` at the top level; in threads it goes away with threads |
| Glue `<>` | Final `\` on a prose line |
| Once-only `*`, sticky `+` | `choice once`, `choice` |
| `[suppressed]` and mixed `a[b]c` choice text | The prompt is menu text only; the body prints what should follow |
| Conditional choice | `when` in the header |
| Fallback choice `* ->` | A choice without a prompt |
| Nested weave | `ask: ... end` |
| Gathers | The statements after `ask`; a looped-back gather is a beat that replays |
| Labels, read counts, `TURNS_SINCE` | Named storylets, `seen`, `since` |
| `TURNS()`, `CHOICE_COUNT()` | `turns()`, `choice_count()` |
| Alternatives `{a\|b}` `{&}` `{!}` `{~}`, multiline forms | `stopping`, `cycle`, `once`, `shuffle`, inline and as blocks |
| Inline conditional `{x: a\|b}` | `{when x: "a" else: "b"}` |
| `VAR`, `CONST`, `temp` | `var`, `const`, `let`; a temp that outlives a pick becomes a deck `var` |
| Divert-target values and parameters | Items of a stage enum |
| Arithmetic, `mod`, comparisons, `and or not` | The same; `++` becomes `+= 1` |
| `&& \|\| !` | Dropped |
| String `?` substring | `has` |
| if, else-if, switch | `when` / `else when` / `else` |
| Functions, `ref`, recursion | `rule`, `ref`, recursion up to the limit |
| Knot parameters | Deck `var`s set by a rule of the deck (`customer.meet(...)`) |
| Tunnels, chained tunnels | Printing rules, consecutive calls |
| Tunnel override `->-> x` | A value rule plus the caller's `when` |
| `EXTERNAL` with fallback | `host rule` with a fallback body |
| `RANDOM`, `SEED_RANDOM`, `MIN`, `MAX`, `INT`, `FLOOR`, `FLOAT` | Built-ins (§7) |
| `LIST`, initial values, explicit values | `enum` plus a `var` holding a set |
| List operations and `LIST_*` functions | Set operators (§6.4) and built-ins (§7) |
| `Room(n)` cast | `item(like, n)` |
| Threads `<-`, thread parameters, return points | Dropped: decks guarded by state, ordered by `priority` |

The three design samples, written in this design, are
[01_last_ferry.kr](explorations/c-storylets/01_last_ferry.kr),
[02_market_days.kr](explorations/c-storylets/02_market_days.kr) and
[03_lighthouse_night.kr](explorations/c-storylets/03_lighthouse_night.kr).
