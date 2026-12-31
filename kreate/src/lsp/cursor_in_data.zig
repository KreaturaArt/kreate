//! What an editor's cursor stands at in a document (completions_in_data.zig): a value or a
//! map's key, and what its schema wants there. The document may not parse while it is typed, so
//! its tokens are read one after the other: what is open around the cursor is all that counts.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const kreate_data = @import("kreate_data");
const Span = @import("ranges.zig").Span;

const Marker = kreate_data.schema.Marker;
const Schema = kreate_data.schema.Schema;
const Tag = kreate_data.tokenizer.Tag;
const Token = kreate_data.tokenizer.Token;
const Tokenizer = kreate_data.tokenizer.Tokenizer;

const none = kreate_data.schema.none;

/// Where a value stands, or an entry's key.
pub const Slot = struct {
    /// The type of the schema, or `none` where the schema has nothing.
    type: u32 = none,
    /// Its field's or the root's, as the check passes it on.
    marker: Marker = .{},
    /// The field of the schema whose value it is, or `none`.
    member: u32 = none,
};

pub const Cursor = struct {
    /// The value's, or for a key its map's.
    slot: Slot,
    is_key: bool,
    written: Written,
};

pub const Written = union(enum) {
    /// Nothing yet.
    nothing,
    /// A string: its bytes, without its quotes.
    string: Span,
    /// A line after `\\\\`: its bytes.
    line: Span,
    /// `.name`: the name, without its dot. It may be empty.
    name: Span,
    /// The start of a word that means nothing, as `tr` may become `true`.
    word: Span,
};

/// The cursor at byte `offset` of the document `text`, or null in a comment, at a field's name,
/// at a number and between two values.
pub fn find(schema: *const Schema, text: []const u8, offset: u32) ?Cursor {
    assert(offset <= text.len);
    var reader: Reader = .init(schema, text);
    var tokenizer: Tokenizer = .init(text);
    var end: u32 = 0;
    // Every token takes a byte at least.
    for (0..text.len + 1) |_| {
        const token = tokenizer.next();
        if (token.tag == .end_of_file or token.start >= offset) {
            if (is_in_comment(text[end..offset])) return null;
            const slot = reader.awaited orelse return null;
            return .{ .slot = slot, .is_key = false, .written = .nothing };
        }
        if (offset <= token.end) {
            if (written_at(text, token, offset)) |written| return reader.cursor_at(written);
            if (offset < token.end) return null;
        }
        reader.take(token) catch return null;
        end = token.end;
    }
    unreachable;
}

/// Whether what no token was read of ends in a comment.
pub fn is_in_comment(between: []const u8) bool {
    const line_start = if (std.mem.findScalarLast(u8, between, '\n')) |at| at + 1 else 0;
    return std.mem.find(u8, between[line_start..], "//") != null;
}

/// What is written in `token`, which starts before `offset`, if the cursor is in it.
fn written_at(text: []const u8, token: Token, offset: u32) ?Written {
    assert(token.start < offset and offset <= token.end);
    switch (token.tag) {
        .string, .string_escaped => {
            if (offset == token.end) return null;
            return .{ .string = .{ .start = token.start + 1, .end = token.end - 1 } };
        },
        .string_line => {
            if (offset < token.start + 2) return null;
            return .{ .line = .{ .start = token.start + 2, .end = token.end } };
        },
        .identifier => return .{ .name = .{ .start = token.start + 1, .end = token.end } },
        // It isn't closed yet, so what follows on its line isn't the string's for sure.
        .invalid => return switch (text[token.start]) {
            '"' => .{ .string = .{ .start = token.start + 1, .end = offset } },
            '.' => .{ .name = .{ .start = token.start + 1, .end = token.end } },
            'a'...'z', 'A'...'Z', '_' => .{ .word = .{ .start = token.start, .end = token.end } },
            else => null,
        },
        else => return null,
    }
}

