//! A value of a language's data as a catalog has it (spec §10.1.7), for grammar_units.zig: a
//! text as it is, an item or a case without its dot, and a number or a truth value as it is
//! written. `null` says that an optional field has none.
//!
//! A catalog has no other sign for an empty translation than none, so a text that is empty, or
//! would read as something else, stands there in quotes, as a Ziggy string.
//!
//! Only the tools run this: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const kreate_data = @import("kreate_data");

const Document = kreate_data.document.Document;
const values = kreate_data.values;

pub const Form = enum {
    text,
    /// An enum literal, or a union's case with what it holds.
    name,
    /// A number, `true` or `false`.
    value,
};

pub const null_text = "null";

/// The value at `node` of `document`, of the form `form`.
pub fn text_of(
    arena: Allocator,
    document: *const Document,
    node: u32,
    form: Form,
) Allocator.Error![]const u8 {
    const span = document.text(node);
    const tag = document.node(node).tag;
    if (tag == .null) return null_text;
    switch (form) {
        .value => return span,
        .name => {
            assert(span[0] == '.');
            return span[1..];
        },
        .text => {
            const buffer = try arena.alloc(u8, span.len);
            // A decoded string is no longer than it is written.
            const text = values.decode_string(tag, span, buffer) catch unreachable;
            if (text.len > 0 and text[0] != '"' and !std.mem.eql(u8, text, null_text)) return text;
            return quoted(arena, text);
        },
    }
}

/// The same for a value as it is written, `ziggy`.
pub fn text_of_written(
    arena: Allocator,
    ziggy: []const u8,
    form: Form,
) Allocator.Error![]const u8 {
    const source = try std.fmt.allocPrint(arena, ".v = {s}\n,", .{ziggy});
    const nodes = try arena.alloc(kreate_data.document.Node, source.len + 2);
    var diagnostic: kreate_data.Diagnostic = .{};
    // It was a value of a document.
    const document = kreate_data.document.parse(source, nodes, "v", &diagnostic) catch
        unreachable;
    const value = document.value(document.node(Document.root).first_child);
    const is_text = switch (document.node(value).tag) {
        .string, .string_escaped, .string_lines => true,
        else => false,
    };
    // An `any` may have another form in the language's file than in the story's.
    const is_name = document.text(value)[0] == '.';
    if (is_text != (form == .text) or is_name != (form == .name)) {
        if (document.node(value).tag != .null) return ziggy;
    }
    return text_of(arena, &document, value, form);
}

fn quoted(arena: Allocator, text: []const u8) Allocator.Error![]const u8 {
    var written: std.Io.Writer.Allocating = .init(arena);
    values.write_string(text, &written.writer) catch return error.OutOfMemory;
    assert(written.written().len >= text.len + 2);
    return written.written();
}

/// What a translator's text is in a document, or why it is none.
pub const Written = union(enum) { ziggy: []const u8, fault: []const u8 };

/// `text`, a value of the form `form`, as a document has it. That the schema takes it is still
/// to be checked.
pub fn written_of(arena: Allocator, text: []const u8, form: Form) Allocator.Error!Written {
    assert(text.len > 0);
    // Spaces around a word of the language count; around a sign they don't.
    const trimmed = std.mem.trim(u8, text, " \t\r\n");
    if (std.mem.eql(u8, trimmed, null_text)) return .{ .ziggy = null_text };
    const ziggy = switch (form) {
        .text => if (text[0] != '"') return .{ .ziggy = try quoted(arena, text) } else trimmed,
        .name => if (std.mem.startsWith(u8, trimmed, "."))
            trimmed
        else
            try std.fmt.allocPrint(arena, ".{s}", .{trimmed}),
        .value => trimmed,
    };
    if (try is_one_value(arena, ziggy, form)) return .{ .ziggy = ziggy };
    return .{ .fault = switch (form) {
        .text => "a text that starts with a quote is one in quotes, as \"\\\"So\\\", said Ann\"",
        .name => "no name, as 'lamp'",
        .value => "no number, 'true' or 'false'",
    } };
}

