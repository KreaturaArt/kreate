# kreate direction A: Script

A markup-first, ink-faithful design. The three samples are translated in
[01_last_ferry.kr](01_last_ferry.kr), [02_market_days.kr](02_market_days.kr) and
[03_lighthouse_night.kr](03_lighthouse_night.kr).

## Philosophy

A kreate script is a manuscript, not a program. Every line starts with a one- or two-character
sigil in a fixed column, the way a screenplay marks dialogue, action and transitions, and the
sigil alone says what the line is. Prose is the common case, so its sigil is the lightest one,
`|`, a margin rule with the text after it taken as it is. Logic, choices, branches and
structure each have their own sigil, and every block ends on a closer line of its own, `;`,
so the writer, the formatter and the parser all see the same outline with nothing implied.
The feature set stays ink's, almost one for one: knots, stitches, weave, labels and read
counts, sticky, once-only and fallback choices, alternatives, conditionals, variables,
functions, tunnels, threads, lists and tags. Only the spelling changes, and only where ink's
spelling breaks [goals.md](../../../goals.md). Syntax is borrowed from Zig only where a
dialogue script needs a mechanism (line tokens, a second scanner for inline logic, `@"name"`,
enum-literal list items, `if (c) a else b`). It never imposes code shape on the prose.

## Sigils

**The sigil column.** The tokenizer reads the first token of each line (after leading spaces)
from its own small table, longest match first. These are *column tokens*. They are a different
token class from the operators that use the same characters later on a line. That is how
"first token decides the kind" is a rule about tokens and not about guessing.

| Sigil | Line kind | Example |
|---|---|---|
| `\|` | prose line: printed text to the end of the line | `\| The wind came off the water.` |
| `#` | tag line: tags the line above it, or at the start of a knot or file, tags the knot or file | `# mood: cold` |
| `~` | logic: statement or declaration | `~ coins += offer`, `~ VAR day = 1` |
| `->` | divert | `-> harbour.booth`, `-> (finale)`, `-> END` |
| `>>` | tunnel call | `>> weigh(2)` |
| `<<` | tunnel return, optionally diverting instead | `<<`, `<< sold_out` |
| `<-` | thread | `<- exits(.kitchen, -> turn)` |
| `*` | once-only choice (opens a block) | `* (wander) : Walk along the pier first` |
| `+` | sticky choice (opens a block) | `+ if #look < 4 : Listen to the sea` |
| `-` | gather point, optionally labelled | `- (booth)` |
| `==` | knot or function (opens a block) | `== customer(who, budget, when_done)`, `== function triangle(n)` |
| `=` | stitch (opens a block, only inside a knot) | `= deck` |
| `?` | conditional or sequence (opens a block) | `? stock <= 0`, `? shuffle` |
| `?=` | switch (opens a block) | `?= Lamp` |
| `:` | next branch: ends the previous branch of a `?` or `?=` block | `: profit > 0 \| Not bad.`, `: .lit`, `: \| Slap. Slap.` |
| `;` | closes a block; knots, stitches and functions repeat their name | `;`, `; harbour` |
| `//` | comment (not a token) | `// Functions` |

**Marks after the column.** Only two characters switch the rest of a line to text:

| Mark | Meaning | Example |
|---|---|---|
| `\|` | printed text follows: a choice's echoed text, or a branch's first line | `* \| 'Is it always this empty?'`, `? present \| {who} was here.` |
| `:` | menu-only text follows (choices only) | `* : Knock on the glass` |

