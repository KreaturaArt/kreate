//! The name of a field or a case in a document, by its schema alone: the one that may be typed
//! at the cursor (completions_by_schema.zig), and the one that stands there (answers.zig). The
//! document may not parse, as in cursor_in_data.zig, which follows it.

const std = @import("std");
const assert = std.debug.assert;
const kreate_data = @import("kreate_data");
const cursor_in_data = @import("cursor_in_data.zig");
const Span = @import("ranges.zig").Span;

const Reader = cursor_in_data.Reader;
const Schema = kreate_data.schema.Schema;
const Slot = cursor_in_data.Slot;
const Tag = kreate_data.tokenizer.Tag;
const Token = kreate_data.tokenizer.Token;
const Tokenizer = kreate_data.tokenizer.Tokenizer;

const none = kreate_data.schema.none;

/// A place for a field's name.
pub const Place = struct {
    /// The struct of the schema.
    declaration: u32,
    /// What is written there: a name without its `.`, or a word.
    word: Span,
    has_dot: bool,
    /// Where the struct's fields start in the document.
    inside: u32,
};

/// The place for a field's name at byte `offset` of the document `text`, or null if none may
/// stand there.
pub fn place_at(schema: *const Schema, text: []const u8, offset: u32) ?Place {
    assert(offset <= text.len);
    var reader: Reader = .init(schema, text);
    var tokenizer: Tokenizer = .init(text);
    var last: ?Token = null;
    // Every token takes a byte at least.
    for (0..text.len + 1) |_| {
        const token = tokenizer.next();
        if (token.tag == .end_of_file or token.start >= offset) {
            const between = text[if (last) |before| before.end else 0..offset];
            if (cursor_in_data.is_in_comment(between) or !may_start(last)) return null;
            return place_in(&reader, last, .{ .start = offset, .end = offset }, false);
        }
        if (offset <= token.end) {
            const first = text[token.start];
            const is_name = token.tag == .identifier or token.tag == .invalid and first == '.';
            if (is_name) {
                const word: Span = .{ .start = token.start + 1, .end = token.end };
                return place_in(&reader, last, word, true);
            }
            const is_word = token.tag == .invalid and std.ascii.isAlphabetic(first);
            if (is_word and may_start(last)) {
                const word: Span = .{ .start = token.start, .end = token.end };
                return place_in(&reader, last, word, false);
            }
            if (offset < token.end) return null;
        }
        reader.take(token) catch return null;
        last = token;
    }
    unreachable;
}

/// Whether a field may come after `last` without a sign of its own: a `.` says there is one.
fn may_start(last: ?Token) bool {
    const token = last orelse return true;
    return token.tag == .dot_brace_left or token.tag == .comma;
}

fn place_in(reader: *const Reader, last: ?Token, word: Span, has_dot: bool) ?Place {
    const top = reader.open.items[0..reader.open.count];
    // Before the first token, a value may stand there as well.
    if (reader.awaited != null and last != null) return null;
    if (top.len > 0 and top[top.len - 1].kind != .@"struct") return null;
    const slot = reader.holder();
    if (slot.type == none) return null;
    const expected = reader.schema.types[slot.type];
    if (expected.tag != .named) return null;
    if (reader.schema.declarations[expected.child].kind != .@"struct") return null;
    return .{
        .declaration = expected.child,
        .word = word,
        .has_dot = has_dot,
        .inside = if (top.len > 0) top[top.len - 1].inside else 0,
    };
}

