//! `kreate watch [DIR] [--notes]` (spec §11.4.1): runs `kreate check`, then again after every save,
//! until it is stopped. It hands the story to no game: a dev build watches its own
//! (§11.3.7).
//!
//! Each report names the files that differ from the report before, then holds what
//! `kreate check` prints. It is made in memory that the next one uses again, so a long run
//! holds no more than its largest story took.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const check = @import("check.zig");
const Context = @import("context.zig").Context;
const story = @import("story.zig");
const Status = @import("root.zig").Status;

const Change = kreate.WatcherChange;
const Watcher = kreate.Watcher;

/// How often the files are looked at: half the time they must be quiet, as `Watcher` does.
const poll_interval_ms = 50;

pub fn watch(context: *const Context, arguments: []const []const u8) Status {
    const options = check.Options.parse(arguments) orelse {
        context.err.writeAll("usage: kreate watch [DIR] [--notes]\n") catch {};
        return .usage;
    };
    var watching = Watching.init(context, options.path, .{}) catch |failure| {
        story.report_walk(context, options.path, failure);
        return .failed;
    };
    defer watching.deinit();
    watching.are_notes_listed = options.are_notes_listed;
    watching.report();
    // Until it is stopped: by the terminal, or because what it writes is read no more.
    while (true) {
        watching.poll_at(.now(context.io, .awake)) catch return .failed;
        std.Io.sleep(context.io, .fromMilliseconds(poll_interval_ms), .awake) catch return .ok;
    }
}

/// What ends a watch: an output that is closed, or the process itself.
const Stopped = std.Io.Writer.Error || std.mem.Allocator.Error || std.Io.Cancelable;

/// A story's watcher and the memory its reports are made in.
pub const Watching = struct {
    context: *const Context,
    path: []const u8,
    watcher: Watcher,
    report_arena: std.heap.ArenaAllocator,
    are_notes_listed: bool = false,

    /// `options` go to the watcher: a test that makes up its own time turns its events off.
    pub fn init(
        context: *const Context,
        path: []const u8,
        options: kreate.WatcherOptions,
    ) kreate.WatcherError!Watching {
        assert(path.len > 0);
        return .{
            .context = context,
            .path = path,
            .watcher = try .init(context.gpa, context.io, context.cwd, path, options),
            .report_arena = .init(context.gpa),
        };
    }

    pub fn deinit(watching: *Watching) void {
        watching.watcher.deinit();
        watching.report_arena.deinit();
        watching.* = undefined;
    }

    /// What `kreate check` prints for the story as the watcher gave it last.
    pub fn report(watching: *Watching) void {
        _ = watching.report_arena.reset(.retain_capacity);
        var context = watching.context.*;
        context.arena = watching.report_arena.allocator();
        const files = watching.watcher.files();
        if (story.link_files(&context, watching.path, files)) |linking| {
            _ = check.write_information(&context, &linking, watching.are_notes_listed);
        }
    }

    /// Looks at the files at the time `now` of the `awake` clock, and reports a save once
    /// its files are quiet. A folder that can't be read is said once, and watched on; the
    /// errors are those that end the watch.
    pub fn poll_at(watching: *Watching, now: std.Io.Timestamp) Stopped!void {
        const context = watching.context;
        if (watching.watcher.poll_at(now)) |change| {
            if (change) |saved| {
                try watching.write_change(&saved);
                // The files come before their diagnostics when both streams are one terminal.
                try context.out.flush();
                watching.report();
            }
        } else |failure| {
            story.report_walk(context, watching.path, failure);
            switch (failure) {
                error.OutOfMemory, error.Canceled => |stopping| return stopping,
                else => {},
            }
        }
        try context.out.flush();
        try context.err.flush();
    }

    fn write_change(watching: *Watching, change: *const Change) std.Io.Writer.Error!void {
        assert(change.changed.len + change.added.len + change.removed.len > 0);
        const out = watching.context.out;
        for (change.changed) |path| try out.print("kreate: {s} changed\n", .{path});
        for (change.added) |path| try out.print("kreate: {s} added\n", .{path});
        for (change.removed) |path| try out.print("kreate: {s} removed\n", .{path});
    }
};
