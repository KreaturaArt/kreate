//! Rename (spec §11.5.8): every place that names a thing gets the new name, in one edit over the
//! story's files, open or not. Before the editor has it, the story is linked with it beside the
//! link that stands: a rename that breaks the story, or makes any name mean something else, is
//! refused with what it would do.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const lsp = @import("lsp");
const definitions = @import("definitions.zig");
const names = @import("names.zig");
const ranges = @import("ranges.zig");
const references = @import("references.zig");
const rename_news = @import("rename_news.zig");
const Server = @import("server.zig").Server;

const types = lsp.types;
const tokenizer = compiler.tokenizer;
const Entry = compiler.story_files.Entry;
const Error = references.Error;
const Reference = references.Reference;
const Span = ranges.Span;
const Story = names.Story;
const Target = references.Target;

/// A position of the open file in `slot`, whose story is the open one at `story` and has no
/// change that waits for its link.
pub const Place = struct { story: u32, slot: u32, position: types.Position };

/// What the rename of the name at a place would change.
pub const Prepared = union(enum) {
    /// Why it isn't renamed.
    refusal: []const u8,
    /// The name alone, without the `.` before it or its quotes.
    name: struct { range: types.Range, spelling: []const u8, story: Story, target: Target },
};

pub const Renamed = union(enum) {
    refusal: []const u8,
    edit: struct {
        changes: types.WorkspaceEdit,
        /// What else is to do after it, if anything is.
        news: ?[]const u8,
    },
};

/// The name at `place`, if it can have another.
pub fn prepare(server: *Server, place: Place) Error!Prepared {
    const open_story = &server.stories.stories[place.story];
    assert(open_story.changed_at == null);
    const last = open_story.last orelse return .{ .refusal = "the story isn't linked" };
    if (!last.worked()) {
        return .{ .refusal = "the story doesn't link, so what a name means isn't known" };
    }
    assert(open_story.linked == last);
    const nothing: Prepared = .{ .refusal = "nothing here has a name to change" };
    const story, const name = definitions.name_at(
        server,
        place.story,
        place.slot,
        place.position,
    ) orelse return nothing;
    const target = references.target_of(&story, name.meaning) orelse return nothing;
    const spelling = references.spelling_of(&story, target);
    const arena = server.request.allocator();
    switch (target) {
        .folder => return .{ .refusal = try std.fmt.allocPrint(
            arena,
            "'{s}' is a folder: rename it on the disk",
            .{spelling},
        ) },
        .data_file => return .{ .refusal = try std.fmt.allocPrint(
            arena,
            "'{s}' is a file: rename it on the disk",
            .{spelling},
        ) },
        .declaration, .entry, .member, .data_type => {},
    }
    const text = server.documents.text_of(place.slot).?;
    const written = text[name.span.start..name.span.end];
    // A path that is written with escapes is found only as a whole.
    const at = std.mem.lastIndexOf(u8, written, spelling) orelse return nothing;
    const start: u32 = @intCast(name.span.start + at);
    const span: Span = .{ .start = start, .end = @intCast(start + spelling.len) };
    return .{ .name = .{
        .range = ranges.range_of(text, span, server.encoding),
        .spelling = spelling,
        .story = story,
        .target = target,
    } };
}

/// Gives the thing that is named at `place` the name `new_name`.
pub fn rename(server: *Server, place: Place, new_name: []const u8) Error!Renamed {
    const found = switch (try prepare(server, place)) {
        .refusal => |refusal| return .{ .refusal = refusal },
        .name => |name| name,
    };
    const arena = server.request.allocator();
    if (tokenizer.keyword_tag(new_name) != null) {
        return .{ .refusal = try std.fmt.allocPrint(arena, "'{s}' is a keyword", .{new_name}) };
    }
    if (!is_identifier(new_name)) return .{
        .refusal = "a name is letters, digits and '_', and starts with no digit",
    };
    const story = &found.story;
    const list = try references.list(story, &server.request, found.target);
    const is_same = std.mem.eql(u8, found.spelling, new_name);
    if (!is_same) {
        if (try refusal_of(server, place.story, story, list, new_name)) |refusal| {
            return .{ .refusal = refusal };
        }
    }
    const news = if (is_same) null else try rename_news.of(arena, story, found.target);
    return .{ .edit = .{
        .changes = try edit_of(server, place.story, story, list, new_name),
        .news = news,
    } };
}

fn is_identifier(name: []const u8) bool {
    if (name.len == 0) return false;
    if (std.ascii.isDigit(name[0])) return false;
    for (name) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '_') return false;
    return true;
}

