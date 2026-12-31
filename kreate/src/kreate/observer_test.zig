//! The story's observer (observer.zig, spec §11.3.8): told of each call that acted, each
//! step and each extern the host answered, in order; of nothing that was refused.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const runtime = @import("runtime");
const observer = @import("observer.zig");
const host_module = @import("host.zig");
const krtest_write = @import("krtest_write.zig");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");

const Story = story_module.Story;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Writer = std.Io.Writer;

const source =
    \\enum Goods: .bun
    \\var gold = 0
    \\extern function luck() = 1
    \\extern routine pay(amount)
    \\extern routine choose() @wait
    \\character pip
    \\    | Pip
    \\    on talk: greets
    \\    on near: calls
    \\end character
    \\area greets
    \\    cue c
    \\        pip: | Luck {luck()}, gold {gold}.
    \\        pay(2)
    \\        | Paid.
    \\        choose()
    \\        @seed_random(3)
    \\        do ? Go
    \\            | Gone.
    \\        do ? Break
    \\            | {1 / (1 - 1)}
    \\    end cue
    \\end area
    \\area calls bark
    \\    cue c again
    \\        pip: | Ahoy!
    \\    end cue
    \\end area
    \\
;

/// Writes each notice as a line.
const Log = struct {
    out: Writer.Allocating,
    /// Whether to write each cue that plays and option that is taken too.
    plays: bool = false,

    fn observe(context: *anyopaque, story: *Story, notice: observer.Notice) void {
        const log: *Log = @ptrCast(@alignCast(context));
        if (!log.plays and (notice == .played or notice == .taken)) return;
        write(&log.out.writer, story, notice) catch unreachable;
    }

    fn write(out: *Writer, story: *Story, notice: observer.Notice) Writer.Error!void {
        try out.print("{t}", .{notice});
        switch (notice) {
            .start => |start| {
                try out.writeAll(" ");
                const tables = &story.linked.tables;
                const declaration = tables.areas[start.area].declaration.to_int();
                try krtest_write.write_path(story, out, declaration);
            },
            .send => |send| try out.print(" {t} {s} {t}", .{ send.kind, send.actor.?, send.sent }),
            .pick => |place| {
                const title = story.offered()[place].title;
                try out.print(" {s}", .{story.run.menu.text_of(story.run.menu.lines[title].text)});
            },
            .set => |set| {
                try out.print(" {s} ", .{set.path});
                try krtest_write.write_value(story, out, set.value, set.heap);
            },
            .seen, .set_data, .translate_data, .clear_data => |path| try out.print(" {s}", .{path}),
            .seed => |seed| try out.print(" {d}", .{seed}),
            .level => |level| try out.print(" {s}", .{level orelse "none"}),
            .language => |code| try out.print(" {s}", .{code orelse "source"}),
            .step => |step| try out.print(" {t}, {d} lines", .{
                step.end,
                story.run.output.lines_count,
            }),
            .failed => |failure| try out.print(" {t}", .{failure}),
            .function => |call| {
                try out.writeAll(" ");
                try krtest_write.write_value(story, out, call.result, call.heap);
            },
            .routine => |call| {
                try out.writeAll(" ");
                const routine = call.routine;
                try krtest_write.write_call(story, out, "of", routine, call.arguments, call.heap);
            },
            .played => |cue| {
                const declaration = story.linked.tables.cues[cue].declaration.to_int();
                try out.writeAll(" ");
                try krtest_write.write_path(story, out, declaration);
            },
            .taken => |option| {
                try out.writeAll(" ");
                try story.write_option_path(option, out);
            },
            .passed => |passed| try out.print(" {t}", .{passed.why}),
            .skipped => |skipped| {
                const tables = &story.linked.tables;
                const declaration = tables.areas[skipped.area].declaration.to_int();
                try out.print(" {t} ", .{skipped.event.kind});
                try krtest_write.write_path(story, out, declaration);
            },
            .answered => |answered| {
                try out.print(" {t} ", .{answered.event.kind});
                const area = answered.area orelse return out.writeAll("none\n");
                const declaration = story.linked.tables.areas[area].declaration.to_int();
                try krtest_write.write_path(story, out, declaration);
            },
            .@"resume", .stop, .reset, .load, .reload => {},
        }
        try out.writeAll("\n");
    }
};

fn binds(context: ?*anyopaque, record: u32) bool {
    _ = context;
    _ = record;
    return true;
}

fn luck(_: ?*anyopaque, _: u32, _: []const Value, _: *Heap) runtime.evaluate.Error!?Value {
    return .{ .whole = 7 };
}

/// The host sets a variable as it is paid.
fn pay(_: ?*anyopaque, story: *Story, _: u32, arguments: []const Value, heap: *const Heap) void {
    if (arguments.len == 1) story.set_value("gold", arguments[0], heap) catch unreachable;
}

const host: host_module.Host = .{
    .binds_function = binds,
    .call_function = luck,
    .binds_routine = binds,
    .call_routine = pay,
};

