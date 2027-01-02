//! What the clerk does for each errand (counter.zig): it asks the language server, and makes of
//! the answer rows to show, or files with the text they are to have. The files are written by
//! fizzy's thread, which knows how an open one is changed.

const std = @import("std");
const assert = std.debug.assert;
const lsp_server = @import("lsp_server");
const boundary = @import("../boundary.zig");
const board = @import("board.zig");
const builder = @import("builder.zig");
const clerk_module = @import("clerk.zig");
const files_module = @import("files.zig");
const Job = @import("counter.zig").Job;
const Sheet = @import("tray.zig").Sheet;
const wire = @import("wire.zig");

const Bytes = boundary.Bytes;
const Clerk = clerk_module.Clerk;
const FileText = boundary.FileText;
const Found = boundary.Found;
const Row = boundary.Row;
const Rows = Sheet(Row);
const Snippets = Sheet(boundary.Snippet);
const Texts = Sheet(FileText);
const Timestamp = std.Io.Timestamp;
const path_bytes_max = lsp_server.limits.uri_bytes_max;

/// The rows of one errand: nobody reads more.
const rows_max: u32 = 4096;
/// The lines of text a search finds.
const lines_max: u32 = 256;
/// Letters in a line are searched for from this many on.
const words_len_min = 2;
/// How much of a line a row shows.
const line_bytes_max = 256;
/// How deep a list of declarations goes, as the parser does.
const depth_max = 40;

/// Why an errand found nothing, in words, or `NoRoom` for more than its memory holds.
const Failure = error{ Refused, NoRoom, OutOfMemory };

pub fn run(clerk: *Clerk, errand: boundary.Errand, job: *const Job, now: Timestamp) void {
    const memory = clerk.counter.start(errand);
    clerk.said = "";
    const found = if (clerk.is_serving) switch (errand) {
        .outline => outline(clerk, job, memory, now),
        .references => references(clerk, job, memory, now),
        .search => search(clerk, job, memory, now),
        .rename => rename(clerk, job, memory, now),
        .fix => fix(clerk, job, memory, now),
        .snippets => snippets(clerk, job, memory),
        .build => build(clerk, job, memory),
    } else refuse(clerk, "no story is open");
    clerk.counter.finish(errand, found catch |failure| .{
        .message = .of(switch (failure) {
            error.Refused => clerk.said,
            error.NoRoom, error.OutOfMemory => "it is more than the plugin has memory for",
        }),
    });
}

fn refuse(clerk: *Clerk, comptime reason: []const u8) error{Refused} {
    clerk.said = reason;
    return error.Refused;
}

/// The place that an errand is about, as the server knows it.
const Spot = struct { uri: []const u8, text: []const u8, position: wire.Position };

fn spot_of(clerk: *Clerk, job: *const Job) Failure!Spot {
    const uri = clerk.uri_of(job.path) orelse return refuse(clerk, "the file has no name");
    const server = &clerk.server;
    const slot = server.documents.find(uri) orelse
        return refuse(clerk, "the file isn't one of a story's");
    const text = server.documents.text_of(slot) orelse
        return refuse(clerk, "the file is too long");
    if (boundary.hash_of(text) != job.hash) return refuse(clerk, "the text has changed since");
    const offset = clerk_module.name_meant(text, job.offset);
    return .{ .uri = uri, .text = text, .position = wire.position_of(text, offset) };
}

/// The answer to the last request as a `Type`, or what the server said instead.
fn answer_of(comptime Type: type, clerk: *Clerk) Failure!Type {
    const result = clerk.result orelse {
        // It knows no names before the story links for the first time.
        if (clerk.said.len == 0) clerk.said =
            "there is no name here, or the story has errors: see Problems";
        return error.Refused;
    };
    return wire.read(Type, clerk.arena.allocator(), result) orelse
        refuse(clerk, "there is nothing here that has a name");
}

fn found_rows(rows: *const Rows) Found {
    return .{ .rows = .{ .first = rows.list().ptr, .len = rows.count } };
}

