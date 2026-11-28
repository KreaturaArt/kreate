# kreate, direction C: Storylets

A story is state plus storylets. There are no diverts, knots, labels, weave depths, threads or
tunnels. Each turn the runtime plays the beats that the state allows and offers the choices that
the state allows. A body changes the state, and that change decides what comes next.

## Philosophy

ink describes a story as a graph that a reading head walks along: diverts move the head,
tunnels and threads fork and return it, and the weave hides a second graph inside each knot.
Direction C drops the head. A story is **state** (variables and item sets) plus **storylets**:
units of content, each with a guard (`when`), an optional `once`, an optional priority, and a
body that prints and changes state. A storylet is either a **beat**, which plays by itself when
it is eligible, or a **choice**, which is offered to the player. **Decks** group storylets. A
deck's guard applies to everything inside it, and its name is a scope (`pier.gulls`). Rules
compute values, or print text when called as a statement. That is the whole core. The rest of
ink comes back as uses of it. Going somewhere is an assignment (`stage = .clerk`). A thread is
just a deck whose guard holds (03's people and exits). A gather is a beat that plays every turn
its deck is in play. A tunnel is a rule. A nested weave is the one place a body has to wait for
the player (`ask`). The syntax is built to match: four line sigils for the four kinds of text
(prose `|`, prompt `?`, tag `#`, comment `//`), keyword-led code, and headers that end in `:`
and blocks that close with `end`, so nothing closes implicitly and indentation means nothing.

## Sigils

Line tokens run from their sigil to the end of the line. Every other token is ordinary code.

| Sigil / keyword | Kind | Example |
|---|---|---|
| `\|` | Prose line: one output line, with inline logic | `\| A clerk sat behind the glass{when seen booth > 1: ", still"}.` |
| `?` | Choice prompt (menu text only, never echoed) | `choice wander once ? Walk along the pier first` |
| `#` | Tag: after a prose line it belongs to that line, after a prompt to the choice, anywhere else to the next printed line | `# coins: {coins}` |
| `//` | Comment (`///` and `//!` are reserved errors) | `// ink's (booth) gather.` |
| `{ … }` | Inline logic inside a line token (second scanner) | `{who}`, `{shuffle: "a" else: "b"}` |
| `\` | Escape inside line tokens: `\{` `\}` `\\`; a final `\` on a prose line is glue | `\| She raised an eyebrow, \` |
| `.name`, `.Enum.name` | Enum item (a one-item set) | `stage = .clerk`, `.Room.kitchen` |
| `[ … ]` | Item set literal, `[]` is the empty set | `var carrying = [.matches]` |
| `a.b` | Path to a value: a variable, constant, parameter or local | `customer.who` |
| `a.b(…)` | Call of a rule, host rule or built-in | `customer.meet("Pip", 4, .after_customer)` |
| `seen a.b`, `since a.b` | Storylet play count, and turns since its last play (-1 if never) | `seen pier.gulls > 0` |
| `ref` | Pass by reference (written on the parameter and on the argument) | `take(ref kitchen_holds, ref carrying, .oil_can)` |
| `@"…"` | A keyword or any other string used as a name | `deck @"deck":` |
| `:` … `end` | A header ends with `:` and its block ends with `end` | `deck pier when stage == .pier:` … `end` |
| `else` | Separates the branches of one `when` or sequence block (inline too) | `else when profit > 0:` |
| `deck` | Group of storylets and declarations: a guard and a scope | `deck kitchen when here == .kitchen:` |
| `beat` | Storylet that plays by itself when eligible | `beat booth:`, `beat tick priority 2 when turns() > 0:` |
| `choice` | Storylet offered to the player. Without a prompt it is a fallback | `choice once:` |
| `once`, `priority`, `when` | Header modifiers, in this order | `choice haggled once when offer > 2 ? Offer a discount` |
| `ask` | A body waits for a local choice (ink's nested weave) | `ask:` `choice once ? 'No.'` … `end` |
| `when` / `else when` / `else` | Conditional block or inline text (if, else-if, switch) | `{when x: "a" else: "b"}` |
| `stopping`, `cycle`, `once`, `shuffle` | Sequence blocks and inline sequences | `stopping:` … `else:` … `end` |
| `var`, `const`, `let`, `enum` | State (scoped to the file or deck), constant, local of one body, enum | `enum Lamp: dark, lit, bright end` |
| `rule`, `host rule`, `return` | Rule (function); host rule with a fallback body | `host rule play_sound(name):` |
| `finish` | End the story | `finish` |
| `and or not has mod` | Operators (`has`: set or substring contains) | `known has clue and not (known has not_yet)` |
| `true false` | Booleans | `var sold_out_once = false` |

Inside prose, prompts and tags only `{`, `}` and `\` are special. `#`, `|`, `?`, `[`, `]`, `->`,
`<-`, `//`, quotes and URLs are literal. Inside a `{ }` the code rules apply, and a line sigil
(`|`, `?`, `#`, `//`) there is an error, not text.

## Open questions

### Namespaces

**Decision: one tree of declarations, scoped by where they are written, addressed by dotted
paths. A reference's syntactic form shows its kind.**

- The tree has the file at its root, then decks, storylets and rules. A name is unique within
  its scope whatever its kind, so `customer.who` names exactly one thing.
- A path's first name is looked up outward, innermost scope first: locals and parameters, then
  the storylet, the enclosing decks, the file, the built-ins. The rest of the path walks down
  the tree. `seen booth` inside the harbour deck means `harbour.booth`, and from anywhere else
  you write `seen harbour.booth`.
- There are four reference forms, and each accepts one kind:
  - `a.b` is a value (variable, constant, parameter, local);
  - `a.b(…)` is a call (rule, host rule, built-in);
  - `seen a.b` and `since a.b` refer to a storylet;
  - `.x` and `.Enum.x` are items.

  The parser never needs to know what a name was declared as.
- Enum items live under their enum, not in the scopes. So the deck `kitchen` and the item
  `.kitchen` don't collide, and 03 no longer has to rename its knots `in_kitchen`. `.x` must be
  unique among all enums; when it isn't, you write `.Enum.x`.
- Built-ins (`random`, `count`, `turns`, …) sit in an implicit scope outside the file and can't
  be redeclared.

**Why.** The host and the script use the same address for everything: `customer.who`,
`pier.gulls`. Scope follows position (goals §3.5): a `var` written in a
deck is that deck's state. One tree is simpler than separate namespaces per kind: a path names
one thing, and an error message can always quote it. References don't need a sigil per kind.
Only items carry a marker (`.`), plus the two storylet operators. Diverts are gone, so the one
kind ink most needed to mark no longer exists.

### Sigils

**Decision: four line-token sigils, one per kind of text, and keyword-led code in
`header:` … `end` blocks.**

- `|` prose, `?` prompt, `#` tag, `//` comment. Each runs to the end of its line. In code, each
  of these characters means only that.
- Code lines start with a keyword or a name. A header ends with `:`, and every block, from a
  deck down to a `when`, closes with `end`. `else` separates branches inside one block.
  Statements need no terminator, because no statement starts with a token that could continue
  an expression.
- Inside line tokens only `{`, `}` and `\` are special. Their escapes are `\{`, `\}` and `\\`.
  A `\` as the last byte of a prose line is glue: the next printed text continues the line, and
  the spaces before the `\` are kept.

**Why.**

- Prose is most of a script, so it gets the lightest sigil that a margin can carry: `|` reads
  as a quote bar.
- The prompt needs its own token kind. Rule 2.2 joins adjacent tokens of the same kind, so a
  prompt written as prose would merge with the body's first line.
- Tags are code-side metadata, so `#` can be fully literal in prose and still mark tags.
- Glue is "escape the line end", an idiom every C and shell user knows, so it costs no new
  character.
- Blocks use words (`:` / `end`) rather than braces, which keeps braces for inline logic only:
  `{` in a script always means inline logic.

### Which ink features to keep

**Decision: keep every capability the samples use, and replace ink's flow constructs with four
mechanisms: guarded storylets, state assignment, `ask`, and rules.**

| ink construct | Becomes |
|---|---|
| Knots, stitches | Decks (nested decks for stitches). A deck has no entry point, so ink's "first stitch is the default" is gone |
| Diverts, `-> target`, divert-target values and parameters | Assigning a state variable, usually an enum item: `stage = .clerk`, `var finale = .poor_ending` |
| Weave (nested choices) | `ask: choice … end` inside a body, which then continues after `end` |
| Gathers | The statements after an `ask`. A looping gather (`-> look`) is a beat that plays every turn its deck is in play |
| Labels, read counts | Named beats and choices, `seen path`, `since path` |
| Threads `<-` | Dropped. Every deck's eligible choices are offered each turn, ordered by priority. Return-point diverts and `-> DONE` in threads go with them |
| Tunnels `->t->`, `->->`, `->-> x` | Rules: a printing rule for a tunnel with text, a value rule plus the caller's `when` for an override |
| Sequences `{a\|b}` `{&}` `{!}` `{~}` | `stopping`, `cycle`, `once`, `shuffle`, inline and as blocks, each with its own play counter |
| Functions, `EXTERNAL` | `rule` (returns a value, or prints and is called as a statement); `host rule` with a fallback body |
| `LIST` | `enum` plus item sets, which may mix enums |
| Tags, glue, `CONST`, `VAR`, `temp`, built-ins | Kept: `#`, final `\`, `const`, `var`, `let`, built-in rules |

## Feature mapping

### Runtime model

The state is every `var`; for each storylet and each sequence site, a play count and the turn
it last played; the turn number (picks made so far); and the random seed.

A storylet is **eligible** when every enclosing deck's `when` holds, its own `when` holds, and
it is not a `once` storylet that has already played. A deck's guard affects only its storylets:
its `var`s and rules always exist and can be called from anywhere (`customer.meet(…)`). The
**salience order** is priority (highest
first; a storylet takes its deck's priority unless it sets one; the default is 0), then source
order.

Each turn:

1. **Beat phase.** Repeatedly play the first eligible beat, in salience order, that has not
   played in this turn. Stop when none is left. A beat plays at most once per turn, so the
   phase always ends. A beat's body may make other beats eligible: 02 runs
   `evening → morning → next_customer → customer.greet → customer.talk` in one turn.
2. **Choice phase.** Collect the eligible choices that have a prompt, in salience order.
   Evaluate each guard and prompt once; `choice_count()` is the number collected so far. If
   there are none, take the first eligible fallback (a choice without a prompt) without asking.
   If there is no fallback either, the story has run out; `finish` is the clean ending.
3. **Pick.** The player picks. The turn number goes up by one and the choice plays. Then go
   back to 1.

**Playing** a storylet adds one to its count, records the turn, and runs its body from top to
bottom. A body never jumps. It prints, changes state, calls rules, and may:

- `ask`: offer its own choices by the rules of steps 2 and 3 (an `ask` with nothing to offer is
  skipped), then go on after `end`;
- `finish`: end the story at once.

`since s` is the number of turns since `s` last played: 0 during that turn, -1 if `s` never
played.

**Output.**

- A prose line is one output line, and glue joins it to the next printed text.
- A line that renders empty is dropped.
- Lines are trimmed at both ends, as in ink.
- An item set prints as its items in value order, ties broken by enum name, separated by `, `
  (ink's order).

**Values.** Values are dynamically typed, as in ink: int, float, bool, string and item set.
`.x` is a one-item set.

- Sets combine with `+` (union, or a shift by an int), `-` (difference) and `&` (intersection).
  They compare with `==`, `<` and `>=` (by values, as in ink) and are tested with `has`.
- A set's enums, which `all` and `invert` use, are those of its items. So `[]` has none, as
  ink's `()` has none.
- `+` with a string on either side converts the other side to text.

**Limits.** These are fixed, per TigerStyle:

- a beat plays at most once per turn;
- `ask` nests at most 8 deep;
- rule calls nest at most 64 deep;
- an enum has at most 64 items, so a set is a bitset per enum;
- blocks nest at most 32 deep in the parser.

### Table

| ink feature | kreate construct |
|---|---|
| Plain text | `\|` prose line, one output line each |
| Line comment `//` | `//` |
| Block comment `/* */` | Dropped. Use a run of `//` lines |
| Global tags | `#` lines at the top of the file: the story's tags, also given to the first printed line (as ink does) |
| Knot tags | `#` lines at the top of the deck's first beat. They are that storylet's tags and go to its first line |
| Line tags | A `#` line right after the prose line, one tag per line (`# a # b` becomes two lines) |
| Choice tags | `#` lines right after the prompt |
| Dynamic tags | `{expr}` inside a tag: `# coins: {coins}` |
| Knots | `deck name when guard:` … `end`, holding beats, choices, vars and rules |
| Stitches | Nested decks (`boarding.on_deck`) |
| First stitch as default | Dropped. Decks have no entry point, and guards decide what plays |
| Divert `-> x`, dotted `-> a.b`, same-line divert | Dropped. Assign state (`stage = .below`); the next beat phase plays what that enables |
| `-> END` | `finish` |
| `-> DONE` | `finish` at the top level (a `// NOTE:` in 01); inside threads it is dropped with threads |
| Glue `<>` | A final `\` on a prose line. Glue is an output instruction, so it works across `when` blocks, `ask` and beats |
| Once-only choice `*` | `choice once` |
| Sticky choice `+` | `choice` (repeatable is the default) |
| Suppressed `[text]` and mixed `a[b]c` choice text | `?` prompt is the menu text only; the body prints what follows, so an echoed line is written in the body |
| Conditional choice `{cond}` | `when cond` in the header |
| Fallback choice `* ->` | A choice without a prompt: `choice once:` |
| Nested weave | `ask:` choices `end` inside the body |
| Gathers | The statements after `ask … end`; a gather that is looped back to is a beat that replays every turn its deck is in play |
| Labelled choices and gathers, read counts | Named choices and beats, `seen path` (`seen pier.gulls > 0`) |
| `TURNS_SINCE(-> x)` | `since x` (same "0 in the turn it played" rule) |
| `TURNS()`, `CHOICE_COUNT()` | `turns()`, `choice_count()` |
| `{a\|b\|c}` stopping | `{stopping: "a" else: "b" else: "c"}`, or the block `stopping:` … `else:` … `end` |
| `{&a\|b}` cycle | `{cycle: "a" else: "b"}` |
| `{!a\|b}` once | `{once: "a" else: "b"}` |
| `{~a\|b}` shuffle | `{shuffle: "a" else: "b"}` (random among the branches; the RNG differs from ink's) |
| Multiline `{stopping: - a - b}` etc. | The same keywords as blocks: `stopping:` body `else:` body `end` |
| Inline conditional `{x: a\|b}` | `{when x: "a" else: "b"}`, `{when x: ", still"}` |
| `VAR` (int, float, bool, string) | `var name = value`, at the top of the file or in a deck |
| `VAR` holding a divert target | `var finale = .poor_ending` (an item of a stage enum), then `stage = finale` |
| `CONST` | `const` |
| `temp` | `let` (one body). A temp that outlives a choice (02's `offer`) becomes a deck `var` |
| Arithmetic, `mod`, int/float mixing | The same; `++` becomes `+= 1` |
| String concatenation | `+`, converting numbers and items |
| Substring `?` | `has` (`stall_name has "Spice"`) |
| `and or not` | The same, at Python's precedence (`not` binds looser than comparisons) |
| `&& \|\| !` | Dropped: `\|` is the prose sigil and `!` alone is not a token |
| if, if/else, else-if chain | `when c:` … `else when c:` … `else:` … `end` |
| switch with `else` | A `when` chain over `==` |
| Function returning a value | `rule name(params):` … `return expr` … `end` |
| Function printing text | A printing rule called as a statement (`weigh(2)`), or a rule returning the text for `{f()}` (`coin_text`) |
| Inline function call | `{price_of(spice)}` |
| `ref` parameters | `ref` on the parameter and on the argument |
| Recursion | Kept, up to the call-depth limit (`triangle`, `list_people`) |
| Knot parameters | Deck `var`s set by a rule of that deck: `customer.meet(who, budget, then)` |
| Divert-target parameters | Item parameters (`then` holds `.after_customer`) |
| Tunnel, tunnel with parameters | A printing rule called as a statement |
| Chained tunnels `-> a -> b ->` | Consecutive statements |
| Tunnel override `->-> target` | A value rule (`check_stock()`) plus the caller's `when … stage = .sold_out` |
| `EXTERNAL f` with ink fallback | `host rule f(params):` with the fallback as its body |
| `RANDOM`, `SEED_RANDOM`, `MIN`, `MAX`, `INT`, `FLOOR`, `FLOAT` | `random`, `seed_random`, `min`, `max`, `int`, `floor`, `float` |
| `LIST` with initial and explicit values | `enum Tide: low = 1, … end`; the initial value is a separate `var` (`var lamp = .dark`) |
| List as state machine | A one-item set: `lamp += 1`, `tide = item(tide, …)` |
| List as set, as knowledge chain | Item sets with `+= -= has &`, `range` |
| `+= -= ++ + n` | `+=`, `-=`, `+= 1`, `+ n` (shift) |
| `? has`, `!? hasnt` | `has`, `not (s has x)` |
| `^` intersection | `&` |
| `== < >=` on lists | The same |
| Empty list `()` | `[]` |
| `LIST_COUNT MIN MAX ALL INVERT RANGE RANDOM VALUE` | `count lowest highest all invert range random_item value`; `all(x)` takes a value and gives every item of its enums |
| `Room(n)` cast | `item(like, n)`: the item of `like`'s enum with value `n`, or `[]` |
| Items of several lists in one value | Item sets may mix enums (`known + told`) |
| Threads `<-` with parameters | Dropped. A deck guarded by the state the parameter carried (`deck mara when people_in(here) has .Mara`) |
| Thread return-point diverts `-> then` | Dropped. Every choice ends the turn, and the next beat phase continues (03's `tick` beat is ink's `turn` knot) |
| Threads inside conditionals | The condition becomes the deck's guard |
| Tunnels called from thread choices | Rule calls in choice bodies (`light_lamp()`) |
| Choice order across threads | `priority` on decks (people 2, exits 1, room 0) |

## Grammar

EBNF. `{ x }` means zero or more, `[ x ]` optional. Newlines and spaces only separate tokens.

### Tokens

```ebnf
(* Line tokens: from the sigil to the end of the line. *)
PROSE   = "|" line_text .
PROMPT  = "?" line_text .
TAG     = "#" line_text .
comment = "//" { byte } .                (* skipped; "///" (exactly 3) and "//!" are errors *)

STRING  = '"' { char | '\"' | "\\" } '"' .   (* must close on its line; no interpolation *)
IDENT   = letter { letter | digit } | '@"' { char } '"' .   (* letter = A-Z a-z _ *)
INT     = digit { digit } .
FLOAT   = digit { digit } "." digit { digit } .
KEYWORD = "and" | "ask" | "beat" | "choice" | "const" | "cycle" | "deck" | "else" | "end"
        | "enum" | "false" | "finish" | "has" | "host" | "let" | "mod" | "not" | "once"
        | "or" | "priority" | "ref" | "return" | "rule" | "seen" | "shuffle" | "since"
        | "stopping" | "true" | "var" | "when" .
PUNCT   = "(" | ")" | "[" | "]" | "," | "." | ":" | "=" | "+=" | "-=" | "==" | "!="
        | "<" | "<=" | ">" | ">=" | "+" | "-" | "*" | "/" | "&" .
```

### Line text (second scanner, run on the bytes of one PROSE, PROMPT or TAG token)

```ebnf
line_text = { text_byte | escape | inline } [ glue ] .
escape    = "\{" | "\}" | "\\" .
glue      = "\" .                         (* last byte of a PROSE token only *)
inline    = "{" ( expr | inline_when | inline_sequence ) "}" .
inline_when     = "when" expr ":" expr { "else" "when" expr ":" expr } [ "else" ":" expr ] .
inline_sequence = sequence_kind ":" expr { "else" ":" expr } .
sequence_kind   = "stopping" | "cycle" | "once" | "shuffle" .
```

The text starts after the sigil and the spaces that follow it. Trailing spaces are dropped
unless glue follows them.

### Declarations

```ebnf
file        = { TAG } { declaration } .
declaration = var_decl | const_decl | enum_decl | rule_decl | deck_decl | beat_decl
            | choice_decl .
var_decl    = "var" IDENT "=" expr .
const_decl  = "const" IDENT "=" expr .
enum_decl   = "enum" IDENT ":" enum_item { "," enum_item } "end" .
enum_item   = IDENT [ "=" INT ] .
rule_decl   = [ "host" ] "rule" IDENT "(" [ parameter { "," parameter } ] ")" ":"
              { statement } "end" .
parameter   = [ "ref" ] IDENT .
deck_decl   = "deck" IDENT [ priority ] [ guard ] ":" { declaration } "end" .
beat_decl   = "beat" [ IDENT ] [ "once" ] [ priority ] [ guard ] ":" { statement } "end" .
choice_decl = "choice" [ IDENT ] [ "once" ] [ priority ] [ guard ]
              ( PROMPT { TAG } | ":" ) { statement } "end" .
priority    = "priority" INT .
guard       = "when" expr .
```

### Statements

```ebnf
statement   = prose_line | TAG | let | assign_or_call | when_block | sequence_block
            | ask_block | "finish" | "return" expr .
prose_line  = PROSE { TAG } .             (* adjacent prose lines form one run *)
let         = "let" IDENT "=" expr .
assign_or_call = path ( ( "=" | "+=" | "-=" ) expr | arguments ) .
when_block  = "when" expr ":" { statement }
              { "else" "when" expr ":" { statement } }
              [ "else" ":" { statement } ] "end" .
sequence_block = sequence_kind ":" { statement } { "else" ":" { statement } } "end" .
ask_block   = "ask" ":" { choice_decl } "end" .
```

### Expressions

```ebnf
expr        = and_expr { "or" and_expr } .
and_expr    = not_expr { "and" not_expr } .
not_expr    = { "not" } comparison .
comparison  = sum [ ( "==" | "!=" | "<" | "<=" | ">" | ">=" | "has" ) sum ] .
sum         = product { ( "+" | "-" ) product } .
product     = unary { ( "*" | "/" | "mod" | "&" ) unary } .
unary       = { "-" } primary .
primary     = INT | FLOAT | STRING | "true" | "false" | item | set | "(" expr ")"
            | ( "seen" | "since" ) path
            | path [ arguments ] .
path        = IDENT { "." IDENT } .
arguments   = "(" [ argument { "," argument } ] ")" .
argument    = [ "ref" ] expr .
item        = "." IDENT [ "." IDENT ] .
set         = "[" [ expr { "," expr } ] "]" .
```

Some rules are semantic, not syntactic:

- `ask`, `finish` and storylets appear only in beat and choice bodies.
- `return` appears only in rules.
- Prose and tags may appear in rules (a printing rule), but such a rule can't be called inside
  an expression.
- A deck holds declarations only, never statements.

## LL(k) and line independence

### Parser decisions

Every decision is made from at most 2 tokens of lookahead, and most need only 1.

| Decision | Tokens | k |
|---|---|---|
| Declaration or statement kind | the first keyword, `\|`, `#` or an IDENT | 1 |
| `beat` / `choice`: name or not | IDENT vs `once` / `priority` / `when` / `:` / PROMPT | 1 |
| End of a choice header | PROMPT (prompted choice) vs `:` (fallback) | 1 |
| Assignment or call statement | after the `path`: `=` `+=` `-=` vs `(`. The path is a shared prefix (left-factored, as Zig parses `a.b.c = x` vs `a.b.c(x)`) | 1 |
| `when` chain: another guarded branch or the last one | `else` `when` vs `else` `:` | **2** |
| The same inside `{ }` | `else` `when` vs `else` `:` | **2** |
| Inline body kind | after `{`: `when` / `stopping` / `cycle` / `once` / `shuffle` vs an expression start | 1 |
| Item, plain or qualified | `.` IDENT, then `.` IDENT again or not (items have no members) | 1 |
| Primary: path or call | after the path: `(` or not | 1 |
| `seen` / `since` operand | always a path | 1 |
| Empty or filled set | `[` `]` vs `[` expr | 1 |
| Prose run continues | the next token is PROSE (or a TAG after a line) | 1 |
| End of a block's statements | `end` or `else` | 1 |
| `ref` argument | `ref` or an expression start | 1 |

Since there are no statement terminators, two facts keep statement boundaries predictive:

- No statement starts with a token that can continue an expression. Statements and
  declarations start with PROSE, TAG, IDENT or a keyword in {`let`, `when`, `stopping`,
  `cycle`, `once`, `shuffle`, `ask`, `finish`, `return`, `var`, `const`, `enum`, `rule`,
  `host`, `deck`, `beat`, `choice`}, and blocks end at `end` or `else`. Expressions continue only with operators, `(`, `.` and the
  operator keywords `and`, `or`, `mod`, `has`, none of which start a statement.
- `return` always takes an expression, so `return` followed by `x = 1` can't be misread.

The parser never backtracks, sets no modes, and reads each token once. Nesting (blocks and
expressions) uses an explicit stack with a limit of 32 (goals §4.6).

### Goals, rule by rule

- **§1.1–1.4, line-independent lexing.** Every line starts in code mode. The only tokens that
  run long are line tokens (PROSE, PROMPT, TAG, comment), which end before the `\n`, and
  STRING, which must close on its line. There are no block comments. After an invalid token
  the lexer resumes at the next newline.
- **§1.5, modes.** In code, `|`, `?`, `#` and `//` switch to a line token, and `"` switches to
  a string. In a line token's bytes, `{` switches to inline code, and inside that, `"` to a
  string. Every switch depends on the characters already read on the line, never on the
  parser.
- **§1.6–1.9.** Tabs and control bytes in line tokens and strings are errors. `\r\n` is
  accepted. Identifiers are ASCII and never start with a digit (`1e3` is never a name).
  Whitespace and newlines appear nowhere in the grammar: a choice header may wrap before its
  prompt (03).
- **§2.1–2.3, prefixed runs.** A paragraph is a run of `|` lines, joined by token adjacency, so
  a comment or blank line inside it doesn't end it (01's clerk). The prompt is its own token
  kind, so it never joins the body's first prose line.
