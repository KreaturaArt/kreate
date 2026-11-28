# F · Manuscript

A storylet design (state plus guarded storylets, as in [storylets.md](../c-storylets/DESIGN.md))
whose page looks like a writer's manuscript. Prose fills the page; structure is a column of
light margin marks borrowed from Markdown and chat apps; logic sits on short `~` side lines
that a reader can skip. Flow is turning pages.

## Philosophy

A writer should be able to read the left margin of a kreate file the way they read a
manuscript: `#` starts a scene, `|` is a line of the story, `?` is something the player can
pick, `^` is a note on the line above, `~` is a stage-manager's note about the world, `->`
turns the page, and every part ends with a rule line (`---`, or `===` for a whole scene).
Every line starts with one of these marks, so the margin alone tells what each line is and the
story can be skimmed by reading only the `|` lines. Under the typography the model is C's: the
story is state plus storylets, nothing tracks a reading position, and what happens next is
whatever the state allows. The difference is that the most common state, "which page are we
on", is built in, so a linear story is written as a sequence of pages, without a stage enum,
guards or priorities. Words inside a sentence vary with compact, quote-free braces
(`{shuffle: lamps swinging | horn sighing}`).

## Writer's guide

*Everything you need to write a scene. You can ignore the rest of this document.*

**Lines.** Start every line of the story with a bar: `| The wind came off the water.`
Everything after the bar is printed exactly as you typed it, quotes, `#` signs and web
addresses included. A line that ends with a backslash `\` runs on into the next printed line,
so you can split a sentence across lines.

**Scenes are pages.** `# harbour` starts a scene called harbour; `===` ends it. The story is
always on one page. It starts on the first page in the file, and `-> #pier` turns to the pier
page: the rest of the current page is not read, and the pier is read next. `-> END` ends the
story.

**Choices.** A line starting with `?` is a choice. The words after its bar are what the player
sees in the menu. Underneath, write what happens when they pick it, and end it with `---`:

```
? | Knock on the glass
    | I knocked. The clerk looked up.
    -> #clerk
---
```

- Each choice can be picked once. `? again | Go below` stays on the menu.
- `? say | 'Is it always this empty?'` means the player says the words: they are printed too.
- `?` with no words is taken by itself when nothing else is left to pick.
- `~ only if #pier.gulls > 0` right under the choice offers it only when that is true.
- Choices written inside another choice are asked right there, and the story goes on below
  them.

**Staying on a page.** If a choice doesn't turn the page, the reader stays, and the page is
read again from the top. Put `...` on a line of its own to split a page: the part above the
dots is read only when you arrive, the part below every time you stay. `~ once` … `---` is
read the first time only.

**Remembering.** Give a choice a name, `? #wander | Walk along the pier first`, and
`#harbour.wander` is how many times it was picked. `#harbour` is how many times the harbour
page has been read. `since #look` is how many turns ago `look` was picked, or how many turns
ago you arrived at a page. Keep your own notes with `~ var coins = 20` at the top of the file;
change them with `~ coins += 5` or `~ coins = 0`, and print them with `{coins}`.

**Words that change.** Inside a line, braces vary the words:

| You type | The reader sees |
|---|---|
| `{if #harbour > 1: the same \| a}` | "the same" after the first visit, "a" before |
| `rang{if day > 1: again}` | "rang again" from day 2 on, "rang" before |
| `{shuffle: lamps swinging \| horn sighing}` | one at random |
| `{sequence: Slap. \| Slap, slap. \| Silence.}` | the next one each time, then the last forever |
| `{cycle: creaked \| groaned}` | round and round |
| `{once: The lights shrank. \| They were gone.}` | each once, then nothing |

The same words work for whole passages: `~ if day == 1` … `~ else` … `---`, or `~ shuffle` …
`~ or` … `---`.

**Notes.** `^ mood: cold` is a note for the game about the line above it. Lines starting with
`//` are notes for you; nobody else sees them.

**Scenes that come up by themselves.** `~ whenever here == .kitchen` right under a scene's
heading makes it not a page: it comes up, with its lines and choices, every turn its condition
holds. Several such scenes can be up at once, read in the order of the file.

## Sigils and words

### Line marks

Every line starts with one of these, so the first token decides what the line is.

