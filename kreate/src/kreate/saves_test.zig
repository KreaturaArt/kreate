//! Saves (saves.zig, spec §8.1, §8.11, docs/save_format.md): a test story's save, read back
//! by a reader of the format here and written as text, its canonical bytes across
//! declaration orders and files, and its pinned hashes.

const std = @import("std");
const testing = std.testing;
const runtime = @import("runtime");
const compiler = @import("compiler");
const events = @import("events.zig");
const story_module = @import("story.zig");
const saves = @import("saves.zig");
const kreate_testing = @import("testing.zig");

const Story = story_module.Story;
const Host = story_module.Host;
const EventSetting = story_module.EventSetting;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Entry = compiler.story_files.Entry;

/// A save's bytes, read in the order docs/save_format.md gives them.
const Reader = struct {
    bytes: []const u8,
    at: u32 = 0,

    fn take(reader: *Reader, count: u32) ![]const u8 {
        if (count > reader.bytes.len - reader.at) return error.TestUnexpectedResult;
        const taken = reader.bytes[reader.at..][0..count];
        reader.at += count;
        return taken;
    }

    fn byte(reader: *Reader) !u8 {
        return (try reader.take(1))[0];
    }

    fn word(reader: *Reader) !u32 {
        return std.mem.readInt(u32, (try reader.take(4))[0..4], .little);
    }

    fn long(reader: *Reader) !u64 {
        return std.mem.readInt(u64, (try reader.take(8))[0..8], .little);
    }

    fn text(reader: *Reader) ![]const u8 {
        return reader.take(try reader.word());
    }
};

const kinds = [_][]const u8{ "variable", "area", "cue", "option", "site" };
const waits = [_][]const u8{ "nothing", "menu", "use" };

/// The save of `story` as text, a line per entry, then the run and the queue.
fn dump(arena: std.mem.Allocator, story: *const Story) ![]const u8 {
    var bytes: std.Io.Writer.Allocating = .init(arena);
    try story.save_state(&bytes.writer);
    const saved = bytes.written();
    try testing.expectEqual(saved.len, try story.save_bytes());
    try testing.expectEqual(std.hash.Wyhash.hash(0, saved), try story.state_hash());
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    var reader: Reader = .{ .bytes = saved };
    try testing.expectEqualStrings(saves.magic, try reader.take(8));
    try testing.expectEqual(saves.format_version, try reader.word());
    const entries = try reader.word();
    try writer.print("pick {d}, running {d}, area \"{s}\"\n", .{
        try reader.word(),
        try reader.byte(),
        try reader.text(),
    });
    for (0..entries) |_| try dump_entry(&reader, writer);
    const waiting = try reader.byte();
    try writer.print("waits {s}, menu cue \"{s}\"\n", .{ waits[waiting], try reader.text() });
    for (0..try reader.word()) |_| try writer.print("joined {s}\n", .{try reader.text()});
    for (0..try reader.word()) |_| {
        const kind = kinds[try reader.byte()];
        const key = try reader.text();
        try writer.print("body {s} {s}, {d}\n", .{ kind, key, try reader.word() });
    }
    for (0..try reader.word()) |_| {
        try writer.writeAll("argument ");
        try dump_value(&reader, writer);
        try writer.writeAll("\n");
    }
    for (0..try reader.word()) |_| try writer.print("played {s}\n", .{try reader.text()});
    for (0..try reader.word()) |_| {
        const kind = std.enums.fromInt(events.Kind, try reader.byte()).?;
        const actor = try reader.text();
        try writer.print("queued {t}({s}{s})", .{ kind, actor, try reader.text() });
        for (0..try reader.word()) |_| {
            try writer.print(", {s} = ", .{try reader.text()});
            try dump_value(&reader, writer);
        }
        try writer.writeAll("\n");
    }
    try testing.expectEqual(saved.len, @as(usize, reader.at));
    return text.written();
}

