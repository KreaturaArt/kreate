//! The language packs of `kreate build` (spec §10.5, §11.4.1): one for each language the story
//! is translated to, `NAME.de.kreate` beside `NAME.kreate`. What a catalog has that breaks a
//! rule is told at its line, and the pack does without it. `--strict` refuses it, and each
//! translation that needs another look (§10.3.2). A data file of the language's own that breaks
//! a rule gives no pack (§10.1.7).

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");
const core = @import("core");
const limits = core.limits;
const Context = @import("context.zig").Context;
const story = @import("story.zig");
const story_texts = @import("story_texts.zig");

const Remark = kreate.PackRemark;

pub const Pack = struct {
    /// `de`.
    code: []const u8,
    bytes: []const u8,
};

/// The packs of the story at `path` that `linking` linked. Why there are none is written.
pub fn make(
    context: *const Context,
    path: []const u8,
    linking: *const kreate.Linking,
    strict: bool,
) story_texts.Error![]const Pack {
    const languages = linking.linked.?.languages;
    if (languages.len < 2) return &.{};
    const arena = context.arena;
    const files = try read_translations(context, path, languages[1..]);
    const packs = try arena.create(kreate.Packs);
    const made = try arena.alloc(Pack, languages.len - 1);
    make_all(context, packs, files, linking, made) catch |failure| {
        _ = write_remarks(context, packs.remarks.items, strict);
        return switch (failure) {
            error.OutOfMemory => error.OutOfMemory,
            error.CatalogInvalid => error.Reported,
            error.TooManyUnits => story_texts.report(
                context,
                compiler.translation_units.too_many_message,
                .{},
            ),
            // They are the story's.
            error.LanguageUnknown => unreachable,
        };
    };
    const refused = write_remarks(context, packs.remarks.items, strict);
    if (strict and refused > 0) return error.Reported;
    assert(made.len > 0);
    return made;
}

fn make_all(
    context: *const Context,
    packs: *kreate.Packs,
    files: []const kreate.File,
    linking: *const kreate.Linking,
    made: []Pack,
) kreate.PackError!void {
    const languages = linking.linked.?.languages;
    assert(made.len + 1 == languages.len);
    try packs.init(context.gpa, context.arena, files, linking);
    for (made, languages[1..]) |*pack, *code| {
        pack.* = .{ .code = code.text(), .bytes = try packs.pack_bytes(code.text()) };
    }
}

/// The catalogs and the data files of the languages `codes` that the story at `path` has.
pub fn read_translations(
    context: *const Context,
    path: []const u8,
    codes: []const core.languages.Code,
) story_texts.Error![]const kreate.File {
    const arena = context.arena;
    const opened = compiler.story_walk.Source.open(context.io, context.cwd, path) catch |failure| {
        story.report_walk(context, path, failure);
        return error.Reported;
    };
    defer opened.folder.close(context.io);
    var files: std.ArrayList(kreate.File) = .empty;
    for (codes) |*code| {
        const file = try std.fmt.allocPrint(arena, "l10n/{s}.po", .{code.text()});
        const bytes_max = limits.catalog_file_bytes_max;
        const bytes = try story_texts.read_file(context, opened.folder, file, bytes_max) orelse
            continue;
        try files.append(arena, .{ .path = file, .bytes = bytes });
    }
    assert(files.items.len <= codes.len);
    try read_overlays(context, path, &opened, codes, &files);
    return files.items;
}

fn read_overlays(
    context: *const Context,
    path: []const u8,
    opened: *const compiler.story_walk.Source,
    codes: []const core.languages.Code,
    files: *std.ArrayList(kreate.File),
) story_texts.Error!void {
    assert(codes.len > 0);
    const listed = opened.list_translations(context.io, context.arena) catch |failure| {
        story.report_walk(context, path, failure);
        return error.Reported;
    };
    for (listed) |*file| {
        const is_own = for (codes) |*code| {
            if (compiler.story_files.overlaid_by(file.path, code.text()) != null) break true;
        } else false;
        if (!is_own) continue;
        const bytes_max = limits.file_bytes_max;
        const bytes = try story_texts.read_file(context, opened.folder, file.path, bytes_max);
        // One that went since it was listed.
        try files.append(context.arena, .{ .path = file.path, .bytes = bytes orelse continue });
    }
}

/// Writes what is wrong with the catalogs, and what a strict build refuses in them; gives how
/// many they are.
pub fn write_remarks(context: *const Context, remarks: []const Remark, strict: bool) u32 {
    var written: u32 = 0;
    for (remarks) |*remark| {
        if (remark.kind == .outdated and !strict) continue;
        written += 1;
        if (remark.kind != .outdated) {
            remark.write(context.err) catch {};
            continue;
        }
        context.err.print("{s}:{d}: a strict build refuses {s}: {s}\n", .{
            remark.path, remark.line, remark.context, remark.message,
        }) catch {};
    }
    assert(written <= remarks.len);
    return written;
}
