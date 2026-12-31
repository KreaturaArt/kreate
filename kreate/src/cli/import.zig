//! `kreate import CODE FILE [DIR] [--mod MOD]` (spec §10.1.6, §10.3.1, §11.4.1): checks a
//! translation that came back and merges it into the language's catalog, `l10n/CODE.po`
//! (catalog_import.zig), which no other command writes. An entry that breaks a rule is told at
//! its line in FILE and not taken; the others are, and the catalog keeps what it had for the
//! rest. A file that can't be read, or isn't the language's, changes nothing. FILE is PO, or by
//! its name CSV or XLIFF. The values of language data go into the files that the game reads,
//! `l10n/CODE/PATH.ziggy` (grammar_catalog.zig).
//!
//! `kreate import --check [DIR]`, for CI, checks the catalogs of all the story's languages as
//! they are, writes nothing, and says how far each is.
//!
//! With `--mod`, the texts are those that the mod's data files changed, and the catalogs the
//! mod's own (mod_texts.zig).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const core = @import("core");
const languages = core.languages;
const limits = core.limits;
const Context = @import("context.zig").Context;
const mod_texts = @import("mod_texts.zig");
const story_texts = @import("story_texts.zig");
const Status = @import("root.zig").Status;

const catalog = compiler.catalog;
const catalog_import = compiler.catalog_import;
const grammar_catalog = compiler.grammar_catalog;
const Remark = catalog_import.Remark;

const usage = "usage: kreate import CODE FILE [DIR] [--mod MOD]\n" ++
    "       kreate import --check [DIR] [--mod MOD]\n";

const Options = struct {
    /// The language and its file, or null to check them all.
    given: ?struct { code: []const u8, file: []const u8 },
    path: []const u8,
    mod: ?[]const u8,
};

/// Named as `run_export` is, whose own name is a keyword of Zig.
pub fn run_import(context: *const Context, arguments: []const []const u8) Status {
    const options = read_options(arguments) orelse {
        context.err.writeAll(usage) catch {};
        return .usage;
    };
    return run(context, &options) catch |failure| {
        if (failure == error.OutOfMemory) {
            context.err.writeAll("kreate: no memory for the story's catalogs\n") catch {};
        }
        return .failed;
    };
}

fn read_options(arguments: []const []const u8) ?Options {
    var positions: [3][]const u8 = undefined;
    var count: u32 = 0;
    var is_check = false;
    var mod: ?[]const u8 = null;
    var index: u32 = 0;
    while (index < arguments.len) : (index += 1) {
        const argument = arguments[index];
        if (std.mem.eql(u8, argument, "--check")) {
            is_check = true;
        } else if (std.mem.eql(u8, argument, "--mod")) {
            index += 1;
            if (mod != null or index == arguments.len) return null;
            mod = arguments[index];
        } else if (argument.len == 0 or argument[0] == '-' or count == positions.len) {
            return null;
        } else {
            positions[count] = argument;
            count += 1;
        }
    }
    if (is_check) {
        if (count > 1) return null;
        return .{ .given = null, .path = if (count == 1) positions[0] else ".", .mod = mod };
    }
    if (count < 2) return null;
    return .{
        .given = .{ .code = positions[0], .file = positions[1] },
        .path = if (count == 3) positions[2] else ".",
        .mod = mod,
    };
}

fn run(context: *const Context, options: *const Options) story_texts.Error!Status {
    if (options.given) |*given| try story_texts.check_format(context, given.file);
    const texts = try mod_texts.open_texts(context, options.path, options.mod);
    defer texts.close(context);
    const all = texts.catalog_texts();
    const has_limits = check_limits(context, &texts);
    const is_good = if (options.given) |*given|
        try import_file(context, &texts, &all, given.code, given.file)
    else
        try check_catalogs(context, &texts, &all);
    return if (has_limits and is_good) .ok else .failed;
}

/// Tells each text whose limit can't be held to (spec §10.1.8); whether there was none.
fn check_limits(context: *const Context, texts: *const story_texts.Texts) bool {
    var is_good = true;
    for (texts.units.list) |*unit| {
        if (!unit.has_wrong_limit) continue;
        is_good = false;
        context.err.print("{s}:{d}:{d}: its 'length_max' is no whole number\n", .{
            texts.units.linked.files[unit.at.file].path,
            unit.at.line,
            unit.at.column,
        }) catch {};
    }
    return is_good;
}

