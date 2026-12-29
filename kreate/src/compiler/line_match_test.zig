//! `kreate lines`' matching (line_match.zig, line_match_owners.zig,
//! line_match_declarations.zig): stories that change from one run to the next, and branches
//! that meet, by the rules of §10.2.1 to §10.2.7.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const kreate_data = @import("kreate_data");
const limits = @import("core").limits;
const line_lock = @import("line_lock.zig");
const line_match = @import("line_match.zig");
const memory_carver = @import("memory_carver.zig");
const story_files = @import("story_files.zig");
const story_import = @import("story_import.zig");
const story_link = @import("story_link.zig");
const story_linked = @import("story_linked.zig");
const translation_units = @import("translation_units.zig");

const Allocator = std.mem.Allocator;
const Entry = story_files.Entry;
const Id = line_lock.Id;
const Lock = line_lock.Lock;
const Units = translation_units.Units;
const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);

/// The units of the story of `entries`, which links.
fn units_of(arena: Allocator, entries: []const Entry) !Units {
    const import_bytes: usize = @intCast(story_import.memory_bytes(entries));
    const imported = try arena.create(story_import.Imported);
    imported.* = story_import.import(entries, try arena.alignedAlloc(u8, alignment, import_bytes));
    if (!imported.failed()) {
        const link_bytes: usize = @intCast(story_link.memory_bytes(imported));
        const linking = try arena.create(story_link.Linking);
        linking.* = story_link.link(imported, try arena.alignedAlloc(u8, alignment, link_bytes));
        if (linking.story) |*linked| {
            const files = imported.listing.files;
            return translation_units.collect(arena, files, linked, limits.translation_units_max);
        }
    }
    var buffer: [4096]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try imported.sink.write(&writer);
    std.debug.print("the test story doesn't link:\n{s}", .{writer.buffered()});
    return error.TestUnexpectedResult;
}

/// Matches `entries` with `versions`, and checks what holds of every match: the lock reads
/// back as it was written, and a second run changes nothing.
fn matched(
    arena: Allocator,
    entries: []const Entry,
    versions: []const Lock,
    minor: []const Id,
) !struct { Units, line_match.Result } {
    const units = try arena.create(Units);
    units.* = try units_of(arena, entries);
    const result = try line_match.match(arena, units, .{ .versions = versions, .minor = minor });
    const bytes = try bytes_of(arena, &result.lock);
    var diagnostic: kreate_data.Diagnostic = .{};
    const back = try line_lock.read(arena, bytes, &diagnostic);
    const again = try line_match.match(arena, units, .{ .versions = &.{back} });
    try testing.expectEqual(0, again.changes.len + again.moves.len + again.handles.len);
    try testing.expectEqualStrings(bytes, try bytes_of(arena, &again.lock));
    try testing.expectEqualDeep(result.unit_ids, again.unit_ids);
    return .{ units.*, result };
}

fn bytes_of(arena: Allocator, lock: *const Lock) ![]const u8 {
    var writer: std.Io.Writer.Allocating = .init(arena);
    try line_lock.write(lock, &writer.writer);
    return writer.written();
}

/// What a run told, then each live line: its ID, owner, place and text.
fn write_run(units: *const Units, result: *const line_match.Result, writer: *std.Io.Writer) !void {
    for (result.moves) |move| try writer.print("{s} moved to {s}\n", .{ move.from, move.to });
    for (result.changes) |change| {
        try writer.print("{s} {t} {s}\n", .{ change.id.text(), change.kind, change.path });
    }
    for (result.handles) |handle| {
        try writer.print("{s} handle {s} {s} {s}\n", .{
            handle.id.text(),
            handle.path,
            handle.from,
            handle.to,
        });
    }
    for (units.list, result.unit_ids) |*unit, id| {
        try writer.print("  {s} {s} {d} {s}\n", .{
            id.text(),
            unit.owner,
            unit.place,
            unit.forms[0],
        });
    }
}

/// Runs `kreate lines` on each story in turn, the first without a lock file.
fn expect_runs(stories: []const []const Entry, expected: []const u8) !void {
    assert(stories.len > 1);
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var writer: std.Io.Writer.Allocating = .init(arena);
    var lock: Lock = .{};
    for (stories, 0..) |entries, index| {
        const units, const result = try matched(arena, entries, &.{lock}, &.{});
        if (index > 1) try writer.writer.writeAll("\n");
        if (index > 0) try write_run(&units, &result, &writer.writer);
        lock = result.lock;
    }
    try testing.expectEqualStrings(expected, writer.written());
}

