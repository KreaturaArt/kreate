//! The lock file (line_lock.zig): written, read back, broken, and with git's conflicts.

const std = @import("std");
const testing = std.testing;
const kreate_data = @import("kreate_data");
const line_lock = @import("line_lock.zig");

const Id = line_lock.Id;
const Line = line_lock.Line;
const Lock = line_lock.Lock;

fn id(comptime spelled: []const u8) Id {
    return Id.of(spelled).?;
}

fn retired(comptime spelled: []const u8, owner: []const u8) Line {
    return .{ .id = id(spelled), .owner = owner, .place = 0, .fingerprint = 0, .state = .retired };
}

const lock: Lock = .{
    .lines = &.{
        .{ .id = id("7QTXN"), .owner = "", .place = 1, .fingerprint = 0x0bbaf431, .state = .ok },
        .{
            .id = id("K7Q2M"),
            .owner = "cast.@\"harbour.\\\n\x01wren\"",
            .place = 1,
            .fingerprint = 1,
            .state = .ok,
            .older = &.{ 2, 0xffffffff },
            .moved_from = "cast.é",
        },
        retired("00000", "pier.look"),
        retired("ZZZZZ", "pier.look"),
    },
    .declarations = &.{
        .{
            .id = id("F6N2C"),
            .path = "item.Moment.fireworks",
            .kind = .item,
            .handle = "fireworks",
            .state = .ok,
        },
        .{
            .id = id("K7Q2N"),
            .path = "market.gate",
            .kind = .prop,
            .handle = "Gate",
            .state = .retired,
        },
    },
    .sources = &.{
        .{ .path = "nouns.@\"a lamp\"", .fingerprint = 42 },
        .{ .path = "nouns.bell", .fingerprint = 0xffffffff },
    },
};

const written =
    \\// The story's line IDs (spec §10.2), written by `kreate lines`: never edit them.
    \\.lines = [
    \\
++ line_tag ++ line_cast ++ line_first ++ line_last ++
    \\],
    \\.declarations = [
    \\
++ declaration_item ++ declaration_prop ++
    \\],
    \\.sources = [
    \\
++ source_lamp ++ source_noun ++
    \\],
    \\
;

const source_lamp = "    .{ .path = \"nouns.@\\\"a lamp\\\"\", .fingerprint = \"0000002a\" },\n";
const source_noun = "    .{ .path = \"nouns.bell\", .fingerprint = \"ffffffff\" },\n";

const declaration_item = "    .{ .id = \"F6N2C\", .path = \"item.Moment.fireworks\", " ++
    ".kind = .item, .handle = \"fireworks\", .state = .ok },\n";
const declaration_prop = "    .{ .id = \"K7Q2N\", .path = \"market.gate\", " ++
    ".kind = .prop, .handle = \"Gate\", .state = .retired },\n";
const line_tag = "    .{ .id = \"7QTXN\", .owner = \"\", .place = 1, " ++
    ".fingerprint = \"0bbaf431\", .state = .ok, .older = [], .moved_from = null },\n";
const line_cast = "    .{ .id = \"K7Q2M\", " ++
    ".owner = \"cast.@\\\"harbour.\\\\\\n\\x01wren\\\"\", " ++
    ".place = 1, .fingerprint = \"00000001\", .state = .ok, " ++
    ".older = [\"00000002\", \"ffffffff\"], .moved_from = \"cast.é\" },\n";
const line_first = "    .{ .id = \"00000\", .owner = \"pier.look\", .place = null, " ++
    ".fingerprint = null, .state = .retired, .older = [], .moved_from = null },\n";
const line_last = "    .{ .id = \"ZZZZZ\", .owner = \"pier.look\", .place = null, " ++
    ".fingerprint = null, .state = .retired, .older = [], .moved_from = null },\n";

test "a lock is written one entry a line, and reads back the same" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var writer: std.Io.Writer.Allocating = .init(arena);
    try line_lock.write(&lock, &writer.writer);
    try testing.expectEqualStrings(written, writer.written());
    var diagnostic: kreate_data.Diagnostic = .{};
    const back = try line_lock.read(arena, writer.written(), &diagnostic);
    try testing.expectEqualDeep(lock, back);

    var empty: std.Io.Writer.Allocating = .init(arena);
    try line_lock.write(&.{}, &empty.writer);
    try testing.expectEqualDeep(Lock{}, try line_lock.read(arena, empty.written(), &diagnostic));
}