/// Merges the file at `path` into the catalog of `code`; whether every entry was good.
fn import_file(
    context: *const Context,
    texts: *const story_texts.Texts,
    all: *const catalog.Texts,
    code: []const u8,
    path: []const u8,
) story_texts.Error!bool {
    const arena = context.arena;
    const target = try texts.target(context, code);
    const data = try texts.read_data(context, &target);
    const before = try grammar_catalog.own_entries(
        arena,
        &all.grammar,
        try texts.read_catalog(context, &target),
        data.overlays,
    );
    const bytes_max = limits.catalog_file_bytes_max;
    const bytes = try story_texts.read_file(context, context.cwd, path, bytes_max) orelse
        return story_texts.report(context, "no file '{s}'", .{path});
    const given = try story_texts.parse_returned(context, &target, path, bytes);
    var story = story_of(texts, all, &target);
    story.data = &data;
    const reading = try catalog_import.read(context.gpa, arena, &story, &given, .{});
    write_remarks(path, reading.faults, context.err) catch {};
    write_remarks(path, reading.notes, context.out) catch {};
    if (reading.is_other) return false;
    const merged = try catalog_import.merge(arena, &story, before, &reading);
    const counts = (try catalog.merge(arena, all, &target, merged.entries)).counts;
    const files = try grammar_catalog.files_of(arena, &data, &all.grammar, merged.entries);
    const written = try bytes_of(context, &target, merged.entries);
    // First what the game reads: a value that only its file has is the language's too.
    try write_data(context, texts, files);
    try write_catalog(context, texts, &target, written, merged.entries.len);
    write_summary(context.out, &reading, &merged) catch {};
    write_counts(context.out, &target, counts) catch {};
    return reading.faults.len == 0;
}

fn story_of(
    texts: *const story_texts.Texts,
    all: *const catalog.Texts,
    target: *const catalog.Target,
) catalog_import.Story {
    assert(all.units == &texts.units);
    return .{ .files = texts.files, .texts = all, .lock = &texts.lock, .target = target };
}

/// The bytes of `target`'s catalog.
fn bytes_of(
    context: *const Context,
    target: *const catalog.Target,
    entries: []const compiler.po.Entry,
) story_texts.Error![]const u8 {
    assert(entries.len > 0);
    var bytes: std.Io.Writer.Allocating = .init(context.arena);
    compiler.po.write(entries, &bytes.writer) catch return error.OutOfMemory;
    const path = try target.path(context.arena);
    try check_length(context, path, bytes.written(), limits.catalog_file_bytes_max);
    return bytes.written();
}

fn check_length(
    context: *const Context,
    path: []const u8,
    bytes: []const u8,
    bytes_max: u32,
) error{Reported}!void {
    assert(path.len > 0);
    if (bytes.len <= bytes_max) return;
    return story_texts.report(context, "{s} would be longer than {d} bytes", .{ path, bytes_max });
}

/// Writes the catalog of `target` in one step, if it isn't as its file has it.
fn write_catalog(
    context: *const Context,
    texts: *const story_texts.Texts,
    target: *const catalog.Target,
    bytes: []const u8,
    entries_count: usize,
) story_texts.Error!void {
    const path = try target.path(context.arena);
    const bytes_max = limits.catalog_file_bytes_max;
    if (try story_texts.read_file(context, texts.folder, path, bytes_max)) |before| {
        if (std.mem.eql(u8, before, bytes)) return;
    }
    // A first catalog of nothing is no use to anyone.
    if (entries_count == 1) return;
    try story_texts.write_file(context, texts.folder, path, bytes);
    context.out.print("wrote {s}\n", .{path}) catch {};
}

/// Writes the language's data files that changed, each in one step.
fn write_data(
    context: *const Context,
    texts: *const story_texts.Texts,
    files: []const grammar_catalog.File,
) error{Reported}!void {
    for (files) |*file| try check_length(context, file.path, file.bytes, limits.file_bytes_max);
    for (files) |*file| {
        try story_texts.write_file(context, texts.folder, file.path, file.bytes);
        const lost = if (file.has_lost_comments) ", without the comments among its values" else "";
        context.out.print("wrote {s}{s}\n", .{ file.path, lost }) catch {};
    }
}

