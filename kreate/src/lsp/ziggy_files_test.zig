//! Ziggy's module as the server uses it: what it finds in files, how it lays them out, and
//! that no file, however broken, ends the server.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const Language = @import("documents.zig").Language;
const ziggy_files = @import("ziggy_files.zig");

const Finding = ziggy_files.Finding;

const cards_schema =
    \\$ = {:}Card
    \\
    \\struct Card {
    \\    /// Printed at the top.
    \\    title: bytes,
    \\    cost: ?int,
    \\    kind: Kind,
    \\}
    \\
    \\union Kind {
    \\    plain,
    \\    curse: int,
    \\}
    \\
;

const Case = struct {
    language: Language = .document,
    text: []const u8,
    schema: ?[]const u8 = cards_schema,
    /// Each is what stands there, a `~` if it is no error, and the message.
    findings: []const u8,
};

const cases = [_]Case{
    .{ .text = "{ \"moth\": .{ .title = \"M\", .kind = .plain } }", .findings = "" },
    .{
        .text = "{ \"moth\": .{ .title = 1, .kind = .cursed } }",
        .findings = "1: schema: expected bytes found int\n.cursed: schema: unknown union case\n",
    },
    .{
        .text = "{ \"moth\": .{ .title = \"M\" } }",
        .findings = "}: schema: missing field 'kind'\n",
    },
    // A union's value where its type is no union, which is no struct either.
    .{
        .text = "{ \"moth\": .{ .title = .curse(.a(1)), .cost = .{}, .kind = .plain }, \"b\": 1 }",
        .findings = ".curse(.a(1)): schema: expected bytes found union\n" ++
            ".{}: schema: expected ?int found struct\n1: schema: expected Card found int\n",
    },
    .{
        .text = "{ \"a\": .{ .title = .{ .a = 1 }, .cost = 1.5, .kind = .plain(1), .none = 2 } }",
        .findings = ".{ .a = 1 }: schema: expected bytes found struct\n" ++
            "1.5: schema: expected ?int found float\n" ++
            ".plain(1): schema: union case with unexpected value\n" ++
            ".none = 2: schema: unknown field\n",
    },
    .{
        .text = "{ \"a\": .{ .kind = .curse, .title = \"M\", .title = \"N\" }, \"a\": null }",
        .findings = ".curse: schema: missing union value of type int\n" ++
            ".title: duplicate field\n\"a\": duplicate field\n" ++
            "null: schema: expected Card found null\n",
    },
    .{
        .text = "{ \"a\": .{ .kind = .curse(\"x\") } }",
        .findings = "\"x\": schema: expected int found bytes\n}: schema: missing field 'title'\n",
    },
    // An empty document.
    .{ .text = "", .findings = ": schema: expected {:} found (empty document)\n" },
    .{
        .text = "// a",
        .schema = "$ = A struct A { a: int, b: ?int, c: []A, d: B struct B { e: ?int } }",
        .findings = ": schema: missing field 'a'\n: schema: missing field 'd'\n",
    },
    .{ .text = ".a = 1", .schema = "$ = any", .findings = "" },
    // A field with a default may be left out; one that doesn't fit its type is the schema's.
    .{ .text = "", .schema = "$ = A struct A { a: int = 0, b: ?int = 5 }", .findings = "" },
    .{
        .text = ".a = null",
        .schema = "$ = A struct A { a: int = 0 }",
        .findings = "null: schema: expected int found null\n",
    },
    .{
        .language = .schema,
        .text = "$ = A struct A { a: int = \"x\" }",
        .findings = "\"x\": schema: expected int found bytes\n",
    },
    // Of what doesn't read, nothing is said of its schema.
    .{ .text = "{ \"moth\": .{ .a = } }", .findings = "=: missing following value\n" },
    .{
        .text = "{ \"moth\": .{ \"title\": 1 } }",
        .findings = "~\"title\": wrong field style: use fmt to correct automatically\n",
    },
    // Schemas with errors of their own, and none.
    .{ .text = "{ \"moth\": 1 }", .schema = "$ = {:}Card\n", .findings = "" },
    .{ .text = "{ \"moth\": 1 }", .schema = "/// a\n}\n/// b\n}", .findings = "" },
    .{ .text = "{ \"moth\": 1 }", .schema = null, .findings = "" },
    .{ .text = "{ \"a\": 1, \"a\": 2 }", .schema = null, .findings = "\"a\": duplicate field\n" },
    // Lines may end in `\r\n`.
    .{ .text = ".a = 1,\r\n// b\r\n.c = 2,\r\n", .schema = null, .findings = "" },
    .{ .text = ".a\r= 1", .schema = null, .findings = "\r: invalid control byte\n" },
    .{ .text = ".a\x00= 1", .schema = null, .findings = "\x00: invalid control byte\n" },
    .{ .text = "", .schema = null, .findings = "" },
    .{ .language = .schema, .text = cards_schema, .findings = "" },
    .{ .language = .schema, .text = "$ = A\r\nstruct A { a: int }\r\n", .findings = "" },
    .{ .language = .schema, .text = "$ = Card", .findings = "Card: undeclared identifier\n" },
    .{
        .language = .schema,
        .text = "$ = A struct A { a: A }",
        .findings = "A: this struct is part of an infinite loop\n" ++
            "~a: this field leads to a type part of an infinite loop\n",
    },
    .{
        .language = .schema,
        .text = "struct A { /// a\n } /// b\n struct B {}",
        .findings = ": missing root type expression\n///: doc comments can only be placed " ++
            "above type declarations or struct/union fields\n",
    },
    .{ .language = .schema, .text = "$ = \x01int", .findings = "\x01: unexpected token\n" },
    .{
        .language = .schema,
        .text = "$ = int\n\x00 struct",
        .findings = "\x00: unexpected token\n: unexpected token\n",
    },
    .{
        .language = .schema,
        .text = "$ = A\n/// a\x00b\nstruct A { a: int }",
        .findings = "\x00: unexpected token\n",
    },
    .{ .language = .schema, .text = "", .findings = ": missing root type expression\n" },
};

