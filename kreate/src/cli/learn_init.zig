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
