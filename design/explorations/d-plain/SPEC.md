# kreate, direction D: Plain words

A story is written as plain instructions to a stage manager: scenes to go to, lines to show,
choices to offer, and short sentences about what is true and what changes. Underneath it is
C's storylet model; `go to` is sugar for one hidden piece of state.

## Philosophy

A novelist already knows how to write a gamebook: numbered sections, text to read, and
choices that say "go to 42". Direction D starts from that, and keeps the storylet engine of C
([storylets.md](../c-storylets/DESIGN.md)) underneath. A **scene** is a section: its lines play each
time the story goes to it, and its choices are offered until one of them moves the story on.
`go to` is flow sugar. It sets one hidden piece of state, the current scene, and ends what is
playing, so a linear story needs no stage list and no conditions on its scenes. Where a story
is a world rather than a path (03), a scene says **while** it is in play
(`scene kitchen while here is .kitchen`). Then it is exactly a C deck: every scene whose
condition holds offers its choices. Everything a writer types between the line marks is
English: conditions are short sentences with a small fixed vocabulary (`coins is at least 8`,
`pier.gulls was chosen`, `harbour was visited more than once`), changes are imperatives
(`add 1 to coins`, `take .oil_can from carrying`, `set here to .stairs`), and blocks close
with `end`. Punctuation is kept for what writers already read: `|` before each line the
reader sees, `?` before what the player can pick, `#` for a tag, `{ }` for the words that
change, `+ - * /` for arithmetic, a dot before a named thing (`.lit`), brackets around a
collection. There are no `:`, `=`, `==`, `+=`, `&&` or quoted text inside `{ }`. The
grammar stays C's kind: every line kind is known from its first token, every block closes
explicitly, and the parser needs at most 3 tokens of lookahead.

## Writer's guide

**Lines.** Every line the reader sees starts with `|`. Start a line with `#` to attach a note
for the game to the line above it (`# mood: cold`). Lines that start with `//` are notes to
yourself; nobody else sees them. To carry on a line on the next one, end it with `\`.

**Scenes.** Write `scene harbour`, then what happens there, then `end`. The story begins at
the top of the file: write `go to harbour` there to send it to the harbour. Each time the
story goes to a scene, its lines play from the top. Put lines inside `once` … `end` to play
them only the first time.

**Choices.** A line starting with `?` is something the player can pick. The words after `?`
are what the menu shows. Below it, write what happens when it is picked, then `end`. Most
choices end with `go to` another scene. A choice that doesn't stays where it is: the player
picks again from what is left. A choice can be picked once, unless you write `repeatable`
under it. Write `spoken` under it to also print its words as the first line. Write
`called wander` to give it a name, and `only if …` to offer it only sometimes. Write
`if nothing else` … `end` for what happens when nothing is left to pick.

**Choices inside a choice** are asked straight away. Once the player has picked one, the
story goes on with the lines below them.

**Remembering things.** Near the top, write what the story keeps track of and how it starts:
`coins starts as 20`, `stall_name starts as "Wren's Spice Stall"`, `sold_out starts as no`.
Fixed values are `days is always 3`. A list of named things is `tides are low, rising, high
and falling`; write a dot when you mean one of them: `tide starts as .low`.

**Changing things.** `set here to .stairs`. `add 1 to coins`. `take 1 from stock`.
`add .oil_can to carrying`. `take .oil_can from carrying`.

**Asking about things.** `if` … `otherwise if` … `otherwise` … `end` plays only the part
whose sentence is true. Sentences are: `coins is 8`, `is not`, `is more than`,
`is less than`, `is at least`, `is at most`; `carrying has .matches`, `told lacks .Mara`,
`carrying has any of [.oil_can, .spyglass]`; `wander was chosen`, `was not chosen`;
`harbour was visited more than once`, `less than 4 times`; joined with `and`, `or` and `not`.

**Words that change.** Inside a line, `{coins}` shows a value. `{if harbour was visited more
than once {the same} otherwise {a}}` picks words. `{in order {a} {b}}` shows `a` the first
time and `b` from then on; `{in turn {a} {b}}` goes round and round; `{in any order {a} {b}}`
shuffles; `{once {a} {b}}` shows each once, then nothing. Braces inside braces are words
again. The same four words work as blocks of whole lines, with `then` between the parts.

**Bringing things along.** A scene can keep its own things (`who starts as ""`), and
`go to customer with who as "Pip", budget as 4` fills them in on the way.

**Rules** are instructions you write once and use anywhere: `rule weigh(measures)` … `end`,
used as `weigh(2)`. A rule can `answer` with a value for use inside `{ }`, and a rule that
says `go to` stops everything that was going on and goes there.

**Worlds.** `scene kitchen while here is .kitchen` is in play whenever its sentence is true;
`scene exits always` is in play all the time. Every scene in play offers its choices,
in the order you wrote them. Lines inside `every turn` … `end` play each time the player is
about to choose while the scene is in play, and `after every choice` … `end` runs after each
pick. `the end` ends the story.

## Sigils and words

**Line sigils.** A line token runs from its sigil to the end of the line.

| Sigil | Token | Meaning |
|---|---|---|
| `\|` | PROSE | a line the reader sees, with words that change in `{ }` |
| `?` | PROMPT | what the menu shows for a choice; never printed unless the choice is `spoken` |
| `#` | TAG | a note for the game, on the line before it, or the next line printed |
| `//` | comment | for the writer; `///` and `//!` are reserved errors |