fn dump_entry(reader: *Reader, writer: *std.Io.Writer) !void {
    const kind = try reader.byte();
    try writer.print("{s} {s}:", .{ kinds[kind], try reader.text() });
    switch (kind) {
        0 => {
            if (try reader.byte() == 1) {
                try writer.writeAll(" ");
                try dump_value(reader, writer);
            } else {
                try writer.writeAll(" none");
            }
        },
        1 => {
            const visits = try reader.word();
            try writer.print(" visits {d}, pick {d}", .{ visits, word_of(try reader.word()) });
            try writer.print(", stream {x}", .{try reader.long()});
            const left = try reader.word();
            if (left > 0) try writer.writeAll(", round");
            for (0..left) |_| try writer.print(" {s}", .{try reader.text()});
            const last = try reader.text();
            if (last.len > 0) try writer.print(", last {s}", .{last});
        },
        2, 3 => {
            for (0..2) |_| try writer.print(" {d}", .{word_of(try reader.word())});
            const joined = try reader.text();
            if (joined.len > 0) try writer.print(" {s}", .{joined});
            const fields: u32 = if (kind == 2) 3 else 2;
            for (0..fields) |_| try writer.print(" {d}", .{word_of(try reader.word())});
        },
        4 => try writer.print(" {d} {x}", .{ try reader.word(), try reader.long() }),
        else => return error.TestUnexpectedResult,
    }
    try writer.writeAll("\n");
}

/// `none` as -1, so it reads apart from a count.
fn word_of(word: u32) i64 {
    return if (word == std.math.maxInt(u32)) -1 else word;
}

fn dump_value(reader: *Reader, writer: *std.Io.Writer) !void {
    switch (try reader.byte()) {
        0 => try writer.print("{d}", .{@as(i32, @bitCast(try reader.word()))}),
        1 => try writer.print("{d}", .{@as(f32, @bitCast(try reader.word()))}),
        2 => try writer.writeAll(if (try reader.byte() == 1) "true" else "false"),
        3 => try writer.print("\"{s}\"", .{try reader.text()}),
        4 => {
            try writer.writeAll("{");
            for (0..try reader.word()) |index| {
                if (index > 0) try writer.writeAll(", ");
                try writer.print(".{s}", .{try reader.text()});
            }
            try writer.writeAll("}");
        },
        5, 6 => |tag| {
            try writer.print("{s} {s}", .{ if (tag == 5) "data" else "plural", try reader.text() });
            for (0..try reader.word()) |_| switch (try reader.byte()) {
                0 => try writer.print(".{s}", .{try reader.text()}),
                1 => try writer.print("[\"{s}\"]", .{try reader.text()}),
                2 => try writer.print("[{d}]", .{try reader.word()}),
                else => return error.TestUnexpectedResult,
            };
        },
        else => return error.TestUnexpectedResult,
    }
}

const no_heap: Heap = .{ .words = &.{} };

test "a fresh story's save: each entry under its key, a named option's its area's, in order" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
        \\var coins = 3
        \\var name = "Hilde"
        \\area market
        \\    var haggled = false
        \\    cue stall again
        \\        | {@cycle: Hello / Hi}.
        \\        do ? Buy
        \\        do haggle ? Haggle
        \\        do ? Buy
        \\    end cue
        \\end area
        \\
    , .unbound);
    try testing.expectEqualStrings(
        \\pick 0, running 0, area ""
        \\variable coins: 3
        \\area market: visits 0, pick -1, stream d8355c43ff918594
        \\option market.haggle: 0 -1 0 0
        \\variable market.haggled: none
        \\cue market.stall: 0 -1 0 0 0
        \\site market.stall, vary 1: 0 0
        \\option market.stall.~f7fada1494e8c450: 0 -1 0 0
        \\option market.stall.~f7fada1494e8c450, 2: 0 -1 0 0
        \\variable name: "Hilde"
        \\waits nothing, menu cue ""
        \\
    , try dump(arena, story));
}

test "a waiting ask: its bodies with their asks' ordinals, and the cues its step played" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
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
        \\            do ? Neither
        \\        end ask
        \\    end cue
        \\end area
        \\
    , .unbound);
    _ = try kreate_testing.transcript(arena, story, "a", &.{ 1, 1 });
    try testing.expectEqualStrings(
        \\pick 2, running 1, area "a"
        \\area a: visits 1, pick 0, stream 28d2053309d28531
        \\cue a.before: 1 0 1 1 1
        \\cue a.face_off: 1 0 1 1 1
        \\option a.face_off.~14c73e6c8ef6a357: 0 -1 0 0
        \\option a.face_off.~54a268bdb2951c68: 0 -1 0 0
        \\option a.face_off.~5aa96b610cbfb1d6: 0 -1 0 0
        \\option a.face_off.~8453b9116c24eb9e: 1 1 1 1
        \\option a.face_off.~8cd222007a20f74a: 1 2 1 1
        \\waits menu, menu cue ""
        \\body cue a.face_off, 2
        \\body option a.face_off.~8cd222007a20f74a, 1
        \\played a.before
        \\played a.face_off
        \\
    , try dump(arena, story));
}