/// Follows a document's tokens, from its start, through its schema.
pub const Reader = struct {
    schema: *const Schema,
    text: []const u8,
    /// The containers and unions that are open, innermost on top.
    open: core.BoundedStack(Frame, core.limits.data_nesting_max) = .{},
    /// The value that may stand next, if one may.
    awaited: ?Slot,
    /// The last name or string, which a `=` or a `:` makes a field's or a key.
    named: ?Token = null,

    const Frame = struct {
        kind: enum { @"struct", map, array, @"union" },
        slot: Slot,
        /// Where what it holds starts.
        inside: u32,
    };

    pub fn init(schema: *const Schema, text: []const u8) Reader {
        return .{
            .schema = schema,
            .text = text,
            .awaited = .{ .type = schema.root_type, .marker = schema.root_marker },
        };
    }

    fn cursor_at(reader: *const Reader, written: Written) ?Cursor {
        if (reader.awaited) |slot| return .{ .slot = slot, .is_key = false, .written = written };
        if (written != .string) return null;
        const top = reader.open.items[0..reader.open.count];
        if (top.len == 0 or top[top.len - 1].kind != .map) return null;
        return .{ .slot = top[top.len - 1].slot, .is_key = true, .written = written };
    }

    pub fn take(reader: *Reader, token: Token) error{StackFull}!void {
        const slot: Slot = reader.awaited orelse .{};
        const inside = token.end;
        switch (token.tag) {
            .dot_brace_left => {
                try reader.open.push(.{ .kind = .@"struct", .slot = slot, .inside = inside });
                reader.awaited = null;
            },
            .brace_left => {
                try reader.open.push(.{ .kind = .map, .slot = slot, .inside = inside });
                reader.awaited = null;
            },
            .bracket_left => {
                try reader.open.push(.{ .kind = .array, .slot = slot, .inside = inside });
                reader.awaited = reader.element_of(slot);
            },
            .union_case => {
                try reader.open.push(.{ .kind = .@"union", .slot = slot, .inside = inside });
                const name = reader.text[token.start + 1 .. token.end - 1];
                reader.awaited = reader.member_of(slot, .@"union", name);
            },
            .brace_right, .bracket_right, .paren_right => {
                _ = reader.open.pop();
                reader.awaited = null;
            },
            .comma => {
                const top = reader.open.top();
                const is_in_array = top != null and top.?.kind == .array;
                reader.awaited = if (is_in_array) reader.element_of(top.?.slot) else null;
            },
            .equal => reader.awaited = reader.field_value(),
            .colon => reader.awaited = reader.entry_value(),
            .identifier, .string, .string_escaped => {
                reader.named = token;
                reader.awaited = null;
            },
            // Another line of the same string may follow.
            .string_line => {},
            .integer, .float, .true, .false, .null => reader.awaited = null,
            // A lone `.` may become the value.
            .invalid => if (reader.text[token.start] != '.') {
                reader.awaited = null;
            },
            .end_of_file => unreachable,
        }
    }

    /// The value after `.name =`.
    fn field_value(reader: *const Reader) Slot {
        const field = reader.named orelse return .{};
        if (field.tag != .identifier) return .{};
        const name = reader.text[field.start + 1 .. field.end];
        return reader.member_of(reader.holder(), .@"struct", name);
    }

    /// What holds what comes next. A document may be a struct without its braces.
    pub fn holder(reader: *const Reader) Slot {
        const top = reader.open.items[0..reader.open.count];
        return if (top.len > 0) top[top.len - 1].slot else .{ .type = reader.schema.root_type };
    }

    fn entry_value(reader: *const Reader) Slot {
        const top = reader.open.items[0..reader.open.count];
        if (top.len == 0) return .{};
        const slot = top[top.len - 1].slot;
        if (slot.type == none) return .{};
        const expected = reader.schema.types[slot.type];
        // A map's marker is its keys'.
        return if (expected.tag == .map) .{ .type = expected.child } else .{};
    }

    fn element_of(reader: *const Reader, slot: Slot) Slot {
        if (slot.type == none) return .{};
        const expected = reader.schema.types[slot.type];
        if (expected.tag != .slice) return .{};
        return .{ .type = expected.child, .marker = slot.marker };
    }

    /// The value of the field or the case `name` of a struct or a union.
    pub fn member_of(
        reader: *const Reader,
        slot: Slot,
        kind: kreate_data.schema.DeclarationKind,
        name: []const u8,
    ) Slot {
        const schema = reader.schema;
        if (slot.type == none) return .{};
        const expected = schema.types[slot.type];
        if (expected.tag != .named or schema.declarations[expected.child].kind != kind) return .{};
        const index = schema.find_member(expected.child, name) orelse return .{};
        const member = schema.members[index];
        return .{ .type = member.type, .marker = member.marker, .member = index };
    }
};

