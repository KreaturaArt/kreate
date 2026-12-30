//! What the host reads by path (spec §11.1.4, §11.1.9): each kind of value, histories and
//! their counts, data as it ships and as the host replaced it, and what isn't there.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const runtime = @import("runtime");
const kreate_data = @import("kreate_data");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");

const Story = story_module.Story;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Entry = compiler.story_files.Entry;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const schema =
    \\$ = Data
    \\
    \\struct Data {
    \\    /// kreate: enum CardId
    \\    cards: {:}Card,
    \\    /// kreate: plural
    \\    moths: []bytes,
    \\    /// kreate: item CardId
    \\    first: any,
    \\    pile: []bytes,
    \\}
    \\
    \\struct Card {
    \\    name: bytes,
    \\    power: int,
    \\    part: float,
    \\    rare: bool,
    \\    note: ?bytes,
    \\    kind: Kind,
    \\    payload: ?Payload,
    \\    /// kreate: item Kind
    \\    kinds: ?[]any,
    \\    /// kreate: area
    \\    spot: ?bytes,
    \\    /// kreate: template Slots
    \\    rules: ?bytes,
    \\
    \\    struct Slots { damage: int }
    \\    struct Payload {
    \\        loose: any,
    \\        rarity: Rarity,
    \\    }
    \\    union Rarity { common, rare }
    \\
    \\    /// kreate: enum
    \\    union Kind {
    \\        beast,
    \\        stone,
    \\    }
    \\}
    \\
;

const shipped =
    \\.{
    \\    .cards = {
    \\        "moth": .{
    \\            .name = "Moth",
    \\            .power = 1,
    \\            .part = 0.5,
    \\            .rare = true,
    \\            .note = null,
    \\            .kind = .beast,
    \\            .payload = .{ .loose = 1, .rarity = .rare },
    \\            .kinds = [.stone, .beast],
    \\            .spot = "shop",
    \\            .rules = "Deal {damage} damage.",
    \\        },
    \\        "owl": .{
    \\            .name = "Owl",
    \\            .power = 2,
    \\            .part = 2,
    \\            .rare = false,
    \\            .kind = .stone,
    \\            .kinds = [],
    \\        },
    \\    },
    \\    .moths = ["moth", "moths"],
    \\    .first = .moth,
    \\    .pile = ["a", "b"],
    \\}
    \\
;

const source =
    \\var coins = 7
    \\var name = "Wren"
    \\var card = .moth
    \\var hand = [.moth, .owl]
    \\var held = game.cards.moth
    \\character mara
    \\    | Mara
    \\    var trust = 2
    \\end character
    \\area shop
    \\    var visits = 1
    \\    cue hello
    \\        | Hello.
    \\        do buy ? Buy
    \\        do ? Leave
    \\    end cue
    \\end area
    \\
;

const entries = [_]Entry{
    .{ .path = "game.ziggy", .bytes = shipped },
    .{ .path = "game.ziggy-schema", .bytes = schema },
    .{ .path = "story.krt", .bytes = source },
};

/// What `get_value` gives for `path`, a text in quotes, a set in brackets, `null` or the
/// error it met.
fn read(arena: std.mem.Allocator, story: *const Story, path: []const u8) ![]const u8 {
    var words: [256]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    const found = story.get_value(path, &heap) catch |failure| {
        return std.fmt.allocPrint(arena, "error {t}", .{failure});
    };
    const value = found orelse return "null";
    const context: runtime.operators.Context = .{
        .heap = &heap,
        .enums = &story.starting.enums_table,
    };
    var buffer: [256]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    switch (value) {
        .text => |text| try writer.print("\"{s}\"", .{heap.text_bytes(text)}),
        .data, .plural => try writer.print("{t}", .{value}),
        .set => {
            try writer.writeAll("[");
            try runtime.operators.write_value(context, &writer, value);
            try writer.writeAll("]");
        },
        else => try runtime.operators.write_value(context, &writer, value),
    }
    return arena.dupe(u8, writer.buffered());
}

