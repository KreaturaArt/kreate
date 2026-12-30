//! kreate's markers (spec §3.6.3): a doc comment's first line, exactly `/// kreate: KIND`,
//! `/// kreate: text N` or `plural N`, `/// kreate: enum NAME` or `item NAME`, or
//! `/// kreate: template NAME` or `template NAME N`. `read_line` reads one line; `check` checks
//! where each marker stands once names are resolved.

const std = @import("std");
const assert = std.debug.assert;
const schema_module = @import("schema.zig");
const Schema = schema_module.Schema;
const Marker = schema_module.Marker;
const MarkerKind = schema_module.MarkerKind;
const Diagnostic = @import("diagnostic.zig").Diagnostic;

pub const LineError = error{
    UnknownKind,
    Malformed,
    ArgumentNotTaken,
    NameMissing,
    NearMiss,
};

pub fn message(err: LineError) []const u8 {
    return switch (err) {
        error.UnknownKind => "unknown marker kind: the kinds are text, area, character, " ++
            "plural, enum, item and template",
        error.Malformed => "a marker is exactly '/// kreate: KIND', with one argument at most, " ++
            "or 'template NAME LIMIT'",
        error.ArgumentNotTaken => "only text, plural and template take a limit, and enum, item " ++
            "and template a name",
        error.NameMissing => "'kreate: item' needs an enum's name, and 'kreate: template' a " ++
            "struct's",
        error.NearMiss => "this doc line comes close to a marker: write '/// kreate: KIND'",
    };
}

const prefix = "kreate:";

/// The marker on a `///` line, null for an ordinary doc line, or an error for a line that
/// is or looks like a broken marker.
pub fn read_line(line: []const u8, offset: u32) LineError!?Marker {
    assert(std.mem.startsWith(u8, line, "///"));
    const text = std.mem.trimStart(u8, line[3..], " ");
    if (!std.mem.startsWith(u8, text, prefix)) {
        if (is_near_miss(text)) return error.NearMiss;
        return null;
    }
    const rest = text[prefix.len..];
    if (rest.len < 2 or rest[0] != ' ' or rest[1] == ' ') return error.Malformed;
    var words = std.mem.splitScalar(u8, std.mem.trimEnd(u8, rest[1..], " \r"), ' ');
    const kind_word = words.first();
    const argument = words.next();
    const limit_word = words.next();
    if (words.next() != null) return error.Malformed;
    if (argument) |word| {
        if (word.len == 0) return error.Malformed;
    }
    const kind = std.meta.stringToEnum(MarkerKind, kind_word) orelse return error.UnknownKind;
    if (limit_word != null and kind != .template) return error.Malformed;
    if (kind == .none) return error.UnknownKind;
    var marker: Marker = .{ .kind = kind, .start = offset };
    switch (kind) {
        .text, .plural => if (argument) |word| {
            marker.limit = try read_limit(word);
        },
        .template => {
            marker.name = argument orelse return error.NameMissing;
            if (!is_identifier(marker.name)) return error.Malformed;
            if (limit_word) |word| marker.limit = try read_limit(word);
        },
        .@"enum", .item => if (argument) |word| {
            if (!is_identifier(word)) return error.Malformed;
            marker.name = word;
        } else if (kind == .item) return error.NameMissing,
        .area, .character => if (argument != null) return error.ArgumentNotTaken,
        .none => unreachable,
    }
    return marker;
}

fn read_limit(word: []const u8) LineError!u32 {
    const limit = std.fmt.parseInt(u32, word, 10) catch return error.Malformed;
    return if (limit == 0) error.Malformed else limit;
}

/// A first word close to `kreate` without being a marker: `kraete:`, `kreate text`.
fn is_near_miss(text: []const u8) bool {
    var length: u32 = 0;
    while (length < text.len and length < 16) : (length += 1) {
        const byte = text[length];
        if (byte == ':' or byte == ' ') break;
    }
    const word = text[0..length];
    const colon = length < text.len and text[length] == ':';
    if (std.ascii.eqlIgnoreCase(word, "kreate")) return true;
    return colon and edit_distance(word, "kreate") <= 2;
}

/// Levenshtein distance between two words of at most 16 bytes, ignoring case.
fn edit_distance(a: []const u8, b: []const u8) u32 {
    if (a.len > 16 or b.len > 16) return 16;
    var previous: [17]u32 = undefined;
    var current: [17]u32 = undefined;
    for (0..b.len + 1) |j| previous[j] = @intCast(j);
    for (a, 0..) |byte_a, i| {
        current[0] = @intCast(i + 1);
        for (b, 0..) |byte_b, j| {
            const same = std.ascii.toLower(byte_a) == std.ascii.toLower(byte_b);
            const substitute = previous[j] + @intFromBool(!same);
            current[j + 1] = @min(substitute, @min(previous[j + 1], current[j]) + 1);
        }
        previous = current;
    }
    assert(previous[b.len] <= 16);
    return previous[b.len];
}

fn is_identifier(word: []const u8) bool {
    assert(word.len <= std.math.maxInt(u32));
    if (word.len == 0 or std.ascii.isDigit(word[0])) return false;
    for (word) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_') return false;
    }
    return true;
}