- **§2.4, the first token decides.**
  - A line starting with `|`, `?`, `#` or `//` is that line token.
  - Any other line is code, read by its first keyword or name.
  - A PROMPT after a choice header on the same line is like Zig's `\\` after `=`: a line token
    that ends a code line.
- **§2.5, keywords.** There are no keywords that work only at line start. All 30 keywords are
  reserved everywhere and escaped with `@"…"`. 01's ink stitch `deck` is `on_deck`, or could be
  `@"deck"`.
- **§2.6, special characters.**
  - In code, each character has one meaning: `|`, `?`, `#` are line sigils, `.` is a path or an
    item, `[ ]` a set.
  - In line tokens only `{ } \` are special, the same in prose, prompts and tags.
  - Inside `{ }` the line sigils are errors.
- **§2.7–2.8, inline logic.** The tokenizer only finds where a line token ends. A second
  scanner reads the token's bytes, so a `{ }` can't cross the line end. URLs, `#`, `|`, `[`,
  `]`, `->` and `<-` are literal in prose.
- **Comments.** `//` is the only comment and is skipped by the tokenizer. `///` and `//!` are
  errors. `////` is a comment. File metadata is tags.
- **§3.1–3.4, explicit nesting.**
  - Every block opens with its header keyword and closes with `end`. Inline logic closes with
    `}`.
  - A deck ends at its `end`, not at the next deck. There is no weave depth and no gather that
    closes levels.
  - A nested block exists only inside its parent, so depth can't jump.
  - Indentation is the formatter's.
