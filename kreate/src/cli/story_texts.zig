//! A story's texts on disk, for the commands of the translation kit (spec §10): its units,
//! each with its line of the lock file, its languages, and their catalogs. A fault is written
//! to the context's `err`, and stops the command.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const kreate_data = @import("kreate_data");
const core = @import("core");
const limits = core.limits;
const Context = @import("context.zig").Context;
const story = @import("story.zig");
const options = @import("cli_options");
/// Never analysed in a build without the XML parser it imports.
const xliff_read = if (options.reads_xliff) @import("xliff_read.zig") else struct {};

const catalog = compiler.catalog;
const line_lock = compiler.line_lock;
const translation_units = compiler.translation_units;
const grammar_catalog = compiler.grammar_catalog;
const language_overlays = compiler.language_overlays;
const Code = core.languages.Code;
const Dir = std.Io.Dir;
const Listed = compiler.story_walk.Listed;
const Units = translation_units.Units;

/// What stops a command once its reason is written.
pub const Error = error{Reported} || std.mem.Allocator.Error;

pub const Texts = struct {
    /// The story's folder, open: `close` it.
    folder: Dir,
    /// The files the story was linked from.
    files: []const compiler.story_files.File,
    linking: kreate.Linking,
    units: Units,
    lock: line_lock.Lock,
    /// Its file's bytes.
    lock_source: []const u8,
    /// Each unit's line.
    lines: []const *const line_lock.Line,
    /// The items that a text may print.
    items: []const compiler.printed_items.Item,
    /// The languages' files, and the values of the story's data that some stand over.
    listed: []const Listed,
    grammar: compiler.grammar_units.Units,

    pub fn close(texts: *const Texts, context: *const Context) void {
        texts.folder.close(context.io);
    }

    /// What a catalog has an entry of.
    pub fn catalog_texts(texts: *const Texts) catalog.Texts {
        assert(texts.lines.len == texts.units.list.len);
        return .{
            .units = &texts.units,
            .lines = texts.lines,
            .items = texts.items,
            .grammar = texts.grammar,
        };
    }

    /// The language `code` that the story is translated to.
    pub fn target(
        texts: *const Texts,
        context: *const Context,
        code: []const u8,
    ) Error!catalog.Target {
        const codes = texts.units.linked.languages;
        for (codes, 0..) |*own, index| {
            if (!std.mem.eql(u8, own.text(), code)) continue;
            if (index == 0) break;
            // The link takes only the languages kreate has.
            const language = core.languages.Language.find(code) catch unreachable;
            return .{ .code = own.text(), .language = language };
        } else return report(context, "'{s}' is none of the languages in story.ziggy", .{code});
        return report(context, "'{s}' is the language the story is written in", .{code});
    }

    /// The entries of the catalog of `language`, none when it has no file yet.
    pub fn read_catalog(
        texts: *const Texts,
        context: *const Context,
        language: *const catalog.Target,
    ) Error![]const compiler.po.Entry {
        const path = try language.path(context.arena);
        const bytes_max = limits.catalog_file_bytes_max;
        const bytes = try read_file(context, texts.folder, path, bytes_max) orelse return &.{};
        return parse_catalog(context, path, bytes);
    }

    /// The data that `language` has over the story's; each fault in its files is told.
    pub fn read_data(
        texts: *const Texts,
        context: *const Context,
        language: *const catalog.Target,
    ) Error!grammar_catalog.Data {
        const codes = texts.units.linked.languages;
        const place: u32 = for (codes, 0..) |*own, index| {
            if (std.mem.eql(u8, own.text(), language.code)) break @intCast(index);
        } else unreachable;
        const fallback = core.languages.fallback_of(codes, place);
        const under: []const language_overlays.Overlay = if (fallback) |below|
            (try texts.read_data_over(context, &codes[below], &.{})).overlays
        else
            &.{};
        return texts.read_data_over(context, &codes[place], under);
    }

    fn read_data_over(
        texts: *const Texts,
        context: *const Context,
        code: *const Code,
        under: []const language_overlays.Overlay,
    ) Error!grammar_catalog.Data {
        const arena = context.arena;
        const language: language_overlays.Language = .{
            .linked = texts.units.linked,
            .code = code.text(),
            .entries = try read_overlays(context, texts.folder, texts.listed, code[0..1]),
            .under = under,
        };
        var faults: std.ArrayList(kreate_data.Diagnostic) = .empty;
        const read = language_overlays.read;
        const overlays = read(context.gpa, arena, &language, &faults) catch |failure| {
            if (failure == error.OutOfMemory) return error.OutOfMemory;
            assert(faults.items.len > 0);
            for (faults.items) |*fault| write_diagnostic(context, fault);
            return error.Reported;
        };
        return .{ .language = language, .overlays = overlays };
    }
};

