# kreate: language reference

**Status:** the reference design, 2026-12-06, extended on 2026-12-13 for card games: Ziggy data
(§3.6), tool files (§3.7), resets (§8.12), random streams (§8.13), waiting routines, extern
functions and language data overlays (§10.1.7); `const` is dropped (§4.2). On 2026-12-25 the story
unit `card` became the `cue`, and the speaker's cue the tone (decision 42). It replaces cards.md
(direction E, 2026-11-28), which it extends: an area still holds its cues, cards.md's cards, in
written order, and most of cards.md's rules hold unchanged. [goals.md](../goals.md) is
authoritative: where the two disagree, goals.md wins and this document is wrong. The syntax is
checked by [tree-sitter-kreate](../tree-sitter-kreate/README.md), which parses every sample and
every ```` ```krt ```` block of this document, and [kreate](../kreate/README.md) implements what
is built so far, and [godot-kreate](../godot-kreate/README.md) the Godot plugin (§12). Details
settled while writing this spec are listed in [§20](#20-decided-while-writing-the-spec).

Normative wording: **must** and **error** are requirements on scripts and implementations.
**Note** marks a rationale or a consequence. Rule numbers (§8.4.2) are stable for citation.

## Contents

1. [Core idea](#1-core-idea)
2. [Lexical structure](#2-lexical-structure)
3. [Stories, files, scopes and names](#3-stories-files-scopes-and-names)
4. [Declarations](#4-declarations)
5. [Rows](#5-rows)
6. [Expressions and values](#6-expressions-and-values)
7. [Built-ins](#7-built-ins)
8. [Runtime model](#8-runtime-model)
9. [Output](#9-output)
10. [Translation](#10-translation)
11. [Host interface, story tests and tools](#11-host-interface-story-tests-and-tools)
12. [The Godot plugin](#12-the-godot-plugin)
13. [Limits and errors](#13-limits-and-errors)
14. [Grammar](#14-grammar)
15. [Lookahead](#15-lookahead)
16. [Conformance with goals.md](#16-conformance-with-goalsmd)
17. [From ink](#17-from-ink)
18. [Guide rules](#18-guide-rules)
19. [Writer's guide](#19-writers-guide)
20. [Decided while writing the spec](#20-decided-while-writing-the-spec)
21. [History](#21-history)

The samples written in this design are in [samples/](../samples/):
[01_last_ferry.krt](../samples/01_last_ferry.krt),
[02_market_days/](../samples/02_market_days/02_market_days.krt),
[03_lighthouse_night/](../samples/03_lighthouse_night/03_lighthouse_night.krt) (single-file
stories with their data beside them) and the three-level story
[story/](../samples/story/) (the harbour, the market, and the lantern fair of
[04_lantern_fair.ink](04_lantern_fair.ink)). Two card-game stories use Ziggy data:
[cabin/](../samples/cabin/), a card game against a game master at a table, and
[stair/](../samples/stair/), a descent through event rooms that is played many times.

---

## 1. Core idea

A script reads like a screenplay:

```krt fragment
cue quarrel once
    | Across the aisle, the spice seller and the fishmonger were at it already.
    wren: (sharp) | Oskar! Your ice is melting into my saffron again.
    oskar: (booming) | Then move your saffron, Wren. The fish were here first.
    feud + 1
end cue
```

`| text` is narration, `wren: (sharp) | text` is a line Wren speaks with the tone `sharp`, `do ?
Title` is an option, and `say ? 'Line'` is an option the player speaks.

1. A **story** is a folder of `.krt` files (or one file). Each subfolder is a **level** and a
   namespace: `market.wren` is Wren in the market.
2. An **area** holds **cues**, in order. When the story is in an area, the first cue that still has
   something to show plays. Most areas are conversations; some are places.
3. A **cue** has a header, `needs` lines, rows (text, spoken lines, tags, effects, moves) and
   options. A cue's text and each option show **once per visit** to their area. `once` makes either
   once in the whole story; `again` makes it every time.
4. **State** is variables (`var coins = 7`) and the **history** of every cue, option and area:
   `pier.gulls` is `true` once the reader watched the gulls; `@times(booth)` is how often the booth
   cue played.
5. The game starts a **run** by sending an **event**: the player talks to someone (`talk`),
   comes near someone (`near`), walks through a gate (`enter`), uses an item on someone
   (`use`), or something of the story's own happens (`happen`). An `on` line names the areas
   that may answer, most important first: `on talk: standoff or wren_stall`. The first one that
   has something to show starts.
6. A question nested inside an option is written where it is asked (`ask … end ask`). A run
   ends when nothing is left to show; `finish` cuts it short.
7. A **bark** is an area marked `bark`: one line over someone's head, which may play while a
   conversation waits, and which only speaks.
8. A **character** is a speaker with an on-screen name; `actor "Wren"` names the Godot group
   of the node that is Wren. A **prop** (`actor gate "MarketGate"`) is a node that never
   speaks but answers events.
9. **Data** lives in Ziggy files beside the scripts: `cards.ziggy` is the value `cards`, read as
   `cards.moth.power`. The story only reads it; the host may replace it (§3.6). The game is
   asked through **extern functions** (`hp`), and a **waiting** extern routine (marked
   `@wait`) lets the game play a fight or a screen before the story goes on.

ink's flow constructs come back as uses of these mechanisms:

| ink | kreate |
|---|---|
| Linear diverts between stitches | The area's cues in order: the next cue with something to show plays |
| Divert between knots `-> x` | `go x`: a new visit to another area |
| Nested weave, gathers | `ask … end ask`; the rows after `end ask` are the gather |
| Thread `<- x` | `side` cues, joined where a `with` line stands |
| Tunnel `-> t ->`, override `->-> x` | A routine; a move inside it ends the caller too |
| Function returning a value | A `function` |
| The host choosing a knot | An event, answered by `on` lines |
| A second flow for interruptions | A bark area |

Note: a cue is the unit of everything. An editor can show it as a form, a board can show an area's
cues in order, and a debugger can say for every cue why it did or didn't play. Cues hold no
programs: a condition is one expression, an effect is a ledger entry (`coins + offer`), and a branch
is one row plus up to three `also:` rows. Anything longer gets a name and moves into a routine or
function, where a technical collaborator can own it.

---

## 2. Lexical structure

The tokenizer follows Zig's model ([goals §1](../goals.md#1-line-independent-modal-lexing)):
every line can be tokenized on its own.

### 2.1 Source

1. A source file ends in `.kreate` or the short form `.krt` (goals §1.7). Both mean the same
   language; tools must accept both.
2. Source is UTF-8. A line ends at `\n`; `\r\n` is accepted, and a `\r` anywhere else is an
   error.
3. Between tokens, spaces, tabs and newlines only separate tokens. They are not grammar.
4. Inside line tokens and strings, tabs and other control bytes are errors.
5. After an invalid token, the tokenizer resumes at the next newline. Every line starts in code
   mode.
6. A story's data files end in `.ziggy`, their schemas in `.ziggy-schema` (§3.6). They are
   Ziggy, read by kreate's Ziggy reader; the rules of §§2, 14 and 15 apply to kreate source
   only (goals §1.7).
7. A file may start with a UTF-8 byte order mark (`EF BB BF`), which editors on Windows often
   write. The tokenizer skips it, as Zig's does. Anywhere else it is an ordinary character:
   text may hold it, and in code it starts no token. Columns still count it, as Zig counts
   columns from a line's first byte: on line 1 the mark is column 1 and the first character
   after it column 2.

### 2.2 Line tokens

A line token runs from its sigil to the end of its line. It never contains the `\n`.

| Sigil | Token | Holds |
|---|---|---|
| `\|` | PROSE | one output line, with inline logic |
| `?` | PROMPT | an option's title, with inline logic |
| `#` | TAG | one tag, with inline logic |
| `///` | NOTE | a note for translators and voice actors |
| `//` | comment | ignored; the tokenizer skips it, so the parser never sees it |

1. A line token's text starts after the sigil and the spaces that follow it. Trailing spaces
   are dropped, except before a final glue `\`.
2. `///` (exactly three slashes) starts a NOTE. `//!` is an error, reserved. `////` and longer
   runs of slashes are plain comments, as in Zig.
3. In code, `|`, `?` and `#` have no other meaning.
4. A line token may follow code on the same line: a PROMPT ends an option header
   (`do ? Knock`), and a PROSE ends a guarded row (`if day == 1: | The first morning.`) or a
   spoken line (`mara: (stern) | You're late.`). The formatter keeps these on one line.

### 2.3 Text inside line tokens

The tokenizer only finds where a PROSE, PROMPT, TAG or NOTE token starts and ends. A second
scanner then reads the token's bytes, as Zig decodes string escapes after tokenizing.

1. Only `{`, `}` and `\` are special. Everything else is literal, including `#`, `|`, `?`, `[`,
   `]`, `->`, `<-`, `//`, quotes and URLs. A NOTE holds no inline logic; its bytes are literal.