test "a cursor in a document, and what its schema wants there" {
    // `¦` is the cursor. Then what is written there, the type that it is to be, and whether it
    // is a key.
    const cases = [_]struct { []const u8, ?[3][]const u8 }{
        .{ "¦", .{ "-", "{:}Entry", "value" } },
        .{ "{ \"mo¦th\": .{", .{ "moth", "{:}Entry", "key" } },
        .{ "{ \"mo¦\n \"a\": 1 }", .{ "mo", "{:}Entry", "key" } },
        .{ "{ \"a\": ¦", .{ "-", "Entry", "value" } },
        .{ "{ \"a\": .{ .place = \"ro¦ad\" } }", .{ "road", "bytes", "value" } },
        .{ "{ \"a\": .{ .place = \"ro¦, } }", .{ "ro", "bytes", "value" } },
        .{ "{ \"a\": .{ .place = \"road\"¦", null },
        .{ "{ \"a\": .{ .pl¦ace", null },
        .{ "{ \"a\": .{ .next = ¦", .{ "-", "any", "value" } },
        .{ "{ \"a\": .{ .next = .¦", .{ "", "any", "value" } },
        .{ "{ \"a\": .{ .next = .¦\n .place = \"a\"", .{ "", "any", "value" } },
        .{ "{ \"a\": .{ .next = \n .place = \"a¦", .{ "a", "bytes", "value" } },
        .{ "{ \"a\": .{ .many = [.x, .y¦", .{ "y", "any", "value" } },
        .{ "{ \"a\": .{ .many = [.x], ¦", null },
        .{ "{ \"a\": .{ .kind = .some(¦", .{ "-", "int", "value" } },
        .{ "{ \"a\": .{ .places = { \"r¦\"", .{ "r", "{:}int", "key" } },
        .{ "{ \"a\": .{ .places = { \"r\": 1¦", null },
        .{ "{ \"a\": .{ .other = ¦", .{ "-", "-", "value" } },
        .{ "{ \"a\": .{ .next = // ¦", null },
        .{ "{ \"a\": .{ .place = \\\\ro¦ad", .{ "road", "bytes", "value" } },
        .{ "{ \"a\": .{ .place = \\\\a\n \\\\¦b", .{ "b", "bytes", "value" } },
        .{ "{ \"a\": .{ .next = // one\n¦", .{ "-", "any", "value" } },
        .{ "{ \"a\": .{ .next = tr¦", .{ "tr", "any", "value" } },
        .{ "{ \"a\": .{ .next = true¦", null },
        .{ "{ \"a\": .{ ne¦", null },
    };
    const schema_text =
        \\$ = {:}Entry
        \\struct Entry {
        \\    place: bytes,
        \\    next: any,
        \\    many: []any,
        \\    kind: Kind,
        \\    places: {:}int,
        \\    union Kind { plain, some: int }
        \\}
    ;
    var declarations: [4]kreate_data.schema.Declaration = undefined;
    var members: [16]kreate_data.schema.Member = undefined;
    var types: [16]kreate_data.schema.Type = undefined;
    var diagnostic: kreate_data.Diagnostic = .{};
    const schema = try kreate_data.schema.parse(schema_text, .{
        .declarations = &declarations,
        .members = &members,
        .types = &types,
    }, "a.ziggy-schema", true, &diagnostic);
    for (cases) |case| {
        const marked, const expected = case;
        errdefer std.debug.print("at {s}\n", .{marked});
        const offset = std.mem.find(u8, marked, "¦").?;
        var buffer: [64]u8 = undefined;
        const after = marked[offset + "¦".len ..];
        const text = try std.fmt.bufPrint(&buffer, "{s}{s}", .{ marked[0..offset], after });
        const cursor = find(&schema, text, @intCast(offset)) orelse {
            try std.testing.expectEqual(expected, null);
            continue;
        };
        try std.testing.expect(expected != null);
        const written, const type_text, const role = expected.?;
        try std.testing.expectEqualStrings(written, switch (cursor.written) {
            .nothing => "-",
            .string, .line, .name, .word => |span| text[span.start..span.end],
        });
        const wanted = cursor.slot.type;
        try std.testing.expectEqualStrings(
            type_text,
            if (wanted == none) "-" else schema.type_text(wanted),
        );
        try std.testing.expectEqualStrings(role, if (cursor.is_key) "key" else "value");
    }
}
