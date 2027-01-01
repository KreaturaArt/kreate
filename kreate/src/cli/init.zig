//! `kreate init DIR` (spec §3.7, §11.4.1): writes the schemas of the tool files, from
//! kreate's templates, into a story's folder, and the pre-commit hook that runs
//! `kreate lines` (init_hook.zig). What is there already stays as it is.

const std = @import("std");
const assert = std.debug.assert;
const story_templates = @import("compiler").story_templates;
const Context = @import("context.zig").Context;
const init_hook = @import("init_hook.zig");
const Status = @import("root.zig").Status;

pub fn init(context: *const Context, arguments: []const []const u8) Status {
    if (arguments.len != 1 or std.mem.startsWith(u8, arguments[0], "-")) {
        context.err.writeAll("usage: kreate init DIR\n") catch {};
        return .usage;
    }
    const path = arguments[0];
    var folder = context.cwd.openDir(context.io, path, .{}) catch |failure| {
        (switch (failure) {
            error.FileNotFound => context.err.print("kreate: no folder '{s}'\n", .{path}),
            error.NotDir => context.err.print("kreate: '{s}' is no folder\n", .{path}),
            else => context.err.print("kreate: can't open '{s}': {t}\n", .{ path, failure }),
        }) catch {};
        return .failed;
    };
    defer folder.close(context.io);
    var status: Status = if (write_schemas(context, folder, path)) .ok else .failed;
    const has_written = init_hook.write(context, folder) catch |failure| switch (failure) {
        error.OutOfMemory => blk: {
            context.err.writeAll("kreate: no memory for the pre-commit hook\n") catch {};
            break :blk false;
        },
    };
    if (!has_written) status = .failed;
    return status;
}

/// Writes the schemas of the tool files into `folder`, the one at `path`, but for those that are
/// there; false when one can't be written.
pub fn write_schemas(context: *const Context, folder: std.Io.Dir, path: []const u8) bool {
    assert(path.len > 0);
    var is_whole = true;
    for (story_templates.all) |template| {
        if (!write_schema(context, folder, path, template)) is_whole = false;
    }
    return is_whole;
}

/// Writes `template`'s schema into `folder`, or says that one is there; false when it can't.
fn write_schema(
    context: *const Context,
    folder: std.Io.Dir,
    path: []const u8,
    template: story_templates.Template,
) bool {
    var buffer: [name_bytes_max]u8 = undefined;
    const name = std.fmt.bufPrint(&buffer, "{s}-schema", .{template.path}) catch unreachable;
    assert(template.schema.len > 0);
    folder.writeFile(context.io, .{
        .sub_path = name,
        .data = template.schema,
        .flags = .{ .exclusive = true },
    }) catch |failure| switch (failure) {
        error.PathAlreadyExists => {
            context.out.print("kept {s}: it is there already\n", .{name}) catch {};
            return true;
        },
        else => {
            context.err.print("kreate: can't write '{s}' in '{s}': {t}\n", .{
                name,
                path,
                failure,
            }) catch {};
            return false;
        },
    };
    context.out.print("wrote {s}\n", .{name}) catch {};
    return true;
}

const name_bytes_max = blk: {
    var bytes_max: u32 = 0;
    for (story_templates.all) |template| bytes_max = @max(bytes_max, template.path.len);
    break :blk bytes_max + "-schema".len;
};
