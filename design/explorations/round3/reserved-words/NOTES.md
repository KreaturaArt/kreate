# Reserved words (cards.md §15.5)

Round 3 exploration of one open question of the card design. Written against
[goals.md](../../../../goals.md) and [cards.md](../../../cards.md); the samples quoted are
[01](../../e-cards/01_last_ferry.kr), [02](../../e-cards/02_market_days.kr) and
[03](../../e-cards/03_lighthouse_night.kr) of exploration E. Two new example files sit next to
this note: [tavern_status_quo.krt](tavern_status_quo.krt) and
[tavern_recommended.krt](tavern_recommended.krt), the same small story with names a writer
would pick, written in cards.md as it stands and with the recommendation below.

## Problem

cards.md §2.5 reserves 31 keywords everywhere, as goals §2.5 requires, and `@"word"` escapes
one. The list is longer than it looks, and it reaches further than the keyword table shows.

**The real list is 48 words, not 31.** Besides the keywords, cards.md §2.5 says the 16
built-ins of §7 (`turns choice_count random min max int floor float count lowest highest range
random_item value item seed_random`) and the member `ago` "live in an outer scope and can't be
redeclared". A writer can't call a quality `count`, an area `range` or a card `floor` either,
and no table lists those words with the keywords.

**Items are blocked too.** Kinds and items have their own namespace (§3.4), but keywords are
reserved there as well, so an inn's host is `.@"host"`, a key card `.@"card"` and the seat at
the end of the table `.@"end"`. Items are where a game's nouns live: 03 makes its rooms, people,
objects and clues items. Built-ins don't touch items (they live in the other namespace); only
the 31 keywords do.

**The design itself trips on it.** cards.md §17, the writer's guide, starts with

```
card arrival
    | The wind came off the water in long, cold breaths.
```

`arrival` is a card kind, so by §12.4 (`card IDENT [card_kind]`) this is a syntax error. The
first card of a place is exactly what a writer calls `arrival`. The three samples happen to
avoid every reserved word (02 names its last area `ending`, 01 its last card `arrive`).

