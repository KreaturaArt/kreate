# The data pack

A data pack (`kreate/src/compiler/data_pack.zig`, spec §3.6.9) holds what the texts of a mod's data
files are in one language. `kreate build --mod` writes one for each language into the mod's bundle
([bundle_format.md](bundle_format.md)). A host loads that beside the files that it puts in the
place of the story's:

```text
story.set_data(path, bytes, memory, &diagnostic, &lost)   // the mod's file
kreate.ModBundle.memory_bytes(bytes, diagnostic) !u64     // to size the memory before a load
kreate.ModBundle.load(bytes, memory, diagnostic) !ModBundle
story.translate_data(path, mod.packs)                     // each checked with the file

kreate.data_pack_memory_bytes(pack_bytes) !u64            // for one pack alone
kreate.load_data_pack(pack_bytes, memory) !DataPack       // its form checked
```

A text that the mod leaves as shipped isn't in it: the story's language pack has that one
([pack_format.md](pack_format.md)). A changed text that no pack translates prints in the words of
the mod's file.

The story picks among the packs it was given by the language it is set to: that language's own
first, then the one it falls back on. So a host may give all it has at once, and a change of the
language needs no other call. The story reads the packs until the file is replaced again or
cleared; a hot reload that keeps the replacement keeps them too.

## Whose it is

A pack names a file by its path in the story and a hash of its bytes, and a text by the node of
its value in the file's document. It holds nothing of the story, so a mod goes on when the game is
updated, as long as the story still takes its files. A mod whose file changed by one byte needs its
packs built again.

## Format, version 1

The header, the section table and the padding are the linked story's
([linked_format.md](linked_format.md)), with the magic `KREATEDP`, the version 1 and 5 sections.

| # | Section | Element | Bytes |
|---:|---|---|---:|
| 0 | languages: the language's code, then zeros; one | 12 bytes | 12 |
| 1 | files: the hash of each file's bytes | u64 | 8 |
| 2 | texts: file, node, forms (range) | record | 16 |
| 3 | string bytes | u8 | 1 |
| 4 | string ends: one past each string's last byte | u32 | 4 |

- **Files.** Wyhash, seed 0, over the file's bytes. The path of file 3 is string 3.
- **Texts.** The place of the file, the node of the field's value, and its forms: one string for a
  `kreate: text` or a `kreate: template`, and as many as the language has for a `kreate: plural`, in
  CLDR's order. They are sorted by file, then node, and their forms follow the paths in that
  order and use the strings up.

## Loading untrusted packs

Mods come from anywhere, so `load` trusts nothing. Bytes that aren't a pack are a named fault
(`data_pack.Fault`), never a crash. It checks, in order:

1. the header, the section table and the padding; `NotADataPack` for another magic;
2. the counts (`InvalidCount`): one language, at least one file and no more than a story has, and
   a path for each;
3. the language (`InvalidLanguage`), one that kreate has the rules of;
4. the strings (`InvalidStrings`): none empty, none longer than a text value (spec §13.1), all of
   it UTF-8;
5. the texts (`InvalidDataText`): in order, of a file that is there, with one form or as many as
   the language has.

`translate_data` then checks each pack with the file: its path and the hash
(`PackOfAnotherFile`), and that each of its texts is a text or a plural there, with as many
forms (`InvalidDataText`). When one of them fails, the file keeps the packs it had. What a text
template's text holds, a render checks: a wrong one prints the text of the mod's file.

Tests set the records to wrong values, change every byte of a pack, and fuzz it
(`data_pack_test.zig`).
