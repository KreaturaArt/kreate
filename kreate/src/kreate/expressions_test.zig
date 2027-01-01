//! Expressions asked of a story that plays (expressions.zig, spec §11.4.6): each condition of
//! the samples gives what the story's own code gives, and each kind of value, place and error.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const runtime = @import("runtime");
const expressions_module = @import("expressions.zig");
const kreate_testing = @import("testing.zig");
const link_module = @import("link.zig");
const rows = @import("rows.zig");
const story_module = @import("story.zig");

const Expressions = expressions_module.Expressions;
const Heap = runtime.values.Heap;
const Story = story_module.Story;
const none = expressions_module.none;

/// What the story's own code `code` and the expression `index` give, or the errors they meet,
/// are the same.
fn expect_same(
    expressions: *Expressions,
    story: *Story,
    index: u32,
    code: compiler.unit.unit_tables.CodeRange,
) !void {
    var own_buffer: [1024]u8 = undefined;
    var own: std.Io.Writer = .fixed(&own_buffer);
    const top = story.run.heap.top;
    defer story.run.heap.top = top;
    if (rows.evaluate_values(story, null, code)) |found| {
        try expressions_module.write_value(story, &own, found[0], &story.run.heap);
    } else |failure| try own.print("{t}", .{failure});
    var asked_buffer: [1024]u8 = undefined;
    var asked: std.Io.Writer = .fixed(&asked_buffer);
    var words: [1024]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    if (expressions.value(story, index, &heap)) |found| {
        try expressions_module.write_value(story, &asked, found, &heap);
    } else |failure| try asked.print("{t}", .{failure});
    try testing.expectEqualStrings(own.buffered(), asked.buffered());
}

/// The conditions of the cues of the sample at `path`, asked in their areas; how many.
fn compare_conditions(samples: std.Io.Dir, path: []const u8) !u32 {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const entries = try compiler.story_walk.walk(testing.io, arena, samples, path);
    const linking = try kreate_testing.linking_of(arena, entries);
    const linked = linking.linked.?;
    const story = try kreate_testing.story_of(arena, linked, .{});
    var expressions: Expressions = .init(testing.allocator);
    defer expressions.deinit();
    const tables = &linked.tables;
    var compared: u32 = 0;
    for (tables.areas, 0..) |area, record| {
        var texts: std.ArrayList([]const u8) = .empty;
        var codes: std.ArrayList(compiler.unit.unit_tables.CodeRange) = .empty;
        for (tables.cues[area.cues.start..][0..area.cues.count]) |cue| {
            const conditions = tables.conditions[cue.conditions.start..][0..cue.conditions.count];
            for (conditions) |condition| {
                if (texts.items.len == expressions_module.count_max) break;
                const position = linked.positions[condition.position.to_int()];
                const file = tables.areas[record].declaration.to_int();
                const source = linking.imported.listing.files[
                    linked.tree.declarations[file].file
                ].bytes[position.offset..];
                const line = source[0..std.mem.indexOfScalar(u8, source, '\n').?];
                const word = std.mem.indexOfScalar(u8, line, ' ').?;
                try texts.append(arena, line[word + 1 ..]);
                try codes.append(arena, condition.code);
            }
        }
        // A visit gives the area's variables their values.
        story.state.area = @intCast(record);
        try expressions.link(story, linking.imported, @intCast(record), texts.items);
        for (codes.items, 0..) |code, index| {
            try testing.expectEqual(null, expressions.refusal(@intCast(index)));
            try expect_same(&expressions, story, @intCast(index), code);
            compared += 1;
        }
    }
    return compared;
}

test "a condition of a sample, asked as an expression, gives what the cue's own gives" {
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    var compared: u32 = 0;
    for (compiler.sample_testing.sample_stories) |sample| {
        const path, _ = sample;
        compared += try compare_conditions(samples, path);
    }
    try testing.expect(compared >= 30);
}