**A new keyword or built-in breaks old scripts.** Every word added later (other round 3
explorations propose some) turns every script that used it as a name into an error. goals.md
already guards against this for comments ("giving them a meaning later can't change existing
scripts", §2 Comments); names have no such guard.

[tavern_status_quo.krt](tavern_status_quo.krt) measures the cost: a 38-line card game at an inn
needs 15 escapes and 2 forced renames.

### Which words writers want as names

Ranked by how likely a writer is to reach for the word as the name of a card, area, option,
quality, character, place or thing. Keywords are lowercase and case matters, so `.Host` and
`End` are already free; the risk is the lowercase name.

| Word | As what | Likely | Writer's way round |
|---|---|---|---|
| `end` | the last card or area ("the end"); a place or seat item | high | `the_end`, `ending` |
| `arrival` | the first card of an area (cards.md §17 does it) | high | `welcome`, `dusk` |
| `host` | a character (inn, party, show); the host's room | high | `.Host`, `innkeeper` |
| `card` | an item (key card, tarot, playing card); a quality in card games | high in some genres | `playing_card` |
| `count` (built-in) | a counter quality; "the Count" | high | `hands`, `tally` |
| `side` | a team quality (`side = .rebels`); a side door or room | medium | `team`, `side_door` |
| `finish` | a race's finish card or area | medium | `finish_line` |
| `fixed` | a yes/no quality ("the radio is fixed") | medium | `radio_fixed` |
| `kind` | a yes/no quality about a person; a formula parameter | medium | `kindness`, `sort` |
| `shuffle`, `cycle` | option names in card games; the moon's cycle | medium | `shuffled`, `moon_phase` |
| `item`, `value`, `range`, `floor`, `float`, `random`, `turns`, `max`, `min` (built-ins) | qualities and places: the held item, a mountain range, the second floor, a fishing float | medium | |
| `go`, `again`, `area`, `formula`, `routine` | the board game; an alchemist's formula; a morning routine card | low | |
| `do`, `say`, `needs`, `then`, `followup`, `stopping` | instructions, rarely names | low | |
| `if else and or not has lacks mod yes no`, `ago` | function words | very low | |

The function words cost nothing: no writer names a card `if`. The trouble is about twelve nouns
(`end`, `arrival`, `host`, `card`, `side`, `finish`, `fixed`, `kind`, `shuffle`, `cycle` and the
noun-like built-ins), and most of them are wanted as **items** (people, places, things) or as
**qualities**.

## Options

Eight options, from keeping everything to marking every name. Counts of marks are taken from the
three samples (446 non-comment lines): 448 uses of structure keywords, 37 of the eight function
words, about 400 bare names, 94 dot names, 32 built-in calls (13 of them inside cards).

### 1. Status quo: 31 keywords, `@"…"`

**Idea.** Keep cards.md §2.5. Improve the error message, fix §17.

**Keywords (31).** `area card end do say needs formula routine host fixed kind again arrival
followup side if else go then finish stopping cycle shuffle and or not has lacks mod yes no`,
plus 16 built-ins and `ago` that can't be redeclared: **48 words unusable as names, 31 of them
also as items.**

**Example.**

```
kind Person: Wren, dealer, @"host"
card @"arrival" arrival
    do ? Take a card
        needs holding lacks .@"card"
        holding + .@"card"
```

**Goals fit.** Exactly goals §2.5. Lexing, sigils and LL(2) unchanged (cards.md §12.7); the
§4.7 boundary rule of cards.md §5.7 unchanged.

**Writer view.** The rule is short ("these words are kreate's"), but a writer meets it as a
syntax error on a line that looks right, and `.@"card"` is the most code-like thing in the
language.

**Pros.** Nothing to change; one rule, Zig's rule; a regex highlighter colours every keyword.

**Cons.** 48 names gone, half of them unlisted; items, the namespace made for nouns, are
blocked; every future word breaks scripts; cards.md's own guide breaks it.

**Verdict.** Viable as the baseline; the recommendation keeps its keyword list.

### 2. Contextual words: reserve a word only where it could be read as a keyword

**Idea.** The parser accepts a keyword token wherever only a name can stand: `card end`,
`go host`, `kind Seat: window, end`. C#'s `var`, `async` and Python's `match` work like this.

**Keywords.** The grammar keeps 31 words, but only the words that continue or start an
expression in a name position stay reserved: `and or not mod has lacks yes no` (8). The other
23 become usable as names by position.

**Example.**

```
card end                       // a card called end
    do again                   // a sticky fallback, or a fallback named again?
        | Nothing else to do.
end card                       // closer, or a row `end` followed by a row `card`?
```

**Goals fit.** Breaks goals §2.5 ("Keywords are reserved everywhere"), the rule that keeps ink's
`VAR` problem out. Lexing stays line-independent, but the tokenizer can no longer say what a
word is. LL(k) grows: `end card` vs `end = 1` needs k = 2; `do again` followed by a row is
ambiguous at any k (sticky fallback, or a once-only fallback named `again`), so `again` must
stay reserved after `do` anyway. The §4.7 rule survives only because the 8 expression words stay
reserved.

**Writer view.** Most words just work, until one doesn't, for reasons only the grammar knows;
`go go` and `then then` are legal.

**Pros.** Fewest escapes of all options that keep bare names.

**Cons.** Against goals §2.5; ambiguity (`do again`); a highlighter must parse to colour
keywords; error messages get worse, since a misspelled keyword reads as a name.

**Verdict.** Rejected.

### 3. A mark on every structure word (ChoiceScript's `*set`, `*goto`)

**Idea.** Structure words carry a sigil, so they are never identifiers and reserve nothing.
ChoiceScript, the most-used tool for non-technical interactive-fiction writers, marks every
command with `*`. kreate can't use `*` (it is multiplication, and `a *b` must mean `a * b`), so
the mark is `~`, ink's own mark for logic lines. The eight function words stay bare and
reserved.

**Keywords.** 23 marked (`~area ~card ~end ~do ~say ~needs ~formula ~routine ~host ~fixed ~kind
~again ~arrival ~followup ~side ~if ~else ~go ~then ~finish ~stopping ~cycle ~shuffle`), 8
reserved (`and or not has lacks mod yes no`). With bare built-ins and `ago`: 25 words unusable
as names, 8 as items.

**Example.** 01's booth card, before and after:

```
card booth again                         ~card booth ~again
    do wander ? Walk along the pier          ~do wander ? Walk along the pier
        go pier                                  ~go pier
    do ? Ask the clerk about the gulls       ~do ? Ask the clerk about the gulls
        needs pier.gulls > 0                     ~needs pier.gulls > 0
end card                                 ~end card
```

`~end` takes the block's word as a label (`~end card`), checked against the opener like Zig's
`break :blk`.

**Goals fit.** Lexing: `~` followed by a letter is one KEYWORD token, decided by the bytes read
(§1.5). §2.5 holds trivially (a marked word is never a name), but goals' decided Sigils ("Code
is keyword-led", four line sigils) gains a fifth mark and needs a new entry. LL(k) as today,
with `~word` tokens as the deciding tokens. §4.7: rows start with PROSE, TAG, IDENT, `~go ~then
~finish ~if ~stopping ~cycle ~shuffle`; expressions continue with operators and the bare
function words, as now. A departure from Zig, whose keywords are bare.

**Writer view.** Familiar to ChoiceScript writers; it separates structure from effects at a
glance. But it costs a mark on almost every code line (448 in the samples), inline logic too
(`{~if booth > 1: , still}`), and `~` is hard to type on several European layouts.

**Pros.** No noun is reserved; new structure words never break scripts; highlighting is
trivial.

**Cons.** About one mark per code line; two kinds of word to learn (marked structure, bare
function words); unlike Zig; the samples stop reading like the cards.md design.

**Verdict.** Rejected.

### 4. A mark on every name (Yarn Spinner's `$gold`)

**Idea.** Every name the writer declares carries `$`, as Yarn Spinner's variables do, so bare
words belong to kreate alone. Path steps after a dot stay bare (`$pier.gulls`), items keep
their dot.

**Keywords.** 31 keywords and 16 built-ins, all bare, none reserved against names: **0 words
unusable as names.** `@"…"` becomes `$"…"`.

**Example.**

```
card $booth again
    | A clerk sat behind the glass{if $booth > 1: , still}.
    do $wander ? Walk along the pier first
        go $pier
    do ? Ask the clerk about the gulls
        needs $pier.gulls > 0
end card
```

**Goals fit.** Lexing: `$` followed by a letter (or `"`) is one NAME token; a bare unknown word
is an error ("did you mean `$foo`?"). §2.5 is moot for names. LL(k) as today with NAME for
IDENT. §4.7 as today. goals' Namespaces entry and §2.5's `@"name"` need rewording. Unlike Zig.
It helps goals §4.4 a little (a name never looks like a keyword) but not cards.md §15.2 (a card
still reads like a quality).

**Writer view.** Yarn writers know it, but Yarn marks only variables, never node names; here
every card, area, option and quality gets it, about 400 marks in the samples, inside text too
(`{$coins}`). The cards stop reading as plain words.

**Pros.** Complete: no reservation now or ever, built-ins included; every new keyword is free.

**Cons.** The noisiest option for the most common token; one more sigil; the samples' most
readable lines (`go pier`, `then paid`, `coins + offer`) get marks.

**Verdict.** Rejected: it fixes a rare problem by taxing every line.

### 5. Fewer, plainer words: drop or rename the nouns

**Idea.** Keep the mechanism, but no keyword should be a likely name. Merge `fixed` into
`formula` (a formula without inputs that reads only constants is a fixed value); rename `host`
to Zig's `extern`, `arrival` to `arriving`, `side` to `beside`. The openers (`area card kind
formula routine`) and `end` can't become non-nouns and stay.

**Keywords (30).** `area card end do say needs formula routine extern kind again arriving
followup beside if else go then finish stopping cycle shuffle and or not has lacks mod yes no`.
With built-ins and `ago`: 47 unusable as names.

**Example.**

```
fixed DAYS = 3                    formula DAYS = 3
host routine play_sound(name)     extern routine play_sound(name)
card greet arrival                card greet arriving
card mara side                    card mara beside
```

**Goals fit.** Fully within goals.md; lexing, LL(2) and §4.7 unchanged (same token classes,
other spellings). goals.md names `side` cards and the `end` closers in its Decided questions,
so the `side` rename needs a goals edit.

**Writer view.** Four collisions fewer, but the words get worse: `formula DAYS = 3` reads as
computation, `extern` is jargon, `beside` and `arriving` are vaguer than `side` and `arrival`.

**Pros.** No new mechanism; one fewer concept (`fixed`); `arrival`, `host`, `side`, `fixed` free.

**Cons.** Churn on a design chosen days ago for four words; `end`, `card`, `kind`, `finish` and
all built-ins stay reserved; items stay blocked.

**Verdict.** Rejected as a package. Dropping `fixed` is a separate small-language question (see
Interactions).

### 6. New closers that free `end`

**Idea.** `end` is the word writers want most, and it exists only for closers. Replace
`end card` by (a) one fused word per block, as Yarn Spinner's `<<endif>>` and Jinja's `endfor`,
or (b) Zig's braces.

**Keywords.** (a) 34: `end` goes, `endarea endcard endformula endroutine` come. (b) 30, plus
`{ }` as code tokens. With built-ins and `ago`: 51 or 47 unusable as names.

**Example.**

```
card booth again                  card booth again {
    do ? Knock on the glass           do ? Knock on the glass
        go clerk                          go clerk
endcard                           }
```

**Goals fit.** (a) Lexing and LL unchanged; the closer decision becomes one token instead of
`end` + word (k = 1 either way). goals' Decided questions say blocks "close with `end` plus that
keyword (`end card`)" and need rewording. (b) `{ }` would mean "open a nested part" in code and
in line text, which D argued fits goals §2.6; the closer is `}` (k = 1); `}` never continues an
expression, so §4.7 holds. Both keep goals §3 (explicit closers).

**Writer view.** `endcard` looks like a typo of `end card`; a lone `}` 200 lines after
`area customer {` says nothing about what it closes, which is why cards.md chose `end card`.

**Pros.** Frees the most-wanted word; (b) is Zig's mechanism.

**Cons.** Frees one word for one card per story, which `the_end` handles; more keywords (a) or
less readable closers (b).

**Verdict.** Rejected.

### 7. Dot names: a word after a dot is never a keyword

**Idea.** In code, `.` directly followed by a name is **one token**, a dot name, and the word in
it is never a keyword. Items already wear their dot everywhere they are used; they now wear it
where they are declared too (`kind Seat: .window, .end`). Path steps are dot names as well
(`inn.shuffle`, `look.ago`). JavaScript (`obj.default`) and Swift (`.default`) allow keywords
after a dot for the same reason: the dot already says "a name comes here".

**Keywords (31, unchanged).** But **no word is reserved for items** (was 31), and none for a path
step.

**Example.** 03's world model and the tavern:

```
// before
kind Room: kitchen, stairs, lamp_room, gallery
kind Person: Mara, Tobin, @"host"
    needs holding lacks .@"card"
    needs inn.@"shuffle" > 0

// after
kind Room: .kitchen, .stairs, .lamp_room, .gallery
kind Person: .Mara, .Tobin, .host
    needs holding lacks .card
    needs inn.shuffle > 0
```

**Goals fit.**

- *Lexing.* The tokenizer reads `.` followed by `[A-Za-z_]` or `@"` as one DOT_NAME token,
  decided by the bytes already read on the line (§1.5). A `.` followed by anything else is an
  error; `1.5` is still a decimal, since a number is read before a dot. Line-independent as
  before.
- *Sigils.* No new character: `.` already marks items and path steps in code (cards.md §2.4) and
  is literal in line text. In code it keeps one meaning, "a name follows" (§2.6).
- *§2.5.* Keywords stay reserved wherever a word is a token of its own; the word inside a dot
  name is not. The decision is lexical, never the parser's, so no word changes meaning by
  position. goals §2.5's wording ("reserved everywhere") needs one sentence, and the Departures
  table a row: Zig tokenizes `.` and the name separately and needs `.@"error"`.
- *LL(k).* `path = IDENT { DOT_NAME }`, `item = DOT_NAME [ DOT_NAME ]`,
  `kind_item = DOT_NAME [ "=" [ "-" ] INT ]`. The deciding tokens are those of cards.md §12.7
  with DOT_NAME for `.` IDENT: path goes on (DOT_NAME, k = 1), item qualified (DOT_NAME again,
  k = 1), option name vs fallback row (IDENT then `=` `+` `-` `(` DOT_NAME, k = 2). Largest k
  stays 2.
- *§4.7.* Expressions continue with a dot name (a path step); no row starts with one, as no row
  starts with `.` today, so `tide = .low` followed by `lamp = .dark` splits in one place only.

**Writer view.** One rule, "things you write with a dot can be called anything". People, rooms
and objects are the names writers invent most, and they are items. The dotted declaration reads
as what it is: `kind Person: .Mara, .Tobin`. The asymmetry left: a card, option or quality named
by a keyword still needs `@"…"` where it is declared and read bare (`do @"shuffle"`), though not
through a path (`inn.shuffle`).

**Pros.** Frees the namespace made for nouns at the cost of a dot per declared item (21 in 03);
no new sigil; LL(2) and §4.7 untouched; a highlighter colours `\.[A-Za-z_]\w*` as a name before
keywords; new keywords can never break an item.

**Cons.** A departure from Zig's tokenizer; bare card, area, option and quality names are still
blocked by the 31 keywords; `.` not followed by a name (`a . b`) becomes an error.

**Verdict.** Recommended.

### 8. Zig's builtins: `@count(…)`, so built-ins reserve nothing

**Idea.** Zig writes every built-in with `@` (`@import`, `@min`, `@intCast`), so built-ins
never take a name from the program, and adding one never breaks code. kreate copied Zig's
other rule instead ("primitives can't be shadowed"), which reserves 16 words. Write built-ins
`@turns()`, `@count(s)`, `@seed_random(n)`, and so on. `@"…"` stays the escape, as in Zig, where
both forms coexist. `ago` is freed alongside: it is only read after a dot, where a card or
option has no other member.

**Keywords (31, unchanged).** Built-ins: 16, none reserved. **Words unusable as names: 31 (was
48).**

**Example.** 03's dawn card and 02's haggling option:

```
card dawn                                         card dawn
    needs turns() >= 24                               needs @turns() >= 24
    if known != []: | Last: {highest(known)}.         if known != []: | Last: {@highest(known)}.

    do haggled ? Offer a discount                     do haggled ? Offer a discount
        offer = max(offer - 2, 1)                         offer = @max(offer - 2, 1)
```

**Goals fit.**

- *Lexing.* `@` followed by `[A-Za-z_]` is one BUILTIN token; `@` followed by `"` is a quoted
  identifier, as now; anything else after `@` is an error. Decided by the bytes read (§1.5).
- *Sigils.* No new character; `@` keeps Zig's two meanings, built-in and escape. Zig's mechanism,
  not a departure.
- *LL(k).* `primary = … | BUILTIN args`; a use row is `path args | BUILTIN args`. Deciding
  tokens: BUILTIN for a primary (k = 1) and for a row (k = 1). Largest k stays 2.
- *§4.7.* BUILTIN starts a row (`@seed_random(42)`) but never continues an expression: a
  primary is never followed by a primary, so `coins + offer` followed by `@seed_random(1)`
  splits in one place only.
- goals.md records the reference forms in its Namespaces entry (`f(...)` a call); a built-in
  call needs a mention there.

**Writer view.** `@` reads as "kreate's own helper". 13 built-in calls sit inside the samples'
cards (`needs @turns() > 0`, `{if @count(told) == @count(.Person): …}`), the rest in formulas
and routines, the collaborator's side. A writer can now call a quality `count` or an area
`range`.

**Pros.** Zig's own answer to this exact problem; frees the unlisted half of the reserved names;
future built-ins never break a script; the full list of kreate's words becomes "the keywords",
one table.

**Cons.** One mark on 32 calls in the samples; `@` has two meanings to learn (Zig has the same);
a quality `count` next to `@count(…)` may confuse a reader for a moment.

**Verdict.** Recommended, with option 7.

## Interactions

- **Other round 3 questions.** Proposals that add words (an area-level default for §15.4, new
  card kinds, a `per visit` for `arrival`) grow the keyword list and, today, break scripts. With
  option 7 they can't break an item; with option 8 a new built-in breaks nothing. A keyword
  policy (below) keeps new words away from nouns.
- **§15.2 counts read like qualities.** Unchanged: options 7 and 8 mark items and built-ins, not
  cards. Option 4 (`$`) wouldn't help either; every name would look alike.
- **§15.4 `again` everywhere.** `area lighthouse again` reuses a keyword and adds none.
- **`fixed` and `formula`.** A formula without inputs that reads only constants is a fixed value
  (assigning to either is already an error, cards.md §5.2). Dropping `fixed` would make the
  language one word smaller and free a likely quality name. It belongs to a small-language
  review, not to this question.
- **Item sets in text.** `{.Clue - known}` and `{known + told}` print item names (§9.4). With
  dot names, an item can be called `end` and print as `end`; nothing in printing changes.
- **Host interface.** The host addresses names by path text (`customer.talk.haggled`). An
  escaped name is still its plain text in a path (`inn.shuffle`), so `@"…"` never reaches the
  host.
- **Tooling.** Keywords stay reserved, so a highlighter still needs no parser: dot names, `@`
  words and `@"…"` are lexical classes. A formatter can drop needless escapes (`.@"card"` →
  `.card`).
- **Kinds.** Kind names stay bare after `kind` (`kind Seat`), capitalised by convention, so a
  keyword can't collide with one in practice; `kind @"side"` remains possible.

## Recommendation

Keep the 31 keywords and goals §2.5's rule for words that are tokens of their own, and take two
of Zig's and JavaScript's mechanisms to stop the rule from reaching the names writers invent:

1. **Dot names (option 7).** `.name` is one token, and the word in it is never a keyword. Items
   are declared with their dot: `kind Person: .Mara, .Tobin, .host`. Every character, place and
   object can use any word, and path steps (`inn.shuffle`) need no escape.
2. **`@` built-ins (option 8).** The 16 built-ins become `@turns()`, `@count(s)`, … as in Zig,
   and `ago` stops being reserved. The words a writer can't use bare drop from 48 to 31, and
   all 31 are in one table.
3. **Small fixes.** State that keywords are lowercase and case matters (`.Host`, `End` are
   names); fix §17's `card arrival`; make the keyword-as-name error name the keyword and suggest
   `@"word"` or a longer name; add a keyword policy: a new keyword is a function word or a
   declaration's opener, never a likely name for a person, place or thing.

Why this and not the bolder options: the trouble is about a dozen nouns, mostly wanted as items
and qualities (see the table). Options 3 and 4 remove reservation completely, but tax every
code line or every name (about 450 and 400 marks in the samples) to fix a rare collision.
Option 2 breaks goals §2.5 and creates a real ambiguity (`do again`). Options 5 and 6 churn a
fresh design for one to four words and make the words worse. Options 7 and 8 cost 21 dots and
32 `@` in the samples, free 17 names outright and every item name, protect scripts against
future words, keep LL(2) and the §4.7 rule, and add no sigil. The tavern sample goes from 15
escapes and 2 forced renames to 3 escapes and 1 rename.

What stays: a **card, area, option or quality** named `end`, `arrival`, `host`, `fixed`,
`finish`, `side` or `kind` still needs `@"…"` or another name (`the_end`, `welcome`). Writers
meet this rarely, a good message handles it, and every way to remove it costs more than it
saves.

Uncertain: whether writers find `@count(…)` in a card acceptable (13 uses in the samples;
untested with writers), and whether the maintainer accepts option 7's departure from Zig's
tokenizer. Option 7 and option 8 are independent; either can be taken alone.

## Proposed changes to cards.md (exact)

Line numbers refer to cards.md at commit 05c6063.

1. **§2.4 Code tokens** (lines 134–140). Replace the table with:

   ```
   | Token | Form |
   |---|---|
   | Identifier | `[A-Za-z_][A-Za-z0-9_]*`, or `@"..."` for any string, keywords included |
   | Dot name | `.` directly followed by an identifier: `.kitchen`, `.end`, `.@"Lady Ash"`. The word after the dot is never a keyword |
   | Built-in | `@` directly followed by `[A-Za-z_][A-Za-z0-9_]*`: `@count`. Only the names of §7 |
   | Integer | `[0-9]+` |
   | Decimal | `[0-9]+ "." [0-9]+` |
   | String | `"..."` closed on the same line; escapes `\"` and `\\`; no interpolation |
   | Punctuation | `( ) [ ] , : = == != < <= > >= + - * /` |
   ```

   and add after the first bullet: "- A `.` not directly followed by a name, and an `@` not
   directly followed by a letter, `_` or `"`, are errors. `1.5` is a decimal: a number is read
   before a dot."

2. **§2.5 Keywords** (lines 147–160). Replace the section's text (keeping the table) with:

   > These 31 words are reserved everywhere, not only at line start. Keywords are lowercase and
   > case matters, so `Host` and `End` are names. Use `@"word"` to name a card, option, area,
   > quality, formula or routine with one of them.
   >
   > *(table unchanged)*
   >
   > - A word right after a `.` is part of a dot name, never a keyword: items (`.host`, `.card`,
   >   `.end`) and path steps (`inn.shuffle`) need no escape.
   > - Built-ins (§7) are written with `@`, as in Zig (`@count(told)`), so they reserve no
   >   names: a story may have a quality called `count`.
   > - `ago` is not a keyword. It is read only after a dot (`look.ago`), where a card or option
   >   has no other member, so a card may be called `ago`.
   >
   > Note: a new keyword breaks every script that uses the word as a name; a new built-in
   > breaks none. A new keyword must be a function word (`and`, `then`, `again`) or the opener of
   > a declaration, never a likely name for a person, place or thing.

3. **§3.1** (line 173). Delete the table row `| Outer | built-ins (§7) |`.
   **§3.3** (lines 201–202). Replace "parameters, then the enclosing area, then the file, then the
   outer scope" with "parameters, then the enclosing area, then the file".

4. **§3.2** (line 194). Replace the `f(…)` row with two rows:

   ```
   | `f(…)` | a call: a formula with inputs or a routine | `price_of(spice)`, `learn(.heard_bell)` |
   | `@f(…)` | a built-in (§7) | `@count(told)`, `@seed_random(42)` |
   ```

5. **§3.4** (line 211). Replace "`kind Room: kitchen, stairs` declares a kind and its items." with
   "`kind Room: .kitchen, .stairs` declares a kind and its items. An item is written with its
   dot everywhere, where it is declared too, so any word can name it (`.end`)."

6. **§4.2** (lines 241–242). Replace the example with:

   ```
   kind Lamp: .dark, .lit, .bright
   kind Tide: .low = 1, .rising = 2, .high = 3, .falling = 4
   ```

7. **§4.3** (line 253). `int(weather_mood * 2)` → `@int(weather_mood * 2)`.
   **§5.3** (lines 415–416). Replace with "`name(args)` as a row runs a routine, and
   `@name(args)` a built-in routine (`@seed_random(42)`). Using a formula as a row is an error:
   it would change nothing."

8. **§5.7** (lines 479–483). Replace the paragraph with:

   > No terminator ends a row (goals §4.7). Rows start with PROSE, TAG, an identifier, a
   > built-in, or one of `go then finish if stopping cycle shuffle`. Expressions continue only
   > with an operator, `(`, a dot name, `and`, `or`, `mod`, `has` or `lacks`. No row starts with
   > `-`, `(`, a dot name or `[`, and a built-in never continues an expression, so `coins +
   > offer` followed by `stock - 1` splits in one place only. `else` continues a group; it can't
   > start a row of its own.

9. **§6.1** (line 502). Level 8: "primary: literal, item, set, `(expr)`, `path`, `path(args)`,
   `@builtin(args)`". **§6.3** (line 537): `item(.Tide, n)` → `@item(.Tide, n)`. **§6.4**
   (line 559): `highest(a) <= highest(b)` and `lowest(a) <= lowest(b)` → `@highest(…)`,
   `@lowest(…)`.

10. **§7** (lines 579–605). Add before the first table: "Built-ins are written with `@`, as in
    Zig. They reserve no names." Write every name in both tables with `@` (`@turns()`,
    `@choice_count()`, `@random(lo, hi)`, `@min(a, b)`, `@max(a, b)`, `@int(x)`, `@floor(x)`,
    `@float(x)`, `@count(s)`, `@lowest(s)`, `@highest(s)`, `@range(s, lo, hi)`,
    `@random_item(s)`, `@value(x)`, `@item(.Kind, n)`, `@seed_random(n)`). §8.1 (line 621),
    §8.3 (line 657) and §16 (lines 1065, 1090, 1092): the same names get their `@`.

