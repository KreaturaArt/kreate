//! What may stand at a place of a script (completions.zig). The text before it, as it is right
//! now, says of what kind that is (`compiler.expected`), and the last story that linked says
//! which names there are of it (candidates.zig), which tones a speaker has (§3.7.2) and which
//! tags a line may have (§3.7.3). Without a link, the keywords and the built-ins are still
//! offered.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const lsp = @import("lsp");
const candidates_module = @import("candidates.zig");
const cast = @import("cast.zig");
const cursor_module = @import("cursor.zig");
const names = @import("names.zig");
const names_in_data = @import("names_in_data.zig");
const Block = @import("budget.zig").Block;
const Offer = @import("completions.zig").Offer;
const Server = @import("server.zig").Server;

const expected_module = compiler.expected;
const parser_module = compiler.parser;
const story_tags = compiler.story_tags;
const Allocator = std.mem.Allocator;
const Candidate = candidates_module.Candidate;
const Candidates = candidates_module.Candidates;
const Cursor = cursor_module.Cursor;
const Expected = expected_module.Expected;
const Kind = lsp.types.completion.Item.Kind;
const Rank = candidates_module.Rank;
const TagCursor = cursor_module.TagCursor;

const no_type = @import("kreate_data").schema.none;

/// What may stand at byte `offset` of `text`, the open script in `slot`, whose story is the one
/// at `index`. Null where nothing may that has a name.
pub fn find(
    server: *Server,
    index: u32,
    slot: u32,
    text: []const u8,
    offset: u32,
) Allocator.Error!?Offer {
    const arena = server.request.allocator();
    const link = server.stories.stories[index].linked;
    server.sink = .init(server.stories.scratch.diagnostics);
    const maybe_story: ?names.Story = if (link) |linked|
        .of(linked, arena, &server.sink)
    else
        null;
    if (cursor_module.find_in_tag(text, offset)) |cursor| {
        const story = maybe_story orelse return null;
        var candidates: Candidates = .{ .story = &story, .names = .none };
        try add_tags(&candidates, &cursor);
        const list = candidates.list.items;
        return .{ .word = cursor.word, .typed = cursor.typed, .candidates = list };
    }
    const cursor = cursor_module.find(text, offset) orelse return null;
    const place = try read_place(arena, text, &cursor, server.stories.scratch.build) orelse
        return null;
    var list: std.ArrayList(Candidate) = .empty;
    const expected = &place.expected;
    if (cursor.path == null and !cursor.is_builtin) try add_words(arena, &list, expected);
    // What is typed without the `@` won't be one.
    const may_be_builtin = cursor.is_builtin or cursor.typed.len == 0;
    if (cursor.path == null and may_be_builtin) try add_builtins(arena, &list, expected);
    if (maybe_story != null and !cursor.is_builtin) {
        const story = &maybe_story.?;
        var candidates: Candidates = .{ .story = story, .names = expected.names, .list = list };
        const path = server.stories.path_in_story(&server.documents, slot);
        if (compiler.story_data.find_file(story.files(), path)) |file| {
            try add_names(&candidates, file, &cursor, &place);
        }
        list = candidates.list;
    }
    return .{ .word = cursor.word, .typed = cursor.typed, .candidates = list.items };
}

/// What the text before the cursor says, with what it names.
const Place = struct {
    expected: Expected,
    /// The name of what is around it.
    scope: ?[]const u8,
    /// The path that says whose names they are.
    path: ?[]const u8,
};

/// What the parser says of the text before the cursor. Null for a text it has no room for.
fn read_place(
    arena: Allocator,
    text: []const u8,
    cursor: *const Cursor,
    memory: Block,
) Allocator.Error!?Place {
    const source = text[0..cursor.start];
    var carver: compiler.memory_carver.Carver = .init(memory);
    const lengths: parser_module.BufferLengths = .of(@intCast(source.len));
    const buffers: parser_module.Buffers = .carve(&carver, lengths);
    var parser = parser_module.Parser.init(source, buffers) catch return null;
    var expected = expected_module.at_end(&parser) catch return null;
    if (cursor.head) |start| {
        expected = expected_module.in_head(&parser, start, &expected) catch return null;
    }
    const tree = parser.tree();
    var place: Place = .{ .expected = expected, .scope = null, .path = null };
    if (expected.scope) |token| {
        const buffer = try arena.alloc(u8, core.limits.text_value_bytes_max);
        place.scope = compiler.unit_declare.name_of(tree.token_text(token), buffer);
    }
    if (expected.path) |path| {
        const start = tree.token_starts[path.first];
        const end = tree.token_starts[path.last] + tree.token_text(path.last).len;
        place.path = source[start..end];
    }
    return place;
}

