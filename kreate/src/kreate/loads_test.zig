//! Loads (loads.zig, spec §8.11, §11.1.7): a save loaded into a fresh story saves the same
//! bytes and plays on as the saved story does; a patched story drops what it no longer has
//! and says so; a damaged save is refused.

const std = @import("std");
const testing = std.testing;
const limits = @import("core").limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");

const Story = story_module.Story;
const Host = story_module.Host;
const Dropped = Story.Dropped;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Linked = compiler.story_linked.Linked;
const Entry = compiler.story_files.Entry;

fn saved(arena: std.mem.Allocator, story: *const Story) ![]const u8 {
    var bytes: std.Io.Writer.Allocating = .init(arena);
    try story.save_state(&bytes.writer);
    return bytes.written();
}

fn linked_from(arena: std.mem.Allocator, source: []const u8) !*const Linked {
    const entries = try arena.dupe(Entry, &.{.{ .path = "story.krt", .bytes = source }});
    return kreate_testing.link(arena, entries);
}

/// A run of `source` from `area` with `before`, saved and loaded into a fresh story: both
/// save the same bytes, and play on with `after` alike.
fn expect_round_trip(
    source: []const u8,
    host: Host,
    area: []const u8,
    before: []const u32,
    after: []const u32,
) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try linked_from(arena, source);
    const played = try kreate_testing.story_of(arena, linked, host);
    _ = try kreate_testing.transcript(arena, played, area, before);
    const bytes = try saved(arena, played);
    const loaded = try kreate_testing.story_of(arena, linked, host);
    var dropped: [4]Dropped = undefined;
    const result = try loaded.load_state(bytes, &dropped);
    try testing.expectEqual(0, result.dropped_count);
    try testing.expectEqualSlices(u8, bytes, try saved(arena, loaded));
    // Loading into the story that saved it changes nothing either.
    _ = try played.load_state(bytes, &dropped);
    try testing.expectEqualSlices(u8, bytes, try saved(arena, played));
    var played_text: std.Io.Writer.Allocating = .init(arena);
    var loaded_text: std.Io.Writer.Allocating = .init(arena);
    try kreate_testing.play_on(played, &played_text.writer, after);
    try kreate_testing.play_on(loaded, &loaded_text.writer, after);
    try testing.expectEqualStrings(played_text.written(), loaded_text.written());
    try testing.expectEqualSlices(u8, try saved(arena, played), try saved(arena, loaded));
}

const market =
    \\var coins = 3
    \\var name = "Hilde"
    \\area market
    \\    var haggled = false
    \\    cue stall again
    \\        | {@cycle: Hello / Hi}, {name}.
    \\        ask
    \\            do ? Haggle
    \\                haggled = true
    \\                coins - 1
    \\            do ? Pay
    \\        end ask
    \\        do again ? Leave
    \\            go dock
    \\    end cue
    \\end area
    \\area dock
    \\    cue wait again
    \\        | {@shuffle: Gulls / Waves / Wind}. Coins {coins}.
    \\        do again ? Back
    \\            go market
    \\    end cue
    \\end area
    \\
;

test "a cue's own menu and an ask's: saved, loaded, and played on alike" {
    try expect_round_trip(market, .unbound, "market", &.{ 1, 1, 1 }, &.{ 2, 1, 1, 1 });
    try expect_round_trip(market, .unbound, "market", &.{1}, &.{ 1, 1, 2, 1 });
    try expect_round_trip(market, .unbound, "market", &.{}, &.{ 1, 1 });
}

test "nested asks: every body that waits, its played cues kept" {
    const source =
        \\area a
        \\    cue before again
        \\        | Before.
        \\    end cue
        \\    cue face_off
        \\        ask
        \\            do ? Skip
        \\        end ask
        \\        | Whose stall is better?
        \\        ask
        \\            do ? Wren's
        \\                ask
        \\                    do ? Loudly
        \\                    do ? Quietly
        \\                end ask
        \\                | Wren beamed.
        \\            do ? Neither
        \\        end ask
        \\        | Hilde pushed between them.
        \\    end cue
        \\    cue after again
        \\        | After.
        \\    end cue
        \\end area
        \\
    ;
    try expect_round_trip(source, .unbound, "a", &.{ 1, 1 }, &.{2});
    try expect_round_trip(source, .unbound, "a", &.{1}, &.{ 1, 1 });
}