test "Ziggy's module finds the errors of documents and schemas" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (cases) |case| {
        const findings = try check(arena, case.language, case.text, case.schema);
        var written: std.Io.Writer.Allocating = .init(arena);
        for (findings) |finding| {
            try written.writer.print("{s}{s}: {s}\n", .{
                if (finding.is_error) "" else "~",
                case.text[finding.span.start..finding.span.end],
                finding.message,
            });
        }
        try testing.expectEqualStrings(case.findings, written.written());
    }
}

test "a file is laid out as `ziggy fmt` does it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const layouts = [_]struct { Language, []const u8, ?[]const u8 }{
        .{ .document, ".{.a=1,.b=2}", ".{ .a = 1, .b = 2 }\n" },
        .{ .document, "// a\r\n.a=[1,\r\n2,],\r\n", "// a\n.a = [\n    1,\n    2,\n],\n" },
        // It mends the style of a field's name.
        .{ .document, ".{ \"a\": 1 }", ".{\n    .a = 1,\n}\n" },
        .{ .document, ".{ .a = }", null },
        .{ .document, ".a\r= 1", null },
        .{ .schema, "$={:}A\r\nstruct A{a:int,}\r\n", "$ = {:}A\n\nstruct A {\n    a: int,\n}\n" },
        .{ .schema, "$ = B struct A { a: int }", "$ = B\n\nstruct A {\n    a: int,\n}\n" },
        .{ .document, "// a", "// a\n" },
        .{ .schema, "$ = int", "$ = int\n" },
        .{ .schema, "$ = {", null },
        .{ .schema, "$ = int\n\x00 struct", null },
        .{ .schema, "$ = int /// a\n", null },
    };
    for (layouts) |layout| {
        const language, const text, const expected = layout;
        const formatted = try ziggy_files.format(arena, language, text) orelse {
            try testing.expectEqual(null, expected);
            continue;
        };
        try testing.expectEqualStrings(expected orelse "nothing", formatted);
    }
}

test "the samples and the templates have nothing wrong with them, and their layout" {
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var count: u32 = 0;
    for ([_][]const u8{ "../samples", "../design/schemas" }) |root| {
        var folder = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
        defer folder.close(io);
        var walker = try folder.walk(arena);
        defer walker.deinit();
        while (try walker.next(io)) |entry| {
            if (entry.kind != .file) continue;
            const language = Language.of("", entry.path) orelse continue;
            if (language == .script) continue;
            const limit: std.Io.Limit = .limited(1024 * 1024);
            const text = try folder.readFileAlloc(io, entry.path, arena, limit);
            const schema_path = try std.mem.concat(arena, u8, &.{ entry.path, "-schema" });
            const schema = folder.readFileAlloc(io, schema_path, arena, limit) catch null;
            const findings = try check(arena, language, text, schema);
            for (findings) |finding| {
                std.debug.print("{s}: {s}\n", .{ entry.path, finding.message });
            }
            try testing.expectEqual(0, findings.len);
            count += 1;
            const formatted = try ziggy_files.format(arena, language, text) orelse "nothing";
            try testing.expectEqualStrings(text, formatted);
        }
    }
    try testing.expect(count > 20);
}

