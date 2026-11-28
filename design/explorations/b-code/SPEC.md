# kreate, direction B: Code

## Philosophy

A story is a program. Scenes are procedures that you `goto` (and never come back from) or
`call` (and `return` from). A `menu` is a statement that runs its body, collects the choices
registered there, shows them and runs the chosen body; the code after the menu is the gather.
State is variables, enums and sets of enum members. Everything is free-form Zig tokens with
`{ }` and `;`, parsed by Zig's grammar machinery, and the one thing that isn't code is prose:
a `\\` line token, Zig's multiline string line, printed as one line of output. There are only
three kinds of line (prose, comment, code), there's one way to write each construct, and
every reference says what it is by where it stands: `goto x` is a scene, `x()` a function,
`x` a variable, `.x` an enum member.

## Sigils

Prose and strings are scanned twice, as Zig decodes string escapes: the tokenizer only finds
where the token ends, and a second scanner then reads its bytes. Inside them only `{`, `}`
and `\` are special (and `"` in a string). Code outside prose uses Zig's punctuation; `#`,
`|`, `[`, `]`, `~`, `^`, `%`, `?`, `'`, `` ` `` and `$` are invalid in code and reserved.

| Sigil or keyword | Kind | Example |
|---|---|---|
| `\\` | Prose line token: from `\\` to the end of the line, printed as one output line | `\\The wind came off the water.` |
| `{ expr }` in prose or a string | Inline logic: one expression, printed (`null` prints nothing) | `\\Day {day}. {if (x) "Yes."}` |
| `\{` `\}` `\\` | Escapes in prose and strings | `\\a \{literal\} brace and a \\ backslash` |
| `\"` | Escape in strings only | `tag "say: \"hi\"";` |
| `\` as the last byte of a prose line | Glue: no line break after this line | `\\She raised an eyebrow, \` |
| `//` | Comment to the end of the line (`////...` too) | `// The day loop` |
| `///`, `//!` | Reserved: tokenizer errors | |
| `"..."` | String, one line, with inline logic | `tag "coins: {coins}";` |
| `{ }` `;` | Block, end of statement | `if (a) { b = 1; }` |
| `name:` | Label on a block, `menu` or `choice` | `booth: menu {` |
| `.name` | Enum member (never a variable) | `here = .kitchen;` |
| `.{ ... }` | Set literal | `.{ .oil_can, .logbook }`, `.{}` |
| `a.b` | Member: of an enum, a scene (nested scene, label) | `Room.kitchen`, `goto deck.rail;` |
| `&x` | Pointer to a variable, only as a call argument | `lower(&offer, 2);` |
| `p.*` | Read or write through a pointer | `amount.* = 1;` |
| `name(...)` | Function call (never a variable read) | `price_of(spice)` |
| `@name(...)` | Builtin | `@visits(booth)`, `@random(1, 3)` |
| `@"..."` | Any string as a name, keywords included | `scene @"end" { ... }` |
| `=>` | Switch prong | `.lit => { ... },` |
| `scene` | Scene declaration, top level or nested in a scene | `scene clerk { ... }` |
| `fn`, `extern fn` | Function; an `extern fn` body is the fallback for the host | `extern fn play_sound(name) { return; }` |
| `options` | Top level: declares an options set. In a block: merges one into the open menu | `options exits(.kitchen, @scene(turn));` |
| `menu` | Runs its body, shows the registered choices, runs the chosen one | `menu { choice "Wait" { ... } }` |
| `choice`, `sticky choice` | Registers a once-only or a sticky choice | `sticky choice "Go below" { goto below; }` |
| `choice else` | Fallback, taken without showing when nothing else is offered | `choice else { goto harbour.booth; }` |
| `tag` | Tag for the next output line; at top level a file tag | `tag "scene: harbour";` |
| `goto`, `goto (expr)` | Go to a scene or label, by name or by scene value | `goto (when_done);` |
| `call` | Run a scene and come back at its `return` | `call weigh(2);` |
| `return`, `end` | Leave a function or called scene; end the story | `end;` |
| `const`, `var` | Constant, variable; global at top level, local in a block | `var spice = PEPPER;` |
| `enum` | Enum type, as a top-level constant | `const Lamp = enum { dark, lit, bright };` |
| `if`, `else`, `switch` | Zig's conditionals; `if` is also an expression | `if (a) "x" else "y"` |
| `and`, `or`, `!` | Boolean operators | `a and !b` |
| `true`, `false`, `null` | Literals | `up != null` |