/// A host that binds every extern routine and does nothing.
const Binder = struct {
    fn binds(context: ?*anyopaque, routine: u32) bool {
        _ = .{ context, routine };
        return true;
    }

    fn call(
        context: ?*anyopaque,
        story: *Story,
        routine: u32,
        arguments: []const Value,
        heap: *const Heap,
    ) void {
        _ = .{ context, story, routine, arguments, heap };
    }
};

const binder: Host = .{ .binds_routine = Binder.binds, .call_routine = Binder.call };

const arena_story =
    \\var coins = 3
    \\extern routine fight(foe, rounds) @wait
    \\extern routine shout(word)
    \\area a
    \\    cue arena
    \\        shout("hey")
    \\        fight("wolf", 3)
    \\        | Won.
    \\        do ? On
    \\            fight("bear", 1)
    \\            shout("ho")
    \\            fight(.boar, 2.5)
    \\            coins + 1
    \\            | Won again, {coins}.
    \\    end cue
    \\end area
    \\enum Foe: .boar
    \\
;

test "a waiting use: its frame and its arguments, saved and loaded" {
    try expect_round_trip(arena_story, binder, "a", &.{}, &.{ 0, 1, 0, 0 });
    try expect_round_trip(arena_story, binder, "a", &.{ 0, 1, 0 }, &.{0});
}

test "a shuffled area's round and a shuffled variation, played on alike" {
    try expect_round_trip(
        \\area a @shuffle
        \\    cue one again
        \\        | One {@shuffle: x / y / z}.
        \\        do again ? Go
        \\    end cue
        \\    cue two again
        \\        | Two {@shuffle: x / y / z}.
        \\        do again ? Go
        \\    end cue
        \\    cue three again
        \\        | Three.
        \\        do again ? Go
        \\    end cue
        \\end area
        \\
    , .unbound, "a", &.{ 1, 1 }, &.{ 1, 1, 1, 1, 1, 1, 1 });
}

test "a sample story, saved mid-run and loaded" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link_sample(arena, "00_showcase.krt");
    const played = try kreate_testing.story_of(arena, linked, .unbound);
    _ = try kreate_testing.transcript(arena, played, "stall", &.{2});
    const bytes = try saved(arena, played);
    const loaded = try kreate_testing.story_of(arena, linked, .unbound);
    var dropped: [4]Dropped = undefined;
    try testing.expectEqual(0, (try loaded.load_state(bytes, &dropped)).dropped_count);
    try testing.expectEqualSlices(u8, bytes, try saved(arena, loaded));
    try testing.expectEqual(try played.state_hash(), try loaded.state_hash());
}

/// A run of `old` from `area` with `picks`, saved and loaded into a fresh story of `new`:
/// what it dropped, a line each, then the run played on with `after`.
fn load_patched(
    arena: std.mem.Allocator,
    old: []const u8,
    new: []const u8,
    area: []const u8,
    picks: []const u32,
    after: []const u32,
) !struct { story: *Story, text: []const u8 } {
    const played = try kreate_testing.story_of(arena, try linked_from(arena, old), .unbound);
    _ = try kreate_testing.transcript(arena, played, area, picks);
    const bytes = try saved(arena, played);
    const patched = try kreate_testing.story_of(arena, try linked_from(arena, new), .unbound);
    var dropped: [16]Dropped = undefined;
    const loaded = try patched.load_state(bytes, &dropped);
    var text: std.Io.Writer.Allocating = .init(arena);
    for (loaded.dropped) |each| {
        try text.writer.print("dropped {t} {s}", .{ each.what, each.path });
        if (each.name.len > 0) try text.writer.print(" .{s}", .{each.name});
        try text.writer.writeAll("\n");
    }
    // A patched story's state saves, and loads again to the same bytes.
    const again = try saved(arena, patched);
    _ = try patched.load_state(again, &dropped);
    try testing.expectEqualSlices(u8, again, try saved(arena, patched));
    try kreate_testing.play_on(patched, &text.writer, after);
    return .{ .story = patched, .text = text.written() };
}

