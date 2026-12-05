# Round 3: declaration or effect (cards.md §15.1)

Scope: the shortcoming "Same line, two meanings" of [cards.md](../../../cards.md#151-same-line-two-meanings),
measured against [goals.md](../../../../goals.md) and the e-cards samples. Example files in this
directory:

- [options/](options/): one excerpt of 02 and 03 per option, `a_status_quo.krt` …
  `f_start_rows.krt`;
- [02_market_days.krt](02_market_days.krt), [03_lighthouse_night.krt](03_lighthouse_night.krt):
  the two samples that have qualities, rewritten in the recommended option. 01 declares no
  qualities and doesn't change.

## 1. Problem

One form, `name = expr`, means four things in cards.md:

| Where | Example (02) | Means |
|---|---|---|
| File scope | `coins = START_COINS` | declare a global quality, with its starting value |
| Area header | `area customer(who = "", budget = 0, …)` | declare an area quality, with its starting value |
| `go` settings | `go customer(who = "Pip", budget = 4)` | set an area quality after the reset |
| A row in a body | `if offer >= 8: best_buyer = who` | an effect: set a quality now |

Three neighbouring forms add more `=`: `fixed DAYS = 3` (a value that never changes),
`formula profit = coins - START_COINS` ("is always worked out as"), and
`kind Tide: low = 1` (an item's number).

The parser has no trouble: each meaning sits at a different place in the grammar, so goals §4
holds. The reader does:

1. **Reading.** A line on its own doesn't say whether it is the start of the story or
   something that happens later. A writer scrolling a 280-line file has to know whether they
   are above the first `area`, in an area header, or inside a card. Indentation helps only
   because the formatter puts top-level lines at column 0 and rows deeper; goals §3.2 says
   indentation means nothing.
2. **Finding.** "Where does `coins` come from?" has no search term that hits only the
   declaration. `coins =` finds the declaration and every effect that sets it; `who` is
   declared inside a parenthesis in an area header. Every other name in kreate is declared by
   a keyword and its name (`card booth`, `area pier`, `formula profit`, `routine weigh`,
   `fixed DAYS`, `kind Room`), so the commonest declaration is the one that breaks the
   pattern.
3. **Zig.** Zig marks every declaration with a keyword (`var`, `const`, `fn`), and a bare
   `x = 1;` is always an assignment, a syntax error at container level. goals asks to follow
   Zig's mechanisms when in doubt; kreate already does so for `fixed`, `formula`, `routine`,
   `kind`, `area` and `card`, and departs from it for qualities only. ink marks both sides:
   `VAR coins = 20` and `~ coins = 20`. kreate marks neither.

Misplacement is mostly caught already, which matters for weighing the options: an effect line
copied to the top of the file either fails to resolve (`best_buyer = who`: no `who`), is a
syntax error (`coins + 5`) or is a duplicate (`coins = 0` when `coins` exists); an effect on an
undeclared name inside a card is an unresolved name. The one silent case is a typo at the top
(`coin = 0` declares a second, unused quality). So the cost is in reading and finding, not
in wrong programs.

### 1.1 The effect forms next to it

`coins + offer`, `stock - 1` and `best_buyer = who` are the effect rows (§5.2).

- **They read well as a ledger.** Failbetter's games, where "quality" comes from, print
  changes exactly so: "Coins +5", "Wounds -1". A writer reads `stock - 1` as "one less stock"
  without knowing what an assignment is. Keep them.
- **`=` against `==`.** Both confusions are compile errors at the line they are on, and
  each can name the fix: `needs day = 1` stops at `=` (a row can't start with `=`), and a row
  `coins == 20` stops at `==` (a change takes `=`, `+`, `-` or `(` after its path).
- **A real trap: `-` with more than one term.** §12.5 reads `change = path ( "=" | "+" | "-" )
  expr`, so the right side is a whole expression. `stock - price - 1` therefore means
  `stock = stock - (price - 1)`, one *more* than a writer reading left to right expects, and
  `coins - offer + tip` means `coins - (offer + tip)`. `+` happens to come out right
  (`a + (b - c) = a + b - c`), `-` doesn't. No sample hits it; every effect in the samples has
  one term (`offer`, `1`, `0.25`, `.oil_can`, `range(…)`).
- **Comparisons slip in.** `coins + offer > 3` parses today as `coins + (offer > 3)` and only
  fails at run time, as a type error.

Both are fixed by letting `+` and `-` take one term, a product (§12.6): see §5.

## 2. Options

Each option is shown on 02's top, its customer area and the sell option, and on 03's
qualities and exits; the full excerpts are in [options/](options/).

### A. Status quo: position decides

**Idea.** Keep `name = expr` for declarations and effects. Make the position easier to see
with the formatter, the editor and the writer's guide.

```
day = 1
coins = START_COINS
area customer(who = "", budget = 0, spice = PEPPER, offer = price_of(PEPPER))
…
        coins + offer
        if offer >= 8: best_buyer = who
```

**Semantics.** Unchanged (cards.md §4.1, §4.5, §5.2).

**Goals fit.** Lexing, sigils and nesting unchanged. LL: a top-level IDENT is a quality (k=1);
in a body, an IDENT row is a change, decided after the shared path by `=` `+` `-` or `(`
(k=1). §4.7: top-level lines start with IDENT or a keyword, an expression never continues
with either.

**Writer view.** "The lines at the top of the file are where things start; the same line in a
card changes them." Learnable, and the guide says it today. Finding a declaration means
searching `coins =` and picking the unindented hit, or the area header.

**Pros.** No change, no keyword. Short lines. The compiler already catches nearly every
misplacement.

**Cons.** The shortcoming stays: a line doesn't say what it is. The commonest declaration is
the only one without a keyword. Search finds every effect along with the declaration. The
area header repeats the problem against `go` settings.

### B. A declaration keyword (Zig's `var`)

**Idea.** Every quality is declared by a keyword line, as every other name already is. A line
that starts with a name is then always an effect or a use, and only bodies (cards, options,
routines) hold those. An area's qualities become `quality` lines at the top of the area,
replacing the parenthesised header.

```
fixed START_COINS = 20
quality day = 1
quality coins = START_COINS

area customer
    quality who = ""
    quality budget = 0
    quality offer = price_of(PEPPER)

card talk again
    do again ? Sell the {spice_name(spice)} for {offer}
        coins + offer
        if offer >= 8: best_buyer = who
```

03: `quality here = .kitchen`, `quality lamp = .dark`, and in the exits card the effect
`here = room_above` is unchanged.

**Semantics.** As today. `quality NAME = expr` at file scope declares a global; at the top of
an area, before its first card, it declares an area quality, reset on every visit (§8.4).
`go customer(who = "Pip")` keeps its settings, which now have only one meaning (set). A
`quality` line inside a card, option, formula or routine is a syntax error, since no row
starts with `quality`.

**Goals fit.**

- Lexing and sigils unchanged; one more keyword, reserved everywhere (goals §2.5): 31 → 32.
- Nesting: an area's qualities are written inside the area block, so its scope follows its
  position (goals §3.5) as before.
- LL: top-level declaration decided by its first token, all keywords now: `quality` `fixed`
  `kind` `formula` `host` `routine` `area` (k=1). Area body: `quality`, `card` or `end` (k=1).
  The area header loses its `(` decision. Largest k stays 2.
- §4.7: a declaration ends at the next top-level keyword or, in an area, at `quality`, `card`
  or `end`; no expression continues with any of them. No top-level or area-level line starts
  with IDENT any more, so a stray effect outside a body is a syntax error with a precise
  message.

**Writer view.** "A `quality` line writes something down for the story to remember, with how
it starts. Any other line that starts with a name changes it." To find where `coins` comes
from, search `quality coins`; every declaration in kreate is then *keyword name*: `quality
coins`, `fixed DAYS`, `card booth`, `area pier`, `formula profit`, `routine weigh`,
`kind Room`. ink writers map `VAR` to `quality` one for one.

The keyword word matters for writers:

| Word | For | Against |
|---|---|---|
| `quality` | The concept's name in cards.md, the host API and every diagnostic; a noun like `area`, `card`, `kind`, `formula`, `routine` | Unusual everyday sense; long (8 bytes) |
| `keep` | Plain English ("keep coins = 20") | A verb among nouns; a second name for the concept |
| `var` | Zig and most languages | Programmer jargon, the feel E set out to avoid |
| `start` | Says "starting value" | Reads as an action: "start coins" |
| infix `coins starts at 20` | A sentence | Two keywords (`starts`, `at`), k=2, odd for sets (`known starts at []`) |

**Pros.** The line says what it is, wherever it stands. One search term finds the declaration.
Follows Zig and ink, and finishes E's own rule that code is keyword-led. The area header no
longer mirrors `go` settings. Clean errors for top-level effects and a useful hint for the
missing keyword. Mechanical migration: 9 lines in 02, 10 in 03, none in 01, plus 02's area
header.

**Cons.** One keyword. 8 more bytes on about 20 lines per story. The area header no longer
shows its qualities on one line next to its name, the way a `go` line passes them (the ink
knot-parameter look). "Every card is also a quality" in cards.md §1 must be reworded, since a
card never has a `quality` line.

### C. Effect verbs: mark the effect instead

**Idea.** Leave declarations bare and give effects verbs, so `=` is never an effect:
`set x to v`, `add v to x`, `take v from x`.

```
coins = START_COINS
…
        add offer to coins
        take 1 from stock
        if offer >= 8: set best_buyer to who
…
        take .oil_can from kitchen_holds
        add .oil_can to carrying
```

**Semantics.** As §5.2, reworded. The `-` trap disappears: the amount sits between the verb and
`from`.

**Goals fit.** Five keywords (`set` `add` `take` `to` `from`). LL: row kind decided by the verb
(k=1); the amount is an expression that ends at `to` or `from`, which no expression continues
with, so §4.7 holds. A variant marks effects with ink's `~` sigil instead; it saves the
keywords but adds a sigil that means nothing to a writer, which goals' "every sigil must earn
its place" counts against.

**Writer view.** Reads as English, the best of all options on a single line.

**Pros.** Effects are unmistakable. No precedence trap. No `=` against `==` confusion in cards.

**Cons.** Five keywords, the most of any option (goals §5.1). The target moves: last for
`add` and `take`, first for `set`. `add 1 to lamp` to step `.dark` to `.lit` reads oddly.
`go customer(who = "Pip")` still sets with `=`. It leaves the declaration side unmarked, so
finding a declaration is no easier than today. It drifts towards round 2's direction D, which
lost to E, and makes cards longer (`take 1 from stock` against `stock - 1`) where E kept them
terse.

### D. Starting values with `:`, like a character sheet (bold, no keyword)

**Idea.** A starting value is written `name: value`, as on a character sheet or a form;
`name = value` always changes something.

```
fixed DAYS: 3
day: 1
coins: START_COINS
area customer(who: "", budget: 0, spice: PEPPER, offer: price_of(PEPPER))
…
        coins + offer
        if offer >= 8: best_buyer = who
…
go customer(who = "Pip", budget = 4)
```

**Semantics.** As today. `kind Tide: low = 1` keeps `=` (items aren't qualities), and so does
`formula`.

**Goals fit.** No new keyword or token. LL: a top-level IDENT is a quality (k=1); `:` after
it is required, and IDENT `=` at the top is an error with a hint (k=2, diagnostics only).
Area header: IDENT `:`. In a body, IDENT `:` is an error. §4.7: `:` doesn't continue an
expression.

**Writer view.** "Coins: 20" is familiar from forms and stat blocks, and the area header now
looks different from the `go` line that fills it.

**Pros.** Zero keywords, zero new tokens. Distinct for parser and reader. Search `coins:`.

**Cons.** `:` gets a fifth meaning beside `if c:`, `else:`, `stopping:`, `kind X:` and the
inline `{if c: …}`. The two forms differ by one character, the same size of difference as
`=` against `==`, which the effect side already has. Declarations stay keyword-less, unlike
every other declaration and unlike Zig. `fixed DAYS: 3` against `formula profit = …` puts
two forms side by side for "a name for a value".

### E. A sheet block (structural)

**Idea.** Starting values live in a labelled block, `sheet` … `end sheet`, at file scope and at
the top of an area. Inside it, `name = expr` declares.

```
sheet
    day = 1
    coins = START_COINS
end sheet

area customer
    sheet
        who = ""
        budget = 0
    end sheet
```

**Semantics.** As B, grouped.

**Goals fit.** One keyword (`sheet`). Explicit nesting (§3.1): the block opens and closes. LL:
`sheet` at the top or in an area (k=1); inside, IDENT (k=1); closer `end sheet`. §4.7 holds.

**Writer view.** A visible "this is what the story remembers" section, which an editor can show
as a table.

**Pros.** Declarations are grouped and labelled. Only one keyword.

**Cons.** The line itself is still the same as an effect: inside a 12-line sheet the reader
still has to know where they are, only now the context is a block opener instead of the file
top, which narrows the problem without removing it. Two extra lines per scope, and a nested
block in every area that has qualities. Search for `coins =` still finds every effect.

### F. The tops are start-up rows (reframing, no new syntax)

**Idea.** Make the line mean the same everywhere: "set". The top of the file is a list of rows
that run once at start; the top of an area is a list of rows that run on every visit. A
quality exists because a top sets it.

```
day = 1
coins = START_COINS
seed_random(42)

area customer
    who = ""
    budget = 0
    offer = price_of(PEPPER)

card greet arrival
```

**Semantics.** The declaration is implied by the first `=` at a top. Only `name = expr` and
uses are allowed there; `coins + 5` at a top would read as an effect but has nothing to add to.

**Goals fit.** No new keyword. LL: at a top, IDENT then a path, then `=` or `(` (k=1 after the
path, as a change). Area body: IDENT, `card` or `end` (k=1). §4.7 as today.

**Writer view.** "The top of the file is what happens before the story starts. The top of a
place is what happens each time you arrive." Elegant, and it explains the reset of area
qualities.

**Pros.** No syntax added. One meaning per line. Explains area resets.

**Cons.** It hides declarations rather than showing them: still no search term for them,
still unlike Zig and every other kreate declaration. It invites a writer to reset a global at
an area top (`customers_today = 0` in `morning`), which must be an error (a new area quality
would shadow the global), and the error contradicts the explanation that taught it. `coins + 5`
at a top must be an error though it "is an effect". Declaration and effect are now one form by
definition, which is the confusion this shortcoming names.

## 3. Interactions

- **Effects.** Every option except C keeps `x = v`, `x + v`, `x - v`. With B they gain a clean
  rule: a line starting with a name is always a change or a use. The `-` trap and the
  comparison slip (§1.1) exist in every option but C, and §5 fixes both.
- **Area qualities.** In A and D the header carries them; in B, E and F they are lines at the
  area top, which reads like the file top and keeps `go` settings as the only `name = expr`
  inside parentheses. B's area lines are indented under the header by the formatter, the way a
  card's `needs` lines are, so they visibly belong to the area. The `go` check "a setting that
  doesn't name a quality of the target area" is unchanged.
- **Fixed values.** B puts `quality day = 1` beside `fixed DAYS = 3`: two keyword lines that
  differ in the one way that matters, changeable or not. D would turn `fixed` into
  `fixed DAYS: 3`. Nothing else changes.
- **Formulas.** `formula profit = coins - START_COINS` is a third `=` ("worked out as"), and a
  formula without inputs is read like a quality (`profit`), so at a use site the two look the
  same (a §15.2 cousin). Under B both are found the same way, `quality coins` and
  `formula profit`.
- **Kinds.** 03 notes that `kind Lamp` and the quality `lamp` are two names. Under B the
  quality line says so itself: `quality lamp = .dark`.
- **Counts.** Card and option names are read as values but never declared with `quality`.
  cards.md §1 calls every card "also a quality"; under B that wording should become "counts
  itself", so the keyword and the concept keep one meaning.
- **Routines and formulas.** Effects in a routine are rows, as today. A `quality` line in a
  routine, formula, card or option is a syntax error under B: no row starts with `quality`.
- **Host interface and editor.** The card table (§10) can list every quality per scope with
  its starting value and source span, so an editor can show "the sheet" and jump to a
  declaration. That helps under every option, and most under A, where search can't.
- **Keywords.** B adds `quality` (32 words); C five; D none; E `sheet`; F none. `quality` is
  unlikely as a writer's own name, and `@"quality"` escapes it.
- **Diagnostics.** Under B, a top-level `coins = 20` gets: "a line at the top of the file
  starts with a keyword; to write down a starting value: `quality coins = 20`". The parser
  sees IDENT where it expects a keyword, one token of lookahead.

## 4. Recommendation

**B, with the keyword `quality`, plus three small companions:**

1. `quality NAME = expr` declares every quality, global or area. A line that starts with a
   name is always an effect or a use, and only bodies hold those.
2. An area's qualities are `quality` lines at the top of the area, before its first card,
   instead of the parenthesised header. Separable from 1; without it the header and `go` line
   keep looking the same.
3. In the effects `x + v` and `x - v`, `v` is one term (a product): `stock - price - 1` and
   `coins + offer > 3` become syntax errors with a hint, instead of a silent misreading and a
   run-time type error. No sample changes.
4. The card table lists each scope's qualities with their starting values and source spans.

Why: it is the only option that makes the line say what it is *and* gives the writer one
search term for the declaration. It is Zig's mechanism (keyword-led declarations, assignment
only in bodies) and ink's (`VAR`), it completes E's rule that code is keyword-led, it costs one
keyword and no new token, and it keeps the ledger effects that read best for writers (`coins +
offer`). C reads best line by line but costs five keywords and marks the wrong side; D is the
cheapest but leaves declarations keyword-less and overloads `:`; E narrows the problem without
removing it; F defines it away. A stays a fine fallback, since the compiler already catches
misplacement; its cost is reading and finding, which B removes for 8 bytes a line.

Uncertain: the word (`quality` against `keep`; I chose the concept's name, used everywhere in
cards.md and the host API); whether the maintainer wants to give up the one-line area header
(item 2); and whether one term is too strict for text effects like `log + "a" + b`, which then
needs parentheses or `log = log + …`.

## 5. Proposed changes to cards.md (exact)

For the maintainer to apply after confirming the recommendation. Each is old text → new text.

1. §1, first quality bullet:
   - Old: ``- A **quality** is a named value the story remembers: `coins = 20`. Every card and every named
     option is also a quality: its name, read as a value, is how often it has played.``
   - New: ``- A **quality** is a named value the story remembers, written down with its starting value:
     `quality coins = 20`. Every card and every named option also counts itself: its name, read
     as a value, is how often it has played.``
2. §2.5: "These 31 words are reserved" → "These 32 words are reserved"; in the Structure row,
   after `` `fixed` `` add `` `quality` ``, so it reads
   `` `area` `card` `end` `do` `say` `needs` `formula` `routine` `host` `fixed` `quality` `kind` ``.
3. §4.1, code block: `coins = START_COINS` → `quality coins = START_COINS`;
   `stall_name = "Wren's Spice Stall"` → `quality stall_name = "Wren's Spice Stall"`.
4. §4.1, first bullet:
   - Old: ``- `name = expr` at file scope declares a global quality with its starting value. Starting
     values are worked out in written order, at start.``
   - New: ``- `quality name = expr` declares a quality with its starting value: at file scope a global
     one, at the top of an area one of the area's (§4.5). Global starting values are worked out
     in written order, at start; an area's on every visit (§8.4).``
   - Add after the `fixed` bullet: ``- Only bodies (cards, options, routines) hold effects. A line
     at file or area scope must start with a keyword, so `coins = 20` there is an error whose
     message suggests `quality coins = 20`; a `quality` line in a body is an error too.``
5. §4.1, the Note:
   - Old: ``Note: `coins = 20` at file scope declares, and the same line inside a card is an effect. The
     grammar position decides, not a mode (§15.1).``
   - New: ``Note: every declaration starts with its keyword, as in Zig (`var`, `const`) and ink
     (`VAR`): `quality coins`, `fixed DAYS`, `card booth`, `formula profit`. A line that starts
     with a name is always an effect or a use, and searching for `quality coins` finds where
     `coins` is declared.``
6. §4.2, last bullet: ``A kind is not a quality. `lamp = .dark` declares the quality separately.``
   → ``A kind is not a quality. `quality lamp = .dark` declares the quality separately.``
7. §4.5, first code block:
   - Old: `area customer(who = "", budget = 0, spice = PEPPER, offer = price_of(PEPPER))`
   - New (four lines replace the one):
     ```
     area customer
         quality who = ""
         quality budget = 0
         quality spice = PEPPER
         quality offer = price_of(PEPPER)
     ```
8. §4.5, first two bullets:
   - Old: ``- An area holds cards, in pile order, and nothing else. It closes with `end area`.`` and
     ``- `( name = expr, … )` declares the area's qualities with their starting values. They exist all
     the time; every visit resets them (§8.4).``
   - New: ``- An area holds its `quality` lines, then its cards in pile order, and nothing else. It
     closes with `end area`.`` and ``- The `quality` lines before the first card declare the
     area's qualities with their starting values. They exist all the time; every visit resets
     them (§8.4). A `go` line sets them after the reset (§5.4).``
9. §5.2, add a bullet after the first: ``- In `x + v` and `x - v`, `v` is one term (a product,
   §12.6), as on a ledger line. `stock - price - 1` is an error, since it would mean
   `stock - (price - 1)`: write `stock - (price + 1)`, or two effect rows.``
10. §10, the card table bullet: after "…its options and their `needs`, and source spans." add
    ``It also lists, per scope (file and area), each quality with its starting value as source
    text and its source span, so an editor can show the sheet and jump to a declaration.``
11. §12.1 KEYWORD: after `"or"` add `| "quality"` (alphabetical: `… | "not" | "or" | "quality"
    | "routine" | …`).
12. §12.3:
    - `quality   = IDENT "=" expr .` → `quality   = "quality" IDENT "=" expr .`
    - `area      = "area" IDENT [ "shuffle" ] [ "(" setting { "," setting } ")" ]` /
      `{ card } "end" "area" .` → `area      = "area" IDENT [ "shuffle" ] { quality } { card }
      "end" "area" .`
    - Move `setting   = IDENT "=" expr .` to §12.5 after `move`, its only user.
13. §12.5: `change     = path ( ( "=" | "+" | "-" ) expr | args ) .` →
    `change     = path ( "=" expr | ( "+" | "-" ) product | args ) .`
14. §12.7:
    - "Top-level declaration | IDENT, `fixed`, `kind`, `formula`, `host`, `routine`, `area` | 1"
      → "Top-level declaration | `quality`, `fixed`, `kind`, `formula`, `host`, `routine`,
      `area` | 1"
    - "Area: shuffled, settings | `shuffle`, `(` | 1" → "Area: shuffled | `shuffle` or not | 1"
    - Add after it: "Area body: quality, card, close | `quality`, `card`, `end` | 1"
15. §13: "31 keywords" → "32 keywords", in the §2.5 row and the §5 row.
16. §14: add item 5: ``5. **Declarations are keyword-led (§4.1).** `quality name = expr`
    declares a quality, at file scope or at the top of an area; a line that starts with a name
    is always an effect or a use, held only by bodies. Before, `coins = 20` declared at file
    scope and was an effect in a card (the old §15.1). Effects `x + v` and `x - v` take one
    term.``
17. §15.1: replace its paragraph with ``Resolved: declarations are keyword-led (§14, item 5).``
    Keep the heading and the numbering, so references to §15.2–§15.6 (from the other round-3
    explorations, among others) stay valid. The only in-text reference to §15.1, in §4.1's
    Note, is replaced by item 5 above. In §15.5: "31 words are reserved" → "32 words are
    reserved".
18. §16: "| `VAR`, `CONST` | `name = value`, `fixed NAME = value` |" →
    "| `VAR`, `CONST` | `quality name = value`, `fixed NAME = value` |"; and
    "| Knot parameters | Area qualities: `go customer(who = "Pip", budget = 4)` |" →
    "| Knot parameters | Area qualities (`quality` lines at the area's top), set by
    `go customer(who = "Pip", budget = 4)` |".
19. §17, "What the story remembers" paragraph:
    - Old: ``**What the story remembers.** At the top of the file, list what you want to keep track of,
      with its starting value: `coins = 20`, `stall_name = "Wren's Spice Stall"`,
      `sold_out_once = no`. Change it inside cards and options:``
    - New: ``**What the story remembers.** At the top of the file, write a `quality` line for each
      thing you want to keep track of, with its starting value: `quality coins = 20`,
      `quality stall_name = "Wren's Spice Stall"`, `quality sold_out_once = no`. A place can
      have its own qualities: write their `quality` lines right under `area`, and they start
      again every time the reader arrives. Change them inside cards and options:``
    - After the code block that follows (`coins + offer` / `stock - 1` / `best_buyer = who`),
      add: ```coins + offer` adds, `stock - 1` takes away, `best_buyer = who` sets. A line
      that starts with `quality` is where something is first written down; to find it, search
      for `quality coins`.``

The e-cards samples would change as [02_market_days.krt](02_market_days.krt) and
[03_lighthouse_night.krt](03_lighthouse_night.krt) show (cards.md links the `.kr` files in
§16; they would be updated or replaced).

## 6. Proposed goals.md changes

None. B follows goals as written: declarations are keyword-led as in Zig, the new keyword is
reserved everywhere (§2.5), scope follows position (§3.5), the grammar stays LL(2) with the
deciding tokens above (§4.1), and the boundary rule holds because no top-level or area-level
line starts with a token that continues an expression (§4.7). goals' "Decided questions"
say "Code is keyword-led", which B makes true for qualities too.