/// Marks in `is_written`, which has one for each member of the schema, the fields that the
/// struct around `place` has already, without what is written there.
pub fn mark_written(
    schema: *const Schema,
    text: []const u8,
    place: *const Place,
    is_written: []bool,
) void {
    assert(is_written.len == schema.members.len);
    @memset(is_written, false);
    var tokenizer: Tokenizer = .init(text);
    tokenizer.index = place.inside;
    var depth: u32 = 0;
    var name: ?Token = null;
    // Every token takes a byte at least.
    for (0..text.len + 1) |_| {
        const token = tokenizer.next();
        switch (token.tag) {
            .end_of_file => return,
            .dot_brace_left, .brace_left, .bracket_left, .union_case => depth += 1,
            .brace_right, .bracket_right, .paren_right => {
                if (depth == 0) return;
                depth -= 1;
            },
            .equal => if (name) |found| {
                const is_here = found.start + 1 == place.word.start;
                const written = text[found.start + 1 .. found.end];
                const member = schema.find_member(place.declaration, written);
                if (depth == 0 and !is_here) if (member) |index| {
                    is_written[index] = true;
                };
            },
            else => {},
        }
        name = if (token.tag == .identifier) token else null;
    }
    unreachable;
}

/// The field or the case whose name stands at byte `offset` of the document `text`.
pub fn member_at(schema: *const Schema, text: []const u8, offset: u32) ?struct { Span, u32 } {
    assert(offset <= text.len);
    var reader: Reader = .init(schema, text);
    var tokenizer: Tokenizer = .init(text);
    // Every token takes a byte at least.
    for (0..text.len + 1) |_| {
        const token = tokenizer.next();
        if (token.tag == .end_of_file or token.start > offset) return null;
        if (name_of(token)) |name| {
            if (offset <= name.end) {
                const slot = member_in(&reader, text[name.start + 1 .. name.end], token.tag);
                return if (slot.member == none) null else .{ name, slot.member };
            }
        }
        reader.take(token) catch return null;
    }
    unreachable;
}

/// The name in `token`, with its `.`.
fn name_of(token: Token) ?Span {
    return switch (token.tag) {
        .identifier => .{ .start = token.start, .end = token.end },
        // Its `(` is in it.
        .union_case => .{ .start = token.start, .end = token.end - 1 },
        else => null,
    };
}

fn member_in(reader: *const Reader, name: []const u8, tag: Tag) Slot {
    assert(tag == .identifier or tag == .union_case);
    if (reader.awaited) |slot| {
        // Before the first token, a struct's braces may be left out.
        const case = reader.member_of(slot, .@"union", name);
        if (case.member != none or reader.open.count > 0) return case;
    }
    if (tag == .union_case) return .{};
    return reader.member_of(reader.holder(), .@"struct", name);
}

const test_schema =
    \\$ = Shop
    \\struct Shop {
    \\    name: bytes,
    \\    open: bool,
    \\    kind: Kind,
    \\    stalls: {:}Stall,
    \\    union Kind { fair, tent: Stall }
    \\    struct Stall { price: int, name: bytes }
    \\}
;

const TestSchema = struct {
    declarations: [4]kreate_data.schema.Declaration,
    members: [16]kreate_data.schema.Member,
    types: [16]kreate_data.schema.Type,

    fn parse(memory: *TestSchema) !Schema {
        var diagnostic: kreate_data.Diagnostic = .{};
        return kreate_data.schema.parse(test_schema, .{
            .declarations = &memory.declarations,
            .members = &memory.members,
            .types = &memory.types,
        }, "a.ziggy-schema", true, &diagnostic);
    }
};

/// `marked` without its `¦`, which is the cursor.
fn read_marked(marked: []const u8, buffer: []u8) !struct { []const u8, u32 } {
    const offset = std.mem.find(u8, marked, "¦").?;
    const after = marked[offset + "¦".len ..];
    const text = try std.fmt.bufPrint(buffer, "{s}{s}", .{ marked[0..offset], after });
    return .{ text, @intCast(offset) };
}