/// The keywords, and the words that stand for names without being declared.
fn add_words(
    arena: Allocator,
    list: *std.ArrayList(Candidate),
    expected: *const Expected,
) Allocator.Error!void {
    const is_line = expected.names == .none or expected.names == .row;
    const rank: Rank = if (is_line) .line_word else .word;
    var words = expected.words.iterator();
    while (words.next()) |tag| {
        const word = tag.keyword().?;
        const is_end = tag == .keyword_end and expected.end_word != null;
        try list.append(arena, .{
            .label = if (is_end)
                try std.mem.concat(arena, u8, &.{ "end ", expected.end_word.?.keyword().? })
            else
                word,
            .kind = .Keyword,
            .rank = rank,
        });
    }
    const Event = compiler.story_resolve.Event;
    const named: []const []const u8 = switch (expected.names) {
        .value => &.{ "true", "false" },
        .event => @typeInfo(Event).@"enum".field_names,
        .parameter_type => &.{ "int", "float", "bool", "text" },
        else => &.{},
    };
    for (named) |word| {
        const kind: Kind = switch (expected.names) {
            .value => .Constant,
            .event => .Event,
            .parameter_type => .TypeParameter,
            else => unreachable,
        };
        try list.append(arena, .{ .label = word, .kind = kind, .rank = .word });
    }
}

fn add_builtins(
    arena: Allocator,
    list: *std.ArrayList(Candidate),
    expected: *const Expected,
) Allocator.Error!void {
    var ids = expected.builtins.iterator(.{});
    while (ids.next()) |id| {
        const builtin = core.builtins.builtins[id];
        try list.append(arena, .{
            .label = builtin.name,
            .kind = .Function,
            .detail = "built-in",
            .rank = .builtin,
        });
    }
}

fn add_names(
    candidates: *Candidates,
    file: u32,
    cursor: *const Cursor,
    place: *const Place,
) Allocator.Error!void {
    const expected = &place.expected;
    if (cursor.path) |path| {
        if (path.len > 0 and path[0] != '.') {
            // What the names before the first `.` are, the parser took for the start of a path.
            const takes_paths = switch (expected.names) {
                .none, .event, .setting, .tone, .parameter_type => false,
                else => true,
            };
            return if (takes_paths) candidates.add_inside(file, place.scope, path);
        }
        if (!expected.items) return;
        return if (path.len == 0) candidates.add_items("", null) else candidates.add_in_item(path);
    }
    switch (expected.names) {
        .none, .event, .parameter_type => {},
        .tone => try add_tones(candidates, file, place),
        .setting => try candidates.add_inside(file, place.scope, place.path.?),
        else => try candidates.add_visible(file, place.scope),
    }
    // What is typed without the `.` won't be one.
    if (expected.items and cursor.typed.len == 0) try candidates.add_items(".", null);
}

/// The tones that the cast lists for the speaker, if the story has a cast.
fn add_tones(candidates: *Candidates, file: u32, place: *const Place) Allocator.Error!void {
    const speaker = candidates.target_of(file, place.scope, place.path.?) orelse return;
    if (speaker.kind != .declaration) return;
    const tree = &candidates.story.linking.tree;
    if (tree.declarations[speaker.index].kind != .character) return;
    var tones = cast.tones_of(candidates.story, speaker.index) orelse return;
    while (tones.next()) |tone| {
        try candidates.add(.{ .label = tone, .kind = .Value, .detail = "tone", .rank = .inside });
    }
}

/// The keys that the tag schema declares, or the cases of the union that the key before the
/// cursor holds.
fn add_tags(candidates: *Candidates, cursor: *const TagCursor) Allocator.Error!void {
    const story = candidates.story;
    const file = compiler.story_data.find_file(story.files(), story_tags.path) orelse return;
    const schema = names_in_data.schema_of(story, file) orelse return;
    const keys = story_tags.keys_of(&schema).?;
    const holder = if (cursor.key) |key| cases: {
        const field = schema.find_member(keys, key) orelse return;
        break :cases switch (story_tags.value_type(&schema, schema.members[field].type).?) {
            .cases => |declaration| declaration,
            .whole, .number, .text => return,
        };
    } else keys;
    const first = schema.declarations[holder].first_member;
    for (schema.members_of(holder), first..) |member, position| {
        const index: u32 = @intCast(position);
        assert((member.type == no_type) == (cursor.key != null));
        try candidates.add(.{
            .label = schema.member_name(index),
            .kind = if (cursor.key == null) .Field else .EnumMember,
            .detail = if (cursor.key == null)
                schema.type_text(member.type)
            else
                schema.declaration_name(holder),
            .rank = .inside,
            .meaning = .{ .member = .{ .file = file, .index = index } },
        });
    }
}