/// A story of one cue, `pier.look`, with a text line for each word of `words`.
inline fn cue(comptime words: []const u8) []const Entry {
    return story("pier", "look", words);
}

inline fn story(
    comptime area: []const u8,
    comptime name: []const u8,
    comptime words: []const u8,
) []const Entry {
    return comptime &.{.{ .path = "story.krt", .bytes = story_bytes(area, name, words) }};
}

fn story_bytes(
    comptime area: []const u8,
    comptime name: []const u8,
    comptime words: []const u8,
) []const u8 {
    var bytes: []const u8 = "area " ++ area ++ "\n    cue " ++ name ++ "\n";
    var lines = std.mem.splitScalar(u8, words, ' ');
    while (lines.next()) |word| bytes = bytes ++ "        | " ++ word ++ "\n";
    return bytes ++ "    end cue\nend area\n";
}

test "§10.2.2: an unchanged line and a moved one keep their IDs, and a new one gets one" {
    try expect_runs(&.{ cue("a b c d"), cue("a x b c d") },
        \\Z2HYE new pier.look
        \\  ZRV4Q pier.look 1 a
        \\  Z2HYE pier.look 2 x
        \\  9ZZ4J pier.look 3 b
        \\  JMD1B pier.look 4 c
        \\  8RRTK pier.look 5 d
        \\
    );
    try expect_runs(&.{ cue("a b c d"), cue("d a b c") },
        \\  8RRTK pier.look 1 d
        \\  ZRV4Q pier.look 2 a
        \\  9ZZ4J pier.look 3 b
        \\  JMD1B pier.look 4 c
        \\
    );
    try expect_runs(&.{ cue("a a b a"), cue("a b a a a") },
        \\754X2 new pier.look
        \\  ZRV4Q pier.look 1 a
        \\  9ZZ4J pier.look 2 b
        \\  C3E2T pier.look 3 a
        \\  754X2 pier.look 4 a
        \\  X381F pier.look 5 a
        \\
    );
}

test "§10.2.2: a line edited in place keeps its ID, one that may be another doesn't" {
    try expect_runs(&.{ cue("a b c d"), cue("a x c y") },
        \\9ZZ4J changed pier.look
        \\8RRTK changed pier.look
        \\  ZRV4Q pier.look 1 a
        \\  9ZZ4J pier.look 2 x
        \\  JMD1B pier.look 3 c
        \\  8RRTK pier.look 4 y
        \\
    );
    try expect_runs(&.{ cue("a b c"), cue("a x y c") },
        \\Z2HYE new pier.look
        \\C455A new pier.look
        \\9ZZ4J retired pier.look
        \\  ZRV4Q pier.look 1 a
        \\  Z2HYE pier.look 2 x
        \\  C455A pier.look 3 y
        \\  JMD1B pier.look 4 c
        \\
    );
    try expect_runs(&.{ cue("a b c d"), cue("c x a d") },
        \\Z2HYE new pier.look
        \\9ZZ4J retired pier.look
        \\  JMD1B pier.look 1 c
        \\  Z2HYE pier.look 2 x
        \\  ZRV4Q pier.look 3 a
        \\  8RRTK pier.look 4 d
        \\
    );
}

test "§10.2.2: a retired ID never returns, also for the same text" {
    try expect_runs(&.{ cue("a b"), cue("a"), cue("a b"), cue("a"), cue("a b") },
        \\9ZZ4J retired pier.look
        \\  ZRV4Q pier.look 1 a
        \\
        \\DH7S6 new pier.look
        \\  ZRV4Q pier.look 1 a
        \\  DH7S6 pier.look 2 b
        \\
        \\DH7S6 retired pier.look
        \\  ZRV4Q pier.look 1 a
        \\
        \\MT1KY new pier.look
        \\  ZRV4Q pier.look 1 a
        \\  MT1KY pier.look 2 b
        \\
    );
}