test "a place for a field's name, and the fields that are there" {
    // Then what is written there, and the fields that are still to come.
    const cases = [_]struct { []const u8, ?[2][]const u8 }{
        .{ "¦", .{ "", "name open kind stalls" } },
        .{ "// ¦", null },
        .{ "na¦", .{ "na", "name open kind stalls" } },
        .{ ".na¦", .{ ".na", "name open kind stalls" } },
        .{ ".na¦me = 1, .open = true", .{ ".name", "name kind stalls" } },
        .{ ".name = ¦", null },
        .{ ".name = .¦", null },
        .{ ".name = \"a\" ¦", null },
        .{ ".name = \"a\" .¦", .{ ".", "open kind stalls" } },
        .{ ".name = \"a\", ¦\n.kind = .fair", .{ "", "open stalls" } },
        .{ ".{¦}", .{ "", "name open kind stalls" } },
        .{ ".{ .kind = .tent(.{ .price = 1, ¦ }), .name = \"\" }", .{ "", "name" } },
        .{ ".{ .kind = .tent(¦", null },
        .{ ".{ .kind = .tent(.{ .price = 1 }), .¦ }", .{ ".", "name open stalls" } },
        .{ ".stalls = { ¦", null },
        .{ ".stalls = { \"a\": .{ .name = \"\", .p¦", .{ ".p", "price" } },
        .{ ".stalls = { \"a\": .{}, ¦", null },
        .{ ".other = .{ .¦", null },
    };
    var memory: TestSchema = undefined;
    const schema = try memory.parse();
    for (cases) |case| {
        const marked, const expected = case;
        errdefer std.debug.print("at {s}\n", .{marked});
        var buffer: [96]u8 = undefined;
        const text, const offset = try read_marked(marked, &buffer);
        const place = place_at(&schema, text, offset) orelse {
            try std.testing.expectEqual(expected, null);
            continue;
        };
        try std.testing.expect(expected != null);
        const written, const missing = expected.?;
        const start = place.word.start - @intFromBool(place.has_dot);
        try std.testing.expectEqualStrings(written, text[start..place.word.end]);
        var is_written: [16]bool = undefined;
        mark_written(&schema, text, &place, is_written[0..schema.members.len]);
        var names: std.Io.Writer.Allocating = .init(std.testing.allocator);
        defer names.deinit();
        for (schema.members_of(place.declaration), 0..) |_, position| {
            const first = schema.declarations[place.declaration].first_member;
            const index: u32 = @intCast(first + position);
            if (is_written[index]) continue;
            if (names.written().len > 0) try names.writer.writeByte(' ');
            try names.writer.writeAll(schema.member_name(index));
        }
        try std.testing.expectEqualStrings(missing, names.written());
    }
}

test "the field or the case at a place" {
    const cases = [_]struct { []const u8, ?[2][]const u8 }{
        .{ ".na¦me = ,", .{ ".name", "bytes" } },
        .{ "¦.name = ,", .{ ".name", "bytes" } },
        .{ ".name¦ = ,", .{ ".name", "bytes" } },
        .{ ".name =¦ ,", null },
        .{ ".kind = .fa¦ir", .{ ".fair", "-" } },
        .{ ".kind = .te¦nt(.{", .{ ".tent", "Stall" } },
        .{ ".kind = .tent(.{ .na¦me", .{ ".name", "bytes" } },
        .{ ".kind = .¦none", null },
        .{ ".open = .fa¦ir", null },
        .{ ".oth¦er = 1", null },
        .{ ".stalls = { \"a\": .{ .pr¦ice", .{ ".price", "int" } },
        .{ ".{ .na¦me", .{ ".name", "bytes" } },
        .{ ".stalls = { \"na¦me\"", null },
    };
    var memory: TestSchema = undefined;
    const schema = try memory.parse();
    for (cases) |case| {
        const marked, const expected = case;
        errdefer std.debug.print("at {s}\n", .{marked});
        var buffer: [96]u8 = undefined;
        const text, const offset = try read_marked(marked, &buffer);
        const span, const member = member_at(&schema, text, offset) orelse {
            try std.testing.expectEqual(expected, null);
            continue;
        };
        try std.testing.expect(expected != null);
        const written, const type_text = expected.?;
        try std.testing.expectEqualStrings(written, text[span.start..span.end]);
        const found = schema.members[member].type;
        try std.testing.expectEqualStrings(
            type_text,
            if (found == none) "-" else schema.type_text(found),
        );
    }
}