/// The data files among `listed`, in `folder`, that the languages `codes` have.
pub fn read_overlays(
    context: *const Context,
    folder: Dir,
    listed: []const Listed,
    codes: []const Code,
) Error![]const compiler.story_files.Entry {
    assert(codes.len > 0);
    var files: std.ArrayList(compiler.story_files.Entry) = .empty;
    for (listed) |*file| {
        const is_own = for (codes) |*code| {
            if (compiler.story_files.overlaid_by(file.path, code.text()) != null) break true;
        } else false;
        if (!is_own) continue;
        const bytes = try read_file(context, folder, file.path, limits.file_bytes_max);
        // One that went since it was listed.
        try files.append(context.arena, .{ .path = file.path, .bytes = bytes orelse continue });
    }
    return files.items;
}

/// The entries of the PO file `bytes`, read from `path`; a fault in it is told.
pub fn parse_catalog(
    context: *const Context,
    path: []const u8,
    bytes: []const u8,
) Error![]const compiler.po.Entry {
    assert(path.len > 0);
    var diagnostic: kreate_data.Diagnostic = .{};
    return compiler.po_read.read(context.arena, path, bytes, &diagnostic) catch |failure| {
        return report_unread(context, &diagnostic, failure);
    };
}

/// What the file `bytes`, read from `path`, translates to the language `target`, in the format
/// its name says: PO unless it is one of the others. A fault in it is told.
pub fn parse_returned(
    context: *const Context,
    target: *const catalog.Target,
    path: []const u8,
    bytes: []const u8,
) Error!compiler.catalog_import.Returned {
    assert(path.len > 0);
    const arena = context.arena;
    var diagnostic: kreate_data.Diagnostic = .{};
    if (std.ascii.endsWithIgnoreCase(path, ".csv")) {
        return compiler.catalog_csv.read(arena, path, bytes, target, &diagnostic) catch |failure| {
            return report_unread(context, &diagnostic, failure);
        };
    }
    if (!is_xliff(path)) return .{ .entries = try parse_catalog(context, path, bytes) };
    if (!options.reads_xliff) return report_no_xliff(context, path);
    return xliff_read.read(context.gpa, arena, path, bytes, target, &diagnostic) catch |failure| {
        return report_unread(context, &diagnostic, failure);
    };
}

/// Tells a file that this build of the command can't read, whatever is in it.
pub fn check_format(context: *const Context, path: []const u8) error{Reported}!void {
    if (is_xliff(path) and !options.reads_xliff) return report_no_xliff(context, path);
}

fn is_xliff(path: []const u8) bool {
    return std.ascii.endsWithIgnoreCase(path, ".xlf") or
        std.ascii.endsWithIgnoreCase(path, ".xliff");
}

fn report_no_xliff(context: *const Context, path: []const u8) error{Reported} {
    assert(!options.reads_xliff);
    return report(context, "can't read '{s}': this command was built without XLIFF, as for a " ++
        "game's build; 'zig build' in the folder 'kreate' of kreate's repository builds one " ++
        "that reads it", .{path});
}

fn report_unread(
    context: *const Context,
    diagnostic: *const kreate_data.Diagnostic,
    failure: compiler.po_read.Error,
) Error {
    if (failure == error.OutOfMemory) return error.OutOfMemory;
    write_diagnostic(context, diagnostic);
    return error.Reported;
}

/// The texts of the story at `path`, which links, and whose every text has its line.
pub fn open(context: *const Context, path: []const u8) Error!Texts {
    assert(path.len > 0);
    const linking = story.read_and_link(context, path) orelse return error.Reported;
    return open_linked(context, path, &linking);
}

/// The texts of the story at `path` as `linking` has it, which worked. What the languages have
/// is read from the disk.
pub fn open_linked(
    context: *const Context,
    path: []const u8,
    linking: *const kreate.Linking,
) Error!Texts {
    assert(path.len > 0 and !linking.failed());
    const units = try units_of(context, linking);
    const source = linking.imported.listing.lock orelse
        return report(context, "the story's texts have no line IDs: run 'kreate lines'", .{});
    const lock = read_lock(context, source) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.LockInvalid => return error.Reported,
    };
    const lines = try lines_of(context, &units, &lock, "kreate lines");
    const opened = compiler.story_walk.Source.open(context.io, context.cwd, path) catch |failure| {
        story.report_walk(context, path, failure);
        return error.Reported;
    };
    errdefer opened.folder.close(context.io);
    const listed = opened.list_translations(context.io, context.arena) catch |failure| {
        story.report_walk(context, path, failure);
        return error.Reported;
    };
    const grammar = try grammar_of(context, units.linked, listed);
    if (!has_sources(&lock, &grammar)) {
        return report(context, "the data that a language has its own of changed: run " ++
            "'kreate lines'", .{});
    }
    return .{
        .items = (try compiler.printed_items.collect(context.arena, &units)).items,
        .listed = listed,
        .grammar = grammar,
        .folder = opened.folder,
        .files = linking.imported.listing.files,
        .linking = linking.*,
        .units = units,
        .lock = lock,
        .lock_source = source,
        .lines = lines,
    };
}

