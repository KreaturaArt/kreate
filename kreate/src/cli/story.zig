//! A story read from disk and linked, for every command that takes one (spec §11.4.1).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const Context = @import("context.zig").Context;

const File = compiler.story_files.Entry;
const alignment = std.mem.Alignment.fromByteUnits(kreate.alignment_max);

/// The story at `path`, linked, or null when it can't be read or doesn't link: then the
/// command's error, or the story's diagnostics, are written to `context.err`.
pub fn read_and_link(context: *const Context, path: []const u8) ?kreate.Linking {
    assert(path.len > 0);
    const walk = compiler.story_walk.walk;
    const files = walk(context.io, context.arena, context.cwd, path) catch |failure| {
        report_walk(context, path, failure);
        return null;
    };
    if (context.open_files.len > 0) {
        read_open_texts(context, path, files) catch {
            context.err.print("kreate: no memory to read '{s}'\n", .{path}) catch {};
            return null;
        };
    }
    return link_files(context, path, files);
}

/// Puts the texts that are open in place of those that `files` of the story at `path` were
/// read with from the disk.
fn read_open_texts(context: *const Context, path: []const u8, files: []const File) !void {
    assert(context.open_files.len > 0);
    const name = std.fs.path.basename(path);
    const is_script = compiler.story_files.kind_of(name) == .script;
    const folder = if (is_script) std.fs.path.dirname(path) orelse "." else path;
    // The walk's entries are its own, in the arena.
    const entries: []File = @constCast(files);
    for (entries) |*entry| {
        const joined = try std.fs.path.join(context.arena, &.{ folder, entry.path });
        if (context.open_text(joined)) |bytes| entry.bytes = bytes;
    }
}

/// The story of `files`, read from `path`, linked in `context.arena`; null, its diagnostics
/// written to `context.err`, when it doesn't link.
pub fn link_files(context: *const Context, path: []const u8, files: []const File) ?kreate.Linking {
    assert(path.len > 0);
    assert(files.len > 0);
    var needed: u64 = kreate.link_memory_bytes_before_link(files);
    // The first try sizes the link's own memory, the second links.
    for (0..2) |_| {
        const memory = context.arena.alignedAlloc(u8, alignment, @intCast(needed)) catch {
            context.err.print("kreate: no memory to link '{s}'\n", .{path}) catch {};
            return null;
        };
        const linking = kreate.link(files, memory, &needed) catch |failure| switch (failure) {
            error.MemoryTooSmall => continue,
        };
        if (linking.failed()) {
            linking.write_diagnostics(context.err) catch {};
            return null;
        }
        return linking;
    }
    unreachable;
}

/// Says on `context.err` why the story at `path` can't be read.
pub fn report_walk(
    context: *const Context,
    path: []const u8,
    failure: compiler.story_walk.Error,
) void {
    const err = context.err;
    (switch (failure) {
        error.FileNotFound => err.print("kreate: no story at '{s}'\n", .{path}),
        error.NotAStory => err.print(
            "kreate: '{s}' is no story: a folder with story.krt, or a .krt file\n",
            .{path},
        ),
        error.FoldersTooDeep => err.print("kreate: '{s}' nests its folders too deep\n", .{path}),
        else => err.print("kreate: can't read the story at '{s}': {t}\n", .{ path, failure }),
    }) catch {};
}