fn outline(clerk: *Clerk, job: *const Job, memory: []align(8) u8, now: Timestamp) Failure!Found {
    const spot = try spot_of(clerk, job);
    clerk.send(wire.write_outline, .{ clerk.next_id(), spot.uri }, now);
    // A schema has none.
    const result = clerk.result orelse return .empty;
    const arena = clerk.arena.allocator();
    const top = wire.read([]const wire.Symbol, arena, result) orelse return .empty;
    var rows: Rows = .init(memory);
    var levels: [depth_max][]const wire.Symbol = undefined;
    levels[0] = top;
    var depth: u32 = 1;
    // Each turn adds a row or leaves a level.
    while (depth > 0) {
        const level = &levels[depth - 1];
        if (level.len == 0) {
            depth -= 1;
            continue;
        }
        if (rows.count == rows_max) break;
        const symbol = &level.*[0];
        level.* = level.*[1..];
        try rows.add(.{
            .path = try rows.copy_path(job.path),
            .line = symbol.selectionRange.start.line,
            .column = symbol.selectionRange.start.character,
            .text = try rows.copy(symbol.name),
            .kind = wire.row_kind_of(symbol.kind),
            .depth = @intCast(depth - 1),
        });
        const children = symbol.children orelse continue;
        if (depth == levels.len) continue;
        levels[depth] = children;
        depth += 1;
    }
    return found_rows(&rows);
}

fn references(
    clerk: *Clerk,
    job: *const Job,
    memory: []align(8) u8,
    now: Timestamp,
) Failure!Found {
    const spot = try spot_of(clerk, job);
    clerk.send(wire.write_references, .{ clerk.next_id(), spot.uri, spot.position }, now);
    const locations = try answer_of([]const wire.Location, clerk);
    var rows: Rows = .init(memory);
    var buffer: [path_bytes_max]u8 = undefined;
    var last: struct { uri: []const u8, text: []const u8 } = .{ .uri = "", .text = "" };
    for (locations[0..@min(locations.len, rows_max)]) |*location| {
        // They come file by file.
        if (!std.mem.eql(u8, last.uri, location.uri)) {
            const text = files_module.text_of(&clerk.server, location.uri) orelse "";
            last = .{ .uri = location.uri, .text = text };
        }
        const path = wire.path_of(location.uri, &buffer) orelse continue;
        const start = location.range.start;
        try rows.add(.{
            .path = try rows.copy_path(path),
            .line = start.line,
            .column = start.character,
            .text = try rows.copy(shown_line(files_module.line_of(last.text, start.line))),
            .kind = .text,
        });
    }
    if (rows.count == 0) return refuse(clerk, "nothing names it");
    return found_rows(&rows);
}

/// What a row shows of a line.
fn shown_line(line: []const u8) []const u8 {
    const trimmed = std.mem.trim(u8, line, " \t\r");
    if (trimmed.len <= line_bytes_max) return trimmed;
    var len: usize = line_bytes_max;
    // Not within a letter.
    while (len > 0 and trimmed[len] & 0xc0 == 0x80) len -= 1;
    return trimmed[0..len];
}

/// The files whose path has the words, the declarations, the files whose path has their letters
/// in this order, and then the lines with the words.
fn search(clerk: *Clerk, job: *const Job, memory: []align(8) u8, now: Timestamp) Failure!Found {
    var rows: Rows = .init(memory);
    var buffer: [path_bytes_max]u8 = undefined;
    try search_files(clerk, job.words, .words, &rows);
    clerk.send(wire.write_search, .{ clerk.next_id(), job.words }, now);
    const declared = try answer_of([]const wire.Declared, clerk);
    for (declared) |*one| {
        const path = wire.path_of(one.location.uri, &buffer) orelse continue;
        try rows.add(.{
            .path = try rows.copy_path(path),
            .line = one.location.range.start.line,
            .column = one.location.range.start.character,
            .text = try rows.copy(one.name),
            .kind = wire.row_kind_of(one.kind),
        });
    }
    try search_files(clerk, job.words, .letters, &rows);
    if (job.words.len >= words_len_min) try search_lines(clerk, job.words, &rows);
    return found_rows(&rows);
}