test "§10.2.3: an owner that moved keeps its IDs, with half of its lines at least" {
    try expect_runs(&.{ story("pier", "look", "a b c d"), story("quay", "look", "a x c y") },
        \\pier.look moved to quay.look
        \\9ZZ4J changed quay.look
        \\8RRTK changed quay.look
        \\  ZRV4Q quay.look 1 a
        \\  9ZZ4J quay.look 2 x
        \\  JMD1B quay.look 3 c
        \\  8RRTK quay.look 4 y
        \\
    );
    try expect_runs(&.{ story("pier", "look", "a b c"), story("quay", "look", "a x y") },
        \\B47FV new quay.look
        \\N1E1F new quay.look
        \\2E315 new quay.look
        \\ZRV4Q retired pier.look
        \\9ZZ4J retired pier.look
        \\JMD1B retired pier.look
        \\  B47FV quay.look 1 a
        \\  N1E1F quay.look 2 x
        \\  2E315 quay.look 3 y
        \\
    );
}

test "§10.2.3: of several new owners, the one whose name is the same" {
    const before = [_]Entry{.{ .path = "story.krt", .bytes =
        \\area pier
        \\    cue greet
        \\        | Hi.
        \\    end cue
        \\    cue part
        \\        | Hi.
        \\    end cue
        \\    cue stay
        \\        | Hi.
        \\    end cue
        \\end area
        \\
    }};
    const after = [_]Entry{.{ .path = "story.krt", .bytes =
        \\area quay
        \\    cue call
        \\        | Hi.
        \\    end cue
        \\    cue greet
        \\        | Hi.
        \\    end cue
        \\    cue part
        \\        | Hi.
        \\    end cue
        \\end area
        \\
    }};
    try expect_runs(&.{ &before, &after },
        \\pier.greet moved to quay.greet
        \\pier.part moved to quay.part
        \\pier.stay moved to quay.call
        \\  MAGXD quay.call 1 Hi.
        \\  PR4YD quay.greet 1 Hi.
        \\  VV6FY quay.part 1 Hi.
        \\
    );
}

test "§10.2.3: two owners that became one give it both their lines" {
    const before = [_]Entry{.{ .path = "story.krt", .bytes =
        \\area pier
        \\    cue greet
        \\        | Hi.
        \\        | You.
        \\    end cue
        \\    cue part
        \\        | Bye.
        \\    end cue
        \\end area
        \\
    }};
    try expect_runs(&.{ &before, cue("Hi. You. Bye.") },
        \\pier.greet moved to pier.look
        \\pier.part moved to pier.look
        \\  PR4YD pier.look 1 Hi.
        \\  APCSS pier.look 2 You.
        \\  H0NMW pier.look 3 Bye.
        \\
    );
}

const harbour =
    \\character wren
    \\    | Wren
    \\    actor "Wren"
    \\end character
    \\character nobody
    \\    |
    \\    actor "Nobody"
    \\end character
    \\actor gate "Gate"
    \\enum Moment: .found, .lost
    \\on happen(.found): finds
    \\area finds @event
    \\    cue find again
    \\        | Found.
    \\    end cue
    \\end area
    \\
;

inline fn harbour_with(comptime replaced: []const []const u8) []const Entry {
    return comptime &.{.{ .path = "story.krt", .bytes = harbour_bytes(replaced) }};
}

/// `harbour` with each other text of `replaced` in the place of the one before it.
fn harbour_bytes(comptime replaced: []const []const u8) []const u8 {
    assert(replaced.len % 2 == 0);
    @setEvalBranchQuota(100_000);
    var bytes: []const u8 = harbour;
    var index = 0;
    while (index < replaced.len) : (index += 2) {
        const start = std.mem.indexOf(u8, bytes, replaced[index]).?;
        bytes = bytes[0..start] ++ replaced[index + 1] ++ bytes[start + replaced[index].len ..];
    }
    return bytes;
}

fn expect_declarations(stories: []const []const Entry, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var writer: std.Io.Writer.Allocating = .init(arena);
    var lock: Lock = .{};
    for (stories, 0..) |entries, index| {
        _, const result = try matched(arena, entries, &.{lock}, &.{});
        lock = result.lock;
        if (index > 0) {
            try writer.writer.writeAll("\n");
            for (result.changes) |change| {
                try writer.writer.print("{s} {t} {s}\n", .{
                    change.id.text(),
                    change.kind,
                    change.path,
                });
            }
            for (result.handles) |handle| {
                try writer.writer.print("{s} handle {s} {s} {s}\n", .{
                    handle.id.text(),
                    handle.path,
                    handle.from,
                    handle.to,
                });
            }
        }
        for (lock.declarations) |declaration| {
            try writer.writer.print("  {s} {t} {s} {s} {t}\n", .{
                declaration.id.text(),
                declaration.kind,
                declaration.path,
                declaration.handle,
                declaration.state,
            });
        }
    }
    try testing.expectEqualStrings(expected, writer.written());
}

