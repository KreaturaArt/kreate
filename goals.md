# Goals

kreate is an ink-inspired dialogue scripting language shaped by Zig's philosophy: a small
language, line-independent lexing, and data-oriented design. This file states the design
choices every proposal for its syntax and front end must satisfy.

Change it only with the maintainer's explicit confirmation (see [AGENTS.md](AGENTS.md)).

**When in doubt, follow Zig's design choices.** The reference is Zig's tokenizer, parser and
AstGen (`lib/std/zig/tokenizer.zig`, `Parse.zig`, `AstGen.zig`) and its language reference.
Copy Zig's mechanisms, not its sigils: every sigil and construct must earn its place for a
dialogue language. Each departure from Zig is listed under [Departures from
Zig](#departures-from-zig).

[design/ink-shortcomings.md](design/ink-shortcomings.md) lists the ink features these goals
rule out, with evidence.

## 1. Line-independent modal lexing

1. Each line can be tokenized on its own, without knowing any earlier line. Every line starts
   in the same tokenizer state.
2. No token contains a newline. A token that reaches the end of its line ends there, or is
   invalid.
3. There are no block comments.
4. After an invalid token, the tokenizer resumes at the next newline.
5. Within a line the tokenizer may switch modes (for example prose, expression, string).
   Only the characters read so far on that line decide a switch, never parser state or flags.
6. Inside line tokens (comments, prose lines, strings), tabs, other control bytes and a `\r`
   not followed by `\n` are errors. Every byte of a line is visible and means one thing.
7. Source is UTF-8. A line ends at `\n`; `\r\n` is accepted. Source files end in `.kreate`
   or the short form `.krt`; both mean the same language. A story may also hold Ziggy data
   files (`.ziggy`, with their `.ziggy-schema`). They are data, not kreate source: Ziggy's own
   tokenizer and parser read them, and §§1–4 apply to kreate source only.
8. Identifiers are ASCII `[A-Za-z_][A-Za-z0-9_]*`, as in Zig, and can't start with a digit.
   A number is never an identifier.
9. Whitespace and newlines are not part of the grammar. They only separate tokens, and a
   newline ends a line token.

## 2. Sigil-prefixed lines

1. A construct that spans lines is a run of one-line tokens. Each line carries its own
   prefix, like Zig's `\\` multiline strings.
2. The parser joins consecutive tokens of the same kind, by token adjacency as Zig does: a
   blank line or a comment between two lines of the run does not end it.
3. Prose lines are such prefixed line tokens.
4. A line's first token decides its kind. No line kind is found by trying parses.
5. There are no line-start keywords, that is, no word that is a keyword only at the start of
   a line (ink's `VAR`, `INCLUDE`). Keywords are reserved everywhere, and `@"name"` escapes
   a keyword or any other string for use as a name. A code line may start with a keyword:
   prose always carries its sigil, so the two can't collide. A word written right after a `.`
   is part of that name's token, so it is never a keyword. Built-ins start with `@`, as in Zig
   (`@max(a, b)`, an `@shuffle:` row, `{@plural(n): one / other}`), so they reserve no names.
6. Every special character is special everywhere: no character is prose in one context and
   syntax in another. The one exception is `/` between the text choices of inline logic: it is
   literal everywhere else in prose, and `\/` escapes it.
7. Inline logic in prose (`{ ... }`) is read the way Zig decodes string escapes. The
   tokenizer only finds where the prose token starts and ends, and a second scanner then reads
   the token's own bytes. A `{ ... }` can't cross the end of its line.
8. Inside prose only a small fixed set of characters is special, at least the one that opens
   inline logic, and each has an escape. Prose must be able to say anything else literally,
   including URLs (`//`), `#`, `|`, `[`, `]`, `->` and `<-`.

### Comments

1. `//` is the only comment. It runs to the end of the line, and the tokenizer skips it, so
   the parser never sees it.
2. `///` (exactly three slashes) starts a note for translators and voice actors, attached to
   the line or header above it. `//!` is reserved: a tokenizer error, not a comment, so giving
   it a meaning later can't change existing scripts.
3. `////` and longer runs of slashes are plain comments, as in Zig.
4. File metadata (title, author) uses tags, which the runtime can read, not `//!`.

## 3. Explicit block nesting (no off-side rule)

1. Every block opens and closes with an explicit token.
2. Indentation means nothing to the parser. The formatter owns layout, as `zig fmt` does.
3. Nothing closes a block implicitly:
   - not a later header (ink's knots end at the next knot);
   - not a marker count (ink's `* *` weave depth);
   - not a shallower marker (ink's gathers close every deeper level).
4. Nesting depth can't jump: a nested block exists only inside its parent block.
5. Where a declaration is written decides its scope. A declaration inside a block isn't
   global.
6. A separator inside one block is allowed, such as `else` between the branches of a
   conditional. It sits at the block's own depth, like Zig's `else`, and the block still
   closes with its own token. A separator is not a shallower marker and closes nothing
   outside its block. Option headers inside a cue (`do`, `say`) and `with` lines are
   separators like `else`. A row group (`if c: row`, `also: row`, `else: row`, or a variation
   such as `@shuffle: row`) is not a block: each row in it follows a keyword or built-in of
   its own, so it needs no closer.

## 4. Predictive parsing: LL(k), k ≤ 3, backtrack-free, context-free

1. The grammar is context-free and LL(k) with k ≤ 3 tokens, Zig's bound (`blk: {` and
   `label: inline for` need 3 tokens).
2. The parser decides each choice from the next k tokens and never backtracks. Once it has
   chosen, it either parses that construct or reports an error.
3. The parser sets no modes or flags that change how later input is read.
4. Parsing never depends on declarations. The kind of every reference is visible in the
   syntax:
   - a divert, a call and a variable read look different;
   - a list item and a variable look different;
   - a number and a name look different.
5. The parser reads each token once, so each diagnostic is reported once.
6. Implementation follows [TIGER_STYLE.md](TIGER_STYLE.md): no recursion. Where Zig uses
   recursive descent, kreate's parser uses an explicit stack with a fixed nesting limit, as
   inkz does. The grammar class is Zig's; the implementation is TigerStyle's.
7. Statements need no terminator, unlike Zig's `;`, as long as no statement starts with a
   token that can continue an expression. Then the next token always tells where a statement
   ends. Every new statement form must keep this property, or the language needs a
   terminator.

## 5. Small language, data-oriented implementation

1. The language stays small. A feature is added only when a dialogue use case needs it, and
   then with the fewest new sigils and keywords.
2. The front end is data-oriented, as in Zig and inkz: tokens and nodes are
   struct-of-arrays, references between them are `u32` indices, and every size has a limit.
3. Candidate designs are judged by rewriting the four samples in [design/](design/). The
   first three cover about 85% of ink's features:
   [01_last_ferry.ink](design/01_last_ferry.ink),
   [02_market_days.ink](design/02_market_days.ink) and
   [03_lighthouse_night.ink](design/03_lighthouse_night.ink). The fourth,
   [04_lantern_fair.ink](design/04_lantern_fair.ink), is a game-driven level: runs started by
   game events, several characters, barks, and the weak spots found in review.

## 6. Data in Ziggy

1. A `.ziggy` file joins the folder it is in, as a `.krt` file does; a single-file story's data
   files stand beside it and join its scope. No line names a data file. Its document is a
   read-only value named after the file's stem, as a subfolder is named after its folder:
   `cards.ziggy` is `cards`, read as `cards.moth.power`. The tool files of spec §3.7 and the
   files under `l10n/` and `tests/` are not data files.
2. A schema's unions marked `/// kreate: enum` are story enums, and so is a map field marked
   `/// kreate: enum Name`, whose document keys are the items of `Name`. Their items share the
   story-wide item namespace (`.moth`).
3. Reading Ziggy data changes nothing, so it is allowed in conditions and trial runs.
4. The host may replace a document between steps, checked against its schema. A replacement
   is configuration, not story state: saves don't hold it, and the host supplies it again
   after a load.

## Departures from Zig

| Zig | kreate | Why |
|---|---|---|
| `\\` line content is raw | Prose lines contain inline logic, read by a second scanner within the line token | Dialogue needs `{expr}` in text |
| `//`, `///`, `//!` comments | `//` comments; `///` notes for translators and voice actors, attached to the line above; `//!` reserved as an error | Notes travel with their line into the translation catalog; tags carry file metadata |
| Recursive-descent parser | Explicit stack with a nesting limit | TigerStyle: no recursion, a limit on everything |
| `!` binds tighter than comparisons | `not` binds looser than comparisons: `not x == y` is `not (x == y)` | Reads as English in guards, as in Python |
| Static types | Dynamically typed values; each variable keeps the type of its initial value; a parameter may name its type: an enum (`kind: .CardKind`), or `int`, `float`, `bool` or `text` (`amount: int`), and an `int` its range (`amount: int(1, 999)`) | ink's model; a parameter's type is the only one a script declares, so a wrong argument is a link error at the call, and a Zig host gets a typed function; an operator, a condition or an effect that can't take a value whose type the linker can tell is a link error too, and what it can't tell is left to the run |
| No implicit conversions | `+` converts the other side to text when one side is a string | Building text from numbers and items is the common case in dialogue |
| `.` and the name after it are two tokens | `.name` is one token, never a keyword | Items carry most of a story's nouns |
| A file is a struct, reached with `@import` | A folder is a namespace; nothing is imported. A `.ziggy` file is a value named after its file | Writers split and move `.krt` files freely; no line names a file. Data is named by where it lives, as a folder is |
| `fn` for every function | `function` gives back a value and changes nothing; `routine` prints, changes state or moves | The declaration shows what is safe inside a condition, and a text line means one thing: a function's value or a routine's output |
| Built-ins in camelCase (`@intCast`) | Built-ins in snake_case (`@picks_since`, `@random_item`) | One naming style for everything a writer types, as TigerStyle names functions |

## Decided questions

The open questions were answered on 2026-11-28 in two rounds of [syntax
explorations](design/explorations/README.md): round one chose storylets (direction C), round
two refined them for writers and chose cards (direction E). Rounds three to eight
(2026-11-29 to 2026-12-06) turned cards into a screenplay form, added characters, game events
and barks, reviewed the result and settled the final design. The reference design is
[design/spec.md](design/spec.md).

- **Namespaces.** One tree of declarations, scoped by where they are written and addressed by
  dotted paths (`market.wren`, `pier.gulls`). A story is a folder, or a single file; each
  subfolder is a namespace (`market.square`) and each `.ziggy` file a value named after it
  (`cards`), and no line names another file. Globals
  (variables, functions, routines, areas, characters, props, data files) share the scope of
  the folder they are written in; an area's variables, cues and named options share the
  area's, and a character's variables and side cues share the character's. Each kind of
  reference has its own form: `a.b` is a value, `f(...)` a call, `@f(...)` a built-in, `go a`
  an area, `with p` a side cue, `on e(k): a or b` the areas that answer an event, `mara:`
  before a text line its speaker, `.x` an item and `.Enum` every item of an enum. A cue,
  option or area name read as a value is `true` once it has played, been picked or been
  visited; `@times(x)`, `@this_visit(x)` and `@picks_since(x)` count it. Enums and items have
  their own namespace, and item names are unique in the whole story, so a cue `kitchen` and
  an item `.kitchen` never collide. See
  [spec.md §3](design/spec.md#3-stories-files-scopes-and-names).
- **Sigils.**
  - Four line-token sigils, one per kind of text: `|` text, `?` option title, `#` tag, `//`
    comment; `///` marks a note for translators and voice actors.
  - Code is keyword-led. Areas, cues, characters, functions, routines and `ask` open with a
    keyword line and close with `end` plus that keyword (`end cue`, `end ask`). Inside a
    cue, conditionals and variations are row groups, not blocks (`if c: row`, `also: row`,
    `else: row`, `@shuffle: row`).
  - Inside line tokens only `{`, `}` and `\` are special, plus `/` between the text choices
    of an inline form (`{@shuffle: a / b}`). A final `\` on a text line is glue.
  - See [spec.md §2](design/spec.md#2-lexical-structure).
- **Which ink features to keep.** Every capability the design samples use, but none of ink's
  flow constructs. A story is variables plus areas, each holding its cues in order; the first
  cue that still has something to show plays. A cue's text and each option show once per visit
  to their area; `once` makes either once in the story, `again` every time. A run ends when
  nothing is left to show, and `finish` cuts it short. These replace ink's flow:
  - the order of an area's cues replaces diverts within a scene;
  - `go` (a change of area, which is state) replaces diverts between knots, and area
    variables replace knot parameters;
  - `ask … end ask` replaces the nested weave: its options are asked where it is written, and
    play goes on after `end ask`, as at ink's gather;
  - `side` cues and `with` replace threads;
  - routines replace tunnels, and a move inside one ends its caller;
  - functions replace ink functions that return values;
  - events the game sends, answered by `on` lines, replace the host choosing a knot, and
    barks play while a conversation waits, where ink needs a second flow.

  `ref` parameters and divert-target values are dropped. See
  [spec.md §1](design/spec.md#1-core-idea) and [§17](design/spec.md#17-from-ink).
