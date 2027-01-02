//! kreatelings as a package (spec §11.4.9): the module `kreatelings`, whose `files` are the
//! tutorial's files that `kreate learn --init` writes, embedded: the manifest and its schema,
//! the lessons, their tests and their solutions, and the learner's README. The design README
//! stays out. kreate's own build depends on it (kreate/build.zig.zon). The list of files is
//! made from what the folders hold, so a new lesson needs no change here: the build depends on
//! each folder and file that it reads, and zig configures it again once one of them changes.

const std = @import("std");

/// What the tutorial is, at its root: files, and folders that are taken whole.
const parts = [_][]const u8{ "lessons.ziggy", "lessons.ziggy-schema", "lessons", "solutions" };
/// The learner's README, which `--init` writes as the folder's README.md.
const learner_readme = "README.learner.md";
/// More files than the tutorial will have: its lessons, their tests and solutions.
const files_max = 1024;
/// A file of a story is at most 1 MiB (spec §13.1).
const bytes_max = 1024 * 1024;

pub fn build(b: *std.Build) void {
    var paths: std.ArrayList([]const u8) = .empty;
    for (parts) |part| list_part(b, part, &paths);
    std.mem.sort([]const u8, paths.items, {}, less_than);
    var source: std.Io.Writer.Allocating = .init(b.allocator);
    write_source(b, &source.writer, paths.items) catch @panic("OOM");
    // The bytes are in the source, not files beside it: its cache is its text alone, so a
    // lesson that is gone leaves nothing behind.
    const written = b.addWriteFiles();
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
    // zig keeps what a build.zig configured until what it read changes.
    b.dependOnDirectoryContents(b.path(part));
    var folder = root.openDir(io, full.sub_path, .{ .iterate = true }) catch |failure| {
        std.debug.panic("kreatelings: can't open '{s}': {t}", .{ part, failure });
    };
    defer folder.close(io);
    var walker = folder.walk(b.allocator) catch @panic("OOM");
    defer walker.deinit();
    while (walker.next(io) catch |failure| {
        std.debug.panic("kreatelings: can't list '{s}': {t}", .{ part, failure });
    }) |entry| {
        if (entry.kind != .file and entry.kind != .directory) continue;
        if (is_hidden(entry.path)) continue;
        const path = std.mem.concat(b.allocator, u8, &.{ part, "/", entry.path }) catch
            @panic("OOM");
        std.mem.replaceScalar(u8, path, '\\', '/');
        if (entry.kind == .directory) {
            b.dependOnDirectoryContents(b.path(path));
        } else {
            add_path(b, paths, path);
        }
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

fn write_source(b: *std.Build, writer: *std.Io.Writer, paths: []const []const u8) !void {
    try writer.writeAll(
        \\//! The files of kreatelings, made by its build.zig.
        \\
        \\pub const File = struct { path: []const u8, bytes: []const u8 };
        \\
        \\/// In path order, the learner's README first.
        \\pub const files = [_]File{
        \\
    );
    try write_file(b, writer, "README.md", learner_readme);
    for (paths) |path| try write_file(b, writer, path, path);
    try writer.writeAll("};\n");
}

/// The entry of the file at `source_path`, whose path in the tutorial is `path`.
fn write_file(
    b: *std.Build,
    writer: *std.Io.Writer,
    path: []const u8,
    source_path: []const u8,
) !void {
    const io = b.graph.io;
    b.dependOnFileContents(b.path(source_path));
    const full = b.root.join(b.allocator, source_path) catch @panic("OOM");
    const bytes = full.root_dir.handle.readFileAlloc(
        io,
        full.sub_path,
        b.allocator,
        .limited(bytes_max),
    ) catch |failure| {
        std.debug.panic("kreatelings: can't read '{s}': {t}", .{ source_path, failure });
    };
    try writer.print("    .{{ .path = \"{s}\", .bytes = \"{f}\" }},\n", .{
        path,
        std.zig.fmtString(bytes),
    });
}
