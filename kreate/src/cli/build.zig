//! `kreate build [DIR] [--mod MOD] [--strict] [--compress] [-o FILE]` (spec §11.4.1, §11.4.8):
//! checks as `kreate check` does, then writes the story's bundle (docs/bundle_format.md): the
//! linked story, the same bytes `kreate.link` gives, a pack for each language it is translated
//! to (build_packs.zig), and its cast. Without `-o`, the file is named after the story's folder
//! or script and stands beside it, never in the story: `kreate build story` writes
//! `story.kreate.bin`.
//!
//! `--compress` deflates what the bundle holds. `--strict`, for a release build, refuses more
//! than the link does (build_strict.zig). A build that fails writes no file.
//!
//! With `--mod`, it checks the data files of a mod of the story, and writes a bundle of the packs
//! of their texts alone (build_mod.zig), beside the mod's folder: `winter.kreate.bin` for
//! `winter/`.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const Context = @import("context.zig").Context;
const build_mod = @import("build_mod.zig");
const build_packs = @import("build_packs.zig");
const build_strict = @import("build_strict.zig");
const story = @import("story.zig");
const story_texts = @import("story_texts.zig");
const Status = @import("root.zig").Status;

const bundle = compiler.bundle;
const bundle_mod = compiler.bundle_mod;
const limits = @import("core").limits;
pub const extension = ".kreate.bin";

const usage = "usage: kreate build [DIR] [--mod MOD] [--strict] [--compress] [-o FILE]\n";

const Options = struct {
    path: []const u8 = ".",
    mod: ?[]const u8 = null,
    output: ?[]const u8 = null,
    strict: bool = false,
    compress: bool = false,
};

pub fn build(context: *const Context, arguments: []const []const u8) Status {
    const options = read_options(arguments) orelse {
        context.err.writeAll(usage) catch {};
        return .usage;
    };
    return write_files(context, &options) catch |failure| {
        if (failure == error.OutOfMemory) report_no_memory(context);
        return .failed;
    };
}

/// What `build_story` wrote.
pub const Built = struct {
    /// The bundle's file.
    file: []const u8,
    /// The languages that it has a pack of.
    codes: []const []const u8,
};

/// `kreate build PATH`, for a program that has kreate in it (fizzy-kreate), or null where
/// `context.err` says why there is none.
pub fn build_story(context: *const Context, path: []const u8, strict: bool) ?Built {
    assert(path.len > 0);
    return write_built(context, &.{ .path = path, .strict = strict }) catch |failure| {
        if (failure == error.OutOfMemory) report_no_memory(context);
        return null;
    };
}

/// The bytes that `kreate build PATH` writes, of the arena, for a program that puts them
/// somewhere itself (godot-kreate), or null where `context.err` says why there are none.
pub fn story_bundle(context: *const Context, path: []const u8, strict: bool) ?[]const u8 {
    assert(path.len > 0);
    const made = make_story(context, &.{ .path = path, .strict = strict }) catch |failure| {
        if (failure == error.OutOfMemory) report_no_memory(context);
        return null;
    };
    return (made orelse return null).bytes;
}

fn report_no_memory(context: *const Context) void {
    context.err.writeAll("kreate: no memory for the linked story\n") catch {};
}

fn read_options(arguments: []const []const u8) ?Options {
    var options: Options = .{};
    var path: ?[]const u8 = null;
    var index: u32 = 0;
    while (index < arguments.len) : (index += 1) {
        const argument = arguments[index];
        const has_value = index + 1 < arguments.len;
        if (std.mem.eql(u8, argument, "-o") and has_value and options.output == null) {
            index += 1;
            options.output = arguments[index];
        } else if (std.mem.eql(u8, argument, "--mod") and has_value and options.mod == null) {
            index += 1;
            options.mod = arguments[index];
        } else if (std.mem.eql(u8, argument, "--strict")) {
            options.strict = true;
        } else if (std.mem.eql(u8, argument, "--compress")) {
            options.compress = true;
        } else if (path == null and !std.mem.startsWith(u8, argument, "-")) {
            path = argument;
        } else {
            return null;
        }
    }
    options.path = path orelse options.path;
    assert(options.path.len > 0);
    return options;
}