fn expect_broken(comptime entry: []const u8, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var diagnostic: kreate_data.Diagnostic = .{};
    const source = ".lines = [\n" ++ entry ++ "\n],\n.declarations = [],\n.sources = [],\n";
    const read = line_lock.read(arena_state.allocator(), source, &diagnostic);
    try testing.expectError(error.LockInvalid, read);
    try testing.expectEqualStrings("l10n/lines.ziggy", diagnostic.path);
    var buffer: [512]u8 = undefined;
    try testing.expectEqualStrings(expected, try std.fmt.bufPrint(&buffer, "{d}:{d}: {s}", .{
        diagnostic.line,
        diagnostic.column,
        diagnostic.message(),
    }));
}

test "a lock that was edited by hand says where it broke" {
    const tail = ", .older = [], .moved_from = null }";
    const ok = ", .state = .ok" ++ tail;
    try expect_broken(".{ .id = \"K7Q2M\" }", "2:1: missing field 'owner'");
    try expect_broken(".{ .id = \"K7Q2\", .owner = \"a\", .place = 1, " ++
        ".fingerprint = \"00000001\"" ++ ok, "2:11: 'K7Q2' is no line ID");
    try expect_broken(".{ .id = \"K7Q2U\", .owner = \"a\", .place = 1, " ++
        ".fingerprint = \"00000001\"" ++ ok, "2:11: 'K7Q2U' is no line ID");
    try expect_broken(".{ .id = \"K7Q2M\", .owner = \"a\", .place = 1, " ++
        ".fingerprint = \"0000000g\"" ++ ok, "2:11: 'K7Q2M' has a fingerprint that isn't " ++
        "eight hex digits");
    try expect_broken(".{ .id = \"K7Q2M\", .owner = \"a\", .place = null, " ++
        ".fingerprint = \"00000001\"" ++ ok, "2:11: 'K7Q2M' has a place and a fingerprint, " ++
        "or is retired");
    try expect_broken(".{ .id = \"K7Q2M\", .owner = \"a\", .place = 1, .fingerprint = null, " ++
        ".state = .retired" ++ tail, "2:11: 'K7Q2M' has a place and a fingerprint, or is retired");
    try expect_broken(".{ .id = \"K7Q2M\", .owner = \"a\", .place = 0, " ++
        ".fingerprint = \"00000001\"" ++ ok, "2:11: 'K7Q2M' has place 0: they count from 1");
    try expect_broken(".{ .id = \"K7Q2M\", .owner = \"a\", .place = 1, " ++
        ".fingerprint = \"00000001\", .state = .new" ++ tail, "2:81: State has no case 'new'");
}

test "an ID comes from its owner and its text, and the next attempt gives another" {
    const first: Id = .from_text("pier.look", &.{"Look."}, 0);
    try testing.expectEqualStrings("M4VSP", first.text());
    try testing.expect(first.eql(.from_text("pier.look", &.{"Look."}, 0)));
    try testing.expect(!first.eql(.from_text("pier.look", &.{"Look."}, 1)));
    try testing.expect(!first.eql(.from_text("pier.lool", &.{"Look."}, 0)));
    try testing.expect(!first.eql(.from_text("pier.look", &.{ "Look", "." }, 0)));
    try testing.expectEqual(null, Id.of("K7Q2MM"));
}

test "git's conflicts give the file of each side" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try testing.expectEqual(null, try line_lock.conflict_sides(arena, "a\n<<<<<<<b\n=======\n"));
    const source = "a\n<<<<<<< HEAD\nb\nc\n=======\nd\n>>>>>>> fair\ne\n" ++
        "<<<<<<< HEAD\r\n||||||| base\nf\n=======\ng\n>>>>>>> fair";
    const sides = (try line_lock.conflict_sides(arena, source)).?;
    try testing.expectEqualStrings("a\nb\nc\ne\n", sides[0]);
    try testing.expectEqualStrings("a\nd\ne\ng\n", sides[1]);
    const broken = [_][]const u8{
        "<<<<<<< HEAD\na\n",
        "<<<<<<< HEAD\na\n=======\nb\n",
        "a\n>>>>>>> fair\n",
        "<<<<<<< HEAD\n>>>>>>> fair\n",
        "<<<<<<< HEAD\n<<<<<<< HEAD\n",
        "<<<<<<< HEAD\n=======\n||||||| base\n>>>>>>> fair\n",
    };
    for (broken) |text| {
        try testing.expectError(error.ConflictBroken, line_lock.conflict_sides(arena, text));
    }
}