fn expect_reads(
    arena: std.mem.Allocator,
    story: *const Story,
    cases: []const [2][]const u8,
) !void {
    for (cases) |case| {
        errdefer std.debug.print("path {s}\n", .{case[0]});
        try testing.expectEqualStrings(case[1], try read(arena, story, case[0]));
    }
}

test "§11.1.4: variables and histories by path" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link(arena, &entries);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    try expect_reads(arena, story, &.{
        .{ "coins", "7" },           .{ "name", "\"Wren\"" },      .{ "card", "[moth]" },
        .{ "hand", "[moth, owl]" },  .{ "held", "data" },          .{ "mara.trust", "2" },
        // An area's variable holds nothing before its first visit, and its history is new.
        .{ "shop.visits", "null" },  .{ "shop", "false" },         .{ "shop.hello", "false" },
        .{ "shop.buy", "false" },
        // What isn't there, and names that aren't values.
           .{ "", "null" },              .{ "nothing", "null" },
        .{ "coins.more", "null" },   .{ "mara", "null" },          .{ "mara.nothing", "null" },
        .{ "shop.nothing", "null" }, .{ "shop..hello", "null" },   .{ ".shop", "null" },
        .{ "moth", "null" },
        // A variable's item steps to its entry, and its data to a field, as in a script.
                .{ "card.name", "\"Moth\"" }, .{ "held.power", "1" },
        .{ "hand.name", "null" },
    });
    try testing.expectEqual(null, story.current_area());
    _ = try kreate_testing.transcript(arena, story, "shop", &.{1});
    _ = try kreate_testing.transcript(arena, story, "shop", &.{});
    try expect_reads(arena, story, &.{
        .{ "shop.visits", "1" }, .{ "shop", "true" }, .{ "shop.hello", "true" },
        .{ "shop.buy", "true" },
    });
    try testing.expectEqual(story.find_area("shop").?, story.current_area().?);
}

test "§11.1.4, §6.5: a history's counts by path" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link(arena, &entries);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    try testing.expectEqual(0, try story.get_history("shop.hello", .times));
    try testing.expectEqual(0, try story.get_history("shop.hello", .this_visit));
    try testing.expectEqual(-1, try story.get_history("shop.hello", .picks_since));
    // One visit buys, the next leaves; each plays `hello` twice, as a pick offers its options
    // again.
    _ = try kreate_testing.transcript(arena, story, "shop", &.{1});
    try story.stop();
    _ = try kreate_testing.transcript(arena, story, "shop", &.{2});
    const cases = [_]struct { []const u8, ?i32, ?i32 }{
        .{ "shop", 2, 1 },
        .{ "shop.hello", 4, 0 },
        .{ "shop.buy", 1, 1 },
        .{ "coins", null, null },
        .{ "mara", null, null },
        .{ "nothing", null, null },
    };
    for (cases) |case| {
        errdefer std.debug.print("path {s}\n", .{case[0]});
        try testing.expectEqual(case[1], try story.get_history(case[0], .times));
        try testing.expectEqual(case[2], try story.get_history(case[0], .picks_since));
    }
    try testing.expectEqual(2, try story.get_history("shop.hello", .this_visit));
    try testing.expectEqual(0, try story.get_history("shop.buy", .this_visit));
    try testing.expectError(error.TypeMismatch, story.get_history("shop", .this_visit));
}

