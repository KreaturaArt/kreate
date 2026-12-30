//! `kreate fmt [FILES|DIR] [--check] [--stdin]` (spec §11.4.1): writes kreate files in the one
//! layout of §2.7. It takes files and folders, not a story: a folder's files are formatted
//! whether they link or not, and those of several stories at once.
//!
//! The files are listed first, and the memory is reserved once, for the longest of them.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const Context = @import("context.zig").Context;
const Status = @import("root.zig").Status;

const diagnostics = compiler.diagnostics;
const format = compiler.format;
const parser = compiler.parser;
const story_files = compiler.story_files;
const Carver = compiler.memory_carver.Carver;
const file_bytes_max = core.limits.file_bytes_max;

const usage = "usage: kreate fmt [FILES|DIR] [--check] [--stdin]\n";

/// How many files one run formats, and how deep it goes into a folder.
const files_max = 16 * 1024;
const folder_depth_max = 32;

/// What standard input is called where a file has its path.
const input_name = "<stdin>";

const Options = struct {
    check: bool = false,
    stdin: bool = false,
    /// The files and folders, as given.
    paths: []const []const u8 = &.{"."},
};

pub fn fmt(context: *const Context, arguments: []const []const u8) Status {
    const options = read_options(context, arguments) catch |failure| switch (failure) {
        error.Usage => {
            context.err.writeAll(usage) catch {};
            return .usage;
        },
        error.OutOfMemory => return out_of_memory(context),
    };
    if (options.stdin) return format_input(context, options.check);
    return format_paths(context, &options) catch |failure| switch (failure) {
        error.OutOfMemory => out_of_memory(context),
    };
}

fn out_of_memory(context: *const Context) Status {
    context.err.writeAll("kreate: no memory to format\n") catch {};
    return .failed;
}

fn read_options(
    context: *const Context,
    arguments: []const []const u8,
) error{ Usage, OutOfMemory }!Options {
    var options: Options = .{};
    const paths = try context.arena.alloc([]const u8, arguments.len);
    var paths_count: u32 = 0;
    for (arguments) |argument| {
        if (std.mem.eql(u8, argument, "--check")) {
            options.check = true;
        } else if (std.mem.eql(u8, argument, "--stdin")) {
            options.stdin = true;
        } else if (argument.len == 0 or argument[0] == '-') {
            return error.Usage;
        } else {
            paths[paths_count] = argument;
            paths_count += 1;
        }
    }
    if (options.stdin and paths_count > 0) return error.Usage;
    if (paths_count > 0) options.paths = paths[0..paths_count];
    assert(options.paths.len > 0);
    return options;
}

/// Standard input, formatted, on standard output; with `check`, whether it is formatted.
fn format_input(context: *const Context, check: bool) Status {
    const input = context.in orelse return .ok;
    const limit: std.Io.Limit = .limited(file_bytes_max + 1);
    const source = input.allocRemaining(context.arena, limit) catch |failure| switch (failure) {
        error.StreamTooLong => return report_too_long(context, input_name),
        error.OutOfMemory => return out_of_memory(context),
        error.ReadFailed => {
            context.err.writeAll("kreate: can't read the standard input\n") catch {};
            return .failed;
        },
    };
    if (source.len > file_bytes_max) return report_too_long(context, input_name);
    var memory = Memory.init(context.arena, @intCast(source.len)) catch
        return out_of_memory(context);
    const formatted = memory.format_source(context, input_name, source) orelse return .failed;
    if (!check) {
        context.out.writeAll(formatted) catch return .failed;
        return .ok;
    }
    if (std.mem.eql(u8, source, formatted)) return .ok;
    context.out.print("{s}\n", .{input_name}) catch {};
    return .failed;
}

fn report_too_long(context: *const Context, path: []const u8) Status {
    const message = "kreate: '{s}' is longer than a file may be, {d} bytes\n";
    context.err.print(message, .{ path, file_bytes_max }) catch {};
    return .failed;
}