fn expect_text(story: *const Story, path: []const u8, expected: []const u8) !void {
    var words: [128]u64 = undefined;
    var heap: runtime.values.Heap = .{ .words = &words };
    const value = try story.get_value(path, &heap) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(expected, heap.text_bytes(value.text));
}

test "patched: a gone entry is dropped; a new one and one of another type start fresh" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const loaded = try load_patched(arena,
        \\var coins = 3
        \\var gone = 1
        \\var title = 0
        \\area a
        \\    cue c
        \\        coins + 1
        \\        title + 5
        \\        do ? Go
        \\    end cue
        \\end area
        \\
    ,
        \\var coins = 3
        \\var title = "Sir"
        \\var fresh = 7
        \\area a
        \\    var mood = "calm"
        \\    cue c
        \\        coins + 1
        \\        do ? Go
        \\    end cue
        \\end area
        \\
    , "a", &.{}, &.{1});
    try testing.expectEqualStrings(
        \\dropped entry gone
        \\dropped value title
        \\= menu
        \\  1. Go
        \\> 1
        \\= ran out in a
        \\
    , loaded.text);
    try testing.expectEqual(4, kreate_testing.value_of(loaded.story, "coins").?.whole);
    try testing.expectEqual(7, kreate_testing.value_of(loaded.story, "fresh").?.whole);
    try expect_text(loaded.story, "title", "Sir");
    // A visited area's new variable takes its starting value.
    try expect_text(loaded.story, "a.mood", "calm");
}

test "patched: a set loses an item that is gone, and a variable that held it starts again" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const loaded = try load_patched(arena,
        \\enum Fruit: .pear, .apple, .zest
        \\var basket = .pear + .apple + .zest
        \\var chosen = .apple
        \\var other = .zest
        \\area a
        \\    cue c
        \\        | {basket}, {chosen}, {other}.
        \\    end cue
        \\end area
        \\
    ,
        \\enum Fruit: .zest, .quince, .pear
        \\var basket = []
        \\var chosen = .quince
        \\var other = .pear
        \\area a
        \\    cue c
        \\        | {basket}, {chosen}, {other}.
        \\    end cue
        \\end area
        \\
    , "a", &.{}, &.{});
    try testing.expectEqualStrings(
        \\dropped item basket .apple
        \\dropped item chosen .apple
        \\= idle
        \\
    , loaded.text);
    var words: [16]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    const story = loaded.story;
    try story.start(story.find_area("a").?, &.{}, &heap);
    _ = try story.step();
    var lines: std.Io.Writer.Allocating = .init(arena);
    try kreate_testing.write_lines(story, &story.run.output, &lines.writer);
    try testing.expectEqualStrings("zest, pear, quince, zest.\n", lines.written());
}

const asks_old =
    \\area a
    \\    cue face_off
    \\        | Whose stall is better?
    \\        ask
    \\            do ? Wren's
    \\                ask
    \\                    do ? Loudly
    \\                    do ? Quietly
    \\                end ask
    \\                | Wren beamed.
    \\            do ? Neither
    \\        end ask
    \\        | Hilde pushed between them.
    \\    end cue
    \\    cue after again
    \\        | After.
    \\    end cue
    \\end area
    \\
;

test "patched: an ask that is gone drops every frame, and the area plays on" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const loaded = try load_patched(arena, asks_old,
        \\area a
        \\    cue face_off
        \\        | Whose stall is better?
        \\        ask
        \\            do ? Wren's
        \\                | Wren beamed.
        \\            do ? Neither
        \\        end ask
        \\        | Hilde pushed between them.
        \\    end cue
        \\    cue after again
        \\        | After.
        \\    end cue
        \\end area
        \\
    , "a", &.{1}, &.{});
    try testing.expectEqualStrings(
        \\dropped entry a.face_off.~14c73e6c8ef6a357
        \\dropped entry a.face_off.~5aa96b610cbfb1d6
        \\dropped ask a.face_off.~8cd222007a20f74a
        \\After.
        \\= ran out in a
        \\
    , loaded.text);
}