**Inside line tokens** only `{`, `}` and `\` are special (as in C). `{` opens words that
change; inside them, `{` opens words again. `\{`, `\}`, `\\` escape; a final `\` on a `|` line
is glue. Everything else is literal: URLs, `#`, `|`, `?`, `[`, `]`, `->`, `<-`, quotes.

**Code punctuation**, the whole set:

| Mark | Meaning |
|---|---|
| `.kitchen` | one named thing from a list |
| `a.b` | a name inside a scene (`pier.gulls`, `customer.who`) |
| `[.a, .b]` | a collection of things; the empty one is the word `nothing` |
| `name(…)` | using a rule |
| `"…"` | text, in code only (prose never needs quotes) |
| `+ - * /` | arithmetic; `+` also joins text and collections, `-` takes things out |
| `,` | between rule inputs, list items, `with` fillings |
| `@"…"` | any text used as a name, reserved words included |

**Words.** 60 reserved words, every one a keyword everywhere (goals §2.5). They are grammar
words; story nouns such as `deck`, `stage`, `item`, `room`, `seen` stay free.

| Group | Words |
|---|---|
| Declaring | `scene` `while` `always` `rule` `game` `changes` `starts` `as` `is` `are` `every` `turn` `after` `choice` |
| Choices | `called` `only` `if` `repeatable` `spoken` `nothing` `else` |
| Doing | `set` `to` `add` `take` `from` `go` `with` `let` `be` `answer` `the` `end` |
| Blocks | `otherwise` `then` `once` `in` `order` `any` |
| Sentences | `not` `more` `less` `than` `at` `least` `most` `has` `lacks` `of` `and` `or` `mod` `was` `visited` `chosen` `times` `turns` `since` `yes` `no` |

Sentence shapes, all fixed:

| Write | Means (C) |
|---|---|
| `a is b`, `a is not b` | `a == b`, `a != b` |
| `a is more than b`, `is less than`, `is at least`, `is at most` | `>` `<` `>=` `<=` |
| `a has b`, `a lacks b`, `a has any of b` | `a has b`, `not (a has b)`, `a & b != []` |
| `x was chosen`, `x was visited`, `x was not chosen` | `seen x > 0`, `seen x == 0` |
| `x was visited more than once`, `… less than 4 times`, `at least`, `at most` | `seen x > 1`, `seen x < 4`, … |
| `times x was chosen` | `seen x` |
| `turns since x was chosen` | `since x` (-1 if x never played) |
| `yes`, `no`, `nothing` | `true`, `false`, `[]` |

Built-in rules (not reserved, but can't be redefined): `random(low, high)`, `seed_random(n)`,
`turns_taken()`, `choices_listed()`, `smaller(a, b)`, `larger(a, b)`, `whole(x)`,
`round_down(x)`, `count(c)`, `lowest(c)`, `highest(c)`, `any_of(c)`,
`between(list, low, high)`, `number_of(thing)`, `item(list, n)`, `next(thing)`,
`previous(thing)`, `text_of(x)`.

## Runtime model

D is C's storylet engine with one hidden variable added. The compiler lowers every construct to
C's beats and choices; this section states the result directly.

### State

- every variable: story-wide (`starts as` at the top) and per scene (`starts as` in a scene);
- `current`: the current scene, or none, plus an **arrival pending** flag;
- per scene: its visit count and the turn of its last visit, and for a `while` or `always`
  scene, whether it was in play at the last choice phase;
- per choice: its pick count and the turn of its last pick;
- per sequence site (`once`, `in order`, `in turn`, `in any order`): its counter and shuffle order;
- the turn number (picks made so far) and the random state.

Saving saves exactly this.

### Kinds of scene

- A **go-to scene** (`scene x`) is in play while `current` is `x`.
- A **while scene** (`scene x while S`) is in play while `S` is true; an **always scene**
  (`scene x always`) is always in play. They are C decks. `go to` one of them is an error.

A scene's parts, in this fixed order: its own variables; its **opening** (the statements
written directly in it); its `every turn` blocks; its **choices** and `if nothing else`.

### Playing

- `go to x [with a as e, …]` evaluates the fillings, assigns them to `x`'s variables, sets
  `current = x` and arrival pending, and **ends the storylet that is playing**: every rule
  call between it and the `go to` returns at once, and nothing after it runs. That is ink's
  divert and ink's `->->` override in one statement.
- **Arriving** at a scene adds one to its visit count, records the turn, and plays its opening.
- A choice plays when it is picked: its pick count and turn are recorded, `spoken` prints the
  prompt as a line, then its body runs.
- Choices directly inside a choice body form a **menu**. When the body reaches it, the menu's
  eligible choices are offered (or its `if nothing else` is taken, or the menu is skipped if
  it has neither). The pick counts as a turn. Then the body goes on after the menu.
- `the end` stops the story.

### A turn

The story starts by setting every variable in reading order, then plays the **beginning**:
the top-level statements, in reading order. Then it loops:

1. **Text phase.** Repeat, with at most 64 arrivals per phase (more is a run-time error):
   1. If an arrival is pending, clear it and arrive at `current`.
   2. Otherwise take the first scene, in reading order, that is in play and not yet handled in
      this phase. Mark it handled. If it is a while scene that was not in play at the last
      choice phase, arrive at it. Then play its `every turn` blocks.
   3. If neither applies, the phase is over.

   So the go-to chain plays first (02: `after_customer → next_customer → customer`), then
   every scene in play adds its every-turn text in reading order. An `every turn` block plays
   once per turn, by its name, and an opening once per arrival, however many.
2. **Choice phase.** Walk the scenes in play in reading order and, inside each, its choices in
   written order. A choice is listed when its `only if` holds and it is `repeatable` or was
   never picked. Its condition is evaluated first, then its prompt. `choices_listed()` is the
   number listed before it.
   - If any were listed, offer them.
   - Otherwise take the first `if nothing else`, in the same order, without asking. It counts
     as a pick.
   - Otherwise the story has **run out**: a run-time error. `the end` is the clean ending.
3. **Pick.** The turn number goes up by one, the choice plays, then every
   `after every choice` block plays, in reading order. Go back to 1.

Conditions must not print. A `go to` inside `after every choice` or `every turn` ends that
block and makes an arrival pending, like anywhere else.

### Counts

- `x was visited` counts arrivals, `x was chosen` counts picks.
- `turns since x was …` is the turn number minus the turn recorded at x's last arrival or
  pick; -1 if never. A scene's arrival is recorded once per arrival, not per turn, so
  02's "losing patience" counts the turns spent with this customer.

### Kinds of value

Values are numbers, text, yes/no, a thing (one item of a list), and collections (sets of
things, possibly from several lists). There is one kind of number: `/` keeps the fraction
(`7 / 2` is `3.5`), `whole(x)` drops it, and a number prints without a trailing `.0`.
Each variable takes the kind of its starting value and every later assignment must keep it.
A thing variable only holds things of its starting value's list. A list's name is the
collection of all its things (`rooms`, `tides`), so the universe of a list is always named,
never taken from a value. `+` with text on either side joins as text. `add 1 to lamp` moves a
thing one step along its list; moving past either end is a run-time error.
Printing follows C §9.4: a collection prints its things' names ordered by number, then list
name, separated by `, `.

### Rules

- `answer e` leaves a rule with a value. A rule that prints or goes may only be used on its
  own line, never inside `{ }` or a condition.
- `changes a and b` lets the rule change those inputs in the caller: the arguments for them
  must be variables or locals. Other inputs are the rule's own copies.
- `game rule` is a host rule (C §4.3): the game may supply it by name; otherwise its body runs.
- A rule may use itself, up to the call-depth limit.

### Host interface

D takes C's sketch (storylets.md §10) and fixes three points:

1. **Names.** The game addresses everything by the script's own paths: `customer.who`,
   `pier.gulls`, `rooms`. The current scene is readable as a path (`current_scene` in the
   API, not in the language), and the game may send the story to a go-to scene by name
   between turns (chapter select, debugging); this is a `go to` from outside.
2. **Game rules** may answer values and may be used in conditions. The runtime evaluates
   conditions in the order this section defines, so calls are deterministic. A game rule
   must not print or change story state; a story-side fallback body may.
3. **Turn API.** `start`, `next_line` (text, tags, glue flag), `choices` (prompt text and
   tags, in listing order), `pick(index)`, `state` (`playing`, `waiting`, `ended`,
   `ran_out`), `save`, `load`, `story_tags`. Lines are pulled; the engine never calls back
   except for game rules.

### Limits

Every limit is fixed, per TigerStyle. D sizes all of C's open ones (storylets.md §11.1).

| Limit | Value |
|---|---|
| Arrivals per text phase | 64 |
| Choices listed per turn | 32 |
| Menu nesting inside choices | 8 |
| `{ }` nesting (words in logic in words …) | 8 |
| Rule call depth | 64 |
| Block nesting in the parser | 32 |
| Things per list / lists per collection | 64 / 8 |
| Scenes / choices / rules per story | 4096 / 16384 / 4096 |
| Variables per story (all scenes) / sequence sites | 4096 / 8192 |
| Inputs per rule, fillings per `go to` | 16 |
| Name length / text value length / printed line length | 64 / 1024 / 1024 bytes |
| Tags per line | 8 |
| Source file | 4 MiB, 65535 lines |
| Turns | 2^31 - 1 |

## Addressed shortcomings

| Key | D |
|---|---|
| `linear_boilerplate` | **Solved.** `scene x` … `end` and `go to x`; no stage list, no condition per scene, no assignment per divert. The compiler owns the hidden `current` scene. 01 has no state at all. |
| `thinking_in_turns` | **Mostly solved.** A scene's opening plays once per arrival, which is what a writer means; `once` covers "first time only". 02's `arrived` flag is gone. Turns surface only in two named blocks, `every turn` and `after every choice`, which the linear sample doesn't use. |
| `echoed_choice_text` | **Solved** for plain echoes: `spoken` prints the prompt. Mixed text (`'One ticket[.'],' I said`) is still written out, since the printed line differs. |
| `scene_parameters` | **Solved.** A scene keeps its own things; `go to customer with who as "Pip", budget as 4` fills them in. No `meet` rule. A divert-target parameter has no counterpart: scenes are not values (see Trade-offs). |
| `early_exit` | **Solved.** `go to` ends the playing storylet, through any rules in between. 02's `check_stock()` says `go to sold_out` itself, as ink's `->-> sold_out` did. |
| `global_order` | **Partly.** Within a scene, order is written order, and a go-to story has only one scene in play, so order is local. C's numeric `priority` is gone: the world tick is `after every choice`, endings are `go to` from it. Several scenes in play still order by reading order across the file (03 writes people and exits before rooms). |
| `inline_variation` | **Solved for quoting.** Branches are words in braces: `{in turn {creaked} {groaned}}`, `{if c {a} otherwise {b}}`. No quotes, and a branch can hold `{ }` itself. Still longer than ink's `{&a\|b}`. |
| `types_and_universes` | **Mostly solved.** A list's name is its universe (`count(people)`, `rooms - .lamp_room`, `clues - known`), so `all(here)` is gone. One kind of number removes `float()`/`int()` casts. Kinds are inferred from starting values and checked, but never written. |
| `reserved_words` | **Not solved; traded.** D reserves 60 words to C's 30, but they are grammar words (`is`, `than`, `with`, `then`) rather than story nouns: `deck`, `stage`, `seen`, `item` are free, and 01 names a scene `deck`. Collisions left: `turn`, `times`, `order`, `game`, `choice`, `scene`, `end`, `from`, `to` (03 renamed `take(from, into)` to `move_item(source, target)`). `@"…"` escapes. |
| `code_feel` | **Mostly solved.** No `:`, `=`, `+=`, `==`, `ref` or `else when`; code lines read as sentences (`add offer to coins`, `if stock is at most 0`). `changes amount` is written once, at the rule. What stays: `end` closes every block, rules use `name(…)`. |
| `since_zero` | **Solved where it mattered.** A scene's visit is recorded once per arrival, so `turns since customer was visited` grows while the customer stays, and 02's line shows. `turns since look was chosen is 0` still means "picked last turn" (03). |
| `beat_once_per_phase` | **Solved.** An opening plays once per `go to`, however many in one phase (bounded by 64 arrivals); `every turn` plays once per turn by its name. Neither has a hidden per-phase rule. |

## Feature mapping

| ink | D |
|---|---|
| Plain text | `\|` line |
| `//`, `/* */` | `//` only; a block comment is a run of `//` lines |
| Global, knot, line, choice tags | `#` lines: top of file is the story's; after a line or prompt belongs to it; otherwise to the next line printed |
| Dynamic tags | `# coins: {coins}` |
| Knots, stitches | Scenes (flat); a stitch is a scene of its own (`deck`, `below`, `arrive`) |
| First stitch as default | `go to` the first part's scene at the end of the knot's opening |
| Divert, dotted divert, same-line divert | `go to x` |
| Labelled gather looped back to | The scene starts there; a loop is `go to` the scene; text before the label is `once` |
| `-> END`, `-> DONE` | `the end` (DONE in threads goes away with threads) |
| Glue `<>` | Final `\` |
| `*` once, `+` sticky | Choices are once by default; `repeatable` |
| `[suppressed]` text | The prompt is menu text only |
| Echoed choice text | `spoken` |
| Mixed `a[b]c` | The body writes the printed line in full |
| Conditional choice | `only if …` |
| Fallback `* ->` | `if nothing else` … `end` |
| Nested weave, gathers | Choices inside a choice; the lines after them are the gather |
| Labels, read counts | `called x`, `x was chosen`, `x was visited … times`, `times x was chosen` |
| `TURNS_SINCE` | `turns since x was chosen / visited` |
| `TURNS()`, `CHOICE_COUNT()` | `turns_taken()`, `choices_listed()` |
| `{a\|b}` `{&a\|b}` `{!a\|b}` `{~a\|b}` and multiline forms | `in order`, `in turn`, `once`, `in any order`, inline `{in turn {a} {b}}` or as blocks with `then` |
| Inline `{c: a\|b}` | `{if c {a} otherwise {b}}` |
| `VAR`, `CONST`, `temp` | `x starts as v`, `x is always v`, `let x be v` |
| Divert-target values and parameters | Dropped: scenes are places, not values; choose with `if` and `go to` (02's `finale`, `when_done`) |
| Arithmetic, `mod`, int/float mixing | `+ - * / mod`; one kind of number |
| Comparisons, `and or not`, `&& \|\| !` | Sentences (`is at least`, …), `and`, `or`, `not` |
| `++`, `+=`, `-=`, `=` | `add 1 to x`, `add e to x`, `take e from x`, `set x to e` |
| String `?` substring | `has` |
| if, else-if, switch | `if` / `otherwise if` / `otherwise` / `end` |
| Functions, return, `ref`, recursion | `rule`, `answer`, `changes`, rules using themselves |
| Text-printing functions | Rules with `\|` lines; inside `{ }` a rule answers text |
| Knot parameters | Scene variables filled by `go to x with a as e` |
| Tunnels, chained tunnels | Rules used as lines (`weigh(2)` then `check_stock()`) |
| `->-> x` override | `go to x` inside the rule |
| `EXTERNAL` with fallback | `game rule` with a body |
| `RANDOM SEED_RANDOM MIN MAX INT FLOOR FLOAT` | `random`, `seed_random`, `smaller`, `larger`, `whole`, `round_down`; no `float` |
| `LIST` with initial and explicit values | `rooms are a, b and c`, `tides are low as 1, …`, plus a `starts as` variable |
| List `+= -=`, `++`, `+ int` | `add`, `take`, `add 1 to lamp`, `next`, `previous` |
| `?` `has` `!?` `hasnt` `^` | `has`, `lacks`, `has any of` |
| `== < >=` on lists, `()` | Sentences compare by number; `nothing` |
| `LIST_COUNT MIN MAX RANDOM VALUE RANGE` | `count`, `lowest`, `highest`, `any_of`, `number_of`, `between` |
| `LIST_ALL(x)`, `LIST_INVERT(x)` | The list's name (`tides`); `clues - known` |
| `Room(n)` | `item(rooms, n)` |
| Threads `<-` with parameters and return points | `while` and `always` scenes; the room calls `tell_who_is_here()` for the printed part |
| `turn` knot run after each choice | `after every choice` |

## Grammar

EBNF: `{ x }` zero or more, `[ x ]` optional, `|` alternation. Spaces and newlines only separate
tokens.

### Tokens

```ebnf
PROSE   = "|" line_text .
PROMPT  = "?" line_text .
TAG     = "#" line_text .
comment = "//" { byte } .            (* skipped; "///" (exactly 3) and "//!" are errors *)
STRING  = '"' { char | '\"' | "\\" } '"' .           (* closes on its line *)
IDENT   = letter { letter | digit } | '@"' { char } '"' .   (* letter = A-Z a-z _ *)
INT     = digit { digit } .
FLOAT   = digit { digit } "." digit { digit } .
punct   = "(" | ")" | "[" | "]" | "," | "." | "+" | "-" | "*" | "/" .
```

`:`, `=`, `<`, `>`, `!`, `&`, `;` and `{ }` are not code tokens: outside line tokens they are
errors.

### Line text (second scanner, run on one PROSE, PROMPT or TAG token)

```ebnf
line_text  = { text_byte | escape | inline } [ glue ] .
escape     = "\{" | "\}" | "\\" .
glue       = "\" .                   (* last byte of a PROSE token only *)
inline     = "{" ( expr | inline_if | inline_seq ) "}" .
inline_if  = "if" expr words { "otherwise" "if" expr words } [ "otherwise" words ] .
inline_seq = sequence_kind words { words } .
words      = "{" { text_byte | escape | inline } "}" .   (* text again; nesting at most 8 *)
sequence_kind = "in" "order" | "in" "turn" | "in" "any" "order" | "once" .
```

Inside `inline`, the code tokens of §Tokens apply, `|` `?` `#` `//` are errors, and `{` opens
`words`. Inside `words`, only `{ } \` are special, as in any line text.

### Declarations

```ebnf
file        = { TAG } { declaration | statement } .  (* top-level statements: the beginning *)
declaration = list_decl | const_decl | var_decl | rule_decl | scene_decl | after_decl .
list_decl   = IDENT "are" list_item { ( "," | "and" ) list_item } .
list_item   = IDENT [ "as" [ "-" ] INT ] .
const_decl  = IDENT "is" "always" expr .
var_decl    = IDENT "starts" "as" expr .
rule_decl   = [ "game" ] "rule" IDENT "(" [ IDENT { "," IDENT } ] ")"
              [ "changes" IDENT { ( "," | "and" ) IDENT } ] { statement } "end" .
after_decl  = "after" "every" "choice" { statement } "end" .
scene_decl  = "scene" IDENT [ "while" expr | "always" ]
              { var_decl | const_decl } { statement } { every_turn }
              { choice | fallback } "end" .
every_turn  = "every" "turn" { statement } "end" .
choice      = PROMPT { TAG } { modifier } { statement | choice | fallback } "end" .
modifier    = "called" IDENT | "only" "if" expr | "repeatable" | "spoken" .
fallback    = "if" "nothing" "else" { statement | choice | fallback } "end" .
```

Each modifier may appear at most once (checked after parsing). Adjacent `choice` and
`fallback` items inside a body form one menu; at most one fallback per menu or scene.

### Statements

```ebnf
statement = prose_run | TAG | call | set | add | take | go | let | answer | the_end
          | if_block | sequence_block .
prose_run = PROSE { TAG } { PROSE { TAG } } .
call      = path arguments .
set       = "set" path "to" expr .
add       = "add" expr "to" path .
take      = "take" expr "from" path .
go        = "go" "to" path [ "with" filling { "," filling } ] .
filling   = IDENT "as" expr .
let       = "let" IDENT "be" expr .
answer    = "answer" expr .
the_end   = "the" "end" .
if_block  = "if" expr { statement } { "otherwise" "if" expr { statement } }
            [ "otherwise" { statement } ] "end" .
sequence_block = sequence_kind { statement } { "then" { statement } } "end" .
```

Placement (checked after parsing, as in C): `answer` only in rules; a rule that prints, says
`go to` or says `the end` is used only as a `call` statement, never in `{ }` or a condition;
`go to` names a go-to scene; a filling names a variable of that scene. Rules, `every turn`
and `after every choice` hold no choices (the grammar already says so).

### Expressions

```ebnf
expr       = and_expr { "or" and_expr } .
and_expr   = not_expr { "and" not_expr } .
not_expr   = { "not" } comparison .
comparison = sum [ compare sum ] .              (* non-associative *)
compare    = "is" [ "not" | "more" "than" | "less" "than" | "at" ( "least" | "most" ) ]
           | "has" [ "any" "of" ] | "lacks" .
sum        = product { ( "+" | "-" ) product } .
product    = unary { ( "*" | "/" | "mod" ) unary } .
unary      = { "-" } primary .
primary    = INT | FLOAT | STRING | "yes" | "no" | "nothing" | item | collection
           | "(" expr ")"
           | "times" path "was" happened
           | "turns" "since" path "was" happened
           | path [ arguments | "was" history ] .
happened   = "visited" | "chosen" .
history    = "not" happened | happened [ count ] .
count      = ( "more" "than" | "less" "than" | "at" ( "least" | "most" ) )
             ( "once" | INT "times" ) .
path       = IDENT { "." IDENT } .
arguments  = "(" [ expr { "," expr } ] ")" .
item       = "." IDENT .
collection = "[" expr { "," expr } "]" .
```

Precedence, loosest first: `or`, `and`, `not`, the sentence comparisons, `+ -`,
`* / mod`, prefix `-`. As in goals' departures, `not` binds looser than comparisons:
`not told has .Mara` is `not (told has .Mara)`. Item names are unique across all lists, so
`.x` is never ambiguous and needs no qualified form.

## LL(k) and line independence

### Parser decisions

Every decision is made from at most 3 tokens, and only one needs 3. The parser never
backtracks, sets no modes, and reads each token once.

| Decision | Deciding tokens | k |
|---|---|---|
| Declaration or statement at the top, in a scene, in a body | keyword, PROSE, TAG, PROMPT; for IDENT the second token: `are` list, `is` constant, `starts` variable, `(` or `.` call | 2 |
| Fallback or `if` statement | `if` `nothing` `else` vs `if` `nothing` other / `if` other | 3 |
| Scene condition | `while` / `always` / anything else | 1 |
| Scene section | variable (IDENT `starts`/`is`) → statement → `every` → PROMPT or fallback; each section ends when the next one's first tokens appear | ≤ 3 |
| Choice modifiers | `called` / `only` / `repeatable` / `spoken`, else the body starts | 1 |
| Body item | PROMPT or fallback joins the menu; `end` closes | ≤ 3 |
| Another branch | `otherwise` `if` vs `otherwise` other | 2 |
| End of a branch | `otherwise`, `then` or `end` | 1 |
| Sequence kind | `in` then `order` / `turn` / `any`; `once` | 2 |
| Comparison word | after `is`: `not` / `more` / `less` / `at`, then `least` / `most`; else a value | 1 per step |
| `has` or `has any of` | the token after `has` | 1 |
| Path, call or history | after the path: `(`, `was`, or anything else | 1 |
| History form | after `was`: `not` / `visited` / `chosen`; then a count word or not | 1 |
| Count | `once` vs INT `times` | 1 |
| `go to` fillings | `with` or not | 1 |
| Inline form | after `{`: `if`, `in`, `once` vs an expression start | 1 |
| More text branches | `{` or not | 1 |
| Prose run continues | PROSE or TAG next | 1 |
| List item value, parameter list end | `as`; `,` / `and` vs anything else | 1 |

### Goals, rule by rule

| Goal | How D meets it |
|---|---|
| §1.1, 1.4 Lines tokenize alone | Every line starts in code mode; recovery at the next newline |
| §1.2 No token crosses a newline | Line tokens and strings end on their line; `{ }` can't cross it |
| §1.3 No block comments | `//` only |
| §1.5 Modes from characters only | Code → line token on `\|` `?` `#` `//`, → string on `"`; line text → logic on `{`; logic → words on `{`, → string on `"`. Only bytes already read on the line decide |
| §1.6, 1.7 Bytes | Control bytes and stray `\r` in line tokens are errors; UTF-8; `\r\n` accepted |
| §1.8 Identifiers | ASCII, never starting with a digit; numbers are never names |
| §1.9 Whitespace | Phrase words are separate tokens; a newline inside `is at least` is legal and the formatter joins it |
| §2.1–2.3 Prefixed runs | Prose is a run of `\|` tokens joined by adjacency; prompts and tags have their own sigils |
| §2.4 First token decides | `\|` `?` `#` `//` or code; a code line is known by its first keyword or by IDENT + second token |
| §2.5 Keywords | 60 words, reserved everywhere, `@"…"` escape; keyword-led code lines as in C's decision |
| §2.6 Special characters | Code characters have one meaning each; in every line token only `{ } \` are special. `{` always opens a nested part (logic in text, text in logic) |
| §2.7 Inline logic | Second scanner inside the token, bounded nesting of 8 |
| §2.8 Literal prose | URLs, `#`, `\|`, `[ ]`, `->`, `<-`, quotes, `?` are literal |
| Comments | `//`; `///` and `//!` reserved errors; `////` plain |
| §3.1–3.4 Explicit nesting | Every block opens with a keyword or PROMPT and closes with `end`; inline parts close with `}`; indentation is the formatter's |
| §3.5 Scope by position | A scene's variables belong to it (`customer.who`); `let` to its body; rule inputs to the rule |
| §3.6 Separators | `otherwise`, `then`, at the block's own depth |
| §4.1–4.2 LL(3), no backtracking | Table above; k = 3 only for `if nothing else` |
| §4.3 No modes | The parser never changes how the tokenizer reads |
| §4.4 Kinds visible | value `a.b`, call `a.b(…)`, storylet `a.b was …` / `times a.b was …` / `turns since a.b was …`, scene `go to a.b`, item `.x`, number vs name |
| §4.6 TigerStyle | Explicit parser stack (32), every runtime size fixed (Limits) |
| §4.7 No terminator | Statements start with PROSE, TAG, PROMPT, IDENT or `set add take go let answer the if in once every after scene rule game`. Expressions continue only with `+ - * / mod is has lacks and or was ( . ,` and the closed phrase words after them, none of which start a statement. The same holds for headers: a `while`, `only if` or `changes` part ends at the first token that can't continue it |
| §5 Small | 4 line sigils, 10 code marks, one block shape, one inline shape, no `:` or `=` |

### Tensions

1. **Menus are runs of blocks.** Choices inside a choice form a menu by adjacency, and the
   menu ends where the next statement starts. Each choice block still closes with `end` and
   nothing closes implicitly, but the menu itself has no closer, unlike C's `ask … end`. Two
   menus in a row need a line between them. This reads §2.2's "runs by adjacency" as
   applying to sibling blocks; the maintainer may judge that a stretch.
2. **`go to` looks like a divert.** It is sugar for assigning one hidden variable plus ending
   the playing storylet, but it spells the flow construct goals' decision dropped.
3. **Scene sections are positional.** A scene's opening, `every turn` blocks and choices must
   come in that order. A line after the first choice is a syntax error ("lines go before the
   scene's choices"), not a new meaning.
4. **`{` has two roles** by depth: logic inside text, text inside logic. It is one rule
   ("braces open the other kind"), the second scanner keeps a bounded stack, and no character
   changes meaning between prose, prompts and tags.
5. **More keywords.** Sentences cost 60 reserved words. They are function words, but `turn`,
   `times`, `order`, `game`, `scene`, `end`, `from` and `to` are plausible story names.
6. **IDENT-led lines need k = 2** (`coins starts …` vs `weigh(…)`), and a scene's variable
   section ends at the first statement, so a variable declared after a statement is an error.

## Proposed goals changes

All are changes to the **Decided questions** (and one table row), none to §1–§5. Each needs
the maintainer's yes.

1. **Which ink features to keep.** Add: "Scenes may be written as places the story goes to.
   `go to x` assigns the hidden current scene and ends the storylet that is playing, rules
   included. It replaces ink's divert and its `->->` override; `every turn` and
   `after every choice` name the two per-turn moments." Reason: removes C's stage boilerplate
   and its missing early exit, the two costs writers feel first.
2. **Sigils.** Replace "blocks are `header:` … `end`" with "blocks are a keyword or PROMPT
   header … `end`; a header needs no `:` because §4.7's boundary rule ends it". Add: "inside
   `{ }`, a `{ … }` is line text again, so inline branches need no quotes". Reason: the two
   most code-like marks in C (`:` and quoted branches) go.
3. **Namespaces.** Replace `seen a.b` / `since a.b` with `a.b was chosen|visited [count]`,
   `times a.b was …` and `turns since a.b was …`; a list's name is a value (all its items);
   item names are unique across lists, so `.Enum.x` goes. Reason: plain sentences, and a
   named universe instead of `all(value)`.
4. **Nested weave.** Replace "`ask` replaces the nested weave" with "choices written inside a
   choice body are asked there; adjacent ones form one menu" (see Tension 1).
5. **Departures table.** Replace the "dynamically typed" row with: "Each variable's kind is
   inferred from its starting value and checked; there is one kind of number, and `/` keeps
   the fraction." Reason: removes `float()`/`int()` casts and ink's silent integer division.

## Trade-offs

**Strengths**

- **A linear story is a gamebook.** 01 has no variables, no stage list and no conditions on
  scenes: `scene`, `?`, `go to`. A writer who read the cheatsheet can follow every line.
- **Code reads aloud.** `if stock is at most 0`, `add offer to coins`,
  `take .oil_can from carrying`, `harbour.wander was chosen`. There is no `:`, `=`, `==` or
  `+=` anywhere, and no quotes inside `{ }`.
- **Early exit and scene inputs are one phrase each.** `go to sold_out` inside a rule; `go to
  customer with who as "Pip", budget as 4`. C's value-rule-plus-branch and `meet` rule are gone.
- **The storylet engine is still there.** `while` and `always` scenes are C's decks, so 03's
  world model is as flat as in C, with `after every choice` instead of priorities.
- **Arrival vs every turn is explicit.** An opening plays once per `go to`, `every turn`
  once per turn. No `arrived` flags, no once-per-phase surprise, and `turns since` counts
  from arrival, which fixes 02's patience line.
- **Universes have names.** `count(people)`, `rooms - .lamp_room`, `clues - known`.
- **Prose stays free.** Only `{ } \` are special in line text, as in C.

**Weaknesses**

- **More reserved words** (60): fewer story nouns collide than in C, but more words do.
- **Sentences are longer to type** than symbols: `is at least` vs `>=`,
  `harbour was visited more than once` vs `seen harbour > 1`. The formatter can't shorten them.
- **Two models in one language.** Go-to scenes behave like a gamebook, while scenes like a
  pool of storylets. 03's choice order depends on where scenes sit in the file.
- **Scenes are not values.** ink's divert variables and divert parameters (02's `finale`,
  `when_done`) become `if … go to`. Fine for the samples; a story choosing among many scenes
  by data needs a list plus an `if` chain.
- **Menus by adjacency** and **`go to` as a divert** stretch goals' decisions (Tensions 1–2).
- **Scenes are flat.** ink's stitches become sibling scenes; `pier.gulls` works, but there is
  no `boarding.deck`.
- **Mixed choice text** (`'One ticket[.'],' I said`) is still written twice; `spoken` only
  covers exact echoes.
- **Rules still look like code**: `price_of(spice)`, `answer`, `changes`. The plain-word
  effect is strongest in scenes and weakest in 02's and 03's rule sections.
