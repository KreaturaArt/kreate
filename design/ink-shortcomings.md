# Ink's shortcomings for kreate

This document lists the parts of ink's syntax that conflict with kreate's four syntax rules.
Each entry shows what ink does, where its compiler does it, and which rule it breaks. The
three design samples in this folder show the same features from the author's side.

## The rules

[goals.md](../goals.md) defines the rules, and kreate follows Zig's design choices where in
doubt ([Appendix A](#appendix-a-the-zig-model) shows what Zig does). In short:

1. **Line-independent modal lexing** ([goals §1](../goals.md#1-line-independent-modal-lexing)).
   Each line tokenizes on its own, and no token contains a newline. Modes switch only on the
   line's own characters.
2. **Sigil-prefixed lines** ([goals §2](../goals.md#2-sigil-prefixed-lines)). A line's first
   token decides its kind. Multi-line constructs are runs of prefixed one-line tokens, and
   there are no line-start keywords.
3. **Explicit block nesting** ([goals §3](../goals.md#3-explicit-block-nesting-no-off-side-rule)).
   Blocks open and close with explicit tokens, nothing closes implicitly, and indentation means
   nothing.
4. **Predictive parsing** ([goals §4](../goals.md#4-predictive-parsing-llk-k--3-backtrack-free-context-free)).
   The grammar is context-free and LL(k) with k ≤ 3, with no backtracking, no parser-set modes
   and no dependence on declarations.

"**Breaks:** n" in each entry below refers to these numbers. Where this summary and goals.md
differ, goals.md wins.

## Evidence

- **ink's compiler source**, ink v1.2.1. Paths are relative to
  `inkz-reference/reference/ink/compiler/`.
- **inkz**, which ports that parser to Zig. Its core is a backtracking machine with
  checkpoints, because ink's grammar needs one
  (`inkz-reference/src/compiler/core.zig`). `inkz-reference/docs/compiler_spike.md` lists the
  lookahead decisions it had to make.
- **Probes.** Every "Result" below is what ink v1.2.1 printed when the snippet was compiled
  and played (through `inkz-reference/tools/ink_harness`).
- **Zig 0.17.1**, for [Appendix A](#appendix-a-the-zig-model): its tokenizer, parser, AstGen
  and language reference, checked with `zig run` and `zig ast-check`.

---

## 1. Lexing depends on earlier lines and on parser state

### 1.1 Comments are stripped by a separate pass that ignores context

`InkParser/CommentEliminator.cs` runs before the parser. It deletes `//` to the end of the
line and `/* ... */` everywhere, inside prose and inside string literals too.

| Source | Result |
|---|---|
| `See http://example.com for more.` | prints `See http:` |
| `~ temp s = "a // b"` | error: `Expected close quote for string expression` |

A block comment spans lines, so whether a line is code depends on an earlier, unclosed `/*`.
`//` is a comment in every mode, so the pass is not modal either.

**Breaks:** 1 (lexer state crosses lines, and comment detection ignores the mode).

### 1.2 Multiline braces carry state across lines

```ink
{ x:
    - 1: one
    - else: other
}
```

Inside an unclosed `{`, the parser switches to `StatementLevel.InnerBlock`
(`InkParser/InkParser_Statements.cs:64`). That level removes the gather rule and adds `-` and
`}` as block breaks. A line starting with `-` is therefore a branch or a gather, depending on
whether a `{` opened on some earlier line is still open.

Whether `{` opens an inline or a multiline construct depends on how the line ends:

| Source | Result |
|---|---|
| `{ x == 1: one` then `}` on the next line | error: `Expected closing brace '}' for inline logic but saw end of line` |
| `{ x == 1:` then the body on the next lines | a multiline block |

**Breaks:** 1, 2.

### 1.3 Where prose ends depends on parser flags

`ContentTextNoEscape` (`InkParser/InkParser_Content.cs:156`) ends prose at different
characters depending on context:

- always at `{ } | \n \r \ #`;
- also at `[` and `]` while `_parsingChoice` is set;
- also at `"` while `parsingStringExpression` is set.

| Source | Result |
|---|---|
| `He said [quietly] hello.` (plain line) | prints the brackets |
| `* Use [the] key` (choice) | choice `Use the`, output `Use key` |
| `Yes \| no` (plain line) | error: `Expected end of line but saw '\| no'`; a bare `\|` can't appear in prose |

The same character is prose in one place and syntax in another, and the parser decides which
by a flag it set itself.

**Breaks:** 1 (the mode comes from the parser), 4 (context flags).

### 1.4 Arrows are recognised inside prose

Prose pauses at `-` and `<` (`_nonTextPauseCharacters`, `InkParser_Content.cs:163`) to try
`->`, `<-` and `<>`.

| Source | Result |
|---|---|
| `Go left -> right.` (with a knot `right`) | prints `Go left R`: a divert in mid-sentence |
| `x <- y` | error: `Divert target not found: '-> y'`: a thread start |

Prose can't contain arrows. And `-` means a gather at the start of a line but may be an arrow
in the middle of one.

**Breaks:** 1 (prose mode isn't closed off), 2.

### 1.5 Tags are a mode that the parser tracks

`#` starts a tag anywhere in prose.

| Source | Result |
|---|---|
| `Issue #42 is fixed.` | prose `Issue`, tag `42 is fixed.` |
| `* A [B # t1] C # t2` | choice `A B` with tag `t1`; output `A C` with tag `t2` |

Where a tag ends depends on what encloses it: the end of the line, `]` in a choice, `|` or `}`
of a surrounding brace. A `}` that closes a brace opened inside the tag does not end it.
`InkParser/InkParser_Logic.cs:300-309` saves and restores a `tagActive` flag around every
brace to tell `A thing # {image}.jpg` from `A {red #red|blue #blue} sequence`.

**Breaks:** 1, 4.

### 1.6 String literals contain prose mode

`"Day {day}"` parses prose with inline logic inside the string (`parsingStringExpression =
true`, `InkParser/InkParser_Expressions.cs:285`). The braces can hold expressions with more
strings, so the lexer needs a mode stack that the parser drives. The quote ends the string
only because of the flag.

**Breaks:** 1, 4.

### 1.7 Numbers and identifiers overlap

An identifier may start with digits. Only all-digit names are rejected
(`Identifier`, `InkParser/InkParser_Logic.cs:402`).

| Source | Result |
|---|---|
| `VAR 2x = 7` then `~ temp y = 2x + 1` | prints `8` |
| `VAR 1e3 = 7` then `{1e3}` | prints `7`, not `1000` |

The lexer can't classify a token from its first character. And `1e3` is a number or a
variable depending on what is declared.

**Breaks:** 1, 4.

---

## 2. Line kinds are found by trial, not by sigils

### 2.1 Each line is tried against an ordered list of rules

`GenerateStatementLevelRules` (`InkParser/InkParser_Statements.cs:64`) builds the rule list
for each level, and `OneOf` tries them in order, rewinding after each failure:

1. divert
2. knot
3. choice
4. author warning
5. gather
6. stitch
7. `LIST`
8. `VAR`
9. `CONST`
10. `EXTERNAL`
11. `INCLUDE`
12. logic line
13. mixed prose and logic

Prose has no sigil: it is whatever no other rule matched.

**Breaks:** 2, 4.

### 2.2 Line-start keywords

`VAR`, `CONST`, `LIST`, `EXTERNAL`, `INCLUDE` and `TODO:` decide a line's kind as words, not
sigils.

| Source | Result |
|---|---|
| `VAR is a word I like.` | error: `Expected the '=' for an assignment of a value` |
| `INCLUDE is a verb.` | error: `Failed to load: 'is a verb.'` |
| `VARIABLE names are fun.` | prose (the keyword needs a word boundary) |

Prose can't start with these words, and the lexer must read a whole word to classify the
line.

**Breaks:** 2.

### 2.3 One sigil, many meanings: `-`

| Form | Meaning | Where |
|---|---|---|
| `- text` | gather | weave level; `- Dashes start lists.` prints without the dash |
| `- - text`, `-- text` | nested gather | weave level; inside braces an error: `You can't use a gather (the dashes) within the { curly braces } context` |
| `- cond:`, `- else:` | if/else branch | inside multiline braces |
| `- value:` | switch case | inside multiline braces |
| `- item` | sequence element | inside `{stopping: ...}` and the like |
| `->`, `->->`, `-> a ->` | divert, tunnel return, tunnel call | anywhere, also mid-line |
| `-x` | unary minus | expressions |

Which meaning applies depends on the block opened on earlier lines (1.2) and on characters
further along the line (`>`, and a `:` that may come much later).

**Breaks:** 1, 2, 4.

### 2.4 `=` counts decide the header kind

- `= name` is a stitch.
- `==`, `===` or any longer run is a knot; the trailing `=`s are optional.
- `== function name` is a function.

The same character also means assignment (`=`) and equality (`==`) in expressions.

**Breaks:** 2.

### 2.5 Choice lines have an implicit internal structure

After the bullets (`*`, `+`, as many as the depth, with optional spaces between them), a
choice line has an optional `(label)`, any number of `{condition}`s, then content split by
`[...]` into three parts (`InkParser/InkParser_Choices.cs:8`, `BracketedName` at `:210`,
`ChoiceCondition` at `:128`).

| Source | Result |
|---|---|
| `* (laughs) Hello` | choice `Hello`, labelled `laughs`: the aside is lost |
| `* {x} Hello` | `{x}` is a condition, not inline content |

A choice's text can't start with `(` or with inline logic.

**Breaks:** 2, 4.

### 2.6 Lines that carry no sigil but are not prose

These lines look the same as prose:

- the body lines of a choice;
- the body lines of a multiline branch;
- the lines between a `{` and its `}`.

Which block they belong to comes from earlier lines (section 3).

**Breaks:** 2, 3.

---

## 3. Nesting is implicit

ink ignores indentation, so it is not off-side. But apart from braces it has no closers
either: blocks end because something else begins.

### 3.1 Knots, stitches and functions have no end marker

A knot ends where the next `==` header begins (the break rules in
`InkParser_Statements.cs:64`). A stitch ends at the next `=` header. Everything in between
belongs to the open knot.

```ink
-> a
== a
Text in a
== b
```

Result: the warning `Apparent loose end exists where the flow runs out`, then at runtime `ran
out of content`. Nothing in the syntax says where `a` ends.

**Breaks:** 3.

### 3.2 Weave depth is a count, and the tree is built after parsing

Choices and gathers are parsed as one flat list. Each carries an `indentationDepth`, its
bullet count. `ConstructWeaveHierarchyFromIndentation` (`ParsedHierarchy/Weave.cs:102`)
groups them into nested weaves afterwards:

- a choice body runs until the next choice or gather of equal or lower depth;
- one gather closes every deeper level at once.

**Breaks:** 3, 4 (the tree is not the parse tree).

### 3.3 Depth can jump

`* * * Deep` followed by `- - back`, with no level 1 or 2 above them, compiles and runs:
choice `Deep`, then `back`. The fixture is `runtime/weaves/unbalanced_weave_indentation`.
Levels have neither openers nor closers.

**Breaks:** 3.

### 3.4 Branches inside braces end implicitly

The braces are explicit, but each `- cond:` branch runs until the next `-` or `}`. Since `-`
is taken by branches, a weave written inside a branch can't have gathers (2.3).

**Breaks:** 3.

### 3.5 Position doesn't mean scope

- Content before the first knot forms an implicit root block.
- `VAR`, `CONST`, `LIST` and `EXTERNAL` may appear inside knots
  (`runtime/knots/knot_stitch_gather_counts` declares a `VAR` inside a knot) and are still
  global.
- `INCLUDE` may appear on any line.

**Breaks:** 3.

---

## 4. The grammar needs backtracking and lookahead

### 4.1 The parser is a backtracking combinator parser

ink's `StringParser` offers `BeginRule`/`FailRule`/`SucceedRule`, `OneOf`, `Peek`,
`ParseUntil` and `Interleave` with terminator rules. Every alternative is a full trial parse
that is rewound on failure. inkz reproduces this with checkpoints
(`inkz-reference/src/compiler/core.zig:1-16`). Its spike report names the decisions that
need lookahead: a `{` at line start that is a block, an inline brace that is a conditional (a
`:` before its `}` at depth 0), and a `- expr:` branch versus a gather.

**Breaks:** 4.

### 4.2 Braces are decided by the longest successful trial

`InnerLogic` (`InkParser/InkParser_Logic.cs:314`) tries these in order:

1. a sequence annotation;
2. a condition expression followed by `:`;
3. `InnerConditionalContent`, `InnerSequence` and `InnerExpression`, keeping the first that
   reaches `}`. In ink's words, the rule "has to maximally cover the entire string within the
   { }".

So `{x}`, `{a|b}`, `{x: a|b}`, `{&a|b}`, `{x: one}` and `{stopping: ...}` are told apart only
after scanning to a `:` or `}` at depth 0. That is unbounded lookahead.

**Breaks:** 4.

### 4.3 Whether a word is a keyword depends on what follows

| Source | Result |
|---|---|
| `VAR stopping = false` then `{stopping: yes\|no}` | prints `yes`: the sequence keyword wins over the variable |
| `VAR shuffle = 2` then `{shuffle + 1}` | prints `3`: here it's the variable |
| `{once: hi}` | prints `hi`: a sequence |
| `VAR else = 1` then `{else}` | the declaration is accepted, the use is an error |

The words `stopping`, `cycle`, `shuffle`, `once`, `else`, `not`, `and`, `or`, `mod`, `has`,
`hasnt` and `function` are reserved in some places and free in others.

**Breaks:** 4.

### 4.4 A single parenthesised name is a list literal, not a grouping

An expression operand is
`OneOf(ExpressionList, ExpressionParen, ExpressionFunctionCall, ExpressionVariableName,
ExpressionLiteral)` (`InkParser/InkParser_Expressions.cs:191`).

| Source | Result |
|---|---|
| `~ temp u = (v)`, where `v` is a variable | error: `Could not find list definition that contains item 'v'` |

`(a, b)` is a list and `(a + b)` is a grouping. The parser can only tell them apart after a
whole operand, at the `,`, the `)` or the operator.

**Breaks:** 4.

### 4.5 Logic lines are parsed by trial

After `~`, the parser runs `OneOf(ReturnStatement, TempDeclarationOrAssignment, Expression)`
(`InkParser/InkParser_Logic.cs:28`). `~ x = 1`, `~ x == 1` and `~ f(x)` are each first tried
as an assignment, then rewound. A predictive parser can decide this from two tokens (a name,
then `=` or not), so the grammar can be fixed. ink's implementation backtracks anyway.

**Breaks:** 4.

### 4.6 Choices are parsed with a parser flag

`Choice` sets `_parsingChoice` (`InkParser/InkParser_Choices.cs:38`, reset at `:79`). The
flag changes where prose ends (1.3), and a debug assert in the same place forbids nesting.
How the choice text splits into "shown before choosing", "choice only" and "after choosing"
depends on where `[` and `]` fall among content, tags and inline logic.

**Breaks:** 1, 4.

### 4.7 Divert chains are classified at their end

`-> a`, `-> a ->`, `-> a -> b ->`, `-> a(x) -> b`, `->->` and `->-> b` are all parsed by
`MultiDivert` (`InkParser/InkParser_Divert.cs:9`). Whether the first target is a divert or a
tunnel call is known only at the end of the chain. `-> target` is also an expression (a
divert-target value), inside `~` lines and argument lists.

**Breaks:** 4.

### 4.8 Errors repeat because of backtracking

| Source | Result |
|---|---|
| `VAR a = 1` then `{a <> 2}` | `Expected right side of '<' expression but saw '> 2}'`, reported 6 times |

Each backtracked attempt re-parses the same characters and reports again. inkz keeps this
behaviour on purpose: "Diagnostics survive backtracking, as ink's errors do" (`core.zig`).
Diagnostics should come from a single pass that reads each token once.

**Breaks:** 4.

### 4.9 Whitespace and newlines are part of the grammar

- `Spaced(...)` and `Whitespace()` are interleaved everywhere.
- A newline after `:` turns an inline conditional into a block (1.2).
- Spaces between bullets are ignored (`* * *` is `***`).
- The space after `:` in `{x: yes|no}` is trimmed by rule (see the spike report).

A grammar over tokens has no place for these rules. They have to live in the lexer, where 1.2
shows they depend on earlier lines.

**Breaks:** 1, 4.

### 4.10 Parsing depends on declarations (not context-free)

The same syntax means different things depending on what a name is:

| Source | Result |
|---|---|
| `<- talk(-> then)`, where `then` is a divert-target parameter | error: `Since 'then' is a variable, it shouldn't be preceded by '->' here` |
| `-> f`, where `f` is a function | error: `f can't be diverted to. It can only be called as a function` |

More cases:

- **Divert parameters.** A divert-target parameter is declared as `-> then`, but must be
  passed as `then`.
- **Parenthesised names.** `(v)` is resolved as a list item, so it fails for a variable
  (4.4).
- **Digit-initial names.** `1e3` is a number unless a variable of that name exists (1.7).
- **Dotted paths.** `a.b` may be a read count of a knot's stitch or label, a list item
  (`List.item`), or a relative label lookup. Only the symbol table can tell.
- **One namespace.** Knots, stitches, labels, list items, variables and parameters share one
  namespace, so a list item `kitchen` and a knot `kitchen` collide
  (`03_lighthouse_night.ink` had to rename its knots).

A context-free parser can't give these different trees, so ink settles them after parsing,
or rejects them. kreate should make the kind of each reference visible in its syntax.

**Breaks:** 4.

---

## Summary

| # | Shortcoming | 1 Lexing | 2 Sigils | 3 Nesting | 4 Predictive |
|---|---|:-:|:-:|:-:|:-:|
| 1.1 | Comment pre-pass ignores mode; block comments span lines | ● | | | |
| 1.2 | Multiline braces change how later lines lex | ● | ● | | |
| 1.3 | Prose terminators set by parser flags | ● | | | ● |
| 1.4 | Arrows and glue recognised inside prose | ● | ● | | |
| 1.5 | Tags as a parser-tracked mode | ● | | | ● |
| 1.6 | Strings re-enter prose mode | ● | | | ● |
| 1.7 | Identifiers may start with digits (`1e3`) | ● | | | ● |
| 2.1 | Line kind by ordered trial | | ● | | ● |
| 2.2 | Line-start keywords (`VAR`, `INCLUDE`, ...) | | ● | | |
| 2.3 | `-` has seven meanings | ● | ● | | ● |
| 2.4 | `=` count decides header kind | | ● | | |
| 2.5 | Choice line's internal structure; `(text)` becomes a label | | ● | | ● |
| 2.6 | Unmarked body lines | | ● | ● | |
| 3.1 | Knots, stitches, functions never close | | | ● | |
| 3.2 | Weave depth by bullet count, tree built after parsing | | | ● | ● |
| 3.3 | Depth may jump | | | ● | |
| 3.4 | Branches end implicitly | | | ● | |
| 3.5 | Declarations anywhere, always global | | | ● | |
| 4.1 | Backtracking combinator parser | | | | ● |
| 4.2 | Brace kind by longest trial | | | | ● |
| 4.3 | Keywords that depend on what follows | | | | ● |
| 4.4 | `(a)` list literal vs grouping | | | | ● |
| 4.5 | Logic lines by trial | | | | ● |
| 4.6 | Choice parsing flag | ● | | | ● |
| 4.7 | Divert chains classified at their end | | | | ● |
| 4.8 | Errors repeated by backtracking | | | | ● |
| 4.9 | Whitespace and newlines in the grammar | ● | | | ● |
| 4.10 | Parse depends on declarations | | | | ● |

## What fits as it is

These parts of ink already satisfy the rules and can carry over in spirit:

- Inline braces are explicitly paired.
- Expressions are a precedence grammar, which a predictive parser handles once it is
  tokenised (Zig parses its own expressions by precedence climbing).
- `~` already works as a sigil for logic lines.
- Knot headers start with a fixed character.
- Tunnels (`-> t ->` / `->->`) and threads (`<-`) are explicit calls with explicit returns.

---

## Appendix A: The Zig model

What Zig 0.17.1 does, as the reference for "follow Zig". How kreate applies it, including
where it departs (inline logic in prose, only `//` comments, no recursion in the parser), is
in [goals.md](../goals.md), §2 and "Departures from Zig". Paths are relative to Zig's
`lib/std/zig/`.

- **No token spans lines.**
  - A line token ends *before* its `\n` (`tokenizer.zig:753`).
  - A `"..."` string that reaches a newline is invalid.
  - After an invalid token the tokenizer restarts at the next newline (`tokenizer.zig:389`).
  - The language reference: "There are no multiline comments. Zig has the property that each
    line of code can be tokenized independently."
- **Multiline constructs are runs of prefixed lines.**

  | Prefix | Token | Joined by |
  |---|---|---|
  | `//` | none, skipped | not joined |
  | `///` (exactly three slashes; `////` is a plain comment) | `doc_comment` | the parser takes the run and attaches it to the next declaration (`Parse.zig:3343`) |
  | `//!` | `container_doc_comment` | the same, for the enclosing file or type |
  | `\\` | `multiline_string_literal_line` | the parser loops over consecutive tokens (`Parse.zig:2255`); AstGen drops each `\\` and joins with `\n` (`AstGen.zig:11088`) |

  The join works on tokens, not lines: a blank line or a `//` comment between two `\\` lines
  does not end the string.
- **Line content is raw.**
  - After `\\`, the bytes are taken verbatim: `\\first {x} "q" \n` is exactly those bytes.
  - The tokenizer only finds where a token begins and ends. Escapes in `"..."` are decoded
    after tokenizing.
  - Comments and `\\` lines reject tabs and control bytes: `comment contains invalid byte:
    '\t'`.
- **Predictive, constant lookahead.**
  - From the header of `Parse.zig`: "must be 'predictive,' using only constant token lookahead
    and never backtracking ... look at the next k tokens ... where k is a fixed constant".
  - k reaches 3: `blk: {` (`Parse.zig:1403`) and `label: inline for` (`Parse.zig:2269`).
  - `.foo` versus `.{` needs 2 tokens.
- **Little else depends on lines.**
  - Blocks are `{ }` and statements end with `;`.
  - Identifiers can't start with a digit.
  - The only newline check in the parser is a warning for a `///` on the same line as code
    (`Parse.zig:3346`).
