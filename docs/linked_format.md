# The linked story's image

`kreate/src/compiler/linked_image.zig` writes a linked story (M3.1) as bytes and loads it
back without linking again, after the unit image (`docs/unit_format.md`). It is the
first entry of the bundle that `kreate build` writes and `addStory` embeds
([bundle_format.md](bundle_format.md), spec §11.3, §11.4). The image holds the story
whole, with no slice of the files it was linked from. Its files' and folders' paths are bytes
of its own. Each data file is its schema's and its document's bytes, read again on load as
the link read them (maintainer, 2026-12-28), and so is the tag schema.

```text
story_link.link(&imported, memory) Linking            // .story: the linked story, if it links
linked_image.write(&linked, writer)                   // its image, deterministic
linked_image.image_bytes(&linked)                     // the size write produces
linked_image.load_memory_bytes(bytes) !u64            // to size the memory before a load
linked_image.load(bytes, memory) !Linked              // everything checked
linked_image.load_trusted(bytes, memory) !Linked      // header and layout checked
story_dump_linked.write(&linked, writer)              // the text form the golden files hold
```

The same story always gives the same image bytes, even when it is linked into memory that
held other bytes before. Writing a loaded story gives its image back, and its dump is the
linked story's. A test checks all three over every sample.

A linked story holds only indices into its own sections, never pointers into the files, so
its sections are the whole story:

- the tree's strings, folders, declarations, data files and name table (story_tree.zig);
- each unit's positions and references, one unit after another;
- each reference's target, and the paths into data;
- the structure tables, the units' merged, with the story's indices;
- the data files' bytes and the keyed maps.

The code's operands of reference kind name targets, not references. The references stay,
for the tables' fields that name one and for messages and dumps.

## Format, version 15

All integers are little-endian. A big-endian host gets `UnsupportedEndianness`.

**Header** (24 bytes):

| Offset | Field | Value |
|---:|---|---|
| 0 | magic | the 8 bytes `KREATEST` |
| 8 | format version | 15 |
| 12 | endianness word | `0x01020304` |
| 16 | sections count | 50 |
| 20 | reserved | 0 |

**Section table:** for each section, in the order below, two u32 values: the element size in
bytes and the element count. A reader rejects a size that differs from its own
(`SectionLayoutMismatch`).

**Sections**, each padded with zeros to a multiple of 8 bytes. The image ends exactly after
the last section's padding.

| # | Section | Element | Bytes |
|---:|---|---|---:|
| 0 | string bytes | u8 | 1 |
| 1 | string ends: one past each string's last byte; string 0 is `""` | u32 | 4 |
| 2 | string slots: the strings' lookup table | u32 | 4 |
| 3 | path bytes: the files' paths, then the folders' | u8 | 1 |
| 4 | files: path (range of path bytes), kind, folder | record | 16 |
| 5 | folders: name, parent, path (range of path bytes) | record | 16 |
| 6 | declarations: kind, name, scope, folder, file, unit, line, column, origin | record | 36 |
| 7 | data files: name, folder, document, schema, read, schema bytes, document bytes | record | 36 |
| 8 | slots: the name table, namespace, name, kind, index | record | 16 |
| 9 | units: file, positions (range), references (range) | record | 20 |
| 10 | positions: offset, line, column | record | 12 |
| 11 | references: form, names start, names count, scope, detail, position | record | 24 |
| 12 | reference names | string id | 4 |
| 13 | targets: one for each reference | target | 4 |
| 14 | paths: start, steps, data file, type, node, marker kind, limit, name, start, range | record | 52 |
| 15 | path steps: each path's names past its start | string id | 4 |
| 16 | data bytes: each data file's schema and document, then the tag schema | u8 | 1 |
| 17 | keyed maps: enum declaration, data file, entry type | record | 12 |
| 18 | variable kinds: one for each variable, by its record | u8 | 1 |
| 19 | function kinds: one for each function, by its record | u8 | 1 |
| 20 | parameter types: kind, enum declaration, range (first, last), one for each declaration | record | 16 |
| 21 | state order: kind (variable, area, cue, option, site), record | record | 8 |
| 22 | start area: the record of the area a stand-alone reader starts in, none or one | u32 | 4 |
| 23 | tag schema: its bytes, a range of the data bytes, none or one | range | 8 |
| 24 | languages: each language's code, then zeros | 12 bytes | 12 |
| 25 | line IDs: one for each message, or none at all | u32 | 4 |
| 26–49 | the structure tables, in `unit_tables.Table` order | record | |