11. **§11.2 Names** (lines 778–784). Replace "redeclaring a built-in." with "an `@` name that is
    not a built-in;" and add "- a keyword where a name is expected: the message names the
    keyword and suggests `@"word"` or another name (`the_end`)."

12. **§12.1** (line 821). Add after IDENT:

    ```ebnf
    DOT_NAME = "." ( letter { letter | digit } | '@"' { char } '"' ) .  (* never a keyword *)
    BUILTIN  = "@" letter { letter | digit } .                       (* a name of §7 *)
    ```

    and remove `"."` from PUNCT (line 824).

13. **§12.3** (line 857). `kind_item = DOT_NAME [ "=" [ "-" ] INT ] .`

14. **§12.5** (line 883). `change = path ( ( "=" | "+" | "-" ) expr | args ) | BUILTIN args .`

15. **§12.6** (lines 899–902; `item` and `path` replace their lines, `set` and `args` stay).

    ```ebnf
    primary    = INT | FLOAT | STRING | "yes" | "no" | item | set | "(" expr ")" | path [ args ]
               | BUILTIN args .
    path       = IDENT { DOT_NAME } .
    item       = DOT_NAME [ DOT_NAME ] .                (* .x, .Kind, .Kind.x *)
    ```

16. **§12.7** (lines 914, 916, 924). Row kind: add BUILTIN to the deciding tokens. Option name row:
    "IDENT, then `=` `+` `-` `(` DOT_NAME (a row) or anything else (a name)". Item row: "Item
    plain or qualified, path goes on | DOT_NAME again, or not | 1". Add: "Primary: built-in call
    | BUILTIN | 1".