/// Links `texts` in the area at `area`, or at the root for null, and writes what each gives:
/// its value, `1: why` for one that doesn't check, or what its run-time error says.
fn write_asked(
    expressions: *Expressions,
    story: *Story,
    imported: *const compiler.story_import.Imported,
    area: ?[]const u8,
    texts: []const []const u8,
    out: *std.Io.Writer,
) !void {
    const place = if (area) |path| story.find_area(path).? else none;
    try expressions.link(story, imported, place, texts);
    var words: [1024]u64 = undefined;
    for (texts, 0..) |_, index| {
        var heap: Heap = .{ .words = &words };
        if (expressions.refusal(@intCast(index))) |refusal| {
            try out.print("{d}: {s}\n", .{ refusal.column, refusal.message });
            continue;
        }
        if (expressions.value(story, @intCast(index), &heap)) |value| {
            try expressions_module.write_value(story, out, value, &heap);
        } else |failure| try out.writeAll(expressions_module.failure_text(failure));
        try out.writeByte('\n');
    }
}

/// The sample story `cabin` and its link.
const Cabin = struct {
    story: *Story,
    imported: *const compiler.story_import.Imported,

    fn open(arena: std.mem.Allocator, host: story_module.Host) !Cabin {
        var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
        defer samples.close(testing.io);
        const entries = try compiler.story_walk.walk(testing.io, arena, samples, "cabin");
        const linking = try kreate_testing.linking_of(arena, entries);
        const story = try kreate_testing.story_of(arena, linking.linked.?, host);
        return .{ .story = story, .imported = linking.imported };
    }
};

test "each kind of value, and each kind of mistake, which keeps no other from its value" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cabin: Cabin = try .open(arena, .{});
    var expressions: Expressions = .init(testing.allocator);
    defer expressions.deinit();
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "1 + 2 * 3 // a comment", "7" },
        .{ "7 / 2.0", "3.5" },
        .{ "\"a \\\"b\\\"\" + 1", "\"a \\\"b\\\"1\"" },
        .{ "true and not false", "true" },
        .{ ".hare + .moth", ".moth + .hare" },
        .{ "[]", "[]" },
        .{ "deaths", "0" },
        .{ "@times(wick_talks)", "0" },
        .{ "wick_talks", "false" },
        .{ "candles_left", "2" },
        .{ "cards.hare.power", "1" },
        .{ "cards.hare.voice", "1: 'voice' is a path for the host, not a value" },
        .{ "@field(cards, chosen, \"name\")", "\"Wick\"" },
        .{ "card_count(.hare, 2)", "\"2 hares\"" },
        .{ "7 / deaths", "it divides by zero" },
        .{ "@random(1, 6)", expressions_module.failure_text(error.DrawRefused) },
        .{ "7 / 0", "1: '/' divides by zero" },
        .{ "dethas", "1: 'dethas' is not declared: did you mean 'deaths'?" },
        .{ "\"ä\" + nothing_there", "7: 'nothing_there' is not declared" },
        .{ "", "1: an expression is missing" },
        .{ "1 +", "4: expected an expression" },
        .{ "1 2", "3: the expression ends before this" },
        .{ "| a", "1: a text line is no expression: write a text in quotes" },
        .{ "if 1: 2", "1: expected an expression" },
        .{ "{~a|b}", "1: this byte starts no token" },
        .{ "deaths\ndeaths", "1: an expression stands on one line" },
    };
    var texts: [cases.len][]const u8 = undefined;
    var expected: std.Io.Writer.Allocating = .init(arena);
    for (&texts, cases) |*text, case| {
        text.* = case[0];
        try expected.writer.print("{s}\n", .{case[1]});
    }
    var out: std.Io.Writer.Allocating = .init(arena);
    try write_asked(&expressions, cabin.story, cabin.imported, null, &texts, &out.writer);
    try testing.expectEqualStrings(expected.written(), out.written());
    const too_long: [expressions_module.bytes_max + 1]u8 = @splat('1');
    try expressions.link(cabin.story, cabin.imported, none, &.{&too_long});
    try testing.expect(expressions.refusal(0) != null);
}

/// The host of a story with one extern function, which gives how often it was asked.
fn count_asked(
    context: ?*anyopaque,
    _: u32,
    _: []const runtime.values.Value,
    _: *Heap,
) runtime.evaluate.Error!?runtime.values.Value {
    const count: *i32 = @ptrCast(@alignCast(context.?));
    count.* += 1;
    return .{ .whole = count.* };
}

fn binds_all(_: ?*anyopaque, _: u32) bool {
    return true;
}

