//! Hot reload (reloads.zig, spec §11.3.7) onto a changed story: the state moves across, what
//! is gone is dropped and named, the changed data files are listed, and a reload that fails
//! leaves the story as it was. samples_test.zig reloads each sample onto itself.

const std = @import("std");
const testing = std.testing;
const bindings = @import("bindings.zig");
const compiler = @import("compiler");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");

const Story = story_module.Story;
const Linked = compiler.story_linked.Linked;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const schema =
    \\/// kreate: enum Card
    \\$ = {:}Entry
    \\struct Entry { cost: int }
    \\
;

const source =
    \\var held = .owl
    \\var deck = [.moth, .owl]
    \\var coins = 5
    \\area shop
    \\    cue stall again
    \\        | Welcome.
    \\        do moth again ? A moth for {cards.moth.cost}
    \\            wants coins >= cards.moth.cost
    \\            coins - cards.moth.cost
    \\        do ? Leave
    \\    end cue
    \\end area
    \\
;

const Files = struct {
    script: []const u8 = source,
    cards: []const u8,
    level: []const u8 = "town/town.krt",
};

fn link(arena: std.mem.Allocator, files: Files) !*const Linked {
    return kreate_testing.link(arena, &.{
        .{ .path = "story.krt", .bytes = files.script },
        .{ .path = files.level, .bytes = "var visits = 0\n" },
        .{ .path = "cards.ziggy", .bytes = files.cards },
        .{ .path = "cards.ziggy-schema", .bytes = schema },
        .{ .path = "other.ziggy", .bytes = ".{ .n = 1 }\n" },
        .{ .path = "other.ziggy-schema", .bytes = "$ = Other\nstruct Other { n: int }\n" },
    });
}

const cards_before =
    \\{ "moth": .{ .cost = 2 }, "owl": .{ .cost = 4 } }
    \\
;

fn title(story: *const Story, place: u32) []const u8 {
    const run = &story.run;
    return run.menu.text_of(run.menu.lines[story.offered()[place].title].text);
}

test "a reload during a run: new data in the menu, a dropped item, the changed files" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link(arena, .{ .cards = cards_before });
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    try story.set_level("town");
    try story.start(story.find_area("shop").?, &.{}, &.{ .words = &.{} });
    _ = try story.step();
    try story.pick(0);
    try testing.expectError(error.StepPending, story.reload_memory_bytes(linked));
    _ = try story.step();
    try testing.expectEqual(3, kreate_testing.value_of(story, "coins").?.whole);
    try testing.expectEqualStrings("A moth for 2", title(story, 0));

    const changed = try link(arena, .{
        .script = try std.mem.replaceOwned(u8, arena, source, ".owl", ".hare"),
        .cards =
        \\{ "hare": .{ .cost = 1 }, "moth": .{ .cost = 9 } }
        \\
        ,
    });
    const memory = try memory_for(arena, try story.reload_memory_bytes(changed));
    var dropped: [4]Story.Dropped = undefined;
    const reloaded = try story.reload(changed, memory, &dropped);
    // `held` starts as the new story's `.hare`; `deck` keeps its moth.
    try testing.expectEqual(2, reloaded.dropped_count);
    for (reloaded.dropped, [_][]const u8{ "deck", "held" }) |item, path| {
        try testing.expectEqual(.item, item.what);
        try testing.expectEqualStrings(path, item.path);
        try testing.expectEqualStrings("owl", item.name);
    }
    try testing.expectEqual(1, reloaded.changed_data.len);
    try testing.expectEqualStrings("cards.ziggy", reloaded.changed_data[0]);
    try testing.expectEqual(changed, story.linked);
    try testing.expectEqual(3, kreate_testing.value_of(story, "coins").?.whole);
    try testing.expectEqualStrings("A moth for 9", title(story, 0));
    try testing.expect(!story.offered()[0].available);
    const level = story.linked.tree.folders[story.level].name;
    try testing.expectEqualStrings("town", story.linked.tree.strings.get(level));

    // The run goes on from the new menu, and a level folder that is gone is no level.
    try story.pick(1);
    _ = try story.step();
    const moved = try link(arena, .{ .cards = cards_before, .level = "city/city.krt" });
    const other_memory = try memory_for(arena, try story.reload_memory_bytes(moved));
    _ = try story.reload(moved, other_memory, &dropped);
    try testing.expectEqual(std.math.maxInt(u32), story.level);
}

fn memory_for(
    arena: std.mem.Allocator,
    bytes: u64,
) ![]align(story_module.alignment_max) u8 {
    return arena.alignedAlloc(u8, alignment, @intCast(bytes));
}

