# The unit image

`kreate/src/compiler/unit_image.zig` writes a file's unit (M2) as bytes and loads it back
without parsing, after inkz's `docs/program_image.md`. The language server keeps one image per
`.krt` file. A unit holds only indices into its own sections, never pointers, so its sections
are the whole unit. Writing one writes the sections. Loading copies the sections into the
caller's buffers and checks them.

```text
unit_build.build(path, source, buffers) !Unit       // the unit of one file
unit_image.write(&unit, writer)                     // its image, deterministic
unit_image.image_bytes(&unit)                       // the size write produces
unit_image.source_bytes_of(bytes) !u32              // to size the buffers before a load
unit_image.load(bytes, buffers) !Unit               // everything checked
unit_image.load_trusted(bytes, buffers) !Unit       // header and layout checked
unit_image.view_trusted(aligned_bytes) !Unit        // as load_trusted, without a copy
unit_image.image_bytes_max(source_bytes)            // a unit without diagnostics fits
unit_dump.write(&unit, writer)                      // the text form the golden files hold
```

A unit is a pure function of its path in the story and its bytes. The path decides rules
such as story tags only in `story.krt`. The same path and bytes give the same image bytes, and
writing a loaded unit gives its image back. A test checks both over every sample. Names stay
unresolved: each one is a reference, which the linker (M3) resolves as it patches a
relocation. A unit holds its IR and positions only, with no source, tokens or tree. A file
with errors still gives a whole unit, with its diagnostics.

Buffers are the caller's, and nothing is allocated. `UnitLengths.of(source_bytes)` gives each
buffer's length: twice what the densest inputs measured need. `unit_buffers_test.zig` checks
that the densest inputs use at most half of every buffer. A denser file fills a buffer and
gets a diagnostic, never a crash.

## Format, version 21

All integers are little-endian. A big-endian host gets `UnsupportedEndianness`.

**Header** (40 bytes):

| Offset | Field | Value |
|---:|---|---|
| 0 | magic | the 8 bytes `KREATEUN` |
| 8 | format version | 23 |
| 12 | endianness word | `0x01020304` |
| 16 | source hash | u64: Wyhash, seed 0, of the source bytes |
| 24 | source bytes | the file's size, at most 1 MiB |
| 28 | path | the string id of the file's path in the story |
| 32 | sections count | 31 |
| 36 | diagnostics dropped | the diagnostics past the 256 kept, counted |

**Section table:** for each section, in the order below, two u32 values: the element size in
bytes and the element count. A reader rejects a size that differs from its own
(`SectionLayoutMismatch`).

**Sections**, each padded with zeros to a multiple of 8 bytes. The image ends exactly after
the last section's padding.

| # | Section | Element | Bytes |
|---:|---|---|---:|
| 0 | string bytes | u8 | 1 |
| 1 | string ends: one past each string's last byte; string 0 is `""` | u32 | 4 |
| 2 | positions: offset, line, column | record | 12 |
| 3 | diagnostics: code, position, message | record | 12 |
| 4 | declarations: kind, name, scope, position, parameter word, range (first, last) | record | 28 |
| 5 | references: form, names start, names count, scope, detail, position | record | 24 |
| 6 | reference names: each reference's path, one after the other | string id | 4 |
| 7–30 | the structure tables, in `unit_tables.Table` order (below) | record | |

Records are `extern struct`s written as bytes: u32 fields (i32 for a range's ends, one u64 in
the header), in the order listed, with no padding. `unit_image.zig` pins every record's size and field offsets at compile
time (`record_layouts`). Indices are u32. `0xFFFFFFFF` is `none`, or `no_record` for a record
index. A range is two words, `start` and `count`, into another table; an empty range is
`{0, 0}`. A code range is a range of the code. Kinds, forms and codes are u32 enums: the value
is the name's position in the lists below. Flags are a u32 whose low bits are listed first,
and whose unused bits are zero.

### Structure tables

