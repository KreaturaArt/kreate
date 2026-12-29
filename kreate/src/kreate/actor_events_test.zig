//! The events about an actor (events.zig, spec §8.7, §8.9): `talk`, `near`, `enter` and
//! `use`, sent to a story of three levels, each written out with what it did and the lines
//! it played.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const events = @import("events.zig");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");
const Output = @import("output.zig").Output;

const Entry = compiler.story_files.Entry;
const EventSetting = story_module.EventSetting;
const Story = story_module.Story;

/// An area that says `text` each time.
fn area(comptime name: []const u8, comptime text: []const u8) []const u8 {
    return "area " ++ name ++ "\n    var who = 0\n    cue c again\n        | " ++ text ++
        "\n    end cue\nend area\n";
}

const root = "enum Goods: .herring, .bun\nenum Tool: .lantern\n" ++
    \\area busy
    \\    cue c again
    \\        do again ? Stay
    \\    end cue
    \\end area
    \\
;
const harbour =
    \\character pip
    \\    | Pip
    \\    actor "Pip"
    \\    on talk: pip_talks
    \\    on near: pip_calls
    \\    on use: pip_shrugs
    \\    on use(.Goods): pip_eats
    \\    on use(.herring): pip_loves_herring
    \\end character
    \\character voice
    \\    | A voice
    \\    on talk: voice_talks
    \\end character
    \\area pip_calls bark
    \\    cue c again
    \\        pip: | Ahoy!
    \\    end cue
    \\end area
    \\
++ area("pip_talks", "Pip talks.") ++ area("pip_shrugs", "Pip shrugs.") ++
    area("pip_eats", "Pip eats it.") ++ area("pip_loves_herring", "Herring!") ++
    area("voice_talks", "The voice talks.");
const fair =
    \\actor gate "FairGate"
    \\actor board "Board"
    \\on enter(gate): walk_in
    \\on use(board): board_shrugs
    \\on use(board, .lantern): board_lit
    \\on talk(harbour.pip): pip_at_fair
    \\on use(harbour.pip, .Tool): pip_admires
    \\
++ area("walk_in", "Through the gate, {who}.") ++ area("board_shrugs", "The board hangs.") ++
    area("board_lit", "The board, lit.") ++ area("pip_at_fair", "Pip at the fair.") ++
    area("pip_admires", "Pip admires it.");
const files = [_]Entry{
    .{ .path = "fair/fair.krt", .bytes = fair },
    .{ .path = "harbour/harbour.krt", .bytes = harbour },
    .{ .path = "market/market.krt", .bytes = area("empty", "Nothing.") },
    .{ .path = "story.krt", .bytes = root },
};

fn story_of(arena: std.mem.Allocator, entries: []const Entry) !*Story {
    const linked = try kreate_testing.link(arena, try arena.dupe(Entry, entries));
    return kreate_testing.story_of(arena, linked, .unbound);
}

/// Sends the event `sent` spells, `talk Pip` or `use Pip bun`.
fn send_spelled(story: *Story, sent: []const u8) !story_module.Sent {
    var words = std.mem.splitScalar(u8, sent, ' ');
    const kind = std.meta.stringToEnum(events.Kind, words.first()).?;
    return story.send(kind, words.next(), words.next(), .{});
}

/// Sends each event, written out as `talk fair.gate: started`, then a bark's lines or the
/// first step's.
fn write_sends(story: *Story, writer: *std.Io.Writer, all: []const []const u8) !void {
    for (all) |sent| {
        const result = try send_spelled(story, sent);
        try writer.print("{s}: {t}\n", .{ sent, result });
        switch (result) {
            .barked => try kreate_testing.write_lines(story, &story.run.bark, writer),
            .started => {
                _ = try story.step();
                try kreate_testing.write_lines(story, &story.run.output, writer);
            },
            else => {},
        }
    }
}

