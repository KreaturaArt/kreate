//! A document against its schema: every value against its type, as stock ziggy checks it
//! (missing and unknown fields, union cases, map keys; a `?T` field may be left out, and so
//! may a list or a map, which then reads as empty), then kreate's rules (spec §3.6.4): an
//! `int` is a 32-bit whole number, `bytes` at most `limits.text_value_bytes_max` bytes of
//! UTF-8, `kreate: text N` and `plural N` at most N code points, an `item` an enum literal,
//! and the keys of a `kreate: enum NAME` map identifiers that aren't keywords.
//!
//! The walk keeps an explicit stack of frames: each node with the type it must have, and
//! whether its next siblings follow with the same rule. `check_finding` also gives what names
//! the story's enums, and the paths for the host, for the linker to check against them.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const document_module = @import("document.zig");
const Document = document_module.Document;
const Node = document_module.Node;
const schema_module = @import("schema.zig");
const Schema = schema_module.Schema;
const Marker = schema_module.Marker;
const values = @import("values.zig");
const Diagnostic = @import("diagnostic.zig").Diagnostic;

const none = schema_module.none;
const no_node = document_module.none;

const Frame = struct {
    node: u32,
    /// The type the node must have; for a struct's field, the struct's declaration instead.
    type: u32,
    /// The marker of the field, case or root the value stands for, passed on to an array's elements
    /// and a map's keys.
    marker: Marker = .{},
    /// The field whose value the node is, a member of the schema, or `none`.
    member: u32 = none,
    /// The node's next sibling is checked by the same rule.
    siblings: bool = false,
    /// The node is a field of a struct within a plain `any`, which has no declaration.
    undeclared: bool = false,
};

/// A node that names something of the story: a key of a map marked `kreate: enum NAME`, which
/// declares an item, or a value marked `kreate: item NAME`, which uses one; or a value or a
/// map's key marked `kreate: area` or `kreate: character`, a path for the host (spec §3.6.8);
/// or the forms of a field marked `kreate: plural`, as many as the source language has (§3.6.7);
/// or the text of a field marked `kreate: template` (§3.6.11).
pub const StoryName = struct {
    kind: enum(u8) { declared, used, area, character, plural, template },
    /// The enum's name, from the marker; empty for a path, a plural or a template.
    enum_name: []const u8,
    /// The entry, the enum literal, the string, or the array of forms.
    node: u32,
    /// A template's field, a member of the schema.
    member: u32 = none,

    /// The item's name: the key without its quotes, or the literal without its dot.
    pub fn spelled(item: StoryName, document: *const Document) []const u8 {
        assert(item.kind == .declared or item.kind == .used);
        const found = document.node(item.node);
        if (found.tag == .@"enum") return document.name(item.node);
        assert(found.tag == .entry);
        const span = document.text(item.node);
        assert(span.len >= 2);
        return span[1 .. span.len - 1];
    }

    /// A path's text, its escapes worked out, in `buffer`: a key's or a string value's.
    pub fn path_text(
        name: StoryName,
        document: *const Document,
        buffer: *[limits.text_value_bytes_max]u8,
    ) []const u8 {
        assert(name.kind == .area or name.kind == .character);
        const found = document.node(name.node);
        // A key's span is its string; the check found every string short enough.
        const tag = if (found.tag == .entry) .string_escaped else found.tag;
        return values.decode_string(tag, document.text(name.node), buffer) catch unreachable;
    }
};

/// The item names a check finds, in document order, in the caller's buffer: as long as the
/// document's nodes, so it can't fill.
pub const Found = struct {
    items: []StoryName,
    count: u32 = 0,

    pub fn list(found: *const Found) []const StoryName {
        return found.items[0..found.count];
    }

    fn add(found: *Found, item: StoryName) void {
        assert(found.count < found.items.len);
        found.items[found.count] = item;
        found.count += 1;
    }
};

pub fn check(
    document: *const Document,
    schema: *const Schema,
    path: []const u8,
    diagnostic: *Diagnostic,
) error{DocumentInvalid}!void {
    return check_finding(document, schema, path, diagnostic, null);
}

/// As `check`, and gives each item name to `found`, whose buffer is as long as the nodes.
pub fn check_finding(
    document: *const Document,
    schema: *const Schema,
    path: []const u8,
    diagnostic: *Diagnostic,
    found_items: ?*Found,
) error{DocumentInvalid}!void {
    if (found_items) |found| assert(found.items.len >= document.nodes.len);
    const root: Frame = .{
        .node = Document.root,
        .type = schema.root_type,
        .marker = schema.root_marker,
    };
    return check_from(document, schema, root, path, diagnostic, found_items);
}