test "a waiting use: its body, the use's ordinal and its arguments; a pending pick refuses" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const host: Host = .{
        .binds_routine = Binder.binds,
        .call_routine = Binder.call,
    };
    const story = try kreate_testing.story_from(arena,
        \\extern routine fight(foe, rounds) @wait
        \\extern routine shout(word)
        \\area a
        \\    cue arena
        \\        shout("hey")
        \\        fight("wolf", 3)
        \\        do ? On
        \\            fight("bear", 1)
        \\            shout("ho")
        \\            fight("boar", 2.5)
        \\    end cue
        \\end area
        \\
    , host);
    _ = try kreate_testing.transcript(arena, story, "a", &.{ 0, 1, 0 });
    try testing.expectEqualStrings(
        \\pick 1, running 1, area "a"
        \\area a: visits 1, pick 0, stream 28d2053309d28531
        \\cue a.arena: 1 0 1 1 1
        \\option a.arena.~747efba8ea3ac4ff: 1 1 1 1
        \\waits use, menu cue ""
        \\body option a.arena.~747efba8ea3ac4ff, 2
        \\argument "boar"
        \\argument 2.5
        \\
    , try dump(arena, story));
    try story.@"resume"();
    try testing.expectError(error.StepPending, story.state_hash());
    var bytes: std.Io.Writer.Allocating = .init(arena);
    try testing.expectError(error.StepPending, story.save_state(&bytes.writer));
    try testing.expectEqual(0, bytes.written().len);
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

test "a shuffled area's round, histories after picks, and a cue's own menu that waits" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena,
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
    , .unbound);
    _ = try kreate_testing.transcript(arena, story, "a", &.{1});
    try testing.expectEqualStrings(
        \\pick 1, running 1, area "a"
        \\area a: visits 1, pick 0, stream a1afec1906fc7585, round two, last one
        \\cue a.one: 1 1 1 1 1
        \\site a.one, vary 1: 1 102
        \\option a.one.~e36ab2ec394e4331: 0 -1 0 0
        \\cue a.three: 1 0 1 1 1
        \\option a.three.~426d5810ccf364b2: 1 1 1 1
        \\cue a.two: 0 -1 0 0 0
        \\option a.two.~f6b2fd3802a86b7c: 0 -1 0 0
        \\waits menu, menu cue "a.one"
        \\
    , try dump(arena, story));
}

test "sets by their items' names, data by its path, queued events' settings by name" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const entries = try arena.dupe(Entry, &.{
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
        .{ .path = "cards.ziggy", .bytes =
        \\.{
        \\    .cards = {
        \\        "owl": .{ .power = 5 },
        \\        "moth": .{ .power = 3 },
        \\    },
        \\    .pile = [.{ .power = 1 }, .{ .power = 2 }],
        \\}
        \\
        },
        .{ .path = "story.krt", .bytes =
        \\enum Moment: .knock
        \\enum Fruit: .pear, .apple, .zest
        \\var hand = .owl + .moth + .pear + .zest
        \\var deck = cards.cards
        \\var owl = cards.cards.owl
        \\var second = @field(cards.pile, 1)
        \\on happen(.knock): door
        \\area talk
        \\    cue c again
        \\        do again ? Stay
        \\    end cue
        \\end area
        \\area door
        \\    var who = 0
        \\    var what = .pear
        \\    cue c again
        \\        | Knock.
        \\    end cue
        \\end area
        \\
        },
    });
    const linked = try kreate_testing.link(arena, entries);
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    var words: [64]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    const apple = try story.item_value(story.find_item("apple").?, &heap);
    try story.start(story.find_area("talk").?, &.{}, &no_heap);
    _ = try story.step();
    const settings: []const EventSetting = &.{
        .{ .name = "who", .value = .{ .whole = 2 } },
        .{ .name = "what", .value = apple },
    };
    try testing.expectEqual(.queued, try story.happen("knock", .{
        .settings = settings,
        .heap = &heap,
    }));
    try testing.expectEqualStrings(
        \\pick 0, running 1, area "talk"
        \\variable deck: data cards.cards
        \\area door: visits 0, pick -1, stream 7802259b01ad6922
        \\cue door.c: 0 -1 0 0 0
        \\variable door.what: none
        \\variable door.who: none
        \\variable hand: {.moth, .owl, .pear, .zest}
        \\variable owl: data cards.cards["owl"]
        \\variable second: data cards.pile[1]
        \\area talk: visits 1, pick 0, stream 9a68451758d09903
        \\cue talk.c: 1 0 1 1 0
        \\option talk.c.~7885c6aa3bd4a517: 0 -1 0 0
        \\waits menu, menu cue "talk.c"
        \\queued happen(knock), what = {.apple}, who = 2
        \\
    , try dump(arena, story));
}

