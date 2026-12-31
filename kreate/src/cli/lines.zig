//! `kreate lines [DIR] [--mod MOD] [--check] [--merge] [--minor ID]` (spec §10.2, §11.4.1):
//! gives each text of the story its line ID. It links the story, matches its translation units
//! with the lock file `l10n/lines.ziggy` (line_match.zig), writes the file anew, with its schema
//! and the template of the story's catalogs, `l10n/story.pot` (catalog.zig), beside it, and
//! tells what became of each ID: a line each, but for a story's first lock file, whose IDs are
//! all new; and each option whose path changed (lines_options.zig). It keeps a fingerprint of
//! each entry of the data files that a language has data over (grammar_units.zig), and tells
//! which changed.
//!
//! - `--check`, for CI, writes nothing and fails if a file would change.
//! - `--merge` takes a lock file git left conflicts in, and matches both sides.
//! - `--minor ID`, any number of times, marks an edit that needs no new translation.
//! - `--mod MOD` does it for the texts that the data files of a mod changed, in the mod's
//!   own `l10n/` (mod_texts.zig).
//!
//! A `.po` file is never touched: a line is stale by the text its translation was made from
//! (§10.3.2).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const limits = @import("core").limits;
const Context = @import("context.zig").Context;
const lines_options = @import("lines_options.zig");
const mod_texts = @import("mod_texts.zig");
const story = @import("story.zig");
const story_texts = @import("story_texts.zig");
const Status = @import("root.zig").Status;

const catalog = compiler.catalog;
const grammar_units = compiler.grammar_units;
const line_lock = compiler.line_lock;
const line_match = compiler.line_match;
const story_cue_table = compiler.story_cue_table;
const translation_units = compiler.translation_units;
const unit_lines = compiler.unit_lines;
const Dir = std.Io.Dir;
const Source = compiler.story_walk.Source;
const Id = line_lock.Id;
const Lock = line_lock.Lock;
const Units = translation_units.Units;

const usage = "usage: kreate lines [DIR] [--mod MOD] [--check] [--merge] [--minor ID]\n";

const Options = struct {
    path: []const u8 = ".",
    mod: ?[]const u8 = null,
    check: bool = false,
    merge: bool = false,
    minor: []const Id = &.{},

    /// What writes the files that `--check` finds behind.
    fn command(options: *const Options, context: *const Context) Error![]const u8 {
        const mod = options.mod orelse return "kreate lines";
        return std.fmt.allocPrint(context.arena, "kreate lines --mod {s}", .{mod});
    }
};

/// The texts that get IDs.
const Opened = struct {
    /// Whose `l10n/` has the lock file: `close` it.
    source: Source,
    units: Units,
    grammar: grammar_units.Units,
};