/// As `check`, for the value at node `node`, of the schema's type number `type_index` under
/// `marker`: a field's default (spec §3.6.4).
pub fn check_value(
    document: *const Document,
    schema: *const Schema,
    node: u32,
    type_index: u32,
    marker: Marker,
    path: []const u8,
    diagnostic: *Diagnostic,
) error{DocumentInvalid}!void {
    assert(type_index < schema.types.len);
    assert(document.has_node(node));
    const root: Frame = .{ .node = node, .type = type_index, .marker = marker };
    return check_from(document, schema, root, path, diagnostic, null);
}

fn check_from(
    document: *const Document,
    schema: *const Schema,
    root: Frame,
    path: []const u8,
    diagnostic: *Diagnostic,
    found_items: ?*Found,
) error{DocumentInvalid}!void {
    assert(document.has_node(root.node));
    var checker: Checker = .{
        .document = document,
        .schema = schema,
        .path = path,
        .diagnostic = diagnostic,
        .found = found_items,
    };
    try checker.push(root);
    var steps: u32 = 0;
    while (checker.stack.pop()) |frame| : (steps += 1) {
        assert(steps <= document.nodes.len + document.defaults.len);
        const found = document.node(frame.node);
        if (frame.siblings and found.next_sibling != no_node) {
            var next = frame;
            next.node = found.next_sibling;
            try checker.push(next);
        }
        try checker.check_frame(frame);
    }
}

/// The kind of path a `kreate: area` or `kreate: character` marker makes, if it is one.
fn path_kind(marker: Marker) ?@FieldType(StoryName, "kind") {
    return switch (marker.kind) {
        .area => .area,
        .character => .character,
        else => null,
    };
}

/// Twice the entries at least, so that a free slot is never far.
const slots_max = std.math.ceilPowerOfTwoAssert(u32, 2 * limits.data_entries_per_container_max);

/// The first field of a struct, or entry of a map, whose name an earlier one has. Keys compare
/// by what they say: `"a"` and `"\x61"` are one key.
fn written_twice(document: *const Document, found: Node) ?u32 {
    assert(found.tag == .@"struct" or found.tag == .map);
    if (found.child_count < 2) return null;
    assert(found.child_count <= limits.data_entries_per_container_max);
    // A hash table of the nodes so far, with the free slot after a taken one.
    var slots_buffer: [slots_max]u32 = undefined;
    const slots = slots_buffer[0..std.math.ceilPowerOfTwoAssert(u32, 2 * found.child_count)];
    @memset(slots, no_node);
    const mask: u32 = @intCast(slots.len - 1);
    var child = found.first_child;
    while (child != no_node) : (child = document.nodes[child].next_sibling) {
        var slot = @as(u32, @truncate(name_hash(document, child))) & mask;
        for (0..slots.len) |_| {
            if (slots[slot] == no_node) break;
            if (is_same_name(document, slots[slot], child)) return child;
            slot = (slot + 1) & mask;
        } else unreachable;
        slots[slot] = child;
    }
    return null;
}

fn name_hash(document: *const Document, index: u32) u64 {
    return switch (document.node(index).tag) {
        .field => std.hash.Wyhash.hash(0, document.name(index)),
        .entry => values.hash_string(document.text(index)),
        else => unreachable,
    };
}

fn is_same_name(document: *const Document, earlier: u32, later: u32) bool {
    assert(earlier < later);
    assert(document.node(earlier).tag == document.node(later).tag);
    return switch (document.node(later).tag) {
        .field => std.mem.eql(u8, document.name(earlier), document.name(later)),
        .entry => values.same_string(document.text(earlier), document.text(later)),
        else => unreachable,
    };
}

/// Two frames per level of nesting: a node's next sibling and its first child.
const stack_capacity = 2 * limits.data_nesting_max + 2;