**Reference marks** (see [Namespaces](#namespaces)):

| Mark | Reference kind | Example |
|---|---|---|
| `name` | value: variable, constant, parameter, temp, list variable | `coins` |
| `name(...)` | call: function, external, built-in, list cast | `price_of(spice)`, `Room(n)` |
| `-> path` | place value (knot, stitch, label) | `-> turn`, `TURNS_SINCE(-> look)` |
| `#path` | read count of a place | `#pier.gulls > 0` |
| `.item`, `List.item` | list item | `.kitchen`, `Lamp.dark` |
| `ref name` | a variable passed by reference | `lower(ref offer, 2)` |
| `@"text"` | any text as a name (keyword escape) | `@"if"` |

**Inside text** (prose lines, tag lines, choice text, branch text) only three characters are
special, the same three in every kind of text:

| Characters | Meaning |
|---|---|
| `{ ... }` | inline logic: `{expr}`, `{if (c) a else b}`, `{cycle "a", "b"}` |
| `\{` `\}` `\\` | a literal `{`, `}`, `\` |
| `\` as the last byte | glue: no line break; spaces before the `\` are kept |

Everything else is literal, including `//`, `#`, `|`, `:`, `[`, `]`, `->`, `<-`, `"` and `'`.
In string literals `"..."`, `\"` and `\\` are escapes, and a raw `{` or `}` is an error
(`\{` and `\}` are allowed). A string never looks as if it interpolates.

## Open questions

### Namespaces

**Decision: one namespace for top-level names, members owned by their container, and a kind
mark on every reference.**

- Knots, functions, variables, constants, lists and externals share one file-level namespace.
  The one deliberate pair is an `EXTERNAL` and the function of the same name that serves as
  its fallback.
- Members belong to a container, as Zig's fields and enum values belong to their type.
  Stitches and labels belong to their knot (labels may also belong to a stitch). List items
  belong to their list. Members are reached by a path (`pier.gulls`, `Room.kitchen`), or by a
  short form where that is unambiguous: a label inside its own knot (`look`), an item that is
  unique across lists (`.kitchen`).
- Parameters and temps belong to the block that declares them. As in Zig they can't shadow a
  visible name.
- The reference marks itself (table above): `x` is a value, `x(...)` is a call, `-> x` is a
  place, `#x` is a read count, `.x` is a list item. A divert through a variable puts the
  expression in parentheses: `-> (then)`.

**Rationale.** goals §4.4 asks that the parser never consult declarations. With a mark on
every reference, the parse tree records what the author meant, and the resolver only checks
that the named thing is of that kind. That gives errors such as "`kitchen` is a knot; a list
item is written `.kitchen`". One namespace keeps the rule a script reader needs short: a
top-level name means one thing in the file. Separate namespaces per kind would let `turn` be a
knot, a variable and a function at once. The marks would make that parseable but not
readable. Putting items and stitches under their container removes ink's real collision (sample
3's `in_kitchen`). The knots are back to `kitchen`, `stairs`, ... next to `.kitchen` and
`.stairs`. ink's divert-parameter quirk (declared `-> then`, passed `then`) goes away. A place
parameter is an ordinary parameter: it is passed as `-> turn` and diverted to as
`-> (then)`.

### Sigils

**Decision.**

- **Prose `|`.** It is one narrow character that reads as a margin. It never starts an English
  sentence, and it is not an operator. After `|` the tokenizer takes one text token to the end
  of the line.
- **Logic `~`.** It is ink's sigil and already a statement prefix to ink authors. Declarations
  use it too, with ink's keywords (`~ VAR`, `~ CONST`, `~ LIST`, `~ EXTERNAL`, `~ temp`), so
  no line starts with a keyword.
- **Choices `*` (once-only) and `+` (sticky).** Kept from ink, because they are ink's most
  recognisable marks. Each choice is a block closed by `;`. A nested choice is simply a
  choice inside an open choice body. No bullets are counted.
- **Choice text.** It follows the header (`(label)`, `if cond`) after one of two marks:
  - `:` gives menu-only text, ink's `[...]` and the common case in all three samples;
  - `|` gives echoed text, ink's plain choice text. It is the same mark as prose, because it
    is printed.
- **Gathers and labels `-`.** `- (name)` is ink's labelled gather. A choice group needs no
  gather marker: the choices' `;` already end them, and flow that falls through a choice's
  `;` continues after its group. A bare `-` is a gather point that splits two choice groups
  that would otherwise be adjacent.
- **Headers.**
  - `==` opens a knot or (`== function`) a function, and `=` opens a stitch. These are ink's
    marks, but as two fixed tokens, not `=` counts.
  - `?` opens a conditional (`? cond`) or a sequence (`? stopping`, `? cycle`, `? once`,
    `? shuffle`).
  - `?=` opens a switch.
  - `:` starts each later branch (`: cond`, `: value`, `: else`, or a bare `:` for a sequence
    element), the role ink gives `- cond:` inside braces.
- **Block close `;`.** One character for every block. Knots, stitches and functions repeat
  their name (`; harbour`), like a markup end tag. A missing closer is then reported at the
  right place, and knot bodies can stay flush left, as in ink.
- **Flow `->`, `>>`, `<<`, `<-`.**
  - `->` diverts (ink).
  - `>>` calls a tunnel ("step in") and `<<` returns from it ("step out"). `<< target` is
    ink's `->-> target`. ink's chain `-> a -> b ->` is two `>>` lines.
  - `<-` starts a thread (ink).
  - Every flow sigil is two characters, so the column stays fixed.
- **Tags `#`.** A tag line annotates the line above it. This is exactly where ink authors put
  tags (`text # tag`), now on a line of its own. At the start of a knot or file it tags the
  knot or file, which also covers ink's global and knot tags.
- **Special in text: `{`, `}`, `\` only.**
  - `{ }` is inline logic, read by a second scanner within the text token (goals §2.7).
  - `\` escapes, and as the last byte it is glue. ink's `<>` would make `<` special in prose.
    A trailing backslash is a line-continuation every reader already knows.

**Rationale.** Each sigil does one job in its position, and none can be mistaken for prose
because prose has its own. Characters that ink authors know keep the meaning they had in ink
wherever the rules allow it (`*`, `+`, `-`, `~`, `->`, `<-`, `==`, `=`, `#`). They change only
where ink broke a rule: `[]` (§2.8), `<>` and `->->` (prose and the column), multiline `{`
(§1.2), `- cond:` (§2.3). The column table is one or two characters wide, so a formatter can
align it and a reader can scan the left edge of a page to see its structure.

### Features

**Decision: keep almost all of ink, reshaped only where a rule forces it.**

Kept with ink's meaning:

- knots, stitches, first stitch as default, knot and stitch parameters;
- diverts (local, dotted, `END`, `DONE`), divert targets as values and parameters;
- weave: nested choices, gathers, labels, read counts (`#label`), `TURNS_SINCE(-> label)`;
- once-only, sticky, conditional, labelled and fallback (`* else`) choices;
- echoed and menu-only choice text;
- glue (right glue);
- alternatives: stopping, cycle, once and shuffle, including shuffle once and shuffle stopping,
  inline and as blocks;
- conditionals: if, else-if chains, else, switch, inline conditional text;
- `VAR`, `CONST`, `temp`, all of ink's value types, arithmetic, `mod`, `++`, `+=`, `-=`;
- strings, concatenation, substring test;
- functions: return values, functions that print text, inline calls, `ref` parameters,
  recursion;
- tunnels: with parameters, chained, return with divert;
- threads: with parameters, inside conditionals, ended by `-> DONE`;
- `LIST`: initial values and explicit values, every operator and every `LIST_*` built-in,
  casts `Room(n)`, mixed-list values;
- tags: global, knot, line and choice, with dynamic content;
- `EXTERNAL` with a kreate fallback, and every built-in.

Reshaped, each the smallest change that satisfies the rules:

- **Choice text** has two parts, not three. ink's `[...]` splits the text at any point. With
  `[` and `]` plain prose (§2.8), a choice shows its `:` or `|` text in the menu and prints the
  `|` text only. A trailing glue on echoed text still covers `'No.'[] I didn't explain.`
  (`* | 'No.' \` plus a body line). The mixed form `'One ticket[.'],' I said ...'` is written
  as menu text plus a printed line.
- **Glue** is right glue only: a trailing `\`. Left glue (`<>` at a line's start) is written
  as right glue on the line before.
- **Inline alternatives and conditionals** hold expressions, usually strings:
  `{shuffle "a", "b"}`, `{if (#booth > 1) ", still"}`. ink's `{a|b}` holds prose. Here `|`
  and `:` end an expression and start text to the end of the line, so they can't separate
  prose inside braces, and prose keeps the same three special characters everywhere (§2.6).
  When a whole line varies, use the block form, whose branches hold real prose lines
  (`? stopping` / `: | ...`).
- **Strings don't interpolate** (ink shortcoming 1.6). Use concatenation (`"Day " + day`) or
  `if (c) a else b`.
- **Operators.**
  - `?` and `!?` are spelled `has` and `hasnt`, ink's own aliases, so `?` is free for the
    column.
  - `&&`, `||` and `!` are spelled `and`, `or` and `not`. These are also ink's aliases, and
    they read as prose.
  - `!=` stays.
- **A divert through a variable** puts the variable in parentheses: `-> (finale)`, `>> (x)`,
  `<- (x)`. Place parameters are plain parameters.
- **`ref`** is written at the call site too (`take(ref from, ref into, .oil_can)`), so a call
  that changes a variable shows it.
- **A same-line divert** (`* [Go below] -> below`) moves to its own line. Every line is one
  statement.
- **Temps** are scoped to the block that declares them (§3.5). Every sample declares its temps
  at the top of the knot, so this changes nothing there.

Dropped:

- block comments: use `//` lines;
- `TODO:` author warnings: use `// TODO`;
- Unicode identifiers: use `@"..."` (goals §1.8);
- ink's three-part `[]` choice text and left glue, both replaced as described above.
- `INCLUDE` is kept as `~ INCLUDE "file.kr"`, at file scope only. It isn't used in the
  samples.

## Feature mapping

| ink feature | kreate construct |
|---|---|
| plain text line | `\| text` |
| `// comment` | `// comment` |
| `/* block comment */` | dropped: a run of `//` lines |
| line tag `text # t` | `\| text` then `# t` on the next line |
| global tags (top of file) | `# t` lines at the top of the file |
| knot tags | `# t` lines as the first statements of the knot |
| choice tag | `# t` line directly after the choice line |
| dynamic tag `# coins: {coins}` | `# coins: {coins}` |
| `=== knot ===` | `== knot` ... `; knot` |
| `= stitch` | `= stitch` ... `; stitch` |
| first stitch as default | same |
| `=== function f(x) ===` | `== function f(x)` ... `; f` |
| knot parameters `=== k(a, -> t) ===` | `== k(a, t)` |
| `-> knot`, `-> knot.stitch`, `-> label` | same |
| `text -> target` (same-line divert) | `\| text`, then `-> target` |
| `-> END`, `-> DONE` | same |
| glue `<>` at end of text | `\` at end of text |
| glue `<>` at start of text | dropped: `\` at the end of the previous line |
| once-only choice `*` | `* ...` ... `;` |
| sticky choice `+` | `+ ...` ... `;` |
| `* [menu only]` | `* : menu only` |
| `* echoed` | `* \| echoed` |
| `* a[b]c` (mixed) | dropped: `* : ab` plus `\| ac` in the body (or `* \| a \` plus `\| c` when b is empty) |
| conditional choice `* {c} [t]` | `* if c : t` |
| labelled choice `* (x) [t]` | `* (x) : t` |
| fallback choice `* ->` | `* else` |
| nested weave `* *`, `- -` | a choice block inside a choice body; text after the inner group |
| gather `-` | implicit: flow after a choice's `;` continues after the group; bare `-` to split groups |
| labelled gather `- (x) text` | `- (x)` then `\| text` |
| read count `x`, `k.x` in expressions | `#x`, `#k.x` |
| `READ_COUNT(-> x)` | `#x` |
| `TURNS_SINCE(-> x)` | same |
| `{a\|b\|c}` stopping | `{stopping "a", "b", "c"}`, or block `? stopping` / `: \| a` / `;` |
| `{&a\|b}` cycle | `{cycle "a", "b"}`, or `? cycle` |
| `{!a\|b}` once | `{once "a", "b"}`, or `? once` |
| `{~a\|b}` shuffle | `{shuffle "a", "b"}`, or `? shuffle` |
| `{stopping: - a - b}` (and cycle, shuffle, once) | `? stopping` / `: \| a` / `: \| b` / `;` |
| `{c: a\|b}` | `{if (c) "a" else "b"}` |
| `{c: a}` | `{if (c) "a"}` |
| `{c: a}` as a whole line | `? c \| a` / `;` |
| `{ c: ... - else: ... }` | `? c` / `: else` / `;` |
| `{ - c1: ... - c2: ... - else: ... }` | `? c1` / `: c2` / `: else` / `;` |
| switch `{ x: - v: ... - else: ... }` | `?= x` / `: v` / `: else` / `;` |
| `VAR x = v` | `~ VAR x = v` |
| `CONST X = v` | `~ CONST X = v` |
| `~ temp x = v` | `~ temp x = v` (block-scoped) |
| `VAR t = -> knot` (divert target) | `~ VAR t = -> knot` |
| `-> t` through a variable | `-> (t)` |
| `+ - * / mod`, `++`, `+=`, `-=` | same |
| `&&`, `\|\|`, `!` / `and`, `or`, `not` | `and`, `or`, `not` |
| `==`, `!=`, `<`, `<=`, `>`, `>=` | same |
| string `"..."`, concatenation `+` | same; no `{}` inside strings |
| `"...{x}..."` (interpolated string) | dropped: concatenation or `if (c) a else b` |
| `s ? "sub"`, `s !? "sub"` | `s has "sub"`, `s hasnt "sub"` |
| `~ return v` | same |
| function printing text | same: text lines in the function body |
| inline call `{f(x)}` | same |
| `ref` parameter | `ref` in the parameter and at the call site |
| recursion | same |
| tunnel `-> t ->` | `>> t` |
| chained tunnels `-> a -> b ->` | `>> a` / `>> b` |
| tunnel then divert `-> a -> b` | `>> a` / `-> b` |
| `->->` | `<<` |
| `->-> target` | `<< target` |
| thread `<- k(args)` | same |
| `EXTERNAL f(x)` with ink fallback | `~ EXTERNAL f(x)` plus `== function f(x)` |
| `RANDOM`, `SEED_RANDOM`, `MIN`, `MAX`, `INT`, `FLOOR`, `FLOAT`, `TURNS`, `CHOICE_COUNT` | same |
| `LIST L = a, (b), c = 5` | `~ LIST L = a, (b), c = 5` |
| list item `a`, `L.a` | `.a`, `L.a` |
| list literal `(a, b)`, `()` | `(.a, .b)`, `()` |
| `+`, `-`, `^`, `+=`, `-=`, `++`, `<`, `>=`, `==` on lists | same |
| `l ? a`, `l !? a`, `has`, `hasnt` | `l has .a`, `l hasnt .a` |
| `LIST_COUNT`, `LIST_MIN`, `LIST_MAX`, `LIST_ALL`, `LIST_INVERT`, `LIST_RANGE`, `LIST_RANDOM`, `LIST_VALUE` | same |
| cast `Room(n)` | same |
| `INCLUDE file` | `~ INCLUDE "file.kr"` (file scope) |
| `TODO: note` | dropped: `// TODO: note` |
| Unicode identifiers | dropped: `@"..."` |

## Grammar

**Lexing.** Every line starts in the column state. Leading spaces are skipped. Then:

- `//` starts a comment to the end of the line (`///` and `//!` are errors);
- otherwise the longest column sigil from the table is read;
- anything else is an invalid token, and the tokenizer resumes at the next line.

The column sigil picks the mode for the rest of the line:

- `|` and `#` take one text token to the end of the line;
- every other sigil continues in expression mode.

In expression mode:

- `|` or `:` ends the mode and takes the rest of the line as one text token (`SAID` or
  `MENU`);
- `"` reads a string, which must close on the same line;
- `//` reads a comment;
- otherwise the tokenizer reads names, keywords, numbers and operators.

A text token never contains a comment, because prose may say `//`. A tab, a control byte or a
lone `\r` is an error anywhere. Text tokens are read again by the second scanner (`text`
below). Each `{...}` inside them is tokenized with the expression rules and ends at the first
raw `}`. It can't contain `{`, `|` or `:`, and strings in it can't contain a raw `}`.

Notation: `^"x"` is a column token. A plain `"x"` is a token later on the line. `PROSE` is
`^"|"` with its text, `TAG` is `^"#"` with its text, and `SAID` and `MENU` are the text tokens
opened by `"|"` and `":"`.

```ebnf
file        = { top_item } .
top_item    = declaration | knot | function | statement .
declaration = ^"~" ( "VAR" IDENT "=" expr | "CONST" IDENT "=" expr
                   | "LIST" IDENT "=" list_entry { "," list_entry }
                   | "EXTERNAL" IDENT "(" [ IDENT { "," IDENT } ] ")"
                   | "INCLUDE" STRING ) .
list_entry  = "(" item_def ")" | item_def .               (* "(...)": in the initial value *)
item_def    = IDENT [ "=" NUMBER ] .

knot        = ^"==" IDENT [ params ] block { stitch } ^";" IDENT .
function    = ^"==" "function" IDENT params block ^";" IDENT .
stitch      = ^"=" IDENT [ params ] block ^";" IDENT .
params      = "(" [ param { "," param } ] ")" .
param       = [ "ref" ] IDENT .

block       = { statement } .
statement   = PROSE | TAG | logic | divert | tunnel | thread | gather
            | choice | conditional | switch | sequence .

logic       = ^"~" ( "temp" IDENT "=" expr
                   | "return" [ expr ]
                   | expr [ ( "=" | "+=" | "-=" ) expr | "++" | "--" ] ) .
divert      = ^"->" ( "END" | "DONE" | target ) .
tunnel      = ^">>" target | ^"<<" [ target ] .
thread      = ^"<-" target .
target      = path [ args ] | "(" expr ")" .
gather      = ^"-" [ "(" IDENT ")" ] .

choice      = ( ^"*" | ^"+" ) [ "(" IDENT ")" ] [ "if" expr ]
              ( MENU | SAID | "else" ) block ^";" .
conditional = ^"?" expr [ SAID ] block { branch } ^";" .
switch      = ^"?=" expr { branch } ^";" .
sequence    = ^"?" seq_kind { branch } ^";" .
seq_kind    = "stopping" | "cycle" | "once" | "shuffle" [ "once" | "stopping" ] .
branch      = ^":" [ "else" | expr ] [ SAID ] block .
    (* in a conditional: ": expr" is else-if; in a switch: ": expr" is a case;
       in a sequence: a bare ":" is an element; ": else" ends a conditional or switch *)

expr        = "if" "(" expr ")" expr [ "else" expr ] | or_expr .
                                   (* "else" may be left out only directly in inline logic *)
or_expr     = and_expr { "or" and_expr } .
and_expr    = cmp_expr { "and" cmp_expr } .
cmp_expr    = add_expr [ ( "==" | "!=" | "<" | "<=" | ">" | ">=" | "has" | "hasnt" ) add_expr ] .
add_expr    = mul_expr { ( "+" | "-" ) mul_expr } .
mul_expr    = unary { ( "*" | "/" | "mod" | "^" ) unary } .
unary       = [ "-" | "not" ] primary .
primary     = NUMBER | STRING | "true" | "false"
            | IDENT [ args | "." IDENT ]     (* value; call or cast; qualified list item *)
            | "." IDENT                      (* list item *)
            | "#" path                       (* read count *)
            | "->" path                      (* place value *)
            | "(" [ expr { "," expr } ] ")" . (* empty list, grouping, list literal *)
path        = IDENT { "." IDENT } .
args        = "(" [ arg { "," arg } ] ")" .
arg         = "ref" IDENT | expr .

(* second scanner, over the bytes of PROSE, TAG, SAID and MENU *)
text        = { CHAR | "\{" | "\}" | "\\" | inline } [ "\" ] .  (* final "\": glue *)
inline      = "{" ( expr | seq_kind expr { "," expr } ) "}" .
```

Semantic rules the grammar doesn't carry:

- **Placement.**
  - Declarations are only legal at file scope.
  - Knots and functions are only legal at file scope.
  - Stitches are only legal inside knots.
  - Functions contain no choices, diverts, tunnels or threads.
- **Tag runs.** A tag run directly after a prose line, a choice line or a branch line with
  text tags that line. At the start of a file it tags the file, and at the start of a knot or
  stitch it tags that block, which, as in ink, also gives its tags to the first line.
  Anywhere else a tag run is an error.
- **Choice groups.** A choice group is a maximal run of adjacent choices (interleaved `<-`
  lines and comments allowed). When flow reaches a group, it offers the choices and stops.
  Flow that falls through a choice's `;` continues after its group.
- **Text trimming.** Text is trimmed at both ends, except that spaces before a glue `\` are
  kept. In menu text a trailing glue is ignored.
- **The root flow.** It is the file's top-level statements, run in order. Declarations, knots
  and functions are not statements and are skipped.

**Limits** (TigerStyle):

- 64 open blocks;
- 32 nested expression levels;
- 16 inline logic spans per text token;
- 4096 bytes per line;
- 255 arguments.

The parser keeps open blocks on an explicit stack bounded by the first limit (goals §4.6).

## LL(k) and line independence

**Decisions that look past the first token.** k is counted from the token that starts the
construct.

| Decision | Tokens inspected | k |
|---|---|---|
| `~` line: declaration, `temp`, `return` or expression statement | `~` + keyword or not | 2 |
| `~ return` with or without a value | `~` `return` + expression start or column token | 3 |
| `~ expr` then assignment operator, `++`, `--` or nothing | after the expression, 1 token | 1 |
| `==`: knot or function | `==` + `function` or IDENT | 2 |
| `?`: conditional or sequence | `?` + sequence keyword or expression start | 2 |
| `? shuffle` plain, once or stopping | `?` `shuffle` + `once`/`stopping`/other | 3 |
| `:` branch: `else`, condition or case, text, or bare | `:` + next | 2 |
| choice header: label, `if`, `:`, `\|`, `else` | `*`/`+` + next | 2 |
| `-` with or without a label | `-` + `(` or column token | 2 |
| `->`: `END`, `DONE`, path or `(expr)` | `->` + next | 2 |
| `<<` with or without a target | `<<` + IDENT/`(` or column token | 2 |
| `; name` versus `;` | fixed by the production being closed | 1 |
| primary after IDENT: call, qualified item or value | IDENT + `(`/`.`/other | 2 |
| `(`: empty list or grouping/list | `(` + `)` or expression start | 2 |
| inline `{`: sequence or expression | `{` + sequence keyword | 2 |
| inline `{shuffle once` / `{shuffle stopping` | `{` `shuffle` + next | 3 |
| argument or parameter with `ref` | `ref` or not | 1 |

The maximum is 3, as in Zig (`blk: {`). No decision scans for a later `:` or `}` (ink
shortcomings 4.2, 4.7):

- a choice's label must be `(name)` and its condition must start with `if`, so `* (` can only
  be a label;
- a conditional starts with `?` and a sequence with `? keyword`, so no brace contents are
  needed;
- tunnel calls (`>>`) and diverts (`->`) differ by their first token, not by the end of a
  chain.

**Each goals.md rule.**

- **§1.1 and §1.5, line-independent modes.** Every line starts in the column state. The rest of
  the line's mode is chosen only by characters read on that line: the column sigil, a `|` or
  `:` in expression mode, a `"`, or a `//`. The parser never changes how the tokenizer reads.
- **§1.2 to §1.4, tokens.**
  - No token crosses a newline: text tokens and comments end before it, and an unclosed string
    is invalid.
  - There are no block comments.
  - After an invalid token the tokenizer resumes at the next line.
- **§1.6 to §1.9.**
  - Tabs and control bytes are errors.
  - Source is UTF-8, with `\r\n` accepted.
  - Identifiers are Zig's, plus `@"..."`; `1e3` is a number.
  - Newlines are not grammar tokens. Every line begins with a column token, and no column
    token can continue an expression or a path, so constructs end where the next line
    begins. One statement per line is a lexical fact, not a grammar rule.
- **§2.1 to §2.3, runs of prefixed lines.** Multi-line constructs are runs of prefixed lines:
  a paragraph is `|` lines, and a tag set is `#` lines. They join by token adjacency, so
  comments and blank lines don't break a run.
- **§2.4 and §2.5, line kinds.**
  - The first token decides the line kind (table above).
  - No line starts with a keyword: `VAR` and the others follow `~`.
  - Keywords are reserved everywhere, and `@"name"` escapes them.
- **§2.6 to §2.8, special characters.**
  - Text has one fixed special set, `{ } \`, in prose, tags, choice text and branch text
    alike.
  - Whether a character is text or syntax depends only on the lexical mode, never on the line
    kind or a parser flag. `[`, `]`, `|`, `#`, `->`, `<-` and `//` are literal in all text.
  - `{` and `}` are special in strings too (raw ones are errors).
  - Inline logic is found by the second scanner inside the token and ends at the line end.
- **§2 comments.** `//` is the only comment, and `///` and `//!` are errors. Files carry their
  metadata as tags.
- **§3.1 to §3.3, explicit blocks.**
  - Every block opens with an opener sigil (`==`, `=`, `*`, `+`, `?`, `?=`) and ends with `;`.
  - Nothing closes because a later header begins: a knot without `; name` is an error at the
    next `==`.
  - Weave depth is the nesting of choice blocks, not a bullet count.
  - A gather is a position, not a closer.
- **§3.4, depth can't jump.** A nested choice exists only inside an open choice body, a stitch
  only inside a knot.
- **§3.5, scope by position.** `VAR`, `CONST`, `LIST` and `EXTERNAL` are legal only at file
  scope. Temps and parameters are scoped to their block. Indentation is layout for the
  formatter only.
- **§4.1 and §4.2, predictive parsing.** The grammar is LL(3), with each choice decided as
  tabulated, and there is no backtracking.
- **§4.3, no parser modes.** The text switches are lexical, and the parser sets no flags. A
  `|` or `:` after `~ x = 1` lexes fine and is reported as "text is only allowed after a
  choice or branch header".
- **§4.4, references.** Diverts (`-> p`), calls (`f(...)`), values (`x`), place values
  (`-> p`), read counts (`#p`), list items (`.i`) and numbers all look different.
- **§4.5 and §4.6.** Each token is read once. The parser keeps an explicit, bounded block
  stack.

**Tensions, stated honestly.**

1. **The column reuses characters.**
   - The column `*`, `+`, `-`, `=`, `==` and `:` are operators or text marks later on a line,
     and the column `#` (tag) is the read-count mark later on.
   - They are different token classes, so the grammar is unambiguous, and the column state is
     simply the line-start state of §1.1.
   - But a reader must learn that the left edge has its own alphabet. ink's `-` problem (2.3)
     is avoided because a meaning never depends on enclosing blocks, but some characters still
     carry two meanings, told apart by position.
2. **Branch lines end the previous branch.**
   - A `:` closes the branch before it and opens the next, as Lua's `elseif` or Zig's
     `} else {` do. The `?` block as a whole has an explicit `;`.
   - This is an explicit token, not ink's "runs until the next `-`" with an overloaded dash.
   - A branch still has no closer of its own. Giving each branch a `;` would add a line per
     branch to every switch.
3. **The gather is semantic.** Flow falls through a choice's `;` to the end of its group. This
   matches ink's behaviour but has no token. A bare `-` exists only to separate groups.
4. **Inline logic is code-shaped.** `|` and `:` are text switches and prose's special set must
   stay `{ } \`, so in-sentence alternatives and conditionals hold strings
   (`{if (c) "the same" else "a"}`). That is less markup-like than ink's `{c:the same|a}`. The
   block forms keep prose for whole-line variation, and the samples use them wherever a whole
   line varies.
5. **Text can't carry a trailing comment,** since prose may say `//`. Comments go on their own
   lines.
6. **Named closers are redundant on purpose.** `; harbour` repeats a name the parser already
   knows. The repetition buys exact error locations and flat knot bodies.

## Trade-offs

**Strengths**

- ink authors can port scripts almost mechanically. The samples keep ink's structure, line
  order and nearly all its sigils. They grow by about a quarter in non-blank lines (538 to
  678), mostly from `;` lines; the choice-heavy sample 1 grows by half.
- Prose dominates the page. One narrow `|` and no quotes, so dialogue with `'`, `"`, `#`, `[`,
  URLs and arrows needs no escapes.
- The left edge is an outline. Each line's kind is visible in its first one or two characters,
  so the script is easy to grep, diff and format, and every line is one statement.
- References mark their kind (`-> kitchen`, `.kitchen`, `#kitchen`, `kitchen()`, `kitchen`),
  so parsing needs no declarations, errors can say what was meant, and knots no longer
  collide with list items.
- Blocks are fully explicit, and named closers on knots, stitches and functions give precise
  diagnostics while knot bodies stay flush left as in ink.
- Tags sit under the line they annotate, which matches where ink authors already put them.
- The whole ink feature set survives, including threads, tunnels with return overrides, lists
  and all built-ins.

**Weaknesses**

- Many closer lines: every choice and every conditional needs a `;`, so ink's one-line
  `+ [Go below] -> below` becomes three lines.
- The column alphabet overlaps the expression alphabet (`*` choice or times, `#` tag or count,
  `:` branch or menu text), told apart by position only.
- Inline alternatives and conditionals take strings, not prose, so varied words inside a
  sentence look like code. The whole-line block forms are wordier than ink's inline braces.
- ink's three-part `[]` choice text and left glue are gone. The mixed case repeats text, and a
  shared ending needs glue on every line that leads into it.
- A branch line `:` ends the previous branch without a closer of its own, and the gather after
  a choice group is implicit flow, not a token.
- Dynamic diverts need parentheses (`-> (then)`), and `ref` is repeated at every call site.
- Strings can't interpolate, so building text in logic needs `+` or `if (c) a else b`.