Records are `extern struct`s written as bytes: u32 fields in the order listed, with no
padding. `linked_image.zig` pins the story's own records' sizes and field offsets at compile
time (`record_layouts`); `unit_image.zig` pins the unit's. Indices are u32. `0xFFFFFFFF` is
`none`. A range is two words, `start` and `count`. An empty range is `{0, 0}`, but for a
function's arms, an enum's items and an answer's areas, which keep their place. The
positions, references and the structure tables are as in the unit image, with the story's
indices (`docs/unit_format.md`).

**The story's own records:**

- **Files.** A file's kind is script, document or schema. Its folder is a folder's index.
- **Folders.** The root is folder 0: its name is `""`, its parent `none` and its path `.`.
  Every other folder's parent comes before it.
- **Declarations.** They are the tree's: each unit's, in the listing's order, then the data's.
  A declaration's scope is a declaration before it, or `none` for its folder. Its unit is
  `none` for data's. Its origin is script, data union (a union marked `kreate: enum`) or data
  map (a map marked `kreate: enum NAME`).
- **Data files.** Read is 0 or 1. A data file that read has its schema's and its document's
  bytes as ranges of the data bytes. One that didn't read has empty ranges. A text template
  (spec §3.6.11) has no compiled form: the link checked its text, and a render reads the text
  in the document again, so a damaged one is an error of that render.
- **Units.** A unit's file is a script. The units' positions and references follow one
  another and cover their sections.
- **Paths.** A path starts at a target that isn't a path, and its steps are a range of the
  path steps. Its end is a data file (or `none`), a type of that file's schema, and a node of
  its document, or `0xFFFFFFFF` where only the type is known. Then comes the field's marker:
  - its kind: none, text, area, character, plural, enum, item, template or range;
  - its limit;
  - its name, a range of the data bytes inside the schema's;
  - its start, an offset in the schema;
  - its range, the first and the last whole number (i32) of a field so marked.
- **Keyed maps.** A keyed map gives an enum declared by a data map the data file and the type
  of its entries.
- **State order.** Every variable, area, cue, option and variation site once, sorted by its
  key's bytes: the order of a save's entries (spec §8.11.1), worked out by the link so a save
  sorts nothing. A key names no file (`story_state_keys.zig`):
  - a variable, an area, a cue or a named option: its path, `market.square.quarrel`;
  - an unnamed option with a title: its cue's path, `.~` and its title's line ID,
    `market.square.greet.~K7Q2M`. A title without one has a stand-in, 16 hex digits of Wyhash,
    seed 0, over the cue's path, a zero byte and the title as written, with `, 2`, `, 3` for a
    second or third option of the cue with the same title;
  - a fallback: its cue's path and `, fallback N`, its place among the cue's fallbacks;
  - a variation site: its holder's path and `, vary N`, its place among the holder's sites.
- **Variable and function kinds.** The type the link worked out from each variable's
  starting value (spec §6.3), which sizes its place in the run's state, and from each
  function's value or table, which an extern function's host must return (§4.4.7.2):
  unknown, whole, decimal, truth, text, set, plural or data, 0 to 7. Unknown is a type the
  code doesn't settle, such as a function's whose arms disagree.
- **Parameter types.** The type each parameter names (spec §4.5.8), by its declaration:
  unknown, whole, decimal, truth, text or set, as the kinds above, a set's enum, and the
  first and the last whole number (i32) that an int takes, the least and the greatest one for
  an int without a range. A parameter without a type, and every other declaration, is unknown
  and of no enum. A function's or routine's parameters follow its declaration.
