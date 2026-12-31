//! `kreate preview CODE [DIR]` (spec §10.3.4, §11.4.1): the story as a player of a language
//! reads it, in `l10n/preview/CODE/` (story_preview.zig), for the translator, who sees each
//! translation where it stands, and for whoever checks it. The folder is written anew as a whole.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const build_packs = @import("build_packs.zig");
const Context = @import("context.zig").Context;
const story_texts = @import("story_texts.zig");
const Status = @import("root.zig").Status;

const language_packs = compiler.language_packs;

const usage = "usage: kreate preview CODE [DIR]\n";

pub fn preview(context: *const Context, arguments: []const []const u8) Status {
    const is_usage = arguments.len == 0 or arguments.len > 2 or for (arguments) |argument| {
        if (argument.len == 0 or argument[0] == '-') break true;
    } else false;
    if (is_usage) {
        context.err.writeAll(usage) catch {};
        return .usage;
    }
    const path = if (arguments.len == 2) arguments[1] else ".";
    write_preview(context, arguments[0], path) catch |failure| {
        if (failure == error.OutOfMemory) {
            context.err.writeAll("kreate: no memory for the story's preview\n") catch {};
        }
        return .failed;
    };
    return .ok;
}

fn write_preview(
    context: *const Context,
    code: []const u8,
    path: []const u8,
) story_texts.Error!void {
    const arena = context.arena;
    const texts = try story_texts.open(context, path);
    defer texts.close(context);
    // Says which languages there are.
    _ = try texts.target(context, code);
    const languages = texts.units.linked.languages;
    const place: u32 = for (languages, 0..) |*own, index| {
        if (std.mem.eql(u8, own.text(), code)) break @intCast(index);
    } else unreachable;
    const story: language_packs.Story = .{
        .files = texts.files,
        .linked = texts.units.linked,
        .lock = texts.lock_source,
        .entries = try build_packs.read_translations(context, path, languages[1..]),
    };
    var remarks: std.ArrayList(language_packs.Remark) = .empty;
    const shown = read_shown(context, &story, place, &remarks) catch |failure| {
        _ = build_packs.write_remarks(context, remarks.items, false);
        return if (failure == error.OutOfMemory) error.OutOfMemory else error.Reported;
    };
    _ = build_packs.write_remarks(context, remarks.items, false);
    assert(shown.len == texts.lines.len);
    try write_files(context, &texts, &.{
        .files = texts.files,
        .units = &texts.units,
        .lines = texts.lines,
        .shown = shown,
        .printers = &(try compiler.data_printers.collect(arena, &texts.units)),
        .code = code,
    });
}

/// What each text shows in language `place`. `texts.open` found that each has its line ID, so
/// the packs' units are the story's.
fn read_shown(
    context: *const Context,
    story: *const language_packs.Story,
    place: u32,
    remarks: *std.ArrayList(language_packs.Remark),
) language_packs.Error![]const ?language_packs.Shown {
    assert(place > 0);
    var builder: language_packs.Builder = try .init(context.gpa, context.arena, story, remarks);
    return builder.shown(place);
}

fn write_files(
    context: *const Context,
    texts: *const story_texts.Texts,
    story: *const compiler.story_preview.Story,
) story_texts.Error!void {
    const arena = context.arena;
    const preview_folder = compiler.story_files.preview_folder;
    const folder = try std.fmt.allocPrint(arena, "{s}{s}", .{ preview_folder, story.code });
    // What the last run wrote of a file that is gone since.
    texts.folder.deleteTree(context.io, folder) catch |failure| {
        return story_texts.report(context, "can't write '{s}' anew: {t}", .{ folder, failure });
    };
    var count: u32 = 0;
    for (story.files, 0..) |file, index| {
        const bytes = try compiler.story_preview.of_file(arena, story, @intCast(index)) orelse
            continue;
        const path = try std.fmt.allocPrint(arena, "{s}/{s}", .{ folder, file.path });
        try story_texts.write_file(context, texts.folder, path, bytes);
        count += 1;
    }
    var translated: u32 = 0;
    for (story.shown) |maybe_shown| translated += @intFromBool(maybe_shown != null);
    context.out.print("wrote {s}: {d} file{s}, {d} of {d} texts translated\n", .{
        folder,
        count,
        if (count == 1) "" else "s",
        translated,
        story.shown.len,
    }) catch {};
}