const Checker = struct {
    document: *const Document,
    schema: *const Schema,
    path: []const u8,
    diagnostic: *Diagnostic,
    found: ?*Found = null,
    stack: core.BoundedStack(Frame, stack_capacity) = .{},

    fn push(checker: *Checker, frame: Frame) error{DocumentInvalid}!void {
        assert(checker.document.has_node(frame.node));
        // The parser allows no deeper nesting than the stack holds.
        checker.stack.push(frame) catch unreachable;
    }

    fn check_frame(checker: *Checker, frame: Frame) error{DocumentInvalid}!void {
        const found = checker.document.node(frame.node);
        switch (found.tag) {
            .field => return checker.check_field(frame),
            .entry => return checker.check_entry(frame),
            else => {},
        }
        const expected = checker.schema.types[frame.type];
        if (found.tag == .null) {
            // A plain `any` is any value, null among them; one marked `item` is an item.
            const takes_null = expected.optional or
                (expected.tag == .any and frame.marker.kind != .item);
            if (!takes_null) {
                return checker.fail(found, "null for a type that isn't optional", .{});
            }
            return;
        }
        switch (expected.tag) {
            .bytes => try checker.check_bytes(frame),
            .int => try checker.check_int(frame),
            .float => if (found.tag != .float and found.tag != .integer) {
                return checker.mismatch(found, "a float");
            },
            .bool => if (found.tag != .true and found.tag != .false) {
                return checker.mismatch(found, "a bool");
            },
            .any => try checker.check_any(frame),
            .slice => {
                if (found.tag != .array) return checker.mismatch(found, "an array");
                if (frame.marker.kind == .plural) checker.find(.plural, frame.node);
                try checker.push_children(found, expected.child, frame.marker);
            },
            .map => {
                if (found.tag != .map) return checker.mismatch(found, "a map");
                try checker.check_keys_unique(found);
                try checker.push_children(found, expected.child, frame.marker);
            },
            .named => try checker.check_named(expected.child, frame.node),
        }
    }

    /// An item of the story, or, without a marker, any value in which nothing is written twice.
    fn check_any(checker: *Checker, frame: Frame) error{DocumentInvalid}!void {
        const found = checker.document.node(frame.node);
        assert(checker.schema.types[frame.type].tag == .any);
        assert(found.tag != .field and found.tag != .entry);
        if (frame.marker.kind == .item) {
            if (found.tag != .@"enum") {
                return checker.fail(
                    found,
                    "expected an item ('.name') of {s}",
                    .{frame.marker.name},
                );
            }
            if (checker.found) |items| items.add(.{
                .kind = .used,
                .enum_name = frame.marker.name,
                .node = frame.node,
            });
            return;
        }
        switch (found.tag) {
            .@"struct" => try checker.check_fields_unique(found),
            .map => try checker.check_keys_unique(found),
            .array, .@"union" => {},
            else => return,
        }
        if (found.first_child == no_node) return;
        try checker.push(.{
            .node = found.first_child,
            .type = frame.type,
            .siblings = found.tag != .@"union",
            .undeclared = found.tag == .@"struct",
        });
    }

    /// Gives the caller a path for the host or a plural's forms, at `node`.
    fn find(checker: *Checker, kind: @FieldType(StoryName, "kind"), node: u32) void {
        assert(kind != .declared and kind != .used);
        assert(node < checker.document.nodes.len);
        const names = checker.found orelse return;
        names.add(.{ .kind = kind, .enum_name = "", .node = node });
    }

    fn push_children(
        checker: *Checker,
        found: Node,
        child_type: u32,
        marker: Marker,
    ) error{DocumentInvalid}!void {
        if (found.first_child == no_node) return;
        try checker.push(.{
            .node = found.first_child,
            .type = child_type,
            .marker = marker,
            .siblings = true,
        });
    }

    fn check_named(checker: *Checker, declaration: u32, index: u32) error{DocumentInvalid}!void {
        const schema = checker.schema;
        assert(declaration < schema.declarations.len);
        const found = checker.document.node(index);
        const name = schema.declaration_name(declaration);
        switch (schema.declarations[declaration].kind) {
            .@"struct" => {
                if (found.tag != .@"struct") {
                    return checker.fail(
                        found,
                        "expected a struct ({s}), found {s}",
                        .{ name, describe(found) },
                    );
                }
                try checker.check_fields_present(declaration, found);
                if (found.first_child == no_node) return;
                try checker.push(
                    .{ .node = found.first_child, .type = declaration, .siblings = true },
                );
            },
            .@"union" => {
                const case_name = switch (found.tag) {
                    .@"enum", .@"union" => checker.document.name(index),
                    else => return checker.fail(
                        found,
                        "expected a case of {s}, found {s}",
                        .{ name, describe(found) },
                    ),
                };
                const member = schema.find_member(declaration, case_name) orelse
                    return checker.fail(found, "{s} has no case '{s}'", .{ name, case_name });
                const payload = schema.members[member].type;
                const marker = schema.members[member].marker;
                if (found.tag == .@"enum" and payload != none) {
                    return checker.fail(
                        found,
                        "the case '{s}' carries a value: '.{s}(…)'",
                        .{ case_name, case_name },
                    );
                }
                if (found.tag == .@"union" and payload == none) {
                    return checker.fail(
                        found,
                        "the case '{s}' carries nothing: '.{s}'",
                        .{ case_name, case_name },
                    );
                }
                if (payload != none) try checker.push(
                    .{ .node = found.first_child, .type = payload, .marker = marker },
                );
            },
        }
    }

    /// Every field the struct's schema doesn't let it leave out is written, and none twice.
    fn check_fields_present(
        checker: *Checker,
        declaration: u32,
        found: Node,
    ) error{DocumentInvalid}!void {
        const schema = checker.schema;
        const document = checker.document;
        const nodes = document.nodes;
        const first = schema.declarations[declaration].first_member;
        for (schema.members_of(declaration), first..) |member, member_index| {
            if (schema.types[member.type].optional or member.default.is_given()) continue;
            if (schema.may_be_left_out(@intCast(member_index))) continue;
            const name = schema.member_name(@intCast(member_index));
            var child = found.first_child;
            const written = while (child != no_node) : (child = nodes[child].next_sibling) {
                if (std.mem.eql(u8, document.name(child), name)) break true;
            } else false;
            if (!written) return checker.fail(found, "missing field '{s}'", .{name});
        }
        try checker.check_fields_unique(found);
    }

    fn check_fields_unique(checker: *Checker, found: Node) error{DocumentInvalid}!void {
        assert(found.tag == .@"struct");
        const document = checker.document;
        const later = written_twice(document, found) orelse return;
        const name = document.name(later);
        return checker.fail(document.node(later), "field '{s}' written twice", .{name});
    }

    fn check_keys_unique(checker: *Checker, found: Node) error{DocumentInvalid}!void {
        assert(found.tag == .map);
        const document = checker.document;
        const later = written_twice(document, found) orelse return;
        const key = document.text(later);
        return checker.fail(document.node(later), "key {s} written twice", .{key});
    }

    fn check_field(checker: *Checker, frame: Frame) error{DocumentInvalid}!void {
        const schema = checker.schema;
        const index = frame.node;
        const found = checker.document.node(index);
        assert(found.tag == .field);
        if (frame.undeclared) {
            return checker.push(.{ .node = checker.document.value(index), .type = frame.type });
        }
        const name = checker.document.name(index);
        const member = schema.find_member(frame.type, name) orelse return checker.fail(
            found,
            "{s} has no field '{s}'",
            .{ schema.declaration_name(frame.type), name },
        );
        const value = checker.document.value(index);
        try checker.push(
            .{
                .node = value,
                .type = schema.members[member].type,
                .marker = schema.members[member].marker,
                .member = member,
            },
        );
    }

    fn check_entry(checker: *Checker, frame: Frame) error{DocumentInvalid}!void {
        const index = frame.node;
        const found = checker.document.node(index);
        assert(found.tag == .entry);
        if (frame.marker.kind == .@"enum") {
            const span = checker.document.text(index);
            const key = span[1 .. span.len - 1];
            if (found.tag != .entry or !is_identifier(key) or core.keywords.is_keyword(key)) {
                return checker.fail(
                    found,
                    "a key of {s} names an item: an identifier, not a keyword",
                    .{frame.marker.name},
                );
            }
            if (checker.found) |items| items.add(.{
                .kind = .declared,
                .enum_name = frame.marker.name,
                .node = index,
            });
        }
        if (path_kind(frame.marker)) |kind| checker.find(kind, index);
        try checker.push(.{ .node = checker.document.value(index), .type = frame.type });
    }

    fn check_bytes(checker: *Checker, frame: Frame) error{DocumentInvalid}!void {
        const found = checker.document.node(frame.node);
        assert(checker.schema.types[frame.type].tag == .bytes);
        switch (found.tag) {
            .string, .string_escaped, .string_lines => {},
            else => return checker.mismatch(found, "a string"),
        }
        var buffer: [limits.text_value_bytes_max]u8 = undefined;
        const text = values.decode_string(
            found.tag,
            checker.document.text(frame.node),
            &buffer,
        ) catch
            return checker.fail(found, "longer than {d} bytes", .{limits.text_value_bytes_max});
        const code_points = std.unicode.utf8CountCodepoints(text) catch
            return checker.fail(found, "not valid UTF-8", .{});
        if (path_kind(frame.marker)) |kind| checker.find(kind, frame.node);
        if (frame.marker.kind == .template) if (checker.found) |names| names.add(.{
            .kind = .template,
            .enum_name = "",
            .node = frame.node,
            .member = frame.member,
        });
        const limited = frame.marker.kind == .text or frame.marker.kind == .plural;
        if (limited and frame.marker.limit > 0 and code_points > frame.marker.limit) {
            return checker.fail(
                found,
                "{d} code points, the limit is {d}",
                .{ code_points, frame.marker.limit },
            );
        }
    }

    fn check_int(checker: *Checker, frame: Frame) error{DocumentInvalid}!void {
        const index = frame.node;
        const found = checker.document.node(index);
        if (found.tag != .integer) return checker.mismatch(found, "an int");
        const value = values.parse_integer(checker.document.text(index));
        const fits = if (value) |integer|
            integer >= std.math.minInt(i32) and integer <= std.math.maxInt(i32)
        else
            false;
        if (!fits) {
            return checker.fail(found, "out of range for a whole number (32-bit signed)", .{});
        }
        const range = frame.marker.range;
        if (range.contains(@intCast(value.?))) return;
        return checker.fail(found, "{d} is not from {d} to {d}", .{
            value.?, range.first, range.last,
        });
    }

    fn mismatch(
        checker: *Checker,
        found: Node,
        comptime expected: []const u8,
    ) error{DocumentInvalid} {
        return checker.fail(found, "expected " ++ expected ++ ", found {s}", .{describe(found)});
    }

    fn fail(
        checker: *Checker,
        found: Node,
        comptime format: []const u8,
        arguments: anytype,
    ) error{DocumentInvalid} {
        checker.diagnostic.set(
            checker.path,
            checker.document.source,
            found.start,
            format,
            arguments,
        );
        return error.DocumentInvalid;
    }
};

