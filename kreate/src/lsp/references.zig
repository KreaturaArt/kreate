//! Find references (spec §11.5.7): every place in the files of a story that names one thing,
//! a declaration, an item, or a part of its data. No table of them is kept: a place that is
//! spelled like the thing is one of them if what `names.zig` finds there is the thing, so that
//! an editor finds the same places that go to definition leads back from.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const lsp = @import("lsp");
const definitions = @import("definitions.zig");
const limits = @import("limits.zig");
const moved = @import("moved.zig");
const names = @import("names.zig");
const names_in_data = @import("names_in_data.zig");
const publishing = @import("publishing.zig");
const ranges = @import("ranges.zig");
const Server = @import("server.zig").Server;

const types = lsp.types;
const FixedBufferAllocator = std.heap.FixedBufferAllocator;
const Meaning = names.Meaning;
const Schema = kreate_data.schema.Schema;
const Span = ranges.Span;
const Story = names.Story;

const no_member = compiler.story_tree.none;
const no_node = kreate_data.document.none;

pub const Error = error{
    OutOfMemory,
    /// More than `references_max` places name it.
    TooManyReferences,
};

/// What places name, one for each thing whatever names it: a `Meaning` says of an item's entry
/// in a script's path that it is a value, and of its key in the document that it is an item.
pub const Target = union(enum) {
    /// A declaration of the tree.
    declaration: u32,
    /// A folder of the tree.
    folder: u32,
    /// A data file of the tree.
    data_file: u32,
    /// An entry of a map whose keys are no items, by its node.
    entry: struct { data_file: u32, node: u32 },
    /// A field or a case, a member of the schema.
    member: Part,
    /// A struct or a union, a declaration of the schema.
    data_type: Part,

    /// A part of the schema in a file of the listing.
    const Part = struct { file: u32, index: u32 };
};

/// What `meaning` is, if places can name it: an event isn't declared, and the values of an
/// array have no names.
pub fn target_of(story: *const Story, meaning: Meaning) ?Target {
    switch (meaning) {
        .declaration => |index| {
            // A character's handle is the game's name for it, and no place of a story's.
            if (story.linking.tree.declarations[index].kind == .actor) return null;
            return .{ .declaration = index };
        },
        .folder => |index| return .{ .folder = index },
        .data_file => |index| return .{ .data_file = index },
        .answer => return null,
        .value => |value| {
            const read = &story.linking.documents.reads[value.data_file].?;
            if (value.member != no_member) {
                const file = story.linking.tree.data_files[value.data_file].schema;
                return member_target(story, file, &read.schema, value.member);
            }
            if (value.node == no_node) return null;
            const entry = read.document.holder(value.node);
            if (entry == no_node or read.document.node(entry).tag != .entry) return null;
            for (read.found.list()) |name| {
                if (name.kind != .declared or name.node != entry) continue;
                return item_target(story, name.spelled(&read.document));
            }
            return .{ .entry = .{ .data_file = value.data_file, .node = entry } };
        },
        .member => |member| {
            return member_target(story, member.file, &member.schema, member.index);
        },
        .data_type => |found| {
            const name = found.schema.declaration_name(found.index);
            if (is_enum(&found.schema, found.index)) return item_target(story, name);
            return .{ .data_type = .{ .file = found.file, .index = found.index } };
        },
    }
}

/// A case of a union that is an enum is one of its items.
fn member_target(story: *const Story, file: u32, schema: *const Schema, index: u32) ?Target {
    assert(index < schema.members.len);
    for (schema.declarations, 0..) |declaration, position| {
        const first = declaration.first_member;
        if (index < first or index >= first + declaration.member_count) continue;
        if (!is_enum(schema, @intCast(position))) break;
        return item_target(story, schema.member_name(index));
    }
    return .{ .member = .{ .file = file, .index = index } };
}

fn is_enum(schema: *const Schema, declaration: u32) bool {
    const found = schema.declarations[declaration];
    return found.kind == .@"union" and found.marker.kind == .@"enum";
}

fn item_target(story: *const Story, spelled: []const u8) ?Target {
    return .{ .declaration = names_in_data.item_named(story, spelled) orelse return null };
}

/// How the places that name `target` spell it; empty for what has no name, as the story.
pub fn spelling_of(story: *const Story, target: Target) []const u8 {
    const tree = &story.linking.tree;
    switch (target) {
        .declaration => |index| return tree.strings.get(tree.declarations[index].name),
        .folder => |index| return tree.strings.get(tree.folders[index].name),
        .data_file => |index| return tree.strings.get(tree.data_files[index].name),
        .entry => |entry| {
            const read = &story.linking.documents.reads[entry.data_file].?;
            return read.document.entry_key(entry.node);
        },
        .member => |member| {
            const schema = names_in_data.schema_of(story, member.file) orelse return "";
            return schema.member_name(member.index);
        },
        .data_type => |found| {
            const schema = names_in_data.schema_of(story, found.file) orelse return "";
            return schema.declaration_name(found.index);
        },
    }
}