fn expect_sends(level: ?[]const u8, sent: []const []const u8, expected: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try story_of(arena, &files);
    try story.set_level(level);
    var text: std.Io.Writer.Allocating = .init(arena);
    try write_sends(story, &text.writer, sent);
    try testing.expectEqualStrings(expected, text.written());
}

test "§8.7.1: an actor by its path or its handle; another kind of actor is unknown" {
    try expect_sends(null, &.{
        "talk harbour.pip",      "talk Pip",       "near Pip",
        "enter fair.gate",       "enter FairGate", "talk harbour.voice",
        "talk FairGate",         "near fair.gate", "enter Pip",
        "talk harbour",          "talk pip",       "talk nobody",
        "talk harbour.pip_eats", "use Pip moon",
    },
        \\talk harbour.pip: started
        \\Pip talks.
        \\talk Pip: started
        \\Pip talks.
        \\near Pip: barked
        \\pip [Pip] : Ahoy!
        \\enter fair.gate: started
        \\Through the gate, 0.
        \\enter FairGate: started
        \\Through the gate, 0.
        \\talk harbour.voice: started
        \\The voice talks.
        \\talk FairGate: unanswered
        \\near fair.gate: unknown
        \\enter Pip: unknown
        \\talk harbour: unknown
        \\talk pip: unknown
        \\talk nobody: unknown
        \\talk harbour.pip_eats: unknown
        \\use Pip moon: unknown
        \\
    );
}

test "an actor's path is tried before another's handle" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = "actor sign \"gate\"\nactor gate \"sign\"\non talk(sign): at_sign\n" ++
        "on talk(gate): at_gate\n" ++ comptime (area("at_sign", "Sign.") ++
        area("at_gate", "Gate."));
    const story = try story_of(arena, &.{.{ .path = "story.krt", .bytes = source }});
    var text: std.Io.Writer.Allocating = .init(arena);
    try write_sends(story, &text.writer, &.{ "talk sign", "talk gate" });
    try testing.expectEqualStrings(
        \\talk sign: started
        \\Sign.
        \\talk gate: started
        \\Gate.
        \\
    , text.written());
}

test "§8.7.2: `use` is answered by the line of its item, of its enum, then without one" {
    try expect_sends(null, &.{
        "use Pip herring",   "use Pip bun",   "use Pip lantern",
        "use Board lantern", "use Board bun", "use FairGate bun",
    },
        \\use Pip herring: started
        \\Herring!
        \\use Pip bun: started
        \\Pip eats it.
        \\use Pip lantern: started
        \\Pip shrugs.
        \\use Board lantern: started
        \\The board, lit.
        \\use Board bun: started
        \\The board hangs.
        \\use FairGate bun: unanswered
        \\
    );
}

test "§8.9.2: a level with a line for a character answers it alone, for every event" {
    try expect_sends("fair", &.{
        "talk Pip",           "near Pip",
        "use Pip lantern",    "use Pip herring",
        "talk harbour.voice",
    },
        \\talk Pip: started
        \\Pip at the fair.
        \\near Pip: unanswered
        \\use Pip lantern: started
        \\Pip admires it.
        \\use Pip herring: unanswered
        \\talk harbour.voice: started
        \\The voice talks.
        \\
    );
    // The market has none, and a prop's lines apply whatever level is loaded (§8.9.3).
    try expect_sends("market", &.{
        "talk Pip", "use Pip herring", "enter FairGate",
    },
        \\talk Pip: started
        \\Pip talks.
        \\use Pip herring: started
        \\Herring!
        \\enter FairGate: started
        \\Through the gate, 0.
        \\
    );
}

fn start_busy(story: *Story) !void {
    try story.start(story.find_area("busy").?, &.{}, &.{ .words = &.{} });
    _ = try story.step();
}

