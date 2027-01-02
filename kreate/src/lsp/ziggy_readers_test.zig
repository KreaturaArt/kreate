//! `kreate_data`, kreate's own reader of Ziggy, beside Ziggy's module: what the one reads, the
//! other does, but for the limits that spec §3.6 names.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const kreate_data = @import("kreate_data");
const ziggy_files = @import("ziggy_files.zig");
const files_test = @import("ziggy_files_test.zig");

const document_module = kreate_data.document;
const schema_module = kreate_data.schema;

const documents = [_][]const u8{
    "",
    "// none yet\n",
    "1_000",
    "-1.5e10",
    "[0x1F, 0b1_0, 0o17, 0, -0, 0.5, 1_0.2_5E-3, nan, -inf, true, null, .a, .b(1)]",
    "\\\\ one\n    \\\\ two \\n\n",
    "\"a\\n\\x41\\u00e9\\/\"",
    "{\n    \"moth\": .{\n        .title = \"Moth\", // a\n        .cost = null,\n" ++
        "        .kind = .curse(1),\n    },\n}\n",
    ".a = [1, 2],\r\n// b\r\n.b = { \"x y\": .{}, \"z\": {} },\r\n.c = .d(.{ .e = [] }),\r\n",
};

const schemas = [_][]const u8{
    "$ = ?int",
    "/// The cards.\n$ = {:}Card\n\n/// One.\nstruct Card {\n    /// Printed.\n" ++
        "    title: bytes,\n    cost: ?int = null,\n    kind: Kind = .plain,\n\n" ++
        "    /// What it is.\n    union Kind {\n        plain,\n        /// How bad.\n" ++
        "        curse: int,\n    }\n}\n",
    "$ = A\r\nstruct A {\r\n    a: []?B,\r\n    b: ?{:}[]any,\r\n    c: any = 1.5\r\n}\r\n" ++
        "union B { a: P, b, struct P { q: ?A } }\r\n",
};

const Verdict = struct { takes: bool, message: []const u8 };

/// What Ziggy says. A field or a key written twice, `kreate_data` finds when it checks the
/// document, not when it reads it.
fn ask_ziggy(findings: []const ziggy_files.Finding) Verdict {
    for (findings) |finding| {
        if (std.mem.eql(u8, finding.message, "duplicate field")) continue;
        return .{ .takes = false, .message = finding.message };
    }
    return .{ .takes = true, .message = "" };
}

fn read_document(text: []const u8, diagnostic: *kreate_data.Diagnostic) Verdict {
    assert(text.len <= files_test.text_bytes_max);
    // Each node takes a byte of the text at least, and an empty one has one.
    var nodes: [files_test.text_bytes_max + 1]document_module.Node = undefined;
    if (document_module.parse(text, &nodes, "a.ziggy", diagnostic)) |_| {
        return .{ .takes = true, .message = "" };
    } else |err| {
        assert(err == error.DocumentInvalid);
        return .{ .takes = false, .message = diagnostic.message() };
    }
}

fn read_schema(text: []const u8, diagnostic: *kreate_data.Diagnostic) Verdict {
    assert(text.len <= files_test.text_bytes_max);
    var declarations: [256]schema_module.Declaration = undefined;
    var members: [1024]schema_module.Member = undefined;
    var types: [1024]schema_module.Type = undefined;
    var default_nodes: [256]document_module.Node = undefined;
    const buffers: schema_module.Buffers = .{
        .declarations = &declarations,
        .members = &members,
        .types = &types,
        .default_nodes = &default_nodes,
    };
    if (schema_module.parse(text, buffers, "a.ziggy-schema", true, diagnostic)) |_| {
        return .{ .takes = true, .message = "" };
    } else |err| {
        assert(err == error.SchemaInvalid);
        return .{ .takes = false, .message = diagnostic.message() };
    }
}

/// What `kreate_data` refuses in a schema that Ziggy takes (spec §3.6.1, §3.6.3, §3.6.4).
const limits_of_kreate = [_][]const u8{
    "kreate takes no ",
    "kreate: ",
    "marker",
};

fn is_limit(message: []const u8) bool {
    for (limits_of_kreate) |limit| {
        if (std.mem.find(u8, message, limit) != null) return true;
    }
    return false;
}

const Kind = enum { document, schema };

