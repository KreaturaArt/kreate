//! Completion in scripts (spec §11.5.7): what may stand at the cursor. The text before it, as
//! it is right now, says of what kind that is (`compiler.expected`), and the last story that
//! linked says which names there are of it (candidates.zig). Without a link, the keywords and
//! the built-ins are still offered.
//!
//! What a name means isn't said in the list but when the editor asks for it (`resolve`), as it
//! does for the one it shows.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const lsp = @import("lsp");
const candidates_module = @import("candidates.zig");
const cursor_module = @import("cursor.zig");
const hovers = @import("hovers.zig");
const limits = @import("limits.zig");
const names = @import("names.zig");
const ranges = @import("ranges.zig");
const Block = @import("budget.zig").Block;
const Page = @import("page.zig").Page;
const Server = @import("server.zig").Server;

const expected_module = compiler.expected;
const parser_module = compiler.parser;
const types = lsp.types;
const Allocator = std.mem.Allocator;
const Candidate = candidates_module.Candidate;
const Candidates = candidates_module.Candidates;
const Cursor = cursor_module.Cursor;
const Expected = expected_module.Expected;
const Item = types.completion.Item;
const Link = @import("open_story.zig").Link;
const Meaning = candidates_module.Meaning;
const Rank = candidates_module.Rank;
const Value = std.json.Value;

/// What the text before the cursor says, with what it names.
const Place = struct {
    expected: Expected,
    /// The name of what is around it.
    scope: ?[]const u8,
    /// The path that says whose names they are.
    path: ?[]const u8,
};

/// What may stand at `position` of the open script in `slot`, whose story is the one at
/// `index`, or null where nothing may that has a name.
pub fn find(
    server: *Server,
    index: u32,
    slot: u32,
    position: types.Position,
) Allocator.Error!?types.completion.List {
    const arena = server.request.allocator();
    const text = server.documents.text_of(slot) orelse return null;
    const offset = ranges.offset_at(text, position, server.encoding);
    const cursor = cursor_module.find(text, offset) orelse return null;
    const place = try read_place(arena, text, &cursor, server.stories.scratch.build) orelse
        return null;
    var list: std.ArrayList(Candidate) = .empty;
    const expected = &place.expected;
    if (cursor.path == null and !cursor.is_builtin) try add_words(arena, &list, expected);
    // What is typed without the `@` won't be one.
    const may_be_builtin = cursor.is_builtin or cursor.typed.len == 0;
    if (cursor.path == null and may_be_builtin) try add_builtins(arena, &list, expected);
    const link = server.stories.stories[index].linked;
    if (link != null and !cursor.is_builtin) {
        server.sink = .init(server.stories.scratch.diagnostics);
        const story: names.Story = .of(link.?, arena, &server.sink);
        var candidates: Candidates = .{ .story = &story, .names = expected.names, .list = list };
        const path = server.stories.path_in_story(&server.documents, slot);
        if (compiler.story_data.find_file(story.files(), path)) |file| {
            try add_names(&candidates, file, &cursor, &place);
        }
        list = candidates.list;
    }
    if (list.items.len == 0) return null;
    const is_cut = list.items.len > limits.completions_max;
    const chosen = choose(list.items, cursor.typed);
    const items = try arena.alloc(Item, chosen.len);
    const range = ranges.range_of(text, cursor.word, server.encoding);
    for (items, chosen) |*item, *candidate| {
        item.* = .{
            .label = candidate.label,
            .kind = candidate.kind,
            .detail = candidate.detail,
            .sortText = try std.fmt.allocPrint(arena, "{d}{s}", .{
                @backingInt(candidate.rank), candidate.label,
            }),
            .textEdit = .{ .text_edit = .{ .range = range, .newText = candidate.label } },
            .data = try data_of(arena, index, link, candidate.meaning),
        };
    }
    return .{ .isIncomplete = is_cut, .items = items };
}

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
        const kind: types.completion.Item.Kind = switch (expected.names) {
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
        .none, .event, .tone, .parameter_type => {},
        .setting => try candidates.add_inside(file, place.scope, place.path.?),
        else => try candidates.add_visible(file, place.scope),
    }
    // What is typed without the `.` won't be one.
    if (expected.items and cursor.typed.len == 0) try candidates.add_items(".", null);
}

/// The candidates to send, at most `limits.completions_max`, the nearest first. Of more than
/// that, only those that what is typed could become.
fn choose(all: []Candidate, typed: []const u8) []const Candidate {
    var count: u32 = 0;
    const is_cut = all.len > limits.completions_max;
    for (all) |candidate| {
        if (is_cut and !matches(candidate.label, typed)) continue;
        all[count] = candidate;
        count += 1;
    }
    std.mem.sort(Candidate, all[0..count], {}, comes_before);
    return all[0..@min(count, limits.completions_max)];
}

fn comes_before(_: void, a: Candidate, b: Candidate) bool {
    if (a.rank != b.rank) return @backingInt(a.rank) < @backingInt(b.rank);
    return std.mem.lessThan(u8, a.label, b.label);
}

/// Whether the letters of `query` stand in `name` in their order, whatever their case, as an
/// editor matches them.
fn matches(name: []const u8, query: []const u8) bool {
    var found: u32 = 0;
    for (name) |byte| {
        if (found == query.len) return true;
        const is_next = std.ascii.toLower(byte) == std.ascii.toLower(query[found]);
        found += @intFromBool(is_next);
    }
    return found == query.len;
}