/// Formats every file that `options` names, and names each that changes.
fn format_paths(context: *const Context, options: *const Options) error{OutOfMemory}!Status {
    assert(!options.stdin);
    var listing: Listing = .{ .context = context };
    for (options.paths) |path| try listing.add_path(path);
    var status: Status = if (listing.failed) .failed else .ok;
    std.mem.sort([]const u8, listing.files.items, {}, path_less);
    var memory: Memory = try .init(context.arena, listing.bytes_max);
    for (listing.files.items) |path| {
        const changed = format_file(context, &memory, path, options.check) orelse {
            status = .failed;
            continue;
        };
        if (!changed) continue;
        context.out.print("{s}\n", .{path}) catch {};
        if (options.check) status = .failed;
    }
    return status;
}

fn path_less(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

/// Whether the file at `path` changes, which it did unless `check`; null when it can't be
/// formatted, and said why.
fn format_file(
    context: *const Context,
    memory: *Memory,
    path: []const u8,
    check: bool,
) ?bool {
    assert(path.len > 0);
    const source = context.cwd.readFile(context.io, path, memory.source) catch |failure| {
        context.err.print("kreate: can't read '{s}': {t}\n", .{ path, failure }) catch {};
        return null;
    };
    if (source.len == memory.source.len) {
        // It grew since it was listed.
        _ = report_too_long(context, path);
        return null;
    }
    const formatted = memory.format_source(context, path, source) orelse return null;
    if (std.mem.eql(u8, source, formatted)) return false;
    if (check) return true;
    replace_file(context, path, formatted) catch |failure| {
        context.err.print("kreate: can't write '{s}': {t}\n", .{ path, failure }) catch {};
        return null;
    };
    return true;
}

/// Writes the file in one step, with the permissions it had: a run that is stopped leaves it as
/// it was.
fn replace_file(context: *const Context, path: []const u8, bytes: []const u8) !void {
    const io = context.io;
    const stat = try context.cwd.statFile(io, path, .{});
    var atomic = try context.cwd.createFileAtomic(io, path, .{ .replace = true });
    defer atomic.deinit(io);
    // Set after the file is made, as the process's mask holds for a new one.
    try atomic.file.setPermissions(io, stat.permissions);
    try atomic.file.writeStreamingAll(io, bytes);
    try atomic.replace(io);
}

/// The kreate files that the paths of a command line name.
const Listing = struct {
    context: *const Context,
    files: std.ArrayList([]const u8) = .empty,
    /// The size of the longest.
    bytes_max: u32 = 0,
    failed: bool = false,

    fn report(listing: *Listing, path: []const u8, failure: anyerror) void {
        const message = "kreate: can't read '{s}': {t}\n";
        listing.context.err.print(message, .{ path, failure }) catch {};
        listing.failed = true;
    }

    /// A file, or a folder's files. One that is no kreate file is left alone, so that a shell's
    /// `*` may name a story's Ziggy files too.
    fn add_path(listing: *Listing, path: []const u8) error{OutOfMemory}!void {
        assert(path.len > 0);
        const context = listing.context;
        const stat = context.cwd.statFile(context.io, path, .{}) catch |failure| {
            return listing.report(path, failure);
        };
        if (stat.kind == .directory) return listing.add_folder(path);
        if (story_files.kind_of(std.fs.path.basename(path)) != .script) return;
        try listing.add_file(path, stat.size);
    }

    fn add_file(listing: *Listing, path: []const u8, size: u64) error{OutOfMemory}!void {
        const context = listing.context;
        if (size > file_bytes_max) {
            _ = report_too_long(context, path);
            listing.failed = true;
            return;
        }
        if (listing.files.items.len == files_max) {
            return listing.report(path, error.TooManyFiles);
        }
        listing.bytes_max = @max(listing.bytes_max, @as(u32, @intCast(size)));
        try listing.files.append(context.arena, path);
    }

    /// Every kreate file under the folder at `path`, but not what is hidden, and no story that
    /// `kreate build` wrote there.
    fn add_folder(listing: *Listing, path: []const u8) error{OutOfMemory}!void {
        const context = listing.context;
        const io = context.io;
        var folder = context.cwd.openDir(io, path, .{ .iterate = true }) catch |failure| {
            return listing.report(path, failure);
        };
        defer folder.close(io);
        var walker = try folder.walkSelectively(context.arena);
        defer walker.deinit();
        while (walker.next(io) catch |failure| return listing.report(path, failure)) |entry| {
            if (entry.basename[0] == '.') continue;
            const entry_path = if (std.mem.eql(u8, path, "."))
                try context.arena.dupe(u8, entry.path)
            else
                try std.fs.path.join(context.arena, &.{ path, entry.path });
            if (entry.kind == .directory) {
                if (std.mem.count(u8, entry.path, std.fs.path.sep_str) >= folder_depth_max) {
                    return listing.report(entry_path, error.FoldersTooDeep);
                }
                walker.enter(io, entry) catch |failure| listing.report(entry_path, failure);
                continue;
            }
            if (story_files.kind_of(entry.basename) != .script) continue;
            const stat = entry.dir.statFile(io, entry.basename, .{}) catch |failure| {
                listing.report(entry_path, failure);
                continue;
            };
            if (is_built(io, entry.dir, entry.basename)) continue;
            try listing.add_file(entry_path, stat.size);
        }
    }
};

/// Whether the file is what `kreate build` writes, a linked story or a language pack, which ends in
/// `.kreate` as a script may.
fn is_built(io: std.Io, folder: std.Io.Dir, name: []const u8) bool {
    assert(name.len > 0);
    if (!std.mem.endsWith(u8, name, ".kreate")) return false;
    const magics = [_][]const u8{ compiler.linked_image.magic, compiler.pack_image.magic };
    var buffer: [8]u8 = undefined;
    // A file that can't be read is reported when it is formatted.
    const start = folder.readFile(io, name, &buffer) catch return false;
    for (magics) |magic| {
        if (std.mem.eql(u8, start, magic)) return true;
    }
    return false;
}

/// What formatting takes, for files of at most `bytes_max` bytes.
const Memory = struct {
    /// One byte longer than the files, so a longer one is seen.
    source: []u8,
    tree: []align(alignment) u8,
    output: []u8,

    const alignment = compiler.memory_carver.alignment_max;

    const Parts = struct { parse: parser.Buffers, format: format.Buffers };

    fn carve(carver: *Carver, lengths: parser.BufferLengths) Parts {
        return .{ .parse = .carve(carver, lengths), .format = .carve(carver, lengths) };
    }

    fn init(arena: std.mem.Allocator, bytes_max: u32) error{OutOfMemory}!Memory {
        assert(bytes_max <= file_bytes_max);
        var carver: Carver = .counting_only;
        _ = carve(&carver, .of(bytes_max));
        const Alignment = std.mem.Alignment;
        const bytes: usize = @intCast(carver.used);
        return .{
            .source = try arena.alloc(u8, bytes_max + 1),
            .tree = try arena.alignedAlloc(u8, Alignment.fromByteUnits(alignment), bytes),
            // Indentation makes a file longer, up to the longest that kreate reads.
            .output = try arena.alloc(u8, file_bytes_max),
        };
    }

    fn parse(source: []const u8, buffers: parser.Buffers) parser.ParseError!compiler.ast.Ast {
        assert(buffers.token_tags.len > source.len);
        var file_parser: parser.Parser = try .init(source, buffers);
        _ = try file_parser.parse_file();
        return file_parser.tree();
    }

    /// The formatted `source`, until the next call; null when it can't be formatted, and said why.
    fn format_source(
        memory: *Memory,
        context: *const Context,
        path: []const u8,
        source: []const u8,
    ) ?[]const u8 {
        assert(source.len < memory.source.len);
        var carver: Carver = .init(memory.tree);
        const parts = carve(&carver, .of(@intCast(source.len)));
        const tree = parse(source, parts.parse) catch |failure| {
            const message = "kreate: '{s}' is too dense to format: {t}\n";
            context.err.print(message, .{ path, failure }) catch {};
            return null;
        };
        return format.format(&tree, parts.format, memory.output) catch |failure| {
            switch (failure) {
                error.SyntaxErrors => {
                    diagnostics.write_errors(context.err, &tree, path) catch {};
                },
                error.OutputFull => _ = report_too_long(context, path),
            }
            return null;
        };
    }
};
