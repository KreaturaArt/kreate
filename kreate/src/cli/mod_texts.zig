//! A mod's own texts on disk, for the translation commands with `--mod` (spec §10.2.8): the
//! story is linked with the mod's data files in the places of its own (story_mod.zig), and the
//! texts that the mod changed have their lock file, template and catalogs in the mod's
//! `l10n/`. A fault is written to the context's `err`, and stops the command.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const kreate_data = @import("kreate_data");
const Context = @import("context.zig").Context;
const story = @import("story.zig");
const story_texts = @import("story_texts.zig");

const Entry = compiler.story_files.Entry;
const Error = story_texts.Error;
const Source = compiler.story_walk.Source;
const Units = compiler.translation_units.Units;
const report = story_texts.report;
const story_mod = compiler.story_mod;

pub const Mod = struct {
    /// Its folder, open: `close` it.
    source: Source,
    files: []const story_mod.File,
    /// The story with its files.
    linking: kreate.Linking,
    /// The texts that it changed.
    units: Units,
    /// Its lock file's bytes, or null without one.
    lock: ?[]const u8,

    pub fn close(mod: *const Mod, context: *const Context) void {
        mod.source.close(context.io);
    }
};

/// The mod at `mod_path` of the story at `path`, which links with it and without it.
pub fn link(context: *const Context, path: []const u8, mod_path: []const u8) Error!Mod {
    assert(path.len > 0 and mod_path.len > 0);
    const arena = context.arena;
    const source = try open_folder(context, mod_path);
    errdefer source.close(context.io);
    try check_beside(context, path, mod_path);
    const shipped = files_at(context, path) catch |failure| {
        story.report_walk(context, path, failure);
        return error.Reported;
    };
    const linking = story.link_files(context, path, shipped) orelse return error.Reported;
    const entries = files_at(context, mod_path) catch |failure| {
        if (failure == error.NotAStory) return report_empty(context, mod_path);
        return report(context, "can't read the mod at '{s}': {t}", .{ mod_path, failure });
    };
    const linked = linking.linked.?;
    var diagnostic: kreate_data.Diagnostic = .{};
    const files = story_mod.files_of(arena, linked, shipped, entries, &diagnostic) catch |failure| {
        if (failure == error.OutOfMemory) return error.OutOfMemory;
        diagnostic.path = try std.fs.path.join(arena, &.{ mod_path, diagnostic.path });
        story_texts.write_diagnostic(context, &diagnostic);
        return error.Reported;
    };
    if (files.len == 0) return report_empty(context, mod_path);
    const replaced = try story_mod.replaced_entries(arena, shipped, files);
    const modded = story.link_files(context, path, replaced) orelse return error.Reported;
    const all = try story_texts.units_of(context, &modded);
    return .{
        .source = source,
        .files = files,
        .linking = modded,
        .units = try story_mod.own_units(arena, linked, &all),
        .lock = for (entries) |*entry| {
            if (compiler.story_files.is_lock(entry.path)) break entry.bytes;
        } else null,
    };
}

fn files_at(context: *const Context, path: []const u8) compiler.story_walk.Error![]const Entry {
    return compiler.story_walk.walk(context.io, context.arena, context.cwd, path);
}

fn report_empty(context: *const Context, mod_path: []const u8) error{Reported} {
    return report(context, "'{s}' is no mod: a folder with '.ziggy' files that replace the " ++
        "story's, at their paths", .{mod_path});
}

fn open_folder(context: *const Context, mod_path: []const u8) Error!Source {
    const source = Source.open(context.io, context.cwd, mod_path) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.FileNotFound => return report(context, "no mod at '{s}'", .{mod_path}),
        error.NotAStory => return report_empty(context, mod_path),
        else => return report(context, "can't read the mod at '{s}': {t}", .{ mod_path, failure }),
    };
    if (source.script == null) return source;
    source.close(context.io);
    return report_empty(context, mod_path);
}

/// A mod in the folder of a story would be more files of that story.
fn check_beside(context: *const Context, path: []const u8, mod_path: []const u8) Error!void {
    const story_real = try real_path(context, path);
    const mod_real = try real_path(context, mod_path);
    if (!std.mem.startsWith(u8, mod_real, story_real)) return;
    const rest = mod_real[story_real.len..];
    if (rest.len > 0 and rest[0] != '/') return;
    return report(context, "the mod '{s}' is in the story's folder, where its files are the " ++
        "story's: put it beside the story", .{mod_path});
}

fn real_path(context: *const Context, path: []const u8) Error![]const u8 {
    return context.cwd.realPathFileAlloc(context.io, path, context.arena) catch |failure| {
        if (failure == error.OutOfMemory) return error.OutOfMemory;
        return report(context, "can't find '{s}': {t}", .{ path, failure });
    };
}

/// The texts of the story at `path`, or those of the mod at `maybe_mod`, each with its line.
pub fn open_texts(
    context: *const Context,
    path: []const u8,
    maybe_mod: ?[]const u8,
) Error!story_texts.Texts {
    const mod_path = maybe_mod orelse return story_texts.open(context, path);
    const mod = try link(context, path, mod_path);
    errdefer mod.close(context);
    return texts_of(context, &mod, mod_path);
}

/// The texts of `mod`, each with its line.
pub fn texts_of(
    context: *const Context,
    mod: *const Mod,
    mod_path: []const u8,
) Error!story_texts.Texts {
    const command = try std.fmt.allocPrint(context.arena, "kreate lines --mod {s}", .{mod_path});
    const source = mod.lock orelse
        return report(context, "the mod's texts have no line IDs: run '{s}'", .{command});
    const lock = story_texts.read_lock(context, source) catch |failure| switch (failure) {
        error.OutOfMemory => return error.OutOfMemory,
        error.LockInvalid => return error.Reported,
    };
    return .{
        .folder = mod.source.folder,
        .files = mod.linking.imported.listing.files,
        .linking = mod.linking,
        .units = mod.units,
        .lock = lock,
        .lock_source = source,
        .lines = try story_texts.lines_of(context, &mod.units, &lock, command),
        // Its texts are literal, and print none.
        .items = &.{},
        .listed = &.{},
        .grammar = .{},
    };
}
