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
   or the short form `.krt`; both mean the same language.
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
   prose always carries its sigil, so the two can't collide.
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
2. `///` (exactly three slashes) and `//!` are reserved. They are tokenizer errors, not
   comments, so giving them a meaning later can't change existing scripts. A possible later
   use of `///` is notes for translators and voice actors attached to a line.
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
   outside its block. Option headers inside a card (`do`, `say`) are separators like `else`.
   A one-row group (`if c: row`, `else: row`) is not a block: each branch holds one row, so it
   needs no closer.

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
3. Candidate designs are judged by rewriting the three samples in [design/](design/), which
   cover about 85% of ink's features:
   [01_last_ferry.ink](design/01_last_ferry.ink),
   [02_market_days.ink](design/02_market_days.ink) and
   [03_lighthouse_night.ink](design/03_lighthouse_night.ink).

## Departures from Zig

| Zig | kreate | Why |
|---|---|---|
| `\\` line content is raw | Prose lines contain inline logic, read by a second scanner within the line token | Dialogue needs `{expr}` in text |
| `//`, `///`, `//!` comments | `//` only; `///` and `//!` reserved as errors | No tooling reads doc comments yet; tags carry file metadata |
| Recursive-descent parser | Explicit stack with a nesting limit | TigerStyle: no recursion, a limit on everything |
| `!` binds tighter than comparisons | `not` binds looser than comparisons: `not x == y` is `not (x == y)` | Reads as English in guards, as in Python |
| Static types | Dynamically typed values; each variable keeps the type of its initial value | ink's model; scripts declare no types |
| No implicit conversions | `+` converts the other side to text when one side is a string | Building text from numbers and items is the common case in dialogue |

## Decided questions

The open questions were answered on 2026-11-28 in two rounds of [syntax
explorations](design/explorations/README.md): round one chose storylets (direction C), round
two refined them for writers and chose cards (direction E). The reference design is
[design/cards.md](design/cards.md).

- **Namespaces.** One tree of declarations, scoped by where they are written and addressed by
  dotted paths (`customer.who`, `pier.gulls`). Globals (qualities, fixed values, formulas,
  routines, areas) share the file's scope; an area's qualities, cards and named options share
  the area's. Each kind of reference has its own form: `a.b` is a value, `f(...)` a call,
  `go a` an area, `then c` a card, `.x` an item and `.Kind` every item of a kind. A card or
  option name read as a value is its play count, and `x.ago` the picks since it last played.
  Kinds and items have their own namespace, so a card `kitchen` and an item `.kitchen` never
  collide. See [cards.md §3](design/cards.md#3-files-scopes-and-names).
- **Sigils.**
  - Four line-token sigils, one per kind of text: `|` text, `?` option title, `#` tag, `//`
    comment.
  - Code is keyword-led. Areas, cards, formulas and routines open with a keyword line and
    close with `end` plus that keyword (`end card`). Inside a card, conditionals and
    variations are one-row groups (`if c: row`, `else: row`), not blocks.
  - Inside line tokens only `{`, `}` and `\` are special, plus `/` between the text choices
    of an inline form (`{shuffle: a / b}`). A final `\` on a text line is glue.
  - See [cards.md §2](design/cards.md#2-lexical-structure).
- **Which ink features to keep.** Every capability the design samples use, but none of ink's
  flow constructs. A story is qualities plus areas, each a pile of cards drawn from the top; a
  card plays once unless it says `again`. These replace ink's flow:
  - the pile order replaces diverts within a scene;
  - `go` (a change of area, which is state) replaces diverts between knots, and area
    qualities replace knot parameters;
  - `then` to a `followup` card replaces the nested weave;
  - `side` cards replace threads;
  - routines replace tunnels, and a move inside one ends its caller;
  - formulas replace functions that return values.

  `ref` parameters and divert-target values are dropped. See
  [cards.md §1](design/cards.md#1-core-idea) and [§16](design/cards.md#16-from-ink).