/// The save of the story of `entries` after a run from `area` with `picks`.
fn save_after(
    arena: std.mem.Allocator,
    entries: []const Entry,
    area: []const u8,
    picks: []const u32,
) ![]const u8 {
    const linked = try kreate_testing.link(arena, try arena.dupe(Entry, entries));
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    _ = try kreate_testing.transcript(arena, story, area, picks);
    var bytes: std.Io.Writer.Allocating = .init(arena);
    try story.save_state(&bytes.writer);
    try testing.expectEqual(std.hash.Wyhash.hash(0, bytes.written()), try story.state_hash());
    return bytes.written();
}

const market =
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
    \\
;
const dock =
    \\area dock
    \\    cue wait again
    \\        | {@shuffle: Gulls / Waves / Wind}. Coins {coins}.
    \\        do again ? Back
    \\            go market
    \\    end cue
    \\end area
    \\
;

test "the same picks give the same bytes whatever the declaration order and the files" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const picks: []const u32 = &.{ 1, 1, 1, 2, 1 };
    const one_file = try save_after(arena, &.{.{
        .path = "story.krt",
        .bytes = "var coins = 3\nvar name = \"Hilde\"\n" ++ market ++ dock,
    }}, "market", picks);
    const reordered = try save_after(arena, &.{.{
        .path = "story.krt",
        .bytes = dock ++ "var name = \"Hilde\"\n" ++ market ++ "var coins = 3\n",
    }}, "market", picks);
    const two_files = try save_after(arena, &.{
        .{ .path = "dock.krt", .bytes = "var coins = 3\n" ++ dock },
        .{ .path = "story.krt", .bytes = market ++ "var name = \"Hilde\"\n" },
    }, "market", picks);
    try testing.expectEqualSlices(u8, one_file, reordered);
    try testing.expectEqualSlices(u8, one_file, two_files);
    const other_picks = try save_after(arena, &.{.{
        .path = "story.krt",
        .bytes = "var coins = 3\nvar name = \"Hilde\"\n" ++ market ++ dock,
    }}, "market", &.{ 2, 1 });
    try testing.expect(!std.mem.eql(u8, one_file, other_picks));
}

test "pinned hashes: a fresh sample and one after picks" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link_sample(arena, "00_showcase.krt");
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    // A change to the format, to the sample or to Zig's Wyhash changes these.
    try testing.expectEqual(726271951598783042, try story.state_hash());
    _ = try kreate_testing.transcript(arena, story, "stall", &.{ 1, 1 });
    try testing.expectEqual(7123383080353367077, try story.state_hash());
}

test "§8.1: the level isn't state: a save and its hash are the same whichever is loaded" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link(arena, &.{
        .{ .path = "fair/fair.krt", .bytes = "var coins = 3\n" },
        .{ .path = "story.krt", .bytes =
        \\area a
        \\    cue c
        \\        | Hi.
        \\    end cue
        \\end area
        \\
        },
    });
    const story = try kreate_testing.story_of(arena, linked, .unbound);
    const before = try story.state_hash();
    try story.set_level("fair");
    try testing.expectEqual(before, try story.state_hash());
}