| # | Table | Fields | Bytes |
|---:|---|---|---:|
| 7 | variables | declaration, value (code) | 12 |
| 8 | enums | declaration, items (range) | 12 |
| 9 | items | declaration, value (i32) | 8 |
| 10 | functions | declaration, flags (extern, table, inputs), parameters count, value (code), arms (range) | 28 |
| 11 | arms | position, condition (code), value (code) | 20 |
| 12 | routines | declaration, flags (extern, wait, body), parameters count, body (code) | 20 |
| 13 | cues | declaration, flags (once, again, side), conditions, rows (code), offers | 32 |
| 14 | options | declaration, position, flags (say, once, again, title, refusal), title (message), title source (string), conditions, refusal (code), rows (code) | 44 |
| 15 | asks | position, offers | 12 |
| 16 | offers | kind (option, join), index: the option's record or the `with` path's reference | 8 |
| 17 | conditions | position, kind (needs, wants), code | 16 |
| 18 | areas | declaration, flags (bark, shuffle, event), variables, cues | 24 |
| 19 | characters | declaration, name (message), actor (record), variables, answers, cues | 36 |
| 20 | actors | declaration, handle (string), character (record, or `no_record` for a prop) | 12 |
| 21 | answers | declaration, event, key, key item (references), areas (range of answer areas) | 24 |
| 22 | answer areas | reference | 4 |
| 23 | story tags | position, message | 8 |
| 24 | story notes | position, text (string) | 8 |
| 25 | messages | kind, position, speaker (reference), tone (string), pieces, tags, notes, owner (declaration) | 44 |
| 26 | message pieces | kind, text (string), code, built-in, site (record) | 24 |
| 27 | notes | string | 4 |
| 28 | variation sites | built-in (id), choices (1 to 16), holder (declaration) | 12 |
| 29 | code opcodes | u8 | 1 |
| 30 | code operands | u32 | 4 |

Records are written in node order, children before their parents, so a record's parts exist
when it is written, and the parts of one owner are contiguous. A part listed by its owner is
written with its owner: a menu's options with their cue or ask, an area's or a character's
cues with it, and a character's actor with it.