/// Where each marker stands: the root, fields, and unions (§3.6.3's table).
pub fn check(
    schema: *const Schema,
    path: []const u8,
    has_document: bool,
    diagnostic: *Diagnostic,
) error{SchemaInvalid}!void {
    assert(schema.root_type < schema.types.len);
    const checker: Checker = .{ .schema = schema, .path = path, .diagnostic = diagnostic };
    if (schema.root_marker.kind != .none) {
        try checker.check_on_type(schema.root_marker, schema.root_type, "the root");
    }
    for (schema.declarations, 0..) |declaration, index| {
        const marker = declaration.marker;
        if (declaration.kind == .@"struct" and marker.kind != .none) {
            return checker.fail(
                marker.start,
                "a marker stands on a field, a union or the root",
                .{},
            );
        }
        const is_enum = declaration.kind == .@"union" and marker.kind == .@"enum";
        if (declaration.kind == .@"union" and marker.kind != .none and !is_enum) {
            return checker.fail(marker.start, "only 'kreate: enum' stands on a union", .{});
        }
        if (is_enum and marker.name.len > 0) {
            return checker.fail(marker.start, "a union is its own enum: write 'kreate: enum'", .{});
        }
        try checker.check_members(@intCast(index), is_enum, has_document);
    }
}

const Checker = struct {
    schema: *const Schema,
    path: []const u8,
    diagnostic: *Diagnostic,

    fn check_members(
        checker: *const Checker,
        declaration: u32,
        is_enum: bool,
        has_document: bool,
    ) error{SchemaInvalid}!void {
        const schema = checker.schema;
        assert(declaration < schema.declarations.len);
        const kind = schema.declarations[declaration].kind;
        for (schema.members_of(declaration)) |member| {
            if (kind == .@"union" and member.marker.kind != .none) {
                return checker.fail(
                    member.marker.start,
                    "a marker can't stand on a union's case",
                    .{},
                );
            }
            if (kind == .@"struct" and member.marker.kind != .none) {
                try checker.check_on_type(member.marker, member.type, "this field");
            }
            if (!is_enum or member.type == schema_module.none) continue;
            if (has_document) {
                return checker.fail(
                    member.name_start,
                    "a case carries data only in an enum schema",
                    .{},
                );
            }
            const payload = schema.types[member.type];
            const is_struct = payload.tag == .named and !payload.optional and
                schema.declarations[payload.child].kind == .@"struct";
            if (!is_struct) {
                return checker.fail(
                    member.name_start,
                    "a marked union's case carries a struct",
                    .{},
                );
            }
        }
    }

    fn check_on_type(
        checker: *const Checker,
        marker: Marker,
        type_index: u32,
        comptime place: []const u8,
    ) error{SchemaInvalid}!void {
        const types = checker.schema.types;
        assert(marker.kind != .none);
        const found = types[type_index];
        const element = if (found.tag == .slice) types[found.child] else found;
        const is_root = comptime std.mem.eql(u8, place, "the root");
        const fits = (!is_root or found.tag == .map) and switch (marker.kind) {
            .text, .template => found.tag == .bytes,
            .area, .character => found.tag == .bytes or found.tag == .map,
            .plural => found.tag == .slice and element.tag == .bytes and !element.optional,
            .@"enum" => found.tag == .map and marker.name.len > 0,
            .item => found.tag == .any or (found.tag == .slice and element.tag == .any),
            .none => unreachable,
        };
        if (!fits) {
            return checker.fail(marker.start, "'kreate: {t}' can't stand on " ++ place, .{
                marker.kind,
            });
        }
    }

    fn fail(
        checker: *const Checker,
        offset: u32,
        comptime format: []const u8,
        arguments: anytype,
    ) error{SchemaInvalid} {
        checker.diagnostic.set(checker.path, checker.schema.source, offset, format, arguments);
        return error.SchemaInvalid;
    }
};

test "read_line reads markers and refuses broken ones" {
    const text = (try read_line("/// kreate: text 16", 0)).?;
    try std.testing.expectEqual(MarkerKind.text, text.kind);
    try std.testing.expectEqual(@as(u32, 16), text.limit);
    const item = (try read_line("/// kreate: item CardKind", 0)).?;
    try std.testing.expectEqualStrings("CardKind", item.name);
    const template = (try read_line("/// kreate: template CardText 80", 0)).?;
    try std.testing.expectEqual(MarkerKind.template, template.kind);
    try std.testing.expectEqualStrings("CardText", template.name);
    try std.testing.expectEqual(80, template.limit);
    const unlimited = (try read_line("/// kreate: template CardText", 0)).?;
    try std.testing.expectEqual(0, unlimited.limit);
    try std.testing.expectError(error.NameMissing, read_line("/// kreate: template", 0));
    for ([_][]const u8{ "80", "CardText 0", "CardText x", "CardText 8 0", "CardText  8" }) |bad| {
        var buffer: [64]u8 = undefined;
        const line = try std.fmt.bufPrint(&buffer, "/// kreate: template {s}", .{bad});
        try std.testing.expectError(error.Malformed, read_line(line, 0));
    }
    try std.testing.expectError(error.UnknownKind, read_line("/// kreate: tempalte T", 0));
    try std.testing.expectError(error.Malformed, read_line("/// kreate: item A 3", 0));
    try std.testing.expectEqual(@as(?Marker, null), try read_line("/// The name on the card.", 0));
    try std.testing.expectEqual(@as(?Marker, null), try read_line("/// Create a card.", 0));
    try std.testing.expectError(error.NearMiss, read_line("/// kraete: text", 0));
    try std.testing.expectError(error.NearMiss, read_line("/// kreate text", 0));
    try std.testing.expectError(error.UnknownKind, read_line("/// kreate: txet", 0));
    try std.testing.expectError(error.Malformed, read_line("/// kreate:text", 0));
    try std.testing.expectError(error.Malformed, read_line("/// kreate: text 0", 0));
    try std.testing.expectError(error.ArgumentNotTaken, read_line("/// kreate: area x", 0));
    try std.testing.expectError(error.NameMissing, read_line("/// kreate: item", 0));
}
