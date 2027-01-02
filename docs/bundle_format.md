# The bundle

A bundle (spec §11.4.8) is one file that holds a story as a host plays it: the linked story
([linked_format.md](linked_format.md)), its language packs ([pack_format.md](pack_format.md))
and the tool files that a host reads, with nothing of the story's source. `kreate build` writes
it as `NAME.kreate.bin` beside the story's folder or script, `kreate.addStory` embeds it, and the
Godot plugin exports it. A mod's bundle, `MOD.kreate.bin`, holds the mod's data packs
([data_pack_format.md](data_pack_format.md)) the same way.

The bundle is a container. Its entries are the images kreate already has, each with its own
version, checks and fuzz targets. The bundle adds a header, a table of the entries and an
optional deflate of each.

```text
bundle.fits_limits(&parts)                            // whether write may write them
bundle.write(&parts, options, writer)                 // deterministic
bundle.image_bytes(&parts, options)                   // the size write produces
kreate.Bundle.memory_bytes(bytes, diagnostic) !u64    // to size the memory before a load
kreate.Bundle.load(bytes, memory, diagnostic) !Bundle // everything checked
kreate.Bundle.load_trusted(bytes, memory) !Bundle     // header, table and layout checked
bundle.linked                                          // *const Linked
bundle.pack(language) ?*const Pack                     // null for the source language, and
                                                       // for one the story doesn't have
bundle.files                                           // []const kreate.File: the tool files
kreate.ModBundle.load(bytes, memory) !ModBundle       // a mod's
mod.packs                                              // the data packs, for translate_data
```

Until `--compress` comes (M12.2), `write` and `image_bytes` take no options, and a load refuses a
deflated entry (`InvalidEntry`). A mod's bundle has its table already, and its load comes with
M12.4.

The same story and options always give the same bytes. Writing a loaded bundle with the same
options gives its bytes back.

## What it holds

A story's bundle has, in this order:

1. the linked image, once;
2. a language pack for each language of the manifest but the source, in the manifest's order
   (spec §3.7.1). A story in one language has none;
3. the tool files a host reads at run time, as the story has them, sorted by path:
   `cast.ziggy` and `cast.ziggy-schema` if the story has a cast. The manifest's start area and
   languages, and the tag schema, are in the linked image already. The snippets and the lock file
   are for editors and tools, and stay out.

A mod's bundle has a data pack for each language that has one, in the manifest's order, and
nothing else. A mod that changes no text has no bundle.

Nothing of the engine's goes in: portraits, voice takes and scenes are the game's files, named by
the cast and the printed lines (spec §10.6, §12.2.5).

## Format, version 1

All integers are little-endian. A big-endian host gets `UnsupportedEndianness`.

**Header** (40 bytes):

| Offset | Field | Value |
|---:|---|---|
| 0 | magic | the 8 bytes `KREATEBN` |
| 8 | format version | 1 |
| 12 | endianness word | `0x01020304` |
| 16 | kind | story 0, mod 1 |
| 20 | entries count | at most `entries_max` |
| 24 | bundle bytes | u64: the file's whole size |
| 32 | hash | u64: Wyhash, seed 0, over every byte after the header |

**Entries**, right after the header, 40 bytes each, u32 fields with no padding:

| Offset | Field | Value |
|---:|---|---|
| 0 | kind | linked image 0, language pack 1, tool file 2, data pack 3 |
| 4 | coding | stored 0, deflate 1 |
| 8 | language | the code's bytes, then zeros (12 bytes, as the linked image's languages); zeros for none |
| 20 | name start | a tool file's path: its first byte in the names |
| 24 | name count | its length; 0 for every other kind |
| 28 | offset | the entry's first byte, from the start of the file |
| 32 | stored bytes | its length in the file |
| 36 | bytes | its length once unpacked; the stored bytes for a stored entry |

**Names**: the tool files' paths, one after another, then zeros to a multiple of 8 bytes.

**Payload**: each entry's stored bytes in the table's order, each padded with zeros to a multiple
of 8 bytes. The file ends exactly after the last entry's padding.

A **deflated** entry is raw deflate (`std.compress.flate`, container `raw`), level 6. `kreate build
--compress` deflates every entry, and without it every entry is stored. An entry that deflate
doesn't make smaller is stored anyway, so a bundle with `--compress` is never larger.

**Limits.** `entries_max` is 1 + (`languages_max` − 1) + 2 (spec §13.1): 66. That is the linked
image, a pack for each language but the source, and the cast's two files. An entry unpacks to at most
64 MiB, and a bundle is at most 256 MiB.

## Loading untrusted bundles

`load` never trusts its input. Bytes that aren't a bundle are a named fault (`bundle.Fault`),
never a crash. It checks, in order:

1. the header: `NotABundle`, `UnsupportedEndianness`, `UnsupportedFormatVersion`; a story's
   bundle given as a mod's, or the other way round, `WrongBundleKind`; the bundle bytes equal to
   the input's length, `BundleTruncated`; the hash, `BundleDamaged`;
2. the table (`InvalidEntry`): each kind and coding known and allowed in a bundle of this kind;
   the order above, with one linked image, no language twice and each known to kreate; names only
   on tool files, inside the names, and in sorted order; the entries covering the payload in
   order, with zero padding (`InvalidPadding`); each within the limits;
3. only then is the memory sized: each deflated entry's unpacked bytes, plus each image's own
   load memory;
4. each deflated entry, unpacked into exactly its bytes: fewer, more, or bytes that aren't deflate
   are `InvalidDeflate`;
5. each entry, by the load of its kind: the linked image's (`linked_image.load`), then each pack's
   with the linked story (`pack_image.load`, which checks that the pack is this story's), then the
   tool files: the cast and its schema, both or neither, parsed again and the cast checked against
   its schema, as the link does (`InvalidToolFile`). The packs are those of the linked story's
   languages but the first, in order, and each is in the language that its entry says
   (`InvalidEntry`). A mod's data packs load as
   `kreate.load_data_pack` loads them, one language each.

A fault of an entry keeps the image's own name, and the diagnostic has the entry's place in the
table: `error.InvalidStrings`, `diagnostic.entry` 2. It is null for a fault of the bundle as a
whole. A host that doesn't tell the two apart gives null for the diagnostic.

`load_trusted` is for the bundle this build embeds. It checks the header, the table and the
layout as `load` does, and each entry with its own `load_trusted`. Safe builds still check it all.

Tests set each field of the header and of every entry, in turn, to wrong values, deflate bytes
that aren't an entry, and expect the named fault (`bundle_test.zig`). A fuzz target loads any
bytes and the test story's bundle with a few bytes set, inserted or deleted, stored and deflated.
A bundle that loads must write its bytes back.

## Memory

`memory_bytes(bytes)` is exact: the unpacked bytes of each deflated entry, the deflate window
while one unpacks (`flate.max_window_len`), each image's own load memory, which its
`load_memory_bytes` gives, and what reads the tool files again. A pack's is counted from the
counts of the linked image (`linked_image.PackedCounts`), before the story is loaded. A stored entry is read in place, so a host keeps the bundle's bytes for
as long as the story plays. A load allocates nothing else.

## Changing the format

Change the format only together with `format_version`, and say what changed in its doc comment.
A reader accepts only its own version. A bundle is built again from the story, never converted.