test "§10.2.5: declarations keep their IDs by path, then by handle, and tell a new handle" {
    try expect_declarations(&.{
        harbour_with(&.{}),
        harbour_with(&.{ "\"Wren\"", "\"Bird\"", "actor gate", "actor door", "| Wren", "| Rook" }),
        harbour_with(&.{ "actor gate \"Gate\"\n", "", ".lost", ".left" }),
    },
        \\  T0H98 prop gate Gate ok
        \\  PWNVE item item.Moment.found found ok
        \\  HTGBB item item.Moment.lost lost ok
        \\  F0W4B character nobody Nobody ok
        \\  2M6T6 character wren Wren ok
        \\
        \\2M6T6 changed wren
        \\2M6T6 handle wren Wren Bird
        \\  T0H98 prop door Gate ok
        \\  PWNVE item item.Moment.found found ok
        \\  HTGBB item item.Moment.lost lost ok
        \\  F0W4B character nobody Nobody ok
        \\  2M6T6 character wren Bird ok
        \\
        \\2M6T6 changed wren
        \\S4A9Z new item.Moment.left
        \\T0H98 retired door
        \\HTGBB retired item.Moment.lost
        \\2M6T6 handle wren Bird Wren
        \\  T0H98 prop door Gate retired
        \\  PWNVE item item.Moment.found found ok
        \\  S4A9Z item item.Moment.left left ok
        \\  HTGBB item item.Moment.lost lost retired
        \\  F0W4B character nobody Nobody ok
        \\  2M6T6 character wren Wren ok
        \\
    );
}

test "§10.2.5: a character's ID is its name line's, or its own without a name" {
    try expect_declarations(&.{
        harbour_with(&.{}),
        harbour_with(&.{ "| Wren", "|", "nobody\n    |", "nobody\n    | No One" }),
        harbour_with(&.{}),
    },
        \\  T0H98 prop gate Gate ok
        \\  PWNVE item item.Moment.found found ok
        \\  HTGBB item item.Moment.lost lost ok
        \\  F0W4B character nobody Nobody ok
        \\  2M6T6 character wren Wren ok
        \\
        \\W3VH1 new nobody
        \\2M6T6 retired wren
        \\DREPC new wren
        \\F0W4B retired nobody
        \\  T0H98 prop gate Gate ok
        \\  PWNVE item item.Moment.found found ok
        \\  HTGBB item item.Moment.lost lost ok
        \\  W3VH1 character nobody Nobody ok
        \\  F0W4B character nobody Nobody retired
        \\  DREPC character wren Wren ok
        \\  2M6T6 character wren Wren retired
        \\
        \\DT63E new wren
        \\W3VH1 retired nobody
        \\KAE5P new nobody
        \\DREPC retired wren
        \\  T0H98 prop gate Gate ok
        \\  PWNVE item item.Moment.found found ok
        \\  HTGBB item item.Moment.lost lost ok
        \\  KAE5P character nobody Nobody ok
        \\  F0W4B character nobody Nobody retired
        \\  W3VH1 character nobody Nobody retired
        \\  DT63E character wren Wren ok
        \\  2M6T6 character wren Wren retired
        \\  DREPC character wren Wren retired
        \\
    );
}