fn search_files(
    clerk: *Clerk,
    words: []const u8,
    fit: enum { words, letters },
    rows: *Rows,
) error{NoRoom}!void {
    var buffer: [path_bytes_max]u8 = undefined;
    var files: files_module.Files = .{ .server = &clerk.server };
    while (files.next()) |file| {
        if (rows.count == rows_max) return;
        const has_words = std.ascii.findIgnoreCase(file.path, words) != null;
        if (has_words != (fit == .words)) continue;
        if (!has_words and !lsp_server.matches(file.path, words)) continue;
        const path = board.join(&buffer, file.root, file.path) orelse continue;
        const shown = try rows.copy(file.path);
        try rows.add(.{ .path = try rows.copy_path(path), .text = shown, .kind = .file });
    }
}

fn search_lines(clerk: *Clerk, words: []const u8, rows: *Rows) error{NoRoom}!void {
    var buffer: [path_bytes_max]u8 = undefined;
    var files: files_module.Files = .{ .server = &clerk.server };
    var count: u32 = 0;
    while (files.next()) |file| {
        const path = board.join(&buffer, file.root, file.path) orelse continue;
        var lines = std.mem.splitScalar(u8, file.text, '\n');
        var number: u32 = 0;
        while (lines.next()) |line| : (number += 1) {
            const column = std.ascii.findIgnoreCase(line, words) orelse continue;
            if (count == lines_max) return;
            count += 1;
            try rows.add(.{
                .path = try rows.copy_path(path),
                .line = number,
                .column = @intCast(column),
                .text = try rows.copy(shown_line(line)),
                .kind = .text,
            });
        }
    }
}

fn rename(clerk: *Clerk, job: *const Job, memory: []align(8) u8, now: Timestamp) Failure!Found {
    const spot = try spot_of(clerk, job);
    const id = clerk.next_id();
    clerk.send(wire.write_rename, .{ id, spot.uri, spot.position, job.words }, now);
    const edit = try answer_of(wire.WorkspaceEdit, clerk);
    return change(clerk, &edit, memory);
}

/// The fix of the title `job.words` of the problem at the very place.
fn fix(clerk: *Clerk, job: *const Job, memory: []align(8) u8, now: Timestamp) Failure!Found {
    const spot = try spot_of(clerk, job);
    const position = wire.position_of(spot.text, job.offset);
    const range: wire.Range = .{ .start = position, .end = position };
    clerk.send(wire.write_fixes, .{ clerk.next_id(), spot.uri, range }, now);
    const actions = try answer_of([]const wire.Action, clerk);
    for (actions) |*action| {
        if (!std.mem.eql(u8, action.title, job.words)) continue;
        const edit = action.edit orelse continue;
        return change(clerk, &edit, memory);
    }
    return refuse(clerk, "the problem has gone since");
}

/// The server's number for the open file that an errand is about.
fn slot_of(clerk: *Clerk, job: *const Job) Failure!u32 {
    const uri = clerk.uri_of(job.path) orelse return refuse(clerk, "the file has no name");
    return clerk.server.documents.find(uri) orelse
        refuse(clerk, "the file isn't one of a story's");
}

/// Writes the story's bundle.
fn build(clerk: *Clerk, job: *const Job, memory: []align(8) u8) Failure!Found {
    const slot = try slot_of(clerk, job);
    const story = clerk.server.stories.find(&clerk.server.documents, slot) orelse
        return refuse(clerk, "the file isn't one of a story's");
    var rows: Rows = .init(memory);
    return builder.build(clerk.io, &clerk.server, story, job.words.len > 0, &rows);
}