- **§3.5, scope by position.** A `var` in a deck is that deck's state (`customer.offer`), a
  `let` lives for one body, and only file-level declarations are global.
- **§4.1–4.5, predictive and context-free.** LL(2) (see the table). No trial parses, no flags.
  Reference kinds are visible:
  - there is no divert;
  - a call has `(`;
  - a storylet reference has `seen` or `since`;
  - an item has a leading `.`;
  - a number starts with a digit.
- **§5.1, small.**
  - 4 line sigils;
  - 30 keywords;
  - one block shape (`header:` … `end`, with `else` between branches);
  - one inline shape;
  - no construct for flow at all.

### Tensions

1. **`else` between branches.** §3.3 forbids implicit closing. Here `else` ends one branch's
   statements and starts the next inside the same block, which `end` closes. It is an explicit
   separator at the same depth, like a `,` between Zig switch prongs, not a shallower marker.
   Still, a branch has no closer of its own. A stricter variant would end each branch with
   `end`, at the cost of much noise.
2. **Keyword-led lines.** I read §2.5 as banning keywords that are keywords only at line start
   (ink's `VAR`, `INCLUDE`). Every keyword here is reserved everywhere, and prose always has a
   sigil, so a keyword can't be mistaken for prose. A stricter reading ("no line may start with
   a keyword") would force a sigil on every code line, which is direction A's territory.
3. **No statement terminator.** Zig uses `;`. Here the boundary rule above does the job, as
   Lua does, and `return` needs a value. It holds for this grammar, but each new statement
   form must keep it.
4. **Mid-line line tokens.** A PROMPT ends a header line, and the grammar would also allow
   `x = 1 | text` on one line, since newlines aren't grammar. The formatter puts statements on
   their own lines. The lexer and parser are unaffected.
5. **Not Zig in a few places.**
   - `not` binds looser than comparisons (Python), unlike Zig's `!`.
   - Values are dynamically typed, as in ink.
   - `+` converts numbers and items when concatenating strings.

## Trade-offs

**Strengths**

- **World simulations get flat.** 03 needs no threads, no return-point diverts and no
  `-> DONE`. People, exits and rooms are decks whose guards read the state, and the world tick
  and the endings are prioritised beats.
- **The control-flow core is tiny.** There are no diverts, knots, stitches, labels, tunnels,
  threads or weave depths. What happens next is always "whatever the state now allows", so a
  debugger only needs to show state and eligibility.
- **One path names one thing**, the same for the script, the host and diagnostics
  (`customer.who`, `pier.gulls`). Decks and items never collide.
- **References show their kind** with almost no sigils: `x`, `f()`, `seen x`, `.x`.
- **The grammar is LL(1) except for `else when`** (k=2). Lexing is trivially line-independent:
  four line sigils, plus strings that close on their line.
- **Prose is nearly free text.** Only `{ } \` are special, and URLs, `#`, `|`, `[` and arrows
  are literal. Glue is a trailing `\`.
- **One block shape** (`header:` … `end`) and one guard keyword (`when`) cover decks,
  storylets, conditions, sequences and the local weave. `once` means "first time only" both
  on storylets and as a sequence.
- **Salience is explicit.** `priority` orders beats and choices, and plays the role of thread
  order.

**Weaknesses**

- **Linear stories pay for the model.** 01 needs a `Stage` enum and `deck x when stage == .x:`
  per scene, and every divert becomes `stage = .x`. The boilerplate is real.
- **Authors must think in turns.** Text before a label that ink skipped on a loop-back becomes
  a `once` beat. A gather becomes a beat that replays each turn, and `ask` is needed for local
  weave. 02's customer needs an `arrived` flag to play the greeting once per customer.
- **Echoed choice text is written twice** (prompt and first body line). That is explicit and
  good for localisation, but repetitive.
- **Knot parameters and temps that outlive a choice become deck state** (`customer.offer`),
  set by a rule. This is more ceremony than `-> customer("Pip", 4, -> after_customer)`.
- **There is no early exit.** ink's `->-> sold_out` becomes a value rule plus an `else` branch
  in the caller.
- **Order is global.** Which beat plays first and which choice is listed first depend on
  priority and source order across the whole file, not on local position.
- **Inline sequences are wordy**: `{shuffle: "a" else: "b" else: "c"}` against ink's `{~a|b|c}`.
  Inline branches are strings, so text inside them has to be quoted.
- **No types.** `all(here)` reads oddly: the universe comes from a value, because type names
  never appear in expressions. Common words (`deck`, `end`, `once`, `seen`, `since`) are
  reserved.