test "§10.2.6: '--minor' keeps the older texts that still count" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    _, const first = try matched(arena, cue("a b c"), &.{}, &.{});
    const id = first.unit_ids[1];
    const a_text = first.lock.lines[1].fingerprint;
    _, const second = try matched(arena, cue("a x c"), &.{first.lock}, &.{id});
    try testing.expectEqual(.minor, second.changes[0].kind);
    try testing.expectEqualSlices(u32, &.{a_text}, second.lock.lines[1].older);
    const x_text = second.lock.lines[1].fingerprint;
    // The one ID given twice is one edit.
    _, const third = try matched(arena, cue("a y c"), &.{second.lock}, &.{ id, id });
    try testing.expectEqualSlices(u32, &.{ a_text, x_text }, third.lock.lines[1].older);
    const y_text = third.lock.lines[1].fingerprint;
    // Back to an older text: that is the current one, and counts once.
    _, const fourth = try matched(arena, cue("a b c"), &.{third.lock}, &.{id});
    try testing.expectEqualSlices(u32, &.{ x_text, y_text }, fourth.lock.lines[1].older);
    // An edit that isn't minor: none of them counts any more.
    _, const fifth = try matched(arena, cue("a z c"), &.{fourth.lock}, &.{});
    try testing.expectEqual(.changed, fifth.changes[0].kind);
    try testing.expectEqual(0, fifth.lock.lines[1].older.len);

    const units = try units_of(arena, cue("a z c"));
    var not_changed: Id = undefined;
    try testing.expectError(error.NotChanged, line_match.match(arena, &units, .{
        .versions = &.{fifth.lock},
        .minor = &.{id},
        .not_changed = &not_changed,
    }));
    try testing.expect(id.eql(not_changed));
}

/// Two branches from the same story, and the story once they are merged.
fn expect_merge(
    base: []const Entry,
    ours: []const Entry,
    theirs: []const Entry,
    merged: []const Entry,
    expected: []const u8,
) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    _, const first = try matched(arena, base, &.{}, &.{});
    _, const our_result = try matched(arena, ours, &.{first.lock}, &.{});
    _, const their_result = try matched(arena, theirs, &.{first.lock}, &.{});
    const versions = [_]Lock{ our_result.lock, their_result.lock };
    const units, const result = try matched(arena, merged, &versions, &.{});
    var writer: std.Io.Writer.Allocating = .init(arena);
    try write_run(&units, &result, &writer.writer);
    try testing.expectEqualStrings(expected, writer.written());
    // Every line either side knew keeps the ID it had there.
    for (result.lock.lines) |line| {
        try testing.expect(has_line(&versions[0], line.id) or has_line(&versions[1], line.id));
    }
}

fn has_line(lock: *const Lock, id: Id) bool {
    for (lock.lines) |line| if (line.id.eql(id)) return true;
    return false;
}

test "§10.2.7: two branches that added, edited, moved and removed lines" {
    try expect_merge(cue("a b c d"), cue("a x b c d"), cue("a b c d y"), cue("a x b c d y"),
        \\  ZRV4Q pier.look 1 a
        \\  Z2HYE pier.look 2 x
        \\  9ZZ4J pier.look 3 b
        \\  JMD1B pier.look 4 c
        \\  8RRTK pier.look 5 d
        \\  C455A pier.look 6 y
        \\
    );
    // An edit on each side.
    try expect_merge(cue("a b c d"), cue("a x c d"), cue("a b y d"), cue("a x y d"),
        \\  ZRV4Q pier.look 1 a
        \\  9ZZ4J pier.look 2 x
        \\  JMD1B pier.look 3 y
        \\  8RRTK pier.look 4 d
        \\
    );
    // The same line added on both.
    try expect_merge(cue("a b"), cue("a x b"), cue("a x b"), cue("a x b"),
        \\  ZRV4Q pier.look 1 a
        \\  Z2HYE pier.look 2 x
        \\  9ZZ4J pier.look 3 b
        \\
    );
    // Removed on one side, edited on the other, and the edit was kept.
    try expect_merge(cue("a b c"), cue("a c"), cue("a x c"), cue("a x c"),
        \\  ZRV4Q pier.look 1 a
        \\  9ZZ4J pier.look 2 x
        \\  JMD1B pier.look 3 c
        \\
    );
    // The owner moved on one side, and got a line on the other.
    const moved = story("quay", "look", "a b c");
    const both = story("quay", "look", "a b c d");
    try expect_merge(cue("a b c"), moved, cue("a b c d"), both,
        \\pier.look moved to quay.look
        \\  ZRV4Q quay.look 1 a
        \\  9ZZ4J quay.look 2 b
        \\  JMD1B quay.look 3 c
        \\  8RRTK quay.look 4 d
        \\
    );
}