/// A place that names something: the name's bytes in the file as it was linked, without the
/// `.` before it or its quotes.
pub const Reference = struct { file: u32, span: Span };

/// The places that name `target`, by file and in their order there, in the memory of `request`,
/// which is where the story's answers are made.
pub fn list(
    story: *const Story,
    request: *FixedBufferAllocator,
    target: Target,
) Error![]const Reference {
    const spelling = spelling_of(story, target);
    if (spelling.len == 0) return &.{};
    const found = try request.allocator().alloc(Reference, limits.references_max);
    var count: u32 = 0;
    for (story.files(), 0..) |file, position| {
        const file_start = request.end_index;
        // What is read of a file is only needed there.
        defer request.end_index = file_start;
        var spots: Spots = .{ .text = file.bytes, .word = spelling };
        var span = spots.next() orelse continue;
        const index: u32 = @intCast(position);
        const contents = names.contents_of(story, index) orelse continue;
        // Each turn takes a spot, which is a byte long at least.
        for (0..file.bytes.len) |_| {
            const spot_start = request.end_index;
            defer request.end_index = spot_start;
            if (names_target(story, index, &contents, span, target)) {
                if (count == found.len) return error.TooManyReferences;
                found[count] = .{ .file = index, .span = span };
                count += 1;
            }
            span = spots.next() orelse break;
        }
    }
    return found[0..count];
}

/// Whether the word at `span` of a file is the name of `target`.
fn names_target(
    story: *const Story,
    file: u32,
    contents: *const names.Contents,
    span: Span,
    target: Target,
) bool {
    assert(span.start < span.end);
    const name = names.name_in(story, file, contents, span.start) orelse return false;
    if (name.span.start > span.start or name.span.end < span.end) return false;
    const found = target_of(story, name.meaning) orelse return false;
    return std.meta.eql(found, target);
}

/// The places in a text where a word stands on its own.
const Spots = struct {
    text: []const u8,
    word: []const u8,
    offset: u32 = 0,

    fn next(spots: *Spots) ?Span {
        const text = spots.text;
        assert(spots.word.len > 0);
        while (std.mem.indexOfPos(u8, text, spots.offset, spots.word)) |start| {
            const end = start + spots.word.len;
            spots.offset = @intCast(end);
            if (start > 0 and ranges.is_word_byte(text[start - 1])) continue;
            if (end < text.len and ranges.is_word_byte(text[end])) continue;
            return .{ .start = @intCast(start), .end = @intCast(end) };
        }
        return null;
    }
};

/// Every place that names what is at `position` of the open file in `slot`, for the editor;
/// null if that is nothing. One that an edit since the link took away is left out.
pub fn find(
    server: *Server,
    index: u32,
    slot: u32,
    position: types.Position,
    has_declaration: bool,
) Error!?[]const types.Location {
    const story, const name = definitions.name_at(server, index, slot, position) orelse
        return null;
    const target = target_of(&story, name.meaning) orelse return null;
    const references = try list(&story, &server.request, target);
    const declared = declared_at(&story, target);
    const arena = server.request.allocator();
    var locations: std.ArrayList(types.Location) = try .initCapacity(arena, references.len);
    var file: ?definitions.File = null;
    for (references) |reference| {
        if (!has_declaration and is_declaration(reference, declared)) continue;
        if (file == null or file.?.index != reference.file) {
            file = try definitions.file_of(server, index, &story, reference.file);
        }
        const range = file.?.range_of(server, reference.span) orelse continue;
        locations.appendAssumeCapacity(.{ .uri = file.?.uri, .range = range });
    }
    return locations.items;
}

/// Where `target` is declared: a field in its schema, whatever document has it. A file or a
/// folder has its name from the disk.
fn declared_at(story: *const Story, target: Target) ?definitions.Declared {
    switch (target) {
        .declaration => |index| {
            return definitions.declared_at(story, .{ .declaration = index });
        },
        .folder, .data_file => return null,
        .entry => |entry| {
            const read = &story.linking.documents.reads[entry.data_file].?;
            const file = story.linking.tree.data_files[entry.data_file].document;
            return definitions.at(story, file, read.document.node(entry.node).start);
        },
        .member => |member| {
            const schema = names_in_data.schema_of(story, member.file) orelse return null;
            return definitions.at(story, member.file, schema.members[member.index].name_start);
        },
        .data_type => |found| {
            const schema = names_in_data.schema_of(story, found.file) orelse return null;
            return definitions.at(story, found.file, schema.declarations[found.index].name_start);
        },
    }
}

/// Whether `reference` is the name in the declaration that stands at `declared`.
fn is_declaration(reference: Reference, declared: ?definitions.Declared) bool {
    const at = declared orelse return false;
    if (at.file != reference.file) return false;
    return at.span.start <= reference.span.start and reference.span.end <= at.span.end;
}