17. **§13** (line 943). §2.5 row: "31 keywords, reserved everywhere, escaped with `@"..."`. A
    word after `.` is a dot name, never a keyword; built-ins carry `@` and reserve no names.
    Code lines may start with a keyword, since text always has its sigil".

18. **§15.5** (lines 1021–1024). Replace with:

    > ### 15.5 Reserved words
    >
    > 31 words are reserved. Items and path steps are dot names, which are never keywords, and
    > built-ins carry `@`, so nothing else is reserved. A card, area, option or quality named
    > `end`, `arrival`, `host`, `fixed`, `finish`, `side` or `kind` still needs `@"…"` or another
    > name. See [round 3](explorations/round3/reserved-words/NOTES.md).

19. **§17 Writer's guide.** Line 1124: `card arrival` → `card dusk`. Line 1205:
    `kind Room: kitchen, stairs` → `kind Room: .kitchen, .stairs`. Add after the "Requirements"
    paragraph:

    > **Words kreate keeps.** A few words, such as `card`, `end`, `if` and `again`, belong to
    > kreate, so a card or a quality can't be called by them: call the last card `the_end`, not
    > `end`. Things written with a dot (`.host`, `.card`) can be called anything. Words with an
    > `@` (`@count`, `@turns`) are kreate's helpers.

