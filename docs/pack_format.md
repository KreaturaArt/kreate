# The language pack

A language pack (`kreate/src/compiler/pack_image.zig`, spec §10.5) is what a host loads to play
a linked story in another language. `kreate build` writes one for each language of the
manifest into the story's bundle, after the linked story ([bundle_format.md](bundle_format.md)).
`kreate.Packs` makes the same bytes in memory.

A pack belongs to one linked story, whose hash it holds, and is an addition to it. It has a
line for each of the story's messages, the pieces, code, strings and paths of the translated
ones, the translated texts of the data, the names of items, and the data files that the language
has of its own. Everything else is the story's:
the rows, the conditions, the state's layout. So a story plays the same way in every language.

```text
language_packs.Builder.init(gpa, arena, &story, &remarks) !Builder
builder.pack(language) !Parts                         // the pack's sections
pack_image.write(&parts, writer)                      // its image, deterministic
pack_image.image_bytes(&parts)                        // the size write produces
pack_image.load_memory_bytes(&linked, bytes) !u64     // to size the memory before a load
pack_image.load(&linked, bytes, memory) !Pack         // everything checked
pack_image.load_trusted(&linked, bytes, memory) !Pack // layout and data checked: a bundle's
```

## What a line is

`Builder` reads the catalogs `l10n/CODE.po` (docs of the format: spec §10.3), checks each
entry as `kreate import --check` does, and takes for each line the first translation there is
(spec §10.3.3):

1. the pack's language's, `de_AT`;
2. for a language in a region, the language's own, `de`, if the manifest names it. A language in
   another script is another language: `zh_Hant` doesn't fall back to `zh`;
3. the source's: the line has no language, and the pack has nothing of it.

A translation of a text that changed since is taken as well, if it still keeps the rules. An
entry marked fuzzy isn't done, and isn't taken. A line keeps the language its text is in: its
numbers, lists and plurals follow that one.

The translated lines are written in the place of their texts and the whole story is linked
again (`translated_story.zig`), so a line's code is the compiler's own. `pack_parts.zig` takes
the lines from that story and names what they use by the first story's indices.

## The language's own data files

A file `l10n/CODE/PATH.ziggy` stands over the story's data file at `PATH.ziggy` (spec §10.1.7).
`language_overlays.zig` lays it over the story's document, or over the one of the language it
falls back on: fields and map entries by their names, any other value whole. The pack has the
document that comes of it, complete, so a load needs no more than to read and check it, as it does
one that the host gives (`set_data`). A file that breaks a rule is a remark at its place, and
there is no pack.

Only what prints reads it: a translated line's second pass, and the host's reads by path. A data
value that the state holds is a node of the story's document, so the node at the same path in the
language's document is read for it.

## Indices

A pack's string, code, path and path step indices are those of one story made of the two: the
linked story's records, then the pack's. A pack whose story has 900 strings has string 900
first. A string or a path that the story has too is named by the story's index and isn't in the
pack. Variation sites, declarations, records and data nodes are always the story's.

A load makes that story: the linked story's strings, code and paths with the pack's after them,
and its messages with the pieces of the pack's lines. Whatever reads a linked story reads this
one.

## Format, version 2

The header, the section table and the padding are the linked story's (`docs/linked_format.md`),
with the magic `KREATEPK`, the version 2 and 15 sections.

| # | Section | Element | Bytes |
|---:|---|---|---:|
| 0 | story: the linked story's hash, one | u64 | 8 |
| 1 | languages: each language's code, then zeros; the pack's own first | 12 bytes | 12 |
| 2 | lines: language, pieces (range), one for each message of the story | record | 12 |
| 3 | pieces: as the linked story's message pieces | record | 24 |
| 4 | string bytes | u8 | 1 |
| 5 | string ends: one past each string's last byte | u32 | 4 |
| 6 | code opcodes | u8 | 1 |
| 7 | code operands | u32 | 4 |
| 8 | paths: as the linked story's | record | 44 |
| 9 | path steps | string id | 4 |
| 10 | data texts: data file, node, language, forms (range) | record | 20 |
| 11 | data forms | string id | 4 |
| 12 | item names: declaration, language, name | record | 12 |
| 13 | overlays: data file, bytes (range) | record | 12 |
| 14 | overlay bytes: Ziggy documents | u8 | 1 |

- **Story.** Wyhash, seed 0, over the linked story's image. Any edit of the story gives it
  another, so its packs are built with it.
- **Languages.** The pack's own, then the one it falls back on, if any. A record's language is a
  place among them.
- **Lines.** A line without a translation has the language `0xFFFFFFFF` and no pieces. The
  others' pieces follow one another and use the section up.
- **Data texts.** The translation of a field marked `kreate: text`, `kreate: plural` or
  `kreate: template`: its value's node in the data file's document, and its forms, one for a text
  or a text template, and as many as the language has for a plural, in CLDR's order. They are sorted by data file, then node, and their forms follow one
  another. A marked field of a tool file (`story.ziggy`, `tags.ziggy`) isn't there, as no story
  reads one.
- **Item names.** The names of the items that lines print (spec §10.1.5), sorted by declaration.
- **Overlays.** The document of each data file that the language has of its own, sorted by data
  file; their bytes follow one another and use the section up.

The plural rules, the decimal sign, the list separator and the direction aren't in the file:
kreate has them for every language it takes, and a language's code names them.

## Loading untrusted packs

`load` trusts nothing. Bytes that aren't a pack of this story are a named fault
(`pack_image.Fault`), never a crash. It checks, in order:

1. the header, the section table and the padding, as the linked story's; `NotALanguagePack` for
   another magic;
2. the counts (`InvalidCount`): one hash, 1 to 64 languages, a line for each message, an operand
   for each opcode, and no index of the two together past a u32;
3. the hash (`PackOfAnotherStory`);
4. the languages (`InvalidLanguage`), the strings (`InvalidStrings`; none is empty), the lines
   (`InvalidLine`) and the paths (`InvalidPath`);
5. the story the two make, as a linked story's is (`linked_image_checks.check_story`): the
   pieces' kinds and nesting, every code range, operand, target and site;
6. the overlays (`InvalidOverlay`): in order, each a document that its data file's schema and the
   story take, of a file with no text for the catalogs;
7. the data texts (`InvalidDataText`) and the item names (`InvalidItemName`): in order, of a
   text, an array or an item that is there, and no longer than a text value (spec §13.1). What a
   text template's text holds, a render checks: a wrong one prints the source's text.

What the build proved of a translation's meaning (spec §10.1.6) stays trusted: only a build
makes a pack.

Tests set the words of each section to wrong values, change every byte of a pack, and fuzz it
(`pack_image_test.zig`).