/// What the story lists for its writers, as it last linked.
fn snippets(clerk: *Clerk, job: *const Job, memory: []align(8) u8) Failure!Found {
    const slot = try slot_of(clerk, job);
    const arena = clerk.arena.allocator();
    const listed = try lsp_server.snippets_of_open_file(&clerk.server, slot, arena);
    var sheet: Snippets = .init(memory);
    for (listed) |*snippet| {
        try sheet.add(.{
            .title = try sheet.copy(snippet.title),
            .group = try sheet.copy(snippet.group orelse ""),
            .text = try sheet.copy(snippet.text),
        });
    }
    return .{ .snippets = .{ .first = sheet.list().ptr, .len = sheet.count } };
}

/// The files that `edit` changes, with their new texts.
fn change(clerk: *Clerk, edit: *const wire.WorkspaceEdit, memory: []align(8) u8) Failure!Found {
    var texts: Texts = .init(memory);
    var buffer: [path_bytes_max]u8 = undefined;
    const files = &edit.changes.map;
    for (files.keys(), files.values()) |uri, edits| {
        const path = wire.path_of(uri, &buffer) orelse continue;
        const text = files_module.text_of(&clerk.server, uri) orelse
            return refuse(clerk, "a file that it changes has gone");
        const sorted = try clerk.arena.allocator().dupe(wire.TextEdit, edits);
        std.mem.sort(wire.TextEdit, sorted, {}, starts_before);
        const changed = try apply(&texts, text, sorted) orelse
            return refuse(clerk, "a file that it changes is another one by now");
        try texts.add(.{
            .path = try texts.copy(path),
            .text = .of(changed),
            .hash = boundary.hash_of(text),
        });
    }
    // The server says beside a rename what else is to be done.
    return .{
        .files = .{ .first = texts.list().ptr, .len = texts.count },
        .message = try texts.copy(clerk.said),
    };
}

fn starts_before(_: void, a: wire.TextEdit, b: wire.TextEdit) bool {
    if (a.range.start.line != b.range.start.line) return a.range.start.line < b.range.start.line;
    return a.range.start.character < b.range.start.character;
}

/// `text` with `edits`, which are in their order, on `sheet`. Null if they don't fit the text.
fn apply(sheet: *Texts, text: []const u8, edits: []const wire.TextEdit) Failure!?[]const u8 {
    var len: usize = text.len;
    var end: u32 = 0;
    for (edits) |*edit| {
        const from = wire.offset_of(text, edit.range.start) orelse return null;
        const to = wire.offset_of(text, edit.range.end) orelse return null;
        if (from < end or to < from) return null;
        end = to;
        len = len - (to - from) + edit.newText.len;
    }
    const changed = try sheet.reserve(len);
    var writer: std.Io.Writer = .fixed(changed);
    end = 0;
    for (edits) |*edit| {
        const from = wire.offset_of(text, edit.range.start).?;
        writer.writeAll(text[end..from]) catch unreachable;
        writer.writeAll(edit.newText) catch unreachable;
        end = wire.offset_of(text, edit.range.end).?;
    }
    writer.writeAll(text[end..]) catch unreachable;
    assert(writer.end == len);
    return changed;
}

test "edits are made in one go, in whatever order they come" {
    const text = "one\ntwo two\n";
    const place = struct {
        fn at(line: u32, start: u32, end: u32) wire.Range {
            return .{
                .start = .{ .line = line, .character = start },
                .end = .{ .line = line, .character = end },
            };
        }
    }.at;
    var edits = [_]wire.TextEdit{
        .{ .range = place(1, 4, 7), .newText = "three" },
        .{ .range = place(0, 0, 0), .newText = "zero " },
        .{ .range = place(1, 0, 3), .newText = "" },
    };
    std.mem.sort(wire.TextEdit, &edits, {}, starts_before);
    var memory: [256]u8 align(8) = undefined;
    var sheet: Texts = .init(&memory);
    try std.testing.expectEqualStrings("zero one\n three\n", (try apply(&sheet, text, &edits)).?);
    try std.testing.expectEqualStrings(text, (try apply(&sheet, text, &.{})).?);
    const outside = [_]wire.TextEdit{.{ .range = place(0, 0, 4), .newText = "" }};
    try std.testing.expectEqual(null, try apply(&sheet, text, &outside));
}