**Save keys.** An unnamed option with a title keeps the title as written, its source bytes
trimmed, as a string: what the stand-in for its line ID is made from, which keys it in a save
while its title has none (spec §8.11.2), so a change to how the compiler lowers code never
renames it. Every other option keeps the empty string. A variation site names its holder: the
innermost function, routine, character, cue or named option around it, or `none` (a story
tag's), and a save keys the site by the holder's path and its place among the holder's sites.

**Messages.** Each text line, spoken line, title, character name line and tag is a message:
one output line, and the unit a translation replaces. Its pieces are the ones
`line_text.scan` finds:

- text, with its escapes decoded; a text choice is trimmed at both ends, and an empty choice
  has no piece;
- `value`, `{expr}`: its code leaves the value;
- `form_if`, `{if c:`: its code leaves the condition;
- `form_builtin`, `{@plural(n):`: its code leaves the arguments, and its built-in word is a
  built-in call (below); an inline variation, `{@cycle:`, names its variation site, every
  other piece `no_record`;
- `broken`: a value or form a syntax error broke, or an unknown built-in;
- `separator` (`/`), `close` (`}`) and `glue` (a final `\`).

A **variation site** is a variation row or an inline variation (spec §5.7, §6.2): its
built-in and its number of choices. The story's state keeps a counter and a shuffle order
for each one (§8.1.6).

A message's **owner** is the declaration whose line it is (spec §10.2.2): the innermost cue,
named option, character, function or routine around it, or `none` for a story tag. The lines
of an unnamed option are its cue's, also when a named option holds the `ask` it stands in.

A line's tags are the tag messages right after its own message, and its notes are the
`notes` after those of the message before it. A message's slots have their code before the
message itself, so the code of the rows that print it is never interrupted.

### Code

An instruction is an opcode byte and a u32 operand at the same index of the two code
sections. The code is stack code: an expression leaves its value on the stack, and a row
leaves the stack as it found it. Values are dynamically typed (spec §6.3), so no types are
checked here. Jumps go forward, at most to the end of their code range.

| Opcodes | Operand |
|---|---|
| integer | i32 |
| decimal | f32 bits |
| text | string |
| true, false | none |
| set: pops its items and pushes their set | count |
| message: a function's text line, as text | message (text) |
| load: a variable, a history, data, an item or an enum's set | reference: value, item or target |
| reference: a cue, option, area or folder, for a built-in | reference: history or folder |
| call: pops the arguments (the reference's detail) and calls the function | reference: call |
| builtin | built-in call |
| negate, not, multiply, divide, add, subtract, equal, not_equal, less, less_equal, greater, greater_equal, has, lacks | none |
| jump_if_false_or_pop, jump_if_true_or_pop (`and`, `or`), jump, jump_if_false (pops) | target: an instruction index |
| say: prints a text or spoken line | message (text) |
| tag: a tag that follows no line, for the next printed line | message (tag) |
| store: pops into the variable an effect sets | reference: target |
| run: pops the arguments and runs the routine | reference: use, branch_use |
| run_builtin | built-in call |
| setting: pops a value for a setting of the `go` after it | reference: setting |
| go: moves to the area, then sets its settings | reference: go |
| finish | none |
| ask: offers the ask's menu, then goes on after it | ask record |
| vary: a variation row; a jump to each choice's rows and one past them all follow it, and it goes on at the chosen one | variation site |

The opcode values follow this table's order: integer is 0, vary is 38. A built-in call is a
u32: the low 8 bits are the built-in's id, the high 24 bits its argument count. A variation
row's code is `vary`, its jump table, then each choice's rows ending in a jump past them all;
`@once` takes the last jump when its choices are used up.

### Enums

- **Declaration kinds:** variable, enum, item, function, routine, parameter, area, character,
  prop, actor, cue, option, answer.
- **Parameter words:** none, int, float, bool, text: the type a word names after a
  parameter's `:` (spec §4.5.8). A parameter that names an enum has a parameter_type
  reference and the word none, as every other declaration has. Its range is the first and the
  last whole number that an int takes, `int(1, 999)`: i32s, the least and the greatest one for
  an int without a range and for everything else.
- **Reference forms:** value, call, use, branch_use, target, history, folder, go, setting,
  with, speaker, event, answer_area, answer_key, item, parameter_type. A reference's detail
  is 1 for a value written `@"…"`; the argument count of a call or a use; a setting's `go`,
  before it; an item argument's place among its call's arguments plus one, right after the
  call; a typed parameter's declaration; else 0.
- **Diagnostic codes:** syntax, too_dense, duplicate_name, reserved_name, duplicate_item_value,
  too_many_items, unknown_builtin, builtin_form, self_name, self_timing, placement, limit,
  range.
- **Message kinds:** text, title, tag.
- **Piece kinds:** text, value, form_if, form_builtin, broken, separator, close, glue.
- **Built-in ids:** `@turns`, `@choice_count`, `@random`, `@min`, `@max`, `@mod`, `@int`,
  `@floor`, `@float`, `@count`, `@lowest`, `@highest`, `@range`, `@random_item`, `@value`,
  `@item`, `@times`, `@this_visit`, `@picks_since`, `@plural_of`, `@field`, `@seed_random`,
  `@reset`, `@stopping`, `@cycle`, `@shuffle`, `@once`, `@plural`, `@em`, `@style`, `@pause`,
  `@event`, `@wait`.

## Loading untrusted images

`load` never trusts its input. An image that is not a unit returns a named fault
(`unit_image.Fault`) and never crashes. It checks, in order:

1. The header and the section table: `NotAUnitImage`, `UnsupportedEndianness`,
   `UnsupportedFormatVersion`, `SectionLayoutMismatch`. Then the sections' bounds and zero
   padding: `ImageTruncated`, `InvalidPadding`.
2. Each section's count against `UnitLengths.of` the source size: `InvalidSize`.
3. The strings: ends in order, UTF-8, no duplicates (`InvalidStrings`). Then the path
   (`InvalidPath`) and every position against the source size (`InvalidPosition`).
4. The diagnostics, declarations and references: every kind, form and code, index, scope and
   detail (`InvalidDiagnostic`, `InvalidDeclaration`, `InvalidReference`).
5. The structure tables (`unit_image_tables.check`), each with a fault of its own (`InvalidCue`,
   `InvalidMessage`, …):
   - every index is in range and of the kind its slot takes;
   - each part stands in its owner;
   - ranges tile their table or follow one another;
   - every message's pieces nest, at most 3 deep, and each inline variation names a site of
     its built-in;
   - every variation site is a variation's, with 1 to 16 choices, and its holder is none or
     a declaration of a holder's kind (`InvalidVariationSite`);
   - an option keeps a title source exactly when it is unnamed and has a title;
   - every instruction's operand fits its opcode, and every code range is inside the code with
     its jumps inside the range, and each `vary` with its whole jump table (`InvalidCode`).

Only a unit with diagnostics may hold records without a declaration, or `broken` pieces.

Tests set the words of each table, each in turn, to wrong values, and expect the named
fault. Two fuzz targets load images: any bytes, and a valid image with a few bytes set,
inserted or deleted. Two more build units, from any bytes and from mutated samples, and
round-trip each through its image. `zig build ci` runs them on their corpus, and
`zig build test --fuzz` runs them for as long as wanted.

`load_trusted` is for images this build wrote itself. It checks the header and the layout as
`load` does, and trusts the contents. Safe builds still check them, and panic on a bad one.
`view_trusted` does the same without a copy: the unit's slices point into the image, whose
start must be 8-aligned, as each section is. A story keeps its units this way (M3.1.1).

`image_bytes_max(source_bytes)` bounds the image of a unit without diagnostics: twice the
densest input measured, 34 bytes per source byte (`#a` repeated, 33.3: a story tag, its message,
its piece and positions), besides the header, the table, the path and the padding.
`unit_buffers_test.zig` checks it with the other buffers. Diagnostics' messages can make an
image longer, so a story keeps only the diagnostics of a unit that has any.

## Sizes

Image bytes per source byte, for every sample (format 20):

| Sample | Source | Image | Per byte |
|---|---:|---:|---:|
| `00_showcase.krt` | 2,127 | 7,520 | 3.5 |
| `01_last_ferry.krt` | 8,357 | 11,512 | 1.4 |
| `02_market_days/02_market_days.krt` | 11,744 | 19,840 | 1.7 |
| `03_lighthouse_night/03_lighthouse_night.krt` | 12,307 | 24,888 | 2.0 |
| `cabin/story.krt` | 6,737 | 9,864 | 1.5 |
| `cabin/table/table.krt` | 2,307 | 4,864 | 2.1 |
| `cardgame-workflow/host.krt` | 1,473 | 976 | 0.7 |
| `cardgame-workflow/map/map.krt` | 3,372 | 7,072 | 2.1 |
| `cardgame-workflow/story.krt` | 3,168 | 3,024 | 1.0 |
| `cardgame-workflow/table/table.krt` | 1,981 | 3,416 | 1.7 |
| `road/story.krt` | 4,767 | 5,808 | 1.2 |
| `road/trail/trail.krt` | 1,944 | 5,024 | 2.6 |
| `stair/depths/depths.krt` | 1,231 | 2,736 | 2.2 |
| `stair/shallows/shallows.krt` | 3,769 | 7,640 | 2.0 |
| `stair/story.krt` | 4,810 | 5,144 | 1.1 |
| `story/fair/fair.krt` | 12,796 | 28,192 | 2.2 |
| `story/harbour/harbour.krt` | 3,142 | 4,856 | 1.5 |
| `story/harbour/pip.krt` | 2,320 | 2,016 | 0.9 |
| `story/market/market.krt` | 10,292 | 16,544 | 1.6 |
| `story/story.krt` | 3,511 | 1,080 | 0.3 |
| all | 102,155 | 172,016 | 1.7 |

A file of comments and prose costs least. `00_showcase.krt` uses every construct in 2 KiB and
costs most. The fixed part is the 40-byte header and the 248-byte section table.

## Changing the format

Change the format only together with `format_version`, and say what changed in its doc
comment. A reader accepts only its own version. An image is a cache of its file, so a
mismatch means building the unit again, not converting the image.