/// Whether both take the text.
fn compare(arena: std.mem.Allocator, kind: Kind, text: []const u8) !bool {
    var diagnostic: kreate_data.Diagnostic = .{};
    const ours = switch (kind) {
        .document => read_document(text, &diagnostic),
        .schema => read_schema(text, &diagnostic),
    };
    const theirs = ask_ziggy(switch (kind) {
        .document => try ziggy_files.check_document(arena, text, null),
        .schema => try ziggy_files.check_schema(arena, text),
    });
    if (ours.takes == theirs.takes) return ours.takes;
    if (theirs.takes and kind == .schema and is_limit(ours.message)) return false;
    std.debug.print("{t}: \"{f}\"\n  kreate: {s}\n  Ziggy: {s}\n", .{
        kind,
        std.zig.fmtString(text),
        if (ours.takes) "takes it" else ours.message,
        if (theirs.takes) "takes it" else theirs.message,
    });
    return error.TestReadersDisagree;
}

var memory: [16 * 1024 * 1024]u8 = undefined;

test "kreate_data reads what Ziggy reads" {
    var fixed: std.heap.FixedBufferAllocator = .init(&memory);
    for (documents) |text| {
        fixed.reset();
        try testing.expect(try compare(fixed.allocator(), .document, text));
    }
    for (schemas) |text| {
        fixed.reset();
        try testing.expect(try compare(fixed.allocator(), .schema, text));
    }
}

test "kreate_data and Ziggy agree on mangled files" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();
    const rounds_max = 10_000;
    for ([_]Kind{ .document, .schema }) |kind| {
        const texts: []const []const u8 = switch (kind) {
            .document => &documents,
            .schema => &schemas,
        };
        var taken_count: u32 = 0;
        for (0..rounds_max) |_| {
            var fixed: std.heap.FixedBufferAllocator = .init(&memory);
            var buffer: [files_test.text_bytes_max]u8 = undefined;
            const text = texts[random.uintLessThan(usize, texts.len)];
            const mangled = files_test.mangled(random, text, &buffer);
            if (try compare(fixed.allocator(), kind, mangled)) taken_count += 1;
        }
        // Enough of them still read, and enough don't.
        try testing.expect(taken_count > rounds_max / 10 and taken_count < rounds_max / 10 * 9);
    }
}

const graph_types_max = 6;
const graph_members_max = 4;

/// A schema of random structs and unions whose fields name one another, half of them directly:
/// many have a type without an end, or a union without a case.
fn write_type_graph(random: std.Random, writer: *std.Io.Writer) !void {
    const count = random.intRangeAtMost(u32, 1, graph_types_max);
    assert(count <= graph_types_max);
    try writer.writeAll("$ = T0\n");
    for (0..count) |index| {
        const is_union = random.boolean();
        try writer.print("{s} T{d} {{", .{ if (is_union) "union" else "struct", index });
        // One in eight is empty.
        const is_empty = random.uintLessThan(u32, 8) == 0;
        const members = if (is_empty) 0 else random.intRangeAtMost(u32, 1, graph_members_max);
        for (0..members) |member| {
            const target = random.uintLessThan(u32, count);
            switch (random.uintLessThan(u32, 8)) {
                0 => try writer.print(" m{d}: int,", .{member}),
                1 => try writer.print(" m{d}: ?T{d},", .{ member, target }),
                2 => try writer.print(" m{d}: []T{d},", .{ member, target }),
                3 => if (is_union) {
                    try writer.print(" m{d},", .{member});
                } else {
                    try writer.print(" m{d}: {{:}}T{d},", .{ member, target });
                },
                else => try writer.print(" m{d}: T{d},", .{ member, target }),
            }
        }
        try writer.writeAll(" }\n");
    }
}

test "kreate_data and Ziggy agree on which types have an end" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const rounds_max = 10_000;
    var taken_count: u32 = 0;
    for (0..rounds_max) |_| {
        var fixed: std.heap.FixedBufferAllocator = .init(&memory);
        var buffer: [files_test.text_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        try write_type_graph(prng.random(), &writer);
        if (try compare(fixed.allocator(), .schema, writer.buffered())) taken_count += 1;
    }
    try testing.expect(taken_count > rounds_max / 10 and taken_count < rounds_max / 10 * 9);
}