test "patched: an ask still there waits again, its menu rebuilt" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const loaded = try load_patched(arena, asks_old,
        \\area a
        \\    cue face_off
        \\        | Whose stall is better?
        \\        ask
        \\            do ? Wren's
        \\                ask
        \\                    do ? Quietly
        \\                    do ? Not at all
        \\                end ask
        \\                | Wren beamed.
        \\            do ? Neither
        \\        end ask
        \\        | Hilde pushed between them.
        \\    end cue
        \\end area
        \\
    , "a", &.{1}, &.{2});
    try testing.expectEqualStrings(
        \\dropped entry a.after
        \\dropped entry a.face_off.~5aa96b610cbfb1d6
        \\= menu
        \\  1. Quietly
        \\  2. Not at all
        \\> 2
        \\Wren beamed.
        \\Hilde pushed between them.
        \\= ran out in a
        \\
    , loaded.text);
}

test "patched: a cue's own menu that is gone, and a run whose area is gone" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const old =
        \\area a
        \\    cue c
        \\        | C.
        \\        do ? Go
        \\    end cue
        \\    cue d again
        \\        | D.
        \\    end cue
        \\end area
        \\
    ;
    const renamed = try load_patched(arena, old,
        \\area a
        \\    cue renamed
        \\        | C.
        \\        do ? Go
        \\    end cue
        \\    cue d again
        \\        | D.
        \\    end cue
        \\end area
        \\
    , "a", &.{}, &.{});
    try testing.expectEqualStrings(
        \\dropped entry a.c
        \\dropped entry a.c.~f9c403bd028c795a
        \\dropped menu a.c
        \\C.
        \\= menu
        \\  1. Go
        \\
    , renamed.text);
    const gone = try load_patched(arena, old,
        \\area b
        \\    cue c
        \\        | C.
        \\    end cue
        \\end area
        \\
    , "a", &.{}, &.{});
    try testing.expectEqualStrings(
        \\dropped run a
        \\dropped entry a
        \\dropped entry a.c
        \\dropped entry a.c.~f9c403bd028c795a
        \\dropped entry a.d
        \\= idle
        \\
    , gone.text);
}

test "patched: a shuffle's site with other choices starts again; a round loses a gone cue" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const loaded = try load_patched(arena,
        \\area a @shuffle
        \\    cue one again
        \\        | One {@shuffle: x / y / z}.
        \\        do again ? Go
        \\    end cue
        \\    cue two again
        \\        | Two.
        \\        do again ? Go
        \\    end cue
        \\    cue three again
        \\        | Three.
        \\        do again ? Go
        \\    end cue
        \\end area
        \\
    ,
        \\area a @shuffle
        \\    cue one again
        \\        | One {@shuffle: x / y}.
        \\        do again ? Go
        \\    end cue
        \\    cue three again
        \\        | Three.
        \\        do again ? Go
        \\    end cue
        \\end area
        \\
    , "a", &.{1}, &.{ 1, 1, 1 });
    try testing.expectEqualStrings(
        \\dropped site a.one, vary 1
        \\dropped entry a.two
        \\dropped entry a.two.~f6b2fd3802a86b7c
        \\= menu
        \\  1. Go
        \\> 1
        \\Three.
        \\= menu
        \\  1. Go
        \\> 1
        \\One y.
        \\= menu
        \\  1. Go
        \\> 1
        \\Three.
        \\= menu
        \\  1. Go
        \\
    , loaded.text);
}

