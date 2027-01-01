# kreate

The kreate package: the compiler, the runtime and `kreate_data`, kreate's Ziggy reader, for
the language of [design/spec.md](../design/spec.md). It is pure Zig: it is fed byte slices and
does no I/O, and nothing allocates after startup ([TIGER_STYLE.md](../TIGER_STYLE.md)). Only
`kreate.Watcher`, for dev builds, reads files, allocates and runs a thread: it takes the system's
file events from [nightwatch](https://github.com/neurocyte/nightwatch), kreate's one dependency
that a game fetches, which a release build compiles none of. The `kreate` command reads XLIFF
with [xmlread](https://codeberg.org/kudu/xmlread), speaks to editors with
[lsp-kit](https://github.com/zigtools/lsp-kit) and formats and checks Ziggy files for them with
[Ziggy](https://github.com/kristoff-it/ziggy)'s own module, from KreaturaArt's
[fork](https://github.com/KreaturaArt/ziggy), which only kreate's own build fetches.

| Module | What it is | Spec |
|---|---|---|
| `kreate_data` | decodes one Ziggy document into a type the caller declares, checked against its schema | §3.6, §11.3.4 |
| `compiler` | imports a story's files and links them | §13.2 |
| `kreate` | a story a Zig core plays, linked at run time (`kreate.link`) or embedded (`kreate.addStory` in its build.zig), with typed bindings | §11.3, §11.4.2 |
| `runtime` | plays a linked story | §8, §11 |

The `kreate` command (`src/cli`, spec §11.4.1) checks, builds, tests and plays a story, and writes
its catalogs. `kreate check` reports a story's errors; `kreate fmt` writes kreate files in their one
layout (spec §2.7), as `zig fmt` does, and `kreate fmt --check` names those it would change.

`kreate lsp` (`src/lsp`, spec §11.5) serves an editor; [editors/](../editors/README.md) has the
setups. It reports what `kreate check` does, of every file of the stories whose files are open,
and offers the fix where the linker knows one. It goes to where a name is declared, finds and
renames every place that names it, in scripts, data and schemas, and says on hover what the link
knows of it. It lists what a file and the open stories declare, formats scripts, and completes the
keywords, names and paths that may stand at the cursor, and what kreate's markers say in Ziggy
files. It does what `ziggy lsp` does as well, for any Ziggy file: Ziggy's own module finds the
errors and formats, and fields, cases and values are completed by the schema. Its tests play an
editor's transcripts, `test/lsp/*.lsptest` (`src/lsp/transcript.zig`).

`src/core` holds what they share: the limits of §13.1 and a bounded stack.

```sh
mise //kreate:ci        # zig build ci: fmt, kreate fmt, lint, build, every test in Debug and ReleaseSafe, package
zig build test          # from kreate/
zig build test-safe     # the tests in ReleaseSafe, where undefined memory isn't 0xaa
zig build lint          # TigerStyle checks (tools/lint.zig, adapted from inkz)
zig build languages -- DIR # the languages' data anew from CLDR's packages (tools/languages.zig)
zig build -Dxliff=false # a `kreate` that reads no XLIFF, as a game's build makes it
zig build -Dlsp=false   # a `kreate` without the language server, likewise
zig build wasm          # the language server for WASI, zig-out/bin/kreate.wasm (src/lsp_wasi.zig)
zig build wasm-test     # the editor's transcripts played to it in wasmtime, which mise brings
zig build package       # fetch, build and fork the repository as a game does (test/package)
```

A game depends on the repository, not on this folder: the [build.zig](../build.zig) at its root
gives the modules `kreate` and `kreate_data` and `addStory`
([how](../README.md#kreate-in-a-zig-game)).

## `kreate.Watcher`: hot reload in a dev build

The host polls a watcher on the story's folder and links the files it gives (spec §11.3.7):

```zig
var watcher: kreate.Watcher = try .init(allocator, io, std.Io.Dir.cwd(), "story", .{});
defer watcher.deinit();
// Link the first story from watcher.files(), then, once a frame:
if (try watcher.poll()) |change| {
    const linking = try kreate.link(change.files, link_memory, &needed);
    if (linking.linked) |linked| {
        // `story.reload` between two steps, with the block of memory not in use.
    } else try linking.write_diagnostics(writer); // the old story plays on
}
```

- **One change per save:** it is given once no file has changed for `quiet_ms`, 100 by default,
  so a save of several files comes as one and a half-written file isn't read.
- **When it looks:** a poll lists the story's files only after a file event (inotify, kqueue or
  `ReadDirectoryChangesW`, through nightwatch), while a change settles, and every `rescan_ms`
  (1000 by default) in case an event was lost. Where the system can't watch the folder, and
  with `.events = false`, every poll lists them. A swap file, `tests/` and `l10n/` but its lock
  file wake nothing.
- **What holds how long:** the files' bytes, and so a failed link's diagnostics, until the next
  change; their paths, which a linked story keeps, until `deinit`.
- **Errors:** an error that lasts, such as a folder that is gone, is returned once. The watcher
  goes on, and gives what changed when the files can be read again.
- **A refused reload:** while a use waits, `reload` returns `UseWaiting`. The host keeps the
  linked story and tries again after the step that follows `resume`.

## `kreate_data`: a core's own types

A Zig core declares its own types and decodes a document into them with kreate's reader, so
the core and the story never read the same bytes differently (spec §11.3.4):

```zig
const kreate_data = @import("kreate_data");

const Op = union(enum) { damage: u16, block: u16 };
const Card = struct {
    id: []const u8,
    cost: u8, // the schema's `int`, checked by range
    ops: []const Op,
    exhaust: bool = false, // stands for the schema's `?bool`
    // the schema's other fields (a `kreate: text` name, say) may be left out
};
const CardsFile = struct { cards: []const Card };

// Reserved once, at startup: the scratch is reused by every decode, the output holds the
// decoded slices and strings for as long as the core keeps them.
var nodes: [65536]kreate_data.document.Node = undefined;
var declarations: [256]kreate_data.schema.Declaration = undefined;
var members: [1024]kreate_data.schema.Member = undefined;
var types: [2048]kreate_data.schema.Type = undefined;
var default_nodes: [1024]kreate_data.document.Node = undefined; // the fields' defaults
var output: [1 << 20]u8 = undefined;

fn load_cards(document: []const u8, schema: []const u8) !CardsFile {
    var diagnostic: kreate_data.Diagnostic = .{};
    return kreate_data.decode(CardsFile, .{
        .document_path = "cards.ziggy",
        .document = document,
        .schema_path = "cards.ziggy-schema",
        .schema = schema,
    }, .{
        .nodes = &nodes,
        .declarations = &declarations,
        .members = &members,
        .types = &types,
        .default_nodes = &default_nodes,
    }, &output, &diagnostic);
}
```

On an error, `diagnostic` holds the file, line, column and message. The rules:

- **The schema is checked as Ziggy checks it,** the fork that kreate pins (v0.3.0 with `?any`,
  field defaults and doc comments on every top-level declaration, spec decision 85), and
  kreate's markers are checked too (§3.6.3). A default is null, a bool, a number, an item or
  a union's case, never a string, list, struct or map (decision 88).
- **The document is checked against the schema,** then against kreate's value rules (§3.6.4):
  an `int` is a 32-bit whole number, `bytes` at most 1024 bytes, `kreate: text N` at most N code
  points.
- **The Zig type agrees with the schema.**
  - Every Zig field is a schema field of a matching type, and the type may leave schema fields
    out.
  - A field with a default may stand for a `?T` field.
  - A field the document leaves out takes the schema's default (`cost_gold: int = 0`). A Zig
    field may give no default of its own, or the same one; for a union's case with a value it
    gives none.
  - Any integer type may stand for `int`.
  - Every case of a schema union is a tag of the Zig enum, or a field of the Zig
    `union(enum)`.
  - A disagreement is an error that names both the Zig field and the schema's place.
- **A map (`{:}T`)** decodes into `std.EnumArray(E, V)` when its keys are exactly E's tags, or
  into `[]const kreate_data.Entry(V)`, which keeps the written order.
- **An item** (`kreate: item NAME`) decodes into a Zig enum, or into its name as `[]const u8`.

Nothing recurses: the parsers keep explicit stacks at most 32 deep, and the decoder walks a
compile-time table of the reachable types. Fuzz targets (`src/data/fuzz_test.zig`) run on
their corpus with `zig build test`, and fuzz with `zig build test --fuzz`.
