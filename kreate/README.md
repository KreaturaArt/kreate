# kreate

The kreate package: the compiler, the runtime and `kreate_data`, kreate's Ziggy reader, for
the language of [design/spec.md](../design/spec.md). It is pure Zig: it is fed byte slices and
does no I/O, and nothing allocates after startup ([TIGER_STYLE.md](../TIGER_STYLE.md)).

| Module | What it is | Spec |
|---|---|---|
| `kreate_data` | decodes one Ziggy document into a type the caller declares, checked against its schema | §3.6, §11.3.4 |
| `compiler` | imports a story's files and links them | §13.2 |
| `kreate` | a story a Zig core plays, linked at run time (`kreate.link`) or embedded (`kreate.addStory` in its build.zig), with typed bindings | §11.3, §11.4.2 |
| `runtime` | plays a linked story | §8, §11 |

`src/core` holds what they share: the limits of §13.1 and a bounded stack.

```sh
mise //kreate:ci        # zig build ci: fmt, lint, build, every test in Debug and ReleaseSafe, package
zig build test          # from kreate/
zig build test-safe     # the tests in ReleaseSafe, where undefined memory isn't 0xaa
zig build lint          # TigerStyle checks (tools/lint.zig, adapted from inkz)
zig build package       # fetch, build and fork the repository as a game does (test/package)
```

A game depends on the repository, not on this folder: the [build.zig](../build.zig) at its root
gives the modules `kreate` and `kreate_data` and `addStory`
([how](../README.md#kreate-in-a-zig-game)).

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
    }, &output, &diagnostic);
}
```

On an error, `diagnostic` holds the file, line, column and message. The rules:

- **The schema is checked as stock Ziggy 0.3.0 checks it,** and kreate's markers are checked
  too (§3.6.3).
- **The document is checked against the schema,** then against kreate's value rules (§3.6.4):
  an `int` is a 32-bit whole number, `bytes` at most 1024 bytes, `kreate: text N` at most N code
  points.
- **The Zig type agrees with the schema.**
  - Every Zig field is a schema field of a matching type, and the type may leave schema fields
    out.
  - A field with a default may stand for a `?T` field.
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