test "patched: a waiting use that is gone drops its frame, and the area plays on" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const played = try kreate_testing.story_of(arena, try linked_from(arena, arena_story), binder);
    _ = try kreate_testing.transcript(arena, played, "a", &.{});
    const patched = try kreate_testing.story_of(arena, try linked_from(arena,
        \\var coins = 3
        \\extern routine fight(foe, rounds) @wait
        \\area a
        \\    cue arena
        \\        | No fight.
        \\    end cue
        \\    cue other
        \\        | Other.
        \\    end cue
        \\end area
        \\
    ), binder);
    var dropped: [4]Dropped = undefined;
    const loaded = try patched.load_state(try saved(arena, played), &dropped);
    // The arena's option is gone too.
    try testing.expectEqual(2, loaded.dropped_count);
    try testing.expectEqual(.entry, loaded.dropped[0].what);
    try testing.expectEqual(.use, loaded.dropped[1].what);
    try testing.expectEqualStrings("a.arena", loaded.dropped[1].path);
    var text: std.Io.Writer.Allocating = .init(arena);
    try kreate_testing.play_on(patched, &text.writer, &.{});
    try testing.expectEqualStrings("Other.\n= ran out in a\n", text.written());
}

test "patched: a waiting use whose arguments are of other types now is dropped" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const format =
        \\enum Foe: .wolf, .bear
        \\extern routine fight({s}) @wait
        \\area a
        \\    cue arena
        \\        fight({s})
        \\        | Won.
        \\    end cue
        \\end area
        \\
    ;
    const Case = struct { parameter: []const u8, argument: []const u8, dropped: u32 };
    const cases = [_]Case{
        .{ .parameter = "foe: .Foe", .argument = ".bear", .dropped = 1 },
        .{ .parameter = "foe: int", .argument = "3", .dropped = 1 },
        .{ .parameter = "foe: text", .argument = "\"bear\"", .dropped = 0 },
        .{ .parameter = "foe", .argument = "\"bear\"", .dropped = 0 },
    };
    const old = try std.fmt.allocPrint(arena, format, .{ "foe: text", "\"wolf\"" });
    const played = try kreate_testing.story_of(arena, try linked_from(arena, old), binder);
    _ = try kreate_testing.transcript(arena, played, "a", &.{});
    const bytes = try saved(arena, played);
    for (cases) |case| {
        const new = try std.fmt.allocPrint(arena, format, .{ case.parameter, case.argument });
        const patched = try kreate_testing.story_of(arena, try linked_from(arena, new), binder);
        var dropped: [2]Dropped = undefined;
        const loaded = try patched.load_state(bytes, &dropped);
        try testing.expectEqual(case.dropped, loaded.dropped_count);
        try testing.expectEqual(case.dropped == 0, patched.waiting_use() != null);
        if (case.dropped > 0) try testing.expectEqual(.use, dropped[0].what);
    }
}

const queue_old =
    \\enum Moment: .knock, .bell
    \\on happen(.knock): door
    \\on happen(.bell): door
    \\area talk
    \\    cue c again
    \\        do again ? Stay
    \\    end cue
    \\end area
    \\area door
    \\    var who = 0
    \\    cue c again
    \\        | Knock, {who}.
    \\    end cue
    \\end area
    \\
;

test "patched: a queued event whose item is gone is dropped, the others wait still" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const played = try kreate_testing.story_of(arena, try linked_from(arena, queue_old), .unbound);
    const no_heap: Heap = .{ .words = &.{} };
    try played.start(played.find_area("talk").?, &.{}, &no_heap);
    _ = try played.step();
    const who: []const story_module.EventSetting = &.{.{ .name = "who", .value = .{ .whole = 3 } }};
    try testing.expectEqual(.queued, try played.happen("bell", .{}));
    try testing.expectEqual(.queued, try played.happen("knock", .{ .settings = who }));
    const bytes = try saved(arena, played);
    const patched = try kreate_testing.story_of(arena, try linked_from(arena,
        \\enum Moment: .knock
        \\on happen(.knock): door
        \\area talk
        \\    cue c again
        \\        do again ? Stay
        \\    end cue
        \\end area
        \\area door
        \\    var who = 0
        \\    cue c again
        \\        | Knock, {who}.
        \\    end cue
        \\end area
        \\
    ), .unbound);
    var dropped: [4]Dropped = undefined;
    const loaded = try patched.load_state(bytes, &dropped);
    try testing.expectEqual(1, loaded.dropped_count);
    try testing.expectEqual(.event, loaded.dropped[0].what);
    try testing.expectEqualStrings("bell", loaded.dropped[0].path);
    try testing.expectEqual(1, patched.run.queue_count);
    try patched.stop();
    var text: std.Io.Writer.Allocating = .init(arena);
    try kreate_testing.play_on(patched, &text.writer, &.{});
    try testing.expectEqualStrings("Knock, 3.\n= ran out in door\n", text.written());
    // Unpatched, both wait, and load again as saved.
    const same = try kreate_testing.story_of(arena, played.linked, .unbound);
    try testing.expectEqual(0, (try same.load_state(bytes, &dropped)).dropped_count);
    try testing.expectEqual(2, same.run.queue_count);
    try testing.expectEqualSlices(u8, bytes, try saved(arena, same));
}

