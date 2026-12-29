//! `kreate lines [DIR] [--check] [--merge] [--minor ID]` (spec §10.2, §11.4.1): gives each
//! text of the story its line ID. It links the story, matches its translation units with the
//! lock file `l10n/lines.ziggy` (line_match.zig), writes the file anew, with its schema
//! and the template of the story's catalogs, `l10n/story.pot` (catalog.zig), beside it, and
//! tells what became of each ID: a line each, but for a story's first lock
//! file, whose IDs are all new; and each option whose path changed (lines_options.zig).
//!
//! - `--check`, for CI, writes nothing and fails if a file would change.
//! - `--merge` takes a lock file git left conflicts in, and matches both sides.
//! - `--minor ID`, any number of times, marks an edit that needs no new translation.
//!
//! A `.po` file is never touched: a line is stale by the text its translation was made from
//! (§10.3.2).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const kreate_data = @import("kreate_data");
const limits = @import("core").limits;
const Context = @import("context.zig").Context;
const lines_options = @import("lines_options.zig");
const story = @import("story.zig");
const Status = @import("root.zig").Status;

const catalog = compiler.catalog;
const line_lock = compiler.line_lock;
const line_match = compiler.line_match;
const story_cue_table = compiler.story_cue_table;
const translation_units = compiler.translation_units;
const unit_lines = compiler.unit_lines;
const Dir = std.Io.Dir;
const Id = line_lock.Id;
const Lock = line_lock.Lock;
const Units = translation_units.Units;

const usage = "usage: kreate lines [DIR] [--check] [--merge] [--minor ID]\n";

const Options = struct {
    path: []const u8 = ".",
    check: bool = false,
    merge: bool = false,
    minor: []const Id = &.{},
};

/// What stops a run once its reason is written.
const Error = error{Reported} || std.mem.Allocator.Error;

pub fn lines(context: *const Context, arguments: []const []const u8) Status {
    const options = read_options(context, arguments) catch |failure| switch (failure) {
        error.UsageInvalid => {
            context.err.writeAll(usage) catch {};
            return .usage;
        },
        error.OutOfMemory => return out_of_memory(context),
    };
    return run(context, &options) catch |failure| switch (failure) {
        error.Reported => .failed,
        error.OutOfMemory => out_of_memory(context),
    };
}

fn out_of_memory(context: *const Context) Status {
    context.err.writeAll("kreate: no memory for the story's lines\n") catch {};
    return .failed;
}

fn read_options(
    context: *const Context,
    arguments: []const []const u8,
) error{ UsageInvalid, OutOfMemory }!Options {
    var options: Options = .{};
    var path: ?[]const u8 = null;
    var minor: std.ArrayList(Id) = .empty;
    var index: u32 = 0;
    while (index < arguments.len) : (index += 1) {
        const argument = arguments[index];
        if (std.mem.eql(u8, argument, "--check")) {
            options.check = true;
        } else if (std.mem.eql(u8, argument, "--merge")) {
            options.merge = true;
        } else if (std.mem.eql(u8, argument, "--minor") and index + 1 < arguments.len) {
            index += 1;
            const id = Id.of(arguments[index]) orelse return error.UsageInvalid;
            try minor.append(context.arena, id);
        } else if (path == null and !std.mem.startsWith(u8, argument, "-")) {
            path = argument;
        } else {
            return error.UsageInvalid;
        }
    }
    options.minor = minor.items;
    options.path = path orelse options.path;
    assert(options.path.len > 0);
    return options;
}

fn run(context: *const Context, options: *const Options) Error!Status {
    const linking = try link_without_lock(context, options.path);
    const linked = linking.linked.?;
    const units = translation_units.collect(
        context.arena,
        linking.imported.listing.files,
        linked,
        limits.translation_units_max,
    ) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.TooManyUnits => return report(context, translation_units.too_many_message),
    };
    const Source = compiler.story_walk.Source;
    var source = Source.open(context.io, context.cwd, options.path) catch |failure| {
        story.report_walk(context, options.path, failure);
        return error.Reported;
    };
    defer source.close(context.io);
    try check_alone(context, &source);
    const bytes_max = limits.lock_file_bytes_max;
    const before = try read_file(context, source.folder, line_lock.path, bytes_max);
    const versions = try read_versions(context, options, before);
    var not_changed: Id = undefined;
    const result = line_match.match(context.arena, &units, .{
        .versions = versions,
        .minor = options.minor,
        .not_changed = &not_changed,
    }) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.LockFull, error.PathTooLong => |it| {
            return report(context, line_match.message_of(it));
        },
        error.NotChanged => {
            context.err.print(
                "kreate: '{s}' didn't change: '--minor' marks a line that was edited since the " ++
                    "last run\n",
                .{not_changed.text()},
            ) catch {};
            return error.Reported;
        },
    };
    if (before != null) write_changes(linked, &result, context.out) catch {};
    const moved = try lines_options.collect(context.arena, &units, versions, &result);
    lines_options.write(moved, context.out) catch {};
    return finish(context, options, source.folder, before, &units, &result.lock);
}