test "a lock file that git merged on its own may hold an ID twice" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    _, const first = try matched(arena, cue("a b"), &.{}, &.{});
    const twice = try std.mem.concat(arena, line_lock.Line, &.{
        first.lock.lines,
        first.lock.lines,
    });
    const lock: Lock = .{ .lines = twice };
    _, const result = try matched(arena, cue("a b x y"), &.{lock}, &.{});
    try testing.expectEqualSlices(Id, first.unit_ids, result.unit_ids[0..2]);
    try testing.expectEqual(4, result.lock.lines.len);
    try testing.expectEqual(2, result.changes.len);
}

/// Units made without a story, for what a match does with any of them.
const Random = struct {
    arena: Allocator,
    random: std.Random,

    /// Owners among eight, each with up to `lines_max` lines of up to `words` texts.
    fn units(source: Random, linked: *const story_linked.Linked, lines_max: u32) !Units {
        var list: std.ArrayList(translation_units.Unit) = .empty;
        for ("abcdefgh") |owner| {
            if (source.random.uintLessThan(u32, 3) == 0) continue;
            const path = try std.fmt.allocPrint(source.arena, "area.{c}", .{owner});
            const count = 1 + source.random.uintLessThan(u32, lines_max);
            for (1..count + 1) |place| {
                const forms = try source.arena.alloc([]const u8, 1);
                const word = source.random.uintLessThan(u32, 2 * lines_max);
                forms[0] = try std.fmt.allocPrint(source.arena, "word {d}", .{word});
                try list.append(source.arena, .{
                    .owner = path,
                    .place = @intCast(place),
                    .owner_units = count,
                    .kind = .text,
                    .forms = forms,
                    .fingerprint = translation_units.fingerprint_of(forms),
                    .at = .{ .file = 0, .line = @intCast(list.items.len + 1), .column = 1 },
                });
            }
        }
        return .{
            .linked = linked,
            .list = list.items,
            .character_units = &.{},
            .declarations = &.{},
        };
    }
};

/// What holds of every match: no ID is given twice, none that was retired is live again, and
/// each owner that stays keeps as many of its texts' IDs as it can.
fn expect_sound(units: *const Units, before: *const Lock, result: *const line_match.Result) !void {
    const after = result.lock.lines;
    for (after, 0..) |line, index| {
        for (after[index + 1 ..]) |other| try testing.expect(!line.id.eql(other.id));
    }
    for (before.lines) |line| {
        const now = for (after) |other| {
            if (other.id.eql(line.id)) break other;
        } else return error.TestUnexpectedResult;
        if (line.state == .retired) try testing.expectEqual(.retired, now.state);
    }
    for (units.list, result.unit_ids) |*unit, id| {
        const has_own = for (before.lines) |line| {
            if (line.id.eql(id)) break true;
        } else false;
        if (has_own) continue;
        // A new line: every line of the same text that its owner had is another unit now.
        for (before.lines) |line| {
            if (line.state == .retired or line.fingerprint != unit.fingerprint) continue;
            if (!std.mem.eql(u8, line.owner, unit.owner)) continue;
            const now = for (after) |other| {
                if (other.id.eql(line.id)) break other;
            } else unreachable;
            try testing.expectEqual(.ok, now.state);
        }
    }
}

test "any run after any other is sound, and so is a merge" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var prng: std.Random.DefaultPrng = .init(525);
    // Nothing of a unit made here is looked up in a story.
    const linked: story_linked.Linked = undefined;
    for (0..200) |_| {
        _ = arena_state.reset(.retain_capacity);
        const arena = arena_state.allocator();
        const source: Random = .{ .arena = arena, .random = prng.random() };
        var lock: Lock = .{};
        var earlier: Lock = .{};
        for (0..6) |_| {
            const units = try source.units(&linked, 6);
            const result = try line_match.match(arena, &units, .{ .versions = &.{lock} });
            try expect_sound(&units, &lock, &result);
            const again = try line_match.match(arena, &units, .{ .versions = &.{result.lock} });
            try testing.expectEqualDeep(result.lock, again.lock);
            const merge = [_]Lock{ lock, earlier };
            const merged = try line_match.match(arena, &units, .{ .versions = &merge });
            for (merged.lock.lines, 0..) |line, index| {
                for (merged.lock.lines[index + 1 ..]) |other| {
                    try testing.expect(!line.id.eql(other.id));
                }
            }
            earlier = lock;
            lock = result.lock;
        }
    }
}