fn describe(found: Node) []const u8 {
    return switch (found.tag) {
        .@"struct" => if (found.start == found.end) "an empty document" else "a struct",
        .map => "a map",
        .array => "an array",
        .field, .entry => unreachable,
        .@"union" => "a union case",
        .@"enum" => "an enum literal",
        .string, .string_escaped, .string_lines => "a string",
        .integer => "an int",
        .float => "a float",
        .true, .false => "a bool",
        .null => "null",
    };
}

fn is_identifier(word: []const u8) bool {
    assert(word.len <= limits.data_file_bytes_max);
    if (word.len == 0 or std.ascii.isDigit(word[0])) return false;
    for (word) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_') return false;
    }
    return true;
}

const testing = std.testing;

const TestReader = struct {
    nodes: [256]Node = undefined,
    declarations: [32]schema_module.Declaration = undefined,
    members: [64]schema_module.Member = undefined,
    types: [64]schema_module.Type = undefined,
    diagnostic: Diagnostic = .{},

    /// Parses both and checks; on an error, the diagnostic's message is the result.
    fn run(
        reader: *TestReader,
        schema_source: []const u8,
        document_source: []const u8,
    ) ![]const u8 {
        const schema = try schema_module.parse(schema_source, .{
            .declarations = &reader.declarations,
            .members = &reader.members,
            .types = &reader.types,
        }, "test.ziggy-schema", true, &reader.diagnostic);
        const document = try document_module.parse(
            document_source,
            &reader.nodes,
            "test.ziggy",
            &reader.diagnostic,
        );
        check(&document, &schema, "test.ziggy", &reader.diagnostic) catch {
            return reader.diagnostic.message();
        };
        return "";
    }
};