Operators: `+ - * /`, `== != < <= > >=`, `= += -= *= /=`, prefix `- ! &`. On sets, `+`
and `-` add and remove members or sets. Enum members compare by value; they do no
arithmetic.

## Open questions

### Namespaces

**Decision: separate namespaces, chosen by the syntax of the use site.**

| Namespace | Holds | Used only as |
|---|---|---|
| Values | global and local `var`/`const`, parameters, enum types | `x`, `x = ...`, `&x`, `Room` |
| Functions | `fn`, `extern fn` | `x(...)` |
| Flow | scenes, nested scenes, labels, options sets | after `goto`, `call`, `options`, and as the argument of `@scene`, `@visits`, `@seen`, `@turnsSince` |
| Members of an enum | its members | `.x` (resolved to the one enum that has `x`; ambiguous means an error, qualify it) or `Enum.x` |
| Builtins | fixed by the language | `@x(...)` |

Flow names are paths: a nested scene or a label is a member of its scene (`pier.walk.gulls`,
`deck.rail`), found by lexical lookup outward from the current scene, as Zig finds
declarations in containers. Labels are members of the nearest enclosing scene wherever they
are written in it, because other scenes count them and go to them. No name is shadowed
within one namespace (Zig's rule); different namespaces may share a name, so `scene kitchen`,
`.kitchen` and `fn kitchen()` coexist. `@"..."` makes any string a name.

Rationale: ink's single namespace makes `kitchen` the knot collide with `kitchen` the item
and needs declarations to tell `-> x` (knot or variable) apart. Here the parse never needs a
declaration and the reader never does either: the kind is in the syntax. A computed goto is
visibly different (`goto (finale)`), and scene values are made explicitly (`@scene(turn)`).
Enum types live with values because, as in Zig, a type is a constant (`const Room = enum
{...}`).

### Sigils

**Decision: one prose sigil, `\\`; everything else is code with Zig's punctuation; choices,
tags and threads are keyword statements.**

- **Prose: `\\`.** It is Zig's multiline string line, it is otherwise unused (a lone `\` is
  invalid in code), and it marks the one non-code thing on a line, so a reader of code sees
  exactly where text starts. Each `\\` token is one output line; a run of them is one prose
  statement (joined by token adjacency, so blank lines and comments don't end it), and needs
  no `;`. Prose always runs to the end of its line, so nothing (not a `}`, a `,` or a comment)
  can follow it there.
- **Logic lines: no sigil.** Any line that doesn't start with `\\` or `//` is code. Code is
  free-form like Zig: statements end with `;` or a block, and may span lines.
- **Choices: keywords.** `choice "text" { body }`, `sticky choice`, `choice else`, labelled
  with `name:`, made conditional by an ordinary `if (cond) choice ...`. The choice text is a
  string; it is shown in the menu and never echoed, so the body prints what is said.
- **Tags: the `tag` statement**, `tag "text";`, with inline logic in the string. A tag
  attaches to the next output line (ink's rule for tag-only lines); top-level tags are file
  tags; tags at the start of a scene are its scene tags; `choice "text" tag "x" { ... }` tags
  a choice.
- **Special in prose:** `{` opens inline logic (one expression up to the matching `}`, which
  must be on the same line), `}` closes it, `\` escapes (`\{`, `\}`, `\\`), and a `\` as the
  last byte is glue. Everything else is literal, so
  `\\See http://x.org/a, issue #42 [draft] | -> next <- back.` prints as written. In strings the same set plus `"` (`\"`); a string
  ends at its first unescaped `"`, so the inline logic inside a string can't contain a string.

### Which ink features to keep

**Decision: keep the expressive power of all three samples, reshaped into programming
constructs; drop ink's syntax sugar.**

- **Weave becomes `menu`.** A `menu` block runs its body top to bottom: prose prints, code
  runs, `choice` statements register options without running them, `options` merges the
  choices of an options set. At the closing `}` it shows the registered choices (once-only
  ones that were chosen before are not registered). If none can be shown, the first
  registered `choice else` runs without being shown; if there isn't one, that's a runtime
  error. The chosen body runs; if it ends normally, execution continues after the `menu`:
  that is the gather. Nested weave is a nested `menu`. A labelled `menu` or block is a gather
  label: `goto` to it re-runs it, and it counts visits. `@choiceCount()` is the number of
  choices registered so far in the open menu.
- **Knots become scenes; stitches become nested scenes.** `goto` ends the current scene and
  every pending `call` and enters the target with a fresh frame; a `goto` to a label of the
  scene that is running keeps its frame. A scene must not fall off its end: AstGen checks,
  as Zig checks a missing return, that every path ends in `goto`, `end`, `return` (in a
  scene run by `call`) or a menu all of whose choices do. ink's "first stitch is the default"
  is dropped: a scene's body says `goto walk;`. `-> DONE` is dropped: `end` ends the story,
  and an options set ends by running out.
- **Tunnels become `call`.** `call weigh(2);` runs the scene until its `return;`. Chained
  tunnels are consecutive calls. `->-> target` is a plain `goto target` inside the called
  scene, since `goto` drops the pending return. ink's plain divert that keeps the tunnel
  stack is dropped.
- **Threads become options sets.** `options name(params) { ... }` is declared at top level;
  `options name(args);` inside a menu body (directly or through other options sets) runs it
  now, so it may print, and its choices join the menu in order. A choice registered in an
  options set keeps that set's frame (its parameters and locals) and runs in it when chosen;
  ink's thread forks did the same. Return points are scene values: `@scene(turn)`, then
  `goto (then)`.
- **Divert targets become scene values.** `@scene(path)` makes one; `goto (expr)` and
  `call (expr)` use one.
- **Functions stay**, Zig style, untyped: `fn name(a, b) { ... }`. They may print prose and
  call functions, but not register choices or use `goto`/`call`. A function called from
  inline logic prints into the current line (the line break after its last line is
  dropped). Parameters are constants. ink's `ref` parameters become pointers: the caller
  writes `&x`, the function `p.*`. `EXTERNAL` plus fallback becomes one `extern fn` whose
  body is the fallback. Recursion is allowed; the runtime bounds the call depth.
- **Lists become enums and sets.** `const Tide = enum { low = 1, ... };` (members count from
  0 unless given, as in Zig). A single value is an enum member (`.low`); a collection is a
  set (`.{ .matches }`), which may hold members of several enums. Builtins replace ink's
  `LIST_*` functions and `?`/`^`; `Room(n)` becomes `@item(Room, n)`, which gives `null`
  out of range. `Lamp++` becomes `@item(Lamp, @value(lamp) + 1)`. A set prints its members
  in value order, separated by `, `, as ink does. ink's hidden list origins are dropped:
  `@all(x)` and `@invert(s)` use the enums of their argument, and the empty set has none.
- **Alternatives become sequence builtins.** `@stopping(a, b, ...)`, `@cycle(...)`,
  `@shuffle(...)` and `@once(...)` return one of their arguments, keeping a counter per call
  site with ink's rules (`@once` returns `null` when used up). Inline, they choose text:
  `{@cycle("creaked", "groaned")}`. For blocks, switch on indices:
  `switch (@stopping(0, 1, 2)) { 0 => {...}, 1 => {...}, else => {...} }`; a used-up
  `@once` gives `null`, which only `else` takes.
- **Read counts and turns become builtins:** `@visits(path)`, `@seen(path)` (visits > 0),
  `@turnsSince(path)` (with ink's same-turn rule), `@turns()`.
- **Kept as Zig has them:** `if`/`else if`/`else`, `switch` with `else` (exhaustive, as
  in Zig), `const`/`var`, `and`/`or`/`!`, `+=`. Conditions are booleans: there is no
  truthiness of numbers, strings or sets.
- **Strings** interpolate: `"Day {day}: {coins} coins"` replaces `+` concatenation. `@has`
  tests a substring.
- **Output rules** are ink's: each prose line is one output line; glue removes a line
  break; runs of spaces collapse and lines are trimmed after glue is applied; a line that
  prints nothing is not output.
- **Dropped:** block comments; `[ ]` choice text and the echo of choice text; `->`, `<-`,
  `->->`, `<>` and `~` as syntax; tags written inside prose with `#`; `++`/`--` (Zig has
  neither); `mod` (`@mod`); `not`, `&&`, `||` (`!`, `and`, `or`); string `+`; arithmetic on
  enum members; truthiness; `INCLUDE` (out of the samples' scope; Zig's `@import` is the model).

## Feature mapping

| ink feature | kreate B |
|---|---|
| Plain text | `\\text` prose line |
| `//` comment, `/* */` block comment | `//`; block comments dropped |
| Global tags `# title: X` at the top | top-level `tag "title: X";` |
| Knot tags, line tags `text # t` | `tag "t";` before the line it belongs to |
| Choice tags | `choice "text" tag "t" { ... }` |
| Dynamic tags `# coins: {coins}` | `tag "coins: {coins}";` |
| Knot `=== k ===` | `scene k { ... }` |
| Stitch `= s` | nested `scene s { ... }` |
| First stitch as default | dropped: `goto s;` in the scene body |
| Divert `-> k`, `-> k.s`, same-line divert | `goto k;`, `goto k.s;`, `choice "x" { goto k; }` |
| `-> END` | `end;` |
| `-> DONE` | dropped: `end;` in the main flow, running out in an options set |
| Glue `<>` | trailing `\` on a prose line |
| `*` once-only, `+` sticky choice | `choice`, `sticky choice` |
| Choice text `[]` suppressed or mixed | dropped: the text is shown, never echoed; the body prints the reply |
| Conditional choice `* {c}` | `if (c) choice ...` |
| Fallback choice `* ->` | `choice else { ... }` |
| Nested weave, gathers | nested `menu`; the code after a menu is the gather |
| Labelled gather `- (g)` | `g: menu { ... }` or `g: { ... }` |
| Labelled choice `* (c)` | `c: choice ...` |
| Read counts `{g}`, `{k.g > 1}` | `@seen(g)`, `@visits(k.g) > 1` |
| `{a\|b}` `{&a\|b}` `{!a\|b}` `{~a\|b}` | `{@stopping("a", "b")}`, `@cycle`, `@once`, `@shuffle` |
| Multiline `{stopping: - a - b}`, cycle, shuffle, once | `switch (@stopping(0, 1)) { 0 => {...}, else => {...} }` |
| Inline conditional `{c: a\|b}` | `{if (c) "a" else "b"}`; `{if (c) "a"}` |
| Multiline conditional `{c: ... - else: ...}`, `{ - c1: ... - c2: ... }` | `if (c) { ... } else if (d) { ... } else { ... }` |
| Switch `{x: - 1: ... - else: ...}` | `switch (x) { 1 => ..., else => ... }` |
| `VAR`, `CONST` | top-level `var`, `const` |
| `temp` | local `var` or `const` |
| Divert-target value `-> k` | `@scene(k)` |
| Divert to a variable `-> v` | `goto (v);` |
| Arithmetic, `mod`, int/float mixing | `+ - * /`, `@mod(a, b)`; an int mixed with a float becomes a float |
| `++`, `--`, `+=` | `+= 1`, `-= 1`, `+=` |
| String `+` concatenation | interpolation `"Day {day}"` |
| String `?` substring | `@has(s, "sub")` |
| `and`, `or`, `not`, `&&`, `\|\|` | `and`, `or`, `!` |
| Function `=== function f(a) ===` | `fn f(a) { ... }` |
| `~ return x` | `return x;` |
| Function printing text, inline call `{f(x)}` | prose in a `fn`; `{f(x)}` prints into the line |
| `ref` parameter | pointer: `f(&x)`, `p.*` |
| Recursion | allowed, with a runtime depth limit |
| Knot parameters | `scene customer(who, budget, when_done)` |
| Divert-target parameter `-> then` | plain parameter holding a scene value; `goto (then);` |
| Tunnel `-> t ->`, with parameters | `call t;`, `call t(2);` |
| Chained tunnels `-> a -> b ->` | `call a; call b;` |
| `->->` | `return;` |
| `->-> target` | `goto target;` (drops the pending return) |
| `EXTERNAL f(x)` with ink fallback | `extern fn f(x) { fallback }` |
| `RANDOM`, `SEED_RANDOM` | `@random(a, b)`, `@seedRandom(n)` |
| `MIN`, `MAX`, `INT`, `FLOOR`, `FLOAT` | `@min`, `@max`, `@intFromFloat`, `@floor`, `@floatFromInt` |
| `TURNS()`, `TURNS_SINCE(-> x)`, `CHOICE_COUNT()` | `@turns()`, `@turnsSince(x)`, `@choiceCount()` |
| `LIST L = a, b` | `const L = enum { a, b };` |
| `LIST L = (a), b` (list plus variable) | `const L = enum { a, b };` and `var l = .a;` |
| Explicit values `low = 1` | `enum { low = 1, ... }` |
| List value `(a, b)`, `()` | set `.{ .a, .b }`, `.{}` |
| Single item `a`, `L.a` | `.a`, `L.a` |
| `+=` `-=` `+` `-` on lists | the same on sets |
| `?` / `has`, `!?` / `hasnt` | `@has(s, x)`, `!@has(s, x)` |
| `^` intersection | `@intersect(a, b)` |
| `== < >=` on items | the same, by value |
| `L++`, `+ 1` on items | `@item(L, @value(x) + 1)` |
| `LIST_COUNT`, `LIST_MIN`, `LIST_MAX` | `@count`, `@first`, `@last` |
| `LIST_ALL`, `LIST_INVERT`, `LIST_RANGE` | `@all`, `@invert`, `@range` |
| `LIST_RANDOM`, `LIST_VALUE`, `Room(n)` | `@randomItem`, `@value`, `@item(Room, n)` |
| Items of several lists in one value | sets may hold members of several enums |
| List truthiness `{present: ...}` | `@count(present) > 0` |
| Thread `<- t(x, -> k)` | `options t(x, @scene(k));` inside a menu body |
| Thread in a conditional | `if (c) options t(then);` |
| Tunnel called from a thread choice | `call t;` in a choice of an options set |
| `INCLUDE` | out of scope (model: Zig's `@import`) |

## Grammar

Lexical grammar. Every token is found from its own line; none contains a newline.

```ebnf
prose_line   = "\\" { byte } ;                     (* up to the end of the line *)
comment      = "//" { byte } ;                     (* skipped; "///" not followed by "/",
                                                      and "//!", are errors *)
string       = '"' { byte - '"' - "\" | "\" byte } '"' ;   (* must close on its line *)
identifier   = letter { letter | digit } | '@"' { byte - '"' } '"' ;
builtin      = "@" letter { letter | digit } ;
integer      = digit { digit } ;
float        = digit { digit } "." digit { digit } ;
letter       = "A" .. "Z" | "a" .. "z" | "_" ;
digit        = "0" .. "9" ;
punctuation  = "{" | "}" | "(" | ")" | ";" | "," | ":" | "." | ".*" | "=>" | "="
             | "==" | "!=" | "<" | "<=" | ">" | ">=" | "+" | "-" | "*" | "/"
             | "+=" | "-=" | "*=" | "/=" | "!" | "&" ;
keyword      = "and" | "call" | "choice" | "const" | "else" | "end" | "enum" | "extern"
             | "false" | "fn" | "goto" | "if" | "menu" | "null" | "options" | "or"
             | "return" | "scene" | "sticky" | "switch" | "tag" | "true" | "var" ;
```

The second scanner, over the bytes of a `prose_line` after `\\` and of a `string` inside its
quotes:

```ebnf
text         = { run | escape | inline } [ glue ] ;
run          = byte - "{" - "}" - "\" { byte - "{" - "}" - "\" } ;
escape       = "\\" | "\{" | "\}" | '\"' ;          (* '\"' in strings only *)
inline       = "{" expression "}" ;                 (* main tokenizer on the bytes; braces
                                                       counted; "}" must be on this line *)
glue         = "\" ;                                (* last byte of a prose line only *)
```

Syntax:

```ebnf
file         = { top_decl } ;
top_decl     = tag_stmt | const_decl | var_decl | scene_decl | fn_decl | options_decl ;
scene_decl   = "scene" identifier [ params ] block ;
fn_decl      = [ "extern" ] "fn" identifier params ( block | ";" ) ;
options_decl = "options" identifier [ params ] block ;
params       = "(" [ identifier { "," identifier } [ "," ] ] ")" ;
block        = "{" { statement } "}" ;

statement    = prose | tag_stmt | const_decl | var_decl | scene_decl
             | if_stmt | switch_stmt | menu_stmt | choice_stmt | options_stmt
             | labelled | block | simple ";" ;
prose        = prose_line { prose_line } ;
tag_stmt     = "tag" string ";" ;
const_decl   = "const" identifier "=" expression ";" ;
var_decl     = "var" identifier "=" expression ";" ;
labelled     = identifier ":" ( block | menu_stmt | choice_stmt ) ;
menu_stmt    = "menu" block ;
choice_stmt  = [ "sticky" ] "choice" ( string { "tag" string } | "else" ) block ;
options_stmt = "options" target ";" ;
if_stmt      = "if" "(" expression ")" body [ "else" ( if_stmt | body ) ] ;
body         = block | choice_stmt | options_stmt | labelled | simple ";" ;
switch_stmt  = "switch" "(" expression ")" "{" prong { "," prong } [ "," ] "}" ;
prong        = ( "else" | expression { "," expression } ) "=>" ( block | simple ) ;
simple       = "goto" target | "call" target | "return" [ expression ] | "end"
             | expression [ assign_op expression ] ;
target       = path [ args ] | "(" expression ")" ;
path         = identifier { "." identifier } ;
assign_op    = "=" | "+=" | "-=" | "*=" | "/=" ;

expression   = and_expr { "or" and_expr } ;
and_expr     = compare { "and" compare } ;
compare      = sum [ ( "==" | "!=" | "<" | "<=" | ">" | ">=" ) sum ] ;
sum          = product { ( "+" | "-" ) product } ;
product      = prefix { ( "*" | "/" ) prefix } ;
prefix       = { "!" | "-" | "&" } postfix ;
postfix      = primary { "." identifier | ".*" } ;
primary      = integer | float | string | "true" | "false" | "null"
             | identifier [ args ]                  (* "f(" is a call, "x" a read *)
             | builtin args
             | "." identifier                       (* enum member *)
             | "." "{" [ expression { "," expression } [ "," ] ] "}"   (* set *)
             | "(" expression ")"
             | "if" "(" expression ")" expression [ "else" expression ]
             | "enum" "{" member { "," member } [ "," ] "}" ;
member       = identifier [ "=" integer ] ;
args         = "(" [ expression { "," expression } [ "," ] ] ")" ;
```

Checks left to AstGen, as Zig leaves them: `choice` only inside a menu or options body;
`options` merges only inside those; `&` only on a variable directly in a call argument; a
call's callee is in the function namespace; the argument of a flow builtin is a path;
assignment targets are variables or `p.*`; prongs are constant; switches are exhaustive;
scenes don't fall off their end; no unreachable code; locals are not shadowed; `enum` only
as the value of a top-level `const`.

## LL(k) and line independence

Every decision the parser makes, with the tokens it needs:

| Decision | Tokens looked at | k |
|---|---|---|
| Labelled statement or expression statement | `identifier` `:` | 2 |
| What is labelled (block, menu, choice) | `identifier` `:` then `{`, `menu`, `choice` or `sticky` | 3 |
| Function call or variable read | `identifier` `(` | 2 |
| Enum member or set literal | `.` `identifier` or `.` `{` | 2 |
| Static or computed target of `goto`, `call`, `options` | keyword, then `identifier` or `(` | 2 |
| Choice with text or fallback | `sticky`? `choice`, then `string` or `else` | 3 |
| `else if` or `else` body | `else` `if` | 2 |
| Everything else at statement or declaration start: prose, `tag`, `const`, `var`, `scene`, `fn`, `extern`, `options`, `if`, `switch`, `menu`, `{` | first token | 1 |
| Assignment or expression statement | after the expression, an `assign_op` or not | 1 |
| `return` with a value | does the next token start an expression | 1 |
| Prong case or `else`; more case items or `=>` | `else`, or `,` / `=>` after an item | 1 |
| Prose run continues | next token is a `prose_line` | 1 |
| `if` expression has an `else` | `else` or not | 1 |
| Parameters on a scene or options set | `(` or `{` | 1 |
| `options` declares or merges | position: top level declares, a block merges (two nonterminals) | 1 |
| Member or dereference after an operand | `.` `identifier` or the `.*` token | 1 |

The largest is 3, the same two shapes as Zig's (`blk: {` and `label: inline for`). An
assignment is parsed as an expression and then checked to be a valid target, as Zig's
`AssignExpr` does, so `x = 1`, `x == 1` and `f(x)` need no trial parse. Inline logic is
parsed by the same expression parser, over the tokens the second scanner hands it.

How each goals.md rule is met:

- **1.1–1.4, 1.7, 1.9.** Every token ends on its line: prose and comments at the newline,
  strings at their quote or as an invalid token at the newline. There are no block comments,
  and the tokenizer restarts at the next newline after an invalid token. Whitespace only
  separates tokens; `\r\n` is accepted.
- **1.5.** Modes switch only on the line's own bytes: `\\` starts prose to the end of the
  line, `"` starts a string, `//` a comment. The parser never steers the tokenizer.
- **1.6.** Tabs, control bytes and a lone `\r` inside prose, strings and comments are errors.
- **1.8.** Identifiers are `[A-Za-z_][A-Za-z0-9_]*`; a token starting with a digit is a
  number.
- **2.1–2.3.** Prose is `\\` line tokens; a run is joined by token adjacency, so comments
  and blank lines inside it don't end it.
- **2.4.** There are three line kinds, told by the first token: `\\` prose, `//` comment,
  anything else code. Within code, statements are free-form token sequences, as in Zig.
- **2.5.** Keywords are reserved everywhere and `@"name"` escapes them. Tension: code lines
  do start with keywords (`scene`, `menu`, `if`), as Zig's do. They can't collide with
  prose, because prose never starts a line without `\\`, and the keyword chooses a statement,
  not a line kind; I read the rule as forbidding ink's `VAR`-style line-start words, which
  this design has none of.
- **2.6.** The prose set (`{ } \`) is the same in every prose line, string, choice text and
  tag, and the code set is the same on every code line. Tension: a character such as `/`,
  `-` or `>` is syntax in code and text in prose. Goals 2.8 demands that, and Zig's `\\`
  content is the precedent.
- **2.7.** The tokenizer only finds the end of a prose line or string; the second scanner
  finds `{ ... }` inside it, and the closing `}` must be on the same line. Nesting is
  bounded by the grammar: prose, then inline code, then a string, then inline code, which
  can't hold a string.
- **2.8.** In prose only `{`, `}` and `\` are special, each with an escape; URLs, `#`, `|`,
  `[`, `]`, `->` and `<-` are literal.
- **Comments 1–4.** `//` is the only comment, `///` and `//!` are errors, `////` is a
  comment, and file metadata is top-level `tag`.
- **3.1–3.4.** Every block is `{ ... }`: scenes, nested scenes, menus, choices, branches,
  prongs. Scenes end at their `}`, not at the next header; nested menus are braces, not
  bullet counts; nothing closes implicitly and depth can't jump. Indentation is ignored.
- **3.5.** Top-level `var`/`const` are global; in a block they are local. Nested scenes are
  members of their scene. Tension: a label is visible from the whole scene (and from other
  scenes by path), not only inside its block as in Zig, because counting and going to gather
  labels from elsewhere is the point. A `goto` from outside a scene to one of its labels
  skips the statements before it, so AstGen must reject reading a local of that scene after
  such a label.
- **4.1–4.2.** The table above: LL(3), predictive, no backtracking.
- **4.3.** No parser modes or flags; a choice's text is a string token, a menu is a block.
- **4.4.** A divert (`goto x`), a scene call (`call x`), a function call (`x()`), a variable
  read (`x`), an enum member (`.x`), a set (`.{ }`) and a number are all different syntax.
  Flow builtins (`@visits(x)`) put their argument in the flow namespace by position; the
  builtin names are fixed by the language, not declarations.
- **4.5.** Each token is read once, so each diagnostic is reported once.
- **4.6, 5.2.** The grammar is Zig-shaped and suits an explicit-stack parser with a nesting
  limit; a prose run is one node over a token range.

Other tensions:

- Prose ends its line, so a block that ends after prose needs its `}` (or a prong's `},`) on
  the next line, and a tag must be written before its line, not after it.
- Inline logic in a string can't contain a string, so text that depends on a condition
  inside a choice text is computed first (`const again = ...;` in sample 3).
- A prose line with inline logic can't be wrapped inside the braces, so some prose lines
  are longer than TigerStyle's 100 columns. Long text can be wrapped with glue between
  inline parts.
- The language is recursive (functions may recurse); TigerStyle's no-recursion rule binds
  the implementation, and the runtime bounds the depth.

## Trade-offs

Strengths:

- One grammar, Zig's, with constant lookahead; a Zig reader can read it at once, and the
  parser is a small variation of `Parse.zig`.
- Every reference shows its kind; ink's namespace collisions are gone (sample 3 names its
  scenes `kitchen` beside `.kitchen`).
- Control flow is explicit and checkable: `goto` never returns, `call` always does, loose
  ends are compile errors (Zig's missing-return check), switches are exhaustive.
- Weave, gathers, threads and fallbacks collapse into one statement model: a menu collects
  choices, the code after it is the gather, and options sets compose menus from several
  places.
- Prose is almost raw: only `{`, `}` and `\` are special.
- Enums and sets separate a state machine from a collection, which ink's lists conflate.
- Pointer arguments show at the call site (`&offer`).

Weaknesses:

- Heavy for writers: braces, semicolons, `\\` on every line, `@visits(x) > 0` for a read
  count, three lines for a one-line switch prong that prints.
- Choice text is never echoed, so a spoken choice is written twice (menu text and reply).
- Block sequences need indices (`switch (@cycle(0, 1))`), which is redundant with the
  prongs.
- `goto x` and `goto (x)` are easy to confuse.
- Text and code can't share a line, and tags come before their line.
- Inline logic inside strings can't contain strings.
- Untyped: Zig's flavour without Zig's types, so many errors only show at run time. Types
  on `var` and parameters would be a natural extension, but mixed sets and generic set
  functions (`take`, `pop`) make them costly.
- Labels that other scenes go to make scene-local variables subtle.