test "a damaged save is refused, and the story keeps its state" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try linked_from(arena, market);
    const played = try kreate_testing.story_of(arena, linked, .unbound);
    _ = try kreate_testing.transcript(arena, played, "market", &.{ 1, 1, 1 });
    const bytes = try saved(arena, played);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    _ = try kreate_testing.transcript(arena, story, "market", &.{1});
    const before = try saved(arena, story);
    var dropped: [4]Dropped = undefined;
    // Every save cut short.
    for (0..bytes.len) |length| {
        try testing.expectError(error.SaveInvalid, story.load_state(bytes[0..length], &dropped));
        try testing.expectEqualSlices(u8, before, try saved(arena, story));
    }
    const longer = try std.mem.concat(arena, u8, &.{ bytes, "\x00" });
    try testing.expectError(error.SaveInvalid, story.load_state(longer, &dropped));
    // A save of the first format.
    const first = try arena.dupe(u8, bytes);
    std.mem.writeInt(u32, first[8..12], 1, .little);
    try testing.expectError(error.SaveVersion, story.load_state(first, &dropped));
    try testing.expectEqualSlices(u8, before, try saved(arena, story));
    // Every byte changed: refused, or a state that saves and loads again to the same bytes.
    const changed = try arena.dupe(u8, bytes);
    for (0..bytes.len) |at| {
        defer changed[at] = bytes[at];
        changed[at] ^= 0x5a;
        _ = story.load_state(changed, &dropped) catch |err| {
            const version = at >= 8 and at < 12;
            const expected = if (version) error.SaveVersion else error.SaveInvalid;
            try testing.expectEqual(expected, err);
            try testing.expectEqualSlices(u8, before, try saved(arena, story));
            continue;
        };
        try expect_fixed_point(arena, story);
        _ = try story.load_state(before, &dropped);
    }
}

/// The story's save loads to itself again.
fn expect_fixed_point(arena: std.mem.Allocator, story: *Story) !void {
    var dropped: [4]Dropped = undefined;
    const again = try saved(arena, story);
    _ = try story.load_state(again, &dropped);
    try testing.expectEqualSlices(u8, again, try saved(arena, story));
}

fn load_any(story: *Story, smith: *testing.Smith) anyerror!void {
    var bytes: [4096]u8 = undefined;
    const input = bytes[0..smith.slice(&bytes)];
    var dropped: [4]Dropped = undefined;
    _ = story.load_state(input, &dropped) catch |err| {
        try testing.expect(err == error.SaveInvalid or err == error.SaveVersion);
        return;
    };
    var buffer: [64 * 1024]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try story.save_state(&writer);
    const again = writer.buffered();
    _ = try story.load_state(again, &dropped);
    var second_buffer: [64 * 1024]u8 = undefined;
    var second: std.Io.Writer = .fixed(&second_buffer);
    try story.save_state(&second);
    try testing.expectEqualSlices(u8, again, second.buffered());
}

test "fuzz: any bytes load as a save, or are refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try linked_from(arena, market);
    const played = try kreate_testing.story_of(arena, linked, .unbound);
    const fresh_save = try saved(arena, played);
    _ = try kreate_testing.transcript(arena, played, "market", &.{ 1, 1, 1 });
    const corpus: []const []const u8 = &.{ "", "KREATESV", fresh_save, try saved(arena, played) };
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    try testing.fuzz(story, load_any, .{ .corpus = corpus });
}