20. **Samples.** 02: `@seed_random`, `@max`, `@min`, `@int`, `@float`, `@floor`, `@turns`,
    `@choice_count` (8 calls). 03: its six `kind` lines with dotted items, and `@count`,
    `@lowest`, `@highest`, `@range`, `@random_item`, `@value`, `@item`, `@turns`, `@seed_random`
    (24 calls). 01 is unchanged.

## Proposed goals.md changes (exact)

Only if options 7 and 8 are taken; each needs the maintainer's yes.

1. **§2.5**, second sentence. Replace

   > Keywords are reserved everywhere, and `@"name"` escapes a keyword or any other string for
   > use as a name.

   with

   > Keywords are reserved everywhere, and `@"name"` escapes a keyword or any other string for
   > use as a name. A word written right after a `.` is part of that name's token, so it is
   > never a keyword. Built-ins are written `@name(...)`, as in Zig, so they reserve no names.

   Why: §2.5 says "reserved everywhere"; the dot name makes one lexical exception, which must be
   written down. The built-in sentence records Zig's mechanism so later built-ins can't break
   scripts.

2. **Departures from Zig**, add a row:

   > | `.` and the name after it are two tokens; a keyword after `.` needs `@"…"` (`.@"error"`) | `.name` is one token, and the word in it is never a keyword | Items carry most of a story's nouns (people, rooms, objects); the dot already marks them as names |

3. **Decided questions, Namespaces**, the sentence "Each kind of reference has its own form:
   `a.b` is a value, `f(...)` a call, …". Replace "`f(...)` a call" with "`f(...)` a call,
   `@f(...)` a built-in".

If only option 8 is taken, changes 1 (its last sentence only) and 3 suffice; option 8 alone
needs no Departures row, since it is Zig's mechanism.