test "an expression reads the story as it stands, from its place, and changes nothing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\extern function asked = 0
        \\var coins = 1
        \\area stall
        \\var spent = coins + 1
        \\cue first
        \\    | One.
        \\    coins = 5
        \\    do ? Two
        \\        | Two.
        \\end cue
        \\end area
        \\
    ;
    const linking = try kreate_testing.linking_of(arena, &.{
        .{ .path = "story.krt", .bytes = source },
    });
    var asked_count: i32 = 0;
    const story = try kreate_testing.story_of(arena, linking.linked.?, .{
        .context = &asked_count,
        .binds_function = binds_all,
        .call_function = count_asked,
    });
    var expressions: Expressions = .init(testing.allocator);
    defer expressions.deinit();
    var out: std.Io.Writer.Allocating = .init(arena);
    const texts = [_][]const u8{ "spent", "stall.spent", "first", "coins", "asked" };
    const imported = linking.imported;
    try write_asked(&expressions, story, imported, "stall", &texts, &out.writer);
    try testing.expectEqualStrings(
        \\the area wasn't visited yet, so its variable has no value
        \\the area wasn't visited yet, so its variable has no value
        \\false
        \\1
        \\1
        \\
    , out.written());
    var start_words: [1]u64 = undefined;
    const no_settings: Heap = .{ .words = &start_words };
    try story.start(story.find_area("stall").?, &.{}, &no_settings);
    _ = try story.step();
    const hash = try story.state_hash();
    out.clearRetainingCapacity();
    var words: [64]u64 = undefined;
    for ([_][]const u8{ "2", "2", "true", "5", "2" }, 0..) |expected, index| {
        // The link stands: only its values are read again.
        var heap: Heap = .{ .words = &words };
        const value = try expressions.value(story, @intCast(index), &heap);
        out.clearRetainingCapacity();
        try expressions_module.write_value(story, &out.writer, value, &heap);
        try testing.expectEqualStrings(expected, out.written());
    }
    try testing.expectEqual(hash, try story.state_hash());
    try testing.expectEqual(2, asked_count);
    // From the root an area's names are reached by its path alone.
    out.clearRetainingCapacity();
    try write_asked(&expressions, story, imported, null, texts[0..2], &out.writer);
    try testing.expectEqualStrings("1: 'spent' is not declared\n2\n", out.written());
}

test "an expression that a change of the story breaks has its value again once it mends" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var expressions: Expressions = .init(testing.allocator);
    defer expressions.deinit();
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "var coins = 3\n", "4\n" },
        .{ "var coin = 3\n", "1: 'coins' is not declared: did you mean 'coin'?\n" },
        .{ "var coins = \"a\"\n", "\"a1\"\n" },
    };
    for (cases) |case| {
        const source, const expected = case;
        const linking = try kreate_testing.linking_of(arena, &.{
            .{ .path = "story.krt", .bytes = source },
        });
        const story = try kreate_testing.story_of(arena, linking.linked.?, .{});
        var out: std.Io.Writer.Allocating = .init(arena);
        const imported = linking.imported;
        try write_asked(&expressions, story, imported, null, &.{"coins + 1"}, &out.writer);
        try testing.expectEqualStrings(expected, out.written());
    }
}

test "a data file's value is shown as the story reads it, a replacement too" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cabin: Cabin = try .open(arena, .{});
    const story = cabin.story;
    var expressions: Expressions = .init(testing.allocator);
    defer expressions.deinit();
    const texts = [_][]const u8{ "cards.hare.power", "cards.hare" };
    var before: std.Io.Writer.Allocating = .init(arena);
    try write_asked(&expressions, story, cabin.imported, null, &texts, &before.writer);
    try testing.expectStringStartsWith(before.written(), "1\n.{ .name = \"Hare\", .flavor");
    const shipped = story.documents[0].?.document.source;
    const changed = try std.mem.replaceOwned(u8, arena, shipped, "\"Hare\"", "\"Coney\"");
    const alignment = comptime std.mem.Alignment.fromByteUnits(story_module.alignment_max);
    const memory = try arena.alignedAlloc(u8, alignment, 1024 * 1024);
    var diagnostic: @import("kreate_data").Diagnostic = .{};
    _ = try story.set_data("cards", changed, memory, &diagnostic, &.{});
    var after: std.Io.Writer.Allocating = .init(arena);
    try write_asked(&expressions, story, cabin.imported, null, &texts, &after.writer);
    try testing.expectStringStartsWith(after.written(), "1\n.{ .name = \"Coney\", .flavor");
}