/// The story at `path`, linked as if it had no lock file: one with a conflict or a fault
/// stops a link, and is this command's to read.
fn link_without_lock(context: *const Context, path: []const u8) Error!kreate.Linking {
    const walk = compiler.story_walk.walk;
    const files = walk(context.io, context.arena, context.cwd, path) catch |failure| {
        story.report_walk(context, path, failure);
        return error.Reported;
    };
    const kept = try context.arena.alloc(compiler.story_files.Entry, files.len);
    var count: u32 = 0;
    for (files) |file| {
        if (compiler.story_files.is_lock(file.path)) continue;
        kept[count] = file;
        count += 1;
    }
    assert(count + 1 >= files.len);
    return story.link_files(context, path, kept[0..count]) orelse error.Reported;
}

fn report(context: *const Context, message: []const u8) error{Reported} {
    assert(message.len > 0);
    context.err.print("kreate: {s}\n", .{message}) catch {};
    return error.Reported;
}

/// A script on its own shares its folder with no other story: both would write one lock file.
fn check_alone(context: *const Context, source: *const compiler.story_walk.Source) Error!void {
    const name = source.script orelse return;
    var iterator = source.folder.iterate();
    for (0..limits.files_per_story_max) |_| {
        const child = (iterator.next(context.io) catch null) orelse return;
        if (child.kind == .directory or std.mem.eql(u8, child.name, name)) continue;
        if (compiler.story_files.kind_of(child.name) != .script) continue;
        context.err.print("kreate: '{s}' stands beside '{s}': line IDs need a folder of " ++
            "its own\n", .{ child.name, name }) catch {};
        return error.Reported;
    }
}

/// The bytes of the story's file at `path`, or null when there is none.
fn read_file(
    context: *const Context,
    folder: Dir,
    path: []const u8,
    bytes_max: u32,
) Error!?[]const u8 {
    const limit: std.Io.Limit = .limited(bytes_max + 1);
    return folder.readFileAlloc(context.io, path, context.arena, limit) catch |failure| {
        switch (failure) {
            error.FileNotFound => return null,
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        }
        context.err.print("kreate: can't read '{s}': {t}\n", .{ path, failure }) catch {};
        return error.Reported;
    };
}

/// The lock file as it was: none for a story without one, both sides' of a conflict.
fn read_versions(
    context: *const Context,
    options: *const Options,
    maybe_before: ?[]const u8,
) Error![]const Lock {
    const before = maybe_before orelse return &.{};
    const arena = context.arena;
    const conflict = line_lock.conflict_sides(arena, before) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.ConflictBroken => return report(
            context,
            "a merge conflict in " ++ line_lock.path ++ " lacks a marker: take it from git again",
        ),
    };
    if (conflict != null and !options.merge) return report(
        context,
        line_lock.path ++ " has a merge conflict: 'kreate lines --merge' resolves it",
    );
    const single = [_][]const u8{before};
    const sources: []const []const u8 = if (conflict) |*sides| sides else &single;
    const versions = try context.arena.alloc(Lock, sources.len);
    for (versions, sources) |*version, text| {
        var diagnostic: kreate_data.Diagnostic = .{};
        version.* = line_lock.read(context.arena, text, &diagnostic) catch |failure| {
            switch (failure) {
                error.OutOfMemory => return error.OutOfMemory,
                error.LockInvalid => {},
            }
            context.err.print("{s}:{d}:{d}: {s}\n", .{
                diagnostic.path,
                diagnostic.line,
                diagnostic.column,
                diagnostic.message(),
            }) catch {};
            return error.Reported;
        };
    }
    return versions;
}