const cards_schema =
    \\/// kreate: enum CardKind
    \\$ = {:}Card
    \\
    \\struct Card {
    \\    /// kreate: text 8
    \\    name: bytes,
    \\    power: int,
    \\    /// kreate: item CardKind
    \\    grows_into: any,
    \\    /// kreate: plural
    \\    plural: ?[]bytes,
    \\    ability: Ability,
    \\    weight: ?float,
    \\
    \\    union Ability { none, burrow: int }
    \\}
;

test "a valid document checks" {
    var reader: TestReader = .{};
    try testing.expectEqualStrings("", try reader.run(cards_schema,
        \\{
        \\    "moth": .{ .name = "Wick", .power = 1, .grows_into = .adder, .ability = .none },
        \\    "adder": .{ .name = "Adder", .power = 0x7fff_ffff, .grows_into = .adder,
        \\                .plural = ["adder", "adders"], .ability = .burrow(2), .weight = 3 },
        \\}
    ));
}

test "§3.6.3: a whole number that a union's case carries is in the case's range" {
    var reader: TestReader = .{};
    const schema =
        \\$ = {:}Card
        \\
        \\struct Card {
        \\    ops: []Op,
        \\
        \\    union Op {
        \\        /// kreate: range 1 999
        \\        damage: int,
        \\        /// kreate: range -9 -1
        \\        lose: ?int,
        \\        block: int,
        \\        draw,
        \\    }
        \\}
    ;
    const cases = [_]struct { []const u8, []const u8 }{
        .{ ".damage(1), .lose(-9), .block(0), .draw", "" },
        .{ ".damage(999), .lose(null), .block(-6)", "" },
        .{ ".damage(0)", "0 is not from 1 to 999" },
        .{ ".damage(-6)", "-6 is not from 1 to 999" },
        .{ ".draw, .lose(0)", "0 is not from -9 to -1" },
        .{ ".damage(1.5)", "expected an int, found a float" },
    };
    for (cases) |case| {
        var buffer: [128]u8 = undefined;
        const source =
            try std.fmt.bufPrint(&buffer, "{{ \"strike\": .{{ .ops = [{s}] }} }}", .{case[0]});
        try testing.expectEqualStrings(case[1], try reader.run(schema, source));
    }
}