2. Escapes: `\{`, `\}`, `\\` and `\/`, valid anywhere in text. Any other byte after `\` is an
   error, except at the end of the token (trailing spaces aside, rule 3).
3. A `\` as the last byte of a PROSE token, or of the PROMPT of a `say` option, is **glue**
   (§9.3). Trailing spaces are dropped first (§2.2.1), so a `\` followed only by spaces is glue
   too. Glue at the end of a TAG or a `do` option's PROMPT is an error.
4. `{` opens **inline logic** (§6.2). Its head, up to the `:` of a text form, is code (§2.4).
   After that `:` come **text choices**: unquoted text separated by `/`, in which `{` opens
   inline logic again, up to 3 braces deep. Inline logic can't cross the end of the line.
   Inside its code parts, `|`, `?`, `#` and `//` are errors.

Note: `/` between the text choices of an inline form is the one character whose meaning depends
on where it stands in a line token; it is literal everywhere else in text. goals §2.6 names it
as its one exception.

### 2.4 Code tokens

| Token | Form |
|---|---|
| Identifier | `[A-Za-z_][A-Za-z0-9_]*`, or `@"..."` for any string, keywords included |
| Dot name | `.` then an identifier, as one token: `.kitchen`, `.wren`, `.@"end"` |
| Built-in | `@` then `[A-Za-z_][A-Za-z0-9_]*`: `@times`, `@shuffle` |
| Integer | `[0-9]+` |
| Decimal | `[0-9]+ "." [0-9]+` |
| String | `"..."` closed on the same line; escapes `\"` and `\\`; no interpolation |
| Punctuation | `( ) [ ] , : = == != < <= > >= + - * /` |

1. An identifier never starts with a digit, so `1e3` is never a name. A number that runs into a
   letter or `_` is an error, as in Zig: `1e3` and `1var` are neither a number nor a name.
2. A word written right after a `.` is part of the dot name's token, so it is never a keyword
   (goals §2.5). Paths step with dot names: `market.wren` is IDENT, DOT_NAME.
3. `@` followed by `"` starts an escaped identifier; `@` followed by a letter starts a
   built-in. Built-ins reserve no names.
4. Strings exist for code: comparisons, sound names, tag data, and the handles that name Godot
   groups (`actor "Wren"`). Text the reader sees never needs quotes and is never a string.
5. `!` on its own is not a token. `&&`, `||` and `!` are not operators.

### 2.5 Keywords

These 31 words are reserved everywhere, not only at line start. Use `@"word"` to name something
with one of them.

| Group | Words |
|---|---|
| Structure | `area` `cue` `end` `do` `say` `with` `needs` `wants` `ask` |
| Declarations | `var` `function` `routine` `extern` `enum` `character` `actor` |
| Dispatch | `on` `bark` |
| How often | `once` `again` `side` |
| Rows | `if` `else` `also` `go` `finish` |
| Conditions | `and` `or` `not` `has` `lacks` |

Event names (`talk`, `near`, `enter`, `use`, `happen`) are not keywords. They form a namespace of
their own, read only right after `on` (§8.7), as built-in names are read only after `@`. So `cue
talk` is a legal name.

`true` and `false` are not keywords either. As in Zig, they are predeclared names in the outer
scope (§3.2): any name may be read where they are, and declaring a name `true` or `false` is
an error; `@"true"` escapes them. Parsing never depends on this: `true` is read as a path like
any other name, and only name resolution makes it a truth value (goals §4.4).

### 2.6 Line length

Code lines stay within 100 columns. A line that ends in a PROSE, PROMPT or NOTE token, with
whatever code precedes it on the line, has no column limit; editors soft-wrap it. The 1024-byte
token limit (§13.1) holds. Generated files (catalogs, previews) are exempt. This is layout, not
grammar: the parser never counts columns.

### 2.7 Layout

`kreate fmt` (§11.4.1) writes a file in the one layout that this section describes, as `zig fmt`
does for Zig. It has no options. It moves spaces, line breaks and blank lines, and nothing else: the
tokens and the comments stay as they are and in their order, so a formatted file means what it
meant. A file with a syntax error isn't formatted.

1. **Lines.** Each declaration, row, option header, condition, `also:`, `else` and `end` starts a
   line of its own, as do a TAG and a NOTE, but for a function's or a branch's one text line. A
   line token stands on the line of the code that it ends (§2.2.4).
2. **Depth.** A line is indented by 4 spaces for each block it is in, the area of a cue among
   them; no tabs. An option's rows are one level deeper than its header, and the header
   (`do`, `say`) stands at the level of the rows of its cue or `ask`. An `else` stands under its
   `if` or its built-in, and an `also:` one level deeper. A TAG or a NOTE stands at the level of the
   line it belongs to; that of a header, a cue's or an option's, at the level of its rows, but an
   extern routine's NOTE at that of its `extern`.
3. **Spaces.** One space stands around `=` and each binary operator and word, after a comma and a
   colon, and after the sigil of a line token. None stands before a comma or a colon, inside
   `( )` and `[ ]`, between a name and its `(`, or after a `-` that has no left side.
4. **Breaks inside a line** of code are the writer's: one after a comma, a colon or a binary
   operator stays, and what follows it is indented one level deeper. Any other is taken out. No
   line is ever broken or wrapped, so a code line of more than 100 columns (§2.6) stays one until
   the writer breaks it.
5. **Blank lines** separate at most by one. There is none at the start of a file, before a line
   that is one level deeper than the one above it, and before an `end`. A file ends with one
   newline.
6. **Text** is kept byte for byte: a line token after its sigil and spaces (§2.2.1), with no spaces at
   its end, and the code in its `{ }` too.
7. **Comments** are kept byte for byte, without the spaces at their end. One on a line of its own is
   indented as the line after it is, and before an `end` as the block's lines are. One after code
   stays on its line, with one space before it; comments are never lined up in a column.
8. A line ends in `\n`, never `\r\n`, and a byte order mark (§2.1.7) is taken out.

Formatting a formatted file changes nothing.

Before:

```krt not-formatted
area  booth
var price=3   // coins
var open = true


cue greet once
  mara:(warm)|Good evening.
  ask
    do ?Buy a ticket
      needs coins>=price   and open
      // The core plays the sound.
      play_sound( "bell" )
      coins-price

    do ? Walk on
  end ask

end cue

end area
```

After:

```krt
area booth
    var price = 3 // coins
    var open = true

    cue greet once
        mara: (warm) | Good evening.
        ask
            do ? Buy a ticket
                needs coins >= price and open
                // The core plays the sound.
                play_sound("bell")
                coins - price

            do ? Walk on
        end ask
    end cue
end area
```

---

## 3. Stories, files, scopes and names

### 3.1 A story is a folder

```text
story/
    story.krt            the root: shared state, the goods, give and take
    harbour/             namespace `harbour`, scene harbour.tscn
        harbour.krt      Mara and her conversation
        pip.krt          Pip, split out: he speaks in all three levels
    market/              namespace `market`, scene market.tscn
        market.krt
    fair/                namespace `fair`, scene fair.tscn
        fair.krt
    story.ziggy          optional: the manifest (§3.7)
    cast.ziggy           optional: how the characters look and sound (§3.7)
    snippets.ziggy       optional: pieces of script that the editors offer (§3.7)
    tags.ziggy-schema    optional: the tags the story may use (§3.7)
    l10n/                lines.ziggy, story.pot, de.po (not part of the story)
        de/              data overlays for German (§10.1.7)
    tests/               story tests and the data they load (not part of the story)
```

1. A story is one `.krt` file, or a folder whose root holds `story.krt`. A single-file story's
   data files (§3.6) are the `.ziggy` files in its folder, so a folder with data files holds
   that one `.krt` file only; a second one there is a link error (§13.2.7).
2. Every `.krt` file in a folder shares that folder's scope. Each subfolder is a namespace
   named after it (`market.square`). No line names a file, so splitting a file or moving a
   declaration between files of one folder changes no name.
3. A subfolder of the root is a **level** (§8.9). A level's folder name matches its scene's
   file name: `fair/` and `fair.tscn`.
4. A subfolder named `l10n` is not part of the story: it holds the translation files (§10).
   Neither is a subfolder named `tests`: it holds the story tests (§11.2) and the data files
   they load.
5. A `.ziggy` file with its `.ziggy-schema` in a folder is a **data file** of that folder
   (§3.6). Unlike a `.krt` file, its stem is a name: `cards.ziggy` is `cards`. The tool files
   of §3.7 are not data files.
6. Layout convention (not a rule): a folder per level, and in it one file named after the
   folder. A character moves into a file of its own when it grows past about 200 lines, speaks
   in several levels, or gets a writer of its own.

### 3.2 The declaration tree

| Scope | Holds |
|---|---|
| Outer | `true` and `false`; the built-ins (§7), read only after `@` |
| Events | the five event names (§8.7), read only after `on` |
| Story-wide items | enums and their items (§3.5), one namespace for the whole story |
| Folder | variables, functions, routines, areas, characters, props, data files, subfolders |
| Area | the area's variables, its cues, and every named option of its cues and asks |
| Character | the character's variables, its side cues and their named options |
| Function, routine | its parameters |

1. A name is unique within its scope. Shadowing a visible name is an error: a level variable
   can't be called like a root variable, and a parameter can't be called like a variable.
2. Cues and named options share their area's scope, so two cues of one area can't both have an
   option called `look`, and neither can two `ask` blocks of one area.
3. Where a declaration is written decides its scope (goals §3.5): an area's variables belong to
   the area.

### 3.3 References

Each kind of reference has its own form, so parsing never needs declarations (goals §4.4).

| Form | Means | Example |
|---|---|---|
| `name`, `a.b` | a value: variable, input-less function, history, data | `pier.gulls`, `cards.moth.power` |
| `f(…)` | a call: a function with inputs, or a routine | `price_of(spice)`, `give(.lantern)` |
| `@f(…)` | a built-in; `@reset` takes folders by path | `@times(booth)`, `@reset(table)` |
| `go a` | an area | `go pier`, `go market.square` |
| `with p` | a side cue | `with pip.on_pier` |
| `on e(k): a or b` | the areas that answer an event | `on talk: standoff or wren_stall` |
| `mara:` before a text line | its speaker | `mara: (stern) \| You're late.` |
| `.x`, `.Enum`, `.Enum.x` | an item, all items of an enum, a qualified item | `.kitchen`, `.Room` |

### 3.4 Lookup

1. A bare name is looked up from the inside out: parameters; the enclosing area or character;
   the folder; each enclosing folder up to the root; then the outer scope. Lookup is lexical.
   A routine sees its folder and its parameters, never the area it is used from.
2. A path `a.b` starts at a name visible from here and steps into its scope: `customer.who` is the
   variable `who` of the area `customer`; `harbour.pip.wave` is the option `wave` of Pip's side cue
   in the harbour.
3. A side cue is looked up where it is written: its `needs`, rows and options see its area's or
   character's names, then its folders, never the cue it joins.
4. A reference whose form doesn't match the declaration's kind is an error: `go coins`,
   `with pier`, `price_of` without `(…)`, `profit()` for a function without inputs.

### 3.5 Enums and items

1. `enum Room: .kitchen, .stairs` declares an enum and its items. An item is written with its
   dot where it is declared too.
2. Enums and items share one namespace for the whole story, separate from every other name, so the
   cue `kitchen` and the item `.kitchen` never collide. A level may declare its own enums (`enum
   FairGoods: .lantern` in `fair/`); its item names must still be unique in the story. A clash is a
   link error naming both places.
3. A bare `.x` must name exactly one item or enum. An item name used by two enums of one
   folder is an error; across folders it is the clash of rule 2.

### 3.6 Data files

Cards, relics and other game data are written in [Ziggy](https://ziggy-lang.io), next to the
scripts that use them (goals §6). The schemas are plain Ziggy: what kreate needs to know is
said by **markers**, doc comments that start with `kreate:`, so stock Ziggy tools read, format
and check every file:

```ziggy-schema
/// kreate: enum CardKind
/// The cards of the table, by their kind.
$ = {:}Card

/// One card of the table.
struct Card {
    /// kreate: text
    /// The name printed on the card.
    name: bytes,
    power: int,
    health: int,
    /// kreate: item CardKind
    /// The card it grows into.
    grows_into: any,
    /// kreate: character
    voice: ?bytes,
}
```

```ziggy
{
    "moth": .{ .name = "Wick", .power = 1, .health = 1, .grows_into = .adder, .voice = "wick" },
    "adder": .{ .name = "Adder", .power = 1, .health = 2, .grows_into = .adder, .voice = null },
}
```

Each card is written once, as a key: the keys are the items of `CardKind` (rule 5), and
an item reads its own entry (rule 2).

```krt fragment
    | {.moth.name} fluttered against the candle.
    if kind.power > 1: keeper: | A strong one.
```

1. A file `NAME.ziggy` in a story folder, or beside a single-file story (§3.1.1), is a **data
   file**, unless it is a tool file (§3.7) or under `l10n/` or `tests/`; a language overlay
   (§10.1.7) and a test's replacement (§11.2.3) are checked against the schema of the data
   file they stand for, and need none beside them. Its schema `NAME.ziggy-schema` must
   stand beside it. `NAME` must be an identifier and not a keyword. It is a name of the folder's
   scope (§3.2), so it can't clash with another name there. No line names the file (goals
   §6.1).

   Both are read as `ziggy check` reads them, of the version that kreate pins (§20 entry 85). An
   empty document, or one with only comments, is a struct whose fields are all left out. A `\u`
   in a string takes four hex digits (`\u00e9`), and a character above U+FFFF is written as
   JSON writes it, in two halves (`\ud83d\ude00`). kreate refuses a little that Ziggy takes:
   - a string whose `\x` escapes make bytes that aren't UTF-8;
   - a string, a list, a struct or a map as a default (rule 4).
2. The data file is a read-only value. A path steps into it with dot names: into a struct's
   field, or a map's entry whose key is an identifier (`cards.moth.power`). `@field(value,
   key, …)` steps by keys worked out at run time, one step per key: an item (by its name), a
   text, or a whole number for an array, counted from 0 (§7).

   An item of an enum declared by a keyed map (rule 5) steps into its own entry the same
   way: `.moth.power` is `cards.moth.power`, and `kind.power` reads the entry of the item
   `kind` holds. The entry is always found, as the map's keys are the enum's items; the
   linker checks the field against the schema. A step into an item of any other enum, or
   into a value that isn't one item, is an error: at the link where the linker can tell,
   else at run time (§13.3.7).

   The linker checks `@field` against the schema wherever it can: a literal key (a string, a
   whole number, an item) must name a field, entry or element the schema has. A key whose
   type is an enum is proven to always find one when the struct has a field for every case
   of the enum, when the map's keys are the enum's items (`@field(cards, kind)`, rule 5), or
   when another map's shipped keys cover every item of the enum; a replacement must keep that
   coverage (rule 9). Only a key it can't prove, such as a whole number into an array, a
   text from a variable or a parameter without a type, is checked at run time (§13.3.7). The
   literal keys after such a one are checked all the same where whatever it finds has one type:
   a map's entry, an array's element, or a field of a struct whose fields share a struct. So
   the `"name"` of `@field(relics, relic, "name")` is checked, whatever `relic` is.
3. **Markers.** A marker is the first doc comment line of a field, a union, a union's case or the
   root (`$ = …`), exactly `/// kreate: KIND`; `/// kreate: KIND LIMIT` for `text` and `plural`,
   where LIMIT is a whole number: the longest the text may be, in code points, in every
   language (`/// kreate: text 16` for a card's banner; §10.1.8); `/// kreate: KIND NAME`
   for `enum` on a map and for `item`, where NAME is an enum's name; or
   `/// kreate: template NAME` and `/// kreate: template NAME LIMIT`, where NAME is a struct of
   the schema (rule 11); or `/// kreate: range 1 100`, with two whole numbers. There are eight
   kinds:

   | Marker | Stands on | Means |
   |---|---|---|
   | `kreate: text` | a `bytes` or `?bytes` field | text the reader sees, translated (rule 7) |
   | `kreate: area` | a `bytes` or `?bytes` field, or a map (`{:}T`, a field or the root) | a kreate path to an area; on a map, each key is one (rule 8) |
   | `kreate: character` | a `bytes` or `?bytes` field, or a map (`{:}T`, a field or the root) | a kreate path to a character; on a map, each key is one (rule 8) |
   | `kreate: plural` | a `[]bytes` or `?[]bytes` field | a counted name's forms, translated (rule 7) |
   | `kreate: enum` | a union whose cases have no payload, or, in an enum schema, a struct payload | a story enum: its cases (rule 5); a payload is its case's event data |
   | `kreate: enum NAME` | a map field (`{:}T`) or a root map (`$ = {:}T`) | a story enum `NAME`: the document's keys (rule 5) |
   | `kreate: item NAME` | an `any`, `?any` or `[]any` field | an item of `NAME`, or a list of them, written `.moth` (rule 5); a `?any` may hold none |
   | `kreate: template NAME` | a `bytes` or `?bytes` field | a **text template**: text the reader sees, with slots the host fills from the struct `NAME`, translated (rule 11) |
   | `kreate: range FIRST LAST` | an `int` or `?int` field, or a union's case that carries one (`damage: int`) | a whole number from FIRST to LAST, both among them, `-5` or `100` as a script writes them, the lower one first |

   A document with a number outside its field's or its case's range doesn't fit its schema, a replacement
   (§3.6.9) no more than the shipped one, so the link, `set_data` and a core that decodes the
   file itself (§11.3.4.2) all refuse it. A range stands only in the schema of a document: an
   enum schema or a tag schema has no numbers to check.

   A marker on any other type, an unknown kind, a limit on a kind other than `text`, `plural`
   and `template`, a NAME on a union or missing on a map, an `item` or a `template`, another marker
   than `range` on a union's case, a payload on a marked
   union's case outside an enum schema or one that isn't a struct, a default on a field marked
   `text`, `plural`, `template`, `area` or `character` (rule 4), a second marker, or a doc
   line that comes close
   to a marker without being one (`/// kraete: text`, `/// kreate text`) is a link error. The
   marker line is not part of the doc comment kreate uses as a note (rule 7).

   Note: Ziggy reads a doc comment on the first declaration after `$ = …` and on declarations
   nested in a struct, but not on a later top-level one. A schema with markers therefore
   declares its types inside the root struct, as above.
4. Ziggy values read as kreate values:

   | Ziggy | kreate |
   |---|---|
   | `int` | whole number; one that doesn't fit, or outside its `range` (rule 3), is an error when the file is read |
   | `float` | decimal |
   | `bool` | truth value |
   | `bytes` | text, at most 1024 bytes, never translated |
   | `bytes` marked `text` | text in the line's language (rule 7) |
   | `[]bytes` marked `plural` | a **plural text**: printed only through `@plural_of(n, forms)` (rule 7) |
   | a case of a union marked `enum`; an `any` marked `item` | a one-item set: an item (rule 5) |
   | `?any` marked `item` | a one-item set, or the empty set where the field is `null` or left out |
   | `[]any` marked `item` | a set of those items |
   | a case of an unmarked union | not a value: an error where it is reached |
   | struct, map (`{:}T`), array (`[]T`) | a data value: read with paths and `@field`; a map's or array's entries counted with `@count` |
   | `bytes` marked `area` or `character` | not a value: a reference for the host (rule 8) |
   | `bytes` marked `template` | not a value: a text template the host renders (rule 11); reaching it is a link error |
   | `null` of a `?T` field | reading it is a run-time error |
   | `any` | not readable: an error where it is reached |

   A document may leave out a `?T` field, which then reads as `null`, and a list (`[]T`) or a
   map (`{:}T`), which reads as empty: `@count` gives 0, and a list of items is the empty set.
   A `?any` marked `kreate: item NAME` that is left out or `null` holds no item: it reads as the
   empty set, as an empty list of items does, and reading it is never a run-time error. A plain
   `any` marked `item` holds one item, and `null` there is an error when the file is read.
   Ziggy accepts the same, with `?any` from KreaturaArt's fork (§20 entry 85). Any other field
   must be written unless it has a default, and so must a plural's forms (rule 7) and a map
   marked `kreate: enum NAME`, whose keys are the enum's items.

   **Defaults.** A struct field may give a default after `=`, written as in a document, as in
   KreaturaArt's fork (§20 entry 88):

   ```ziggy-schema
   struct Outcome {
       cost_gold: int = 0,
       reward: Reward = .nothing,
   }
   ```

   A document may leave that field out, and it then reads as its default: a value like one
   written there, so `outcome.cost_gold` is 0, never a `null` that fails at run time. A written
   `null` is still an error where the field isn't `?T`. A default is `null`, a truth value, a
   number, an item (`.moth`) or a union's case (`.shop(2)`) whose value is one of those: kreate
   takes no string, list, struct or map as a default, so a decode needs no memory for one
   (§11.3.4). It is checked as a written value of the field's type is, when the schema is read: a default that doesn't fit, or is outside the
   field's `range`, is a link error at the default; an item a default names is checked at the
   link, as a written one is. A default on a field marked `text`, `plural`, `template`, `area`
   or `character` is a link error, so translated texts and the host's paths stand where the
   data file writes them.

5. **Enums.** A union marked `kreate: enum` is a story enum: its cases are its items, numbered
   1, 2, 3 … in written order, in the story-wide namespace of §3.5. In a document a case is
   written `.moth`, as in kreate. A field typed with a marked union holds an item, and needs no
   marker of its own. An unmarked union (`union Rarity { common, rare }`) is plain data: its
   cases are not items, so they can't clash with the story's. An enum that data uses is
   declared in a schema; `.krt` files use it by name.

   A map marked `kreate: enum NAME` declares the enum `NAME` from its document: each key is
   an item, in written order, so a card is written once, as its key (the example above). An
   item's place in the enum is so its entry's place in the shipped map, and the Zig bindings'
   enum keeps it (§11.3.3). A key must be an identifier and not a keyword; its entry is read by path
   (`cards.moth.power`). The enum has no other declaration: a marked union or a `.krt` enum
   of the same name is a clash (§3.5.2). A field elsewhere that holds such an item is an `any`
   field marked `kreate: item NAME`, which stock Ziggy accepts for an enum literal and the
   linker checks against the enum; a keyed map may refer to its own items
   (`.grows_into = .adder`). The marker names any story enum, so a schema may also refer to a
   marked union of another schema without declaring it again (`kind: any` marked
   `kreate: item NodeKind`); stock Ziggy then checks only that the value is an enum literal.

   The numbers of items never leave the running story: a save holds items by name (§8.11.5),
   and the Zig bindings are written anew by every build (§11.3.3). So items may be added,
   removed and sorted between releases.

   A marked union may stand in several schemas, as Ziggy schemas can't import one another,
   when its cases are the same, in the same order: the linker merges the declarations into one
   enum and reports any difference at each place.

   An **enum schema** is a `NAME.ziggy-schema` with no document beside it (other than the tag
   schema, §3.7.3): its root struct has no fields and declares only marked unions and the
   structs their cases carry. It adds their enums to the story and names no value. It holds the
   names the game and the story share (§18.13):

   ```ziggy-schema
   $ = Game

   /// The names the game and the story share.
   struct Game {
       /// kreate: enum
       /// The story's own events, sent with `happen`.
       union Moment {
           attempt_begins,
           attempt_ended,
       }
   }
   ```

   **Event data.** In an enum schema, a case of a marked union may carry a struct declared
   in the root struct or in the union. The case is still an item, written `.card_sacrificed`;
   the struct's fields are the **settings** an event sent with that item carries (§8.7.7), typed by
   the schema and its markers. So the data of each moment is declared once, beside the moment:
   the linker checks every send and every answering area against it, and the Zig bindings
   type the core's `happen` with it (§11.3.3).

   ```ziggy-schema
   $ = Game

   struct Game {
       /// kreate: enum
       union Moment {
           attempt_begins,
           card_sacrificed: CardSacrificed,
       }

       /// What `happen(.card_sacrificed, spent = .moth)` carries.
       struct CardSacrificed {
           /// kreate: item CardKind
           /// The card the player spent.
           spent: any,
       }
   }
   ```
6. **Reading changes nothing.** Data may be read in `needs`, `wants`, functions, trial runs,
   dispatch and starting values (§4.2.2).
7. **Translation.** A field marked `kreate: text` holds text the reader sees. `kreate lines`
   gives it a line ID (§10.2) with the entry that holds it as its owner (`cards.moth`) and the rest
   of the field's doc comment as its note. Its bytes are literal: no inline logic, no glue. A
   newline in it (a Ziggy `\\` multiline string) is a **line break** inside one printed line,
   which the host draws (§9.1.5); the translation may break its lines elsewhere. An unmarked
   `bytes` field is data and never translated, like a quoted string (§2.4.4).

   A field marked `kreate: plural` holds a name that is counted: the source language's forms
   in CLDR order (§10.1.2), for English one and other, `.plural = ["hare", "hares"]`. It is one
   unit with one line ID, a gettext plural, and a translation gives its language's forms. A
   line prints it with `@plural_of(n, forms)`, which picks the form for the number `n` in the
   line's language: `{n} {@plural_of(n, cards.hare.plural)}` prints "2 hares", "2 Hasen",
   "2 zające". The forms are literal text, as for `kreate: text`.

   The link checks that there are as many forms as the source language has categories, English
   without a manifest; an optional field may be `null`. A replacement (rule 9) isn't held to
   it: the last form stands for one it lacks. Only `@plural_of` reads a plural text: a line
   that prints it, a `+` that joins it and a comparison are link errors where the linker knows
   the type (§6.3), and run errors elsewhere.
8. **References.** A field marked `kreate: area` or `kreate: character` holds a kreate path as a
   string (`"table.moth_dies"`). On a map, the marker makes each key such a path:
   `"map.ferry": .{ .weight = 3 }` in a table of events, `"hollis": .{ … }` in the cast
   (§3.7.2). The linker resolves it from the story's root and reports a broken one at both
   places. Only the host reads such fields: to start an area, to find a
   card's voice.
9. **Host replacement.** Between steps, or while the story idles, the host may replace a data
   file with `set_data(path, bytes)` (§11.1): a balance patch, a mod, the rules of a daily
   attempt. The new document is checked against the file's schema, its items and its paths for
   the host (rule 8) against the story; a document that fails is
   refused and the old one stays. A replacement of a map marked `kreate: enum NAME` must have
   the same keys, in any order, and a map whose shipped keys cover an enum must still cover
   it (rule 2), wherever the replacement has that map; otherwise it is refused, as items are fixed
   at link time. Its text templates are held to rule 11, as the link does. A path to anything else
   the replacement lacks, such as the entry of another map,
   is a run-time error where it is read (§13.3.7).

   A replacement is configuration, not state (§8.1): saves don't hold it, a load leaves the
   story's own in place, and a new story has none until the host supplies it. Schemas are never
   replaced.

   A data value that the state holds (`top = @field(cards.pile, 0)`) stands for its path, as in a
   save, and reads the replacement from then on. If the replacement has nothing at that path, the
   value goes as a load drops it (§8.11): a variable takes its starting value, worked out on the new
   data, a waiting use with such an argument is dropped with the asks around it, and so is a queued
   event with such a setting. `set_data` returns what it dropped. If the starting value of a
   folder's or a character's variable can't be worked out then, the replacement is refused.

   A replacement keeps the translation of each marked text that is the shipped one at its path,
   so a balance patch, which changes numbers, changes nothing of what is translated; a plural is
   the same with all its forms. The texts it changes have translations of their own in **data
   packs** (`docs/data_pack_format.md`), one per language, made from a mod's catalogs (§10.2.8),
   all in the mod's bundle (§11.4.8), and given after the document (`translate_data(path, packs)`, §11.1.9). A changed text without
   one prints untranslated. A data pack belongs to the bytes of its files, not to a build of the
   story, so a mod outlives an update of the game.
10. **Editors.** kreate's language server (§11.5) serves `.ziggy` and `.ziggy-schema` files as
    well as `.krt` files. It reports the errors of rules 3 and 11 as they are typed, and completes,
    finds and renames what the markers name. The linker reports the same errors, so a story
    is checked without it.
11. **Text templates.** A field marked `kreate: template NAME` holds a **text template**: text
    the reader sees, with **slots** the host fills each time it shows the text, such as a
    card's rules text with the damage the card deals now. `NAME` is a struct of the same
    schema, declared inside its root struct or the struct that holds the field (rule 3's
    note). Its fields are the slots: each a `bool`, `int`, `float` or `bytes`, an optional of
    one of them, or an `any` marked `kreate: item E`, where the enum `E` is declared by a keyed
    map (rule 5), or such a `?any`. Either slot may be null; the bindings give it the type `?E`
    (§11.3.3). A slot has no other marker, and its name is no keyword. The struct is
    a type only, which no value of the document has, and has at most 32 fields. A template
    stands in a data file, not in a tool file (§3.7) or an enum schema.

    ```ziggy-schema
    /// kreate: enum CardKind
    $ = {:}Card

    struct Card {
        /// kreate: text 16
        name: bytes,
        /// kreate: template CardText 80
        /// The rules text under the card's art.
        rules: bytes,

        /// What the core gives a card's rules text when it shows it.
        struct CardText {
            /// The damage the card deals now, upgrades and buffs included.
            damage: int,
            /// How many cards it draws.
            draws: int,
            /// kreate: item CardKind
            /// The card it summons, if it summons one.
            summons: ?any,
        }
    }
    ```

    ```ziggy
    {
        "owl": .{ .name = "Owl", .rules = "Deal {damage} damage. Draw {draws} {@plural(draws): card / cards}." },
        "fox": .{ .name = "Fox", .rules = "Summon a {summons.name}." },
    }
    ```

    The template is the field's text as Ziggy reads it, so a quoted string writes `\{` as
    `"\\{"` and a `\\` multiline string writes it as it stands. Each of its lines is read as
    line text (§2.3, §14.2), without glue, and may hold these inline forms only:

    | Form | Prints |
    |---|---|
    | `{slot}` | a `bool`, `int`, `float` or `bytes` slot's value (§9.5); a `bytes` slot is the host's text, never translated |
    | `{slot.field}` | for an item slot, the field of its item's entry, which must be marked `kreate: text`, in the current language |
    | `{@plural(slot): one / other}` | the form for an `int` slot (§10.1.2) |
    | `{@plural_of(slot, item.field)}` | for an `int` slot, the form of a field marked `kreate: plural` of an item slot's entry |
    | `{@field(TABLE, slot, "field")}` | for an item slot, the field of its item's entry in a grammar table (§10.1.7) |
    | `{if slot: a / b}`, `{if not slot: a / b}` | for a `bool` slot, the choice as in a line (§6.2) |
    | `{@em: text}`, `{@style(.x): text}` | the text, marked as in a line (§9.1.4) |

    Their choices may hold these forms again, up to 3 braces deep. Any other inline form is a
    link error at its place in the data file: another expression or built-in, a variation, a
    marker, a name that isn't a slot, and an item slot printed without a step, which would print
    the item's identifier. A template is trimmed and spaced as a line is (§9.1.2, §9.2), each of
    its lines by itself, and a newline in it is a line break (rule 7). A line whose forms print
    nothing goes, with its break, as a printed line does (§9.1.3), so `{if burns: Burns.}` can
    have its own line; one that is written empty stays. Printing a slot whose value is null, or
    a field that its item leaves out, is a run-time error (§13.3.11).

    `@field` is the one of scripts (§3.6.2) with fixed arguments, checked at the link. TABLE is
    the path of a data file, seen from the template's folder (§3.4.1), whose document is a map of
    structs with an entry for each item of the slot's enum. The field is a `bytes` or `?bytes`
    without a marker, as a marked one is `{slot.field}`. So a card that gives another one can say
    `Gib ihm {@field(grammar, summons, "accusative")}.` The text of the source language reads the
    story's table and a translation its language's, as lines do (§10.1.7).

    A text template is translated like a line, with the entry that holds it as its owner
    (§10.1.10). Its LIMIT holds in every language with each number slot counted as 4 code points,
    a `bool` slot as 5, each item's text at its longest in that language, a table's field at its
    longest in the language's table, a `bytes` slot as nothing, every plural form and both choices
    of an `if`. The story can't read a template: a path or `@field` that
    reaches one is a link error. The host renders it, with the values it gives for the slots,
    through the texts of the linked story, which need no story to run (§11.1.11). `kreate_data`
    decodes the field as its text (§11.3.4), so a core that decodes the cards itself still
    renders through those texts.

    A replacement (rule 9) may add, drop and change templates. Each is checked as at the link,
    its LIMIT with the items' texts that the replacement has, and a fault refuses the document at
    its place. One that is as shipped keeps its translation, and another has its own in a data
    pack, or none. The numbers a template shows come from the host, so a balance patch needs
    none.

### 3.7 Tool files

Some files at the root of a story folder, or beside a single-file story, are read by kreate's
tools and by the host, never by scripts. Each is optional. As every Ziggy file, each has its
schema beside it (`cast.ziggy-schema` beside `cast.ziggy`), and that schema is the ground
truth: stock `ziggy check` and the language server (§11.5) find it there. `kreate init` writes it
from kreate's template in [design/schemas/](schemas/).

| File | Holds | Template |
|---|---|---|
| `story.ziggy` | the **manifest**: the start area for a stand-alone reader, the languages, the option length limit | [story.ziggy-schema](schemas/story.ziggy-schema) |
| `cast.ziggy` | the **cast**: each character's portrait, colour, voice and tones | [cast.ziggy-schema](schemas/cast.ziggy-schema) |
| `snippets.ziggy` | the **snippets**: pieces of script that the writers begin from | [snippets.ziggy-schema](schemas/snippets.ziggy-schema) |
| `tags.ziggy-schema` | the **tag schema**: the tag keys the story may use, with their value types | none: the story's own |
| `l10n/lines.ziggy` | the **lock file** of line IDs (§10.2) | [lines.ziggy-schema](schemas/lines.ziggy-schema) |

A tool file's schema must hold every field of kreate's template, with the same types and
markers; it may add fields of the game's own (a cast entry's `name_plate`, a bark cooldown),
which kreate ignores and the game reads; such a field marked `kreate: text` or `kreate: plural`
is translated like any data text (§3.6.7), owned by its entry. A schema that lacks a template
field, or gives it
another type or marker, is a link error (§13.2.8). The lock file's schema is written by
`kreate lines` and holds the template's fields only.

1. **The manifest** names no story data: its `start` is a `kreate: area` reference (§3.6.8),
   `languages` lists the languages the story ships, the **source language** first, the one its
   scripts are written in; a story without a manifest, or with an empty list, is in English. A
   code is a language with an optional script and region, `de`, `de_AT` or `zh_Hant_HK`, of
   which kreate has the plural rules, decimal sign, list separator and direction (§10.5); a
   region without data of its own takes its language's. `option_length_max` limits every option
   title in code points. Story tags stay where they are (goals §2): title and author are tags at the top of
   `story.krt`.
2. **The cast** is the artists' file: a map keyed by character, as the template marks its root
   `kreate: character` (§3.6.8), so an entry is written `"hollis": .{ … }`. It lists the character's
   tones; the plugin reads the portrait, colour and voice (§12.2.5). When the cast exists, a tone
   that a script uses and the character's entry doesn't list is a link error, and so is a character
   without an entry.
3. **The tag schema** is a schema without a document: one struct whose fields are the tag keys.
   When it exists, every tag must read `KEY: VALUE` with a declared key and a value of the
   field's type, inline logic worked out (§9.4.5). A `bytes` field marked `kreate: text`
   is translated (§10.1.4). Without it, tags are free text.
4. **The lock file** is written by `kreate lines` and never edited by hand (§10.2).
5. **The snippets** are the writers' own, for what their story has again and again: a shop's
   visit, a greeting with its conditions. Each has the `title` that the editors list it as, maybe
   a `group` to list it in, and its `text`: lines of script, at most 1024 bytes as any text in
   data, best written with Ziggy's `\\` lines. The text is inserted as it is, without places to fill
   in, and moved in as far as the line it goes to. The linker reads the file against its schema
   and checks no text, since a snippet may name what isn't there yet.

   ```ziggy
   [
       .{
           .title = "Shop visit",
           .group = "Shops",
           .text =
               \\cue visit again
               \\    | Have a look around.
               \\end cue
           ,
       },
   ]
   ```
6. **Editors.** The language server (§11.5) reports the link errors of rules 2 and 3 as they are
   typed, and completes tones, tags and snippets.

---

## 4. Declarations

### 4.1 Variables

```krt fragment
var coins = 7
var carrying = .ribbon

area customer
    var who = .nobody
    var budget = 0
```

1. `var NAME = expr` declares a variable with its starting value. A line that starts with a
   name is never a declaration: it is an effect, a use or a spoken line.
2. At folder scope, a variable lives for the whole story. Its starting value is worked out
   when a new story state is made (§4.2).
3. At the top of an area (before its first cue), a variable belongs to the area. Every visit resets
   it to its starting value, worked out in written order at the visit's start, after the `go`
   settings are worked out (§8.2). Its starting value may be any expression.
4. In a character, a variable lives for the whole story (`mara.trust`). Its starting value
   follows rule 2.
5. A variable keeps the type of its starting value (§6.3).

### 4.2 Starting values

```krt
var coins = market.start_coins // a number designers tune: data (§3.6)
function days = 3 // a name that never changes: a function
function start_price = base_price(.saffron) * 2
```

1. A folder's or a character's variable gets its starting value when a **new story state** is
   made: a new game, a fresh story test (§11.2), or a `@reset` of its folder (§8.12).
2. A starting value may read literals, items, sets, data (§3.6) and functions. It may not reach
   a variable, a history, an extern function (§4.4.7), a variation (`@stopping`, `@cycle`,
   `@shuffle`, `@once`, which keep state, §8.1.6), or a built-in that reads the run, a **run
   built-in**:
   `@turns()`, `@times`, `@this_visit`, `@picks_since`, `@choice_count()`, `@random` and
   `@random_item`. The linker checks what each starting value can reach; an error names what
   it reached and where: "`coins` calls `price_of`, which reads the variable `day`
   (02_market_days/02_market_days.krt:42)".
3. Working out a starting value is bounded: at most 65 536 evaluation steps and the function
   depth limit (§13.1). Going over is a run-time error (§13.3), since data may change what a
   starting value works out.
4. A starting value reads the data in place when the state is made: a data file the host
   replaces later (§3.6.9) changes no variable, but one that holds a data value the replacement
   lacks.
5. An area's variables are worked out at each visit's start instead, and may read anything
   (§4.1.3).
6. kreate has no constants. A name whose value never changes is a function without inputs
   (`function days = 3`, §4.4.5), named like every other name (§18.14). A number that
   designers or the game should change is data (`market.start_coins` in
   [02_market_days/](../samples/02_market_days/02_market_days.krt)).

### 4.3 Enums

```krt
enum Lamp: .dark, .lit, .bright
enum Tide: .low = 1, .rising = 2, .high = 3, .falling = 4
```

1. Items without a value are numbered 1, 2, 3 … in written order, as in ink. A written value
   may be negative.
2. Duplicate values or item names in one enum are an error. An enum has at most 1024 items.
3. An enum is not a variable. `var lamp = .dark` declares the variable separately.
4. An enum's items can be a story's own events: `enum Moment: .fireworks` is answered with
   `on happen(.fireworks): …` (§8.7).
5. A union of a data file's schema marked `/// kreate: enum` is an enum too, and so is a map
   marked `/// kreate: enum NAME`, whose keys are its items (§3.6.5).

### 4.4 Functions

```krt
function price_of(spice) = base_price(spice) + day + @int(weather_mood * 2)

function coin_text(n)
    if n == 0: | no coins
    else: | {@plural(n): one coin / {n} coins}
end function

function stall_name = | Wren's Spice Stall
```

1. A **one-line function** is `function NAME [params] = VALUE`.
2. A **table function** is a list of `if C: VALUE` / `else if C: VALUE` lines that must end in
   `else: VALUE`, closed by `end function`. Its value is the first line whose condition holds.
3. A VALUE is an expression or a **text line** (`| …`). A text line is worked out like a
   printed line, inline logic included, and translated like one (§10.1).
4. A function gives back a value and changes nothing: it prints nothing, calls no routine and
   sets no variable. Using a routine inside a function is an error. So a function is safe
   inside `needs`, `wants`, conditions and dispatch (§8.7).
5. A function declared without `( … )` has no inputs and is read like a variable (`profit`),
   worked out each time it is read. One declared with `( … )` is called with `( … )`.
6. Functions may call themselves (`triangle`), up to the depth limit (§13.1).
7. An **extern function** is bound by the game (§11.1): `extern function hp = 80`,
   `extern function has_relic(relic: .RelicId) = false`, or the table form closed by `end function`. Its
   written value is the **fallback**, worked out when the host doesn't bind it.
   1. A bound extern function receives its arguments and returns a value. The host promises
      that it changes nothing, so it is allowed wherever a function is: in `needs`, `wants`,
      conditions, trial runs and dispatch.
   2. A returned value of another type than the fallback's is a run-time error (§13.3).
   3. It is worked out each time it is read, never cached: a condition reads the game as it
      is now.

   ```krt
   extern function hp = 80
   extern function has_relic(relic: .RelicId) = false
   ```

### 4.5 Routines

```krt
routine weigh(measures)
    | I weighed out {measures} {@plural(measures): measure / measures} on the brass scale.
end routine

extern routine give(what)
    carrying + what
end routine

extern routine play_sound(name: text)
```

1. A routine is a named list of rows (§5), closed by `end routine`. It is always used with
   `( … )`, as a row: `weigh(2)`, `check_stock()`. Its parentheses may be left out where it is
   declared, when it has no parameters.
2. Its rows run as if they were written where it is used. A move row in it ends the routine **and**
   the cue or option that used it (ink's `->-> sold_out`).
3. Routines may use other routines, up to a depth of 8, but never themselves, directly or
   through others.
4. Parameters are values: assigning to one is an error.
5. An **extern routine** is bound by the game (§11). It has two forms:
   1. the header alone, `extern routine play_sound(name: text)`, declares it with no fallback: when
      the host doesn't bind it, using it does nothing;
   2. the header with rows and `end routine` gives it a fallback: when the host doesn't bind
      it, its rows run.

   After the header (its `@wait` word, rule 7, and its notes), the next token decides: a row
   start (PROSE, TAG, an identifier, a built-in, `go`, `finish`, `if`) means a body; a
   declaration keyword (`var`, `enum`, `function`, `extern`, `routine`, `area`,
   `character`, `actor`, `on`) or the end of the file means none. No row starts with a
   declaration keyword, so the two sets are disjoint and one token decides (§15). An `end
   routine` right after the header (a body with no rows) is an error: write the header alone.
6. A bound extern routine receives its arguments and returns nothing. It may change variables
   during the call (`set_value`, §11.1); the next row reads the new value. Extern routines
   never run during a trial run (§8.7.3), since functions can't use routines, so a trial run
   stays free of side effects.
7. A **waiting** extern routine has the word `@wait` after its parameters:
   `extern routine fight(foe: .Foe) @wait`. When the host binds it, a use delivers the host call and
   the run **waits** until the host calls `resume()` (§8.6.4), as an `ask` waits for a pick.
   Meanwhile the host may play a fight, show a screen or finish an animation, and set variables
   with `set_value`. Unbound, it runs its rows, if any, and doesn't wait.
   1. After the parameters, a built-in that isn't followed by `(` or `:` is the header word; one
      followed by `(` or `:` starts the body (§15). Only `@wait` may stand there.
   2. A waiting use stands as a row of a cue, an option or an `ask` option, as `ask` does: never in
      a routine, never in a branch of a row group (§5.4).

   ```krt
   extern routine fight(foe: .Foe) @wait
   extern routine choose_card(purpose: .Purpose) @wait
   ```
8. **Typed parameters.** A parameter of a routine or a function, extern or not, may name its
   type after a `:`, an enum or one of four words: `function card_count(kind: .CardKind, n: int)`,
   `extern routine apply(outcome: .OutcomeId) @wait`, `extern routine play_sound(name: text)`.

   | Type | An argument is |
   |---|---|
   | `.Enum` | one item of that enum |
   | `int` | a whole number, `int(1, 999)` one from 1 to 999 (rule 4) |
   | `float` | a decimal: `1.0`, not `1`, which `@float` converts |
   | `bool` | `true` or `false` |
   | `text` | a text |

   1. The linker checks a literal (`apply(.pay_tol)` and `play_sound(3)` are errors) and an
      argument whose type it knows; any other argument is checked at the call, where one of
      another type is a run-time error (§13.3.1).
   2. The four words are types only there: `text` is a name anywhere else, a parameter's too.
   3. A parameter's type is the only one a script declares (goals, Departures from Zig), and
      it is optional. On an extern it is the contract with the host: the generated bindings
      (§11.3.3) give the host a function of the same types, so there every parameter needs one.
   4. An `int` may have a **range**: `extern routine lose_hp(amount: int(1, 999))` takes a whole
      number from 1 to 999, both ends among them. Each end is a number as it is written, `-5` or
      `999`, the lower one first; a range of one number is one. A literal outside it is a link
      error, `lose_hp(-25)`, and so is a range with nothing in it. Any other value is checked at
      the call, before the routine or the function runs, where one outside is a run-time error
      (§13.3.1), so a host never sees it. No other type has a range.

### 4.6 Areas

```krt fragment
area customer
    var who = .nobody
    var offer = price_of(.pepper)
    cue greet
        ...
    end cue
end area

area next_customer @shuffle
area oskar_calls bark @shuffle
```

1. An area holds its variables, then its cues, in order (§8.4.3). It closes with `end area`.
2. `bark` after the name makes a **bark area** (§8.8).
3. `@shuffle` after the name (and after `bark`) makes a **shuffled area**: its playable cues play in
   a shuffled order (§8.4.4). `@event` makes an **event area**: once a pick's rows end without a
   move, the run ends, as at `finish` (§8.5.6.3), so no choice of an event needs a `finish` of its
   own. `@event` stands alone: not with `bark`, not with `@shuffle`. No other built-in may stand
   there.
4. An area is reached by `go` (§5.5), by an `on` line (§8.7), or by the host's `start` (§11).

### 4.7 Cues

```krt fragment
cue booth again
    | A clerk sat behind the glass of the ticket booth{if @times(booth) > 1: , still}.
    do ? Knock on the glass
        ...
end cue
```

A cue has this shape, in this order. Every part but the first and the last line may be left out.

| Part | Form |
|---|---|
| Header | `cue NAME [once \| again \| side [again]]` |
| Requirements | `needs CONDITION`, one per line; all must hold |
| Rows | text, spoken lines, tags, effects, uses, moves, row groups, `ask` (§5) |
| Options and joins | `do` or `say` options (§4.8) and `with` lines (rule 5) |
| Closer | `end cue` |

1. The word after the name says how often the cue's **rows** run (its text): none, once per visit;
   `once`, once in the story; `again`, every time it plays. Its options keep their own words (§8.3),
   so a `once` cue with options keeps offering its options after its rows have run. A cue with no
   rows has none due.
2. `side` makes a **side cue**: it never plays on its own; it joins the cues whose `with` lines name
   it (§8.5). A side cue's rows run once per visit; `side again` runs them on every step.
3. A cue's name, read as a value, is its history (§6.5).
4. A cue in a character block must be a `side` cue.
5. `with PATH { , PATH }` names side cues that join this cue. It stands among the options: the
   joined options are offered where the `with` line stands, and the joined text follows the cue's
   own text. A `with` line ends the option before it, as `do` and `say` do. Each side cue
   joins a cue once, and only a cue that plays has `with` lines, a side cue has none. A side
   cue that no `with` names is an error.

### 4.8 Options

```krt fragment
    do wander once ? Walk along the pier first
        go pier

    say ? 'The gulls seem restless.'
        needs harbour.wander
        | 'They always are,' she said, 'before the last boat.'

    do bought_lantern again ? Buy a lantern for {lantern_price} {@plural(lantern_price): coin / coins}
        wants coins >= lantern_price
        else: fenn: (gentle) | You're short, love. Haggle, or come back richer.
        coins - lantern_price
        give(.lantern)

    do
        | There was nothing more to see out here.
        go harbour
```

An option is `do` or `say`, then an optional name, an optional `once` or `again`, a title (a
PROMPT and the TAG and NOTE lines after it), its `needs` and `wants` lines in any order, an
optional refusal after them, and its rows.

1. `do`: the title shows in the menu only. Use it for actions.
2. `say`: the title shows in the menu and is printed when picked, as the player's line. A
   final `\` on the title glues it to the next text. A `say` without a title is an error.
3. How often it is offered: no word, once per visit to its area; `once`, once in the story;
   `again`, every time (§8.3).
4. A name (`do wander ?`) makes the option part of its area's (or character's) scope:
   `harbour.wander` is its history.
5. `needs C` hides the option while `C` doesn't hold.
6. `wants C` shows the option **greyed** while `C` doesn't hold: the game receives it with
   `available = false`. A pick of a greyed option plays only its **refusal**, the one
   `else: ROW` (with its `also:` rows) right after the `needs` and `wants` lines; with no
   refusal the game refuses the pick (§8.5.6). An `else:` there without a `wants` is an error.
7. A `do` option without a title is a **fallback**: never offered, taken by itself only when no
   option is shown at all; greyed options count as shown (§8.5.5.2). A fallback can't have
   `wants`.
8. Each `do`, `say` or `with` line at the cue's level ends the previous option, and `end cue` closes
   the last one. Option headers are separators like `else` (goals §3.6). Inside an `ask` block
   (§5.8), `do` and `say` end the previous option of that block, and `end ask` closes the last one.

### 4.9 Characters

```krt
character hilde
    | Old Hilde
    /// Old-fashioned and polite, a little dry. In German she says "Sie" to the player.
    actor "Hilde"
    on talk: hilde_stall
end character
```

1. `character NAME` at folder scope, then a required **name line** (`| Old Hilde`: the on-screen
   name, translated like any line), its tags and notes, an optional `actor` line, then `var` lines
   and answers (`on`), then side cues, then `end character`.
2. A NOTE right after the name line is the character's note: the tools copy it into every
   translation unit of a line the character speaks (§10.4).
3. `actor STRING` names the Godot group whose one node is this character's body (§12.2). At
   most one. A character without it is **offstage**: its lines show in the dialog box, with no
   bubble, animation or positional voice.
4. `mara` alone is not a value. A character is named in spoken lines (`mara:`), paths
   (`mara.trust`, `pip.on_pier`) and answer keys (`on talk(harbour.pip)`).
5. Tones are free names (§5.2); the character declares none.
6. A character is declared in the folder of the level it belongs to. One that speaks in several
   levels may stay there or go to the root; other levels name it by path (`harbour.pip`).

### 4.10 Props

```krt
actor gate "MarketGate"
on enter(gate): standoff or square
```

1. `actor NAME STRING` at folder scope declares a **prop**: a node the story can name that
   never speaks (a gate, a sign, a notice board). Its name lives in the folder's scope.
2. A prop is not a value; only `on` keys name it.
3. A handle (the STRING of a character's or a prop's `actor`) is 1 to 64 bytes of
   `[A-Za-z0-9_]`, unique among all actors of the story, compared byte for byte, never
   translated.

### 4.11 Answers

```krt
character wren
    | Wren
    actor "Wren"
    on talk: standoff or wren_stall
    on use(.herring): wren_herring
end character

on enter(gate): standoff or square // a prop, at folder scope
on happen(.fireworks): fireworks_show // a story's own event, at folder scope
on talk(harbour.pip): pip_at_fair // a visiting character, in fair/
```

`on EVENT [ "(" KEY ")" ] ":" AREA { or AREA }` names the areas that may answer an event, in
priority order (§8.7).

1. Inside a character block, the subject is that character. The key may name an item
   (`.herring`) or an enum (`.Goods`: any of its items).
2. At folder scope, the key names a prop (`(gate)`, `(board, .lantern)`), an item for `happen`
   (`(.fireworks)`), or a character declared in another level (`(harbour.pip)`, §8.9). A
   folder-scope line naming a character of the same folder is an error ("write it in character
   wren"). At the root, a line naming a character is an error.
3. One line per event and key per character and per level, a level folder with its subfolders or
   the root's own files; for a prop, whose lines apply in every level (§8.9.3), one in the whole
   story. At most 16 areas per line, each once.
4. An `on` line names only bark areas or only other areas.

---

## 5. Rows

Rows are the body of a cue, an option, an `ask` option and a routine. They run top to bottom.

| Row | Form | Example |
|---|---|---|
| Text | a run of PROSE lines, each with its TAG and NOTE lines | `\| The planks were slick.` |
| Spoken | `PATH ":" [ "(" TONE ")" ] PROSE` | `wren: (sharp) \| So say it.` |
| Tag | a TAG not after text | `# scene: morning` |
| Effect | `path = expr`, `path + term`, `path - term` | `coins + offer` |
| Use | `path(args)`, `@builtin(args)` | `weigh(2)`, `@seed_random(7)` |
| Move | `go PATH[(name = expr, …)]`, `finish` | `go customer(who = .ned)` |
| Conditional | `if C: ROW` { `else if C: ROW` } [ `else: ROW` ] | `if offer >= 8: x = who` |
| Variation | `@stopping: ROW` { `else: ROW` }, likewise `@cycle` `@shuffle` `@once` | §5.7 |
| Ask | `ask` OPTION { OPTION } `end ask` | §5.8 |

### 5.1 Text, tags and notes

1. Each PROSE line prints one output line (§9.1). Adjacent PROSE lines form one text row
   (goals §2.2); a blank line or comment between them doesn't end it. A branch of a
   conditional or variation row is the exception: it holds one PROSE line (§5.6).
2. A TAG after a PROSE line or spoken line belongs to that line. A TAG after a title belongs to
   the option. A TAG anywhere else belongs to the next printed line. The `#` lines at the top
   of `story.krt` (or the single file) are the story's tags.
3. One tag per line: ink's `# a # b` becomes two lines.
4. A NOTE belongs to the line or header just above it: a text line, a spoken line, a title, a
   function's value, a character's name line, a cue header, an extern routine's header. NOTE lines
   among the story tags belong to the story.

### 5.2 Spoken lines

1. A spoken line is a path to a character, `:`, an optional tone in parentheses, and one PROSE line
   with its tags and notes: `mara: (stern) | You're late.`. A PROSE line without a head is
   narration.
2. A tone is any name. The link collects the tones each character uses, at most 16 per character;
   with a cast file (§3.7.2), each must be one of the character's tones there. The dock lists them
   and marks a tone whose node has no animation of that name (§12.5). A tone is an identifier, so it
   can't be one of the 31 keywords: `(bark)` is a syntax error, and its diagnostic suggests
   `(@"bark")` or another word.
3. A `|` line after a spoken line is narration again; each spoken line names its speaker.
4. A spoken line may be a branch (`if c: mara: | …`) or a variation choice.
5. The speaker is a path like any other: in the fair, Pip is `harbour.pip: (eager) | …`.
6. A `say` title is the player's line and has no speaker.
7. Glue between two speakers' lines of one step is a run-time error (§9.3.3).

### 5.3 Effects

1. `x = v` sets the variable `x`. `x + v` and `x - v` mean `x = x + v` and `x = x - v`, with the
   operators of §6.4 (a number, a text, or a set of items: `carrying + .oil_can`).
2. In `x + v` and `x - v`, `v` is one term (a product): `stock - price - 1` is an error;
   write `stock = stock - price - 1`.
3. The target must be a variable: of the folder, the current area, a character, or another
   area by path. Assigning to a parameter, a function or a history is an error.
4. The new value must have the variable's type (§6.3).

### 5.4 Uses

`name(args)` as a row runs a routine; `@name(args)` runs a built-in routine (`@seed_random`,
`@reset`). Using a function as a row is an error: it would change nothing.

A use of a bound waiting extern routine (§4.5.7) makes the run wait for the host (§8.6.4). Such a
**waiting use** is a row of a cue, an option or an `ask` option, never a row of a routine or a
branch of a row group: the run can only wait where a save can name the place (§8.11).

### 5.5 Moves

1. `go A` makes `A` the current area and starts a new visit there (§8.2). Settings in
   parentheses name `A`'s variables and set them after the reset:
   `go customer(who = .pip, budget = 4)`. Their values are worked out before the move, in the
   area being left. `go` to the current area is a new visit too.
2. `finish` ends the run (§8.10).
3. A move ends the cue, the option, every `ask` waiting in it, and every routine that is running.
   Rows after it in the same body are unreachable; a move that isn't the last row of its body is an
   error unless it is inside a conditional or variation row.
4. There is no jump to a cue: a cue that only one option leads to is written in that option, or in
   an `ask`.

### 5.6 Conditional rows and `also:`

```krt fragment
    if day == 1: | The first morning of the fair.
    else if day == days: | The last morning.
    else: | Day {day}. The sign swung in the breeze.

    if mara.trust >= 1: mara: (warm) | Glad it's you.
        also: mara.trust + 1
```

1. A branch holds one row plus up to three `also: ROW` lines, all under one condition worked
   out once. A branch never holds another conditional, variation or `ask`. A branch that needs
   more is a routine.
2. A text branch is **one** PROSE line (or one spoken line), with its TAG and NOTE lines. The
   next PROSE line is a row of its own and always runs.
3. The conditions are worked out when the row is reached, in order; only the first branch whose
   condition holds runs.
4. Two separate `if` rows are separate: each works out its condition.
5. Newlines are not grammar, so a long condition may wrap, and the row may start on the next
   line after the `:`.

### 5.7 Variation rows

```krt fragment
    @stopping: | The square was still empty.
    else: | A few early stalls were already open.
    else: | The square was full before I had even unpacked.
```

Each `else:` adds the next choice. Each variation site keeps a counter for the whole story,
shared by all languages; it goes up each time the row is reached.

| Built-in | Shows |
|---|---|
| `@stopping` | the choices in turn, then the last one forever |
| `@cycle` | the choices in turn, round and round |
| `@shuffle` | every choice once per round, a new order each round, never twice in a row |
| `@once` | the choices in turn, then nothing |

A variation row holds one branch per choice (§5.6), and a text choice is one PROSE line with
its tags.

### 5.8 Ask

```krt fragment
cue face_off once
    needs feud >= 3
    oskar: (booming) | Go on. Whose stall is the better one?
    ask
        do ? Side with Wren
            sided = .wren
            oskar: (sulking) | Fine. See if she'll fillet your supper.
        do ? Stay out of it
            sided = .neither
    end ask
    | Old Hilde pushed between them with a tray of buns.
    feud = 0
end cue
```

1. `ask … end ask` is a row of a cue, an option or an `ask` option, never of a routine. It holds one
   or more options (§4.8) and nothing else; no `with` line.
2. When the row is reached, its options are collected as in §8.5.5 and offered at once. After
   the picked option's rows, play goes on after `end ask`: the gather, as in ink.
3. With no titled option collected (greyed ones count), a fallback is taken; with none, the
   `ask` is skipped and play goes on after `end ask` (§8.5.5).
4. A move inside ends everything, the `ask` and what holds it included.
5. Options inside an `ask` belong to the scope that holds the cue (`fenn_stall.promised_wave`), and
   their lifetimes count visits of that area (§8.3).
6. Asks nest up to 8 deep.
7. A question asked from two places is written twice, each copy guarded against the other's
   history (`needs not coll_tent.asked_white`).

### 5.9 Row boundaries

No terminator ends a row (goals §4.7). Rows start with PROSE, TAG, NOTE, an identifier, a built-in,
or one of `go finish if ask`; inside a cue body also `do say with`, and `end`. Expressions continue
only with an operator, `(`, a dot name, `and`, `or`, `has` or `lacks`. No row starts with `-`, `(`,
a dot name or `[`, so `coins + offer` followed by `stock - 1` splits in one place only. `else` and
`also` continue a group; they can't start a row of their own.

---

## 6. Expressions and values

### 6.1 Precedence

From loosest to tightest. All binary operators are left-associative.

| Level | Operators |
|---|---|
| 1 | `or` |
| 2 | `and` |
| 3 | `not` (prefix) |
| 4 | `==` `!=` `<` `<=` `>` `>=` `has` `lacks` (non-associative: `a < b < c` is an error) |
| 5 | `+` `-` |
| 6 | `*` `/` |
| 7 | `-` (prefix) |
| 8 | primary: literal, item, set, `(expr)`, `path`, `path(args)`, `@builtin(args)` |

Note: `not` binds looser than comparisons, as in Python, so `not x == y` means
`not (x == y)`. Remainder is the built-in `@mod(a, b)`.

### 6.2 Inline logic

Inside `{ }` in a PROSE, PROMPT or TAG token:

| Form | Prints |
|---|---|
| `{expr}` | the value of `expr` (§9.5) |
| `{if c: a / b}` | text `a` if `c` holds, else `b`; with no `/ b`, nothing |
| `{@stopping: a / b / c}` | as the variation rows of §5.7; likewise the other three |
| `{@plural(n): one / other}` | the form for the number `n` (§10.1) |
| `{@em: text}` | `text`, marked for emphasis for the host |
| `{@style(.x): text}` | `text`, marked with the style `.x` for the host (§9.1.4) |
| `{@pause(seconds)}` | nothing; a pause for the host at that place |

1. Built-ins come in three classes. A **value** built-in always takes `( )`, even when empty,
   and is an expression: `{@times(booth)}`. A **text form** takes `:` and the text choices
   after it, and `( )` only when it has inputs: `{@em: tragedy}`, `{@plural(n): … / …}`. A
   **marker** takes `( )` and no `:`, and prints nothing: `{@pause(0.5)}`. After `{` and a
   built-in with its arguments, `:` decides that it is a text form. A built-in in inline
   logic always has `( )`, `:` or both: `{@em}` is a syntax error.
2. Text choices are unquoted and trimmed at both ends. Write the line as it reads; the spacing
   rule of §9.2 removes the space an empty form leaves.
3. A choice may hold inline logic again, up to 3 braces deep: `{if c: {name_of(who)} waved}`.
4. Each inline form is its own site, with its own counter.

### 6.3 Types

Values are dynamically typed at run time. Each variable keeps its starting value's type. A
parameter may name its type (§4.5.8); a script declares no other.

| Type | Values |
|---|---|
| whole number | 32-bit signed integers, as in ink |
| decimal | 32-bit floats, as in ink |
| truth value | `true`, `false` |
| text | immutable text |
| item set | a set of items, of one enum or several: `.x`, `.Enum` (all its items), `[]` |
| plural text | a data field marked `kreate: plural` (§3.6.7), printed only by `@plural_of` |
| data | a struct, map or array of a data file (§3.6), read with paths and `@field`; maps and arrays also with `@count` |

The universe of a set operation is always written where it is used (`.Clue - known`,
`@item(.Tide, n)`), never taken from a value.

### 6.4 Operators

| Operator | Operands | Result |
|---|---|---|
| `+ - * /` | whole, whole | whole; `/` truncates toward zero, as in ink |
| `+ - * /` | numbers, at least one decimal | decimal |
| `+` | text with anything | text; the other side converts to text (§9.5) |
| `+` | set, set | union |
| `-` | set, set | difference |
| `+` `-` | set, whole | each item moved by n within its enum; no neighbour, dropped |
| `== !=` | same types; numbers compare numerically | truth value |
| `< <= > >=` | numbers; or sets, as in ink (below) | truth value |
| `has` | set, set | `true` if the left set holds every item of the right |
| `has` | text, text | `true` if the left contains the right |
| `lacks` | as `has` | `not (a has b)` |
| `and or not` | truth values | truth value; `and` and `or` short-circuit |
| `-` (prefix) | number | negation |

Sets compare by item values, as ink's lists: `a < b` when every item of `a` is below every item
of `b`; `a <= b` when `@highest(a) <= @highest(b)` and `@lowest(a) <= @lowest(b)`; `>` and `>=`
mirror them. A comparison with an empty set is `false`.

Whole numbers wrap past the ends of 32 bits, as ink's do: `2147483647 + 1` is `-2147483648`, and
nothing reports it.

Errors: any other combination of types, division by zero, and a condition or operand of `and`,
`or` or `not` that isn't a truth value. There is no truthiness: write `known != []`. The linker
reports those it can tell from the types it knows (§13.2.3.9); the rest are run-time errors
(§13.3.1).

### 6.5 Histories and counts

```krt fragment
    needs pier.gulls                        // true once the reader watched the gulls
    needs @times(rail) > 1                  // the rail cue played twice or more
    needs @this_visit(haggled) < 2          // haggled at most once in this visit
    if @picks_since(talk_mara) > 2: …       // more than two picks since this conversation began
```

1. A cue's, option's or area's name, read as a value, is `true` once it has played, been picked or
   been visited, else `false`.
2. `@times(x)`: for a cue, how often it played, every time counted, including a time it only offered
   its options and the time in progress; for an option, how often it was picked; for an area, how
   many visits it had, the current one included.
3. `@this_visit(x)`: for a cue or option, how often it played or was picked in the latest visit of
   its own area (the area it is written in; for an `ask` option, the area of its cue; for a
   character's side cue and its options, the area it joined last). `@this_visit` of an area is an
   error: it would always be 1.
4. `@picks_since(x)`: for a cue or option, the number of picks since it last played: 0 while it
   plays and until the next pick, -1 if it never played; for an area, the picks since its latest
   visit began.
5. Reading a cue's, option's or area's bare name inside itself is an error (it is always `true`
   there). `@picks_since(x)` inside cue `x` (except in its `needs`) or in the rows of option `x` is
   an error; in `x`'s title it is allowed.
6. A refused pick of a greyed option (§8.5.6) is no pick of that option: its history doesn't
   change. It is a pick of the story: `@turns()` and every `@picks_since` count it.
7. Histories are read-only.

---

## 7. Built-ins

Every `@name` is a built-in. None reserves a name. There are three classes (§6.2): values
take `( )`, even when empty; text forms take `:` and `( )` only with inputs; markers take
`( )`, no `:`, and print nothing.

Values:

| Name | Result |
|---|---|
| `@turns()` | the number of picks so far |
| `@choice_count()` | the number of options collected before this one (§8.5.5) |
| `@random(lo, hi)` | a uniform whole number in `lo..hi`, inclusive |
| `@min(a, b)`, `@max(a, b)` | the smaller or larger number |
| `@mod(a, b)` | the remainder of whole numbers, as Zig's `@mod`; `b` must be positive |
| `@int(x)` | decimal to whole, truncating |
| `@floor(x)` | decimal rounded down, as a decimal |
| `@float(x)` | whole to decimal |
| `@count(s)` | the number of items in `s`; of a data map or array, its entries |
| `@lowest(s)`, `@highest(s)` | the lowest or highest item of `s`, as a set (`[]` if empty) |
| `@range(s, lo, hi)` | the items of `s` with values in `lo..hi` (numbers or one-item sets) |
| `@random_item(s)` | a uniformly chosen one-item subset of `s` (`[]` if `s` is empty) |
| `@value(x)` | the value of a one-item set; an error otherwise |
| `@item(.Enum, n)` | the item of that enum with value `n`, or `[]` if there is none |
| `@times(x)`, `@this_visit(x)`, `@picks_since(x)` | histories (§6.5) |
| `@plural_of(n, forms)` | the form of the plural text `forms` (§3.6.7) for the number `n`, in the line's language |
| `@field(v, key, …)` | the entry of the data value `v` for each key in turn: a struct field or map entry by an item's name or a text, an array element by a whole number from 0 (§3.6.2); a missing one is a run-time error |

Routines (used as rows):

| Name | Does |
|---|---|
| `@seed_random(n)` | reseeds every random stream (§8.13) |
| `@reset(folder, …)` | resets the state under the named folders (§8.12) |

Text forms (inline, and the variation words also as rows):

| Name | Form |
|---|---|
| `@stopping`, `@cycle`, `@shuffle`, `@once` | variations (§5.7, §6.2) |
| `@plural(n)` | `{@plural(n): one / other}` (§10.1) |
| `@em` | `{@em: text}` |
| `@style(.x)` | `{@style(.shake): text}`: the item names the style, from any enum |

Markers (inline only):

| Name | Form |
|---|---|
| `@pause(seconds)` | `{@pause(0.5)}`: a pause for the host there; prints nothing |

Note: ink's `LIST_ALL(x)` and `LIST_INVERT(x)` are `.Enum` and `.Enum - x`.

---

## 8. Runtime model

### 8.1 State

The story's state is exactly this, and saving a story saves exactly this:

1. every variable: of folders, of areas, of characters;
2. the current area, whether a run is active, and per area its visit number and, in a shuffled
   area (§8.4.4), its round: the cues left in it in their order, and the cue it took last;
3. per cue: its count, the pick number at which it last played, and the visit (area and visit
   number) in which it last played, with its count in that visit, and whether its rows have run in
   that visit;
4. per option: its count, its last pick number, and the visit of its last pick with its count
   in that visit;
5. per side cue: the visit in which its rows last ran;
6. per variation site (row or inline form): its counter and its shuffle order;
7. the waiting asks of the run, at most 8, and its waiting use, if any, in the saved form of
   §8.11, the cues that played in the step they interrupt (§8.4.1.4), and, while a cue's menu or
   its side cue's rows wait, that cue and the side cues that have joined it (§8.5.4);
8. the queue of events waiting for the run to end, each with its settings (§8.7);
9. the pick number (`@turns()`) and one random stream per area (§8.13).

The current level (§8.9) and the host's data replacements (§3.6.9) are not state: the host
sets them again after a load.

### 8.2 Runs and visits

1. The story **idles** until the host starts a **run**: by an event (§8.7), by `start(area,
   settings)` (§11), or, in a stand-alone reader, at the manifest's `start` (§3.7.1), else at
   the first area written. In a folder story that is the first area of `story.krt`; with none
   there, a stand-alone reader needs a start area named.
2. A **visit** is one stay in one area. It begins when an answered event, a bark, `start` or
   `go` enters the area, and ends when the run leaves it. Starting a visit:
   1. `go`'s or `start`'s settings are worked out, in the area being left;
   2. the area becomes the current area (not for a bark, §8.8), and its visit number goes up
      by one;
   3. its variables are reset to their starting values, worked out in written order;
   4. the settings are applied.
3. A run ends at `finish`, when nothing is left to show (§8.10), or when the host stops it.
   The story then idles with all its state.

### 8.3 How often

1. A cue's rows run **once per visit** to its area, unless the cue says `once` (once in the story)
   or `again` (every time it plays).
2. An option is offered **once per visit** to its area, unless it says `once` (once in the
   story) or `again` (every time). "Once" means until it is picked: an option offered and not
   picked stays.
3. A side cue's rows run once per visit, or on every step with `side again`. Its options follow
   rule 2. A side cue in an area counts that area's visits; a side cue in a character has no area,
   so it counts the visits of the area it joins.
4. The visit an option counts is the latest visit of the area it belongs to (§5.8 rule 5).

### 8.4 Playable cues and playing

1. A cue is **playable** when all of these hold:
   1. it is in the area that plays (the current area, or the bark area, §8.8) and is not a `side`
      cue;
   2. every `needs` line holds;
   3. it has **something to show**: its rows are due (rule 8.3.1), or at least one of its
      options or joined options would be collected (§8.5.5), a fallback or a greyed option
      included: a greyed option counts as shown;
   4. it has not played yet in the current step. A step that an `ask` or a waiting use interrupts
      goes on after the pick or `resume` (§8.6): the cues that played before it stay played.
2. Rows count as something to show whatever they hold: a cue of only rows, such as
   `@seed_random(42)` or a world tick, has something to show while its rows are due. A cue with no
   rows has none due.
3. **Playing** takes the first playable cue, in the order the cues are written.
4. In a shuffled area (`@shuffle`), the cues play in a shuffled order, from the area's own random
   stream (§8.13): each round takes every playable cue once in a new random order, skipping cues
   that are not playable when their turn comes, and never takes the same cue twice in a row across
   rounds.
5. `needs` and `wants` lines are worked out when needed, in written order, and must not print
   or change anything; functions guarantee that (§4.4).

### 8.5 A step

A run runs in **steps**. A step ends at a pick, or when the run ends.

1. **Find the cue** (§8.4). If no cue is playable, the run has **run out**: it ends quietly, and the
   debugger log names the area (§8.10).
2. **Play the cue.** Its count goes up by one and its last pick is set to the current pick number.
   If its rows are due, they run top to bottom; an `ask` among them waits for a pick, a waiting use
   for the host (§8.6). A move row ends the cue: after `go`, go to step 1 in the new area; after
   `finish`, the run ends.
3. **Passage.** If the cue has no options and no `with` line, go to step 1: the cue is read and the
   run moves on, with no pick.
4. **Side cues join.** Each side cue named by the cue's `with` lines whose `needs` hold joins: its
   rows run if due (§8.3.3), after the cue's own text, in the order the `with` lines name them. A
   move in it works as in step 2. Whether one joins is worked out once, when its turn comes: it
   stays joined until the pick, whatever its own rows, a later side cue, a bark or the host change.
5. **Collect options** in written order, a joined side cue's options standing where its `with` line
   stands. An option is collected when its `needs` hold and it is not used up (§8.3.2); it is
   collected greyed when a `wants` line fails. Each title is worked out once, here.
   `@choice_count()` is the number collected before the current one.
   1. If at least one titled option was collected, available or greyed, offer them all and
      wait for a pick. Greyed options are shown.
   2. Otherwise, if a fallback was collected, take the first one as if picked: a fallback is
      taken only when no option is shown at all.
   3. Otherwise go to step 1; the cue counts as played.

   A cue (or `ask`) whose titled options can all be greyed at once must have a titled option without
   `wants`, an exit; otherwise the dock lists it as a problem: it can trap the player (§12.5.2).
6. **Pick.**
   1. A pick of a greyed option without a refusal is refused by the host before it reaches the
      story: nothing happens, and the menu keeps waiting.
   2. A pick of a greyed option with a refusal: the pick number goes up by one and the refusal
      row plays; the option's history doesn't change. Then the step ends and the same menu is
      offered again; an `ask` stays waiting.
   3. Otherwise the pick number goes up by one, the option's count goes up and its last pick
      and visit are set. A `say` option prints its title first. Then its rows run, with moves
      as in step 2. When its rows end without a move, the step ends, and the next step starts
      at step 1 in the same area; in an event area (§4.6.3), the run ends instead.

Note: a cue plays at most once per step (rule 8.4.1.4), also across an `ask` or a waiting use inside
it, so an area always runs out of passages, `again` cues included. At most 64 cues play per step
(§13.1).

### 8.6 Asks

1. An `ask` row collects its options as in §8.5.5 and waits for a pick; the pick ends the step.
2. The next step resumes there: the picked option's rows run, then the rows after `end ask`, then
   the rest of the body that held the `ask`. When that body ends without a move: for a cue's own
   rows, play goes on at §8.5.3 (passage, side cues, options) for that cue; for a side cue's, with
   the side cues after it, then the options of the cue it joined; for an option's rows, the step
   ends as in §8.5.6.3.
3. While an `ask` waits, it is part of the run's state (§8.11). At most 8 wait at once, one
   inside the other.
4. A **waiting use** (§5.4) delivers its host call, then the step ends with no options: `step()`
   reports the waiting routine's path and arguments (§11.1). The run stays active, and no pick is
   taken. When the host calls `resume()`, the step goes on with the row after the use, as after an
   `ask`'s pick, and the cues it has played stay played (§8.4.1.4). `resume()` while nothing waits,
   and `pick(i)` while a use waits, are refused.
5. While a use waits, barks play and other events queue, as while an `ask` waits. At most one use
   waits at a time; the asks around it may wait too.
6. Extern routines never run in a trial run (rule 8.7.3), so a trial run never waits.

### 8.7 Events and dispatch

```krt
on talk: standoff or wren_stall
```

1. **Built-in events**, never declared:

   | Event | Subject | Sent when |
   |---|---|---|
   | `talk(actor)` | an actor | the player interacts with the actor |
   | `near(actor)` | a character | the player comes near the character |
   | `enter(actor)` | a prop | the player enters the prop's zone |
   | `use(actor, item)` | an actor and an item | the player uses an item on the actor |
   | `happen(item)` | an item | something of the story's own happens |

   `use` and `happen` take an item of any enum. A story's own events are items of an enum it
   declares (`enum Moment: .fireworks`), so every `on` line is checked against the enums.
2. **The answer list.** For an event, the runtime finds the `on` line that matches it: the level's
   line for a visiting character (§8.9), else the character's or prop's own line, else the folder
   line for an item (§8.9.3). If the loaded level has any line for the character, only the level's
   lines count. A line keyed with an item matches before a line keyed with its enum (enum keys,
   §4.11), which matches before a line with no item. The most specific matching line answers alone:
   lines are never joined, and when none of its areas would play, the event is unanswered; no less
   specific line is tried.
3. **Dispatch.** The first area of the line that **would play a cue** starts a run there, as `start`
   does. "Would play" is worked out by a **trial run**, as if a visit started: the area's variables
   at their starting values, its per-visit counts fresh, its visit number counting the visit it
   would start (`@times(area)`), and §8.4 applied, but no row runs. A trial run evaluates only
   `needs`, `wants` and functions, so it changes nothing. An area with nothing to show is skipped:
   that is how a standoff steps aside once it has played, with no flag.
4. If no area of the line would play, or no line matches, the event is **unanswered**.
5. **During a run**, a bark event plays at once (§8.8). Any other event **waits** in a queue
   until the run ends, then is answered in arrival order. The queue holds at most 16 events;
   one more is refused as `busy`. An event sent with `drop_if_busy` (§11.1) is not queued
   during a run: it is **dropped**, for commentary that would be stale by the time the run
   ends.
6. The result of sending an event is one of `started`, `barked`, `queued`, `dropped`,
   `unanswered`, `busy` or `unknown`.
7. **Settings.** An event may carry settings for the area that answers it:
   `happen(.sacrificed, spent = .moth)`. They work as `go`'s settings do (§5.5.1): after the
   area's variables are reset, the settings set them, in the trial run of each area of the
   answer line and in the visit that starts. Every area of the line must declare each variable
   the event sets, with a value of its type; otherwise the event is refused as `unknown`, and
   the debugger log names the area and the variable. A queued event keeps its own settings.

   When the item's case carries event data (§3.6.5), its fields are the settings the event
   may carry, and the check moves to the link: a setting the data doesn't have, or a value of
   another type, is a link error in a `.krt` file or a story test, and a compile error in a
   Zig core (§11.3.3). Every area of the line must declare a variable for each field, with a
   starting value of its type. A setting the sender leaves out keeps that starting value.

### 8.8 Barks

```krt
character oskar
    | Oskar
    actor "Oskar"
    on near: oskar_calls
end character

area oskar_calls bark @shuffle
    cue fresh
        needs sided != .wren
        oskar: (booming) | Herring! Fresh herring!
    end cue
end area
```

1. A bark area plays **one cue per bark**: a new visit, one cue (§8.4), its rows, done. It may play
   while the story idles or while a run waits for a pick or for the host (§8.6.5); it never touches
   the current area or waiting asks.
2. Its cues hold only text, spoken lines, tags, notes, `if`/`also` rows and variation rows: no
   effects, uses, moves, options, `with` or `ask`. Anything else is a link error.
3. Other cues may read a bark area's history (`needs fireworks_show`). A character may bark while it
   speaks in the waiting run.
4. A moment that must play at once, even mid-conversation (the fireworks), is a bark answered
   by `happen`; what it changes is its history.
5. How often an actor may bark is the host's business, not story state.
6. A bark area may declare variables, and an event's settings set them (§8.7.7): a bark cue can say
   which card was sacrificed (`needs spent == .moth`).
7. A bark while a menu waits collects that menu again from the state, as a load rebuilds it
   (§8.11.2): an option the bark's history opens is offered, one it closes is not, and the host
   reads the menu again. A menu that offers nothing now ends, as a load drops it (§8.11.3). The
   host's `set_value` while a menu waits does the same (§11.1.4). The side cues that joined stay
   joined, and no other joins (§8.5.4): only their options are collected again.

### 8.9 Levels

1. The host tells the runtime which level is loaded (§11); the Godot plugin does it from the
   scene's name (`fair.tscn` is the level `fair/`).
2. A level folder may answer a character declared elsewhere: `on talk(harbour.pip):
   pip_at_fair` in `fair/fair.krt`. While that level is loaded, the level answers the
   character **alone**: the character's own `on` lines don't apply there, for any event. An
   event with no matching line in the level is unanswered.
3. `on happen(.x)` is per level too: a level folder's line applies while that level's scene
   is loaded, and a line in the root (`story.krt`) applies when no loaded level answers the
   item. Lines keyed with props apply whatever level is loaded; props only send events from
   their own scene.

### 8.10 Ending a run

1. `finish` ends the run at once.
2. A run with nothing left to show ends as at `finish`; the debugger log says "run ended:
   nothing left in AREA". This is not an error.
3. The dock marks each area that can end by running out, as a note the writer can dismiss, so an
   unintended end is visible before play. The dock doesn't mark an area that has an `again` cue,
   a bark area or an event area: their runs end by design (§8.8, §4.6.3).
4. A stand-alone reader treats the first end of a run as the end of the story.
   `kreate play` says so and keeps its prompt, for events and another start.

### 8.11 Saves and patches

1. A save holds exactly the state of §8.1, keyed by paths, never by files. Its entries are
   sorted by their paths' bytes, so its bytes are **canonical**: the same state gives the same
   bytes whatever order the declarations are written in, whichever files hold them, and
   whether the story was linked by `kreate.link` or embedded by `addStory`. The link works the
   order out once, so a save sorts nothing.
2. Each waiting ask is saved as the path of the cue or option that holds it and the ordinal of the
   `ask` among that body's `ask` rows (`market.standoff.face_off, ask 1`), never a row index. An
   unnamed option's path uses its title's line ID (§10.2); a fallback uses its cue's path and its
   place among the cue's fallbacks. A title without a line ID has a stand-in made from its cue's
   path and its text, and a save written with it still loads once `kreate lines` gave the title its
   ID, if both are unchanged. The offered menu is rebuilt, not saved: it is the one the
   state gives, which a bark or a `set_value` while it waits collects live too (§8.8.7). A cue's
   own menu is saved as the cue's path with the paths of the side cues that joined it (§8.5.4), and
   so is the cue a side cue joined while the side cue's rows wait.
3. On load, each waiting ask resumes after its `ask` if that body still exists and its n-th `ask` is
   still there. Otherwise every waiting ask and use is dropped, the asks around it too, and the run
   goes on with the area's next playable cue (§8.5.1), as if the body had ended without a move. That
   goes for a side cue's rows too if the cue they joined is gone or no longer names the side cue. A
   side cue that joined keeps its place where the cue's `with` lines name it now; one they no longer
   name is no longer joined, and one they name anew joins only if it stands behind the side cue whose
   rows wait.
4. A waiting use is saved as the path of the cue or option whose rows hold it and the ordinal of the
   use among that body's waiting uses (`shallows.wager_pit.accept, wait 1`). On load it still waits,
   and the host shows its fight or screen again from the routine and arguments. If that body or its
   n-th waiting use is gone, the use is dropped as an ask is (rule 3).
5. **Items by name.** A variable, a setting or a queued event that holds an item, and every
   set, is saved with the items' names (`.moth`), never their numbers, so a patch may add,
   remove or sort items. On load, a name that no longer exists is dropped: a variable that
   held it takes its starting value, a set loses it, a queued event that names it is dropped.
   A saved set of exactly one item is an item.
   `load_state` returns what it dropped, each with its path (§11.1.7).

### 8.12 Resets

A story that is played many times, as a roguelike is, keeps what lasts a profile and resets
what lasts one **attempt**. Note: an attempt is not a run; a run is one conversation (§8.2).

```krt
var attempts = 0

on happen(.attempt_begins): new_attempt

area new_attempt
    cue begin again
        @reset(table)
        attempts + 1
    end cue
end area
```

1. `@reset(folder, …)` names up to 16 folders by path; none may be the root. For every
   declaration under each folder, its subfolders included, it sets back:
   1. every variable (of the folder, its areas and its characters) to its starting value,
      worked out again (§4.2);
   2. every history: the counts, last picks and visits of its cues, options and areas, and the visit
      numbers of its areas;
   3. the state of its side cues and of its variation sites (counters and shuffle orders).
2. It changes nothing outside the named folders, except that a character's side cue elsewhere
   forgets a visit of an area that was reset: that area's next visit is a new one to it
   (§8.3.3), and its counts stay. The pick number, the random streams, the
   event queue and the host's data replacements stay.
3. A `@reset` row written inside a folder it names is a link error, and so is one in a routine
   (it would reset the place that runs it). Resetting the folder of the current area is a
   run-time error.
4. The host may reset while the story idles: `reset(paths)` (§11.1), under the same rules.

### 8.13 Random streams

1. Each area has its own random stream. `@random`, `@random_item` and the `@shuffle` variation use
   the stream of the current area; a bark uses its bark area's; a shuffled area shuffles with its
   own (§8.4.4).
2. `@seed_random(n)`, and the host's seed, seed every stream at once: each from `n` and the
   area's path. So the rolls of one area never depend on how often another area rolled, or on
   which barks played: an attempt with the same seed and the same picks plays the same.
3. Adding, removing or renaming an area changes no other area's rolls.

---

## 9. Output

### 9.1 Lines

1. Each PROSE line produces one output line, after its inline logic is worked out.
2. Lines are trimmed at both ends, as in ink, and runs of spaces become one.
3. A line that renders empty is dropped, with its tags.
4. `{@em: …}` and `{@style(.x): …}` are delivered as spans of the printed line: where each
   starts and ends, and for a style the item's name (`shake`). The host draws them; a host that
   doesn't know a style prints the text plain.
5. A line break from data text (§3.6.7) stays inside its printed line and is delivered as a
   break the host draws; the line is still one unit for translation and one voice take.

### 9.2 Spacing: write it as it reads

Text choices are trimmed. When an inline form prints nothing, one space next to it goes too:
the one just before it, or if there is none, the one just after it. A marker
(`{@pause(0.5)}`) is not such a form: the spaces around it stay as written.

| Source | Prints |
|---|---|
| `The church bell rang {if day > 1: again}.` | `… rang again.` / `… rang.` |
| `The {if storm: drenched} ferryman waved.` | `The drenched ferryman …` / `The ferryman …` |
| `booth{if @times(booth) > 1: , still}.` | `booth, still.` / `booth.` |

### 9.3 Glue

1. A final `\` on a PROSE line, or on a `say` title, glues it to the next printed text. The
   next line continues the current one, and the spaces before the `\` are kept:
   `say ? 'No.' \` then `| I didn't explain.` prints `'No.' I didn't explain.`
2. Glue is an output instruction, not syntax, so it works across rows, routines, moves, cues and
   `end ask`.
3. Glue between two speakers' lines of one step is a run-time error (§5.2). Which line ended a
   step isn't state (§8.1): after a pick or `resume`, another speaker's line starts anew, and
   the host drops the open glue.

### 9.4 Tags and notes

1. Each tag is delivered with the line it belongs to (§5.1). An option's tags are delivered
   with the option when it is offered.
2. The story's tags are available to the host before any run. They are also delivered with
   the first printed line, as in ink.
3. Inline logic in a tag is worked out when the tag is delivered: `# coins: {coins}`. Values in
   a tag print raw: `# customer: {who}` sends `ned` and `# volume: {0.5}` sends `0.5`, in every
   language. In a translated tag (§10.1.4) they print as in a line.
4. Notes are not output. They go to the translation catalog and the voice scripts (§10).
5. With a tag schema (§3.7.3), the linker checks every tag: its key must be a field of the
   schema, and its value, as written, must read as the field's type: a number, a case of the
   field's union by its name (`# mood: dim`), or text. A value with inline logic is checked when
   it is delivered, the tag as it then reads, its key too; one that fails is a run-time error
   (§13.3.9). Story tags are checked the same way.

### 9.5 Printing values

| Type | Prints as |
|---|---|
| whole number | decimal |
| decimal | the shortest form that round-trips, no trailing `.0`, the language's decimal sign |
| truth value | `true` or `false` |
| text | its text |
| item set | its items' names, by value (ties by enum name), with the list separator; `[]` nothing |
| data | not printable: a run-time error; print one of its fields |
| plural text | not printable on its own: print it with `@plural_of(n, forms)` |

In the source language an item's name is its identifier (`.lady_ash` prints `lady_ash`), and in
another the one its catalog gives (§10.1.5). A story that shows items to the reader keeps their
names as data and reads them with a one-line function
(`function name_of(who) = @field(market.customers, who, "name")`, §18.12).

---

## 10. Translation

Writers write English (or the story's source language). Translators never edit `.krt` files:
they work in catalogs with stable line IDs, made by the `kreate` tools.

### 10.1 The translation kit

1. **Text the reader sees starts with `|` or `?`**, and a character's name line is such a line.
   Quoted strings are never translated. A function that gives back text uses a text line as
   its value (`function stall_name = | Wren's Spice Stall`).
2. **`{@plural(n): one / other}`** picks a form by the CLDR plural category of `n` as it
   prints, its sign left out: -1 is `one` in English, and so is the decimal 1.0, which prints
   `1`. The writer writes the source language's forms; a translation gives its language's
   forms in CLDR order (zero, one, two, few, many, other), leaving out the categories the
   language doesn't have. A counted name from data is a `kreate: plural` field, translated the
   same way in the catalog and printed with `@plural_of(n, forms)` (§3.6.7).
3. **Notes.** A `///` NOTE belongs to the line or header above it (§5.1.4) and goes into the unit,
   as do a character's note and a cue's note.
4. **Tags are data** and are not translated, except the keys whose field in the tag schema is
   marked `kreate: text` (§3.7.3); of those only the text after the key is translated. Values
   in an untranslated tag always print raw (§9.4.3).
5. **Values print in the line's language** inside text: the decimal sign, item names, list
   separators. An item's name is a unit, with the ID `item.Enum.name` and no entry in the lock
   file, when a line may print an item of its enum, and of no other enum: nobody translates the
   keys of cards or the names of events. A tag that isn't translated prints the identifier. What a
   line may print is worked out from the story: a variable's starting value and all that effects
   store in it, what calls give a parameter, what a function gives back, and the data's schema.
   Where nothing tells an item's enum, as for a parameter that only the host fills, it prints its
   identifier in every language, and `kreate lines` names the text.
6. **What a translation may change.** A translated line is line text, read by the same second
   scanner:
   1. keep every variation (`@stopping`, `@cycle`, `@shuffle`, `@once`) once and with the same
      number of choices; its counter is shared by all languages; it may move;
   2. keep a final glue `\`;
   3. `{if …}`: translate the choices, move it, drop it, or add one; its condition may read
      anything and changes nothing: it draws no random number and prints no variation that the
      source line doesn't;
   4. `{expr}`: move it freely, but keep a number: a value that the story's code shows to be one
      (§6.3) has to be printed, or replaced, in one form of a plural or one choice of an `{if …}`
      at least, so a language may still say "a coin" for one. Dropping another value, or one
      whose type the code doesn't settle, is reported, not refused. Any may be replaced with another
      expression that changes nothing (§4.4.4) and reads only the variables, parameters,
      histories and extern functions the source line reads, itself or through a function it
      calls; data and items are free. `kreate import` checks the replacement. So a German line
      may print a card in the accusative where the English prints its name:
      `{card_name(spent)} goes quietly` → `Der Tisch frisst {akk(spent)}`, with
      `function akk(kind) = @field(grammar, kind, "akkusativ")` reading the German overlay
      (rule 7);
   5. `{@plural …}`: give the language's forms; add one where the language counts and the
      source doesn't, or drop one where the language has one form;
   6. `{@pause …}`, `{@em: …}` and `{@style(…): …}` are placeholders to keep, and to add none
      of; the words inside `{@em: …}` and `{@style(…): …}` are translated. One in a choice of an
      `{if …}` or a plural may go with the choice.

   Apart from this, a translated line is held to what holds for the source line where it stands:
   it names only what is visible there, and the story links with it.
7. **Language data.** A language's grammar is data, never code. A file under `l10n/<code>/`
   **overlays** the story's data file at the same path while that language is set
   (`l10n/de/table/nouns.ziggy` overlays `table/nouns.ziggy`). Translators fill in tables (a
   noun's gender, its cases, its article), and the story's functions read them as any data:

   ```krt fragment
   function the(noun) = @field(nouns, noun, "definite")    // "the lantern", "die Laterne"
   ```

   - **Who reads it.** A translated line, with what it calls; a translated text template, with
     `@field` (§3.6.11); and the host by a path (`get_value`, §11.1.9). Everything that decides how the story goes reads the story's own
     file: a condition, an assignment, an argument, a tag, and a line that prints in the source
     language, for want of a translation too. So a story goes the same way in every language
     (§10.5). A data value that a variable holds is, in a translated line, the one at the same
     place in the overlay; a text that a variable took from the file stays the source's. What the
     host replaces with `set_data` is read by all (§3.6.9). By a path the host gets a field's
     value in the language; a whole struct, map or array is the story's.
   - **What it leaves out** is the source's, or for a language of a region the one that language
     has (§10.3.3). An overlay is laid over the file by its fields and its map entries, by name,
     and any other value, an array too, as a whole. An entry that the story's map doesn't have
     isn't read.
   - **What is checked.** What the two make is checked as the data file is: against its schema,
     and against the story. A fault gives no language pack, and is told at its place in the
     overlay.

   Text the reader sees is translated in the catalog, never in an overlay: a data file that has
   an overlay may hold no field marked `kreate: text`, `kreate: plural` or `kreate: template`
   (§13.2.8). Keep grammar tables (gender, cases, articles) in data files of their own.

   Translators never edit overlay files either: `kreate export` writes every field of an
   overlaid data file as a **grammar unit** (its data path and field, the source value, the
   schema's doc comment as its note), and `kreate import` writes the overlay files from the
   returned units. The lock file keeps a fingerprint of each source entry (§10.2.5), so when a
   source entry changes, its grammar units turn fuzzy like lines, and a new entry shows up as
   untranslated.

   - **To start**, a file at the overlay's path is enough, with nothing in it or only a comment:
     it leaves everything out, and the next export has the units of the data file, for every
     language.
   - **A unit's ID** is `data.` and its data path: `data.table.nouns.lantern.article`, an
     element's `data.table.nouns.lantern.cases[0]`. Its text is the value: a text as it is, an
     item or a union's case without its dot, a number, `true`, `false`, or `null` for an
     optional field without a value, which is a unit too. A text that is empty, is `null` or
     starts with a quote stands in quotes. Its comments say what the value may be.
   - **The file has the translation**, and `l10n/<code>.po` what it was made from, with the
     fingerprint of its entry. A value that someone wrote into the file by hand counts as made
     from the story as it is, and the next import writes that down.
   - **An import** checks each value in the file it would make, as a build does, and tells one
     that the schema or the story refuses. It writes the file in the story's order without the
     entries that the story no longer has, and keeps the comments at its start, but no others.
     An array that isn't translated yet in all its places has in the others what stood there. A
     translator can't give it more elements than the story's has.
8. **Length limits:** `# length_max: 24` after a line limits it in code points (a declared key
   when the story has a tag schema), counted with each form's longest choice and without the
   values it prints, the manifest's `option_length_max` limits every option
   title (§3.7.1), and a marker's LIMIT limits a data field (§3.6.3), a text template's
   counted as §3.6.11 says. `kreate import` refuses a translation over its limit, and tells a
   `length_max` that is no whole number.
9. **Data text.** A data field marked `kreate: text` (§3.6.7) is a unit like a line, with the
   entry that holds it as its owner and the rest of the field's doc comment as its note. Its
   bytes are literal, so a translation is free text, with no placeholders to keep.
10. **Text templates.** A data field marked `kreate: template` (§3.6.11) is a unit like a line,
    with the entry that holds it as its owner, the rest of the field's doc comment as its note,
    and its struct's slots listed with their types and doc comments (§10.4). A translation is
    template text, held to the forms of §3.6.11 and to the struct: it may move a slot, use any
    slot of the struct, or drop one, which is reported, not refused, but for an `int` or `float`
    slot, which it has to print, as for `{expr}` (rule 6.4);
    it may add, move or drop an `{if}`; it gives the language's plural forms (rule 6.5); and it
    keeps `{@em: …}` and `{@style(…): …}`, their words translated. A slot is dropped when no
    value of the translation prints it, from its entry or from a grammar table: `{summons.name}`
    may become `{@field(grammar, summons, "accusative")}`. Where a catalog has a template with a plural as a text
    for each form (§10.3.1), each has the same line breaks, and the plural stands around each
    line in which they differ. So a German card reads
    `Verursache {damage} Schaden. Ziehe {draws} {@plural(draws): Karte / Karten}.` `kreate
    import` refuses a translation that holds another form, names a slot the struct lacks, or
    is over the template's LIMIT.

### 10.2 Line IDs

1. `kreate lines` gives every text line, title, character name line, data field marked
   `kreate: text`, `kreate: plural` or `kreate: template`, and the text of a tag whose key is marked
   `kreate: text` in the tag schema (owned by the line's owner) a generated ID of five base-32
   characters (`K7Q2M`), kept in the lock file `l10n/lines.ziggy` (ID, owner path, place,
   fingerprint, state: `ok` or `retired`; §3.7.4) and `l10n/story.pot` (the gettext
   template with context). IDs never appear in the source and never come from position. The
   fingerprint is the low 32 bits of Wyhash, seed 0, over the text as written, a plural's forms
   with a zero byte between them, as eight hex digits. An empty text has no ID: there is nothing
   to translate. An ID is worked out from its owner's path and its text, and again while the lock
   file has or had it, so two branches that add the same line give it the same ID.
2. Matching is a line diff per owner (cue, option, character, function, routine; for data, the
   struct or map entry that holds the field, `cards.moth`): an unchanged or moved line keeps its
   ID; so does a line edited in place, which is reported as *changed*; anything else is new; a
   retired ID never returns, not for the same text either. A line is edited in place when,
   between two lines that kept their order, as many texts are new as are gone: each takes the ID
   at its place. With more of the one than of the other, nothing tells which line became which,
   and all of them are new or retired. The elements of an array have no names, so the texts in them belong
   to the array (`map.events.ferry.endings`), and one that moves within it keeps its ID. A key
   that isn't an identifier is quoted as a name is: `cast.@"harbour.wren"`. The story's own tags
   belong to the story, whose path is empty.
3. Owners are paths, so moving a declaration between files of one folder changes no ID. An
   owner whose path is gone, and a new owner holding at least half of its lines (by
   fingerprint) in the same run, is a **move**: the new owner keeps the IDs. Of several new
   owners it is the one that holds the most, then the one whose path ends with the same names.
   Two owners that became one give it both their lines.
4. The lines of an unnamed option belong to its cue, also inside an `ask`, and also when the
   `ask` stands in a named option's rows.
5. The lock file also holds an entry per character, prop and `happen` item of a `.krt` enum
   (an enum that an `on happen` line names, or an item of): ID, path (an item's is
   `item.Moment.fireworks`), kind, handle (or the item name the game sends). The tools
   compare handles with the last run's entries, so a changed handle is reported against the
   scenes that still use it. An item of a Ziggy enum has no entry: the game reads its name
   from the same schema. Built-in events have no entries. A character's ID is its name line's. A
   prop, an item, or a character whose name line is empty, keeps its ID with its path, and under a
   new path with its handle; one that is gone stays, retired. For every data file that has a
   language overlay, it keeps a fingerprint per source entry (`sources`), which marks grammar
   units fuzzy (§10.1.7). An entry is a struct or a map's key, with all its values, those of its
   arrays too, by its data path: `table.nouns.lantern`.
6. `kreate lines` must run before every commit that touches text. It prints what it did: the owners
   that moved, a line per ID that isn't as it was (`K7Q2M changed · market.wren_stall.hello at
   market/wren.krt:12:5`, or `new`, or `retired`), the handles that changed, and the source entries
   of data overlays that changed or are gone; a story's first run prints only how many IDs there
   are. Then come the unnamed options whose path changed with
   their title's ID or their cue, with the path and the key before and after, for a game that
   recorded one (§11.1.1). A second run changes nothing. An edit can be marked as needing no new
   translation (`kreate lines --minor K7Q2M`): the entry keeps the fingerprints of the older texts
   that still count. That is said in the run that takes up the edit, so `kreate lines --check`,
   which prints the same and writes nothing, comes first and shows the IDs. A script alone has its
   lock file in its folder's `l10n/`, and so needs a folder with no other script.

   A story builds and plays before it ran: a line the lock file doesn't have has no ID and
   prints in the source language, and an unnamed option keeps the stand-in made from its title
   (§8.11.2). `kreate build --strict` and `kreate lines --check` refuse such a line. A story
   without a lock file isn't translated yet: every line is such a line, and a strict build takes it.
7. **Branches.** The lock file's entries are sorted by owner path, then place, one per line, so
   two branches that add lines merge without a conflict. Where git still reports one,
   `kreate lines --merge` resolves it by matching the merged story with both sides (rule 2): a
   line keeps the ID of the side it is unchanged from, else the one it was edited from. An ID one
   side retired stays with its line if the merged story still has it.
8. **Mods.** A mod is a folder of data files that a host puts in the place of the story's
   (§3.6.9), at the same paths, beside the story and not in it. `kreate lines [DIR] --mod MOD`
   gives the texts that the mod changed IDs of its own, in a lock file and a template in the
   mod's own `l10n/`, where its catalogs stand too. `kreate export` and `kreate import` take
   `--mod MOD` for those, and `kreate build [DIR] --mod MOD` makes the mod's bundle (§11.4.8),
   `winter.kreate.bin` for `mods/winter/`, beside it, with a data pack for each language that has
   one. Each command checks the files as
   `set_data` does. A mod's languages are the story's, as a game can set no other. A mod has no
   language data of its own: a data file that a language has over the story's (§10.1.7) isn't laid
   over a replaced one.

### 10.3 Catalogs

1. One `l10n/<code>.po` per language is the source of truth for that language.
   `kreate export` writes XLIFF 2.0, PO or CSV; `kreate import` checks a translation
   (§10.1.6) and merges it. Plurals, inline `{@plural}` and `kreate: plural` fields alike, are
   `msgid_plural` in PO and ICU MessageFormat in XLIFF and CSV (`{n, plural, one {# hare}
   other {# hares}}`), which translation tools understand. A line is a plural in a catalog when it
   has one `{@plural(n): one / other}` outside of other inline logic, in a source language with two
   forms: its two texts are the whole line with each form in place, so that a language can change
   the words around it too. A line with several, with a variation (its counter would be there
   twice), or with logic 3 braces deep keeps its plural as written, and the translator writes the
   language's forms there (§10.1.6.5).
2. Staleness is per line: a changed line is fuzzy with the old source text and keeps showing
   its old translation until fixed; a release build with `--strict` refuses it. An entry of a
   `.po` file keeps the source text it was translated from, and the line is fuzzy when that is
   neither the story's current text nor one marked `--minor` (§10.2.6). Only `kreate import`
   writes `.po` files: `kreate lines` never touches them, so a writer's commit doesn't either.
3. Fallback is per line: `de_AT`, then `de`, if the manifest names it, then the source. A language
   in another script is another language: `zh_Hant` doesn't fall back to `zh`. A line keeps to
   the language its text is in: its numbers, lists and plurals follow that one.
4. `kreate preview de` writes the story with the German in place to `l10n/preview/de/`: each
   script, and each data file that has a text. A text is what the game shows in that language
   (§10.5), a stale one and the source's own included, and stands in the file where the source's
   does. The line above it is a comment with its ID, the source text, and that it isn't
   translated, that the text has changed since, or the other language it is in (rule 3). A data
   unit has the lines and text templates that may print it there too, through whatever variable or
   function. The folder is for reading: each run writes it anew, and nothing of kreate's reads it.
5. **Who runs what.** Writers and designers never run a translation tool: a pre-commit hook
   runs `kreate lines`, and CI runs `kreate lines --check` and `kreate import --check`, so a
   missing ID or a translation that breaks a rule fails the build. A localisation lead runs
   `kreate export` for the translation office and `kreate import` for what comes back; the
   build makes the language packs (§10.5).
6. **`l10n/story.pot`** has every text of the story, in the order of the lock file, for a
   translation tool that starts from a template. `kreate lines` writes it with the lock file, and
   nobody edits it. It names each text's file but no line number, so an edit changes little of it.
   After a merge that left conflicts in it, `kreate lines` writes it anew.
7. **PO files.** An entry's `msgctxt` is the line ID, and its extracted comments (`#.`) say what
   §10.4 lists. An entry with a plural also has its source's fingerprint there (§10.2.1), which
   can't be worked out from its two texts, and a grammar unit that of its entry (§10.2.5).
   `msgstr[n]` are the language's forms in CLDR's order, and
   the header's `Plural-Forms` picks among them; some languages have a form that only fractions
   take, which gettext's usual header for them leaves out, so a tool must keep kreate's. A
   translator's comments and header fields are kept. A file is UTF-8, and is written one way,
   without wrapping, so what is written twice is the same.
8. **An export** is the story as it is: every live line in the order of the lock file, a new one
   empty, a stale one (rule 2) `#, fuzzy` with the text it was translated from (`#| msgid`), and a
   retired one left out. The items that lines print (§10.1.5) follow them, and then the grammar
   units (§10.1.7). A line that became a
   plural, or no longer is one, is stale too, and each of its forms starts as the old
   translation's last. It writes no file of the story.
9. **An import** checks each entry of a file against the story as it is, and tells one that breaks
   a rule of §10.1 at its line in the file. The others go into `l10n/<code>.po`, in the order of
   the lock file, and the catalog keeps what it had for the rest:
   1. an empty or a fuzzy entry isn't done, so it changes nothing;
   2. a translation of an older text (rule 2) is taken, and is fuzzy, but never in the place of
      one of the current text;
   3. an entry of a line that is gone is left out, as is what the catalog had of it. One whose
      line the story never had, or a second one of a line, is an error;
   4. a dropped `{expr}` is told, and taken, unless it is a number (§10.1.6.4);
   5. the forms of a plural are found by what the file's own `Plural-Forms` says of each number,
      whatever tool wrote it. A file whose header has no form for a category that the language has,
      or names another language, is refused whole, as is one that is no PO file.

   The catalog keeps of an entry its ID, the text it was made from, its forms and the translator's
   comments. It is written in one step or not at all, and an export with nothing changed imports
   to the same bytes. `kreate import --check` checks the catalogs of all languages as they are,
   writes nothing, and says how many texts of each are translated, fuzzy and not translated. An
   entry that breaks a rule fails it, but not one of a text that changed since (rule 2), which is
   no fault of its writer or translator: a line whose old translation no longer fits shows in the
   source language until it is translated again. So does an entry that is marked `#, fuzzy`.
10. **CSV files** are for a spreadsheet. The first row names the columns: `id` (the line ID),
    `source`, `translation`, `state` (`new`, `translated` or `fuzzy`), `previous` (what a fuzzy
    translation was made from), `comments` (the translator's), `about` (what §10.4 lists) and
    `file`; `source` and `translation` have their language after them, `translation (de)`. An
    import finds a column by its name and needs the first four, in any order, others between
    them; it takes `,`, `;` or a tab between cells, and a file without `comments` changes none. A
    row whose `state` is `fuzzy` isn't done: who mends the translation changes the state too.
    The file has a byte order mark, by which a spreadsheet knows UTF-8. A cell that starts with
    `=`, `+`, `-` or `@`, which a spreadsheet would run as a formula, has a `'` before it there,
    which the import takes off.
11. **Plurals in ICU MessageFormat.** The number is `#`, named after what the text counts
    (`{coins, plural, one {# coin} other {# coins}}`), or `n` when that has no name of its own.
    Code that is a name alone is an argument (`{offer}`), and other code stands in ICU's quotes
    (`'{wren.trust + 1}'`), as do a brace and a `#` that are only characters; an import takes code
    without the quotes too. Each of the language's forms is there, no other, and nothing stands
    around the plural.
12. **XLIFF files** (`.xlf`) are for a translation tool. A unit's ID is the line ID, or its name
    is when an XML ID can't have it. Its notes are, by their category, `about` (what §10.4
    lists), `file`, `previous` (what a fuzzy translation was made from) and `translator`; a note
    without a category is the translator's too. A limit is the size restriction module's, where
    a tool counts what kreate does: not of a plural, of a line with choices or of a text template
    that prints a value, whose `about` says it. A segment that is fuzzy has the state `initial` and the substate `kreate:fuzzy`; another
    state says that it is done. The code of a line stands apart from its words, so a tool keeps
    it: `{coins}` and glue are a `ph`, `{@em: …}` and the like a `pc` around the words, their data
    the code as written. A `/` between choices is among the words, as a language may have more
    forms than the source. A plural is ICU's text (rule 11), without codes.

    An import leaves out the elements of other namespaces, and tells a unit whose codes lack
    their data, or that a tool split. The file is UTF-8, and of XLIFF 2.0 or 2.1, whose core is one. One with a DTD is refused: XLIFF needs none, and a DTD can make a small file a huge
    one. The command that a game's build makes for its bindings (§11.4.2) reads no XLIFF, so that no
    game fetches the XML parser, and says so.

### 10.4 What a unit carries

Every translation unit carries its path and kind (`market › square › quarrel · text 4 of 7`), how
often its cue plays, the speaker with on-screen name and tone, the character's note, when it shows
(conditions in words), the writer's notes, length limits (a data field's marker limit included), and
the line ID, which also names its voice take (§10.6). A text template's unit (§10.1.10) also carries
its struct's slots, each with its type and doc comment (`damage: int`, "The damage the card deals
now"), so the translator knows what each slot holds; it has no take.
They stand with the rest of what the unit carries: in the comments of a `.po` file, the column
`about` of a CSV file and the note `about` of an XLIFF file.

### 10.5 At run time

The compiled story has a message table, one entry per line. A language pack is a table of the
same length (`docs/pack_format.md`) with the texts of the data, the names of items, the
language's code, which names its plural rules, decimal sign, list separator and direction, and its
data overlays (§10.1.7), in the story's bundle beside the linked story (§11.4.8). A language of
the manifest without a catalog has a pack too, whose lines are all
the source's. The host loads it into its own memory and passes it: `set_language(pack)` switches
between steps, and without a pack goes back to the source language; a pack made for another
linked story is refused. The Zig bindings take the loaded bundle, so a core with bindings names
the language: `bound.set_language(.de)`. All state stays the source's. A line that fails its checks
never goes into the pack and falls back (§10.3.3), and `kreate build` names it at its line in the
`.po` file. A pack has the text
templates too, as text, and a linked story's texts (§11.1.11) read the same pack, at any time, as
they change no state. A template goes as a line does (rule 1 below): an error of the source's text
is one in every language, a translation that meets one prints the source's text, and so does a
template without a translation, with the source's texts of its items. In a translated one, an
item's text that has no translation is the source's by itself.

A story goes the same way in every language, with the same state after each step:

1. A line's own text in the source language is always worked out, and what that changes, a random
   number drawn or a variation counted, is all that changes. Its translation prints the choices of
   the variations it took. An error of the source's text (§13.3) is one in every language; a
   translation that meets one, or that is too long, isn't printed, and the source's text is.
2. A condition, a key and an extern function read the source's texts: `cards.moth.name == "Moth"`
   holds in German too. Within a printed value a text has its translation beside it, and only the
   printing takes that.
3. A variable that takes a marked data text, or the text line a function gives back, holds the
   source's text, and prints it in every language. To print it translated, hold the item and read
   the text where it prints. A text joined with `+` writes its numbers and items as the source
   language does, printed or held.
4. A menu that waits is offered anew with its titles in the new language, as after `set_data`
   (§8.8.7). A replaced data file (§3.6.9) prints its own text where
   that isn't the shipped one, or the translation that came with it. A save holds no language, and a load leaves the story's.

### 10.6 Voice takes

A **take** is one recording, and has a line's words as they are in one language. A printed line
(§11.1.1) gives the name of the take that has its words, so that a game plays
`res://voice/de/K7Q2M.owl.2.ogg` and knows nothing of the line's inline logic.

1. The name starts with the line ID. A line without inline logic, or whose values never change
   (`{cards.moth.name}`), has that name alone: `K7Q2M`.
2. For each choice that the line came to, in order, the choice's number as written follows, from 1:
   `{if raining: It pours. / It's dry.}` has the takes `K7Q2M.1` and `K7Q2M.2`. It is 0 where none
   printed: an `if` without a second text, or a `@once` that is used up. A choice inside one that
   didn't print isn't named.
3. A value that hangs on one item, which a variable or a parameter holds, is named after it: the
   item, or what a path from it reaches (`{card.name}` has `K7Q2M.moth` and `K7Q2M.hare`). An item
   that two values of a line hang on is named once.
4. A line that prints another value (`{coins}`, a set of two items, what a function gives) has no
   take, as nobody records every number: its printed line gives none. So has one whose name would be
   longer than 128 bytes after its ID.
5. The choices are those of the text that printed, so a translation, which may choose in another
   order (§10.1.6), has takes of its own. A line that shows the text of another language (§10.3.3)
   has the take of that: the printed line says which language its words are in.
6. **The lists.** `kreate voice` writes what the actors of the story's language record, and `kreate
   voice --language de` the German ones, as CSV files in `l10n/voice/<code>/`: one for each
   character, `characters/<path>.csv`, and `narration.csv` for what nobody speaks. They have the
   lines that a step prints, `say` titles among them, and not a `do` title. A row is a take, in
   the order of the story's files, with its name, its words (a stressed or styled one as `*word*`,
   a pause as `[pause 0.5 s]`), its tone, the line as written if the language is another one, what
   §10.4 lists, and its place. A line that is not in the language itself is left out, and told how
   many are. Each run writes the lists anew, and leaves any other file there alone.
7. A list has every take that the line's logic allows, whether or not a run ever prints it. Two
   choices of the same condition, or of the same number, go together. An item is each that the
   story's code may give the value. A line that has no take, with some or all of its choices, has
   a row that says so, with `[…]` for the value, so that a writer can reword it. So has one with
   more than 256 takes, instead of them.

---

## 11. Host interface, story tests and tools

### 11.1 The interface

The host is the game, or a stand-alone reader. This is the engine-neutral interface; §12 is
the Godot plugin built on it. Every name the host uses is a path the script uses, so a
diagnostic can always quote it.

1. **Running.** `start(area, settings)` starts a run in an area (tests, cutscenes, a stand-alone
   reader); `step()` returns the printed lines (text and its language, speaker, tone, tags, glue,
   line ID, voice take (§10.6), emphasis and style spans) and either the offered options (title,
   tags, the option's path, such as
   `customer.haggled`, its key, and `available`) or the waiting use (the extern routine's path and
   its arguments, §8.6.4); `pick(i)`; `resume()` ends a waiting use; `stop()` ends the run; `idle()`
   tells whether a run is active. An option's **key** is a 64-bit hash of its path, for a host that
   records picks: `find_offered(key)` gives the option's place in the menu that waits, greyed or
   not, or null if that menu doesn't offer it. The path is the one a save uses (§8.11.2), so a key
   stays the same while the rest of the story is edited. A named option keeps it when its title is
   reworded or it moves to another cue of its area, and loses it when it or its area is renamed or
   it moves to another area. An unnamed option whose title has a line ID (§10.2) keeps it while its
   cue's path stays, also when the title is reworded. Without one it keeps it while its title as
   written stays too, and, if its cue has several of that title, its place among them; so it changes
   once when `kreate lines` first runs, which prints the old and the new. `would_play(area, settings)` works
   out a trial run (§8.7.3) and tells whether the area would play a cue: a game that picks events
   itself, by weights in its data, starts only an area that would play.
2. **Events.** `talk(actor)`, `near(actor)`, `enter(actor)`, `use(actor, item)`,
   `happen(item)`, each with optional settings (§8.7.7) and an optional `drop_if_busy`
   (§8.7.5), each returning `started`, `barked`, `queued`, `dropped`, `unanswered`, `busy` or
   `unknown` (§8.7). Actors are given by path or by handle, a path tried first; items by name
   (`fireworks`). A character without an `actor` line has its path alone. The node that sent the
   event may be given too (§12.2.4), as a number of the host's own: each line of the run or bark
   the event starts gives it back, also when the event waited in the queue. It isn't state
   (§8.1): after a load, a run and the queued events have none. A bark delivers its line at once,
   apart from `step()`, and collects a waiting menu again (§8.8.7).
3. **Levels.** `set_level(path)` names the loaded level (§8.9); the host calls it on every
   scene change and after a load.
4. **State by path.** Read and write variables (`coins`, `customer.who`); read histories
   (`pier.gulls`, and the counts of §6.5); read the current area. A host that wants the story
   to see an engine fact sets a variable before it sends an event. Setting one while a menu
   waits collects the menu again (§8.8.7). In Zig, `get_value(path, &heap)` gives a variable's
   value, a history's truth or data (rule 9), its text or set with its words in the caller's
   heap, or null where nothing is; `get_history(path, .times)`, `.this_visit` and
   `.picks_since` give the counts, and `current_area()` the area.
5. **Extern routines and functions.** The host binds `extern routine` and `extern function`
   names by path. A bound routine receives its arguments and returns nothing; during the call
   it may set variables with `set_value`, and the next row reads the new value. A bound waiting
   routine makes the run wait until `resume()` (§4.5.7). An unbound one runs its rows, or does
   nothing if it has none (§4.5). Extern routines never run during a trial run (§8.7.3). A bound
   function receives its arguments and returns a value, and must change nothing (§4.4.7); an
   unbound one gives its fallback. What is bound may change between steps: in Zig, `story.bind()`
   asks the host again.
6. **The cue table.** The compiled story exposes, per area, its cues in written order, each with its
   word, its `needs` lines as source text, its options with their `needs` and `wants`, the answer
   lines, and source spans. An editor can show a board or a form from it, and a debugger can show
   why each cue was or wasn't playable and why each area of an answer list was skipped. In Zig,
   `kreate.cue_table.Table{ .linked = linked }` reads it. The linked story carries no source text:
   each entry has its place, a file, a line and a column, where a host that has the sources
   reads a condition's text.
7. **Save and load** exactly the state of §8.1, with the patch rules of §8.11; `load_state`
   returns what it dropped (§8.11.5), which a game may log or show. Story tags are readable
   before any run (§9.4.2): in Zig, `story_tags_count()` and `write_story_tag(place, writer)`,
   its inline logic worked out on the state as it is, changing nothing.
8. **Language.** `set_language(pack)` between steps (§10.5), or without a pack for the source
   language; it is refused between a `pick` or `resume` and its step. In Zig a loaded bundle has
   the packs (`bundle.pack("de")`, §11.4.8), or `kreate.Packs` makes one of the story's files. It
   stays the host's to keep until the language changes; `story.language()` gives its code, and `story.direction()` which way it is written.
9. **Data.** `set_data(path, bytes)` replaces a data file between steps or while
   idle, checked against its schema (§3.6.9); it says
   whether the document was taken and, if not, where it fails and why, and it returns what it
   dropped (§3.6.9). `clear_data(path)` goes back to the shipped file, and returns the same. Both
   are refused between a `pick` or `resume` and its step. A menu that waits is collected again
   (§8.8.7). In Zig the host gives the memory, `data_memory_bytes(bytes.len)` long, which holds the
   replacement until the file is replaced again or cleared:
   `set_data(path, bytes, memory, &diagnostic, &lost)`. `translate_data(path, packs)` then gives
   the texts that the document changed their translations (§3.6.9), for as many languages as the
   host has data packs of; one made of other bytes is refused. They stand until the file is
   replaced again or cleared. Data is read by path as variables are,
   and a marked field reads in the current language: `get_value("cards.moth.name")` gives the
   German name while German is set, and `plural_of(n, "cards.hare.plural")` gives the form for
   `n` (in Zig both take the heap of rule 4). So the game's UI shows the same translated names
   as the story, and the game's own UI strings can live in a marked data file (`ui.ziggy`) and
   use the same catalogs (§18.15). A text template isn't read this way: `get_value` refuses
   one, and it is rendered (rule 11).
10. **Resets.** `reset(paths)` while idle (§8.12). `seed(n)` seeds every random stream (§8.13).
11. **Texts.** `render(path, slots)` renders a text template (§3.6.11), such as
    `cards.owl.rules`, with the slots given by name, in the current language, and gives the text
    with its emphasis and style spans and its line breaks, as a printed line has them (§9.1). It
    changes nothing and needs no run, so it may be called at any time, during a step too. A slot
    of the struct that the host doesn't give is null; a slot the struct doesn't have, or a value
    of another type, is refused (§13.3.11). A whole number fits a `float` slot too. These
    **texts** of a linked story need no story: in Zig, `kreate.Texts.init(linked)` reads them
    from the linked story's bytes, so a core shows a card's text in a menu, a test or a server
    with no story running. `texts.set_language(pack)` takes a language pack (§10.5) at any time,
    or null for the source language, and a story's own texts, `story.texts()`, follow the
    story's replacements (rule 9), and its language (rule 8) until they are given another.
    `texts.render(path, slots, &rendered)` writes into a `kreate.Rendered` the caller holds, at
    most 1024 bytes of text with its spans and breaks, and allocates nothing. Texts read the
    linked story they were made from: after a reload (§11.3.7) the host makes them again.
12. **Previews.** `preview(i)` tells what a pick of an offered option would call, so that a game
    can show what a choice costs before it is made: the extern routines the host binds, in order,
    with their arguments, and why the list ends there. It may be called while a menu waits, not
    during a step, for a greyed option too, whose rows are read as if it could be picked.
    1. The option's own rows run on a copy of the state, so `lose_hp(toll * 2)` after a row that
       sets `toll` reads what that row set. The rows after an `ask` whose option it is, and the
       cues that would play next, don't belong to it. Nothing of the story changes: not its
       state, its histories, its streams (§8.13), nor the menu. No routine is called, and no line
       is put together.
    2. A bound routine isn't called, so what the host would change during the call (rule 5) isn't
       known: a variable that it sets there reads as it was. An unbound routine isn't listed, but
       its rows run, and the bound ones they use are listed.
    3. The list ends with the option's rows, or at a `finish`: then it is whole. It ends sooner,
       and says so, where the rest isn't known yet: at a `go`; at an `ask`; at a waiting use, which
       is its last call; at a draw (`@random`, `@random_item`, `@shuffle`), as a preview never
       gives away a roll; at a bound extern function that is read after a listed call, which
       may change what it gives; and where it is full, at 32 calls (§13.1).
    4. A run-time error in the rows, which the pick would meet too, is returned to the host; the
       run goes on, and the menu still waits.
    5. In Zig, `story.preview(place, memory)` gives `calls`, each a routine's record and its
       arguments, their `heap` and the `end`, whose `is_whole()` is rule 3's. It is in the host's
       `memory`, `Story.preview_memory_bytes(linked)` long, until the host uses that again.

### 11.2 Story tests

```text
// tests/lantern_fair.krtest
seed 7
level fair
send talk(fair.fenn)
expect fair.fenn: (bright) | Lanterns! Paper lanterns, one wish each!
expect options: "Buy a lantern for 3 coins", "Haggle", "Ask what's on tonight",
    "Ask about her brother", "Leave"
pick "Haggle"
send near(fair.tam)
expect fair.tam: (booming)
```

A story test drives the story through the host interface, as a game would, and checks what
it prints and offers. It is a tool file format, not part of the language: it adds no keyword.
Story tests are how the samples are checked, and they replace the
ink harness's action files ([04_lantern_fair.actions](04_lantern_fair.actions)).

1. **Files.** A story's tests are `tests/<name>.krtest` in the story folder; `kreate test` runs
   them all, or the files it is given (for a one-file story: `kreate test 02_market_days.krt
   tests/x.krtest`). Each file starts from a fresh story: every variable at its starting
   value, no history, no level loaded, the random streams unseeded, no data replaced. The test
   runner stands in for the game: every use of an extern routine is recorded as a host call
   (checked by `expect call`), a waiting one waits for `resume` (checked by `expect wait`), and
   the routine's fallback rows, if any, still run. Extern functions give their fallbacks until
   a test fixes their result with `set`.
2. **Lines.** One command per line; the list of `expect options:` may wrap after a comma.
   Blank lines and `//` comments are skipped. Names are paths from the story's root
   (`fair.fenn`, `harbour.pip`, `coins`). Text after `|` is compared as printed (§9), with
   markers removed, emphasis and styles shown as plain text, and the space a glued line ends
   with left out. A value is a number, `true` or `false`, a `"text"`, an item, or a set:
   `.hare + .moth`, or `[]`.
3. **Commands that act:**
   - `seed N` reseeds the RNG, as `@seed_random(N)`;
   - `level PATH` acts as if that level's scene were loaded (`set_level`, §8.9);
   - `start PATH` starts a run in an area, with optional settings as in `go`;
   - `send talk(P)`, `send near(P)`, `send enter(P)`, `send use(P, .item)`,
     `send happen(.item)` send an event (§8.7); a bark it answers prints at once; settings
     follow the event's arguments (`send happen(.sacrificed, spent = .moth)`);
   - `set PATH = VALUE` sets a variable, as the host's `set_value`; `set F = VALUE` and
     `set F(ARGS) = VALUE` fix what an extern function returns, for those arguments, as a
     bound host would;
   - `seen PATH` marks a cue, option or area that never played as played once, as if it had played,
     been picked or been visited (§6.5), so a test of a later cue doesn't replay the earlier ones
     (`seen table.sacrifice.first` passes a `once` tutorial cue);
   - `resume` ends the waiting use, as the host's `resume()`;
   - `language CODE` switches the language, as `set_language` (§10.5): lines are then compared
     as printed in that language, and data overlays apply. CODE is one of the manifest's; its
     pack is made from the story's catalogs and overlays, and a broken one fails the test at that
     line;
   - `data PATH "FILE"` replaces a data file with FILE, a path from the story folder into its
     `tests/` folder (`"tests/daily_relics.ziggy"`), as
     `set_data`; a document that is refused fails the test at that line, with its place;
   - `pick "TITLE"` picks the offered option with exactly that title (greyed ones too, to test
     a refusal); `pick N` picks the N-th offered option, counting from 1;
   - `save` saves the state; `load` loads the last save, as a game would (§8.11).
4. **Commands that check:**
   - `expect SPEAKER: (TONE) | TEXT` and `expect | TEXT`: the next printed line since the last
     command that acted. `expect SPEAKER: (TONE)` without text accepts any text of that speaker and
     tone (for `@shuffle` lines). Lines not expected before the next acting command are skipped, so
     a test may check only the first lines of a step.
   - `expect options: "A", ~"B"`: the exact menu now waiting, in order; `~` marks a greyed
     option.
   - `expect var PATH == VALUE`: a variable, or a history by path, has that value (VALUE is a
     literal, an item or a set).
   - `expect ended`: no run is active, and every printed line has been read.
   - `expect call NAME(ARGS)`: the next host call since the last command that acted was that
     extern routine with those arguments (literals or items); `expect wait NAME(ARGS)` also
     checks that the run waits on it.
   - `expect render PATH(SLOTS) | TEXT`: the text template at PATH, rendered with those slots
     as `render` does (§11.1.11) in the test's language, prints TEXT, compared as a printed
     line is: `expect render cards.owl.rules(damage = 6, draws = 2) | Deal 6 damage. Draw 2
     cards.` A slot left out is null, and a line break in TEXT is written `\n`. It needs no run
     and acts on nothing. A path that names no template, a slot its struct doesn't have and a
     value of another type are errors of the test, as of its other names.
5. **Results.** `kreate test` prints each failure with its file and line, what was expected
   and what came; it exits with a failure status if any test failed. Tags and notes are not
   checked.
6. **What the tests leave out.** A mistake in a row that no test runs passes every test. `kreate test
   --cover` names, after the results, each option that no test picks and each cue that none plays,
   with its place in the script, and then fails if there is one:

   ```text
   healer_wagon.krt:12:9: no test picks healer_wagon.keep_walking
   healer_wagon.krt:20:9: no test takes the fallback of healer_wagon.asleep
   kreate: the tests leave out 0 of 14 cues and 2 of 9 options
   ```

   It goes over all the tests of the command, in whatever language they pick. A bark's cue and
   a side cue that joined count as played; a cue marked with `seen` doesn't, nor does a greyed
   option that was picked, as its refusal plays and not its rows. An option without a name is named by
   its title as written and its cue. Which refusals and branches ran isn't said.

### 11.3 Embedding in a Zig core

A game whose rules live in a Zig core embeds kreate as a Zig package. The core owns the game;
kreate owns the story and its copy of the data. The Godot plugin (§12) is built on the same API.

1. **Allocation.** `kreate.Story.init` takes the linked story and fixed buffers sized by it:
   `linked.sizes()` gives the story's own counts (variables, areas, cues, streams, data
   bytes), each at most the limits of §13.1, so a small story reserves little. Nothing
   allocates after it, as TigerStyle asks.
2. **The calls** are §11.1's, as Zig functions: `step`, `pick`, `resume`, `stop`, the five events
   with settings and `drop_if_busy`, `would_play`, `set_level`, `set_language`, `reset`, `seed`,
   `preview`, `get_value`, `get_history`, `plural_of`, `current_area`, `set_value`, `set_data`,
   `translate_data`, `clear_data`, `save_state` and `load_state`.
3. **Bindings.** `kreate bind --zig` writes a Zig file from the linked story: every story enum
   as a Zig `enum` (Moment, NodeKind, OutcomeId), every schema's types as Zig structs, a
   `Level` enum with one item per level folder (`story.set_level(.map)`), a `Character` and a
   `Prop` enum with an item per path, and an `Actor` that is either, for the events about an
   actor (`story.near(.oskar)`, `story.talk(.{ .character = .@"fair.fenn" })`, §8.7.1), `use`
   and `happen` typed by each item's event data
   (`story.happen(.card_sacrificed, .{ .spent = .owl })`, §3.6.5), each event also as
   `happen_or_drop` and the like (§8.7.5), an `Area` enum with an item per path for `start` and
   `would_play` (below), typed reads of marked data text (`story.text(.cards, .lantern_moth,
   .name)` reads `get_value("cards.lantern_moth.name")`), typed renders of text templates
   (`texts.render(.cards, .owl, .rules, .{ .damage = 6, .draws = 2, .summons = null },
   &rendered)`, its slots the struct's generated type, `story.data.cards.Card.CardText`, and its
   language a `Language` as for the story, `texts.set_language(.de)`;
   `story.Texts.init(&bundle)` gives the texts with no story running, a `Bound`'s `texts()` its
   own, and `texts.named` renders by path what is no top-level entry's), and a `Host` interface with one
   function per extern
   routine and extern function, typed by their parameters (§4.5.8): `int` is an `i32`, or with a
   range the smallest of `u8`, `i8`, `u16`, `i16` and `i32` that holds it (`int(1, 999)` is a
   `u16`), `float`
   an `f32`, `bool` a `bool`, `text` a `[]const u8`, and an enum its Zig `enum`. An extern
   parameter without a type is an error of `kreate bind`. So a renamed level folder,
   character, prop, area, data field or setting fails at `zig build`; the string forms of §11.1
   stay for hosts without bindings, such as the Godot plugin. Every function of `Host` is
   optional: the core declares those it implements, and a missing one is unbound, so its
   fallback runs (§11.1.5) and the dock and `kreate check --notes` list it as unbound. A declared
   function whose name or parameters no longer match the story fails at comptime, so a story
   that renames a routine or changes its parameters breaks the core's build, not the running
   game, and so does an enum case the core switches on exhaustively. The bindings of a strict
   build (`kreate.addStory` with `.strict`, or `kreate bind --zig --strict`) need every extern:
   a `Host` that lacks some fails at comptime, in one error that names each. A host without
   bindings has no such check: its dock lists what it doesn't bind (§12.5.2).
   The file's `Bound(Context, Host)` is the story a core plays: `Host`'s functions take the
   core's `Context`, a pointer to its own state, before the extern's parameters, and a
   nested extern is named by its path (`pub fn @"market.leave_market"`). An extern function
   returns its fallback's type (items as a `std.EnumSet`, or one item alone), or an optional
   of it: null runs the fallback for that call. A core that carries out a waiting use between
   the steps reads its arguments, typed as `Host`'s function takes them, with
   `story.waiting_arguments(.fight)`: null unless a use of that routine waits. They stand until
   the step after `resume`, and a load gives them back. It reads a call of an option's preview
   (§11.1.12) in the same types with `story.call_arguments(&preview, call, .lose_hp)`: null unless
   it is a call of that routine. A setting whose schema field is optional
   is an optional of the struct, null by default and then not sent; a list of items is a
   `std.EnumSet`. A linked story the bindings weren't written from is refused (`BindingsDiffer`)
   by `Bound.memory_bytes(linked)`, which a core calls when it loads the story, as well as by
   `init`, which makes the `Bound`: what the one takes, the other does too.
   Areas are started by their item: `story.start(.@"map.ferry")` and
   `story.would_play(event.area)` need no settings, so the area may be one the core's data chose at
   run time. `story.start_with(.arrival, .{ .kind = .initOne(.rest) })` and `would_play_with` set
   variables of an area named where they are called, typed as the area declares them: each is
   optional, one left out keeps its starting value, and items are a `std.EnumSet`. A variable whose
   type Zig can't hold (the items of several enums, a data value) has no field. A linked story
   that lacks an area the bindings name is refused; one that has more is taken, so a writer may add
   an area to a running dev build (rule 7).
   A `Bound` is made from a **bundle** with the story and its packs: `story.init(&core, &bundle,
   memory)`. A release build loads the embedded one (`kreate.Bundle.load_trusted(story.bundle(),
   …)`, §11.4.2), and a dev build makes one of the story it linked itself (`kreate.Packs.bundle`,
   §11.3.7). What the bundle borrows is the host's to keep as long as the story plays.
   `Language` is an enum of the manifest's codes, the source language first (`.de`, `.de_AT`), or
   of `en` alone. `story.set_language(.de)` prints in that language from the bundle's pack of it
   (§10.5), which is loaded already, so it takes no memory and can't meet a damaged one.
   `story.language()` gives the current one, and `story.text` reads in it, while `story.data` has
   the source's texts.
   Each data file's types stand under its path (`story.data.outcomes.Outcome`), nested as its
   schema nests them: `int` an `i32`, or with a `kreate: range` the smallest integer that holds
   it (rule 3), `float` an `f32`, `?T` an optional, `[]T` a slice, a field's default
   the same default in Zig (`cost_gold: i32 = 0`), a
   map keyed by an enum a `std.EnumArray`, any other map a slice of entries in written order,
   an item its Zig `enum`. An enum's items stand in the story's order, so `@backingInt(item)` is
   the item's place: for a map marked `kreate: enum`, that of its key as written, from 0. A
   path marked `kreate: area` is an `Area`: a field's type, and a
   marked map's keys, whose entries are then `KeyedEntry(Area, T)`. A document that names an
   area the bindings don't have, one added since the build, is refused as another type is. A
   field of plain `any` is left out. `text` and `render` read an entry of the file's top level, or
   of a map keyed by an enum in a field of its root struct, which is named before the entry:
   `story.text(.cards, .{ .cards, .strike }, .name)` reads
   `get_value("cards.cards.strike.name")`. A text deeper down has the string form.
4. **Data.** kreate loads every data file once. A core reads the data in one of two ways, both
   with kreate's own Ziggy reader, so the story and the core never read the same bytes
   differently:
   1. **Through the story.** `story.data(.outcomes)` gives a `*const Outcomes` of the generated
      type, so a `set_data` or a hot reload reaches the story and the core at once. The core
      calls the `Bound`'s own `set_data(.outcomes, bytes, memory, &lost)` and
      `clear_data(.outcomes, &lost)`, not the story's, which don't decode the document again.
      Their memory, `data_memory_bytes(.outcomes, bytes)` long, also holds the decoded values.
   2. **Into its own types.** The package's module `kreate_data` decodes one document into a
      Zig type the core declares, with the value rules of §3.6.4 and the markers of §3.6.3,
      into fixed buffers, and checks it against its schema: a field the schema and the type
      don't agree on is a decode error naming both. A field the document leaves out takes the
      schema's default (§3.6.4); a Zig field may give none of its own, and one that gives one
      must give the schema's, or none for a union's case with a value, as a decode can't tell
      those apart. A `kreate: area` field, or such a map's key
      in a `kreate_data.KeyedEntry`, decodes into an enum of the core's, the bindings' `Area` for
      one, or as text. It needs no story, so a core loads and
      tests its content without one. Such a core decodes the same bytes it gives the story,
      and decodes them again on every reload that changes them (rule 7).

      A core that keeps its content in lists of its own decodes a keyed map into a list of
      `kreate_data.Entry(T)`, in written order, and a `kreate: item` field into the item's
      **place** in that list: a number (`u16`), or a non-exhaustive enum the core declares for
      such ids, `const RelicId = enum(u16) { _ }`. An exhaustive enum or a text takes the item's
      name, as before. The items are those of the document's own map (its root, or a field of
      its root struct) or of a marked union of its schema; those of another document are given,
      `.items = &.{.{ .enum_name = "Relic", .names = kreate_data.keys_of(relics, &keys) }}`.
      A field whose enum's items aren't known is an error naming the type and the schema's place,
      and an item that isn't among them one naming the field. An extern's typed parameter then
      needs no lookup and no copy of a name: `@backingInt(relic)` is the core's `RelicId`, and
      stays good after the call. That holds while the core and the bindings read the same keys in
      the same order. A replacement may write them in another (§3.6.9): a core that keeps places
      goes by the names there.
5. **Seeds.** The core owns the game's random numbers. Before it sends the event that begins
   an attempt, it calls `seed(attempt_seed)`, so the story's streams (§8.13) follow the
   attempt's seed. A core may also seed before each conversation it starts, from a stream of
   its own, so one conversation's rolls never depend on how many the last one made.
6. **Saves.** The core writes one save: its own state and the bytes of `save_state()`. On load
   it calls `load_state` and then, if the story waits on a use (§8.11.4), shows that screen
   again from the routine and arguments `step()` reports. `state_hash()` gives a 64-bit hash
   of the bytes `save_state()` would write, which are canonical (sorted by path, §8.11.1), so
   the core makes it a part of its own state hash without writing a save. The hash is Zig's
   `std.hash.Wyhash` with seed 0; the package's tests pin known outputs, so a Zig release that
   changed it would fail kreate's build instead of every hash a core has recorded. An offered
   option's `key` (§11.1.1) is the same hash of the bytes `write_option_path` writes, pinned
   likewise. A core whose replays hold its picks records the place and the key, and plays a
   recorded pick only if `find_offered(key)` gives that place; `write_option_path` is for a
   replay that keeps the path as text. To name a recorded key, a core lists every option when it
   loads the story: `option_count()` of them, each record's path and `option_key`, which need
   no run.
7. **Hot reload, in dev builds only.** `Story.reload(linked)` swaps in a newly linked story
   between steps, with the patch rules of §8.11: it links into a second fixed arena of the
   same size, so a dev build reserves twice the memory, moves the state across and frees
   the first arena only after the swap; a failed link or a failed reload keeps the old story
   running. While a waiting use is pending it is refused (`UseWaiting`): the core reloads
   after the step that follows `resume`. The loaded level stays, by its name. A language pack belongs
   to the old story, so it goes, reported (`dropped_language`), and the host sets the new one's.
   A core with bindings gives the new story as a bundle with its packs, `reload(&bundle, …)`, and
   goes on in its language. It
   is refused a story whose enums, levels, actors, externs, languages or data types aren't
   those it was built with, or that lacks one of its areas, as they are compiled in. The core keeps no pointer into
   the story's data across a step (`story.data` is asked again), and a menu that waits is
   offered anew. A dev build links the story itself: `kreate.link(files, buffers)` imports
   and links it from its files' bytes in memory, as the editor does (§12.5.1), with the
   errors of §13.2. `kreate.Watcher` gives it the files: the host polls it, once a frame if
   it likes, and a save of a `.krt`, data, schema or tool file gives every file's bytes and
   the paths that changed, came or went. It gives them once no file has changed for a moment
   (100 ms by default), so a save of several files is one reload and a half-written file
   isn't read; a file whose bytes stay the same gives nothing. With the option `catalogs` it
   gives the languages' catalogs too, `l10n/CODE.po`, and a saved translation is a change: a core
   that plays in another language makes the packs again from the same files
   (`kreate.Packs`), for the bundle it reloads with. With the option `tests` it gives the
   story's tests (§11.2.1), which the link passes over: `tests/*.krtest` of a folder, or beside
   a script those whose names begin with the script's, as `kreate learn` runs them (§11.4.9).
   A release build compiles
   reload, `kreate.link` and the watcher out.
   1. **Data reloads mid-run.** A changed data file or schema reloads with the story, during a
      run as well as while idle. `reload` returns the paths of the data files whose
      document, as the story reads it, or whose schema has other bytes than before
      (`changed_data`; a replaced file whose shipped document alone changed isn't one), so a
      core that decodes into its own types (rule 4.2) decodes them in the same step and patches
      its own state by its own rules, before the next step. Items the new
      data no longer has are dropped from the story's state by §8.11.5. A host replacement
      (`set_data`) stays over the reloaded file, in the memory it has, and is checked again
      against the new schema and story; one that no longer fits, or whose file is gone, is
      dropped and reported (`dropped_data`), and the shipped document stands.
   2. **Replayable.** A reload is a save and a load (§8.11): what it keeps and drops depends
      only on the story's state and the new linked story, never on time or on which files were
      saved first. It returns what it dropped, as `load_state` does. So a host that records the
      reload in its replay, at the step where it happened and with the new files' bytes, plays
      the same run again, reload included.
8. **The console.** A dev build may open the console of §11.4.3 over a local socket, so a
   writer sends moments, sets variables and records a test while the real core plays.
   `kreate.Console` listens with TCP on 127.0.0.1 alone, on a port the core names or a free
   one, and speaks plain lines of UTF-8 both ways: any tool is its client
   (`nc 127.0.0.1 PORT`), and kreate brings none.
   1. **The core plays.** It polls the console once a frame between two steps, as it polls the
      watcher. A poll never waits, runs one typed line at most, and says how the core goes on:
      `step` after a line that started or moved a run, `barked`, `changed` when a variable, the
      level or the waiting menu may be another, else `nothing`. A line typed while a run plays
      waits until the run waits for a pick or a `resume`, or ends.
   2. **What it shows.** The story reports to an optional observer in it, which the console is:
      every step's lines, calls and menus, and what the core itself does, as `game: send talk(pip)`.
      An observer of a tool's own also hears which area answered an event, one that waited too, and
      why each area before it was skipped (§8.7.3), as the Godot plugin's does (§12.5.4), and each
      cue that plays and option that is taken, as `kreate test --cover` does (§11.2.6).
      The core calls the story as it does without a console. Its extern functions answer, so
      `set F = V` is refused for them, and so is `data`: a saved data file reloads (rule 7), and
      the core decodes it again. `language CODE` switches to a pack that the core gives
      (`packs`), and without that only back to the source language. `print` needs the link that
      the core made of the story (`linking`), and each one it reloads with (`set_linking`). The
      observer stays over a reload; a new story is given to `attach`.
   3. **What it saves.** `save-test` writes what both did: the core's own events and picks as
      commands, what its extern functions gave as `set` lines, and what it did within a step,
      which a test can't do there, as a comment. The test is played at once on a story of its
      own, and the console says which of its lines fail as it stands. A session in which the core
      loaded a save isn't written.
   4. **Who may type.** One client is served at a time and a second one is told so. A web page can
      make a browser connect to 127.0.0.1, so a connection whose first line is no console
      command, as an HTTP request's isn't, is closed and nothing of it runs. A line
      longer than a story test's, or one the connection ended within, never runs. A client that
      doesn't read is dropped, so it never holds the core up.

   A release build that doesn't name `kreate.Console` compiles none of it.

### 11.4 The command line

1. **Commands.**

   | Command | Does |
   |---|---|
   | `kreate init DIR` | writes the tool files' schemas from the templates (§3.7) into the story's folder, but for one that is there already, and git's pre-commit hook, which runs `kreate lines` when a commit touches the story (rule 4) |
   | `kreate check [DIR] [--notes]` | imports and links the story and reports every error, and in one line how much the dock's information list has of each kind (§12.5.2), externs for a host to bind among them; `--notes` lists them, each with its place; writes nothing |
   | `kreate build [DIR] [--strict] [--compress] [-o FILE]` | checks, then writes the story's bundle, the linked story with its language packs (§10.5) and tool files (without `-o`, `NAME.kreate.bin` beside the story's folder or script, named after it, §11.4.8); `--compress` deflates its entries; `--strict` also refuses event areas that no `kreate: area` field or key names, the texts a story's lock file doesn't have (§10.2.6), and, in a language's catalog, the fuzzy lines (§10.3.2) and those that break a rule |
   | `kreate bind --zig [DIR] [--strict] [-o FILE]` | writes the Zig bindings (§11.3.3), to standard output without `-o`; with `--strict`, a `Host` that lacks an extern doesn't compile |
   | `kreate test [DIR] [FILES] [--cover]` | runs story tests (§11.2); with `--cover`, names the options and cues that none of them reaches, and fails if there are any (§11.2.6) |
   | `kreate play [DIR] [--start PATH] [--language CODE]` | a stand-alone reader with the console (rule 3) |
   | `kreate learn [DIR] [--init] [--list]` | the tutorial kreatelings (rule 9): checks its lessons in order and stops at the first that isn't solved, then checks it again on every save; `--init` writes a fresh copy of the lessons, into `kreatelings/` without DIR; `--list` names each lesson and whether it is solved |
   | `kreate fmt [FILES\|DIR] [--check] [--stdin]` | writes kreate files in the one layout of §2.7 and names those it changed: the files given, or every `.krt` and `.kreate` file of the folder, without an argument the current one; `--check` writes nothing, names the files that would change and fails if there is one; `--stdin` formats standard input to standard output, for editors. A file with a syntax error is reported as `kreate check` reports it and stays as it is, and the others are formatted. Ziggy files are `ziggy fmt`'s |
   | `kreate lsp [--story-memory MIB]` | the language server, for editors (§11.5), over standard input and output |
   | `kreate watch [DIR] [--notes]` | relinks on every save and reports what `kreate check` does; a running dev build watches the story itself (§11.3.7) |
   | `kreate lines [DIR] [--check] [--merge] [--minor ID]` | gives the texts line IDs, in `l10n/lines.ziggy` (§10.2), and writes the catalogs' template, `l10n/story.pot` (§10.3.6); `--check` writes nothing and fails if either is behind |
   | `kreate export CODE [DIR] [--format po\|csv\|xliff] [-o FILE]` | writes the catalog of a language of the manifest, to standard output without `-o`: the story as it is, with the translations `l10n/CODE.po` has (§10.3.8); refuses a story with a text that has no line ID |
   | `kreate import CODE FILE [DIR]` | checks a translation (§10.1.6) and merges it into `l10n/CODE.po`, the only command that writes that file (§10.3.9); FILE is CSV if its name ends in `.csv`, XLIFF if in `.xlf` or `.xliff`, else PO; fails if it refused an entry, and takes the others |
   | `kreate import --check [DIR]` | checks every language's catalog and says how far each is; writes nothing |
   | `kreate lines`, `export`, `import` and `build` with `--mod MOD` | the same for the texts that the data files of a mod changed, in the mod's own folder (§10.2.8); `build` writes only the mod's bundle of data packs, `MOD.kreate.bin`, and nothing for a mod that changes no text |
   | `kreate preview CODE [DIR]` | writes the story with the texts of a language in their places, for reading, to `l10n/preview/CODE/` (§10.3.4) |
   | `kreate voice [DIR] [--language CODE]` | writes the lists of what each character's actor records, in the story's language or another, to `l10n/voice/CODE/` (§10.6) |
   | `kreate stats [DIR] [--language CODE]` | counts the story's texts, their words and characters, and with a language what its catalog has of them (rule 7); writes no file |

   Every command exits with a failure status on an error, so CI runs `kreate check`,
   `kreate test`, `kreate fmt --check`, `kreate lines --check` and `kreate import --check` as they
   are.
2. **Zig builds.** The kreate package is the repository itself: its root offers the modules
   `kreate` and `kreate_data`, and gives `build.zig` one step,
   `kreate.addStory(b, .{ .root = b.path("story"), .strict = optimize != .debug })`: it runs
   `kreate build` and `kreate bind --zig` into the build cache, both strict if it is, and gives the
   core a module with the story's bundle (rule 8) and the bindings, and runs again when a file of
   the story folder
   changes, comes or goes, a catalog (`l10n/de.po`) among them. The module is the bindings' file:
   `story.bundle()` is the embedded bundle, for `kreate.Bundle.load_trusted`, and what that gives
   is what the bindings take, its language packs for their `set_language` (§11.3.3). With
   `.compress = true` its entries are deflated. `story.kreate` is kreate. The bindings are
   never checked in, so they can't
   go stale. The linked story it embeds is byte for byte what `kreate.link` gives for the same
   files (§11.3.7), so a release build that embeds it plays as a dev build that links at run
   time; the package's own tests check that for every sample, with equal state hashes after
   the same picks.
3. **The console** speaks the commands of §11.2.3 (`send`, `start`, `pick`, `set`, `seen`,
   `resume`, `level`, `language`, `data`, `seed`, `save`, `load`) and prints what the story
   prints, as a test would see it: each line, host call and run's end as `expect` would name it,
   and a menu as its options with the number `pick` takes. The commands that check are a test's
   alone. A line that is refused says why, and the story plays on. `save-test NAME` writes the
   commands typed since the last fresh state, with an `expect` line for every printed line, menu
   and host call, as `tests/NAME.krtest`, which passes (in a dev build it may not, §11.3.8.3).
   A refused command isn't written, a pick by number is written with its title, and a test that is
   there already stays. A session whose story met an error isn't saved: a test fails at one. One
   that began in another language than the source's begins with `language CODE`. In `kreate play` extern functions give their fallbacks
   and extern routines are recorded, as in a test; in a dev build (§11.3.8) the core answers
   them. `back`, `again` and `reload` play the session again (rule 5), and `print` evaluates an
   expression (rule 6).
4. **The pre-commit hook** that `kreate init` writes runs `kreate lines` when a commit touches
   the story's folder, and adds the lock file, its schema and `story.pot` to the commit. It needs
   `kreate` on the PATH. Without it, or when the story doesn't link, nothing is committed, and the hook says
   that `git commit --no-verify` commits all the same. It reads the working tree, so a text that
   isn't staged yet gets its ID too. A hook that is there already stays as it is; `kreate init`
   then says to have it run `kreate lines`. Hooks that git's `core.hooksPath` keeps outside the
   repository are left alone, since other repositories run them too, and a story in no repository
   gets no hook. Git shares no hooks, so each clone needs its own `kreate init`.
5. **Playing a session again.** A **session** is the commands that acted since the last fresh
   state, in their order, from the seed on, at most as many as §13.1 says. Played again on a fresh
   story it gives the same, for a story's output depends on nothing else. A reload (§11.3.7) keeps the state and
   plays nothing twice; a writer who has just read a line and mends it wants to see it mended, and
   for that the session is played again on the story as it is now. `kreate play` has it as three
   commands, and an editor's player (§11.6.3) does it after each change:
   - `reload` reads and links the story's files again and plays the session. A story with errors
     isn't taken: the errors are printed and the old one stays.
   - `again` plays the session from its start. `back` leaves out its last **turn** and what came
     after it, and `back N` its last N. A turn is a command that moves a run: `start`, `send`,
     `pick` and `resume`. It counts from where the story stands, and what waits (rule 4) is left
     out too.

   An event that no area answers changes nothing and isn't part of the session.

   In a changed story:
   1. A pick finds its option again. One with a name is found by its key (§11.1.1), or else by its
      title. One without is found by its title, or else by its key, or else by its place: it is the
      option that stands where it stood, if the menu is as long as it was and that option's title
      wasn't in it then. So an option may move and its title may be mended, and one that is gone
      isn't taken for its neighbour. The title counts only where one offered option has it. Once
      found, the pick is known by what the option is now.
   2. The playing **stops** at the first turn that can't be done any more: no option fits, the area
      is gone, the event is answered by nobody or its arguments aren't there, or no use waits. It
      says which one, and the story stands where it was before it.
   3. A `set`, a `seen`, a `level`, a `language` or a `data` that the story refuses is left out and
      named, and the playing goes on.
   4. What wasn't played stays in the session until the next command that acts, which takes its
      place. So a writer who deletes an option and puts it back is where they were.
   5. A session that began at the story's start (§8.2.1), and at no area that was named, begins at
      what is the start now. So the first area may get another name.

   In a dev build whose core plays (§11.3.8), these commands are refused: what a game did can't be
   undone.
6. **Evaluating an expression.** `print EXPRESSION` prints the value of an expression in the story
   as it stands. It is checked and evaluated as a condition would be, with the errors of §13.2, and
   its names are those seen from the area the run is in, or from the story's root while none is. It
   changes nothing: `@random` and `@random_item` are refused, as they would move a stream, and a
   variation isn't an expression. An extern function is asked, as by any condition. A run-time error
   (§13.3) is printed in place of a value, and the run goes on. It is a tool's, not the host's: a
   core reads variables with `get_value` (§11.1), and a release build has no compiler for it. An
   area's variable has no value before the first visit, and a data value that is no number, text or
   item is shown as its file has it. An expression is at most 1024 bytes long.
7. **Counting words.** `kreate stats` counts what a reader can see, as writers are paid by it and
   scenes are planned by it: the translation units (§10.1), but for the names of items and the
   language data. It gives the number of texts, their words and their characters: by what they are
   (lines, options' titles, text templates, other texts of the data, characters' names, tags), the
   lines by who speaks them, and by folder, each with what is below it. It also counts the areas,
   cues, options, functions, routines and variables.
   - **A word** is what stands between two spaces or em dashes and has a letter or a digit in it. So
     `well-known` is one, and a dash by itself is none. A Chinese or Japanese character (Han,
     Hiragana, Katakana) is a word of its own. For other languages without spaces, as Thai, the
     characters are the number to go by.
   - **A character** is a code point that prints, a space too.
   - **All choices count**, each once: those of a variation, an `{if …}` and a plural, as each was
     written and will be translated. A choice goes on the word before it: `stor{@plural(n): y / ies}`
     is one word.
   - **A value counts as none**, `{coins}` in a line and a text template's slot alike, and neither
     does what hangs on it: `{name}'s` is no word of the writer's.
   - **With `--language`** each number has beside it how much is translated, as a percentage of the
     source's words, and what the translation counts. Only the language's own catalog is read, and a
     fuzzy text counts as not translated. It is 100 % only when no text is left. Of a plural that a
     catalog has as a text for each form (§10.3.1), what the forms begin and end with alike counts
     once. It needs the line IDs (§10.2).
8. **The bundle.** What `kreate build` writes is one file, `NAME.kreate.bin`, that holds a story as
   a host plays it, with nothing of its source: the linked story, a language pack for each
   language of the manifest but the source, and the tool files a host reads, the cast and its
   schema as the story has them ([bundle_format.md](../docs/bundle_format.md)). It holds nothing
   of the engine's: portraits and voice takes stay the game's files. `kreate.Bundle.load` checks
   every byte of it, as the load of each image it holds does, so a host may load one it didn't
   build; `load_trusted` is for the one a build embeds. With `--compress` each entry is deflated
   and unpacked at load, into memory that `Bundle.memory_bytes` counts; without it, every entry
   is read where it stands. A mod's bundle, `MOD.kreate.bin`, holds its data packs, one for each
   language, which `translate_data` takes as they are. Its name doesn't end in `.kreate`, so no
   tool takes it for a script.
9. **kreatelings**, the tutorial, teaches a writer the language one idea at a time, as ziglings
   and rustlings teach theirs ([kreatelings-tutorial/](../kreatelings-tutorial/README.md)). Its
   lessons are stories with something missing or wrong, in the order of `lessons.ziggy`, which
   gives each its path, its hint, how it is checked and the keywords it is the first to use. A lesson is **solved** when it links
   without an error and its story tests (§11.2) pass; a lesson that has the writer write tests is
   checked with `--cover` too. Nothing else records progress: the first lesson that isn't solved
   is the one to do. A lesson's tests are where an editor finds them (§11.6.7): a folder lesson's
   own `tests/`, and for a one-file lesson those in `lessons/tests/` whose names begin with its
   script's. The manifest's schema is kreate's own, and the tutorial keeps a copy of it,
   `lessons.ziggy-schema`; at most 128 lessons, in at most 1 MiB. The check is a library,
   `cli.tutorial`, so an editor's tour of the lessons checks them as `kreate learn` does.
   - `kreate learn` prints what the first unsolved lesson needs: the link error, or the failed
     expectation, as `kreate check` and `kreate test` print them, and the lesson's own words
     from its comments stay the writer's guide. From its second failure in a session on, the
     hint follows. It checks again when a file of the tutorial is saved, as `kreate watch` does.
   - A lesson that passes is named done, with the path of its solution to compare with,
     `solutions/09_knots_to_tie.krt`, and the next lesson follows.
   - `--init` writes the lessons that this kreate embeds, so they always match it, and never
     writes over a folder that is there: every file, into a folder beside it that is then renamed,
     or none. kreate's own build embeds them from the package `kreatelings-tutorial/`; a game's
     doesn't, unless it asks with `-Dtutorial`, as an editor's plugin that offers the tutorial
     does. `cli.tutorial_files` has them.

### 11.5 The language server

`kreate lsp` speaks the Language Server Protocol over standard input and output, and logs to
standard error. It knows a story as the linker knows it and reports what `kreate check --notes`
reports (§11.4.1), so a story is checked without it too.

1. **Files.** It serves `.krt`, `.kreate`, `.ziggy` and `.ziggy-schema` files, so an editor runs
   one server per story and none of Ziggy's beside it (rule 6).
2. **Stories.** A file belongs to the story of the nearest folder above it that holds a
   `story.krt`, at most 8 folders up; a script without one is a single-file story (§3.1), and so
   are the Ziggy files beside it. Several stories may be open at once (§13.1): one more closes
   the one used longest ago, which is read again when one of its files is touched.
3. **Open files.** An open file's text is the editor's, saved or not. The story's other files are
   read from the disk, and read again when they change there, as `kreate watch` reads them. Closing
   a file goes back to the one on the disk.
4. **When it works.** Every change reads the changed file again at once, so its syntax errors show
   as they are typed. The story is linked once no change has come for 150 ms. While it doesn't link,
   the last story that did answers the requests below; what an edit has moved since is found at its
   new place, or not at all.
5. **Diagnostics** come for every file of the story, open or not, each file's as one list, and an
   empty list once they are fixed: the errors of §13.2 as errors, among them those of the markers
   (§3.6.3), of text templates (§3.6.11) and of the tool files (§3.7), and the information list
   (§12.5.2) as information. One with a second place, such as the declaration a name should be,
   names it.
6. **Ziggy.** The server does what is Ziggy's own too, for any Ziggy file, in a story or not:
   formatting, the errors of Ziggy's syntax and of a document against its schema, and a schema's
   fields and cases as completions, hovers and definitions. Ziggy's own module does the first
   two. It is built in at a pinned version, 0.3.0, so nothing depends on a `ziggy` on the PATH.
   Its errors and kreate's come as one list with no error twice: where an error of kreate's
   starts, one of Ziggy's on the same line is left out.

   A document's schema is found as Ziggy's server finds it: `X.ziggy-schema` or `.X.ziggy-schema`
   beside `X.ziggy`, else a `.ziggy-schema` in its folder or one above it, at most 8 folders up.
   An open schema counts as it is in the editor, and a change of it checks its open documents
   again.
7. **Requests.**

   | Request | Where | Gives |
   |---|---|---|
   | go to definition | a name or a step of a path in a script; a `kreate: area` or `kreate: character` string or key, a `kreate: item` value, a field, any other key of a map; a slot of a text template, and the table and the field of its `@field`; the NAME of a marker; in a schema a field, a case or a type | the declaration, item, key, value, or the field, case or type in the schema; for a folder, the script named like it |
   | hover | a declaration or a reference to one | it as it is written, by its full path: a variable with its starting value, a function with its parameters, an option with its title; and what its line doesn't say: a variable's type and how long it is kept, what a function gives, a character's tones, the notes of an extern routine |
   | | the `on` or the event of an `on` line | when the event is sent, and the areas it may answer with, in their order (§8.7) |
   | | an item, in any file | its entry's data (§3.6.5), the first 16 lines of it; a union's case as its schema has it |
   | | a field, in a document or schema | the schema's `///` lines, and what its marker means |
   | | a slot in a text template | its type and docs |
   | | a type in a schema, or a template marker's NAME | the struct with its fields, or the union with its cases, and its docs |
   | | any other key of a map | the type and the data of its entry |
   | formatting | a script | the layout of §2.7, as `kreate fmt` writes it; nothing for one with a syntax error |
   | | a document or schema | as `ziggy fmt` writes it (rule 6); nothing for one with a syntax error |
   | completion | a document | its schema's fields that aren't there yet, each with its docs; where a value may stand, a union's cases and what else its type takes, such as `true` |
   | | a script | the keywords that may stand there (§15), and the names seen from there (§3.4) that fit its form (§3.3) or lead to one that does, as a folder does |
   | | a path in a script, after `.` | the names that may stand there; an item's and data's fields |
   | | a script, after `@` | the built-ins that may stand there |
   | | the start of a line in a script | the story's own snippets too, if it has any (§3.7.5), each with its text, moved in as far as the line |
   | | after a speaker's `(` | the speaker's tones, with a cast (§3.7.2) |
   | | after `#`, and after a tag's key | the tag keys, and a union's cases, with a tag schema (§3.7.3) |
   | | after `/// kreate: ` | the kinds that fit the field, union or root below (§3.6.3); after a kind that takes a name, the enums, or the structs for slots |
   | | a `kreate: area` or `kreate: character` string or key, a `kreate: item` value | the paths, a step at a time, the items |
   | | a text template, after `{` | its slots and the forms (§3.6.11); in a form the slots that it takes, in a `@field` the data files that are tables, and after an item slot's `.` the texts of its entry |
   | find references | as go to definition | every place that names it, in scripts, documents and schemas; of a field, in whatever entry |
   | rename | as go to definition | rule 8 |
   | document symbols | a script | what it declares, as a tree, also of a script with a syntax error or a story that doesn't link |
   | | a document | the fields or keys at its top, and the keys of each map in a field |
   | workspace symbols | the open stories | the declarations, by their full paths, whose path has the letters asked for in their order: first those that are called so, by name or path, then those that start so, and shorter paths first; at most 256 (§13.1) |
   | code actions | an error whose fix the linker knows (§13.2.10) | the fix, each if there are two: a name or marker that was nearly right; a cast entry or a tone that is missing |
   | | the note of an event that no line answers | the first line that answers another event of its enum |
   | | the note of an event area that no data names | the data files that name others, at most 8 |

   Completion in a script goes by the text before the cursor, as it is, so a line that breaks
   there or elsewhere has it too. It offers at most 256 names (§13.1): of more, those that match
   what is typed. What a name means comes with the one that the editor shows.

   In a document, a marker says what may stand there, and the schema where there is none. As in
   a script, what is typed doesn't have to parse.

   A literal key of `@field` is a name like a step of a path, where the link knows what it
   steps into (§3.6.2). A path made at run time, `@field(grammar, kind)`, names nothing that can
   be found.

   A fix is an edit of kind `quickfix`, the preferred one when it is the only one for its error;
   it leaves every other byte of the file as it is, open or not. A place to look at is a command,
   `kreate.show`, for which the server asks the editor to show the file: an editor that can't
   show one when asked (`window/showDocument`) gets none.
8. **Rename** changes a declaration and every place that names it, in scripts and in data, in
   files that are open and files that aren't: renaming `.moth` renames the key `"moth"`. It is
   refused when the new name is a keyword or no identifier, when it is taken where the
   declaration lives, when any reference would then mean something else, and while the story
   doesn't link. Files and folders are renamed on the disk. After a rename the server says
   what else is to do: what saves made before it drop on load, when the declaration has state
   (§8.1, §8.11), and that the host binds it by name, when the bindings hold it (§11.3.3). Line
   IDs survive, as `kreate lines` sees a move (§10.2.3).

   The server links the story with the new name before it answers, so whatever the link checks
   refuses a rename: a field that kreate's own schemas have (§3.7), a tag's key that a script
   uses, or a setting of an event whose area has a variable of that name (§3.6.5), which are
   renamed by hand. What the link doesn't read stays as it is and is found by its own check: the
   tests (§11.2), by `kreate test`; a language's overlays (§10.1.7), by the build; and a key of
   `@field(thing, "name")` where nothing says what `thing` is, only when the line plays. The server
   names the first such key that is called as what was renamed.
9. **Memory.** The server reserves all its memory when it starts and never more: 1 GiB for each
   story that may be open, which holds the import and two links of some 4 MB of script, and one
   share for the messages and for reading a file. Memory that isn't used costs nothing. A story
   that needs more isn't linked: the server says so once, and its files still get their syntax
   errors. `--story-memory MIB` gives the stories more, or less. A message that is too long is
   refused, and the server goes on. Ziggy's module works in a share of its own: a file that needs
   more loses only what is Ziggy's.
10. **As WebAssembly.** The server is also built for `wasm32-wasi`, for editors that run it in
    their own process, as the VS Code extension does. It is the same server, but for what such a
    host doesn't have:
    - It has no clock to wait by, so the client says when no change has come for 150 ms (rule 4),
      with the notification `kreate/quiet`. The server asks for it in its answer to `initialize`,
      as the experimental capability `kreate.quiet`. From a client that never sends it, the story
      is linked at the next request that needs it.
    - It doesn't watch the disk: the client says which files changed there
      (`workspace/didChangeWatchedFiles`), which any client may do.
    - It sees the folders that are open in the editor and nothing outside them.
    - It has less memory to reserve (rule 9), so it holds fewer stories, or smaller ones.

### 11.6 The fizzy plugin

[fizzy](https://github.com/fizzyedit/fizzy) is an editor written in Zig that takes plugins as
libraries. kreate's puts what the other tools do beside the text, for a writer alone: the story
plays while it is written, and no game is needed. The dock of §12.5 is for the one who builds a
scene; what both have carries the same names.

1. **What is in it.** The compiler, the runtime and the language server are built into the plugin,
   and it needs no `kreate` command. Every open story is linked once, for all that follows.
2. **In the text** it gives what the language server gives (§11.5.7), as far as fizzy's text editor
   has a place for it: colours, completion with docs, hover, go to definition and formatting. It
   has none for the errors of the text yet, so they are in *Problems* and as a mark on the file
   in the file tree.
3. **Player.** It plays one session of the story (§11.4.5), beside the text.
   - It takes what is written, saved or not, once nothing was typed for 150 ms, and plays the
     session again. While the story has errors the last good one stays, greyed, with the first
     error above it.
   - It shows the lines with their speakers and tones, the options with the greyed ones, a divider
     at each turn, host calls apart from the text, tags if wanted, barks, and why a run ended. A
     line, an option or a call leads to its place in the script.
   - It picks, goes back one turn or to a divider, and starts again. It starts at the story's
     start (§8.2.1), at the area under the cursor, or with an event, a level and a seed of the
     writer's choice; the seed stays until changed. In a story without a start, to start again
     is to play the session's first turn again.
   - The plugin stands in for the host, as `kreate play` does: extern functions give their
     fallbacks or what the writer sets, extern routines are shown, and a waiting one has [Resume].
   - It plays in any language of the manifest, from the catalogs in `l10n/`.
4. **Problems.** The story's errors, and below them the information list (§12.5.2), but for what
   needs a scene. Each kind of information can be hidden. A quick fix (§11.5.7) is a button on its
   row. Comments that begin with `TODO` are listed too, in the panel only: they are no errors, and
   `kreate check` says nothing of them.
5. **Outline** and **Go to Anything**: the areas, cues, options, functions and variables of a file
   and of the story, its files, and any text in them. *References* and *Rename* are the server's.
6. **Variables.** Each variable's value and type, those that the last turn changed marked, and the
   writer's watched expressions (§11.4.6). Setting a value is a `set` of the session. How often
   each area, cue and named option played stands there too, and marking one as played is a `seen`.

   A watched expression has its value in the story as it stands, seen from the area the run is in,
   or why it has none, and a change of the story checks it again. If wanted, the values stand below
   each turn in the player too, where one without a value is left out. Up to 64 are watched in a
   story, some 4 KB in all, and each story has its own.
7. **Tests.** The story tests (§11.2) with their results: all of them or one is run, on the story as
   it is written, saved or not, and on the test as it is saved. A failure stands below its test, says
   what came instead and leads to its line. A result from before the story, the test or a catalog
   changed is marked as old. If wanted, a change of the story runs them all and a change of a test
   that one. While the story has errors none runs. The tests of a story of one file are those whose
   names begin with the script's. Once all ran, what they leave out (§11.2.6) is listed with its
   places and marked in the outline, until something changes: then the list is old, and the outline
   has no marks. In a test, *Play to Here* begins a session with its commands up to the line of the
   cursor, as far as they can be done, and checks nothing; the seed and the language that the test
   begins with are the session's. *Save as Test* writes the player's session, as `save-test` does,
   and never over a test that is there.
8. **Word Count.** The numbers of `kreate stats` (§11.4.7) for the story as it is written, saved or
   not, and for one of its folders, counted again after each change. While the player has another
   language, how much of it is translated stands beside them, from the catalogs as they are saved;
   while a text has no line ID yet, only the story's own numbers do, with the reason.
9. **The menu *Kreate*** begins things. *New Story* makes a folder, in the open one or in one that
   the writer chooses, with a `story.krt` that plays at once, and never in the folder of another
   story. *New Script* makes a file of the open story that begins with an area named after it; its
   name is seen from the story's root and may begin with folders. Neither writes over a file, and a
   name that the story couldn't have is refused. Another row writes the schemas of the tool files,
   as `kreate init` does, without the hook, which would need the `kreate` command.

   *Build Story* writes the story's bundle where `kreate build` does, and *Build Story
   for a Release* does as its `--strict`. Both take the files as they are saved, and write nothing
   while an open file of the story has changes that aren't. What was built, or the first reason why
   nothing was, is said at once, and the rest in fizzy's *Output*.

   Below are pieces of script for a writer who doesn't know the words yet: an area, a cue, a
   character, a spoken line with a tone, an option, one that is offered once, a condition,
   variations, a variable, a function, an answer to an event and a text template. One goes in at the
   cursor, as far in as its line stands, and below that line if there is something on it. Each links
   where it belongs and has the layout of §2.7.

   After them come the story's own snippets (§3.7.5), as they stand when the menu opens, those of a
   group in a menu of their own. They go in as the others do. A command inserts one by its title,
   which is the way to them on a Mac, whose menus can't change with the open file.

   The last rows are help, in the browser: this spec at the heading for what stands at the cursor,
   be it a word of kreate's, text, or what the line is; the writer's guide (§19); and
   [concepts.md](../docs/concepts.md).
10. **What it writes.** The text of files that the writer edits, renames in or formats; a new story,
    a new script, a test or the schemas, when asked for; and nothing else in the story's folder. A
    build writes beside it. The tour writes the tutorial when asked (rule 11). What it keeps for
    itself, such as watched expressions, hidden kinds and the tutorial's folder, is in fizzy's
    settings.
11. **The tour.** kreatelings (§11.4.9), the tutorial of `kreate learn`, as a tour of the editor.
    - With no folder open, the first page offers *Start the kreatelings Tutorial*, beside *New
      Story* and *Open Folder*. Nothing is written until the writer chooses a folder, with
      `Documents/Kreate` suggested: an empty folder gets the files of `kreate learn --init`, any
      other a new `kreatelings` in it, refused if that is there, and a tutorial's folder is taken as
      it is. Nothing is written over. The settings remember the folder.
    - Once they do and the folder still has the tutorial, the page offers *Continue the kreatelings
      Tutorial* in its place, which opens it at the first lesson that isn't solved. *Kreate ›
      Tutorial* does the same, or starts one.
    - The tour is on while the open folder is the tutorial's: opening or making a story leaves it.
      The view *Tutorial* stands in for `kreate learn`. It shows the lesson's number, title and
      task from its comments, and whether it is solved. While it isn't, it shows what kreate says
      and leads to its place. A button shows the hint, whenever the writer wants it. The lesson's
      pointer is a sentence with a button that opens the part of the editor it names. Once solved,
      its solution opens beside it, and *Next Lesson* goes on to the first that isn't solved.
    - A lesson is checked as the player plays (rule 3): the open texts, saved or not, in place of
      the disk's, and a test as it is saved. The lessons before it are checked again only when
      something changes on the disk. Progress is the lessons' own, as in the CLI.

---

## 12. The Godot plugin

This chapter is the plugin's contract: what a scene, a level designer and game code may rely
on. The plugin is a GDExtension written in Zig with gdzig, for Godot 4.7. Implementation
details, and which Godot and gdzig facts are verified, are in the round-5 exploration
([round5/DRAFT.md §4](explorations/round5/DRAFT.md)); they are not part of the language.

### 12.1 What a scene holds

A level scene holds nothing of kreate's but **Godot groups**: no kreate node class, property, path
or ID. A character's or prop's node is the one node in the group its handle names (`actor "Wren"` →
group `Wren`). Renaming or moving nodes, scenes, areas, cues and files unlinks nothing; only a
handle can go stale, and the lock reports it (§10.2.5).

### 12.2 Actors

1. The plugin asks who is in an actor's group when it matters, so nodes may come and go while the
   game plays. A character's group may hold several nodes, its copies (three of one enemy,
   talking cards dealt during play); the first in tree order is its body. A prop's group holds
   one node; two are reported when their scene is first seen, and the first in tree order is used.
2. A spoken line reaches the speaker's node: the bubble at its `BubbleAnchor` child, the animation
   named after the tone on its `AnimationPlayer`, the voice clip
   `res://voice/<locale>/<take>.ogg` (§10.6) on its `Voice` child. These child names are conventions, all
   optional. A missing node or a freed one makes the line show in the dialog box only.
3. Barks show over the speaker's node. A bark without a speaker is narration; how it is shown
   is the game's choice (the default box shows it as a line).
4. **The sender speaks.** In a run or bark started by an event whose sending node is in the
   group of a line's speaker, that line plays on the sending node. Every other line plays on
   the speaker's body. So the copy that was hit is the one that complains.
5. **The cast.** With a cast file (§3.7.2), the plugin shows a character's portrait in the dialog
   box, draws its bubble and name in its colour, and plays its voice on the audio bus that its voice
   setting names, if the game has one. A cast entry's tones name the animations of the character's
   `AnimationPlayer`. `Kreate.get_cast(character)` gives the whole entry as a `Dictionary`, with
   the fields that the game's own schema adds.

### 12.3 Events the plugin sends

| Event | Sent when |
|---|---|
| `talk(actor)` | game code calls `Kreate.talk(node)`, or the actor is clicked (rule 1) |
| `near(actor)` | the player's body enters a `kreate_near` zone of a character (rule 2) |
| `enter(actor)` | the player's body enters a prop that is an Area2D/3D |
| `use(actor, item)` | game code calls `Kreate.use(node, &"herring")` |
| `happen(item)` | game code calls `Kreate.happen(&"fireworks")` |

"The player's body" is a body in the group named by `kreate/player_group` (`player` unless the
project says otherwise). How long an actor that barked at the player stays silent when the player
comes near again is `kreate/bark_cooldown_ms` (5000). `kreate_near` is the plugin's own group, so
the scene still holds only groups.

1. `talk`: the node passed, or one of its 16 nearest ancestors, is in an actor's group. With
   the setting `kreate/talk_on_click`, a click on the actor's collision object sends it too.
2. `near`: the zone is an Area2D/3D child of the character's node, in the group
   `kreate_near`.
3. A zone, or an actor to click, is in its groups when it enters the tree.
4. `talk`, `use` and `happen` return what the event did (§8.7.6), as `KreateDirector.Sent`:
   `STARTED`, `BARKED`, `QUEUED`, `DROPPED`, `UNANSWERED`, `BUSY` or `UNKNOWN`. A node that is no
   actor's is `UNKNOWN` without a report, as a game may ask for whatever it clicked; an item or a
   setting that the story doesn't have is an error. The sending node (§12.2.4) is the actor's node,
   unless the call names another.

### 12.4 The director

The autoload `Kreate`, the script `addons/kreate/kreate.gd`, holds the runtime and all story
state, so state spans scenes. It offers `talk`, `use`, `happen` (each with settings, a sending
node and `drop_if_busy`), `start`, `would_play`, `pick`, `resume`, `stop`, `is_running`,
`get_value`, `get_items`, `plural_of`, `render` (§11.1.11, slots as a `Dictionary`),
`set_value`, `set_data`, `translate_data`, `clear_data`, `reset`, `seed`, `save_state`,
`load_state`, `get_dropped`, `set_language`, `get_language`, `get_languages`,
`is_right_to_left`, `get_cast`, and binds extern routines with `bind_routine(path)` and extern functions
with `bind_function(path, callable)`, until `unbind(path)`; a bound routine's uses arrive as
`host_call`. It emits the signals `run_started`, `line`, `bark`, `options`, `host_call(routine,
arguments, waits)`, `run_finished` and `unanswered`. After a `host_call` with `waits`, the game
calls `Kreate.resume()` when its fight, screen or animation is done. The level is the loaded
scene's name (§8.9): its file's, or its root node's for a scene without a file. An optional
`KreateDialogBox` shows lines, bubbles, portraits and menus; a game may use its own.

1. **The objects.** `line` and `bark` hand over a `KreateLine`: `speaker` (the node, or null),
   `character` (its path), `character_name`, `tone`, `text`, `line_id`, `take` (§10.4), `language`,
   `tags`, `spans` and `pauses` (their places counted in characters), and `glue`. `options` hands
   over an array of `KreateOption`: `title`, `available`, `answers` (it is available, or has a
   refusal), `index` for `pick`, `key` (§11.1.1), and `line`, the title's own `KreateLine`. A game
   may keep them.
2. **The order.** Every listener of the signals hears them in the order in which the story said
   them, whatever a handler calls. A call acts at once and gives its true answer; the signals it
   brings about come after those that wait. `pick` does nothing until the menu's `options` was
   sent, and the story plays its next step only once every signal was heard.
3. **Values.** A number, a truth and a text are Godot's own. An item is a `StringName`,
   `&"herring"`, and never a `String`, which is a text. A set is an `Array[StringName]`, but a set
   of one item reads as that item, as in a script; `get_items` gives an array of any set. Types
   are as strict as a script's (§6.3): `2` is no decimal. A struct, a map or a list of a data file
   isn't read whole, only the values in it, by their paths.
4. **Bound functions and routines.** A bound function's callable may read the story and change
   nothing. Where it returns `null`, or its object is gone, the function has its fallback. The
   `host_call` of a routine that doesn't wait comes in the middle of a step, after the lines before
   it, so the next line reads what the handler sets; an event it sends, and `stop`, wait for the
   end of the step, and the event's answer is `QUEUED`. The `host_call` of a waiting routine comes
   after the step, so its handler may call `resume` at once.
5. **Saves.** `save_state` gives a `PackedByteArray`, and `load_state` says whether it was a save.
   The game hears a load as the end of the run that was active and the start of the loaded one,
   then its menu or the `host_call` it waits on; signals of the state before that nobody heard yet
   go. The director sets the level again. What a load, `set_data` or `clear_data` dropped (§8.11.5,
   §3.6.9) is a warning, and `get_dropped()` names it. The streams (§8.13) are seeded at random when
   the game starts; `seed(n)` seeds them alike.
6. **Data and texts.** `set_data(path, text)` takes the document's text and `translate_data(path,
   packs)` the bytes of the mod's bundle (§11.4.8), or an array of the bytes of data packs, empty
   for none. `render(path, slots)` gives a `KreateLine` with `text`,
   `spans` and `language`, or null and an error.
7. **The language** is Godot's: `TranslationServer`'s locale, at the start and whenever it changes.
   `de_AT` is the story's `de_AT`, else its `de`, else the language it is written in.
   `set_language("de")` sets one whatever Godot's is, and an empty text follows Godot's again. A
   change takes effect between steps, so after the step of a pick that a handler made; a menu that
   waits comes again as `options`. `get_language()`, `get_languages()` and `is_right_to_left()`
   are for the game's own menus and text boxes.
8. **The box**, `res://addons/kreate/dialog_box.tscn`, knows of the story what these signals and
   calls tell, so a game's own can start as a copy of it. It shows the lines one at a time, glued
   ones together, and then the menu or nothing; a click or `ui_accept` goes on. As a game hears a
   `host_call` before the player has read the lines before it, the box has `is_reading()` and the
   signal `read_all`. `clear()` drops what waits, for a game that loads a save.

### 12.5 The editor

1. **The story's files** stay plain files: Godot imports none of them. The story is **linked** from
   them in memory, when a game started from the editor starts and, in the editor, after each
   save, from whatever program. Its errors are in Godot's output, and the last good story stays
   in use. An export plugin builds the story's bundle (§11.4.8), strictly (§11.4.1), and puts it,
   and not the story's files, into every exported game, whatever the preset exports, and the
   extension where the preset leaves it out. An exported game loads the bundle and links nothing.
   A story that a strict build refuses isn't exported, and the plugin says why. Godot's file dock
   shows the story's files, and its script editor opens them, as text files.
   There is nothing to enable: a project that has the folder `addons/kreate` has the plugin,
   which adds the autoload `Kreate` where the project has none and shows the `kreate/` settings.
2. **The Kreate dock.** It follows each save of the story and each change of the open scene.
   - *Cast*: characters and props with their nodes in the open scene, and [Link selected node],
     which sets the group and, if missing, writes the `actor` line into the file that holds the
     character, in one step that can be undone. The handle is the letters, digits and underscores of
     the node's name. Nothing is written when the story wouldn't link with it, or has errors.
   - *Events*: every answer line and the areas it reaches. [Try] plays the event on a story of the
     editor's own, from its start and in the line's level, as `kreate play` does: a number picks an
     option, and every command of its console works. A save of the story ends it.
   - *Problems*: the story's errors. In the open scene: actors of its level (the scene is named as
     the level's folder, §8.9.1) with no node, props with several nodes, a `kreate_near` zone
     whose parent is no character's, and tones that no animation is named after, where the
     character has an `AnimationPlayer`. As information, each of which can be dismissed for the
     project: unanswered events, actors that no line names, characters without an actor, event areas
     (`@event`) that no `kreate: area` field or key of any data file names (`kreate build --strict`
     refuses them, §11.4), extern routines and functions, which the host binds (strict Zig
     bindings refuse those it doesn't, §11.3.3), areas that can end by running out, paths to a
     `null` in the shipped data (reading it is a run-time error until the game replaces the file,
     §13.3.7), and cues and asks whose titled options can all be greyed with no exit among them
     (they can trap the player, §8.5.5).
   - [Open] opens the place in the external editor of Godot's settings. Without one, Godot's file
     dock shows the file.
3. **The inspector** shows, on a node in an actor's group, which character or prop it is and
   what its events reach, to read only.
4. **Debugger > Kreate** logs what the story does in a game that runs from the editor: every event,
   one that waited too, which area answered and why the areas before it were skipped (the `needs`
   line that doesn't hold, or a cue that has played and has no option left), every run's end ("run
   ended: nothing left in fair.coll_tent"), host calls, levels and reloads. A double click opens the
   line of the story. An exported game has no debugger and logs nothing.
5. **Hot reload.** Saving a `.krt` file, a data file, a schema or a tool file relinks the story.
   A game running from the editor watches the files itself and swaps to the new story between
   steps: it saves its state, loads the new story, loads the state with the patch rules (§8.11) and
   finds the actors and what is bound again. A use that the story waits for is over first. A menu
   that waits comes again as `options`, and `get_dropped()` names what was dropped. A failed link
   keeps the old story running, and says why. Exported games don't reload.

### 12.6 Who does what

- **Writer** (works in the `.krt` files, the Kreate dock and F6): writes the character, its
  conversation area and its `on talk` line; opens the level scene, selects the node and uses
  *Cast > Link selected node*; plays it with *Events > Try* or F6.
- **Level designer** (works in the scene; never opens a `.krt`): places the node and gives it
  the group (or uses *Link*); adds Area2D zones for props and `kreate_near`; reads *Problems*.
- **Programmer, once:** adds the addon, sets `kreate/story` and `kreate/player_group`,
  calls `Kreate.talk` from the interact code and `Kreate.use` from the inventory, connects
  `host_call`.

---

## 13. Limits and errors

### 13.1 Limits

Every size is fixed, per TigerStyle ("put a limit on everything"). An exceeded limit is an
error, at compile or link time where it can be known.

| Limit | Value |
|---|---|
| Files per story; folder depth | 1024; 8 |
| File size | 1 MiB |
| Areas per story | 1024 |
| Cues per area | 256 |
| Options per cue or `ask` | 16 |
| Side cues joined per cue | 16 |
| Options offered per step | 32 |
| Cues played per step | 64 |
| Calls per preview of an option (§11.1.12) | 32 |
| `needs` and `wants` lines per cue or option | 16 |
| `also:` rows per branch | 3 |
| Rows per cue, option or routine | 256 |
| Waiting asks (nesting of `ask`); waiting uses | 8; 1 |
| Variables (all scopes) | 4096 |
| Enums; items per enum | 64; 1024 (a set is a bitmap of 1 to 16 64-bit words, by its enum) |
| Variation sites; choices per site | 16384; 16 |
| Inline nesting | 3 braces |
| Routine depth; function depth | 8; 32 |
| Evaluation steps per starting value | 65 536 |
| Characters; tones per character | 256; 16 |
| Actors (characters and props); handle length | 256; 64 bytes |
| `on` lines; areas per line; queued events | 2048; 16; 16 |
| Line token length; tags per line | 1024 bytes; 8 |
| Text value length | 1024 bytes |
| Picks per story | 2^31 − 1 |
| Data files per story; data file size; nesting of data values | 256; 1 MiB; 32 |
| Languages; data overlays per language | 64; 256 |
| Translation units per story (§10.2.1), checked by the translation tools | 262 144 |
| Lines, and declarations, of the lock file, retired ones too (§10.2); its size | 1 048 576; 256 MiB |
| Size of a language's catalog (§10.3) | 256 MiB |
| Entries of a bundle (§11.4.8); an entry, unpacked; a bundle | 66; 64 MiB; 256 MiB |
| Cast members; tones per member; tag keys | 256; 16; 256 |
| Entries per data map or array | 4096 |
| Slots per text template; rendered text template | 32; 1024 bytes |
| Random streams | one per area (1024) |
| Folders per `@reset`; settings per event | 16; 16 |
| Extern functions | 1024 |
| Parser nesting (explicit stack) | 32 |
| Errors told of a file, and of a story; the rest are counted | 256; 256 |
| Commands in a session that can be played again (§11.4.5) | 4096 |
| Language server (§11.5): open stories; open files; a message; a hover's text; names per completion; snippets of a story's own; references of one name (none are listed when there are more); workspace symbols per search; changed files told of at once (with more, every open story is read again) | 4; 256; 8 MiB; 4 KiB; 256; 256; 65,536; 256; 1024 |

### 13.2 Compile and link errors

1. **Lexical:** `//!`; a tab or control byte in a line token or string; an unclosed string; a
   bad escape; glue on a TAG or a `do` title; a line sigil inside inline code; inline
   logic deeper than 3 braces; a stray `\r`; a number that runs into a letter (`1var`).
2. **Syntax:** anything the grammar of §14 rejects. A keyword where a tone stands (`(bark)`) gets a
   diagnostic that suggests `(@"bark")`.
3. **Names:**
   1. a duplicate name in one scope, including two options of one area;
   2. an unresolved name or path;
   3. a reference whose form doesn't match the declaration's kind (§3.4.4);
   4. an ambiguous bare `.x`, or an item name used twice in the story;
   5. shadowing a visible name; declaring a name `true` or `false`;
   6. a bare self-name (§6.5.5), a self-timing `@picks_since` (§6.5.5);
   7. an unknown built-in, or a built-in used in the wrong form: a value or a marker with `:`, a
      text form without it, a marker outside inline logic, anything but `@shuffle` or `@event` where
      an area's play word stands, `@event` with `bark`;
   8. a typed parameter (§4.5.8) whose type names no enum, or an argument that isn't of its
      parameter's type, when it is a literal or the linker knows its type; a literal outside its
      parameter's range, or a range whose lower number doesn't stand first;
   9. a value that what takes it can't take, when the linker knows its type (§6.3): operands no
      operator of §6.4 has, a condition that isn't a truth value, a variable set to a value of
      another type, a built-in's argument of a type it doesn't work on (§7), data that a line
      prints; and literals that can't stand where they do: a division by `0`, `@mod` with one
      that isn't above zero, `@random(lo, hi)` with `lo` over `hi`. A type the linker knows is
      that of a literal, an item, a variable, a typed parameter, a path into data, a built-in, an
      operator's result, and a function whose arms agree. What it doesn't know is left to the
      run, an untyped parameter say, so a row that could run is never refused. The error is told
      at the operand, or where a literal stands alone, at what takes it.
4. **Placement:**
   1. a `say` option without a title; a fallback with `wants`; an `else:` refusal without
      `wants`; story tags or notes at the top of a file other than `story.krt` or a
      single-file story;
   2. a function used as a row, or a routine used inside an expression or function;
   3. a routine that uses itself, directly or through others;
   4. an effect on a parameter, a function or a history; an effect `x - a - b`;
   5. a row after a move in the same body;
   6. a non-side cue in a character; a side cue no `with` names; `with` naming a cue that isn't a
      side cue, or one that joins the cue already; `with` in a side cue;
   7. a `go` setting that doesn't name a variable of the target area;
   8. a starting value of a folder or character variable that reaches a variable, a history,
      an extern function, a variation or a run built-in (§4.2.2); the error names what it
      reached and where;
   9. an `ask` in a routine;
   10. an `extern routine` block with no rows (write the header alone);
   11. a waiting use in a routine or in a branch of a row group; a header word other than
       `@wait`; `@wait` on a routine that isn't extern;
   12. a `@reset` that names the root, something other than a folder, or a folder it is written
       in; a `@reset` in a routine.
5. **Answers and barks (at the link):** an unknown event, prop, character, item or area in an `on`
   line; a key the event doesn't take; a setting the item's event data (§3.6.5) doesn't have, or of
   another type; an answering area without a variable for a field of the event data, or with a
   starting value of another type; a folder-scope line naming a character of the same folder, or a
   root line naming any character; two lines for one event and key in one level or character, or
   for a prop in the story (§4.11.3); an area twice in a line; a line mixing bark areas and other areas; a bark cue with an effect, use, move, option,
   `with` or `ask`; two actors with one handle; a bad handle byte.
6. **Enums:** more than 1024 items; duplicate values or item names in one enum.
7. **Data (at the link):** a `.ziggy` file without its schema; a stem that isn't an identifier,
   is a keyword, or clashes with a name of its folder; a document that fails its schema; an
   `int` out of range, or outside its field's or its case's `kreate: range` (§3.6.3); a marker on a type it
   doesn't fit, an unknown marker kind, two markers
   on one declaration, or a doc line close to a marker that isn't one (§3.6.3); a
   `kreate: plural` field whose forms don't match the source language's plural categories; a
   plural text printed, joined or compared other than through `@plural_of`; a `bytes` value
   over 1024 bytes; a reference field that doesn't resolve (reported in the data file and at
   the declaration it should name); a path into data that the schema doesn't have, or that
   reaches `any` (other than one marked `kreate: item`), a reference field or a case of an
   unmarked union; a key of a map marked `kreate: enum NAME` that isn't an identifier or is a
   keyword; an enum `NAME` declared both by a map and elsewhere; a `kreate: item NAME`
   value that isn't an item of `NAME`, or a NAME that names no enum; a single-file story's
   folder that holds data files and a second `.krt` file (§3.1.1); a marked union declared in
   two schemas with different cases or order; an enum schema with a field or an unmarked
   union; a `@field` key the schema shows can't be found (§3.6.2); a step into an item whose
   enum isn't a keyed map, or into a field its entry doesn't have (§3.6.2); a payload on a
   marked union's case outside an enum schema, or one that isn't a struct (§3.6.5); a
   `kreate: template NAME` whose NAME names no struct of the schema, or a struct with a field a
   slot can't be or with more than 32 fields; a text template that holds an inline form §3.6.11
   doesn't allow, names a slot its struct lacks, steps from a slot that isn't an item of a keyed
   map's enum or into a field that isn't marked `kreate: text` (or `kreate: plural`, through
   `@plural_of`), prints an item slot without a step, looks an item up in what isn't a table with
   an entry for each, or a field there that isn't unmarked text, or is over its LIMIT; a path or
   `@field` that reaches a text template (§3.6.11).
8. **Tool files (at the link):** a tool file that fails its schema; a tool file's schema that lacks
   a field of kreate's template or gives it another type or marker, or holds a text template (§3.7); a
   manifest `start` that
   names no area; a manifest language that is no code, that kreate has no data of, or that is
   there twice; with a cast, a tone a script uses that the character's entry doesn't list, a
   character without an entry, or an entry for no character; with a tag schema, a tag whose key
   isn't declared or whose value doesn't read as its type; a data overlay in `l10n/<code>/` with no
   data file at its path, or overlaying a data file that has a `kreate: text`, `kreate: plural`
   or `kreate: template` field, both when the language's pack is made (§10.5).
9. **Limits:** any limit of §13.1 that is known at compile or link time.
10. **Suggestions:** an error at a name that finds nothing says which name was meant, when one is
    close, as a note on a line of its own at the same place:

    ```text
    story.krt:4:9: 'harbor' is not declared
    story.krt:4:9: note: did you mean 'harbour'?
    ```

    1. Close is a name at most 2 letters away, or 1 when the shorter of the two has 4 letters or
       fewer. A letter added, left out or replaced counts as one, two neighbours that changed
       places count as one, and case doesn't count.
    2. The closest name is suggested, and none when two are as close.
    3. Only names the same lookup would have found there are looked at (§3.4), so what is
       suggested resolves. One that only stands in quotes (§2.4) isn't suggested.
    4. In a script a name, each step of a path, into data as well (§3.6.2), an item, an event of
       an `on` line and a setting of a `go` or an answer have suggestions; in a data file a step
       of a path for the host (§3.6.8) and an item; in a schema the prefix and the kind of a marker,
       the enum of a `kreate: item` and the struct of a `kreate: template`. A tone the cast doesn't
       list is suggested from those it does (§3.7.2), a literal key of `@field` from the fields or
       entries it could find, and a tag's key from the tag schema's fields, as its value from the
       cases that the field takes (§3.7.3). A name in a text template has none.

    Of a character without a cast entry and a tone the cast doesn't list the linker also knows
    what to add to `cast.ziggy`. No note says so; the language server offers it (§11.5.7).

**Not errors:** an event nothing answers, an actor with no `on` line, a character without
`actor`, an area that can end by running out, a path to a value that is `null` in the data as
shipped, which the game may replace before it is read (§3.6.9). TigerStyle allows no warnings, so
the dock lists these as information (§12.5.2).

### 13.3 Run-time errors

1. A type error (§6.4), including a condition that isn't a truth value and an argument of
   another type than its parameter's (§4.5.8), where the linker didn't know the types
   (§13.2.3.9); an argument outside its parameter's range (§4.5.8.4).
2. Division by zero; `@mod` with `b <= 0`; `@value` of a set that isn't a one-item set.
3. A variable assigned a value of a different type.
4. A limit exceeded (cues per step, depth, sizes).
5. Glue between two speakers' lines of one step (§9.3.3).
6. An extern function's returned value of another type than its fallback's.
7. `@field` with a key the data value doesn't have, where the linker couldn't prove it
   (§3.6.2), a step into a value that isn't one item of a keyed map's enum, or reaching a case
   of an unmarked union, `any` or a reference field (§3.6.4); reading a `null`; printing a data
   value.
8. A `@reset` of the folder that holds the current area.
9. A tag value with inline logic that fails the tag schema when it is delivered (§9.4.5).
10. Working out a starting value over its step or depth limit (§4.2.3).
11. Rendering a text template (§11.1.11): a path that names no template, or a `null` one; a
    slot the template's struct doesn't have, or a value of another type; printing a slot whose
    value is null, or a field its item leaves out, in its entry or in a grammar table; a rendered
    text over 1024 bytes. The render gives the error and no text, and nothing else changes.

A run that runs out of cues is not an error (§8.10).

---

## 14. Grammar

EBNF: `{ x }` means zero or more, `[ x ]` optional, `|` alternation. Newlines and spaces only
separate tokens.

[tree-sitter-kreate](../tree-sitter-kreate/README.md) implements this grammar for editors. Its
README lists where it accepts more than these rules, so that a half-written file still
parses; the linker reports those cases.

### 14.1 Tokens

```ebnf
PROSE    = "|" line_text .
PROMPT   = "?" line_text .
TAG      = "#" line_text .
NOTE     = "///" { byte } .                 (* exactly three slashes; literal bytes *)
comment  = "//" { byte } .                  (* skipped; "//!" is an error; "////"+ is a comment *)
STRING   = '"' { char | '\"' | "\\" } '"' . (* closes on its line *)
IDENT    = letter { letter | digit } | '@"' { char } '"' .   (* letter = A-Z a-z _ *)
DOT_NAME = "." ( letter { letter | digit } | '@"' { char } '"' ) .
BUILTIN  = "@" letter { letter | digit } .
INT      = digit { digit } .
FLOAT    = digit { digit } "." digit { digit } .
PUNCT    = "(" | ")" | "[" | "]" | "," | ":" | "=" | "==" | "!=" | "<" | "<=" | ">" | ">="
         | "+" | "-" | "*" | "/" .
KEYWORD  = "actor" | "again" | "also" | "and" | "area" | "ask" | "bark" | "character" | "cue"
         | "do" | "else" | "end" | "enum" | "extern" | "finish" | "function" | "go" | "has"
         | "if" | "lacks" | "needs" | "not" | "on" | "once" | "or" | "routine" | "say" | "side"
         | "var" | "wants" | "with" .
```

The 31 keywords. An IDENT is never a KEYWORD; `@"word"` makes any word an IDENT.

### 14.2 Line text (second scanner)

Over the bytes of one PROSE, PROMPT or TAG token:

```ebnf
line_text = { text_byte | escape | inline } [ glue ] .
escape    = "\{" | "\}" | "\\" | "\/" .
glue      = "\" .            (* last byte but trailing spaces; PROSE, or a say option's PROMPT *)
inline    = "{" ( "if" expr ":" choices
                | BUILTIN [ args ] ( ":" choices | expr_tail )   (* args, ":" or both *)
                | expr ) "}" .
choices   = choice { "/" choice } .
choice    = { choice_byte | escape | inline } .   (* ends at "/" or "}"; trimmed; depth <= 3 *)
```

The head of an inline form (up to its `:`) and every expression are read with the code tokens.
`expr_tail` is the rest of an expression whose first primary is the built-in call already
read (`{@times(booth) + 1}`), so the text form and the expression share their prefix and the
`:` decides (§15). `{if c: a}` takes one or two choices; a text-form built-in's choices are
checked by name (§7). A text template in a data file (§3.6.11) is read as `line_text` over each
of its lines, without `glue`; §3.6.11 says which inline forms it may hold.

### 14.3 Declarations

```ebnf
story     = { TAG | NOTE } { top } .     (* story.krt or a single file; others: { top }, at link *)
top       = var | enum | function | routine | area | character | prop | answer .
var       = "var" IDENT "=" expr .
enum      = "enum" IDENT ":" enum_item { "," enum_item } .
enum_item = DOT_NAME [ "=" [ "-" ] INT ] .
function  = [ "extern" ] "function" IDENT [ params ] ( "=" value | table "end" "function" ) .
table     = "if" expr ":" value { "else" "if" expr ":" value } "else" ":" value .
value     = expr | PROSE { NOTE } .
params    = "(" [ param { "," param } ] ")" .
param     = IDENT [ ":" ( DOT_NAME | type_word | "int" range ) ] .       (* typed, §4.5.8 *)
range     = "(" [ "-" ] INT "," [ "-" ] INT ")" .
type_word = "int" | "float" | "bool" | "text" .            (* an IDENT anywhere else *)
routine   = "routine" IDENT [ params ] { routine_row } "end" "routine"
          | "extern" "routine" IDENT [ params ] [ BUILTIN ] { NOTE }
            [ routine_row { routine_row } "end" "routine" ] .  (* body: a row start follows *)
                          (* the BUILTIN is the header word @wait: not followed by "(" or ":" *)
routine_row = simple | if_group | vary_group .              (* no ask in a routine *)
area      = "area" IDENT [ "bark" ] [ BUILTIN ] { var } { cue } "end" "area" .
character = "character" IDENT PROSE { TAG | NOTE } [ "actor" STRING ]
            { var | answer } { cue } "end" "character" .
prop      = "actor" IDENT STRING .
answer    = "on" IDENT [ "(" key ")" ] ":" path { "or" path } .
key       = path [ "," item ] | item .
setting   = IDENT "=" expr .
```

### 14.4 Cues and options

```ebnf
cue       = "cue" IDENT [ cue_word ] { NOTE } { needs } { row } { option | join }
            "end" "cue" .
cue_word  = "once" | "again" | "side" [ "again" ] .
needs     = "needs" expr .
wants     = "wants" expr .
join      = "with" path { "," path } .
option    = ( "do" | "say" ) [ IDENT ] [ "once" | "again" ] [ PROMPT { TAG | NOTE } ]
            { needs | wants } [ refusal ] { row } .
refusal   = "else" ":" branch .               (* only when the option has a wants line *)
```

### 14.5 Rows

```ebnf
row        = simple | if_group | vary_group | ask .
simple     = text_run | TAG | NOTE | path_row | builtin_use | move .  (* NOTE: to the line above *)
text_run   = PROSE { TAG | NOTE } { PROSE { TAG | NOTE } } .  (* adjacent text lines, one run *)
path_row   = path ( "=" expr | ( "+" | "-" ) product | args | spoken ) .
spoken     = ":" [ "(" IDENT ")" ] PROSE { TAG | NOTE } .
builtin_use = BUILTIN args .
move       = "go" path [ "(" setting { "," setting } ")" ] | "finish" .
if_group   = "if" expr ":" branch { "else" "if" expr ":" branch } [ "else" ":" branch ] .
vary_group = BUILTIN ":" branch { "else" ":" branch } .
branch     = branch_row { "also" ":" branch_row } .   (* at most 3 also rows *)
branch_row = PROSE { TAG | NOTE } | TAG | path_row | builtin_use | move .  (* one line *)
ask        = "ask" option { option } "end" "ask" .
```

### 14.6 Expressions

```ebnf
expr       = and_expr { "or" and_expr } .
and_expr   = not_expr { "and" not_expr } .
not_expr   = { "not" } comparison .
comparison = sum [ ( "==" | "!=" | "<" | "<=" | ">" | ">=" | "has" | "lacks" ) sum ] .
sum        = product { ( "+" | "-" ) product } .
product    = unary { ( "*" | "/" ) unary } .
unary      = { "-" } primary .
primary    = INT | FLOAT | STRING | item | set | "(" expr ")"
           | path [ args ] | BUILTIN args .
path       = IDENT { DOT_NAME } .
args       = "(" [ expr { "," expr } ] ")" .
item       = DOT_NAME { DOT_NAME } .            (* .x, .Enum, .Enum.x, then fields: .moth.power *)
set        = "[" [ expr { "," expr } ] "]" .
```

`true` and `false` are paths: the parser reads them as any name, and name resolution finds the
predeclared truth values (§2.5).

---

## 15. Lookahead

| Decision | Deciding tokens | k |
|---|---|---|
| Top-level declaration | its keyword (`var` … `on`) | 1 |
| Extern: function or routine | `extern`, then `function` or `routine` | 2 |
| Extern routine: header word or a body's first built-in row | BUILTIN, then `(` or `:` (a row) or anything else (the word) | 2 |
| Area: bark, play word, variables, cues | `bark`, BUILTIN, `var`, `cue`, `end` | 1 |
| Parameter: typed or not | after IDENT: `:` or `,` or `)` | 1 |
| Parameter's `int`: a range or not | after it: `(` or `,` or `)` | 1 |
| Character body | `actor`, `var`, `on`, `cue`, `end` | 1 |
| Cue word | `once` `again` `side`, or not; after `side`, `again` or not | 1 |
| Cue or option body | `needs`, `wants`, a row start, `do`/`say`, `with`, `end` | 1 |
| Refusal | `else` right after the `wants` lines | 1 |
| Option name, or a fallback's first row | IDENT, then `= + - ( :` or DOT_NAME (a row) | 2 |
| Option: titled or fallback | PROMPT or not | 1 |
| Row kind | PROSE, TAG, NOTE, IDENT, BUILTIN, `go`, `finish`, `if`, `ask` | 1 |
| Built-in row: use or variation | BUILTIN, then `(` or `:` | 2 |
| Path row: set, add, take away, use, spoken | after the shared `path`: `=` `+` `-` `(` `:` | 1 |
| Spoken: tone or not | `(` or PROSE | 1 |
| `if` group goes on | `else` `if`, `else` `:`, or anything else (the group has ended) | 2 |
| Branch goes on | `also` or not | 1 |
| Variation group goes on | `else` or not | 1 |
| `ask` goes on | `do`/`say` or `end` | 1 |
| Function: one line or table | `=` vs `if` | 1 |
| Extern routine: body or not | a row start, or a declaration keyword or end of file | 1 |
| Function value: expression or text line | PROSE or an expression start | 1 |
| Table line | `else` `if` vs `else` `:` | 2 |
| Answer: key or not; list goes on | `(` or `:`; `or` or not | 1 |
| Key: prop or character path, or item | IDENT or DOT_NAME | 1 |
| `go` with settings | `(` or not | 1 |
| Inline form head | after `{`: `if`, BUILTIN, or an expression start | 1 |
| Inline built-in: text form or expression | after BUILTIN and its optional args: `:` or not | 1 |
| Item plain or qualified, path goes on | DOT_NAME again, or not | 1 |
| Text run goes on | PROSE, TAG or NOTE next (in a branch: TAG or NOTE only) | 1 |
| Closer | `end`, then the expected word of the open block | 1 |

The largest k is 2; goals §4.1 allows 3. The parser never backtracks, sets no modes, reads each
token once, and keeps an explicit stack (area, character, cue, option, `ask`, row group,
expressions, inline forms) with a limit of 32.

Note: the inline built-in decision reads a shared prefix (the built-in and its arguments) once
and then looks at one token, as Zig's parser does for a labelled block; nothing is read twice.

---

## 16. Conformance with goals.md

Each rule of [goals.md](../goals.md) and where this spec meets it.

**§1 Line-independent modal lexing.**

- 1.1–1.4: every line starts in code mode; line tokens and strings end on their line (§2.2,
  §2.4); there are no block comments; recovery at the next newline (§2.1.5).
- 1.5 Modes: code switches to a line token on `|` `?` `#` `///` `//`, and to a string on `"`.
  In line text, `{` switches to code, the `:` of a text form to choice text, and `{` in a
  choice to code again. Only the bytes already read on the line decide (§2.3).
- 1.7: kreate source is `.krt` or `.kreate`; Ziggy files are data, outside §§2, 14 and 15
  (§2.1.1, §2.1.6). A text template is a Ziggy string whose text the second scanner reads as
  line text, line by line (§3.6.11, §14.2), so Ziggy's own reader still reads the file.
- 1.6–1.9: tabs and control bytes in line tokens and strings are errors; `\r\n` is accepted;
  identifiers are ASCII and never start with a digit; whitespace is not grammar (§2.1, §2.4).

**§2 Sigil-prefixed lines.**

- 2.1–2.3: text is a run of `|` lines joined by adjacency (§5.1.1). A title and a note are
  token kinds of their own, so neither joins a text run.
- 2.4: a line starting with a line sigil is that token; any other line is code, read by its
  first keyword, name or built-in (§15).
- 2.5: 31 keywords, reserved everywhere, escaped with `@"..."` (§2.5). A dot name is one token
  and never a keyword; built-ins start with `@` and reserve no names (§2.4).
- 2.6: in code each character has one meaning (`/` is division, `.` starts a dot name). In line
  text `{ } \` are special everywhere, and `/` between text choices is the one exception.
- 2.7–2.8: inline logic is read by a second scanner inside the token and can't cross the line
  end; URLs, `#`, `|`, `[ ]` and arrows are literal (§2.3).
- Comments: `//` comments; `///` notes attached to the line above (§5.1.4); `//!` reserved as
  an error; `////` and longer plain comments (§2.2.2).

**§3 Explicit block nesting.**

- 3.1–3.4: areas, cues, characters, functions, routines and `ask` open with a keyword line and close
  with `end` plus that keyword. Nothing closes implicitly: an area doesn't end at the next area, a
  cue not at the next cue. Options exist only in cues and asks, cues only in areas and characters.
- 3.5: scope follows position: an area's variables belong to the area, a character's to the
  character (§3.2).
- 3.6: option headers (`do`, `say`) and `with` lines inside a cue are separators like `else`, as
  goals §3.6 says; so are `do`/`say` inside an `ask`, and `else`/`also` inside a row group. Each
  sits at its block's own depth. A row group (`if c: row`, `also: row`, `else: row`, `@shuffle:
  row`) is not a block: each row follows a keyword or built-in of its own (§5.6, §5.7).

**§4 Predictive parsing.**

- 4.1–4.3: LL(2), no backtracking, no modes (§15).
- 4.4: every reference's kind is visible in the syntax (§3.3): a move (`go a`), a call
  (`f(…)`), a built-in (`@f(…)`), a value read (`a.b`), an item (`.x`), a number.
- 4.5: each token is read once; the inline built-in decision shares a prefix (§15).
- 4.6: an explicit stack with a nesting limit of 32; every runtime structure has a limit
  (§13.1).
- 4.7: no terminator; the boundary rule of §5.9 holds for every row and declaration: no row
  or declaration starts with a token that can continue an expression, and an `on` line's list
  ends at the first token that isn't `or`.

**§5 Small language, data-oriented implementation.**

- 5.1: 4 line sigils and `///`, 31 keywords, one cue template, the rows of §5, one inline shape with
  a built-in head. Rare forms are built-ins, not keywords.
- 5.2: tokens and nodes as struct-of-arrays with `u32` indices, every size limited (§13.1).
- 5.3: the four samples are written in this design (see the top of this document), and two
  card-game stories besides.

**§6 Data in Ziggy.**

- 6.1: a `.ziggy` file joins its folder and is named after its stem; no line names it (§3.6.1).
- 6.2: a schema's unions marked `/// kreate: enum` are story enums, and so is a map marked
  `/// kreate: enum NAME`, its keys the items (§3.6.5).
- 6.3: data is read-only, and reading it is allowed in conditions and trial runs (§3.6.6).
- 6.4: the host replaces documents between steps; replacements are configuration, not state
  (§3.6.9, §8.1).

**Departures from Zig** (goals' table): prose lines with inline logic; `///` notes; an explicit
parser stack; `not` binding looser than comparisons; dynamic types with each variable keeping
its starting type, a parameter's type the only one a script declares; `+` converting to text;
`.name` as one token; a folder as a namespace with nothing imported, and a `.ziggy` file as a
value named after its file; `function` and `routine` instead of one `fn`. All hold here, and so
does the newest row:

- built-ins in camelCase → snake_case (`@picks_since`, `@random_item`): "One naming style for
  everything a writer types, as TigerStyle names functions" (§7: every built-in is
  snake_case, as every keyword and every name in the samples).

Zig's own words are kept where kreate has the same idea: `var`, `enum` and `extern`
(§2.5). Truth values match Zig with no departure: `true` and `false`, predeclared names, not
keywords (§2.5, §6.3).

**Decided questions** (goals): the namespaces (§3), with "`.Enum` every item of an enum",
"read as a value is `true` once it has played, been picked or been visited" and "Enums and
items have their own namespace" (§3.3, §3.5, §6.5); the sigils (§2); and the ink
features (§17) are this spec's.

---

## 17. From ink

Each ink capability the design samples use, and what it becomes:

| ink | kreate |
|---|---|
| Plain text | `\|` text line, one output line each |
| `true`, `false` | `true`, `false`, the same predeclared names |
| `//`, `/* */` | `//` only; a block comment becomes a run of `//` lines |
| Global tags | `#` lines at the top of `story.krt`: story tags, also given to the first line |
| Knot tags | `#` lines at the top of the area's first cue |
| Line tags; `# a # b` | A `#` line after the text line; two lines |
| Choice tags | `#` lines after the option title |
| Dynamic tags | `{expr}` inside a tag |
| Knots | Areas (`area pier` … `end area`) |
| Stitches | The area's cues; a stitch that is a place is an area |
| First stitch as default | The written order: the first cue with something to show plays |
| Divert to a knot `-> x` | `go x`; it ends the cue or option at once |
| Divert to a stitch or label in the knot | Nothing: the area plays the cue again, or an `ask` |
| Same-line divert | The move row as the option's only row |
| `-> END`, `-> DONE` | `finish`, or nothing: a run ends when nothing is left |
| Glue `<>` | A final `\` on a text line, or on a `say` title |
| Once-only `*`, sticky `+` | `do once ?`, `do again ?` |
| Suppressed `[text]` | `do ? text`: the title is never printed |
| Echoed choice text | `say ? text`: printed when picked |
| Mixed `a[b]c` | `do ? menu text` plus a text line with the printed version |
| Conditional choice | `needs` lines after the title |
| Fallback choice `* ->` | An option without a title |
| Nested weave, gathers | `ask … end ask`; the rows after `end ask` are the gather |
| Labels, read counts | Named options and cues: `pier.gulls`, `@times(look)` |
| `TURNS_SINCE(-> x)` | `@picks_since(x)` |
| `TURNS()`, `CHOICE_COUNT()` | `@turns()`, `@choice_count()` |
| Sequence `{a\|b}`, cycle `{&}`, shuffle `{~}` | `{@stopping: a / b}`, `@cycle`, `@shuffle` |
| Once-only `{!a\|b}` | `{@once: a / b}` |
| Multiline sequences | Variation rows: `@stopping: ROW`, then `else: ROW` lines |
| Inline conditional `{x: a\|b}` | `{if x: a / b}` |
| if, else-if, switch | `if C: ROW` / `else if C: ROW` / `else: ROW`, with `also:` rows |
| `VAR`, `CONST` | `var name = value`; a constant is `function NAME = value`, or data |
| `temp` | A function without inputs, or an area variable when it must outlive a pick |
| Arithmetic, comparisons, `and or not` | The same; `mod` is `@mod(a, b)` |
| `&& \|\| !` | Dropped |
| `++`, `+=`, `-=` | Effect rows `x + 1`, `x + n`, `x - n` |
| String `?` substring | `has` |
| Function returning a value | `function` (one line, or a table of `if` lines) |
| Function printing text | A function returning a text line, or a routine |
| `ref` parameters | Dropped: two effect rows where the change happens |
| Recursion | Functions only, up to the depth limit |
| Knot parameters | Area variables: `go customer(who = .pip, budget = 4)` |
| Divert-target values and parameters | Dropped: an ending area's `needs` pick the ending |
| Tunnels, chained tunnels | Routines, used one after the other |
| Tunnel override `->-> x` | `go x` inside the routine: it ends the caller too |
| `EXTERNAL` with fallback | `extern routine` with the fallback as its rows, or `extern function` with the fallback as its value |
| `RANDOM`, `SEED_RANDOM`, `MIN`, `MAX` | `@random`, `@seed_random`, `@min`, `@max` |
| `INT`, `FLOOR`, `FLOAT` | `@int`, `@floor`, `@float` |
| `LIST`, explicit values | `enum Tide: .low = 1, …`; the variable is separate |
| List as state machine, set, knowledge chain | Item sets with `+ -`, `has`, `lacks`, `@range` |
| `? has`, `!? hasnt`, `^` | `has`, `lacks`; intersection is `has` joined with `or` |
| `LIST_COUNT MIN MAX RANDOM VALUE RANGE` | `@count @lowest @highest @random_item @value @range` |
| `LIST_ALL(x)`, `LIST_INVERT(x)` | `.Enum`, `.Enum - x` |
| `Room(n)` cast | `@item(.Room, n)` |
| Threads `<-` with parameters | `side` cues joined by `with`, whose `needs` read the state |
| Thread return points, `-> DONE` in threads | Dropped: every pick ends the step |
| Choice order across threads | Joined options stand where their `with` line stands |
| `ChoosePathString` from the game | An event answered by `on` lines, or `start(area)` |
| A second flow for interruptions | A bark area |

ink capabilities kreate adds no counterpart for: `ref` parameters, divert targets as values,
`INCLUDE` (a story is a folder; nothing is included).

---

## 18. Guide rules

Not grammar: rules for writing that the tools and reviewers check.

1. **Name an option for what the player did:** `bought_lantern`, `haggled`, `promised_wave`,
   not `lantern`. `needs oskar_stall.herring` would read as "has a herring"; it would mean
   "bought one once", and stay `true` after the fish is gone. Write `oskar_stall.bought_herring`.
2. **Prefer a history to a flag variable.** `do bought_ticket once ? Pay the fare` and
   `needs not bought_ticket` say what happened, where it happened; a `var ticket = false` set
   in one option and read in another says the same thing in three places. Any name is fine
   for an option, even a word like `yes`: `do yes ? Yes, I'll help` is read later as
   `talk_mara.yes`.
3. **Write `once` wherever an option must never come back,** even where the story's shape
   already makes it so (a story that is one visit long). The intent then stands at the line,
   and splitting a room into its own area later changes nothing.
4. **Write whole sentences, not glued parts.** Each sentence is one unit for translators. Write
   `| You paid {n} {@plural(n): coin / coins}, your last.` and the other case as a second
   line under a condition, rather than one head glued to two tails.
5. **Call an area that answers `talk` a conversation;** the dock does. Name conversations
   apart from their characters (`talk_mara`, `wren_stall`).
6. **One level, one file to start with:** `market/market.krt` next to `market.tscn`. Move a
   character into its own file when it grows past about 200 lines, speaks in several levels or
   gets its own writer.
7. **A question asked from two places** is written twice, each copy guarded with the other's
   history (§5.8.7).
8. **A tone is a word, not a keyword:** `(barking)`, not `(bark)`. A tone can't be one of the 31
   keywords; the diagnostic suggests `(@"bark")`, but another word reads better.
9. **An event pool is an area of moves.** Each event is an area of its own, its pages that area's
   cues. The pool is a shuffled area whose cues are `once` and only move. When the event's area has
   nothing left, the run ends, so one cue of the pool starts one event:

   ```krt
   area shallows_events @shuffle
       cue to_chapel once
           go sunken_chapel
       end cue
       cue to_pool once
           go mirror_pool
       end cue
   end area
   ```

   A cue of an event area that ends without a move would let the area play its next cue, so an event
   is never a cue of the pool itself. A game that picks events by weights in its data starts the
   event's area directly, after `would_play` (§11.1). Mark each event's own area `@event` (§4.6.3):
   its choices then end the event by themselves, with no `finish`.
10. **A choice among game objects is the game's picker.** "Take one of three cards" or "remove a
    card from the deck" is a waiting extern routine (`choose_card(.remove) @wait`): the game
    shows its own picker, sets a variable with `set_value` and resumes; the story reads the
    variable. Options are for what the player says or does, not for the game's objects.
11. **Profile or attempt.** Put what lasts one attempt in a folder that `@reset` names; keep what
    the profile remembers (deaths, tutorial lines, the last attempt's depth) outside it. A tutorial
    line that plays once per profile is a `once` cue outside the reset folders.
12. **A lookup by item is data.** A function that only maps each item to a value or a display
    name (a price per spice, a name per customer) is a table: write it as data and read it in
    one line, `function name_of(who) = @field(market.customers, who, "name")`. When the items
    are the keys of a map marked `kreate: enum NAME`, an item reads its entry itself
    (`{spent.name}`, §3.6.2), with no function. Table functions are for real conditions
    (`if n == 0: | no coins`).
13. **An enum the game shares is Ziggy.** Story events the game sends (`happen`), styles it
    draws and kinds of things it holds are unions marked `/// kreate: enum` in a schema, often
    an enum schema of their own (`game.ziggy-schema`, §3.6.5), so the game's own Ziggy reader
    knows the same names. A list of things that each carry data, such as cards or outcomes,
    is a map marked `/// kreate: enum NAME`: each is written once, as its key. What a moment
    carries is its case's event data, declared beside it (§3.6.5). Enums only the story uses
    stay in `.krt`, with explicit values where they count (`.low = 1`).
14. **A name that never changes is a function without inputs,** in snake_case like every other
    name: `function days = 3`. A number that designers or the game should change is data
    (`market.start_coins`).
15. **The game's own strings are data too.** Menu labels, tooltips and card banners the game
    shows go in a data file with marked fields (`ui.ziggy`); the game reads them through the
    host interface in the current language (§11.1.9), and the translation office gets them in
    the same catalogs as the story.
16. **A card's rules text is a text template, written whole.** The numbers the core works out
    are slots (`Deal {damage} damage.`, §3.6.11), so a card's text stays right through upgrades,
    buffs and balance patches, and a translator reads the whole sentence. Don't build it from
    effect sentences the game joins: that reads well in English and breaks in languages whose
    word order differs. A game whose effects truly repeat may keep a template per effect kind
    in `ui.ziggy` (rule 15), and gives a card with wording of its own a template of its own.

---

## 19. Writer's guide

*This page is for writers. You don't need to have programmed before.*

**Your story is made of places and conversations, and each holds its cues in order.**

```krt fragment
area talk_mara
    ...cues...
end area
```

The game starts a conversation when the player talks to someone. The story then goes through that
conversation's cues **from the top down**, and the first one that still has something to show plays.

**A cue** has a name and ends with `end cue`. A line starting with `|` is narration; a line starting
with a name and `:` is spoken by that character, with an optional tone: how the actor says it. A `|`
line right after a spoken line is narration again: every spoken line names its speaker. A tone is
any word except the 31 keywords (`(barking)`, not `(bark)`):

```krt fragment
cue greeting
    mara: (stern) | You're late.
    | You count your purse: {coins} {@plural(coins): coin / coins}.
end cue
```

A `#` line is a **tag**, a note for the game (a sound, a mood, a picture); it belongs to the line
just above it, or, at the top of a cue before any line, to the line below it. A `///` line is a note
for translators and voice actors. A `//` line is a note to yourself.

**How often.** A cue's text shows **once each time the story comes into its area** (a visit). Write
`once` after the name for once in the whole story, `again` for every time: `cue booth again`. The
word is about the cue's text: a `cue x once` with options keeps offering its options after its text
has played.

**Options** are what the player can choose. Write them at the end of a cue:

```krt fragment
    do ferry ? Ask about the ferry
        mara: | Leaves at dusk.

    say ? 'Is it always this empty?'
        | 'Only in winter.'
```

- `do ? title`: the title shows in the menu only. Use it for actions.
- `say ? title`: the player says the title out loud when picked.
- An option is offered **once each time the story comes into its area** (a visit), until it
  is picked. Write `do once ?` for once in the whole story, `do again ?` for one that is
  always there.
- `needs coins >= 5` under an option hides it until it holds. `wants coins >= 5` shows it
  greyed out instead; an `else:` line under it says what happens if the player picks it anyway.
- An option with nothing after `do` is the way out: it is taken by itself when no other
  option is shown. Greyed-out options are shown, so a menu that can grey out every option
  needs a plain way out, such as `do ? Leave`.
- Give an option a name to ask about it later: `do wander ? Walk along the pier`.

**A question inside an answer** goes right where it is asked:

```krt fragment
    do ferry ? Ask about the ferry
        mara: | Leaves at dusk.
        ask
            do ? Can I come along?
                mara: (warm) | If you pay.
            do ? Never mind.
        end ask
        mara: | Think on it.
```

After the player answers, the lines after `end ask` play.

**Where to next.** A conversation ends by itself when nothing is left to show. Two lines move
the story on, and each one ends the option right there:

- `go pier`: go to another place;
- `finish`: end the conversation now.

**Who answers whom.** In a character, an `on` line says which conversations answer when the
player talks to them, most important first:

```krt
character wren
    | Wren
    actor "Wren"
    on talk: standoff or wren_stall
end character
```

The first one that has something to show plays. `actor "Wren"` links Wren to her body in the
game: the Kreate dock writes it for you when you link the node.

**What the story remembers.** List what you want to keep track of, with its starting value: `var
coins = 7`, `var feud = 0`. Change it inside cues and options:

```krt fragment
        coins - 5
        feud + 1
        mara.trust + 1
```

Every cue, option and conversation also remembers itself: `pier.gulls` is `true` once the player
picked "Watch the gulls"; `@times(booth)` is how often the booth cue played;
`@picks_since(talk_mara)` is how many choices ago this conversation began.

**Lines that depend on something.** Put `if …:` in front of a line. `else if` and `else` lines
right after it are the other cases; only the first case that holds is used. `also:` adds a
line to the case above it:

```krt fragment
    if day == 1: | The first morning of the fair.
    else: | Day {day}. The sign swung in the breeze.
```

**Small variations inside a line** go in curly braces, with the choices separated by `/`:

```krt fragment
| A clerk sat behind the glass{if @times(booth) > 1: , still}.
| The ferry rocked, {@shuffle: lamps swinging / horn sighing / ropes creaking}.
| It's a {@em: tragedy}. ...{@pause(0.5)} He'd like that.
```

`{if …: a / b}` picks `a` or `b`. `{@stopping: a / b / c}` shows them in turn and then keeps
the last one. `{@cycle: a / b}` goes round and round. `{@shuffle: a / b}` picks in a new order
each round. `{@once: a / b}` shows each once, then nothing. `{coins}` prints a value. A `\` at
the very end of a text line joins the next line to it.

**Barks** are short lines over someone's head as the player walks by. They never stop the
player and never change anything:

```krt
character oskar
    | Oskar
    actor "Oskar"
    on near: oskar_calls
end character

area oskar_calls bark
    cue fresh
        oskar: (booming) | Herring! Fresh herring!
    end cue
end area
```

**What you can leave to someone else.** Numbers that have to be worked out (`function`), lists of
effects used in many places (`routine`), sets of named things (`enum Room: .kitchen, .stairs`) and
the game's own events are written outside the conversations, by you or by a technical collaborator.
In a cue you just use their names.

**Numbers and names that others tune** (prices, how many days, what a card is called) live in
data files beside your script, such as `market.ziggy`. You read them by name, as
`{market.days}` or `{name_of(who)}`, and never need to open those files yourself.

**Your editor** can help as you write: it colours the lines, underlines a name that is wrong and
says which you may have meant, completes names after a letter or two, goes to where a name is
declared, renames it everywhere and lays the file out when you save. [editors/](../editors/README.md)
has the steps for setting one up, once.

---

## 20. Decided while writing the spec

Details the round-8 decisions didn't spell out, settled while writing this spec.

1. `once` on a cue with options governs only its rows, as `again` does (G1); its options stay
   offered after its rows ran (§4.7.1).
2. `@this_visit` of an area is an error; it would always be 1 (§6.5.3).
3. `@random(lo, hi)` is kept from cards.md (§7).
4. Queued events are part of the saved state (§8.1.8).
5. A stand-alone reader of a folder story starts at the first area of `story.krt`, unless the
   manifest names its `start` (§3.7.1, §8.2.1).
6. A character's side cue counts the visits of the area it joins (§8.3.3).
7. Greyed options are shown and keep a cue playable; the fallback is taken only when no option is
   shown; a cue that can show only greyed options needs a titled exit without `wants`, or the dock
   lists it as a problem (§8.5.5).
8. The event queue holds 16 events; one more is refused as `busy` (§8.7.5).
9. `on happen(.x)` is per level: the loaded level's line, else the root's (§8.9.3).
10. A bark without a speaker is shown as the game chooses (§12.2.3).
11. Starting values of folder and character variables are worked out when a new story state
    is made, and may read data and functions but no state (§4.2). This replaced constants on
    2026-12-13 (issue f572066).
12. Built-ins come in three classes: values, text forms and markers (§6.2).
13. `true` and `false` are predeclared names, not keywords (§2.5).
14. An extern routine may be declared without a body: it then does nothing when unbound
    (§4.5).

Settled on 2026-12-13 while writing the card-game additions (issue 1472d6b), for review:

15. Schemas stay plain Ziggy: `/// kreate:` markers say which `bytes` fields are text, areas or
    characters and which unions are story enums (§3.6.3). Only marked unions are enums, so a
    helper union's cases don't take story-wide item names. Decided by the maintainer; it
    replaces predeclared schema types, which stock Ziggy tools reported as undeclared.
16. A data file needs its schema beside it, with the same stem (§3.6.1).
17. `@field(v, key, …)` steps into data by run-time keys; static paths step by dot names
    (§3.6.2). Array indexes count from 0, as in Zig and Ziggy.
18. Marked `text` fields hold literal text, without inline logic (§3.6.7).
19. A waiting use stands where an `ask` may stand, and never in a routine (§4.5.7), so a save
    names it as it names an `ask` (§8.11.4). At most one waits at a time.
20. `@reset` may not reset the root, the folder it is written in, or the current area's folder;
    it leaves the pick number, the random streams and the event queue alone (§8.12).
21. One random stream per area, seeded from the seed and the area's path (§8.13).
22. The roguelike's playthrough is an **attempt**, so that **run** keeps meaning one
    conversation (§8.12).
23. Event settings must name variables every area of the answer line declares (§8.7.7).

Decided on 2026-12-13 in the review of Ziggy as kreate's data language (issue f572066):

24. No inline Ziggy in `.krt` files; a single-file story's data stands beside it, alone in its
    folder (§3.1.1).
25. `const` is dropped; starting values are worked out with each new story state (§4.2).
26. Language files hold data overlays, never code (§10.1.7).
27. The tool files `story.ziggy`, `cast.ziggy`, `tags.ziggy-schema` and `l10n/lines.ziggy`
    follow schemas kreate ships (§3.7); story tags stay for title and author. (Superseded by
    33: the schemas stand beside the files.)

Decided on 2026-12-14 in the review of the Ziggy route (issue 236b2c6):

28. Tool files and the files under `l10n/` and `tests/` are not data files (goals §6.1).
29. Names that never change are snake_case like every other name (§18.14).
30. Enums the game shares live in enum schemas (§3.6.5); a marked union may be declared in
    several schemas when the declarations agree.
31. Overlays match their data file by path; marked text is translated only in the catalog
    (§10.1.7).
32. The linker checks `@field` against the schemas and proves enum keys total (§3.6.2).

Decided on 2026-12-14 in the final review before the merge (issue b3ef0f2):

33. Every Ziggy file's schema stands beside it and is the ground truth, tool files included;
    kreate's schemas are templates, and a tool file's schema may add the game's fields (§3.7).
34. A newline in marked data text is a line break the host draws (§3.6.7, §9.1.5).
35. A step interrupted by an `ask` or a waiting use keeps its played cues (§8.4.1.4); a trial run
    counts the visit it would start (§8.7.3).
36. Story tests record every extern routine use as a host call and still run its fallback
    rows (§11.2.1).
37. A counted name from data is a `kreate: plural` field, one gettext plural unit, printed with
    `@plural_of(n, forms)`; `@plural` stays for words written in a line (§3.6.7, issue
    0956c0c).
38. Decided on 2026-12-14 in the review of the translation workflow (issue 65f3579):
    translations may replace an expression with a pure one over the same names; grammar
    overlays go through export, import and fuzzy tracking; the game reads translated data
    through the host interface; enum-keyed data gets a voice take per case; markers take a
    length limit; replacements bring catalogs and mods their own IDs; plurals are ICU in
    XLIFF; the lock file is sorted to merge; tool files' extra marked fields are translated;
    the preview shows data.
39. Decided on 2026-12-14 for a game whose rules live in a Zig core (issue af94a36): typed
    parameters on extern routines and functions (§4.5.8); `kreate bind --zig` and a Zig
    embedding API where kreate owns the data (§11.3); event areas (`@event`, §4.6.3); seeds
    and saves (§11.3.5–6); event areas no table names are listed by the dock.
40. Decided on 2026-12-20 in the review of the authoring workflow for a Zig core (issue
    a91d331): the schemas are the contract and programmers own them; a map marked
    `kreate: enum NAME` declares an enum from its keys, and `kreate: item NAME` refers to
    its items (§3.6.3, §3.6.5; goals §6.2); saves hold items by name (§8.11.5); every `Host`
    function is optional, and a missing one runs its fallback (§11.3.3); hot reload and a
    console for Zig dev builds (§11.3.7–8); the command line with `check`, `build --strict`,
    `play`, `watch` and the `build.zig` step (§11.4); `@field` is proven over keyed maps
    (§3.6.2); kreate's language server serves Ziggy files (§11.5). Ziggy schema import,
    doc comments on later top-level declarations and `?any` are to be proposed upstream
    ([ziggy-proposals.md](ziggy-proposals.md)); until they land, identical redeclaration and
    nested types stay.
41. Decided on 2026-12-21 in the review of the cardgame-workflow sample (issue c5ddf33): an
    item of an enum declared by a keyed map reads its entry with dot names (`spent.name`,
    `.pay_ferryman.cost_gold`, §3.6.2); a moment's event data is a struct its case carries in
    an enum schema, checked at the link and typed for a Zig core, while answering areas keep
    their starting values (§3.6.5, §8.7.7); every routine and function may type its
    parameters (§4.5.8; goals, Departures from Zig); `kreate: area` and `kreate: character`
    on a map make its keys references, and the cast is keyed by character (§3.6.8, §3.7.2);
    the Zig bindings add a `Level` enum and typed text reads (§11.3.3); story tests and the
    console gain `seen` (§11.2.3). A choice bound to an outcome, and a shorter way to answer
    an event, were turned down. Field defaults are proposed to Ziggy upstream
    ([ziggy-proposals.md](ziggy-proposals.md), proposal 4).
42. Decided on 2026-12-25 by the maintainer: the story unit `card` is now the **cue** (`cue NAME`,
    `end cue`, side cues), as a card game, kreate's first user, has cards of its own (`cards.ziggy`,
    `CardKind`): a reserved `card` kept such a game from naming a variable or a parameter `card`,
    and every error and README line read two ways. The speaker's cue (`wren: (sharp) | …`) is now
    the **tone**, as `cue` was taken and a tone is one line's delivery; the cast's `cues` are its
    `tones` (§3.7.2, §5.2). `mood` was turned down, as `# mood:` tags already mean a scene's
    atmosphere and a mood sounds like lasting state, and so was `beat`, as screenwriters write
    `(beat)` in a line and a keyword `beat` would make it a syntax error; `slip` and `page` were
    considered. The pile image gives way to cues that play: an area's cues stand in order, and the
    first cue that still has something to show plays (§8.4); `would_draw` is now `would_play`
    (§11.1.1).
43. Decided on 2026-12-26 by the maintainer, for card-game, a roguelike deckbuilder whose Zig
    core runs its event conversations: the package's module `kreate_data` decodes data into a
    core's own types with kreate's reader, as a second way beside `story.data` (§11.3.4); the
    story's buffers are sized by the linked story (§11.3.1); a core may seed before each
    conversation (§11.3.5); `state_hash()` hashes the canonical save (§11.3.6); a dev build
    may link itself, data reloads mid-run, and a reload is replayable (§11.3.7); the linked
    story `kreate.addStory` embeds equals the one a dev build links (§11.4.2). Generating Zig
    code from a story, instead of embedding the linked story, was turned down: it would be a
    second way to run a story, and a release build could play differently from a dev build.
    Settled the same day: a save's entries are sorted by path, not by declaration order, so
    moving a declaration changes no hash (§8.11.1), and the hash is `std.hash.Wyhash` with
    seed 0, pinned by the package's tests (§11.3.6).
44. Decided on 2026-12-27 by the maintainer, from comparing the front end with zirp and
    `std.zig`: a byte order mark at the start of a file is skipped, as Zig's tokenizer skips
    it, so a file an editor saved with one doesn't lose its first line (§2.1.7). Columns count
    the mark, as Zig's do, rather than starting after it as editors show it.
45. Decided on 2026-12-28 by the maintainer, while writing the save format: a variation
    site's key is its holder's path and its place among the holder's sites (§8.11.1); a
    shuffled area's round is saved with the area, so a load plays the same cues next; and a
    step an `ask` or a waiting use interrupts keeps the cues that played in it across a save,
    so they stay played after the pick, as without one (§8.1).
46. Decided on 2026-12-28 by the maintainer, while writing `load_state`: a waiting ask or use
    whose body or row a patch removed drops every waiting frame, the answered asks around it
    too, so nothing waits and the area's next playable cue plays (§8.11.3); and a saved set
    of exactly one item whose name is gone was an item, so its variable takes its starting
    value, while a larger set only loses the name (§8.11.5).
47. Decided on 2026-12-28 by the maintainer, after the samples' fuzz target found it: a bark
    or a host's `set_value` while a menu waits collects the menu again from the state, as a
    load rebuilds it, so a save and a load never change what a pick picks (§8.8.7). The
    menu stays unsaved.
48. Decided on 2026-12-29 by the maintainer, before writing `kreate bind --zig`: every
    parameter of an extern a Zig host binds has a type, and a type may be `int`, `float`,
    `bool` or `text` as well as an enum, on any routine or function (§4.5.8, §11.3.3). A
    parameter without a type stays legal in a story no Zig core embeds.
49. Decided on 2026-12-29, the maintainer having left the choice open: a dev build watches
    its story's files itself, with `kreate.Watcher`, and `kreate watch` hands it nothing
    (§11.3.7). The host keeps control of when it links and reloads, a failed link's errors
    are shown in the game, and there is no second process or protocol to keep in step.
50. Decided on 2026-12-29 by the maintainer, before planning the rest of the runtime: a save of
    another format version is refused with an error of its own, and the story keeps its state,
    as nothing is released yet. Version 2 names the area whose visit a character's side cue
    counts (§8.1.3, §8.3.3).
51. Decided on 2026-12-29 by the maintainer, before writing the joins: a side cue has no
    `with` lines of its own, and a cue joins each side cue once; both are link errors (§4.7.5).
52. Decided on 2026-12-29 by the maintainer, while writing the joins: whether a side cue joins is
    decided once a step, and a save names the side cues that joined (§8.5.4, §8.11.2). Working their
    `needs` out again for a menu that waits could offer the options of a side cue whose text was
    never shown, or take back those of one whose text was. An option's own `needs` are still worked
    out again (§8.8.7).
53. Decided on 2026-12-29 by the maintainer, before writing the actor events: a level's folders
    together have one `on` line per event and key, and the story one per event and key of a prop
    (§4.11.3). Of two only one could ever answer, so the second is a link error.
54. Decided on 2026-12-29 by the maintainer, before writing `set_data`: a variable that holds a data
    value whose path a replacement lacks takes its starting value, and `set_data` reports it, as a
    load does for data that is gone (§3.6.9). Refusing the replacement would make it depend on where
    the player is, and keeping the lost value would need a way to save it.
55. Decided on 2026-12-29 by the maintainer, while giving every rule a test: glue between two
    speakers is an error within a step only (§9.3.3). Catching it across a pick would put the open
    glue's speaker into the state and every save, for a slip the host can draw either way.
56. Decided on 2026-12-29 by the maintainer, before writing the strict checks: an extern no host
    binds is refused where the host is known, in the Zig build, by strict bindings (§11.3.3), as
    `kreate build` never sees a host. `kreate build --strict` alone refuses what the story's own
    files show: event areas in no table (§11.4.1).
57. Decided on 2026-12-29 by the maintainer, while building the dev build's console: the story
    reports to an optional observer in it (§11.3.8.2), and the core keeps stepping. A console that
    wrapped the story's calls would miss every call the core makes past it, and a console that
    stepped the story itself would take the core's loop away.
58. Decided on 2026-12-29 by the maintainer, while planning the translation kit: it reads and writes
    PO, CSV and XLIFF 2.0. Mods (§10.2.8), catalogs of a replacement (§3.6.9), voice scripts
    (§10.6) and `kreate preview` (§10.3.4) come after it. All four are built since.
59. Decided on 2026-12-29 by the maintainer, while planning the translation kit: only `kreate
    import` writes `.po` files, and what is fuzzy is worked out from the source text an entry keeps
    (§10.3.2). Had `kreate lines` marked it, every writer's commit would touch every language's
    file. So the lock file has no state for a new or a changed line (§10.2.1), and a second run
    writes the same bytes.
60. Decided on 2026-12-29 by the maintainer, while planning the translation kit: a line without an
    ID builds and plays, and only a strict build of a story with a lock file refuses it (§10.2.6),
    so that `kreate play` and a dev build keep up with the writer. A language pack is a file the
    host loads (§10.5), so only the language in use takes memory and a new translation leaves the
    story's file alone.
61. Decided on 2026-12-29 by the maintainer, after comparing four ways to translate a card's
    rules text (in kreate's language, through an i18n package of its own for Ziggy data, as
    text templates, or joined from effect sentences): a data field marked
    `kreate: template NAME` holds a text template, whose slots the host fills from the struct
    `NAME` (§3.6.11). It is translated in the catalogs like a line (§10.1.10) and rendered from
    the linked story and a language pack, with no story running (§11.1.11). Marked `text`
    stays literal (decision 18). The numbers a card shows are the core's, so they are slots,
    not data the template reads; kreate's own inline forms keep one syntax and one translation
    kit, where a package of its own would bring a second of each, and story code in card text
    would need a running story to draw a card. Joining effect sentences stays a guide
    rule (§18.16). A replacement may change a template since decision 70, and one may read a
    grammar table since decision 71.
62. Decided on 2026-12-29 by the maintainer, while building the catalogs: the items of an enum are
    translated only when a line may print one (§10.1.5). Units for every enum would fill the catalogs
    with card keys and event names that no reader sees.
63. Decided on 2026-12-30 by the maintainer, while building the data overlays: only a translated
    line and the host's reads by path read a language's data (§10.1.7). Had every read taken the
    overlay, a condition on a noun's article would send the story another way in German, and a
    save made in one language wouldn't hold in another.
64. Decided on 2026-12-29 by the maintainer, while planning the language server: kreate has a
    formatter on `zig fmt`'s model, `kreate fmt`, with one layout and no options (§2.7), as goals §3.2
    says. Texts and comments stay byte for byte, no line is wrapped, and a comment after code gets
    one space and no column. On 2026-12-30 the maintainer chose to indent an area's cues like every
    other block, where most samples had them flush with the area: the rule then has no exception.
    Where nothing was said it does as `zig fmt` does: a break after a comma or an operator is the
    writer's, and a block neither starts nor ends with a blank line.
65. Decided on 2026-12-29 by the maintainer, after reading Ziggy's own language server: kreate has a
    language server, `kreate lsp` (§11.5), built on zigtools' lsp-kit, that serves a story's scripts
    and Ziggy files alike and asks `ziggy lsp` for what is Ziggy's. It reports for the whole story,
    150 ms after the last change, and watches the disk; an open file wins over the disk. At most 4
    stories are open. Beyond what Ziggy's server does it finds symbols and offers fixes, and a
    rename may touch a name the host binds: it says so, as it says what saves drop. The memory is
    fixed at the start. On 2026-12-30 the maintainer set it at 1 GiB per story: a story at the
    limits of §13.1 would need hundreds of gigabytes, which no system grants. Where nothing was
    said: positions are UTF-8 when the editor offers it, else UTF-16, and a change sends the whole
    file, both as in Ziggy's server; there are no semantic tokens, since tree-sitter-kreate
    highlights.
66. Decided on 2026-12-29 by the maintainer, while planning the language server's quick fixes: the
    errors themselves carry the fix, so `kreate check` says the same as the editor offers
    (§13.2.10). A name within 2 letters is suggested, and none when two are as close. Where
    nothing was said: in a name of 4 letters or fewer 2 letters are half the name, so there it
    is 1, and the suggestion prints as a note of its own like Zig's.
67. Decided on 2026-12-31 by the maintainer: a list or a map that a data file leaves out reads as
    empty (§3.6.4), as stock `ziggy check` accepts it. Where nothing was said: a plural's forms
    and the map that declares an enum are still written, since an empty one of either means
    nothing; a core's own type decodes it as an empty slice, or its Zig default if the field has
    one; and a map that decodes into a `std.EnumArray` must have every key, so it can't be left
    out.
68. Decided on 2026-12-31 by the maintainer: voice takes are numbered by the choices as written,
    with an item's name for a case, and the printed line gives the name of its own (§10.6).
    Without that a game would have to work out which text a line printed. Where nothing was said:
    0 is no choice, and an item that is named twice in a line is so once in its take.
69. Decided on 2026-12-31 by the maintainer: a mod is data files only (§10.2.8). A script is linked
    with its story, and no host replaces one, so §10.2.8 no longer speaks of a mod's scripts. A
    text that the mod leaves as shipped keeps the story's translation; the others have IDs in a
    lock file of the mod's own, whose folder is their scope, so an ID needs no name of the mod
    before it. The host is given small packs instead of catalogs, as it is for the story, with a
    call of its own after `set_data`, so that no host that has no mods changes.
70. Decided on 2026-12-31 by the maintainer: a replacement may change text templates (§3.6.11).
    They were fixed because their translations hang on their text, and a mod now brings its own.
71. Decided on 2026-12-31 by the maintainer: a text template reads a grammar table with
    `{@field(TABLE, slot, "field")}` (§3.6.11), the form that scripts have, so there is one way to
    look an item up. The link and the import check it, and nothing else of the scripts comes with
    it: templates still call no function, so a card is drawn with no story running.
72. Decided on 2026-12-31 by the maintainer: the plugin's signals `line` and `bark` hand over one
    object, a `KreateLine`, and `options` an array of `KreateOption` (§12.4.1), where the signal
    had six arguments. A handler in GDScript must take as many arguments as its signal has, so a
    new argument would break every game's; a new property breaks none.
73. Decided on 2026-12-31 by the maintainer: the story's language follows Godot's locale, and
    `Kreate.set_language` overrides it (§12.4.7). A game that translates its menus with Godot
    then has one language and one setting for it.
74. Decided on 2026-12-31 by the maintainer: Godot imports no file of the story (§12.5.1). The plan
    was one unit for each file, linked at game start. But a link reads the scripts' source anyway,
    for the texts' line IDs, and links a megabyte of story in half a second; an imported file has
    an `.import` file beside it, may be stale, opens in no text editor of Godot's, and is in an
    export only if the preset says so. An export plugin puts the files as they are into the game.
75. Decided on 2026-12-31 by the maintainer: a path to a value that is null in the shipped data is
    a note of `kreate check`, not an error (§6.4). A replacement may fill the value in, so the
    script can be right.
76. Decided on 2026-12-31 by the maintainer: what an option would call is a call of its own
    (§11.1.12), not a part of every menu. Most menus show no costs, and a game that shows them on
    hover asks for one option.
77. Decided on 2026-12-31 by the maintainer: a preview goes on past a row that changes the state,
    over a copy of it. A choice often sets a variable first and calls the game after it, and a
    list that ended there would say little.
78. Decided on 2026-12-31 by the maintainer: whole numbers may have a range, in data with the
    marker `kreate: range` (§3.6.3) and in scripts as a part of a parameter's type, `int(1, 999)`
    (§4.5.8; goals, Departures from Zig). Any parameter may have one, a script's own routine or
    function too, so there is no exception to learn. A value the link doesn't know is checked at
    the call, as its type is.
79. Decided on 2026-12-31 by the maintainer: a translation can't drop a number, in a text template
    or in a story line (§10.1.6.4, §10.1.10). A card's text that doesn't say its damage misleads
    the player in one language alone, and a game that checks its own texts for that sees only the
    source's. A name may have become a pronoun, so dropping one stays a note.
80. Decided on 2026-12-31 by the maintainer: kreate has a VS Code extension, published as Ziggy's
    is, with the language server in it as WebAssembly, one package for every platform (§11.5.10).
    A server under WebAssembly can't run another program, so Ziggy's module is linked into
    kreate's (§11.5.6), which changes decision 65: no `ziggy lsp` runs as a child process any
    more, in any editor. Ziggy's completions, hovers and definitions are part of its command and
    not of its module, so kreate has its own.
    Where nothing was said: the module is a dependency of kreate's own build only, as xmlread is,
    and a game's build doesn't fetch it.
81. Decided on 2026-12-31 by the maintainer: kreate has a plugin for the fizzy editor that does
    what Inky, ink's editor, does and more, in this repository (§11.6).
    Where nothing was said: a session is played again on the changed story, and its picks find their
    options by name and title and not by number, as Inky's do (§11.4.5); what couldn't be played
    waits, so a half-written change doesn't lose the writer's place; expressions are evaluated by the
    compiler as conditions, not by a language of the tool's (§11.4.6); errors aren't shown in the
    text until fizzy has a hook for it; and no snippets, word counts or web page are settled yet.
82. Decided on 2027-01-01 by the maintainer: a project's own snippets are a tool file,
    `snippets.ziggy` at the story's root (§3.7.5). They go through git with the story, and the
    language server offers them, so every editor has them; a setting of one editor's would do
    neither.
    Where nothing was said: a text has no places to fill in, as an editor's own snippets have,
    since not every editor knows them; and the linker checks no text.
83. Decided on 2027-01-01 by the maintainer: fizzy's plugin plays a story with kreate's package, in
    fizzy's own process, and draws it with dvui (§11.6.4). A web page that plays one, which Inky
    exports, comes later and on its own.
84. Decided on 2027-01-01 by the maintainer: Ziggy schema import is not proposed upstream, which
    changes decision 40. A marked union stays declared in each schema that uses it, merged when
    the copies agree (§3.6.5), or a field refers to its items with `kreate: item NAME`. Imports
    would change Ziggy, `kreate_data`'s decode of one schema and one document, the linker, hot
    reload and the language server, to spare one copy of five cases in the samples
    ([ziggy-proposals.md](ziggy-proposals.md), proposal 2).
85. Decided on 2027-01-01 by the maintainer: kreate takes Ziggy from KreaturaArt's fork,
    [KreaturaArt/ziggy](https://github.com/KreaturaArt/ziggy), while the changes it proposed
    upstream wait (issue 6f029da). Each change is a branch on upstream's main with a pull
    request of its own; the fork's main merges every branch kreate uses, and kreate pins a
    commit of that main. The language server, CI's check of the samples, Helix and fizzy all
    take Ziggy from there. An `any` field that may hold nothing is `?any`, as in the fork, not
    an `any` that may be left out (proposal 3); a `?any` marked `kreate: item NAME` that is left
    out or `null` is the empty set (§3.6.4). Field defaults come from the fork too, once its main
    has them (proposal 4).
86. Decided on 2027-01-01 by the maintainer: everything here has one version and comes out together,
    by one tag `vX.Y.Z` and as one GitHub release ([releasing.md](../docs/releasing.md)). A fix in
    one plugin is a new version of all.
87. Decided on 2027-01-01 by the maintainer: writers get an app, *Kreate*, which is fizzy with its
    files, its text editor and kreate's plugin built in, and nothing else. It is packed the way
    fizzy's own releases are, for Windows and macOS, and for Linux as that takes no more work.
88. Decided on 2027-01-01 by the maintainer: a schema's field may give a default (§3.6.4), as
    KreaturaArt's fork has them (proposal 4 of [ziggy-proposals.md](ziggy-proposals.md), issue
    d46bcc1), on fields that aren't translated or the host's paths only: a default on a field
    marked `text`, `plural`, `template`, `area` or `character` is a link error, which may be
    lifted later, as that only accepts more. The samples leave out the zeros that mean none and
    the `.none` abilities; weights, rarities and kreate's own tool files write every value.
    Decided with it: kreate takes no string or list as a default, as the memory of a decode
    is sized by the document's bytes and a default's would come again in every entry that
    leaves it out; nor a struct or a map, as the fork takes none. Where nothing was said: a
    core's Zig type may leave a default out, and one it gives must equal the schema's, as
    Ziggy's type checker wants, but for a union's case with a value, where it gives none.
89. Decided on 2027-01-02 by the maintainer: `kreate build` writes one file, the story's
    **bundle** `NAME.kreate.bin` (§11.4.8), and nothing else: the linked story, its language
    packs and the host's tool files as written, the cast and its schema, with no engine asset in
    it. `kreate.addStory` embeds it, and the Godot plugin exports it in the place of the story's
    files, so an exported game links nothing and a story with errors isn't exported. Its entries
    may be deflated, with `--compress`, the one compression Zig's std writes; they are stored by
    default. A mod's `kreate build --mod` writes one bundle of its data packs, `MOD.kreate.bin`.
    The name keeps the image from being taken for a `.kreate` script, as the former
    `NAME.kreate` was. Where nothing was said: the bundle is a container of the images kreate
    had, each checked by its own load, not a format of its own
    ([bundle_format.md](../docs/bundle_format.md)); it is hashed whole with Wyhash; an entry that
    deflate doesn't make smaller is stored.
90. Decided on 2027-01-02 by the maintainer: kreate has a tutorial, **kreatelings**, after ziglings
    and rustlings, in the top-level folder `kreatelings-tutorial/` (§11.4.9). It is for writers
    and teaches the language, assuming no programming: 46 lessons in seven parts, each part closed
    by a quiz, 52 steps in all, from a first line to a story of the writer's own with its tests.
    Embedding in a game stays in the docs. `kreate learn` runs it with nothing but kreate; `kreate learn --init` writes
    the lessons the binary embeds. Each lesson's solution ships, and is named once the lesson is
    solved. A hint shows from a lesson's second failure on. Its lessons are one running world,
    Saltmarrow, a fishing village where the sea hums at night: cozy horror, melancholic and
    never grim. Where nothing was said: a lesson is checked by its story tests, so progress needs
    no file of its own; CI checks that each lesson fails as it ships and passes with its solution,
    in a test of `zig build ci` over the lessons kreate embeds.
    Later the same day: the check is in the `cli` module, beside the test bench that an editor
    already takes from it; `kreate.Watcher` gives a story's tests with the option `tests`, so a
    saved test is checked again; and a row that reads as a sentence without its `|` is told "a
    text line starts with '|', a spoken one with a name and ':'".
91. Decided on 2027-01-02 by the maintainer: the Zig bindings take the loaded bundle, in a release
    and in a dev build alike (§11.3.3): `init(&core, &bundle, memory)`, `reload(&bundle, …)` and
    `Texts.init(&bundle)`. `Bundle.load` loads every pack, so `set_language` only switches, needs
    no memory and can't meet a damaged pack. In exchange every language stays in memory. Before,
    the bindings had the packs as bytes and room for one loaded pack at a time.

---

## 21. History

How this design was reached, for readers who want the reasons. None of these documents is
needed to read this spec.

- [explorations/README.md](explorations/README.md): rounds 1 and 2 (syntax directions,
  storylets), which chose cards (cards.md, direction E, 2026-11-28; now in git history).
- Round 3: [round3/](explorations/round3/) and the drafts in
  [round3-drafts/](explorations/round3-drafts/), among them Screenplay+.
- Round 4: Godot integration ideas, [round4/](explorations/round4/).
- Round 5: Screenplay+ Stage and the file layout study, [round5/](explorations/round5/).
- Round 6: the review, [round6-review/REVIEW.md](explorations/round6-review/REVIEW.md).
- Round 7: the lantern fair in Stage and revised,
  [round7-lantern-fair/](explorations/round7-lantern-fair/).
- Round 8: the final design and its decisions,
  [round8-final/DESIGN.md](explorations/round8-final/DESIGN.md), the spec details
  [gaps.json](explorations/round8-final/gaps.json), and the side-by-side report
  [report-final.html](explorations/report-final.html).
- Card games, 2026-12-13: a study of a deck-building roguelike and of a card game played
  against a game master found 15 gaps; the maintainer chose a solution for each (issue
  1472d6b and its sub-issues). Ziggy data, extern functions, waiting routines, resets, random
  streams, event settings and styles came from it, with the samples
  [cabin/](../samples/cabin/) and [stair/](../samples/stair/).
- Ziggy as the data language, 2026-12-13: a review of the whole design moved what is data
  out of the scripts (issue f572066): constants, lookup tables, language files, tag
  conventions, presentation and the lock file.
- Authoring for a Zig core, 2026-12-20: three workflows were compared, schema-first,
  story-first and card-centric in the running game (issue a91d331). The schema-first
  contract was chosen, with optional host functions from the second and hot reload and a
  console from the third.
- The cardgame-workflow sample, 2026-12-21: a review of
  [cardgame-workflow/](../samples/cardgame-workflow/) found what the sample wrote twice or
  had to work around (issue c5ddf33 and its sub-issues), and the maintainer decided each
  finding (decision 41).
- The cue, 2026-12-25: a card game's own cards and kreate's cards read two ways in every card-game
  sample, so the story unit became the cue and the speaker's cue the tone, and the pile image gave
  way to cues that play (decision 42).
- card-game, 2026-12-26: planning the embedding for a roguelike deckbuilder whose rules,
  replays and swarm tests live in a Zig core settled how that core reads data, reloads stories
  and data during a run, and builds for release (decision 43).
- Card text, 2026-12-29: four ways to translate a card's rules text were weighed, card texts in
  kreate's language, an i18n package for Ziggy data alone, text templates and sentences joined
  from effects; the maintainer chose text templates (decision 61).
- Tools for editors, 2026-12-29: Ziggy's language server was read as the model for kreate's, and
  brought the formatter first, so that the server's tests are written against formatted samples
  (decision 64). The server's contract followed on 2026-12-30 (§11.5, decision 65).
