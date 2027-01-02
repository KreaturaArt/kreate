//! `kreate learn --init [DIR]` (spec §11.4.9): writes a fresh copy of the tutorial kreatelings,
//! the lessons this kreate embeds, into DIR, `kreatelings` by default. It writes every file or
//! none: into a folder of its own beside DIR, which it then renames to DIR. It never writes
//! over a folder or file that is there.

const std = @import("std");
const assert = std.debug.assert;
const Context = @import("context.zig").Context;
const Status = @import("root.zig").Status;

/// Whether this kreate embeds the tutorial: kreate's own build does, a game's doesn't.
pub const has_tutorial = @import("cli_options").has_tutorial;
const kreatelings = if (has_tutorial) @import("kreatelings") else struct {
    pub const files = [_]struct { path: []const u8, bytes: []const u8 }{};
};

/// The tutorial's files, by their paths in its folder, in path order but its README first.
pub const files = &kreatelings.files;

/// Where `--init` writes without DIR.
pub const folder_default = "kreatelings";

pub fn init(context: *const Context, path: ?[]const u8) Status {
    if (!has_tutorial) {
        context.err.writeAll("kreate: built without the tutorial\n") catch {};
        return .failed;
    }
    const target = path orelse folder_default;
    assert(target.len > 0);
    if (context.cwd.statFile(context.io, target, .{})) |_| {
        const message = "kreate: '{s}' is there already: --init writes a new folder only\n";
        context.err.print(message, .{target}) catch {};
        return .failed;
    } else |failure| switch (failure) {
        error.FileNotFound => {},
        else => {
            context.err.print("kreate: can't look at '{s}': {t}\n", .{ target, failure }) catch {};
            return .failed;
        },
    }
    write_all(context, target) catch |failure| {
        context.err.print("kreate: can't write the tutorial into '{s}': {t}\n", .{
            target,
            failure,
        }) catch {};
        return .failed;
    };
    context.out.print(
        \\kreate: wrote the tutorial kreatelings into '{s}'. To begin:
        \\
        \\    cd {s}
        \\    kreate learn
        \\
    , .{ target, target }) catch {};
    return .ok;
}

/// What an editor's tour does with the folder that the writer chose, which is there (spec
/// §11.6.11): a tutorial's folder stays as it is, an empty folder gets the files, and any other
/// gets a new `kreatelings` in it. It never writes over a file. The tutorial's folder, from the
/// arena, or null when it can't be written: then why is written to `context.err`.
pub fn init_in(context: *const Context, chosen: []const u8) ?[]const u8 {
    assert(chosen.len > 0);
    if (!has_tutorial) {
        context.err.writeAll("kreate: built without the tutorial\n") catch {};
        return null;
    }
    const held = holds(context, chosen) catch |failure| {
        context.err.print("kreate: can't look into '{s}': {t}\n", .{ chosen, failure }) catch {};
        return null;
    };
    const target = switch (held) {
        .tutorial => return chosen,
        .nothing => chosen,
        .other => std.fs.path.join(context.arena, &.{ chosen, folder_default }) catch {
            context.err.writeAll("kreate: no memory for the tutorial\n") catch {};
            return null;
        },
    };
    if (held == .other) {
        if (context.cwd.statFile(context.io, target, .{})) |_| {
            const message = "kreate: '{s}' is there already: choose an empty folder\n";
            context.err.print(message, .{target}) catch {};
            return null;
        } else |_| {}
    }
    const written = if (held == .nothing)
        write_each(context, target)
    else
        write_all(context, target);
    written catch |failure| {
        context.err.print("kreate: can't write the tutorial into '{s}': {t}\n", .{
            target,
            failure,
        }) catch {};
        return null;
    };
    return target;
}

/// What a folder that is there holds.
fn holds(context: *const Context, path: []const u8) !enum { nothing, tutorial, other } {
    var folder = try context.cwd.openDir(context.io, path, .{ .iterate = true });
    defer folder.close(context.io);
    if (folder.statFile(context.io, "lessons.ziggy", .{})) |_| {
        return .tutorial;
    } else |_| {}
    var entries = folder.iterate();
    return if (try entries.next(context.io) == null) .nothing else .other;
}

/// Writes every file into the empty folder `target`; on a fault, none stays.
fn write_each(context: *const Context, target: []const u8) !void {
    assert(files.len > 0);
    const io = context.io;
    var folder = try context.cwd.openDir(io, target, .{});
    defer folder.close(io);
    // Each name at the top is the tutorial's: the folder was empty.
    errdefer for (files) |file| {
        const top = std.mem.sliceTo(file.path, '/');
        folder.deleteTree(io, top) catch {};
    };
    for (files) |file| {
        assert(file.path.len > 0);
        if (std.fs.path.dirname(file.path)) |parent| try folder.createDirPath(io, parent);
        try folder.writeFile(io, .{ .sub_path = file.path, .data = file.bytes });
    }
}

/// Writes every file into a folder beside `target`, then renames it to `target`; on a fault,
/// none stays.
fn write_all(context: *const Context, target: []const u8) !void {
    assert(files.len > 0);
    const io = context.io;
    const cwd = context.cwd;
    const parent = std.fs.path.dirname(target);
    const name = std.fs.path.basename(target);
    const part_name = try std.fmt.allocPrint(context.arena, ".{s}.kreate-init", .{name});
    const part = if (parent) |folder|
        try std.fs.path.join(context.arena, &.{ folder, part_name })
    else
        part_name;
    // What a run that was stopped left.
    try cwd.deleteTree(io, part);
    errdefer cwd.deleteTree(io, part) catch {};
    for (files) |file| {
        assert(file.path.len > 0);
        const file_path = try std.fs.path.join(context.arena, &.{ part, file.path });
        if (std.fs.path.dirname(file_path)) |folder| try cwd.createDirPath(io, folder);
        try cwd.writeFile(io, .{ .sub_path = file_path, .data = file.bytes });
    }
    try cwd.rename(part, cwd, target, io);
}
