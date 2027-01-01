//! `kreate build [DIR] [--mod MOD] [--strict] [-o FILE]` (spec §11.4.1): checks as `kreate
//! check` does, then writes the linked story (docs/linked_format.md), the same bytes
//! `kreate.link` gives, and beside it a pack for each language it is translated to
//! (build_packs.zig). Without `-o`, the file is named after the story's folder or script and
//! stands beside it, never in the story: `kreate build story` writes `story.kreate`, and
//! `story.de.kreate` for German.
//!
//! `--strict`, for a release build, refuses more than the link does (build_strict.zig). A
//! build that fails writes no file.
//!
//! With `--mod`, it checks the data files of a mod of the story, and writes the packs of their
//! texts alone (build_mod.zig), beside the mod's folder: `winter.de.kreate` for `winter/`.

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

const linked_image = compiler.linked_image;
pub const extension = ".kreate";

const usage = "usage: kreate build [DIR] [--mod MOD] [--strict] [-o FILE]\n";

const Options = struct {
    path: []const u8 = ".",
    mod: ?[]const u8 = null,
    output: ?[]const u8 = null,
    strict: bool = false,
};

pub fn build(context: *const Context, arguments: []const []const u8) Status {
    const options = read_options(arguments) orelse {
        context.err.writeAll(usage) catch {};
        return .usage;
    };
    return write_files(context, &options) catch |failure| {
        if (failure == error.OutOfMemory) {
            context.err.writeAll("kreate: no memory for the linked story\n") catch {};
        }
        return .failed;
    };
}

/// What `build_story` wrote.
pub const Built = struct {
    /// The linked story.
    file: []const u8,
    /// The languages with a pack beside it.
    codes: []const []const u8,
};

/// `kreate build PATH`, for a program that has kreate in it (fizzy-kreate), or null where
/// `context.err` says why there is none.
pub fn build_story(context: *const Context, path: []const u8, strict: bool) ?Built {
    assert(path.len > 0);
    return write_built(context, &.{ .path = path, .strict = strict }) catch |failure| {
        if (failure == error.OutOfMemory) {
            context.err.writeAll("kreate: no memory for the linked story\n") catch {};
        }
        return null;
    };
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
        try write_packs(context, file, packs);
        return .ok;
    }
    return if (try write_built(context, options) == null) .failed else .ok;
}

fn write_built(context: *const Context, options: *const Options) story_texts.Error!?Built {
    assert(options.mod == null);
    const linking = story.read_and_link(context, options.path) orelse return null;
    if (options.strict and !build_strict.passes(context, &linking)) return null;
    const file = options.output orelse
        (default_output(context, options.path) orelse return null);
    assert(file.len > 0);
    const packs = try write_story(context, options.path, file, &linking, options.strict);
    const codes = try context.arena.alloc([]const u8, packs.len);
    for (codes, packs) |*code, *pack| code.* = pack.code;
    return .{ .file = file, .codes = codes };
}

/// Writes the story of `linking` to `file`, and its packs beside it, which it gives.
fn write_story(
    context: *const Context,
    path: []const u8,
    file: []const u8,
    linking: *const kreate.Linking,
    strict: bool,
) story_texts.Error![]const build_packs.Pack {
    const linked = linking.linked.?;
    const packs = try build_packs.make(context, path, linking, strict);
    const arena = context.arena;
    const bytes = try arena.alloc(u8, @intCast(linked_image.image_bytes(linked)));
    var writer: std.Io.Writer = .fixed(bytes);
    // The image is exactly `image_bytes` long.
    linked_image.write(linked, &writer) catch unreachable;
    assert(writer.buffered().len == bytes.len);
    try write_file(context, file, bytes);
    try write_packs(context, file, packs);
    return packs;
}

/// Writes `packs` beside `file`, the story's, named after it: `NAME.de.kreate`.
fn write_packs(
    context: *const Context,
    file: []const u8,
    packs: []const build_packs.Pack,
) story_texts.Error!void {
    assert(file.len > 0);
    const is_named = std.mem.endsWith(u8, file, extension);
    const stem = if (is_named) file[0 .. file.len - extension.len] else file;
    for (packs) |*pack| {
        const parts = .{ stem, pack.code, extension };
        const name = try std.fmt.allocPrint(context.arena, "{s}.{s}{s}", parts);
        try write_file(context, name, pack.bytes);
    }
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

/// `NAME.kreate` beside the story's folder or script, NAME its folder's name or its
/// script's stem; null, and said why, when there is none.
fn default_output(context: *const Context, path: []const u8) ?[]const u8 {
    const real = context.cwd.realPathFileAlloc(context.io, path, context.arena) catch |failure|
        {
            context.err.print("kreate: can't find '{s}': {t}\n", .{ path, failure }) catch {};
            return null;
        };
    const stem = if (std.mem.endsWith(u8, real, ".krt")) real[0 .. real.len - 4] else real;
    if (std.mem.endsWith(u8, stem, extension)) {
        context.err.print("kreate: '{s}' is a story's file: name the output with -o\n", .{
            path,
        }) catch {};
        return null;
    }
    return std.mem.concat(context.arena, u8, &.{ stem, extension }) catch {
        context.err.writeAll("kreate: no memory for the output's name\n") catch {};
        return null;
    };
}