/// Whether `ziggy` is one value of the form `form`, and nothing after it.
fn is_one_value(arena: Allocator, ziggy: []const u8, form: Form) Allocator.Error!bool {
    // A comment, or a line of `\\`, would take what follows with it.
    if (std.mem.indexOfScalar(u8, ziggy, '\n') != null) return false;
    const source = try std.fmt.allocPrint(arena, ".v = {s},", .{ziggy});
    const nodes = try arena.alloc(kreate_data.document.Node, source.len + 2);
    var diagnostic: kreate_data.Diagnostic = .{};
    const document = kreate_data.document.parse(source, nodes, "v", &diagnostic) catch
        return false;
    const field = document.node(Document.root).first_child;
    if (document.node(Document.root).child_count != 1) return false;
    const value = document.value(field);
    if (document.text(value).len != ziggy.len) return false;
    return switch (document.node(value).tag) {
        .string, .string_escaped => form == .text,
        .@"enum", .@"union" => form == .name,
        .integer, .float, .true, .false => form == .value,
        .@"struct", .map, .array, .field, .entry, .string_lines, .null => false,
    };
}

const testing = std.testing;

test "a value goes to a catalog and comes back" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cases = [_]struct { Form, []const u8, []const u8 }{
        .{ .text, "\"die Lampe\"", "die Lampe" },
        .{ .text, "\" a\\nb\"", " a\nb" },
        .{ .text, "\"\"", "\"\"" },
        .{ .text, "\"null\"", "\"null\"" },
        .{ .text, "\"\\\"Ja\\\"\"", "\"\\\"Ja\\\"\"" },
        .{ .text, "null", "null" },
        .{ .name, ".feminine", "feminine" },
        .{ .name, ".round(.{ .n = 1 })", "round(.{ .n = 1 })" },
        .{ .value, "-3", "-3" },
        .{ .value, "true", "true" },
    };
    for (cases) |case| {
        const form, const ziggy, const text = case;
        const source = try std.fmt.allocPrint(arena, ".v = {s},", .{ziggy});
        const nodes = try arena.alloc(kreate_data.document.Node, source.len + 2);
        var diagnostic: kreate_data.Diagnostic = .{};
        const document = try kreate_data.document.parse(source, nodes, "v", &diagnostic);
        const node = document.value(document.node(Document.root).first_child);
        try testing.expectEqualStrings(text, try text_of(arena, &document, node, form));
        const back = try written_of(arena, text, form);
        try testing.expectEqualStrings(ziggy, back.ziggy);
        try testing.expectEqualStrings(text, try text_of_written(arena, ziggy, form));
    }
}

test "a text that is written otherwise, and a value of another form" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const lines = try text_of_written(arena, "\\\\die\n    \\\\Lampe", .text);
    try testing.expectEqualStrings("die\nLampe", lines);
    try testing.expectEqualStrings("3", try text_of_written(arena, "3", .text));
    try testing.expectEqualStrings(".a", try text_of_written(arena, ".a", .value));
    try testing.expectEqualStrings("\"a\"", try text_of_written(arena, "\"a\"", .name));
}

test "a text that is no value of its form is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqualStrings(".lamp", (try written_of(arena, " .lamp\n", .name)).ziggy);
    const cases = [_]struct { Form, []const u8 }{
        .{ .text, "\"Ja\", sagt sie" },
        .{ .text, "\"Ja\\q\"" },
        .{ .name, "die Lampe" },
        .{ .name, "3" },
        .{ .name, "lamp, .w = 3" },
        .{ .name, "lamp // x" },
        .{ .value, "drei" },
        .{ .value, "3 4" },
        .{ .value, "\"3\"" },
    };
    for (cases) |case| {
        const written = try written_of(arena, case[1], case[0]);
        try testing.expect(written.fault.len > 0);
    }
}