test "a reload onto a story that can't start leaves the old one playing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link(arena, .{ .cards = cards_before });
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    try story.start(story.find_area("shop").?, &.{}, &.{ .words = &.{} });
    _ = try story.step();
    const hash = try story.state_hash();
    const broken = try link(arena, .{
        .script = "var share = 8 / cards.moth.cost\n" ++ source,
        .cards =
        \\{ "moth": .{ .cost = 0 }, "owl": .{ .cost = 4 } }
        \\
        ,
    });
    const memory = try memory_for(arena, try story.reload_memory_bytes(broken));
    try testing.expectError(error.DivisionByZero, story.reload(broken, memory, &.{}));
    try testing.expectEqual(linked, story.linked);
    try testing.expectEqual(hash, try story.state_hash());
    try testing.expectEqualStrings("A moth for 2", title(story, 0));
    try story.pick(0);
    _ = try story.step();
    try testing.expectEqual(3, kreate_testing.value_of(story, "coins").?.whole);
}

const Card = enum { moth, owl };
const CardEntry = struct { cost: i32 };
const Other = struct { n: i32 };

const Area = enum { shop };

const names: bindings.Names = .{
    .enums = &.{.{ .name = "Card", .type = Card }},
    .level = enum { town },
    .actor = union(enum) { character: enum {}, prop: enum {} },
    .area = Area,
    .area_settings = union(Area) { shop },
    .event = union(enum) { moth, owl },
    .functions = &.{.{ .path = "affords", .parameters = &.{Card}, .result = bool }},
    .routines = &.{.{ .path = "fight", .parameters = &.{} }},
    .data_file = enum { cards, other },
    .data = &.{
        .{ .path = "cards", .type = std.EnumArray(Card, CardEntry) },
        .{ .path = "other", .type = Other },
    },
};

const Game = struct {
    story: bindings.Bound(names, *Game, Host) = undefined,

    const Host = struct {
        pub fn affords(game: *Game, card: Card) bool {
            return game.story.data(.cards).get(card).cost <= 3;
        }

        pub fn fight(_: *Game) void {}
    };
};

const bound_source =
    \\extern function affords(card: .Card) = false
    \\extern routine fight @wait
    \\area shop
    \\    cue stall again
    \\        do ? Buy
    \\            wants affords(.moth)
    \\        do ? Fight
    \\            fight()
    \\            | Won.
    \\    end cue
    \\end area
    \\
;

test "a core's reload: its host reads the new data while the menu is made again" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link(arena, .{ .script = bound_source, .cards = cards_before });
    var game: Game = .{};
    const bound = &game.story;
    const bytes = try @TypeOf(game.story).memory_bytes(linked);
    try bound.init(&game, &.{ .linked = linked }, try memory_for(arena, bytes));
    try bound.start(.shop);
    _ = try bound.story.step();
    try testing.expect(bound.story.offered()[0].available);

    const dear = try link(arena, .{
        // Another function before `affords` moves its record, and another area that of `shop`.
        .script = "function none = 0\narea dusk\n    cue only\n        | Dusk.\n" ++
            "    end cue\nend area\n" ++ bound_source,
        .cards =
        \\{ "moth": .{ .cost = 9 }, "owl": .{ .cost = 4 } }
        \\
        ,
    });
    const memory = try memory_for(arena, try bound.reload_memory_bytes(dear));
    const reloaded = try bound.reload(&.{ .linked = dear }, memory, &.{});
    try testing.expectEqual(1, reloaded.changed_data.len);
    try testing.expectEqual(1, bound.record_of(.shop));
    try testing.expect(try bound.would_play(.shop));
    try testing.expectEqual(9, bound.data(.cards).get(.moth).cost);
    try testing.expect(!bound.story.offered()[0].available);

    // Another enum than the core was built with: the old story stays, its data too.
    const wider = try link(arena, .{ .script = bound_source, .cards =
        \\{ "moth": .{ .cost = 1 }, "owl": .{ .cost = 4 }, "hare": .{ .cost = 1 } }
        \\
    });
    try testing.expectError(error.BindingsDiffer, bound.reload_memory_bytes(wider));
    const wider_memory = try memory_for(arena, try bound.story.reload_memory_bytes(wider));
    const wider_reload = bound.reload(&.{ .linked = wider }, wider_memory, &.{});
    try testing.expectError(error.BindingsDiffer, wider_reload);
    try testing.expectEqual(9, bound.data(.cards).get(.moth).cost);

    // A use that waits puts a reload off until it is over.
    try bound.story.pick(1);
    _ = try bound.story.step();
    const again = try memory_for(arena, try bound.reload_memory_bytes(linked));
    try testing.expectError(error.UseWaiting, bound.reload(&.{ .linked = linked }, again, &.{}));
    try testing.expectEqual(9, bound.data(.cards).get(.moth).cost);
    try bound.story.@"resume"();
    try testing.expectError(error.StepPending, bound.reload(&.{ .linked = linked }, again, &.{}));
    _ = try bound.story.step();
    _ = try bound.reload(&.{ .linked = linked }, again, &.{});
    try testing.expectEqual(2, bound.data(.cards).get(.moth).cost);
}