/// `de.po:12: K7Q2M: '{coins}' of the text isn't in the translation`.
fn write_remarks(
    path: []const u8,
    remarks: []const Remark,
    writer: *std.Io.Writer,
) std.Io.Writer.Error!void {
    for (remarks) |remark| {
        assert(remark.line > 0);
        try writer.print("{s}:{d}: ", .{ path, remark.line });
        if (remark.context.len > 0) try writer.print("{s}: ", .{remark.context});
        try writer.print("{s}\n", .{remark.message});
    }
}

/// `12 translations taken, 3 as they were, 1 refused, 2 fuzzy, 1 of a line that is gone`.
fn write_summary(
    writer: *std.Io.Writer,
    reading: *const catalog_import.Reading,
    merged: *const catalog_import.Merged,
) std.Io.Writer.Error!void {
    const plural = if (merged.taken == 1) "" else "s";
    try writer.print("{d} translation{s} taken", .{ merged.taken, plural });
    const others = [_]struct { u32, []const u8 }{
        .{ merged.same, "as the catalog has it" },
        .{ @intCast(reading.faults.len), "refused" },
        .{ reading.fuzzy, "fuzzy" },
        .{ merged.older, "of an older text than the catalog's" },
        .{ reading.gone, "of a text that is gone" },
    };
    for (others) |other| {
        const count, const text = other;
        if (count > 0) try writer.print(", {d} {s}", .{ count, text });
    }
    try writer.writeByte('\n');
}

/// `de: 40 texts, 30 translated, 4 fuzzy, 6 not translated`.
fn write_counts(
    writer: *std.Io.Writer,
    target: *const catalog.Target,
    counts: catalog.Counts,
) std.Io.Writer.Error!void {
    assert(counts.empty + counts.fuzzy <= counts.texts);
    try writer.print("{s}: {d} text{s}, {d} translated, {d} fuzzy, {d} not translated\n", .{
        target.code,
        counts.texts,
        if (counts.texts == 1) "" else "s",
        counts.texts - counts.empty - counts.fuzzy,
        counts.fuzzy,
        counts.empty,
    });
}

/// Checks the catalog of each language that the story is translated to; whether every entry
/// of them is good.
fn check_catalogs(
    context: *const Context,
    texts: *const story_texts.Texts,
    all: *const catalog.Texts,
) story_texts.Error!bool {
    const codes = texts.units.linked.languages;
    if (codes.len < 2) {
        context.out.writeAll("the story is translated to no language\n") catch {};
        return true;
    }
    const arena = context.arena;
    var is_good = true;
    const has_data = try arena.alloc(bool, codes.len);
    @memset(has_data, true);
    // A language whose files can't be read leaves the others to be checked all the same.
    for (codes[1..], 1..) |*code, place| {
        const target = try texts.target(context, code.text());
        const maybe_entries: ?[]const compiler.po.Entry =
            texts.read_catalog(context, &target) catch |failure| switch (failure) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Reported => null,
            };
        is_good = is_good and maybe_entries != null;
        // The faults of the one it falls back on are told.
        if (languages.fallback_of(codes, @intCast(place))) |below| {
            has_data[place] = has_data[below];
        }
        if (!has_data[place]) continue;
        const data = texts.read_data(context, &target) catch |failure| switch (failure) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Reported => {
                has_data[place] = false;
                is_good = false;
                continue;
            },
        };
        const entries = maybe_entries orelse continue;
        const own = try grammar_catalog.own_entries(arena, &all.grammar, entries, data.overlays);
        var story = story_of(texts, all, &target);
        story.overlays = data.overlays;
        const options: catalog_import.Options = .{ .is_own = true };
        const returned: catalog_import.Returned = .{ .entries = own };
        const reading = try catalog_import.read(context.gpa, arena, &story, &returned, options);
        const path = try target.path(arena);
        write_remarks(path, reading.faults, context.err) catch {};
        write_remarks(path, reading.notes, context.out) catch {};
        const counts = (try catalog.merge(arena, all, &target, own)).counts;
        write_counts(context.out, &target, counts) catch {};
        is_good = is_good and reading.faults.len == 0;
    }
    return is_good;
}