- **Start area.** Where a stand-alone reader starts (spec §8.2.1): the manifest's `start`
  (§3.7.1), else the first area of `story.krt` or of the single file. A story with neither
  has none.
- **Tag schema.** The bytes of `tags.ziggy-schema` (spec §3.7.3), if the story has one. The
  link checked every tag as written; the runtime checks one with inline logic by this schema
  when it is delivered (§9.4.5).
- **Languages.** The manifest's `languages` (spec §3.7.1), the source language first, or none
  for a story that names none, which is in English. Each code is one that
  `core.Language.find` knows, and none is there twice.
- **Line IDs.** Each message's line ID (spec §10.2), as the link found it in the story's lock
  file (`story_line_ids.zig`), the number its five base-32 digits write, or `none` for a message
  the file doesn't have and for one that isn't translated. A story without a lock file has an
  empty section.

**Targets.** A target is a u32. Its low 28 bits are an index and its high 4 bits a kind:

| Kind | Value | Index |
|---|---:|---|
| variable | 0 | its record |
| parameter | 1 | its place among its function's or routine's parameters |
| item | 2 | its declaration |
| enum | 3 | its declaration, read as the set of its items |
| function, routine, area, character | 4–7 | its record |
| actor | 8 | its record: a prop, or a character's actor |
| cue, option | 9, 10 | its record |
| folder | 11 | the folder |
| data file | 12 | the data file |
| event | 13 | talk, near, enter, use, happen |
| path | 14 | a record of the paths |

**Name tables.** Both are open-addressing tables with linear probing: the fewest slots, a
power of two, that keep each at most half full (`story_tree.compact`). The strings fill theirs
in id order, the names in the order of the tree's slots, so the same story always gives the
same tables:

- **String slots.** Each slot is 0 (free) or a string id plus 1. A string hashes by its bytes,
  with Wyhash, seed 0.
- **Name slots.** Each slot is a namespace, a name and what it names. The name's kind is
  declaration, folder or data file, and the index is that table's. The namespace is one of:
  - a folder's index;
  - the folder count plus a declaration's index;
  - `0xFFFFFFFE` for the story-wide enums and items;
  - `0xFFFFFFFF` for an empty slot, whose name is `none`, kind 0 and index `none`.

  A slot hashes by its namespace and name, as two u32 words, with Wyhash, seed 0.

## Loading untrusted images

`load` never trusts its input. An image that is not a linked story returns a named fault
(`linked_image.Fault`) and never crashes. It checks, in order:

1. The header and the section table: `NotALinkedImage`, `UnsupportedEndianness`,
   `UnsupportedFormatVersion`, `SectionLayoutMismatch`. Then the sections' bounds and zero
   padding: `ImageTruncated`, `InvalidPadding`.
2. The counts (`InvalidCount`):
   - the limits of spec §13.1 the runtime's buffers rely on: files, folders, data files,
     keyed maps, variables, areas, enums, characters and actors;
   - a target for each reference, a kind for each variable and function, a line ID for each
     message or none at all, and one start area and one tag schema at most;
   - at least one string, file and folder.

   Then each data file's and the tag schema's bytes, inside the data bytes and at most 1 MiB
   (`InvalidData`).
   Only then is the memory sized.
3. Each section's records, before any is read as the story's (linked_image_checks.zig):
   - the strings: ends in order, UTF-8, no duplicates, and slots that are the ones the
     strings fill (`InvalidStrings`);
   - the files' and folders' paths, which cover the path bytes in order (`InvalidFile`,
     `InvalidFolder`);
   - the units (`InvalidUnit`) and the declarations: kinds, origins, scopes each may stand
     in, and a unit of the declaration's own file (`InvalidDeclaration`);
   - the data files' files, kinds and bytes (`InvalidData`);
   - the name table: every slot's namespace, name and target, and a lookup from its hash
     that finds it before an empty slot or another of its name (`InvalidSlot`);
   - the positions (`InvalidPosition`), the targets' kinds (`InvalidTarget`), the paths'
     starts, steps and markers (`InvalidPath`), and the variables' and
     functions' kinds (`InvalidVariableKind`) and the parameters' types
     (`InvalidParameterType`).