test "a data replacement stays over a reloaded file, or is dropped where it no longer fits" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link(arena, .{ .cards = cards_before });
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    try story.start(story.find_area("shop").?, &.{}, &.{ .words = &.{} });
    _ = try story.step();
    const sale = "{ \"owl\": .{ .cost = 1 }, \"moth\": .{ .cost = 1 } }\n";
    const sale_memory = try memory_for(arena, Story.data_memory_bytes(sale.len));
    var diagnostic: @import("kreate_data").Diagnostic = .{};
    _ = try story.set_data("cards", sale, sale_memory, &diagnostic, &.{});
    const other = ".{ .n = 8 }\n";
    const other_memory = try memory_for(arena, Story.data_memory_bytes(other.len));
    _ = try story.set_data("other", other, other_memory, &diagnostic, &.{});
    try testing.expectEqualStrings("A moth for 1", title(story, 0));

    // The shipped cards changed, but the story reads the replacement still.
    const dear = try link(arena, .{ .cards =
        \\{ "moth": .{ .cost = 9 }, "owl": .{ .cost = 9 } }
        \\
    });
    const memory = try memory_for(arena, try story.reload_memory_bytes(dear));
    const reloaded = try story.reload(dear, memory, &.{});
    try testing.expectEqual(0, reloaded.changed_data.len);
    try testing.expectEqual(0, reloaded.dropped_data.len);
    try testing.expectEqualStrings("A moth for 1", title(story, 0));

    // A new card: the replacement lacks its key, and the shipped cards stand again.
    const more = try link(arena, .{ .cards =
        \\{ "moth": .{ .cost = 7 }, "owl": .{ .cost = 9 }, "hare": .{ .cost = 9 } }
        \\
    });
    const more_memory = try memory_for(arena, try story.reload_memory_bytes(more));
    const dropped = try story.reload(more, more_memory, &.{});
    try testing.expectEqual(1, dropped.changed_data.len);
    try testing.expectEqualStrings("cards.ziggy", dropped.changed_data[0]);
    try testing.expectEqual(1, dropped.dropped_data.len);
    try testing.expectEqualStrings("cards.ziggy", dropped.dropped_data[0]);
    try testing.expectEqualStrings("A moth for 7", title(story, 0));
    // The other file's still stands, until it is cleared.
    try testing.expect(story.starting.replaced);
    _ = try story.clear_data("other", &.{});
    try testing.expect(!story.starting.replaced);
}

test "a core reads a replacement as the story does, through a reload too" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link(arena, .{ .script = bound_source, .cards = cards_before });
    var game: Game = .{};
    const bound = &game.story;
    const Bound = @TypeOf(game.story);
    const own_memory = try memory_for(arena, try Bound.memory_bytes(linked));
    try bound.init(&game, &.{ .linked = linked }, own_memory);
    try bound.start(.shop);
    _ = try bound.story.step();
    try testing.expect(bound.story.offered()[0].available);

    // The host's `affords` reads the replacement while the menu is made again.
    const dear = "{ \"owl\": .{ .cost = 5 }, \"moth\": .{ .cost = 6 } }\n";
    const memory = try memory_for(arena, Bound.data_memory_bytes(.cards, dear));
    _ = try bound.set_data(.cards, dear, memory, &.{});
    try testing.expectEqual(6, bound.data(.cards).get(.moth).cost);
    try testing.expect(!bound.story.offered()[0].available);

    // A document that is refused leaves the one before, in the story and in the core.
    const broken = "{ \"owl\": .{ .cost = 5 } }\n";
    const broken_memory = try memory_for(arena, Bound.data_memory_bytes(.cards, broken));
    try testing.expectError(
        error.DataInvalid,
        bound.set_data(.cards, broken, broken_memory, &.{}),
    );
    try testing.expectEqualStrings(
        "the map of 'Card' lacks its item 'moth'",
        bound.diagnostic.message(),
    );
    try testing.expectEqual(6, bound.data(.cards).get(.moth).cost);

    const again = try link(arena, .{ .script = bound_source, .cards =
        \\{ "moth": .{ .cost = 2 }, "owl": .{ .cost = 9 } }
        \\
    });
    const again_memory = try memory_for(arena, try bound.reload_memory_bytes(again));
    _ = try bound.reload(&.{ .linked = again }, again_memory, &.{});
    try testing.expectEqual(6, bound.data(.cards).get(.moth).cost);
    try testing.expectEqual(1, bound.data(.other).n);
    try testing.expect(!bound.story.offered()[0].available);
    _ = try bound.clear_data(.cards, &.{});
    try testing.expectEqual(2, bound.data(.cards).get(.moth).cost);
    try testing.expectEqual(9, bound.data(.cards).get(.owl).cost);
    try testing.expect(bound.story.offered()[0].available);
}