test "§11.3.8: a story's observer is told what acted, and what came of it" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, source, host);
    var log: Log = .{ .out = .init(arena) };
    story.observer = .{ .context = &log, .observe = Log.observe };
    const heap: Heap = .{ .words = &.{} };

    story.seed(5);
    try story.set_level(null);
    try testing.expectError(error.UnknownPath, story.set_level("nowhere"));
    try story.set_value("gold", .{ .whole = 9 }, &heap);
    try story.mark_seen("calls");
    try testing.expectEqual(.started, try story.talk("pip", .{}));
    try testing.expectError(error.RunActive, story.start(story.find_area("greets").?, &.{}, &heap));
    _ = try story.step();
    try testing.expectEqual(.barked, try story.near("pip", .{}));
    try story.@"resume"();
    _ = try story.step();
    const saved = try arena.alloc(u8, @intCast(try story.save_bytes()));
    var writer: Writer = .fixed(saved);
    try story.save_state(&writer);
    try story.pick(0);
    try testing.expectError(error.StepPending, story.save_bytes());
    _ = try story.step();
    _ = try story.load_state(saved, &.{});
    try story.pick(1);
    try testing.expectError(error.DivisionByZero, story.step());
    try story.reset(&.{});
    try story.start(story.find_area("greets").?, &.{}, &heap);
    try story.stop();

    try testing.expectEqualStrings(
        \\seed 5
        \\level none
        \\set gold 9
        \\seen calls
        \\answered talk greets
        \\send talk pip started
        \\function 7
        \\routine of pay(2)
        \\set gold 2
        \\routine of choose()
        \\step waiting, 2 lines
        \\answered near calls
        \\send near pip barked
        \\resume
        \\step menu, 0 lines
        \\pick Go
        \\step menu, 1 lines
        \\load
        \\pick Break
        \\failed DivisionByZero
        \\reset
        \\start greets
        \\stop
        \\
    , log.out.written());
}

test "§11.3.8: an observer hears why areas were skipped, for an event that waited too" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try kreate_testing.story_from(arena_state.allocator(),
        \\enum Goods: .bun, .roll
        \\var gold = 0
        \\actor stall "Stall"
        \\on use(stall): deal or haggle or offer
        \\on talk(stall): deal
        \\area deal
        \\    cue aside side
        \\        | Psst.
        \\    end cue
        \\    cue rich
        \\        needs true
        \\        needs gold > 5
        \\        | You are rich.
        \\        with aside
        \\    end cue
        \\end area
        \\area haggle
        \\    cue hello once
        \\        | Hello.
        \\    end cue
        \\end area
        \\area offer
        \\    cue poor
        \\        needs gold > 5
        \\        | Never.
        \\    end cue
        \\    cue all again
        \\        | A bun?
        \\        finish
        \\    end cue
        \\end area
        \\
    , .unbound);
    var log: Log = .{ .out = .init(arena_state.allocator()) };
    story.observer = .{ .context = &log, .observe = Log.observe };
    try testing.expectEqual(.started, try story.send(.use, "stall", "bun", .{}));
    try testing.expectEqual(.queued, try story.send(.use, "stall", "roll", .{}));
    try testing.expectEqual(.queued, try story.talk("stall", .{}));
    _ = try story.step();
    try story.stop();
    try testing.expectEqualStrings(
        \\passed side
        \\passed needs
        \\skipped use deal
        \\answered use haggle
        \\send use stall started
        \\send use stall queued
        \\send talk stall queued
        \\passed side
        \\passed needs
        \\skipped use deal
        \\passed nothing_to_show
        \\skipped use haggle
        \\passed needs
        \\answered use offer
        \\step ran_out, 1 lines
        \\passed side
        \\passed needs
        \\skipped talk deal
        \\answered talk none
        \\stop
        \\
    , log.out.written());
}

test "§11.3.8: an observer hears each cue that plays and each option that is taken" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const story = try kreate_testing.story_from(arena_state.allocator(),
        \\area a
        \\    cue menu
        \\        | Hello.
        \\        do go_on ? Go
        \\            go b
        \\        do dear ? Dear
        \\            wants false
        \\            else: | No.
        \\        with aside
        \\    end cue
        \\    cue aside side
        \\        | Psst.
        \\    end cue
        \\end area
        \\area b
        \\    cue last
        \\        do on_it_goes
        \\            finish
        \\    end cue
        \\end area
        \\
    , .unbound);
    var log: Log = .{ .out = .init(arena_state.allocator()), .plays = true };
    story.observer = .{ .context = &log, .observe = Log.observe };
    try testing.expect(try story.would_play(story.find_area("a").?, &.{}, &.{ .words = &.{} }));
    try story.start(story.find_area("a").?, &.{}, &.{ .words = &.{} });
    _ = try story.step();
    try story.pick(1);
    _ = try story.step();
    try story.pick(0);
    _ = try story.step();
    try testing.expectEqualStrings(
        \\start a
        \\played a.menu
        \\played a.aside
        \\step menu, 2 lines
        \\pick Dear
        \\step menu, 1 lines
        \\taken a.go_on
        \\pick Go
        \\played b.last
        \\taken b.on_it_goes
        \\step finished, 0 lines
        \\
    , log.out.written());
}

test "§11.3.8: a reload is told before the swap, and keeps the observer" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const story = try kreate_testing.story_from(arena, source, host);
    var log: Log = .{ .out = .init(arena) };
    story.observer = .{ .context = &log, .observe = Log.observe };
    const linked = story.linked;
    const alignment = comptime std.mem.Alignment.fromByteUnits(story_module.alignment_max);
    const bytes: usize = @intCast(try story.reload_memory_bytes(linked));
    _ = try story.reload(linked, try arena.alignedAlloc(u8, alignment, bytes), &.{});
    story.seed(1);
    try testing.expectEqualStrings("reload\nseed 1\n", log.out.written());
}