fn check(
    arena: std.mem.Allocator,
    language: Language,
    text: []const u8,
    schema: ?[]const u8,
) ![]const Finding {
    return switch (language) {
        .document => ziggy_files.check_document(arena, text, schema),
        .schema => ziggy_files.check_schema(arena, text),
        .script => unreachable,
    };
}

/// Enough for any text of the tests below.
var memory: [16 * 1024 * 1024]u8 = undefined;

/// Does all the server does with two texts, which may be anything.
fn use(document: []const u8, schema: []const u8) !void {
    for ([_]?[]const u8{ null, schema }) |beside| {
        var fixed: std.heap.FixedBufferAllocator = .init(&memory);
        for (try ziggy_files.check_document(fixed.allocator(), document, beside)) |finding| {
            assert(finding.span.end <= document.len);
        }
    }
    var fixed: std.heap.FixedBufferAllocator = .init(&memory);
    for (try ziggy_files.check_schema(fixed.allocator(), schema)) |finding| {
        assert(finding.span.end <= schema.len);
    }
    for ([_]Language{ .document, .schema }, [_][]const u8{ document, schema }) |language, text| {
        fixed.reset();
        const formatted = try ziggy_files.format(fixed.allocator(), language, text);
        if (formatted) |bytes| assert(bytes.len <= memory.len);
    }
}

pub const text_bytes_max = 4096;

fn use_any(_: void, smith: *testing.Smith) anyerror!void {
    var document: [text_bytes_max]u8 = undefined;
    var schema: [text_bytes_max]u8 = undefined;
    const document_length = smith.slice(&document);
    const schema_length = smith.slice(&schema);
    try use(document[0..document_length], schema[0..schema_length]);
}

test "fuzz: any files are checked and laid out" {
    try testing.fuzz({}, use_any, .{ .corpus = &.{
        "{ \"moth\": .{ .title = \"M\", .kind = .curse(1) } }",
        cards_schema,
    } });
}

/// What a file is mangled with.
const pieces = [_][]const u8{
    // zig fmt: off
    "{", "}", ".{", "[", "]", "(", ")", ",", "=", ":", ".a", ".b(", "?", "[]", "{:}", "\"a\"",
    "\"\\n\"", "\"\\", "\\\\l", "\n", "\r", "//c", "1", "-1", "1e9", "null", "$", "$ = ", "any",
    "///d\n", "int", "A", "@", "ü", "struct ", "union A", "\x00", "\xff", "bytes",
    "/// kreate: x\n", "\t", "_", "..", "a: ", "true", "\r\n", "?A", "struct A{", "B", "0x",
    "\xc3", "\x01", "?any", " = 1", " = .a", " = [", "?[]", "---", "0", "0_1", "\x7f", "\\u00e9",
    "\\ud83d\\ude00", "\\ud800", "\\u{e9}", "\\x4", "e4_0", "1_", "-inf", "// ä\n",
    "struct B { b: int }",
    // zig fmt: on
};

pub fn mangled(random: std.Random, text: []const u8, buffer: *[text_bytes_max]u8) []const u8 {
    assert(text.len < text_bytes_max / 2);
    var length: usize = text.len;
    @memcpy(buffer[0..length], text);
    for (0..random.uintLessThan(u32, 6)) |_| {
        const piece = pieces[random.uintLessThan(usize, pieces.len)];
        const at = random.uintAtMost(usize, length);
        const cut = @min(length - at, random.uintLessThan(usize, 5));
        const rest = buffer[at + cut .. length];
        @memmove(buffer[at + piece.len ..][0..rest.len], rest);
        @memcpy(buffer[at..][0..piece.len], piece);
        length = length - cut + piece.len;
    }
    return buffer[0..length];
}