test "§3.6.3: a whole number of a field with a range is in it" {
    var reader: TestReader = .{};
    const schema =
        \\$ = {:}Event
        \\
        \\struct Event {
        \\    /// kreate: range 1 100
        \\    weight: int,
        \\    /// kreate: range -5 -1
        \\    loss: ?int,
        \\}
    ;
    const cases = [_]struct { []const u8, []const u8 }{
        .{ ".weight = 1, .loss = -5", "" },
        .{ ".weight = 100, .loss = null", "" },
        .{ ".weight = 0x64", "" },
        .{ ".weight = 0", "0 is not from 1 to 100" },
        .{ ".weight = 101", "101 is not from 1 to 100" },
        .{ ".weight = -2", "-2 is not from 1 to 100" },
        .{ ".weight = 5, .loss = 0", "0 is not from -5 to -1" },
        .{ ".weight = 1.5", "expected an int, found a float" },
    };
    for (cases) |case| {
        var buffer: [128]u8 = undefined;
        const source = try std.fmt.bufPrint(&buffer, "{{ \"pit\": .{{ {s} }} }}", .{case[0]});
        try testing.expectEqualStrings(case[1], try reader.run(schema, source));
    }
}

test "a list or a map may be left out, but for a plural's forms and an enum's map" {
    var reader: TestReader = .{};
    const schema =
        \\$ = Deck
        \\
        \\struct Deck {
        \\    /// kreate: enum CardKind
        \\    cards: {:}int,
        \\    /// kreate: plural
        \\    name: []bytes,
        \\    /// kreate: item CardKind
        \\    starting: []any,
        \\    costs: {:}int,
        \\    size: int,
        \\}
    ;
    const cases = [_]struct { []const u8, []const u8 }{
        .{ ".cards = {}, .name = [], .size = 1", "" },
        .{ ".cards = {}, .name = []", "missing field 'size'" },
        .{ ".cards = {}, .size = 1", "missing field 'name'" },
        .{ ".name = [], .size = 1", "missing field 'cards'" },
        .{
            ".cards = {}, .name = [], .size = 1, .costs = null",
            "null for a type that isn't optional",
        },
    };
    for (cases) |case| {
        try testing.expectEqualStrings(case[1], try reader.run(schema, case[0]));
    }
}

test "null is a value of a plain any, but no item" {
    var reader: TestReader = .{};
    const schema =
        \\$ = A
        \\
        \\struct A {
        \\    plain: any,
        \\    list: []any,
        \\    /// kreate: item Kind
        \\    item: ?any,
        \\    /// kreate: item Kind
        \\    items: []any,
        \\}
    ;
    const no_null = "null for a type that isn't optional";
    const cases = [_]struct { []const u8, []const u8 }{
        .{ ".plain = null, .list = [null, 1], .item = null", "" },
        .{ ".plain = 1, .items = [null]", no_null },
    };
    for (cases) |case| {
        try testing.expectEqualStrings(case[1], try reader.run(schema, case[0]));
    }
    const not_optional = "$ = A struct A { /// kreate: item Kind\n item: any }";
    try testing.expectEqualStrings(no_null, try reader.run(not_optional, ".item = null"));
}