test "§8.7.5–7: an actor event's settings, and its results during a run" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try story_of(arena_state.allocator(), &files);
    const who: []const EventSetting = &.{.{ .name = "who", .value = .{ .whole = 3 } }};
    const wrong: []const EventSetting = &.{.{ .name = "nobody", .value = .{ .whole = 3 } }};
    try testing.expectEqual(.started, try story.enter("FairGate", .{ .settings = who }));
    _ = try story.step();
    const output = &story.run.output;
    const line = output.text_of(output.lines[0].text);
    try testing.expectEqualStrings("Through the gate, 3.", line);
    try testing.expectEqual(.unknown, try story.enter("FairGate", .{ .settings = wrong }));

    try start_busy(story);
    try testing.expectEqual(.unknown, try story.enter("FairGate", .{ .settings = wrong }));
    try testing.expectEqual(.barked, try story.near("Pip", .{}));
    try testing.expectEqual(.dropped, try story.talk("Pip", .{ .drop_if_busy = true }));
    try testing.expectEqual(.unanswered, try story.talk("FairGate", .{}));
    for (0..16) |_| try testing.expectEqual(.queued, try story.use("Pip", "bun", .{}));
    try testing.expectEqual(.busy, try story.talk("Pip", .{}));
}

const moments = "enum Moment: .bell\non happen(.bell): rings\n" ++ area("rings", "Ding.");

fn saved(arena: std.mem.Allocator, story: *const Story) ![]const u8 {
    var bytes: std.Io.Writer.Allocating = .init(arena);
    try story.save_state(&bytes.writer);
    return bytes.written();
}

/// The lines of the runs that the queue starts once the run ends.
fn play_queue(arena: std.mem.Allocator, story: *Story) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    try story.stop();
    for (0..limits_queued) |_| {
        if (story.idle()) break;
        _ = try story.step();
        try kreate_testing.write_lines(story, &story.run.output, &text.writer);
    }
    try testing.expect(story.idle());
    return text.written();
}

const limits_queued = @import("core").limits.queued_events_max + 1;

test "queued events of every kind: saved, loaded, and answered by the level then loaded" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var entries = files;
    entries[3].bytes = root ++ moments;
    // Not a bark, so it waits too.
    entries[1].bytes = try std.mem.replaceOwned(u8, arena, harbour, "bark\n", "\n");
    const story = try story_of(arena, &entries);
    try start_busy(story);
    const who: []const EventSetting = &.{.{ .name = "who", .value = .{ .whole = 3 } }};
    try testing.expectEqual(.queued, try story.talk("Pip", .{}));
    try testing.expectEqual(.queued, try story.near("Pip", .{}));
    try testing.expectEqual(.queued, try story.enter("FairGate", .{ .settings = who }));
    try testing.expectEqual(.queued, try story.use("Pip", "lantern", .{}));
    try testing.expectEqual(.queued, try story.use("Board", "bun", .{}));
    try testing.expectEqual(.queued, try story.happen("bell", .{}));
    const bytes = try saved(arena, story);

    const loaded = try story_of(arena, &entries);
    try testing.expectEqual(0, (try loaded.load_state(bytes, &.{})).dropped_count);
    try testing.expectEqualSlices(u8, bytes, try saved(arena, loaded));
    // The level changes before the run ends: the fair answers for Pip, without `near`.
    try loaded.set_level("fair");
    try testing.expectEqualStrings(
        \\Pip at the fair.
        \\Through the gate, 3.
        \\Pip admires it.
        \\The board hangs.
        \\Ding.
        \\
    , try play_queue(arena, loaded));
    try testing.expectEqualStrings(
        \\Pip talks.
        \\pip [Pip] : Ahoy!
        \\Through the gate, 3.
        \\Pip shrugs.
        \\The board hangs.
        \\Ding.
        \\
    , try play_queue(arena, story));
}

