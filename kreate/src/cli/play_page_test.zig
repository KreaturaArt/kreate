//! The page that a console keeps (spec §11.6.3): for the golden session of every sample, its
//! rows are what the console prints, and a session played again gives the same ones.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const kreate = @import("kreate");
const save_test_test = @import("save_test_test.zig");
const Bench = save_test_test.Bench;
const Stage = @import("play_stage.zig").Stage;

const Page = kreate.page.Page;
const Writer = std.Io.Writer;

/// Writes the rows as the console does, but for the menus, and what it says of a command.
fn write_rows(page: *const Page, writer: *Writer) !void {
    var turns_count: u32 = 0;
    for (page.list()) |*row| {
        try testing.expectEqual(turns_count, row.turns_before);
        turns_count += @intFromBool(row.kind.is_turn());
        const parts = page.parts_of(row);
        try testing.expectEqual(parts.speaker.len > 0, parts.name.len > 0);
        switch (row.kind) {
            .pick, .turn, .setting, .remark => continue,
            .answer, .watch => unreachable,
            .line, .bark => {
                for (page.spans_of(row)) |span| {
                    try testing.expect(span.start <= span.end and span.end <= parts.text.len);
                }
                if (parts.speaker.len > 0) try writer.print("{s}: ", .{parts.speaker});
                if (parts.tone.len > 0) try writer.print("({s}) ", .{parts.tone});
                try writer.print("| {s}", .{parts.text});
            },
            .call, .wait => try writer.print("{t} {s}", .{ row.kind, parts.text }),
            .ended => try writer.writeAll("ended"),
            .ran_out => try writer.print("ended: nothing left in {s}", .{parts.text}),
        }
        try writer.writeAll("\n");
    }
}

/// The lines of `printed` that are of the story, without its menus.
fn write_printed(printed: []const u8, writer: *Writer) !void {
    var lines = std.mem.splitScalar(u8, printed, '\n');
    var last: []const u8 = "";
    while (lines.next()) |line| {
        const is_story = std.mem.startsWith(u8, line, "| ") or
            std.mem.startsWith(u8, line, "call ") or
            std.mem.startsWith(u8, line, "wait ") or
            std.mem.startsWith(u8, line, "ended") or
            std.mem.indexOf(u8, line, ": | ") != null or
            std.mem.indexOf(u8, line, ": (") != null;
        // A title may have the signs of a line in it.
        const is_option = std.mem.startsWith(u8, line, "  ");
        if (!is_story or is_option) continue;
        // The use that waits is offered anew after a `set`.
        const is_anew = std.mem.startsWith(u8, line, "wait ") and std.mem.eql(u8, line, last);
        if (!is_anew) try writer.print("{s}\n", .{line});
        last = line;
    }
}

/// What is written in the script has its place there.
fn check_places(stage: *const Stage, page: *const Page) !void {
    const files = stage.take.console.runner.story.linked.files;
    var places_count: u32 = 0;
    for (page.list()) |*row| {
        const place = row.place orelse {
            try testing.expect(row.kind != .line and row.kind != .bark and row.kind != .pick);
            continue;
        };
        try testing.expect(place.file < files.len);
        try testing.expect(place.line >= 1 and place.column >= 1);
        places_count += 1;
    }
    try testing.expect(places_count > 0);
}

/// Counts what a follower is told.
const Count = struct {
    commands: u32 = 0,
    turns: u32 = 0,

    fn follower(count: *Count) kreate.console.Follower {
        return .{ .context = count, .acted = acted };
    }

    fn acted(context: *anyopaque, console: *kreate.console.Console, is_turn: bool) void {
        const count: *Count = @ptrCast(@alignCast(context));
        const run = &console.runner.story.run;
        // The steps are played.
        assert(!run.stepping and (run.waiting or console.runner.story.idle() or
            console.runner.story.waiting_use() != null));
        count.commands += 1;
        count.turns += @intFromBool(is_turn);
        assert(count.turns == console.page.?.turns_count);
    }
};

fn play_sample(
    arena: std.mem.Allocator,
    sample: *const save_test_test.Sample,
    cwd: std.Io.Dir,
) !void {
    var bench: Bench = .init(arena, cwd);
    const context = bench.context();
    const session = try arena.create(kreate.session.Session);
    const page = try arena.create(Page);
    page.clear();
    var stage = Stage.open(&context, sample.story, session) orelse
        return error.TestUnexpectedResult;
    defer stage.close();
    stage.take.console.page = page;
    var count: Count = .{};
    stage.take.console.follower = count.follower();
    for (try save_test_test.commands_of(arena, sample.commands)) |typed| {
        try testing.expectEqual(.acted, try stage.take.console.run_line(typed));
    }
    try testing.expectEqual(session.turns_count(), page.turns_count);
    const counted = count;
    try testing.expectEqual(page.turns_count, counted.turns);
    try check_places(&stage, page);
    var rows: Writer.Allocating = .init(arena);
    try write_rows(page, &rows.writer);
    var printed: Writer.Allocating = .init(arena);
    try write_printed(bench.out.written(), &printed.writer);
    try testing.expect(rows.written().len > 0);
    try testing.expectEqualStrings(printed.written(), rows.written());

    try testing.expect(stage.renew(false));
    page.clear();
    stage.take.console.page = page;
    count = .{};
    stage.take.console.follower = count.follower();
    try kreate.console_replay.play_again(stage.take.console, 0, .all);
    var again: Writer.Allocating = .init(arena);
    try write_rows(page, &again.writer);
    try testing.expectEqualStrings(rows.written(), again.written());
    try testing.expectEqual(counted, count);
}

test "the page of every sample's session is what the console prints" {
    for (&save_test_test.samples) |*sample| {
        var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var temporary = testing.tmpDir(.{});
        defer temporary.cleanup();
        try save_test_test.copy_sample(arena, sample, temporary.dir);
        play_sample(arena, sample, temporary.dir) catch |failure| {
            std.debug.print("{s}\n", .{sample.story});
            return failure;
        };
    }
}
