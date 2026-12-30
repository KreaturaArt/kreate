//! kreate_data's fuzz targets: any bytes, as a document, a schema, or a document decoded into
//! a fixed Zig type, either read or return an error; nothing crashes. `zig build test` runs
//! each once on its corpus; `zig build test --fuzz` fuzzes them.

const std = @import("std");
const assert = std.debug.assert;
const document_module = @import("document.zig");
const schema_module = @import("schema.zig");
const decode_module = @import("decode.zig");
const Entry = @import("type_table.zig").Entry;
const Diagnostic = @import("diagnostic.zig").Diagnostic;

const input_bytes_max = 4096;

const document_corpus = [_][]const u8{
    ".cards = [.{ .id = \"strike\", .cost = 1, .ops = [.damage(6)], .upgraded = null }]",
    "{ \"moth\": .{ .name = \"Wick\", .power = 1, .grows_into = .adder, .eats = [.moth] } }",
    ".{ .a = \\\\one\n \\\\two\n, .b = [1, 2.5, -inf, 0x1F, true, null], .c = .{} }",
};

const schema_corpus = [_][]const u8{
    "$ = CardsFile\nstruct CardsFile { cards: []Card }\n" ++
        "struct Card { id: bytes, cost: int, ops: []Op, upgraded: ?Card }\n" ++
        "union Op { damage: int, block: int }",
    "/// kreate: enum CardKind\n$ = {:}Card\nstruct Card {\n    /// kreate: text 16\n" ++
        "    name: bytes,\n    power: int,\n" ++
        "    /// kreate: item CardKind\n    grows_into: any,\n" ++
        "    /// kreate: item CardKind\n    eats: ?[]any,\n}",
    "$ = Card\nstruct Card {\n    /// kreate: template Slots 80\n    rules: bytes,\n" ++
        "    struct Slots {\n        damage: int,\n" ++
        "        /// kreate: item CardKind\n        summons: any,\n    }\n}",
};

/// Copies the fuzzer's bytes into `buffer`.
fn fuzz_input(smith: *std.testing.Smith, buffer: *[input_bytes_max]u8) []const u8 {
    const length = smith.slice(buffer);
    assert(length <= input_bytes_max);
    return buffer[0..length];
}

const Scratch = struct {
    nodes: [2048]document_module.Node = undefined,
    declarations: [64]schema_module.Declaration = undefined,
    members: [256]schema_module.Member = undefined,
    types: [512]schema_module.Type = undefined,
    output: [16 * 1024]u8 = undefined,

    fn get(scratch: *Scratch) decode_module.Scratch {
        return .{
            .nodes = &scratch.nodes,
            .declarations = &scratch.declarations,
            .members = &scratch.members,
            .types = &scratch.types,
        };
    }
};

fn parse_any_document(_: void, smith: *std.testing.Smith) anyerror!void {
    var buffer: [input_bytes_max]u8 = undefined;
    const source = fuzz_input(smith, &buffer);
    var nodes: [2048]document_module.Node = undefined;
    var diagnostic: Diagnostic = .{};
    const document = document_module.parse(source, &nodes, "fuzz.ziggy", &diagnostic) catch return;
    assert(document.nodes.len > 0 and document.nodes.len <= nodes.len);
}

fn parse_any_schema(_: void, smith: *std.testing.Smith) anyerror!void {
    var buffer: [input_bytes_max]u8 = undefined;
    const source = fuzz_input(smith, &buffer);
    var scratch: Scratch = .{};
    var diagnostic: Diagnostic = .{};
    const schema = schema_module.parse(source, .{
        .declarations = &scratch.declarations,
        .members = &scratch.members,
        .types = &scratch.types,
    }, "fuzz.ziggy-schema", true, &diagnostic) catch return;
    assert(schema.root_type < schema.types.len);
}

const CardKind = enum { moth, adder };
const Keyed = struct { name: []const u8, grows_into: CardKind, eats: ?[]const CardKind };

/// Any document against both corpus schemas, decoded into a fixed type each.
fn decode_any_document(_: void, smith: *std.testing.Smith) anyerror!void {
    var buffer: [input_bytes_max]u8 = undefined;
    const source = fuzz_input(smith, &buffer);
    var scratch: Scratch = .{};
    var diagnostic: Diagnostic = .{};
    const Ordered = []const Entry(struct { power: i8 });
    const ordered = decode_module.decode(Ordered, .{
        .document_path = "fuzz.ziggy",
        .document = source,
        .schema_path = "fuzz.ziggy-schema",
        .schema = schema_corpus[1],
    }, scratch.get(), &scratch.output, &diagnostic);
    if (ordered) |entries| assert(entries.len <= scratch.nodes.len) else |_| {}
    const keyed = decode_module.decode(std.EnumArray(CardKind, Keyed), .{
        .document_path = "fuzz.ziggy",
        .document = source,
        .schema_path = "fuzz.ziggy-schema",
        .schema = schema_corpus[1],
    }, scratch.get(), &scratch.output, &diagnostic);
    if (keyed) |by_kind| assert(by_kind.get(.moth).name.len <= input_bytes_max) else |_| {}
    const Placed = []const Entry(struct { grows_into: enum(u16) { _ } });
    const placed = decode_module.decode(Placed, .{
        .document_path = "fuzz.ziggy",
        .document = source,
        .schema_path = "fuzz.ziggy-schema",
        .schema = schema_corpus[1],
    }, scratch.get(), &scratch.output, &diagnostic);
    if (placed) |entries| {
        for (entries) |entry| assert(@backingInt(entry.value.grows_into) < entries.len);
    } else |_| {}
}

test "fuzz: any document parses or fails" {
    try std.testing.fuzz({}, parse_any_document, .{ .corpus = &document_corpus });
}

test "fuzz: any schema parses or fails" {
    try std.testing.fuzz({}, parse_any_schema, .{ .corpus = &schema_corpus });
}

test "fuzz: any document decodes or fails" {
    try std.testing.fuzz({}, decode_any_document, .{ .corpus = &document_corpus });
}