test "mangled files are checked and laid out" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();
    const document = "{\n    \"moth\": .{\n        .title = \"Moth\", // a\n" ++
        "        .cost = null,\n        .kind = .curse(1),\n    },\n}\n";
    for (0..2000) |_| {
        var buffers: [2][text_bytes_max]u8 = undefined;
        const mangled_document = mangled(random, document, &buffers[0]);
        const mangled_schema = mangled(random, cards_schema, &buffers[1]);
        errdefer std.debug.print("{s}\n---\n{s}\n", .{ mangled_document, mangled_schema });
        try use(mangled_document, mangled_schema);
    }
}

/// A schema with every kind of type, in one another.
const nested_schema =
    \\$ = {:}Card
    \\
    \\struct Card {
    \\    title: bytes,
    \\    cost: ?int,
    \\    kind: Kind,
    \\    tags: []bytes,
    \\    more: ?Card,
    \\    decks: ?{:}[]Card,
    \\    note: any,
    \\
    \\    union Kind {
    \\        plain,
    \\        curse: int,
    \\        both: Pair,
    \\        many: []Kind,
    \\        other: any,
    \\
    \\        struct Pair {
    \\            left: int,
    \\            right: ?Kind,
    \\        }
    \\    }
    \\}
    \\
;
/// Its names, and one that it doesn't have.
const field_names = [_][]const u8{
    "title", "cost", "kind", "tags", "more", "decks", "note", "left", "right", "none",
};
const case_names = [_][]const u8{ "plain", "curse", "both", "many", "other", "none" };
const parts_max = 24;

/// Writes a value that the schema may or may not want, of `parts_max` parts at most. What is
/// open is closed at the end.
fn write_value(random: std.Random, writer: *std.Io.Writer) !void {
    var closers: [parts_max]u8 = undefined;
    var depth: u32 = 0;
    for (0..parts_max) |_| {
        // What stands before the next value, in what is open.
        if (depth > 0) switch (closers[depth - 1]) {
            '}' => try writer.print(".{s} = ", .{pick(random, &field_names)}),
            // Told from a struct's end by the letter.
            'd' => try writer.print("\"{d}\": ", .{random.uintLessThan(u32, 3)}),
            else => {},
        };
        const opener: ?u8 = switch (random.uintLessThan(u32, 12)) {
            0, 1 => '}',
            2 => 'd',
            3 => ']',
            4, 5, 6 => ')',
            else => null,
        };
        if (opener) |closer| {
            switch (closer) {
                '}' => try writer.writeAll(".{ "),
                'd' => try writer.writeAll("{ "),
                ']' => try writer.writeAll("["),
                ')' => try writer.print(".{s}(", .{pick(random, &case_names)}),
                else => unreachable,
            }
            closers[depth] = closer;
            depth += 1;
            continue;
        }
        const plain = [_][]const u8{ "1", "1.5", "null", "\"b\"", "true", ".plain", ".curse" };
        try writer.writeAll(pick(random, &plain));
        // A case holds one value; the others may go on.
        while (depth > 0 and (closers[depth - 1] == ')' or random.boolean())) {
            depth -= 1;
            try writer.writeByte(if (closers[depth] == 'd') '}' else closers[depth]);
        }
        if (depth == 0) return;
        try writer.writeAll(", ");
    }
    // A case must hold a value, and so must a field.
    try writer.writeAll(if (closers[depth - 1] == ')' or closers[depth - 1] == ']') "1" else "");
    while (depth > 0) {
        depth -= 1;
        try writer.writeByte(if (closers[depth] == 'd') '}' else closers[depth]);
    }
}

fn pick(random: std.Random, names: []const []const u8) []const u8 {
    return names[random.uintLessThan(usize, names.len)];
}

test "documents with values of every wrong type are checked" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();
    var count: u32 = 0;
    for (0..4000) |_| {
        var buffer: [text_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        try writer.writeAll("{ \"moth\": ");
        try write_value(random, &writer);
        try writer.writeAll(" }");
        const document = writer.buffered();
        errdefer std.debug.print("{s}\n", .{document});
        var fixed: std.heap.FixedBufferAllocator = .init(&memory);
        const arena = fixed.allocator();
        for (try ziggy_files.check_document(arena, document, nested_schema)) |finding| {
            assert(finding.span.end <= document.len);
            if (std.mem.startsWith(u8, finding.message, "schema: ")) count += 1;
        }
    }
    // Most of them read, and so are checked against the schema.
    try testing.expect(count > 4000);
}
