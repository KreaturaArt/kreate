//! Go to definition (spec §11.5.7): from a name in the editor's text to where what it means is
//! declared, in any file of the story. The story is the last that linked, so the name is looked
//! for in the text it was linked from, and the place is told in the text there is now.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const lsp = @import("lsp");
const moved = @import("moved.zig");
const names = @import("names.zig");
const publishing = @import("publishing.zig");
const ranges = @import("ranges.zig");
const Server = @import("server.zig").Server;

const types = lsp.types;
const story_files = compiler.story_files;
const Allocator = std.mem.Allocator;
const Name = names.Name;
const no_node = kreate_data.document.none;
const Span = ranges.Span;
const Story = names.Story;

/// The name at `position` of the open file in `slot`, and the story, which is the one at
/// `index`, that says what it means. The span is one of the editor's text.
pub fn name_at(
    server: *Server,
    index: u32,
    slot: u32,
    position: types.Position,
) ?struct { Story, Name } {
    const stories = &server.stories;
    const link = stories.stories[index].linked orelse return null;
    const text = server.documents.text_of(slot) orelse return null;
    const path = stories.path_in_story(&server.documents, slot);
    server.sink = .init(stories.scratch.diagnostics);
    const story: Story = .of(link, server.request.allocator(), &server.sink);
    const file = compiler.story_data.find_file(story.files(), path) orelse return null;
    const linked_text = story.files()[file].bytes;
    const offset = ranges.offset_at(text, position, server.encoding);
    const linked_offset = moved.offset_in(text, linked_text, offset) orelse return null;
    var name = names.name_at(&story, file, linked_offset) orelse return null;
    name.span = moved.span_in(linked_text, text, name.span) orelse return null;
    if (offset < name.span.start or offset > name.span.end) return null;
    return .{ story, name };
}

/// Where the name at `position` of the open file in `slot` is declared, for the editor.
pub fn find(
    server: *Server,
    index: u32,
    slot: u32,
    position: types.Position,
) Allocator.Error!?types.Location {
    const story, const name = name_at(server, index, slot, position) orelse return null;
    const declared = declared_at(&story, name.meaning) orelse return null;
    const file = try file_of(server, index, &story, declared.file);
    const range = file.range_of(server, declared.span) orelse return null;
    return .{ .uri = file.uri, .range = range };
}

/// A file of a linked story, as the editor has it.
pub const File = struct {
    /// Its place in the listing.
    index: u32,
    uri: []const u8,
    /// What it was linked from, and what it is now.
    linked_text: []const u8,
    text: []const u8,

    /// What stands at `span` of the linked text, unless an edit took it away.
    pub fn range_of(file: *const File, server: *const Server, span: Span) ?types.Range {
        // The start of a file is there whatever its text is.
        const is_start = span.end == 0;
        const now = if (is_start) span else moved.span_in(file.linked_text, file.text, span) orelse
            return null;
        return ranges.range_of(file.text, now, server.encoding);
    }
};

/// The file `file` of the open story at `index`.
pub fn file_of(
    server: *Server,
    index: u32,
    story: *const Story,
    file: u32,
) Allocator.Error!File {
    const linked = story.files()[file];
    const slot = server.stories.slot_of(&server.documents, index, linked.path);
    const text = if (slot) |open| server.documents.text_of(open) else null;
    return .{
        .index = file,
        .uri = try publishing.uri_of(server, index, linked.path),
        .linked_text = linked.bytes,
        .text = text orelse linked.bytes,
    };
}

/// Where something is declared: a file of the listing, and the bytes there.
pub const Declared = struct { file: u32, span: Span };

/// The file and the bytes where `meaning` is declared: a value in a data file, where there is
/// one, or else its field in the schema. An event isn't declared.
pub fn declared_at(story: *const Story, meaning: names.Meaning) ?Declared {
    const tree = &story.linking.tree;
    const files = story.files();
    switch (meaning) {
        .declaration => |index| {
            const declaration = tree.declarations[index];
            const place = declaration.place;
            const start = ranges.offset_of(files[declaration.file].bytes, .{
                .line = place.line,
                .column = place.column,
            });
            return at(story, declaration.file, start);
        },
        .folder => |folder| {
            return .{ .file = folder_file(story, folder), .span = .{ .start = 0, .end = 0 } };
        },
        .data_file => |index| {
            const file = tree.data_files[index].document;
            return .{ .file = file, .span = .{ .start = 0, .end = 0 } };
        },
        .answer => return null,
        .value => |value| {
            const data_file = tree.data_files[value.data_file];
            const read = &story.linking.documents.reads[value.data_file].?;
            // A default stands in the schema.
            if (kreate_data.document.is_default(value.node)) {
                return at(story, data_file.schema, read.document.node(value.node).start);
            }
            if (value.node != no_node and !kreate_data.document.is_absent(value.node)) {
                const holder = read.document.holder(value.node);
                const node = if (holder == no_node) value.node else holder;
                return at(story, data_file.document, read.document.node(node).start);
            }
            if (value.member == compiler.story_tree.none) return null;
            return at(story, data_file.schema, read.schema.members[value.member].name_start);
        },
        .member => |member| {
            return at(story, member.file, member.schema.members[member.index].name_start);
        },
        .data_type => |found| {
            return at(story, found.file, found.schema.declarations[found.index].name_start);
        },
    }
}

/// What stands at byte `start` of a file.
pub fn at(story: *const Story, file: u32, start: u32) Declared {
    return .{ .file = file, .span = ranges.span_at(story.files()[file].bytes, start) };
}

/// The file that stands for a folder: the script named like it, or else its first file, or
/// one of a folder in it.
fn folder_file(story: *const Story, folder: u32) u32 {
    const tree = &story.linking.tree;
    const files = story.files();
    const path = tree.folders[folder].path;
    const name = if (folder == 0) "story" else tree.strings.get(tree.folders[folder].name);
    var first: ?u32 = null;
    for (tree.file_folders, files, 0..) |file_folder, file, position| {
        const index: u32 = @intCast(position);
        if (file_folder == folder) {
            const base = std.fs.path.basenamePosix(file.path);
            const is_named = std.mem.eql(u8, std.fs.path.stem(base), name);
            if (file.kind == .script and is_named) return index;
            first = first orelse index;
        }
    }
    if (first) |index| return index;
    for (files, 0..) |file, index| {
        const is_below = std.mem.startsWith(u8, file.path, path) and
            file.path.len > path.len and file.path[path.len] == '/';
        if (is_below) return @intCast(index);
    }
    // A folder of the tree is one of a file's path.
    unreachable;
}