test "nothing is written twice within a plain any" {
    var reader: TestReader = .{};
    const schema =
        \\$ = A
        \\
        \\struct A {
        \\    plain: ?any,
        \\    list: []any,
        \\    map: {:}any,
        \\    case: ?Case,
        \\
        \\    union Case { of: any }
        \\}
    ;
    const field = "field 'a' written twice";
    const key = "key \"a\" written twice";
    const cases = [_]struct { []const u8, []const u8 }{
        .{ ".plain = .{ .a = null, .b = .{ .a = [.a, .b(1)] } }, .list = [{}, .{}]", "" },
        .{ ".map = { \"a\": { \"a\": 1 }, \"b\": .{ .a = 1 } }, .case = .of(.of(null))", "" },
        .{ ".plain = .{ .a = 1, .b = 2, .a = 3 }", field },
        .{ ".plain = { \"a\": 1, \"a\": 1 }", key },
        .{ ".list = [1, .b([.{ .c = .{ .a = 1, .a = 1 } }])]", field },
        .{ ".map = { \"b\": [{ \"a\": 1, \"a\": 1 }] }", key },
        .{ ".map = { \"\\x61\": 1, \"b\": 1, \"a\": 1 }", key },
        .{ ".map = { \"\\\\x61\": 1, \"b\": 1, \"a\": 1 }", "" },
        .{ ".case = .of({ \"b\": .{ .a = 1, .a = 1 } })", field },
    };
    for (cases) |case| {
        try testing.expectEqualStrings(case[1], try reader.run(schema, case[0]));
    }
}

test "a schema that says so has every list written" {
    var reader: TestReader = .{};
    var schema = try schema_module.parse("$ = A struct A { list: []int }", .{
        .declarations = &reader.declarations,
        .members = &reader.members,
        .types = &reader.types,
    }, "test.ziggy-schema", true, &reader.diagnostic);
    schema.lists_optional = false;
    const document =
        try document_module.parse(".{}", &reader.nodes, "test.ziggy", &reader.diagnostic);
    const failure = check(&document, &schema, "test.ziggy", &reader.diagnostic);
    try testing.expectError(error.DocumentInvalid, failure);
}

test "every rule reports its own error" {
    var reader: TestReader = .{};
    const card = ".name = \"Wick\", .power = 1, .grows_into = .adder, .ability = .none";
    const moth = "{ \"moth\": .{ ";
    const end = " } }";
    const cases = [_]struct { []const u8, []const u8 }{
        .{
            moth ++ ".power = 1, .grows_into = .adder, .ability = .none" ++ end,
            "missing field 'name'",
        },
        .{ "{ \"moth\": .{ " ++ card ++ ", .cost = 1 } }", "Card has no field 'cost'" },
        .{ "{ \"moth\": .{ " ++ card ++ ", .power = 2 } }", "field 'power' written twice" },
        .{
            moth ++ "" ++ card ++ " }, \"moth\": .{ " ++ card ++ "" ++ end,
            "key \"moth\" written twice",
        },
        .{
            "{ \"if\": .{ " ++ card ++ " } }",
            "a key of CardKind names an item: an identifier, not a keyword",
        },
        .{
            moth ++ ".name = \"Wick the Moth\", .power = 1, .grows_into = .adder, " ++
                ".ability = .none" ++ end,
            "13 code points, the limit is 8",
        },
        .{
            moth ++ ".name = 1, .power = 1, .grows_into = .adder, .ability = .none" ++ end,
            "expected a string, found an int",
        },
        .{
            moth ++ ".name = \"W\", .power = 2147483648, .grows_into = .adder, " ++
                ".ability = .none" ++ end,
            "out of range for a whole number (32-bit signed)",
        },
        .{
            moth ++ ".name = \"W\", .power = 1, .grows_into = \"adder\", .ability = .none" ++ end,
            "expected an item ('.name') of CardKind",
        },
        .{
            moth ++ ".name = \"W\", .power = 1, .grows_into = .adder, .ability = .fly" ++ end,
            "Ability has no case 'fly'",
        },
        .{
            moth ++ ".name = \"W\", .power = 1, .grows_into = .adder, .ability = .burrow" ++ end,
            "the case 'burrow' carries a value: '.burrow(…)'",
        },
        .{
            moth ++ ".name = \"W\", .power = 1, .grows_into = .adder, .ability = .none(1)" ++ end,
            "the case 'none' carries nothing: '.none'",
        },
        .{
            moth ++ ".name = null, .power = 1, .grows_into = .adder, .ability = .none" ++ end,
            "null for a type that isn't optional",
        },
        .{ "{ \"moth\": .{ " ++ card ++ ", .weight = true } }", "expected a float, found a bool" },
        .{ "[1]", "expected a map, found an array" },
        .{ "// none yet", "expected a map, found an empty document" },
        .{ "{ \"moth\": 1 }", "expected a struct (Card), found an int" },
    };
    for (cases) |case| {
        const message = try reader.run(cards_schema, case[0]);
        if (!std.mem.eql(u8, case[1], message)) {
            std.debug.print("{s}\n  got: '{s}'\n", .{ case[0], message });
            return error.TestUnexpectedMessage;
        }
    }
}

