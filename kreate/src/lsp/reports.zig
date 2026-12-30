//! What the editor is told of a story's files (spec §11.5.5): the diagnostics of an import or a
//! link as errors, and the information list. Each file has one list, which stands in the editor
//! until the next for that file, so the server knows which files have one that isn't empty.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const lsp = @import("lsp");
const open_story = @import("open_story.zig");
const ranges = @import("ranges.zig");

const story_diagnostics = compiler.story_diagnostics;
const story_notes = compiler.story_notes;
const types = lsp.types;
const Allocator = std.mem.Allocator;
const Entry = compiler.story_files.Entry;
const Link = open_story.Link;
const Linked = compiler.story_linked.Linked;
const Place = core.source_place.Place;
const Sink = story_diagnostics.Sink;

const source_name = "kreate";

/// A diagnostic of one of a story's files, by the file's index in the entries.
pub const Filed = struct { file: u32, diagnostic: types.Diagnostic, source: Source };

/// What a diagnostic was made from.
pub const Source = union(enum) {
    /// The sink's, which stands as long as it does.
    item: *const story_diagnostics.Diagnostic,
    note: story_notes.Note,
    other,
};

/// The diagnostics of a story, made in `arena`.
pub const Reports = struct {
    arena: Allocator,
    encoding: lsp.offsets.Encoding,
    /// The files the places are in.
    entries: []const Entry,
    /// Each file's URI, beside its entry.
    uris: []const []const u8,
    filed: std.ArrayList(Filed) = .empty,

    /// The list of the file at `index`, in the order it was found.
    pub fn list_of(reports: *const Reports, index: u32) Allocator.Error![]const types.Diagnostic {
        assert(index < reports.entries.len);
        var list: std.ArrayList(types.Diagnostic) = .empty;
        for (reports.filed.items) |filed| {
            if (filed.file == index) try list.append(reports.arena, filed.diagnostic);
        }
        return list.items;
    }

    /// Adds what a sink has, but for `path` alone if it is given.
    pub fn add_sink(reports: *Reports, sink: *const Sink, path: ?[]const u8) Allocator.Error!void {
        for (sink.list()) |*item| {
            if (path) |only| if (!std.mem.eql(u8, item.path, only)) continue;
            const message = if (item.nearly) |edit|
                try std.fmt.allocPrint(reports.arena, "{s}; did you mean '{s}'?", .{
                    item.message, edit.text,
                })
            else
                item.message;
            const code = @tagName(item.code);
            try reports.add_error(item.path, item.place, code, message, .{ .item = item });
        }
        if (sink.dropped == 0) return;
        const noun = if (sink.dropped == 1) "error" else "errors";
        const message = try std.fmt.allocPrint(reports.arena, "and {d} more {s}", .{
            sink.dropped, noun,
        });
        const last = if (sink.count > 0) sink.list()[sink.count - 1].path else "";
        try reports.add_error(path orelse last, null, "more", message, .other);
    }

    fn add_error(
        reports: *Reports,
        path: []const u8,
        place: ?Place,
        code: []const u8,
        message: []const u8,
        source: Source,
    ) Allocator.Error!void {
        const arena = reports.arena;
        // What is said of a folder or of the whole story stands in the story's own script.
        const index = reports.index_of(path);
        const is_of_file = index != null;
        const is_of_story = path.len == 0 or std.mem.eql(u8, path, story_diagnostics.story_path);
        const text = if (is_of_file or is_of_story)
            try arena.dupe(u8, message)
        else
            try std.fmt.allocPrint(arena, "{s}: {s}", .{ path, message });
        try reports.add(index orelse reports.main_index(), if (is_of_file) place else null, .{
            .range = undefined,
            .severity = .Error,
            .code = .{ .string = code },
            .source = source_name,
            .message = .{ .string = text },
            .relatedInformation = try reports.related_to(message),
        }, source);
    }

    /// Adds the information list of a story that linked.
    pub fn add_notes(reports: *Reports, linked: *const Linked) Allocator.Error!void {
        const arena = reports.arena;
        const marks = try arena.alloc(u8, linked.tree.declarations.len);
        const buffer = try arena.alloc(story_notes.Note, story_notes.notes_count_max(linked));
        for (story_notes.collect(linked, marks, buffer)) |note| {
            var writer: std.Io.Writer.Allocating = .init(arena);
            story_notes.write_note(linked, note, &writer.writer) catch return error.OutOfMemory;
            const place: Place = .{ .line = note.place.line, .column = note.place.column };
            const index = reports.index_of(linked.files[note.place.file].path) orelse unreachable;
            try reports.add(index, place, .{
                .range = undefined,
                .severity = .Information,
                .code = .{ .string = @tagName(note.kind) },
                .source = source_name,
                .message = .{ .string = writer.written() },
            }, .{ .note = note });
        }
    }

    fn add(
        reports: *Reports,
        index: u32,
        place: ?Place,
        diagnostic: types.Diagnostic,
        source: Source,
    ) Allocator.Error!void {
        const file = reports.entries[index];
        var copy = diagnostic;
        copy.range = reports.range_at(file, place orelse .{ .line = 1, .column = 1 });
        // Of the file as a whole: a mark under its first word would say more than is meant.
        if (place == null) copy.range.end = copy.range.start;
        try reports.filed.append(reports.arena, .{
            .file = index,
            .diagnostic = copy,
            .source = source,
        });
    }

    pub fn range_at(reports: *const Reports, file: Entry, place: Place) types.Range {
        const span = ranges.span_at(file.bytes, ranges.offset_of(file.bytes, place));
        return ranges.range_of(file.bytes, span, reports.encoding);
    }

    pub fn index_of(reports: *const Reports, path: []const u8) ?u32 {
        for (reports.entries, 0..) |entry, index| {
            if (std.mem.eql(u8, entry.path, path)) return @intCast(index);
        }
        return null;
    }

    /// The story's script in its folder, or else its first script or file.
    fn main_index(reports: *const Reports) u32 {
        assert(reports.entries.len > 0);
        for ([_][]const u8{ "story.krt", "story.kreate" }) |name| {
            if (reports.index_of(name)) |index| return index;
        }
        for (reports.entries, 0..) |entry, index| {
            if (compiler.story_files.kind_of(entry.path) == .script) return @intCast(index);
        }
        return 0;
    }

    /// The other place a message names, as `PATH:LINE:COLUMN` or `PATH:LINE` with a path of
    /// the story's: what was declared first, say.
    fn related_to(
        reports: *const Reports,
        message: []const u8,
    ) Allocator.Error!?[]const types.Diagnostic.RelatedInformation {
        for (reports.entries, reports.uris) |entry, uri| {
            const place = place_in(message, entry.path) orelse continue;
            const related = try reports.arena.alloc(types.Diagnostic.RelatedInformation, 1);
            related[0] = .{
                .location = .{ .uri = uri, .range = reports.range_at(entry, place) },
                .message = "it is here",
            };
            return related;
        }
        return null;
    }
};