/// The line in `lock` of each of `units`; `command` gives one to a text that has none.
pub fn lines_of(
    context: *const Context,
    units: *const Units,
    lock: *const line_lock.Lock,
    command: []const u8,
) Error![]const *const line_lock.Line {
    assert(command.len > 0);
    const found = try compiler.unit_lines.of(context.arena, units.list, lock);
    const lines = try context.arena.alloc(*const line_lock.Line, found.len);
    for (lines, found, units.list) |*line, maybe_line, *unit| {
        line.* = maybe_line orelse {
            context.err.print("{s}:{d}:{d}: a text without a line ID: run '{s}'\n", .{
                units.linked.files[unit.at.file].path,
                unit.at.line,
                unit.at.column,
                command,
            }) catch {};
            return error.Reported;
        };
    }
    return lines;
}

/// Whether `lock` has the entries of `grammar` as they are.
fn has_sources(lock: *const line_lock.Lock, grammar: *const compiler.grammar_units.Units) bool {
    if (lock.sources.len != grammar.entries.len) return false;
    return for (grammar.entries) |*entry| {
        const source = line_lock.find_source(lock.sources, entry.path) orelse break false;
        if (source.fingerprint != entry.fingerprint) break false;
    } else true;
}

/// The translation units of a story that linked.
pub fn units_of(context: *const Context, linking: *const kreate.Linking) Error!Units {
    assert(!linking.failed());
    const files = linking.imported.listing.files;
    const units_max = limits.translation_units_max;
    return translation_units.collect(
        context.arena,
        files,
        linking.linked.?,
        units_max,
    ) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.TooManyUnits => report(context, translation_units.too_many_message, .{}),
    };
}

/// The values of the data files of `linked` that a language has data over: `listed` has the
/// languages' files.
pub fn grammar_of(
    context: *const Context,
    linked: *const compiler.story_linked.Linked,
    listed: []const compiler.story_walk.Listed,
) Error!compiler.grammar_units.Units {
    const paths = try context.arena.alloc([]const u8, listed.len);
    for (paths, listed) |*path, *file| path.* = file.path;
    return compiler.grammar_units.collect(context.arena, linked, paths) catch |failure| {
        if (failure == error.OutOfMemory) return error.OutOfMemory;
        return report(context, compiler.grammar_units.too_many_message, .{});
    };
}

/// The lock file of bytes `source`; a fault in it is told.
pub fn read_lock(context: *const Context, source: []const u8) line_lock.Error!line_lock.Lock {
    var diagnostic: kreate_data.Diagnostic = .{};
    return line_lock.read(context.arena, source, &diagnostic) catch |failure| {
        if (failure == error.LockInvalid) write_diagnostic(context, &diagnostic);
        return failure;
    };
}

pub fn write_diagnostic(context: *const Context, diagnostic: *const kreate_data.Diagnostic) void {
    assert(diagnostic.path.len > 0);
    context.err.print("{s}:{d}:{d}: {s}\n", .{
        diagnostic.path,
        diagnostic.line,
        diagnostic.column,
        diagnostic.message(),
    }) catch {};
}

pub fn report(
    context: *const Context,
    comptime format: []const u8,
    arguments: anytype,
) error{Reported} {
    comptime assert(format.len > 0);
    context.err.print("kreate: " ++ format ++ "\n", arguments) catch {};
    return error.Reported;
}

/// The bytes of the file at `path` in `folder`, or null when there is none.
pub fn read_file(
    context: *const Context,
    folder: Dir,
    path: []const u8,
    bytes_max: u32,
) Error!?[]const u8 {
    assert(path.len > 0);
    const limit: std.Io.Limit = .limited(bytes_max + 1);
    return folder.readFileAlloc(context.io, path, context.arena, limit) catch |failure| {
        return switch (failure) {
            error.FileNotFound => null,
            error.OutOfMemory => error.OutOfMemory,
            else => report(context, "can't read '{s}': {t}", .{ path, failure }),
        };
    };
}

/// Writes the file at `path` in `folder` in one step: a run that is stopped leaves it as it
/// was, not a part of it.
pub fn write_file(
    context: *const Context,
    folder: Dir,
    path: []const u8,
    bytes: []const u8,
) error{Reported}!void {
    assert(bytes.len > 0);
    replace_file(context.io, folder, path, bytes) catch |failure| {
        return report(context, "can't write '{s}': {t}", .{ path, failure });
    };
}

fn replace_file(io: std.Io, folder: Dir, path: []const u8, bytes: []const u8) !void {
    var atomic = try folder.createFileAtomic(io, path, .{ .make_path = true, .replace = true });
    defer atomic.deinit(io);
    try atomic.file.writeStreamingAll(io, bytes);
    try atomic.replace(io);
}