test "§11.1.9: data by path, as it ships and replaced" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link(arena, &entries);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    try expect_reads(arena, story, &.{
        .{ "game", "data" },                           .{ "game.cards", "data" },
        .{ "game.cards.moth", "data" },                .{ "game.cards.moth.name", "\"Moth\"" },
        .{ "game.cards.moth.power", "1" },             .{ "game.cards.moth.part", "0.5" },
        .{ "game.cards.moth.rare", "true" },           .{ "game.cards.moth.kind", "[beast]" },
        .{ "game.moths", "plural" },                   .{ "game.pile", "data" },
        // A `null`, and a field left out.
        .{ "game.cards.moth.note", "null" },           .{ "game.cards.owl.note", "null" },
        .{ "game.cards.owl.power", "2" },
        // A path for the host, and what is no value (§3.6.4).
                     .{ "game.cards.moth.spot", "\"shop\"" },
        .{ "game.cards.owl.spot", "null" },            .{ "game.cards.moth.payload.loose", "null" },
        .{ "game.cards.moth.payload.rarity", "null" },
        // The host renders a text template, and doesn't read it.
        .{ "game.cards.moth.rules", "error TextTemplate" },
        .{ "game.cards.owl.rules", "null" },
        // A list of items is their set.
                  .{ "game.cards.moth.kinds", "[beast, stone]" },
        .{ "game.cards.owl.kinds", "[]" },
        // An item steps to its entry.
                    .{ "game.first", "[moth]" },
        .{ "game.first.name", "\"Moth\"" },
        // What isn't there.
                   .{ "game.cards.hare", "null" },
        .{ "game.cards.moth.more", "null" },           .{ "game.cards.moth.name.x", "null" },
        .{ "game.pile.a", "null" },                    .{ "game.", "null" },
    });
    const replacement = try std.mem.replaceOwned(u8, arena, shipped, "\"Moth\"", "\"Mot\"");
    const memory_bytes = Story.data_memory_bytes(replacement.len);
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(memory_bytes));
    var diagnostic: kreate_data.Diagnostic = .{};
    var lost: [4]Story.Lost = undefined;
    _ = try story.set_data("game", replacement, memory, &diagnostic, &lost);
    const paths = [_][]const u8{ "game.cards.moth.name", "game.first.name", "held.name" };
    for (paths) |path| try testing.expectEqualStrings("\"Mot\"", try read(arena, story, path));
    _ = try story.clear_data("game", &lost);
    for (paths) |path| try testing.expectEqualStrings("\"Moth\"", try read(arena, story, path));
}

test "§11.1.9: a plural text's form by path, as it ships and replaced" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link(arena, &entries);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    // By the number as it prints (§10.1.2): the decimal 1.0 prints `1`.
    const numbers = [_]Value{
        .{ .whole = 1 }, .{ .whole = 2 }, .{ .decimal = 1 }, .{ .decimal = 1.5 },
    };
    for (numbers, [_][]const u8{ "moth", "moths", "moth", "moths" }) |number, form| {
        try expect_form(story, number, form);
    }
    var words: [16]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    const two: Value = .{ .whole = 2 };
    try testing.expectEqual(null, try story.plural_of(two, "game.nothing", &heap));
    try testing.expectError(error.TypeMismatch, story.plural_of(two, "game.pile", &heap));
    try testing.expectError(error.TypeMismatch, story.plural_of(two, "coins", &heap));
    const truth: Value = .{ .truth = true };
    try testing.expectError(error.TypeMismatch, story.plural_of(truth, "game.moths", &heap));
    var small: Heap = .{ .words = words[0..0] };
    try testing.expectError(error.HeapFull, story.plural_of(two, "game.moths", &small));
    // A replacement with one form has it for every number.
    const forms = "[\"moth\", \"moths\"]";
    const replacement = try std.mem.replaceOwned(u8, arena, shipped, forms, "[\"mothies\"]");
    const memory_bytes = Story.data_memory_bytes(replacement.len);
    const memory = try arena.alignedAlloc(u8, alignment, @intCast(memory_bytes));
    var diagnostic: kreate_data.Diagnostic = .{};
    var lost: [4]Story.Lost = undefined;
    _ = try story.set_data("game", replacement, memory, &diagnostic, &lost);
    for (numbers) |number| try expect_form(story, number, "mothies");
}

fn expect_form(story: *const Story, number: Value, expected: []const u8) !void {
    var words: [16]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    const form = (try story.plural_of(number, "game.moths", &heap)).?;
    try testing.expectEqualStrings(expected, heap.text_bytes(form.text));
}