fn write_files(context: *const Context, options: *const Options) story_texts.Error!Status {
    if (options.mod) |mod_path| {
        const packs = try build_mod.make(context, options.path, mod_path, options.strict);
        if (packs.len == 0) return .ok;
        const file = options.output orelse
            (default_output(context, mod_path) orelse return .failed);
        var parts: bundle_mod.Parts = .{ .packs = packs };
        if (options.compress) parts.deflated = try bundle_mod.deflate(context.arena, &parts);
        try write_file(context, file, try bytes_of(context, bundle_mod, &parts));
        return .ok;
    }
    return if (try write_built(context, options) == null) .failed else .ok;
}

fn write_built(context: *const Context, options: *const Options) story_texts.Error!?Built {
    const made = try make_story(context, options) orelse return null;
    const file = options.output orelse
        (default_output(context, options.path) orelse return null);
    assert(file.len > 0);
    try write_file(context, file, made.bytes);
    return .{ .file = file, .codes = made.codes };
}

/// A story's bundle, and the languages that it has a pack of.
const Made = struct { bytes: []const u8, codes: []const []const u8 };

fn make_story(context: *const Context, options: *const Options) story_texts.Error!?Made {
    assert(options.mod == null);
    const linking = story.read_and_link(context, options.path) orelse return null;
    if (options.strict and !build_strict.passes(context, &linking)) return null;
    const arena = context.arena;
    const linked = linking.linked.?;
    var parts: bundle.Parts = .{
        .linked = linked,
        .packs = try build_packs.make(context, options.path, &linking, options.strict),
        .files = try bundle.tool_files(arena, linking.imported.listing.files),
    };
    if (options.compress) parts.deflated = try bundle.deflate(arena, &parts);
    const bytes = try bytes_of(context, bundle, &parts);
    const codes = try arena.alloc([]const u8, parts.packs.len);
    for (codes, linked.languages[linked.languages.len - codes.len ..]) |*code, *language| {
        code.* = language.text();
    }
    return .{ .bytes = bytes, .codes = codes };
}

/// The bundle of `parts`, which `format` writes, or said why there is none.
fn bytes_of(
    context: *const Context,
    comptime format: type,
    parts: *const format.Parts,
) story_texts.Error![]const u8 {
    if (!format.fits_limits(parts)) {
        const message = "it is larger than a bundle may be: {d} MiB for the linked story and " ++
            "for each language's pack, {d} MiB for the file";
        return story_texts.report(context, message, .{
            limits.bundle_entry_bytes_max >> 20, limits.bundle_bytes_max >> 20,
        });
    }
    const bytes = try context.arena.alloc(u8, @intCast(format.image_bytes(parts)));
    var writer: std.Io.Writer = .fixed(bytes);
    // The bundle is exactly `image_bytes` long.
    format.write(parts, &writer) catch unreachable;
    assert(writer.end == bytes.len);
    return bytes;
}

fn write_file(
    context: *const Context,
    file: []const u8,
    bytes: []const u8,
) error{Reported}!void {
    assert(bytes.len > 0);
    context.cwd.writeFile(context.io, .{ .sub_path = file, .data = bytes }) catch |failure| {
        return story_texts.report(context, "can't write '{s}': {t}", .{ file, failure });
    };
}

/// `NAME.kreate.bin` beside the story's folder or script, or the mod's folder, NAME the folder's
/// name or the script's stem; null, and said why, when there is none.
fn default_output(context: *const Context, path: []const u8) ?[]const u8 {
    assert(path.len > 0);
    const real = context.cwd.realPathFileAlloc(context.io, path, context.arena) catch |failure|
        {
            context.err.print("kreate: can't find '{s}': {t}\n", .{ path, failure }) catch {};
            return null;
        };
    const stem = for ([_][]const u8{ ".krt", ".kreate" }) |script| {
        if (std.mem.endsWith(u8, real, script)) break real[0 .. real.len - script.len];
    } else real;
    return std.mem.concat(context.arena, u8, &.{ stem, extension }) catch {
        context.err.writeAll("kreate: no memory for the output's name\n") catch {};
        return null;
    };
}