/// The place in `path` that `message` names after a space or a parenthesis, or null.
fn place_in(message: []const u8, path: []const u8) ?Place {
    assert(path.len > 0);
    const at = std.mem.indexOf(u8, message, path) orelse return null;
    if (at > 0 and std.mem.indexOfScalar(u8, " (", message[at - 1]) == null) return null;
    var rest = message[at + path.len ..];
    const line = take_number(&rest) orelse return null;
    return .{ .line = line, .column = take_number(&rest) orelse 1 };
}

/// Takes `:NUMBER` from the start of `rest`.
fn take_number(rest: *[]const u8) ?u32 {
    if (rest.len == 0 or rest.*[0] != ':') return null;
    var end: u32 = 1;
    while (end < rest.len and std.ascii.isDigit(rest.*[end])) end += 1;
    const number = std.fmt.parseUnsigned(u32, rest.*[1..end], 10) catch return null;
    if (number == 0) return null;
    rest.* = rest.*[end..];
    return number;
}

test "a message names another place by its file" {
    const cases = [_]struct { []const u8, ?Place }{
        .{ "'x' shadows a variable, at a/b.krt:3:5", .{ .line = 3, .column = 5 } },
        .{ "which reads 'day' (a/b.krt:42)", .{ .line = 42, .column = 1 } },
        .{ "'pip' is a variable, and a/b.krt:2:5 names it", .{ .line = 2, .column = 5 } },
        .{ "it is at ca/b.krt:2:5", null },
        .{ "a file 'a/b.krt'", null },
        .{ "a/b.krt:x", null },
        .{ "a/b.krt:0", null },
        .{ "", null },
    };
    for (cases) |case| {
        const message, const expected = case;
        try std.testing.expectEqual(expected, place_in(message, "a/b.krt"));
    }
}