/// Why the story can't have `new_name` at each place of `list`, if it can't: it doesn't link
/// then, or the places that name the thing are others. As no name may hide another (spec
/// §3.2.1), the first is what a taken name does; the second is checked all the same.
pub fn refusal_of(
    server: *Server,
    index: u32,
    story: *const Story,
    list: []const Reference,
    new_name: []const u8,
) Error!?[]const u8 {
    assert(list.len > 0);
    const arena = server.request.allocator();
    const stories = &server.stories;
    const entries = try arena.dupe(Entry, stories.stories[index].linked.?.entries);
    for (entries) |*entry| {
        const file = compiler.story_data.find_file(story.files(), entry.path) orelse continue;
        entry.bytes = try renamed_text(arena, entry.bytes, file, list, new_name);
    }
    server.links_count += 1;
    const number = server.links_count;
    const open_story = &stories.stories[index];
    const link = open_story.try_link(&stories.scratch, entries, number) catch |failure| {
        switch (failure) {
            error.StoryTooBig => return "there is no memory to try the story with the new name",
        }
    };
    if (!link.worked()) {
        const first = link.imported.sink.list()[0];
        const format = "with the name '{s}' the story doesn't link: {s}:{d}:{d}: {s}";
        const place = first.place orelse compiler.story_diagnostics.Place{ .line = 1, .column = 1 };
        return try std.fmt.allocPrint(arena, format, .{
            new_name, first.path, place.line, place.column, first.message,
        });
    }
    const renamed: Story = .of(link, arena, &server.sink);
    const other = try first_other(server, &renamed, list, new_name) orelse return null;
    const file = renamed.files()[other.file];
    const position = ranges.position_of(file.bytes, other.span.start, .@"utf-8");
    return try std.fmt.allocPrint(arena, "with the name '{s}', {s}:{d}:{d} means something else", .{
        new_name, file.path, position.line + 1, position.character + 1,
    });
}

/// The text of the file `file` with `new_name` at each place of `list` there.
fn renamed_text(
    arena: std.mem.Allocator,
    text: []const u8,
    file: u32,
    list: []const Reference,
    new_name: []const u8,
) error{OutOfMemory}![]const u8 {
    var writer: std.Io.Writer.Allocating = .init(arena);
    var end: u32 = 0;
    for (list) |reference| {
        if (reference.file != file) continue;
        assert(end <= reference.span.start and reference.span.end <= text.len);
        writer.writer.writeAll(text[end..reference.span.start]) catch return error.OutOfMemory;
        writer.writer.writeAll(new_name) catch return error.OutOfMemory;
        end = reference.span.end;
    }
    if (end == 0) return text;
    writer.writer.writeAll(text[end..]) catch return error.OutOfMemory;
    return writer.written();
}

/// The first place, in the story `renamed` as it was linked with the new name, that names the
/// thing and didn't, or that did and doesn't.
fn first_other(
    server: *Server,
    renamed: *const Story,
    list: []const Reference,
    new_name: []const u8,
) Error!?Reference {
    const expected = try server.request.allocator().alloc(Reference, list.len);
    var moved_bytes: i64 = 0;
    for (expected, list, 0..) |*place, before, position| {
        // Each place moves by what the ones before it in its file grew.
        if (position == 0 or list[position - 1].file != before.file) moved_bytes = 0;
        const start: u32 = @intCast(before.span.start + moved_bytes);
        const end: u32 = @intCast(start + new_name.len);
        place.* = .{ .file = before.file, .span = .{ .start = start, .end = end } };
        const old_bytes: i64 = before.span.end - before.span.start;
        moved_bytes += @as(i64, @intCast(new_name.len)) - old_bytes;
    }
    const first = expected[0];
    const name = names.name_at(renamed, first.file, first.span.start) orelse return first;
    const target = references.target_of(renamed, name.meaning) orelse return first;
    const found = try references.list(renamed, &server.request, target);
    for (0..@max(expected.len, found.len)) |position| {
        if (position >= found.len) return expected[position];
        if (position >= expected.len) return found[position];
        if (std.meta.eql(expected[position], found[position])) continue;
        const is_new = found[position].file == expected[position].file and
            found[position].span.start < expected[position].span.start;
        const is_before = found[position].file < expected[position].file;
        return if (is_new or is_before) found[position] else expected[position];
    }
    return null;
}

/// The edit that puts `new_name` at each place of `list`.
fn edit_of(
    server: *Server,
    index: u32,
    story: *const Story,
    list: []const Reference,
    new_name: []const u8,
) Error!types.WorkspaceEdit {
    const arena = server.request.allocator();
    var changes: std.json.ArrayHashMap([]const types.TextEdit) = .{};
    var start: u32 = 0;
    // Each turn takes the places of one file.
    for (0..list.len) |_| {
        const file = try definitions.file_of(server, index, story, list[start].file);
        var end = start;
        while (end < list.len and list[end].file == file.index) end += 1;
        const edits = try arena.alloc(types.TextEdit, end - start);
        for (edits, list[start..end]) |*edit, reference| {
            // The story was linked from the texts as they are.
            const range = file.range_of(server, reference.span).?;
            edit.* = .{ .range = range, .newText = new_name };
        }
        try changes.map.put(arena, file.uri, edits);
        start = end;
        if (start == list.len) break;
    }
    assert(start == list.len);
    return .{ .changes = changes };
}