/// `K7Q2M changed · pier.look at pier/pier.krt:12:5`, a line for each ID that isn't as it was.
fn write_changes(
    linked: *const kreate.Linked,
    result: *const line_match.Result,
    out: *std.Io.Writer,
) std.Io.Writer.Error!void {
    for (result.moves) |move| {
        try out.print("{s} moved to {s}\n", .{ shown(move.from), shown(move.to) });
    }
    for (result.changes) |change| {
        const kind = switch (change.kind) {
            .new => "new",
            .changed => "changed",
            .minor => "changed, minor",
            .retired => "retired",
        };
        try out.print("{s} {s} · {s}", .{ change.id.text(), kind, shown(change.path) });
        if (change.at) |at| {
            try story_cue_table.write_place(linked, out, at);
        } else {
            try out.writeAll("\n");
        }
    }
    for (result.handles) |handle| {
        try out.print("{s} handle · {s} was '{s}', is '{s}'\n", .{
            handle.id.text(),
            handle.path,
            handle.from,
            handle.to,
        });
    }
}

/// The story's own tags have no path.
fn shown(owner: []const u8) []const u8 {
    return if (owner.len == 0) "the story" else owner;
}

const Output = struct { path: []const u8, before: ?[]const u8, after: []const u8 };

/// Writes the lock file, its schema and the template where they changed, or says that they
/// would.
fn finish(
    context: *const Context,
    options: *const Options,
    folder: Dir,
    before: ?[]const u8,
    units: *const Units,
    lock: *const Lock,
) Error!Status {
    var after: std.Io.Writer.Allocating = .init(context.arena);
    line_lock.write(lock, &after.writer) catch return error.OutOfMemory;
    const schema_bytes_max = limits.lock_file_bytes_max;
    const schema_before = try read_file(context, folder, line_lock.schema_path, schema_bytes_max);
    const template_bytes_max = limits.catalog_file_bytes_max;
    const template_before =
        try read_file(context, folder, catalog.template_path, template_bytes_max);
    const files = [_]Output{
        .{ .path = line_lock.path, .before = before, .after = after.written() },
        .{ .path = line_lock.schema_path, .before = schema_before, .after = line_lock.schema },
        .{
            .path = catalog.template_path,
            .before = template_before,
            .after = try template_of(context, units, lock),
        },
    };
    var status: Status = .ok;
    for (&files) |*file| {
        if (file.before) |bytes| if (std.mem.eql(u8, bytes, file.after)) continue;
        if (options.check) {
            context.err.print("kreate: {s} isn't up to date: run 'kreate lines'\n", .{
                file.path,
            }) catch {};
            status = .failed;
            continue;
        }
        write_file(context.io, folder, file.path, file.after) catch |failure| {
            context.err.print("kreate: can't write '{s}': {t}\n", .{
                file.path,
                failure,
            }) catch {};
            return error.Reported;
        };
        context.out.print("wrote {s}\n", .{file.path}) catch {};
    }
    if (before == null and !options.check) write_counts(lock, context.out) catch {};
    return status;
}

fn write_counts(lock: *const Lock, out: *std.Io.Writer) std.Io.Writer.Error!void {
    try out.print("{d} line{s}, {d} declaration{s}\n", .{
        lock.lines.len,
        if (lock.lines.len == 1) "" else "s",
        lock.declarations.len,
        if (lock.declarations.len == 1) "" else "s",
    });
}

/// The bytes of `l10n/story.pot`: each of `units` with its line in `lock`, their own.
fn template_of(context: *const Context, units: *const Units, lock: *const Lock) Error![]const u8 {
    const arena = context.arena;
    const lines_found = try unit_lines.of(arena, units.list, lock);
    const lines_all = try arena.alloc(*const line_lock.Line, lines_found.len);
    for (lines_all, lines_found) |*line, found| line.* = found.?;
    var text: std.Io.Writer.Allocating = .init(arena);
    const entries = try catalog.template(arena, units, lines_all);
    compiler.po.write(entries, &text.writer) catch return error.OutOfMemory;
    if (text.written().len <= limits.catalog_file_bytes_max) return text.written();
    return report(context, std.fmt.comptimePrint(
        catalog.template_path ++ " would be longer than {d} bytes",
        .{limits.catalog_file_bytes_max},
    ));
}

/// In one step: a run that is stopped leaves the file as it was, not a part of it.
fn write_file(io: std.Io, folder: Dir, path: []const u8, bytes: []const u8) !void {
    assert(bytes.len > 0);
    var atomic = try folder.createFileAtomic(io, path, .{ .make_path = true, .replace = true });
    defer atomic.deinit(io);
    try atomic.file.writeStreamingAll(io, bytes);
    try atomic.replace(io);
}
