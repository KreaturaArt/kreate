//! kreatelings as a package (spec §11.4.9): the module `kreatelings`, whose `files` are the
//! tutorial's files that `kreate learn --init` writes, embedded: the manifest and its schema,
//! the lessons, their tests and their solutions, and the learner's README. The design README
//! stays out. kreate's own build depends on it (kreate/build.zig.zon). The list of files is
//! made at every build from what the folders hold, so a new lesson needs no change here.

const std = @import("std");

/// What the tutorial is, at its root: files, and folders that are taken whole.
const parts = [_][]const u8{ "lessons.ziggy", "lessons.ziggy-schema", "lessons", "solutions" };
/// The learner's README, which `--init` writes as the folder's README.md.
const learner_readme = "README.learner.md";
/// More files than the tutorial will have: its lessons, their tests and solutions.
const files_max = 1024;

pub fn build(b: *std.Build) void {
    var paths: std.ArrayList([]const u8) = .empty;
    for (parts) |part| list_part(b, part, &paths);
    std.mem.sort([]const u8, paths.items, {}, less_than);
    const written = b.addWriteFiles();
    var source: std.Io.Writer.Allocating = .init(b.allocator);
    const writer = &source.writer;
    write_source(writer, paths.items) catch @panic("OOM");
    for (paths.items) |path| _ = written.addCopyFile(b.path(path), path);
    _ = written.addCopyFile(b.path(learner_readme), "README.md");
    const root = written.add("kreatelings.zig", source.written());
    _ = b.addModule("kreatelings", .{ .root_source_file = root });
}

/// The paths of `part`, a file or a folder, with `/` between their names, into `paths`. Hidden
/// files and folders are left out.
fn list_part(b: *std.Build, part: []const u8, paths: *std.ArrayList([]const u8)) void {
    const io = b.graph.io;
    const full = b.root.join(b.allocator, part) catch @panic("OOM");
    const root = full.root_dir.handle;
    const stat = root.statFile(io, full.sub_path, .{}) catch |failure| {
        std.debug.panic("kreatelings: can't read '{s}': {t}", .{ part, failure });
    };
    if (stat.kind != .directory) return add_path(b, paths, part);
    var folder = root.openDir(io, full.sub_path, .{ .iterate = true }) catch |failure| {
        std.debug.panic("kreatelings: can't open '{s}': {t}", .{ part, failure });
    };
    defer folder.close(io);
    var walker = folder.walk(b.allocator) catch @panic("OOM");
    defer walker.deinit();
    while (walker.next(io) catch |failure| {
        std.debug.panic("kreatelings: can't list '{s}': {t}", .{ part, failure });
    }) |entry| {
        if (entry.kind != .file) continue;
        if (is_hidden(entry.path)) continue;
        const path = std.mem.concat(b.allocator, u8, &.{ part, "/", entry.path }) catch
            @panic("OOM");
        std.mem.replaceScalar(u8, path, '\\', '/');
        add_path(b, paths, path);
    }
}

fn add_path(b: *std.Build, paths: *std.ArrayList([]const u8), path: []const u8) void {
    if (paths.items.len == files_max) {
        std.debug.panic("kreatelings: more than {d} files", .{files_max});
    }
    paths.append(b.allocator, path) catch @panic("OOM");
}

fn is_hidden(path: []const u8) bool {
    var names = std.mem.tokenizeAny(u8, path, "/\\");
    while (names.next()) |name| {
        if (name[0] == '.') return true;
    }
    return false;
}

fn less_than(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.lessThan(u8, left, right);
}

fn write_source(writer: *std.Io.Writer, paths: []const []const u8) !void {
    try writer.writeAll(
        \\//! The files of kreatelings, made by its build.zig.
        \\
        \\pub const File = struct { path: []const u8, bytes: []const u8 };
        \\
        \\/// In path order, the learner's README first.
        \\pub const files = [_]File{
        \\    .{ .path = "README.md", .bytes = @embedFile("README.md") },
        \\
    );
    for (paths) |path| {
        try writer.print("    .{{ .path = \"{s}\", .bytes = @embedFile(\"{s}\") }},\n", .{
            path,
            path,
        });
    }
    try writer.writeAll("};\n");
}
