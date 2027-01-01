//! Completion (spec §11.5.7): the answer to an editor that asks what may stand at the cursor.
//! A file of its kind each finds it (completions_in_script.zig, completions_in_data.zig,
//! completions_in_schema.zig); completions_by_schema.zig does for a document whose story has
//! nothing to say.
//!
//! What a name of a story means isn't said in the list but when the editor asks for it
//! (`resolve`), as it does for the one it shows.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const lsp = @import("lsp");
const candidates_module = @import("candidates.zig");
const completions_in_data = @import("completions_in_data.zig");
const completions_in_schema = @import("completions_in_schema.zig");
const completions_in_script = @import("completions_in_script.zig");
const hovers = @import("hovers.zig");
const limits = @import("limits.zig");
const names = @import("names.zig");
const names_in_data = @import("names_in_data.zig");
const ranges = @import("ranges.zig");
const Page = @import("page.zig").Page;
const Server = @import("server.zig").Server;

const types = lsp.types;
const Allocator = std.mem.Allocator;
const Candidate = candidates_module.Candidate;
const Item = types.completion.Item;
const Link = @import("open_story.zig").Link;
const Meaning = candidates_module.Meaning;
const Value = std.json.Value;

/// A place in an open file, which has its text as it is right now.
pub const Place = struct {
    /// Memory for the answer.
    arena: Allocator,
    /// As it last linked, or null if it never did.
    story: ?*const names.Story,
    /// The file's, in the story.
    path: []const u8,
    text: []const u8,
    offset: u32,
    takes_markdown: bool,
};

/// What may stand at a place: a word there, which one of the candidates takes the place of.
pub const Offer = struct {
    word: ranges.Span,
    /// The part of it before the cursor.
    typed: []const u8,
    candidates: []Candidate,
};

/// What may stand at `position` of the open file in `slot`, whose story is the one at `index`,
/// or null where kreate knows of nothing.
pub fn find(
    server: *Server,
    index: u32,
    slot: u32,
    position: types.Position,
) Allocator.Error!?types.completion.List {
    const arena = server.request.allocator();
    const text = server.documents.text_of(slot) orelse return null;
    const link = server.stories.stories[index].linked;
    server.sink = .init(server.stories.scratch.diagnostics);
    const story: ?names.Story = if (link) |linked|
        .of(linked, arena, &server.sink)
    else
        null;
    const place: Place = .{
        .arena = arena,
        .story = if (story) |*linked| linked else null,
        .path = server.stories.path_in_story(&server.documents, slot),
        .text = text,
        .offset = ranges.offset_at(text, position, server.encoding),
        .takes_markdown = server.takes_markdown_items,
    };
    const offer = switch (server.documents.documents[slot].language) {
        .script => try completions_in_script.find(&place, server.stories.scratch.build),
        .document => try completions_in_data.find(&place),
        .schema => try completions_in_schema.find(&place),
    } orelse return null;
    const linked: ?Linked = if (link) |found| .{ .index = index, .link = found } else null;
    return list_of(server, text, &offer, linked);
}

/// A story that linked, whose names an offer is of.
const Linked = struct { index: u32, link: *const Link };

/// What the editor gets of `offer`, in the open file whose text is `text`; null for nothing.
pub fn list_of(
    server: *Server,
    text: []const u8,
    offer: *const Offer,
    linked: ?Linked,
) Allocator.Error!?types.completion.List {
    assert(offer.word.start + offer.typed.len <= text.len);
    if (offer.candidates.len == 0) return null;
    const arena = server.request.allocator();
    const is_cut = offer.candidates.len > limits.completions_max;
    const chosen = choose(offer.candidates, offer.typed);
    const items = try arena.alloc(Item, chosen.len);
    const range = ranges.range_of(text, offer.word, server.encoding);
    for (items, chosen) |*item, *candidate| {
        item.* = .{
            .label = candidate.label,
            .kind = candidate.kind,
            .detail = candidate.detail,
            .sortText = try std.fmt.allocPrint(arena, "{d}{s}", .{
                @backingInt(candidate.rank), candidate.label,
            }),
            .textEdit = .{ .text_edit = .{
                .range = range,
                .newText = candidate.text orelse candidate.label,
            } },
            // Its lines are moved in already, so no editor is to do that again.
            .insertTextMode = if (candidate.text != null and server.takes_texts_as_is)
                .asIs
            else
                null,
            .documentation = if (candidate.documentation) |content|
                .{ .markup_content = content }
            else
                null,
            .data = if (linked) |story| try data_of(arena, story, candidate.meaning) else null,
        };
    }
    return .{ .isIncomplete = is_cut, .items = items };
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
pub fn matches(name: []const u8, query: []const u8) bool {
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
    linked: Linked,
    meaning: Meaning,
) Allocator.Error!?Value {
    const kind = @backingInt(std.meta.activeTag(meaning));
    const numbers: [4]u32 = switch (meaning) {
        .none => return null,
        .declaration, .folder, .data_file => |number| .{ number, 0, 0, 0 },
        .value => |value| .{ value.data_file, value.type, value.node, value.member },
        .member => |member| .{ member.file, member.index, 0, 0 },
    };
    const count = numbers_of(meaning);
    var array: std.json.Array = try .initCapacity(arena, 3 + count);
    array.appendAssumeCapacity(.{ .integer = linked.index });
    array.appendAssumeCapacity(.{ .integer = @intCast(linked.link.number) });
    array.appendAssumeCapacity(.{ .integer = kind });
    for (numbers[0..count]) |number| array.appendAssumeCapacity(.{ .integer = number });
    return .{ .array = array };
}

/// How many numbers a meaning of this kind takes.
fn numbers_of(kind: std.meta.Tag(Meaning)) u32 {
    return switch (kind) {
        .none => 0,
        .declaration, .folder, .data_file => 1,
        .member => 2,
        .value => 4,
    };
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
        .member => .{ .member = .{ .file = numbers[3], .index = numbers[4] } },
    };
    if (items.len != 3 + numbers_of(kind)) return null;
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
            const has_node = read.document.has_node(value.node);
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
        .member => |member| {
            const files = story.files();
            if (member.file >= files.len or files[member.file].kind != .schema) return null;
            const schema = names_in_data.schema_of(story, member.file) orelse return null;
            if (member.index >= schema.members.len) return null;
            return .{ .member = .{
                .file = member.file,
                .schema = schema,
                .index = member.index,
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