test "a check finds the items a keyed map declares and the values that use them" {
    var reader: TestReader = .{};
    const schema = try schema_module.parse(cards_schema, .{
        .declarations = &reader.declarations,
        .members = &reader.members,
        .types = &reader.types,
    }, "test.ziggy-schema", true, &reader.diagnostic);
    const document = try document_module.parse(
        \\{
        \\    "moth": .{ .name = "Wick", .power = 1, .grows_into = .adder, .ability = .none },
        \\    "adder": .{ .name = "Adder", .power = 2, .grows_into = .moth, .ability = .none },
        \\}
    , &reader.nodes, "test.ziggy", &reader.diagnostic);
    var items: [256]StoryName = undefined;
    var found: Found = .{ .items = &items };
    try check_finding(&document, &schema, "test.ziggy", &reader.diagnostic, &found);
    const expected = [_]struct { @FieldType(StoryName, "kind"), []const u8 }{
        .{ .declared, "moth" },
        .{ .used, "adder" },
        .{ .declared, "adder" },
        .{ .used, "moth" },
    };
    try testing.expectEqual(expected.len, found.count);
    for (expected, found.list()) |want, item| {
        try testing.expectEqual(want[0], item.kind);
        try testing.expectEqualStrings(want[1], item.spelled(&document));
        try testing.expectEqualStrings("CardKind", item.enum_name);
    }
}

test "a check finds the plural texts, and none for a null" {
    var reader: TestReader = .{};
    const schema = try schema_module.parse(
        \\$ = {:}Card
        \\
        \\struct Card {
        \\    /// kreate: plural
        \\    plural: ?[]bytes,
        \\    deck: []bytes,
        \\}
    , .{
        .declarations = &reader.declarations,
        .members = &reader.members,
        .types = &reader.types,
    }, "test.ziggy-schema", true, &reader.diagnostic);
    const document = try document_module.parse(
        \\{
        \\    "moth": .{ .plural = ["moth", "moths"], .deck = ["wick"] },
        \\    "hare": .{ .plural = null, .deck = [] },
        \\    "owl": .{ .plural = [], .deck = [] },
        \\}
    , &reader.nodes, "test.ziggy", &reader.diagnostic);
    var names: [256]StoryName = undefined;
    var found: Found = .{ .items = &names };
    try check_finding(&document, &schema, "test.ziggy", &reader.diagnostic, &found);
    try testing.expectEqual(2, found.count);
    for (found.list(), [_]u32{ 2, 0 }) |name, forms| {
        try testing.expectEqual(.plural, name.kind);
        try testing.expectEqual(forms, document.node(name.node).child_count);
    }
}

test "a check finds the paths for the host: marked strings and the keys of marked maps" {
    var reader: TestReader = .{};
    const schema = try schema_module.parse(
        \\/// kreate: area
        \\$ = {:}Event
        \\
        \\struct Event {
        \\    weight: int,
        \\    /// kreate: character
        \\    voice: ?bytes,
        \\}
    , .{
        .declarations = &reader.declarations,
        .members = &reader.members,
        .types = &reader.types,
    }, "test.ziggy-schema", true, &reader.diagnostic);
    const document = try document_module.parse(
        \\{
        \\    "map.ferry": .{ .weight = 3, .voice = "ha\x72bour.pip" },
        \\    "toll": .{ .weight = 1, .voice = null },
        \\}
    , &reader.nodes, "test.ziggy", &reader.diagnostic);
    var names: [256]StoryName = undefined;
    var found: Found = .{ .items = &names };
    try check_finding(&document, &schema, "test.ziggy", &reader.diagnostic, &found);
    const expected = [_]struct { @FieldType(StoryName, "kind"), []const u8 }{
        .{ .area, "map.ferry" },
        .{ .character, "harbour.pip" },
        .{ .area, "toll" },
    };
    try testing.expectEqual(expected.len, found.count);
    var buffer: [limits.text_value_bytes_max]u8 = undefined;
    for (expected, found.list()) |want, name| {
        try testing.expectEqual(want[0], name.kind);
        try testing.expectEqualStrings(want[1], name.path_text(&document, &buffer));
    }
}