test "patched: a queued event whose actor is gone, or of another kind now, is dropped" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try story_of(arena, &files);
    try start_busy(story);
    for ([_][]const u8{
        "talk Pip",
        "enter FairGate",
        "use Board lantern",
        "use Pip bun",
    }) |sent| try testing.expectEqual(.queued, try send_spelled(story, sent));
    // The gate is a character now, the board is gone, and so are buns.
    var entries = files;
    entries[0].bytes = "character gate\n    | Gate\n    actor \"FairGate\"\nend character\n";
    entries[3].bytes = try std.mem.replaceOwned(u8, arena, root, ", .bun", "");
    const patched = try story_of(arena, &entries);
    var dropped: [64]Story.Dropped = undefined;
    const loaded = try patched.load_state(try saved(arena, story), &dropped);
    var text: std.Io.Writer.Allocating = .init(arena);
    for (loaded.dropped) |each| {
        if (each.what != .event) continue;
        try text.writer.print("{s}{s}{s}\n", .{
            each.path,
            if (each.name.len > 0) " " else "",
            each.name,
        });
    }
    try testing.expectEqualStrings(
        \\fair.gate
        \\fair.board lantern
        \\harbour.pip bun
        \\
    , text.written());
    try testing.expectEqualStrings("Pip talks.\n", try play_queue(arena, patched));
}

/// Each line of `output` and its sender: `Ding. 7`, or `Ding. -` without one.
fn write_senders(output: *const Output, writer: *std.Io.Writer) !void {
    for (output.lines[0..output.lines_count]) |line| {
        try writer.print("{s} ", .{output.text_of(line.text)});
        if (line.sender) |sender| {
            try writer.print("{d}\n", .{sender});
        } else {
            try writer.writeAll("-\n");
        }
    }
}

test "§12.2.4: an event's sender goes with its run's lines, a bark's, and a queued event's" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var entries = files;
    entries[2].bytes =
        \\actor chest "Chest"
        \\on talk(chest): opens
        \\area opens
        \\    cue c
        \\        | Locked.
        \\        do ? Knock
        \\            | Knocked.
        \\            finish
        \\    end cue
        \\end area
        \\
    ;
    const story = try story_of(arena, &entries);
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer = &text.writer;
    const run = &story.run;
    try testing.expectEqual(.started, try story.talk("Chest", .{ .sender = 7 }));
    _ = try story.step();
    try write_senders(&run.output, writer);
    const saved_run = try saved(arena, story);
    // The state knows no sender: the hash is that of a run without one.
    const unsent = try story_of(arena, &entries);
    try testing.expectEqual(.started, try unsent.talk("Chest", .{}));
    _ = try unsent.step();
    try testing.expectEqual(try unsent.state_hash(), try story.state_hash());

    try testing.expectEqual(.barked, try story.near("Pip", .{ .sender = 8 }));
    try write_senders(&run.bark, writer);
    try testing.expectEqual(.barked, try story.near("Pip", .{}));
    try write_senders(&run.bark, writer);
    try testing.expectEqual(.queued, try story.talk("Pip", .{ .sender = 9 }));
    try testing.expectEqual(.queued, try story.enter("FairGate", .{}));
    try testing.expectEqual(.queued, try story.use("Pip", "bun", .{ .sender = 10 }));
    // The step that ends the run gives its lines, though the queue started the next one.
    try story.pick(0);
    for (0..4) |_| {
        _ = try story.step();
        try write_senders(&run.output, writer);
    }
    try testing.expect(story.idle());
    try testing.expectEqualStrings(
        \\Locked. 7
        \\Ahoy! 8
        \\Ahoy! -
        \\Knocked. 7
        \\Pip talks. 9
        \\Through the gate, 0. -
        \\Pip eats it. 10
        \\
    , text.written());

    // A load forgets it.
    _ = try story.load_state(saved_run, &.{});
    try story.pick(0);
    _ = try story.step();
    text.clearRetainingCapacity();
    try write_senders(&run.output, writer);
    try testing.expectEqualStrings("Knocked. -\n", text.written());
}
