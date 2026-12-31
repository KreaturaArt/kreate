//! `kreate voice [DIR] [--language CODE]` (spec §10.6, §11.4.1): the lines that the actors of a
//! language speak, each with its takes, as CSV files in `l10n/voice/CODE/`: one of each
//! character, and one of what nobody speaks. The files are written anew each time, and the
//! recordings may stand beside them.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const Context = @import("context.zig").Context;
const Shelf = @import("pack_shelf.zig").Shelf;
const story_texts = @import("story_texts.zig");
const voice_sheet = @import("voice_sheet.zig");
const Status = @import("root.zig").Status;

const Error = story_texts.Error;
const Path = compiler.story_state_keys.Path;
const Texts = story_texts.Texts;
const Voice = voice_sheet.Voice;
const none = compiler.translation_units.none;

const usage = "usage: kreate voice [DIR] [--language CODE]\n";
const sheet_extension = ".csv";

pub fn voice(context: *const Context, arguments: []const []const u8) Status {
    var path: ?[]const u8 = null;
    var code: ?[]const u8 = null;
    var index: u32 = 0;
    while (index < arguments.len) : (index += 1) {
        const argument = arguments[index];
        const more = index + 1 < arguments.len;
        if (std.mem.eql(u8, argument, "--language") and more and code == null) {
            index += 1;
            code = arguments[index];
        } else if (path == null and argument.len > 0 and argument[0] != '-') {
            path = argument;
        } else {
            context.err.writeAll(usage) catch {};
            return .usage;
        }
    }
    write_voice(context, path orelse ".", code) catch |failure| {
        if (failure == error.OutOfMemory) {
            context.err.writeAll("kreate: no memory for the story's voice lists\n") catch {};
        }
        return .failed;
    };
    return .ok;
}

fn write_voice(context: *const Context, path: []const u8, asked: ?[]const u8) Error!void {
    const arena = context.arena;
    const texts = try story_texts.open(context, path);
    defer texts.close(context);
    const source_code = kreate.languages.source_code(texts.units.linked);
    const code = asked orelse source_code;
    const is_source = std.mem.eql(u8, code, source_code);
    // Says which languages there are.
    if (!is_source) _ = try texts.target(context, code);
    var shelf: Shelf = try .init(context, path, &texts.linking);
    // Why there is none is written.
    const pack = if (is_source) null else shelf.source().find(code) orelse return error.Reported;
    const takes = try kreate.voice.collect(arena, &texts.units, pack);
    const lines: Voice = .{
        .units = &texts.units,
        .lines = texts.lines,
        .rows = try voice_sheet.sorted(arena, &texts.units, takes.rows),
        .has_source = !is_source,
    };
    const files = try write_sheets(context, &texts, &lines, code);
    try report(context, &lines, code, files);
    if (takes.untranslated > 0) {
        context.out.print("{d} line{s} of the story left out, as '{s}' doesn't translate {s}\n", .{
            takes.untranslated,
            if (takes.untranslated == 1) "" else "s",
            code,
            if (takes.untranslated == 1) "it" else "them",
        }) catch {};
    }
}

/// Writes the file of each speaker that has a line, and gives how many they are.
fn write_sheets(
    context: *const Context,
    texts: *const Texts,
    lines: *const Voice,
    code: []const u8,
) Error!u32 {
    const arena = context.arena;
    const linked = texts.units.linked;
    const folder = try std.fmt.allocPrint(arena, "l10n/voice/{s}", .{code});
    const characters_folder = try std.fmt.allocPrint(arena, "{s}/characters", .{folder});
    try clear(context, texts.folder, characters_folder);
    var count: u32 = 0;
    for (linked.tables.characters, 0..) |character, speaker| {
        const bytes = try voice_sheet.of_speaker(arena, lines, @intCast(speaker)) orelse continue;
        var name: std.Io.Writer.Allocating = .init(arena);
        const path: Path = .of(&linked.tree, character.declaration.to_int());
        path.write(&linked.tree, &name.writer) catch return error.OutOfMemory;
        const file = try std.fmt.allocPrint(arena, "{s}/{s}{s}", .{
            characters_folder, name.written(), sheet_extension,
        });
        try story_texts.write_file(context, texts.folder, file, bytes);
        count += 1;
    }
    const narration = try std.fmt.allocPrint(arena, "{s}/narration.csv", .{folder});
    if (try voice_sheet.of_speaker(arena, lines, none)) |bytes| {
        try story_texts.write_file(context, texts.folder, narration, bytes);
        return count + 1;
    }
    texts.folder.deleteFile(context.io, narration) catch |failure| switch (failure) {
        error.FileNotFound => {},
        else => return cannot_clear(context, narration, failure),
    };
    return count;
}

/// Deletes the lists in the folder `path`, one of a character that is gone since among them,
/// and nothing else that somebody put there.
fn clear(context: *const Context, root: std.Io.Dir, path: []const u8) Error!void {
    const io = context.io;
    var folder = root.openDir(io, path, .{ .iterate = true }) catch |failure| switch (failure) {
        error.FileNotFound => return,
        else => return cannot_clear(context, path, failure),
    };
    defer folder.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    var iterator = folder.iterate();
    // A folder has an end.
    while (iterator.next(io) catch |failure| return cannot_clear(context, path, failure)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, sheet_extension)) continue;
        try names.append(context.arena, try context.arena.dupe(u8, entry.name));
    }
    for (names.items) |name| {
        folder.deleteFile(io, name) catch |failure| return cannot_clear(context, path, failure);
    }
}

fn cannot_clear(context: *const Context, path: []const u8, failure: anyerror) error{Reported} {
    assert(path.len > 0);
    return story_texts.report(context, "can't write '{s}' anew: {t}", .{ path, failure });
}

fn report(context: *const Context, lines: *const Voice, code: []const u8, files: u32) Error!void {
    var takes: u32 = 0;
    for (lines.rows) |*row| takes += @intFromBool(row.kind == .take);
    const without = lines.rows.len - takes;
    context.out.print("wrote l10n/voice/{s}: {d} file{s}, {d} take{s}", .{
        code,
        files,
        if (files == 1) "" else "s",
        takes,
        if (takes == 1) "" else "s",
    }) catch {};
    if (without > 0) context.out.print(", {d} line{s} to look at, without a take's name", .{
        without, if (without == 1) "" else "s",
    }) catch {};
    context.out.writeAll("\n") catch {};
}