/// What an item carries for `resolve`: its story, the link its numbers are of, and its meaning.
fn data_of(
    arena: Allocator,
    index: u32,
    maybe_link: ?*const Link,
    meaning: Meaning,
) Allocator.Error!?Value {
    const link = maybe_link orelse return null;
    const kind = @backingInt(std.meta.activeTag(meaning));
    const numbers: [4]u32 = switch (meaning) {
        .none => return null,
        .declaration, .folder, .data_file => |number| .{ number, 0, 0, 0 },
        .value => |value| .{ value.data_file, value.type, value.node, value.member },
    };
    const count: u32 = if (meaning == .value) 4 else 1;
    var array: std.json.Array = try .initCapacity(arena, 3 + count);
    array.appendAssumeCapacity(.{ .integer = index });
    array.appendAssumeCapacity(.{ .integer = @intCast(link.number) });
    array.appendAssumeCapacity(.{ .integer = kind });
    for (numbers[0..count]) |number| array.appendAssumeCapacity(.{ .integer = number });
    return .{ .array = array };
}

const Data = struct { index: u32, link: u64, meaning: Meaning };

/// What `data_of` wrote, or null for what it didn't.
fn read_data(value: Value) ?Data {
    if (value != .array) return null;
    const items = value.array.items;
    if (items.len < 4 or items.len > 7) return null;
    var numbers: [7]u32 = @splat(0);
    for (items, numbers[0..items.len]) |item, *number| {
        if (item != .integer) return null;
        number.* = std.math.cast(u32, item.integer) orelse return null;
    }
    const Kind = std.meta.Tag(Meaning);
    const kind = std.enums.fromInt(Kind, numbers[2]) orelse return null;
    const meaning: Meaning = switch (kind) {
        .none => return null,
        .declaration => .{ .declaration = numbers[3] },
        .folder => .{ .folder = numbers[3] },
        .data_file => .{ .data_file = numbers[3] },
        .value => .{ .value = .{
            .data_file = numbers[3],
            .type = numbers[4],
            .node = numbers[5],
            .member = numbers[6],
        } },
    };
    if ((kind == .value) != (items.len == 7)) return null;
    return .{ .index = numbers[0], .link = numbers[1], .meaning = meaning };
}

/// `item`, which came from `find`, with what a hover says of it, while the story hasn't been
/// linked again since.
pub fn resolve(server: *Server, item: *const Item) Allocator.Error!Item {
    const data = read_data(item.data orelse return item.*) orelse return item.*;
    const stories = &server.stories;
    if (data.index >= limits.stories_max or !stories.is_open[data.index]) return item.*;
    const link = stories.stories[data.index].linked orelse return item.*;
    if (link.number != data.link) return item.*;
    const arena = server.request.allocator();
    server.sink = .init(stories.scratch.diagnostics);
    const story: names.Story = .of(link, arena, &server.sink);
    const meaning = meaning_of(&story, data.meaning, item.label) orelse return item.*;
    var page: Page = .init(arena, server.takes_markdown_items);
    const hovering: hovers.Hovering = .{
        .story = &story,
        .page = &page,
        .parse_memory = stories.scratch.build,
    };
    hovers.write_meaning(&hovering, meaning) catch return error.OutOfMemory;
    var resolved = item.*;
    const content = page.finish() catch return error.OutOfMemory;
    resolved.documentation = .{ .markup_content = content };
    return resolved;
}

/// What a hover takes, if the editor gave the numbers back as they were.
fn meaning_of(story: *const names.Story, meaning: Meaning, label: []const u8) ?names.Meaning {
    const linking = story.linking;
    const tree = &linking.tree;
    switch (meaning) {
        .none => return null,
        .declaration => |index| {
            return if (index < tree.declarations.len) .{ .declaration = index } else null;
        },
        .folder => |index| {
            return if (index > 0 and index < tree.folders.len) .{ .folder = index } else null;
        },
        .data_file => |index| {
            return if (index < tree.data_files.len) .{ .data_file = index } else null;
        },
        .value => |value| {
            if (value.data_file >= tree.data_files.len) return null;
            const read = &(linking.documents.reads[value.data_file] orelse return null);
            const none = compiler.story_tree.none;
            const has_member = value.member < read.schema.members.len;
            const has_node = value.node < read.document.nodes.len;
            if (value.type >= read.schema.types.len) return null;
            if (!has_member and value.member != none) return null;
            if (!has_node and value.node != @import("kreate_data").document.none) return null;
            return .{ .value = .{
                .data_file = value.data_file,
                .type = value.type,
                .node = value.node,
                .member = value.member,
                .name = label,
            } };
        },
    }
}

test "letters match in their order" {
    const cases = [_]struct { []const u8, []const u8, bool }{
        .{ "lantern_price", "lp", true }, .{ "lantern_price", "PRI", true },
        .{ "lantern", "", true },         .{ "lantern", "nl", false },
        .{ "", "a", false },              .{ "ab", "abc", false },
    };
    for (cases) |case| try std.testing.expectEqual(case[2], matches(case[0], case[1]));
}