fn cards_entries(arena: std.mem.Allocator, document: []const u8, best: []const u8) ![]const Entry {
    return arena.dupe(Entry, &.{
        .{ .path = "cards.ziggy-schema", .bytes =
        \\$ = Cards
        \\
        \\struct Cards {
        \\    /// kreate: enum Card
        \\    cards: {:}Card,
        \\    pile: []Card,
        \\
        \\    struct Card {
        \\        power: int,
        \\    }
        \\}
        \\
        },
        .{ .path = "cards.ziggy", .bytes = document },
        .{ .path = "story.krt", .bytes = try std.mem.concat(arena, u8, &.{
            \\var top = @field(cards.pile, 1)
            \\var best = cards.cards.moth
            \\area a
            \\    cue c
            \\        top = @field(cards.pile, 0)
            \\        best = cards.cards.
            ,
            best,
            \\
            \\        do ? Go
            \\    end cue
            \\end area
            \\
        }) },
    });
}

test "data values load by their paths; one whose path is gone starts again" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const old = try kreate_testing.link(arena, try cards_entries(arena,
        \\.{
        \\    .cards = { "owl": .{ .power = 5 }, "moth": .{ .power = 3 } },
        \\    .pile = [.{ .power = 1 }, .{ .power = 2 }],
        \\}
        \\
    , "owl"));
    const played = try kreate_testing.story_of(arena, old, .unbound);
    _ = try kreate_testing.transcript(arena, played, "a", &.{});
    const bytes = try saved(arena, played);
    var dropped: [4]Dropped = undefined;
    const same = try kreate_testing.story_of(arena, old, .unbound);
    try testing.expectEqual(0, (try same.load_state(bytes, &dropped)).dropped_count);
    try testing.expectEqualSlices(u8, bytes, try saved(arena, same));
    // The owl is gone and the pile reordered: `best` starts again, `top` keeps its place.
    const new = try kreate_testing.link(arena, try cards_entries(arena,
        \\.{
        \\    .cards = { "moth": .{ .power = 4 } },
        \\    .pile = [.{ .power = 7 }, .{ .power = 8 }, .{ .power = 9 }],
        \\}
        \\
    , "moth"));
    const patched = try kreate_testing.story_of(arena, new, .unbound);
    const loaded = try patched.load_state(bytes, &dropped);
    try testing.expectEqual(1, loaded.dropped_count);
    try testing.expectEqual(.value, loaded.dropped[0].what);
    try testing.expectEqualStrings("best", loaded.dropped[0].path);
    const top = kreate_testing.value_of(patched, "top").?.data;
    const pile = &new.documents.reads[top.data_file].?.document;
    try testing.expectEqualStrings(".{ .power = 7 }", pile.text(top.node));
}

/// A cue of 8 nested asks, the innermost's option with a waiting use, and one in its rows.
fn nested_asks(arena: std.mem.Allocator, rows: []const u8) ![]const u8 {
    var source: std.Io.Writer.Allocating = .init(arena);
    const writer = &source.writer;
    try writer.writeAll("extern routine fight(foe) @wait\narea a\n    cue c\n");
    for (0..limits.waiting_asks_max) |depth| {
        try writer.splatByteAll(' ', 8 + depth * 8);
        try writer.writeAll("ask\n");
        try writer.splatByteAll(' ', 12 + depth * 8);
        try writer.print("do ? In {d}\n", .{depth + 1});
    }
    try writer.print("{s}\n", .{rows});
    for (0..limits.waiting_asks_max) |up| {
        const depth = limits.waiting_asks_max - 1 - up;
        try writer.splatByteAll(' ', 8 + depth * 8);
        try writer.writeAll("end ask\n");
        try writer.splatByteAll(' ', 8 + depth * 8);
        try writer.print("| Out {d}.\n", .{depth + 1});
    }
    try writer.writeAll("    end cue\nend area\n");
    return source.written();
}

test "§8.6.3: 8 asks wait, one inside the other, and a use inside them all" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = try nested_asks(arena, "fight(\"wolf\")\n| Won.");
    const picks: [limits.waiting_asks_max]u32 = @splat(1);
    try expect_round_trip(source, binder, "a", picks[1..], &.{ 1, 0 });
    try expect_round_trip(source, binder, "a", &picks, &.{0});
}