| Mark | Line | Holds |
|---|---|---|
| `\|` at the start of a line | story line (PROSE) | one printed line, with `{...}` inside |
| `#` | scene heading | `# name` or `# name(a, b)`; opens a scene |
| `===` | scene end | closes the scene |
| `...` | page split | inside a page: above, read on arrival; below, read every time |
| `?` | choice | `? [#name] [again] [say] [\| words]`; opens a choice |
| `---` | end | closes a choice, an `~ if` / variation block, or a rule |
| `^` | tag (TAG) | one tag, with `{...}` inside; belongs to the line above |
| `~` | logic | one declaration, statement or block line |
| `->` | turn | `-> #page`, `-> #page(args)`, `-> variable`, `-> END` |
| `//` | comment | skipped; `///` and `//!` are reserved errors |

A `|` after other tokens on the same line (only a choice's `?` header may have one) starts the
choice's menu words, a PROMPT token. The tokenizer tells the two kinds apart by whether
anything but spaces came before the `|` on that line (goals §1.5: only characters already
read on the line decide).

### Inside text

Inside PROSE, PROMPT and TAG text only `{`, `}` and `\` are special. Everything else is literal,
including `#`, `|`, `[`, `]`, `?`, `^`, `->`, `<-`, `//`, quotes and URLs.

| Form | Means |
|---|---|
| `\{` `\}` `\\` | literal brace or backslash |
| final `\` | glue: the next printed text continues this line (PROSE, or a `say` PROMPT) |
| `{expr}` | print the value; a printing rule's words go into the line |
| `{if expr: words}` | the words if expr holds, else nothing |
| `{if expr: words \| words}` | the first if expr holds, else the second |
| `{sequence: … \| …}`, `{cycle: …}`, `{once: …}`, `{shuffle: …}` | varying words |

Inside an inline branch the special characters are `{`, `}`, `|` and `\` (escape `\|`).
Branch words are prose, never quoted strings; they may hold `{...}` again, up to 4 deep.
Spaces next to a branch `|` are dropped; all other spaces are kept as typed, and, as in ink, a
run of spaces in a printed line prints as one space. So `rang{if day > 1: again}.` prints
"rang again." or "rang.", and `{if c: the same | a}` prints "the same" or "a".

### Code tokens (on `~`, `?`, `#` and `->` lines)

As in storylets.md §2.4: identifiers (`[A-Za-z_][A-Za-z0-9_]*`, or `@"..."`), integers,
floats, strings `"..."` closed on their line, and `( ) [ ] , . : = += -= == != < <= > >= + -
* / &`. F adds `#`, `?`, `~`, `->`, `---`, `===` and `...` as tokens; the tokenizer takes the
longest match, so `---` is one token, never three minus signs. Each character has one meaning
in code:

| Token | Meaning everywhere in code |
|---|---|
| `#` | a named scene or choice: heading, choice name, or reference |
| `->` | a page: the turn statement, or a page value `-> #x` |
| `?` | a choice header |
| `~` | starts a logic line |
| `\|` | starts text |
| `^` | starts a tag |

### References

| Form | Refers to | Example |
|---|---|---|
| `a.b` | a value: variable, constant, parameter, local | `customer.who` |
| `a.b(...)` | a call: rule, host rule, built-in, or a list cast | `price_of(spice)`, `Room(3)` |
| `#a.b` | how many times scene or choice `a.b` has played | `#pier.gulls > 0` |
| `since #a.b` | turns since it last played (a page: since you arrived) | `since #look == 0` |
| `-> #a` | the page `a` as a value | `~ var finale = -> #poor_ending` |
| `.x`, `.List.x` | a list item | `.kitchen`, `.Room.kitchen` |
| `List()` | every item of a list | `Room() - .lamp_room` |

### Keywords

27 words, reserved everywhere; `@"word"` escapes one. They occur only after a mark on `~`, `?`,
`#` and `->` lines and inside `{...}`, never in story text.

```
again   and     const   cycle   else    END     false   has     host    if
let     list    mod     not     once    only    or      ref     return  rule
say     sequence        shuffle since   true    var     whenever
```

C's `deck`, `beat`, `choice`, `end`, `ask`, `seen`, `finish`, `priority` and `when` are gone;
`deck` and `end` are free names (01 has a page `# deck`). Built-in rule names (`turns`,
`random`, ...) are not keywords.

## Runtime model

### Scenes, pages and storylets

- A **scene** is `# name` … `===`. A scene whose first line is `~ whenever expr` is a
  **standing scene**: it is up whenever `expr` holds. Any other scene is a **page**: it is up
  while it is the current page. Scenes don't nest.
- The **current page** is built-in state: one page, or none. If the file has pages, the story
  starts on the first one. `-> #p(args)` sets it.
- A scene's lines before its choices are its **reading**. A page may split its reading with
  `...` into an **arrival part** and a **staying part**; without `...`, all of it is staying.
- The storylets are the scenes' readings (C's beats) and the choices (C's choices). Each has a
  play count and the turn it last played. `#x` reads the count.

C's model is underneath: a page `p` is a deck guarded by `page == p`, its arrival part a beat
guarded by "the page was turned to since the last reading", its staying part a beat with no
guard of its own, and a turn `-> #p` is the assignment `page = p` followed by an early end of
the storylet that is playing.

### State

Every `var`; the current page and whether it still owes its arrival part; per storylet, its
play count and last turn; per page, the turn of the last arrival; per variation site, its
counter and shuffle order; the turn number; the RNG. Saving saves exactly this.

### A turn

The story begins at turn 0. File-level `var`s and `const`s are set in source order, then the
**opening** (the statements above the first scene) is read once. Then it loops:

1. **Reading pass.** Repeat: take the first scene, in file order, that is up and hasn't been
   read in this pass, and read it. If the reading turns the page, the new page counts as not
   yet read in this pass, even if it was read before. Stop when no scene is left. A pass reads
   at most 64 scenes (a run-time error past that), so it always ends.
   Reading a scene: add one to its count and record the turn. For a page that still owes its
   arrival: mark the arrival (for `since`), set its parameters and reset its `var`s to their
   starting values in source order, then read the arrival part. Then read the staying part.
2. **Choice pass.** Go through the scenes that are up, in file order, and their choices in
   order. A choice is offered if it isn't a used-up once-choice and its `~ only if` holds.
   Evaluate its guard, then its words, once. `choice_count()` is the number collected before
   it.
   - At least one offered: show them.
   - None: take the first choice without words (a fallback) whose guard holds, without asking.
   - No fallback either: the story has **run out**, a run-time error. `-> END` is the clean
     ending.
3. **Pick.** The turn number goes up by one. The picked choice plays: its count goes up, its
   last turn is recorded, a `say` choice prints its words, then its lines run. Back to 1.

### Inside a storylet

- Lines run top to bottom. Prose prints, tags attach, logic changes state, rules run.
- **Turning** (`->`) sets the page and ends the storylet at once, including from inside a rule
  it called, at any depth: the rest of the storylet and of those rules is skipped. This is the
  only early exit, and it always lands in the reading pass. A guard, a prompt or a rule called
  inside `{}` may not turn (run-time error). `-> END` ends the story at once.
- **Asked choices.** A run of choices inside a body (a choice's lines, an `~ if` branch, a
  variation branch) is offered right there by the rules of steps 2 and 3, and the pick counts
  as a turn. No reading pass runs in between. The picked choice's lines run, then the body
  goes on after the run. A run with nothing to offer is skipped. Asked choices are named under
  their storylet (`#clerk.ticket.no`), up to 8 deep.
- **`since`.** `since #x` is the turn number now minus the turn `x` last played; −1 if never.
  For a page, it counts from the last arrival, not from the last reading, so it measures how
  long the reader has been on that page. It is 0 during the turn in which `x` played or the
  page was arrived at.

### Order

There are no priorities. Readings and choices follow the order of the file: within a page,
the order written; across standing scenes, the order the scenes appear. A file that mixes pages
and standing scenes reads them in file order too.

### Rules

- `~ rule name(params)` … `---` declares a rule. `~ return expr` gives a value.
- A rule that prints (has `|` or `^` lines) is a **printing rule**. Called on a `~` line, it
  prints its lines. Called inside `{...}`, its printed words run together into the current line
  (more than one printed line run together with spaces). A printing rule may not return a
  value, and a value rule may not print.
- `ref name` in the parameter list passes a variable by reference; the call site writes the
  variable plainly (`~ lower(offer, 2)`), and the compiler checks that it is a variable.
- `~ host rule name(params)` … `---`: the host may bind it by path; otherwise the body runs as
  the fallback.
- Recursion is allowed up to the call depth limit.

### Values

As storylets.md §6: `int`, `float`, `bool`, `string`, `set` of list items, plus **page** (from
`-> #p`, compared with `==`, turned to with `-> v`). A variable keeps the type of its starting
value. Guards are `bool`; there is no truthiness (`#x > 0`, `s != []`). `List()` is every item
of `List`, and `List(n)` is the item with value `n`, or `[]`. `not` binds looser than
comparisons.

### Output

As storylets.md §9, with ink's whitespace cleanup: lines are trimmed, runs of spaces print as
one, a line that prints empty is dropped. Glue joins the next text printed before the next
choice pass; glue still pending when choices are offered is dropped, so a glued line whose
follow-up prints empty just ends. A `^` tag belongs to the text line directly above it
(prose, or a choice's words, possibly with other `^` lines between); if there is none directly
above, to the next line printed; the `^` lines before anything else in the file are the
story's tags.

### Host interface

C's sketch (storylets.md §10) holds, with one firm position: the unit of `continue` is the
reading pass, and the host sees the same three steps the writer does.

- **Drive:** `start`; `next_line()` (text, tags, glue) until the pass is done; `choices()` with
  their tags; `pick(i)`; `state()` is reading, choosing, ended or ran out.
- **Page:** `page()` returns the current page's path (`"customer"`), and `turn(path, args)` turns
  it, as a debug or save-editing tool.
- **State by path:** read and write `var`s (`customer.who`), read counts (`pier.gulls`).
- **Host rules** bound by path; unbound ones run their fallback.
- **Save/load** exactly the state above.

### Limits

All fixed now (TigerStyle). Exceeding one is a compile-time error where it can be seen in the
source and a run-time error otherwise.

| Limit | Value |
|---|---|
| Scene readings per reading pass | 64 |
| Choices offered at once | 32 |
| Asked-choice nesting | 8 |
| `{...}` nesting inside text | 4 |
| Rule call depth | 64 |
| Block nesting in the parser (explicit stack) | 32 |
| Items per list | 64 |
| Parameters per rule or page | 8 |
| Source line length | 1024 bytes |
| Printed line length | 4096 bytes |
| String value length | 1024 bytes |
| Tags per line | 16 |
| Scenes per story | 4096 |
| Storylets (readings and choices) per story | 65536 |
| Variables per story | 4096 |
| Variation sites per story | 4096 |

## Addressed shortcomings

| Key | How F handles it |
|---|---|
| `linear_boilerplate` | **Solved.** The current page is built-in state. A scene without `~ whenever` is a page, `-> #clerk` turns to it, and the story starts on the first page. 01 has no enum, no guards and no assignments for flow; each ink divert is one `->` line. |
| `thinking_in_turns` | **Mostly solved.** Writers think in pages: the page is read when you arrive and again while you stay; `...` splits "on arrival" from "every time"; `~ once` is "the first time only". 02's `arrived` flag is the arrival part. What stays: a loop-back that skips a page's opening still needs `~ once` or `...` (01's harbour), and standing scenes (03) are turn-based. |
| `echoed_choice_text` | **Solved.** `? say \| 'Is it always this empty?'` prints the words when picked; a final `\` on a `say` prompt glues them to the next line (`'No.' I didn't explain.`). ink's mixed `[...]` text, where menu and printed line differ, is still written as menu words plus a story line, which is the honest case. |
| `scene_parameters` | **Solved.** `# customer(who, budget, then)` takes parameters; `-> #customer("Pip", 4, -> #after_customer)` sets them on arrival, and the page's `var`s start over on each arrival, as ink's temps did. They read as `customer.who` from elsewhere. |
| `early_exit` | **Solved.** A turn ends the playing storylet, also from inside a rule at any depth. 02's `check_stock` turns to `#sold_out` and the choice that called it stops, exactly ink's `->-> sold_out`; no value rule or caller branch. |
| `global_order` | **Partly solved, partly stays.** Priorities are gone: order is file order, the order a reader reads the manuscript. On a page the order is local, which covers linear stories. Standing scenes are still ordered across the file, and 03 is laid out for ink's order (people and exits before rooms, the company line after). |
| `inline_variation` | **Solved.** Branches are prose, not strings: `{shuffle: lamps swinging \| horn sighing \| ropes creaking}`, `{if #harbour > 1: the same \| a}`, `rang{if day > 1: again}`. Branches may hold `{...}`. The cost is one more special character inside braces (`\|`). |
| `types_and_universes` | **Partly solved.** A list's universe is written by name, `Room()`, and `Room(n)` is ink's cast, so `all(here)` is gone. Values stay dynamically typed (each variable keeps its starting type), as goals.md records. |
| `reserved_words` | **Mostly solved.** C's `deck`, `end`, `seen`, `beat`, `choice`, `ask`, `finish`, `priority`, `when` are not keywords; structure is marks. Keywords appear only after a mark, never in story text. Still reserved: `once`, `since`, `again`, `say`, `list`, `only`, as names of variables or scenes. |
| `code_feel` | **Mostly solved.** No `header:` … `end`; blocks are typographic (`#` … `===`, `?` … `---`). Logic lives on `~` lines only, so skimming the `\|` lines skips it. `ref` is written once, in the rule. `+=`, `-=` and `else` stay: they are short, and they stay on `~` lines. |
| `since_zero` | **Solved for the case that bit.** For a page, `since #page` counts from the arrival, not the last reading, so 02's patience line (`since #customer > 2`) shows after the third wait. For a choice, `since` is still 0 in the turn it was picked, which 03 relies on (`Look out to sea again`). |
| `beat_once_per_phase` | **Solved.** A page turned to again within one pass is read again; the pass is bounded by 64 readings instead of "once per beat". Standing scenes are still read once per pass, since nothing turns to them. |

**C's open items.** Host interface: F takes the position in [Runtime model](#host-interface)
(the pass is the host's unit, and the current page is readable and settable by path). Unsized
limits: all sized in [Limits](#limits).

## Feature mapping

| ink | F |
|---|---|
| Plain text | `\| text` |
| `//`, `/* */` | `//` only; a block comment becomes a run of `//` lines |
| Global tags | `^` lines at the top of the file |
| Knot, line, choice tags | `^` under the heading, the line, or the choice's words |
| Dynamic tags | `{expr}` inside `^` |
| Knots | Pages `# name` … `===` |
| Stitches | Pages of their own (`boarding.deck` is `# deck`); scenes don't nest |
| First stitch as default | The page you turn to is read from its top |
| `-> knot`, `-> knot.stitch` | `-> #page` |
| `-> label` (loop back to a gather) | No turn: staying re-reads the page (below `...` if split) |
| `-> END`, `-> DONE` | `-> END` |
| Glue `<>` | Final `\` on a line |
| `*` once-only, `+` sticky | `?`, `? again` |
| `[menu only]` | `? \| menu words` (the default) |
| Echoed choice text | `? say \| words` |
| Mixed `a[b]c` text | Menu words plus a story line |
| Conditional choice `{c}` | `~ only if c` under the choice |
| Fallback `* ->` | `?` without words |
| Same-line divert after a choice | `->` line in the choice |
| Nested weave `* *` and its gather | Choices inside a choice; the lines after them |
| Labels, read counts | `? #name`, `#scene`, `#scene.name` |
| `TURNS_SINCE(-> x)` | `since #x` |
| `TURNS()`, `CHOICE_COUNT()` | `turns()`, `choice_count()` |
| `{a\|b}`, `{&a\|b}`, `{!a\|b}`, `{~a\|b}` | `{sequence: a \| b}`, `{cycle: …}`, `{once: …}`, `{shuffle: …}` |
| Multiline alternatives | `~ sequence` / `~ cycle` / `~ once` / `~ shuffle` … `~ or` … `---` |
| `{x: a\|b}` | `{if x: a \| b}` |
| if, else-if, switch | `~ if` … `~ else if` … `~ else` … `---` |
| `VAR`, `CONST`, `temp` | `~ var`, `~ const`, `~ let` |
| Knot temps that outlive a choice | A page's `~ var`, reset on arrival |
| Knot parameters | Page parameters `# customer(who, budget, then)` |
| Divert targets as values | `-> #page` values; `-> variable` turns to one |
| `~ x++`, `~ x += n` | `~ x += 1`, `~ x += n` |
| `&& \|\| !`, `and or not` | `and`, `or`, `not` |
| String `?` | `has` |
| Functions, `ref`, recursion | `~ rule`, `ref` in the parameter list only, recursion |
| Functions that print | Printing rules, also inside `{...}` |
| Tunnels, chained tunnels | Printing rules, consecutive `~` calls |
| Tunnel override `->-> x` | `-> #x` inside the rule |
| `EXTERNAL` with fallback | `~ host rule` with a fallback body |
| Built-ins `RANDOM` … `FLOAT` | `random`, `seed_random`, `min`, `max`, `int`, `floor`, `float` |
| `LIST` | `~ list Name: a, b = 2, ...` plus a `var` holding a set |
| `LIST_ALL(L)`, `L(n)` | `L()`, `L(n)` |
| `LIST_COUNT/MIN/MAX/RANGE/RANDOM/VALUE` | `count`, `lowest`, `highest`, `range`, `random_item`, `value` |
| `LIST_INVERT(x)` | `L() - x` |
| `?`, `!?`, `has`, `hasnt`, `^` | `has`, `not … has`, `&` |
| Threads `<-` and their return points | Standing scenes (`~ whenever`), read and listed in file order |

## Grammar

EBNF: `{ x }` zero or more, `[ x ]` optional, `|` alternation. Newlines and spaces only
separate tokens. Covers every construct in the three samples.

### Tokens

```ebnf
PROSE   = "|" text .            (* a "|" with only spaces before it on its line *)
PROMPT  = "|" text .            (* a "|" after other tokens on its line *)
TAG     = "^" text .
comment = "//" { byte } .       (* skipped; "///" (exactly 3) and "//!" are errors *)
IDENT   = letter { letter | digit } | '@"' { char } '"' .
INT     = digit { digit } .
FLOAT   = digit { digit } "." digit { digit } .
STRING  = '"' { char | '\"' | "\\" } '"' .          (* closes on its line *)
marks   = "#" | "?" | "~" | "->" | "---" | "===" | "..." .   (* longest match *)
```

### Text (second scanner, inside PROSE, PROMPT and TAG)

```ebnf
text      = { byte | escape | inline } [ glue ] .
escape    = "\{" | "\}" | "\\" .
glue      = "\" .                     (* last byte; PROSE, or the PROMPT of a say choice *)
inline    = "{" ( if_words | vary_words | expr ) "}" .
if_words  = "if" expr ":" branch [ "|" branch ] .
vary_words = vary_kind ":" branch { "|" branch } .
branch    = { byte | escape | "\|" | inline } .   (* inline nests at most 4 deep *)
vary_kind = "sequence" | "cycle" | "once" | "shuffle" .
```

In inline code, `:` switches to branch words, `|` starts the next branch, `{` nests, `}`
closes; a `"` starts a string, inside which `:` and `|` are plain. So the scanner decides every
switch from the characters it has read.

### File and scenes

```ebnf
file        = { TAG } { opening } { scene | declaration } .
opening     = line | declaration .
scene       = "#" IDENT [ parameters ] [ "~" "whenever" expr ]
              { scene_part } [ "..." { scene_part } ] { choice } "===" .
parameters  = "(" [ IDENT { "," IDENT } ] ")" .
scene_part  = line | declaration .
choice      = "?" [ "#" IDENT ] [ "again" ] [ "say" ] [ PROMPT ] { TAG }
              [ "~" "only" "if" expr ] body "---" .
```

### Declarations

```ebnf
declaration = "~" ( "var" IDENT "=" expr
                  | "const" IDENT "=" expr
                  | "list" IDENT ":" list_item { "," list_item }
                  | [ "host" ] "rule" IDENT "(" [ param { "," param } ] ")" body "---" ) .
list_item   = IDENT [ "=" [ "-" ] INT ] .
param       = [ "ref" ] IDENT .
```

### Lines and bodies

```ebnf
body      = { line | choice { choice } } .     (* consecutive choices form one run, asked there *)
line      = PROSE | TAG | turn | "~" logic .
turn      = "->" ( "#" path [ arguments ] | path | "END" ) .
logic     = "let" IDENT "=" expr
          | path ( ( "=" | "+=" | "-=" ) expr | arguments )
          | "if" expr body { "~" "else" "if" expr body } [ "~" "else" body ] "---"
          | vary_kind body { "~" "or" body } "---"
          | "return" expr .
```

`scene_part` and `opening` use `line`, not `body`: a choice at a scene's own level is one of
the scene's choices, a choice inside a block is asked. Placement checks after parsing: `return`
only in rules; asked choices not in rules; `var`, `const`, `list` and `rule` at file or scene
level; `...` only in pages; no `opening` after the first scene.

### Expressions

```ebnf
expr       = and_expr { "or" and_expr } .
and_expr   = not_expr { "and" not_expr } .
not_expr   = { "not" } comparison .
comparison = sum [ ( "==" | "!=" | "<" | "<=" | ">" | ">=" | "has" ) sum ] .
sum        = product { ( "+" | "-" ) product } .
product    = unary { ( "*" | "/" | "mod" | "&" ) unary } .
unary      = { "-" } primary .
primary    = INT | FLOAT | STRING | "true" | "false" | item | set | "(" expr ")"
           | "#" path | "since" "#" path | "->" "#" path | path [ arguments ] .
path       = IDENT { "." IDENT } .
arguments  = "(" [ expr { "," expr } ] ")" .
item       = "." IDENT [ "." IDENT ] .
set        = "[" [ expr { "," expr } ] "]" .
```

## LL(k) and line independence

### Every decision

| Decision | Deciding tokens | k |
|---|---|---|
| What a line is | its first token: PROSE, TAG, `#`, `?`, `~`, `->`, `---`, `===`, `...` | 1 |
| Opening, scene or declaration at file level | `#` vs `~ var/const/list/rule/host` vs other | 2 |
| Kind of a `~` line | `~` and the keyword or IDENT after it | 2 |
| `~ else if` or `~ else` | `~` `else` `if` | **3** |
| Scene guard or first scene line | `~` `whenever` | 2 |
| Choice guard or first body line | `~` `only` | 2 |
| Choice header parts | `#`, `again`, `say`, PROMPT, or anything else (the body) | 1 |
| End of a body | `---`, `===`, `...`, `~ else`, `~ or`; at scene level also `?` | 1–2 |
| Run of asked choices goes on | `?` | 1 |
| Turn target | `#`, IDENT or `END` | 1 |
| Assignment or call | after the shared `path`: `=` `+=` `-=` vs `(` | 1 |
| Primary | `#`, `since`, `->`, `.`, `[`, `(`, literal, IDENT | 1 |
| Path or call | `(` after the path | 1 |
| Plain or qualified item | `.` IDENT, then `.` again or not | 1 |
| Inline form | after `{`: `if`, a variation word, or an expression start | 1 |
| Second inline branch | `\|` or `}` | 1 |

The only k=3 decision is `~ else if`, Zig's own bound. The parser never backtracks, sets no
modes, and reads each token once.

### goals.md, rule by rule

| Goal | F |
|---|---|
| §1.1 same start state | Every line starts in code mode |
| §1.2 no token crosses a newline | PROSE, PROMPT, TAG, comments and strings end at the end of their line; `---`, `===`, `...` are one-line tokens |
| §1.3, §1.4 | No block comments; recovery at the next newline |
| §1.5 modes from characters read | Code switches to text on `\|` and `^`, to a string on `"`. PROSE or PROMPT is decided by whether only spaces came before the `\|` on this line. The second scanner switches on `{`, `:`, `\|`, `}` and `"` |
| §1.6–§1.8 | As C: control bytes are errors in text, UTF-8, ASCII identifiers that never start with a digit |
| §1.9 whitespace | Not grammar. The one place a line's start matters is the PROSE/PROMPT split, made by the tokenizer (§1.5) |
| §2.1–§2.3 runs | Story lines are runs of PROSE tokens joined by adjacency; a run of choices is joined the same way |
| §2.4 first token decides | Every line starts with a mark, so its first token names its kind |
| §2.5 keywords | No line-start keywords; no line starts with a keyword at all. 27 keywords, reserved everywhere, `@"..."` escapes |
| §2.6 special everywhere | In code each character has one meaning (see the table under Code tokens); in text only `{ } \` |
| §2.7 inline logic | Read by the second scanner inside the token; can't cross the line end |
| §2.8 literal prose | URLs, `#`, `\|`, `[`, `]`, `->`, `<-`, `?`, `^` are literal in story text; only `{ } \` have escapes, plus `\|` inside an inline branch |
| Comments | `//` only; `///` and `//!` reserved; `////` plain |
| §3.1 explicit blocks | `#` … `===`, `?` … `---`, `~ if` … `---`, `~ shuffle` … `---`, `~ rule` … `---`, `{` … `}` |
| §3.2 indentation | Meaningless; the formatter indents bodies |
| §3.3 no implicit closing | `===` with an open choice or block is an error, not a close. No counts, no shallower marks |
| §3.4 no depth jumps | A block exists only inside its parent |
| §3.5 scope by position | Page `var`s and parameters belong to the page; choice names to their scene or choice; locals to their body |
| §3.6 separators | `~ else`, `~ or` and `...`, each at its own block's depth |
| §4.1–§4.2 | LL(3), predictive, no backtracking |
| §4.3 no parser modes | None. The PROSE/PROMPT split is the tokenizer's, from the line's own characters |
| §4.4 kinds visible | `x` value, `f()` call, `#x` count, `since #x`, `-> #x` page, `.x` item |
| §4.5–§4.6 | Each token read once; explicit parser stack, nesting limit 32 |
| §4.7 no terminator | Statements start with PROSE, TAG, `~`, `?`, `->`, `#`, `---`, `===` or `...`. None can continue an expression: `#` and `->` can start a primary but there is no juxtaposition, and `---` is one token, not three minus signs |
| §5 small | 10 line marks, 27 keywords, two block closers, one inline shape |

### Honest tensions

1. **PROSE and PROMPT are told apart by line position.** A `|` first on its line is a story
   line; after a `?` header it is the menu words. This is a tokenizer decision from characters
   already read (goals §1.5), but it is the one place where "first on the line" matters. The
   alternative, C's separate `?` PROMPT token, would push a choice's name and flags onto side
   lines.
2. **`---` closes every kind of inner block.** It is explicit, but a writer matches `---` to its
   opener by eye, as with C's `end`. The scene closer `===` is distinct, so a scene can't be
   closed by a stray `---`, and the parser reports what is still open.
3. **A run of asked choices has no closer of its own.** It is a run, joined by adjacency like
   prose lines, and each choice in it is closed; the first non-choice line ends the run. This is
   §2.2's mechanism, not an implicit close, but a reviewer may read it as one.
4. **`#` plays three roles in code**: heading, choice name, reference. All mean "a named scene
   or choice", and the position decides the role, as Zig's `.` is a field, an enum literal or
   `.{`.
5. **`#x` and `-> #x` are two forms for one name**: a count and a page value. The count is the
   common case, so it got the short form.
6. **Inside an inline branch `|` is special** (escape `\|`), while it is literal in story text
   outside braces. The branch is still within the fixed set §2.8 allows, but the set is four
   characters there, not three.
7. **A turn ends the storylet from inside a rule.** It is a bounded non-local exit, always to the
   reading pass, but it is control flow that C didn't have: a rule call can skip the rest of
   its caller.
8. **Expressions may wrap.** Newlines are not grammar, so a long `~` line may continue on a line
   that starts with an operand or operator. The formatter avoids it; the claim "every line
   starts with a mark" is then a formatter guarantee, not a grammar one.
9. **`List()` and `List(n)` parse as calls.** The kind (call) is visible; whether the callee is a
   rule or a list is resolved by name, as for any call.

## Proposed goals changes

None to §1–§5: F satisfies them as written (with the tensions above).

If F replaced C, three "Decided questions" bullets in goals.md would describe the wrong design
and need the maintainer's rewording. Proposed text, for confirmation only:

- **Sigils:** "Every line starts with a mark: `|` story line, `?` choice, `^` tag, `#` scene,
  `~` logic, `->` turn, `---` and `===` closers, `...` page split, `//` comment. Inside text
  only `{`, `}` and `\` are special, plus `|` between inline branches." (Replaces "Four
  line-token sigils …" and "Code is keyword-led, and blocks are `header:` … `end`".)
- **Namespaces:** "`#a.b` is a scene or choice (its count), `since #a.b` its age, `-> #a` a
  page value." (Replaces "`seen a.b` / `since a.b` a storylet".)
- **Which ink features to keep:** "turning the page (`-> #p`) assigns the built-in current page
  and ends the playing storylet; standing scenes replace threads; choices inside a choice
  replace the nested weave." (Refines "assigning state replaces diverts", "eligible decks
  replace threads" and "`ask` replaces the nested weave".)

## Trade-offs

**Strengths**

- **Linear stories read like ink, or better.** 01 is pages, choices and `->` lines: no enum, no
  guards, no stage assignments. The storylet model is still underneath.
- **The margin tells everything.** One mark per line, ten marks in all; a writer who reads only
  the `|` lines reads only the story, and logic is fenced into `~` lines.
- **Inline variation is prose.** `{shuffle: lamps swinging | horn sighing}` and
  `{if #harbour > 1: the same | a}`: no quotes, branches can hold `{...}`.
- **ink's hard cases get direct forms**: page parameters, said choices, early exit from a rule,
  page values, printing rules inside a line.
- **Order is the manuscript's order.** No priorities anywhere.
- **Fewer, rarer keywords**, none of them structural; `deck`, `end`, `seen` are free names.
- **Everything is sized**, and the host interface takes a position.

**Weaknesses**

- **Two kinds of scene.** Pages and standing scenes differ by one line (`~ whenever`), and 03 is
  all standing scenes, laid out in file order to reproduce ink's listing order.
- **`---` everywhere.** Every choice, block and rule ends with the same rule line; deep bodies
  need the formatter's indentation to be readable.
- **Page semantics carry rules a writer must learn**: staying re-reads the page, `...` splits it,
  page `var`s reset on arrival, `since #page` counts from the arrival.
- **A choice header mixes code and words** (`? #look again | Look out to sea`). The menu words
  are always after the bar, but long names push them right.
- **A turn inside a rule is a non-local exit**; reading a rule call no longer tells whether the
  rest of the caller runs.
- **Still dynamically typed**, and `once`, `since`, `again`, `say`, `list` are reserved.
- **Echo covers only the simple case**; ink's mixed `a[b]c` choice text is still written twice.