const Error = story_texts.Error;
const read_file = story_texts.read_file;
const report = story_texts.report;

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
        } else if (std.mem.eql(u8, argument, "--mod") and index + 1 < arguments.len) {
            if (options.mod != null) return error.UsageInvalid;
            index += 1;
            options.mod = arguments[index];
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
    const opened = try open_texts(context, options);
    defer opened.source.close(context.io);
    const folder = opened.source.folder;
    const units = &opened.units;
    const linked = units.linked;
    const grammar = &opened.grammar;
    const bytes_max = limits.lock_file_bytes_max;
    const before = try read_file(context, folder, line_lock.path, bytes_max);
    if (options.mod != null and units.list.len == 0 and before == null) {
        context.out.writeAll("the mod changes no text: there is nothing to translate\n") catch {};
        return .ok;
    }
    const versions = try read_versions(context, options, before);
    var not_changed: Id = undefined;
    const result = line_match.match(context.arena, units, .{
        .versions = versions,
        .minor = options.minor,
        .not_changed = &not_changed,
    }) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.LockFull, error.PathTooLong => |it| {
            return report(context, "{s}", .{line_match.message_of(it)});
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
    const moved = try lines_options.collect(context.arena, units, versions, &result);
    lines_options.write(moved, context.out) catch {};
    var lock = result.lock;
    lock.sources = try sources_of(context.arena, grammar);
    write_source_changes(linked, versions, grammar, context.out) catch {};
    write_gone_sources(versions, lock.sources, context.out) catch {};
    const template = try template_of(context, units, grammar, &lock);
    return finish(context, options, folder, before, template, &lock);
}

/// The texts of the story, or those of its mod.
fn open_texts(context: *const Context, options: *const Options) Error!Opened {
    if (options.mod) |mod_path| {
        const mod = try mod_texts.link(context, options.path, mod_path);
        return .{ .source = mod.source, .units = mod.units, .grammar = .{} };
    }
    const linking = try link_without_lock(context, options.path);
    const units = try story_texts.units_of(context, &linking);
    const source = Source.open(context.io, context.cwd, options.path) catch |failure| {
        story.report_walk(context, options.path, failure);
        return error.Reported;
    };
    errdefer source.close(context.io);
    try check_alone(context, &source);
    const grammar = try read_grammar(context, options.path, &source, linking.linked.?);
    return .{ .source = source, .units = units, .grammar = grammar };
}

/// The values of the data files that languages have data over.
fn read_grammar(
    context: *const Context,
    path: []const u8,
    source: *const Source,
    linked: *const kreate.Linked,
) Error!grammar_units.Units {
    const listed = source.list_translations(context.io, context.arena) catch |failure| {
        story.report_walk(context, path, failure);
        return error.Reported;
    };
    return story_texts.grammar_of(context, linked, listed);
}

/// Their entries, as the lock file has them.
fn sources_of(
    arena: std.mem.Allocator,
    grammar: *const grammar_units.Units,
) error{OutOfMemory}![]const line_lock.Source {
    const sources = try arena.alloc(line_lock.Source, grammar.entries.len);
    for (sources, grammar.entries) |*source, *entry| {
        source.* = .{ .path = entry.path, .fingerprint = entry.fingerprint };
    }
    std.mem.sort(line_lock.Source, sources, {}, line_lock.Source.less);
    return sources;
}

/// `source changed · table.nouns.lantern at table/nouns.ziggy:3:5`, whose translations are to be
/// looked at again. One that no version has may be of a file that just got its first
/// language: the catalogs show it as new.
fn write_source_changes(
    linked: *const kreate.Linked,
    versions: []const Lock,
    grammar: *const grammar_units.Units,
    out: *std.Io.Writer,
) std.Io.Writer.Error!void {
    for (grammar.entries) |*entry| {
        var is_known = false;
        const is_same = for (versions) |*version| {
            const own = line_lock.find_source(version.sources, entry.path) orelse continue;
            is_known = true;
            if (own.fingerprint == entry.fingerprint) break true;
        } else false;
        if (!is_known or is_same) continue;
        try out.print("source changed · {s}", .{entry.path});
        try story_cue_table.write_place(linked, out, entry.at);
    }
}

fn write_gone_sources(
    versions: []const Lock,
    sources: []const line_lock.Source,
    out: *std.Io.Writer,
) std.Io.Writer.Error!void {
    for (versions, 0..) |*version, index| {
        for (version.sources) |*source| {
            if (line_lock.find_source(sources, source.path) != null) continue;
            const is_told = for (versions[0..index]) |*earlier| {
                if (line_lock.find_source(earlier.sources, source.path) != null) break true;
            } else false;
            if (!is_told) try out.print("source gone · {s}\n", .{source.path});
        }
    }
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

/// A script on its own shares its folder with no other story: both would write one lock file.
fn check_alone(context: *const Context, source: *const Source) Error!void {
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
            .{},
        ),
    };
    if (conflict != null and !options.merge) return report(
        context,
        line_lock.path ++ " has a merge conflict: '{s} --merge' resolves it",
        .{try options.command(context)},
    );
    const single = [_][]const u8{before};
    const sources: []const []const u8 = if (conflict) |*sides| sides else &single;
    const versions = try context.arena.alloc(Lock, sources.len);
    for (versions, sources) |*version, text| {
        version.* = story_texts.read_lock(context, text) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            error.LockInvalid => return error.Reported,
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
    template: []const u8,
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
            .after = template,
        },
    };
    var status: Status = .ok;
    for (&files) |*file| {
        if (file.before) |bytes| if (std.mem.eql(u8, bytes, file.after)) continue;
        if (options.check) {
            context.err.print("kreate: {s} isn't up to date: run '{s}'\n", .{
                file.path,
                try options.command(context),
            }) catch {};
            status = .failed;
            continue;
        }
        try story_texts.write_file(context, folder, file.path, file.after);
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

/// Tells each text that may print an item no catalog has, as nothing says of which enum.
fn write_unknown(
    units: *const Units,
    unknown: []const u32,
    out: *std.Io.Writer,
) std.Io.Writer.Error!void {
    for (unknown) |index| {
        const at = units.list[index].at;
        const path = units.linked.files[at.file].path;
        assert(path.len > 0 and at.line > 0);
        try out.print("{s}:{d}:{d}: ", .{ path, at.line, at.column });
        try out.writeAll("an item printed here isn't translated: its enum isn't known\n");
    }
}

/// The bytes of `l10n/story.pot`: each of `units` with its line in `lock`, their own,
/// the items they print, and the values of `grammar`.
fn template_of(
    context: *const Context,
    units: *const Units,
    grammar: *const grammar_units.Units,
    lock: *const Lock,
) Error![]const u8 {
    const arena = context.arena;
    const lines_found = try unit_lines.of(arena, units.list, lock);
    const lines_all = try arena.alloc(*const line_lock.Line, lines_found.len);
    for (lines_all, lines_found) |*line, found| line.* = found.?;
    var text: std.Io.Writer.Allocating = .init(arena);
    const printed = try compiler.printed_items.collect(arena, units);
    write_unknown(units, printed.unknown, context.out) catch {};
    const entries = try catalog.template(arena, &.{
        .units = units,
        .lines = lines_all,
        .items = printed.items,
        .grammar = grammar.*,
    });
    compiler.po.write(entries, &text.writer) catch return error.OutOfMemory;
    if (text.written().len <= limits.catalog_file_bytes_max) return text.written();
    return report(context, catalog.template_path ++ " would be longer than {d} bytes", .{
        limits.catalog_file_bytes_max,
    });
}