/// A stall whose nested `ask`s wait in unnamed options' rows, with `question` for the title of
/// the first.
fn stall(comptime question: []const u8) []const u8 {
    return
    \\area market
    \\    cue stall again
    \\        | {@cycle: Hello / Hi}.
    \\        ask
    \\            do ? 
    ++ question ++
        \\
        \\                | {@cycle: Ten / Nine} coins.
        \\                ask
        \\                    do ? Pay
        \\                        | Paid.
        \\                    do ? Pay
        \\                        | Paid twice.
        \\                    do again ? Haggle
        \\                        | No.
        \\                end ask
        \\            do again ? Look
        \\                | Fish.
        \\        end ask
        \\        go market
        \\    end cue
        \\end area
        \\
    ;
}

/// The entries of `source`, with the lock file a run writes after `before`.
fn locked(arena: std.mem.Allocator, source: []const u8, before: ?[]const u8) ![]const Entry {
    const entries = try arena.dupe(Entry, &.{.{ .path = "story.krt", .bytes = source }});
    return compiler.line_testing.with_lock(arena, entries, before);
}

/// Loads `bytes` into a fresh story of `entries` without a loss.
fn load_whole(
    arena: std.mem.Allocator,
    entries: []const Entry,
    bytes: []const u8,
) !*Story {
    const linked = try kreate_testing.link(arena, entries);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    var dropped: [4]Dropped = undefined;
    const result = try story.load_state(bytes, &dropped);
    try testing.expectEqual(0, result.dropped_count);
    return story;
}

/// What `story` plays on with `picks`.
fn played_on(arena: std.mem.Allocator, story: *Story, picks: []const u32) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    try kreate_testing.play_on(story, &text.writer, picks);
    return text.written();
}

test "§8.11.2: a save from before the first 'kreate lines' loads without a loss" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = comptime stall("What does it cost?");
    const entries = try locked(arena, source, null);
    // Up to the menu of the ask in an option's rows, with a history of each kind before it.
    const runs = [_][]const u32{ &.{}, &.{2}, &.{1}, &.{ 1, 3 }, &.{ 2, 1, 1 }, &.{ 1, 2, 2 } };
    for (runs) |before| {
        const old = try kreate_testing.story_of(arena, try linked_from(arena, source), .unbound);
        _ = try kreate_testing.transcript(arena, old, "market", before);
        const bytes = try saved(arena, old);
        const loaded = try load_whole(arena, entries, bytes);
        // The next save has the line IDs, and loads as well.
        const next = try saved(arena, loaded);
        try testing.expect(!std.mem.eql(u8, bytes, next));
        const again = try load_whole(arena, entries, next);
        try testing.expectEqualSlices(u8, next, try saved(arena, again));
        const after = [_]u32{ 1, 1, 1, 1 };
        const expected = try played_on(arena, old, &after);
        try testing.expectEqualStrings(expected, try played_on(arena, loaded, &after));
        try testing.expectEqualStrings(expected, try played_on(arena, again, &after));
    }
}

test "§8.11.2: a title edited before 'kreate lines' ran again keeps its option's save" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const first = try locked(arena, comptime stall("What does it cost?"), null);
    const lock = compiler.line_testing.lock_of(first);
    const edited = try locked(arena, comptime stall("How much is it?"), lock);
    const old = try kreate_testing.story_of(
        arena,
        try kreate_testing.link(arena, first),
        .unbound,
    );
    _ = try kreate_testing.transcript(arena, old, "market", &.{1});
    const bytes = try saved(arena, old);
    const loaded = try load_whole(arena, edited, bytes);
    try testing.expectEqualSlices(u8, bytes, try saved(arena, loaded));
    const after = [_]u32{1};
    try testing.expectEqualStrings(
        \\= menu
        \\  1. Pay
        \\  2. Pay
        \\  3. Haggle
        \\> 1
        \\Paid.
        \\= ran out in market
        \\
    , try played_on(arena, loaded, &after));
}