4. The data files that read, read again from their bytes, and the tag schema, which must be
   one struct of tag values (`InvalidData`).
5. The story the records made:
   - its references, as a unit's load checks them (`InvalidReference`);
   - the paths' starts and ends against the data that read (`InvalidPath`);
   - each target: in range, a named option, and of a kind its reference's form names
     (`InvalidTarget`). The forms follow `story_forms.zig`. A path's start is what its first
     names resolved to;
   - the keyed maps (`InvalidKeyedMap`);
   - the state order: every entry once, each of a kind and of a record in its table
     (`InvalidStateOrder`). Its sorting is the link's, trusted;
   - the start area, an area's record (`InvalidTarget`);
   - the languages: each one kreate has the data of, and once (`InvalidLanguage`);
   - the line IDs: each a number five digits write, and once (`InvalidLineId`).
6. The structure tables, as a unit's are (`unit_image_tables.check_with`), through the story
   as one unit. An operand that names a target must be one that a form its opcode takes
   names (`InvalidCode`).

A story that passes has every index in range and of the kind its slot takes, and every
range inside its section. It writes its image again, and it dumps. What the link proved of
its meaning stays trusted: types, the reach rule, and where paths end in the data. Only the
link makes a linked story.

Tests set the words of each section and each table, each in turn, to wrong values, and expect
the named fault (`linked_image_load_test.zig`). Two fuzz targets load images: any bytes, and
the test story's image with a few bytes set, inserted or deleted. A story that loads must
write its image back and dump. `zig build ci` runs them on their corpus, and
`zig build test --fuzz` runs them for as long as wanted.

`load_trusted` is for images this build wrote itself. It checks the header and the layout as
`load` does, and trusts the contents, but for the data, which it reads again. Safe builds
still check it all, and panic on a bad image.

## Memory

`load_memory_bytes(bytes)` is exact: each section's copy, sized from the image's own counts,
and the buffers that read each data file again. Those are sized from the file's bytes alone,
at twice what the densest inputs need (`story_data.Buffers`). A test checks that every
sample fills at most half of each. A load allocates nothing else.

## Sizes

The image and load memory, in bytes, for every sample (format 10). The source is every file of
the story, its scripts, schemas and documents:

| Sample | Source | Image | Per byte | Load memory | Per image byte |
|---|---:|---:|---:|---:|---:|
| `00_showcase` | 2,133 | 11,008 | 5.2 | 14,736 | 1.3 |
| `01_last_ferry` | 8,368 | 14,640 | 1.7 | 17,616 | 1.2 |
| `02_market_days` | 13,314 | 28,856 | 2.2 | 172,699 | 6.0 |
| `03_lighthouse_night` | 12,929 | 35,032 | 2.7 | 93,733 | 2.7 |
| `story` | 32,116 | 65,568 | 2.0 | 81,512 | 1.2 |
| `cabin` | 14,055 | 23,888 | 1.7 | 225,755 | 9.5 |
| `stair` | 14,007 | 25,184 | 1.8 | 226,439 | 9.0 |
| `road` | 12,142 | 20,776 | 1.7 | 319,674 | 15.4 |
| `cardgame-workflow` | 17,989 | 27,056 | 1.5 | 345,842 | 12.8 |
| all | 127,053 | 252,008 | 2.0 | 1,498,006 | 5.9 |

The tree sizes its two name tables before it knows its names, for the most its files could
give: a name for every two bytes of data. Once the story links, `story_tree.compact` refills
each into the fewest slots that keep it at most half full. Format 1 kept the tree's tables, and
they were most of a data story's image (cabin's was 178 KiB). `00_showcase` uses every
construct in 2 KiB and costs most per byte. A story with data costs most to load, since its
data is read again. The fixed part is the 24-byte header and the 400-byte section table.

## Changing the format

Change the format only together with `format_version`, and say what changed in its doc
comment. A reader accepts only its own version. A story is linked again from its files, never
converted.
