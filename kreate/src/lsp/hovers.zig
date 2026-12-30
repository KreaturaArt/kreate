//! Hover (spec §11.5.7): what the link knows of the name under the cursor, from the last story
//! that linked, as go to definition finds it. hover_in_script.zig says it of what a script
//! declares, and hover_in_data.zig of what data and its schemas hold.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const lsp = @import("lsp");
const definitions = @import("definitions.zig");
const hover_in_data = @import("hover_in_data.zig");
const hover_in_script = @import("hover_in_script.zig");
const names = @import("names.zig");
const ranges = @import("ranges.zig");
const Block = @import("budget.zig").Block;
const Page = @import("page.zig").Page;
const Server = @import("server.zig").Server;

const types = lsp.types;
const Allocator = std.mem.Allocator;
const Tree = compiler.story_tree.Tree;
const Writer = std.Io.Writer;

/// What a hover is written from, and to.
pub const Hovering = struct {
    story: *const names.Story,
    page: *Page,
    /// Memory to parse a script in.
    parse_memory: Block,
};

/// What there is to say of the name at `position` of the open file in `slot`, whose story is
/// the one at `index`.
pub fn find(
    server: *Server,
    index: u32,
    slot: u32,
    position: types.Position,
) Allocator.Error!?types.Hover {
    const story, const name = definitions.name_at(server, index, slot, position) orelse
        return null;
    var page: Page = .init(server.request.allocator(), server.takes_markdown);
    const hovering: Hovering = .{
        .story = &story,
        .page = &page,
        .parse_memory = server.stories.scratch.build,
    };
    write_meaning(&hovering, name.meaning) catch return error.OutOfMemory;
    const content = page.finish() catch return error.OutOfMemory;
    const text = server.documents.text_of(slot).?;
    assert(name.span.end <= text.len);
    return .{
        .contents = .{ .markup_content = content },
        .range = ranges.range_of(text, name.span, server.encoding),
    };
}

pub fn write_meaning(hovering: *const Hovering, meaning: names.Meaning) Writer.Error!void {
    const page = hovering.page;
    const tree = &hovering.story.linking.tree;
    switch (meaning) {
        .declaration => |index| switch (tree.declarations[index].origin) {
            .script => try hover_in_script.write_declaration(hovering, index),
            .data_union, .data_map => try hover_in_data.write_declaration(hovering, index),
        },
        .folder => |folder| {
            try page.start_code(.kreate);
            try page.writer().writeAll("folder ");
            try write_folders(page.writer(), tree, folder);
            try page.end_code();
        },
        .data_file => |data_file| {
            const file = tree.data_files[data_file];
            try page.start_code(.kreate);
            try page.writer().writeAll("data ");
            if (file.folder != 0) {
                try write_folders(page.writer(), tree, file.folder);
                try page.writer().writeByte('.');
            }
            try page.writer().writeAll(tree.strings.get(file.name));
            try page.end_code();
            const schema = &hovering.story.linking.documents.reads[data_file].?.schema;
            try hover_in_data.write_docs(page, schema, schema.root_doc);
            try hover_in_data.write_marker(page, schema, schema.root_marker);
        },
        .answer => |answer| try hover_in_script.write_answer(hovering, answer),
        .value => |value| try hover_in_data.write_value(hovering, value),
        .member => |member| {
            try hover_in_data.write_member(page, &member.schema, member.index);
        },
        .data_type => |found| {
            try hover_in_data.write_data_type(page, &found.schema, found.index);
        },
    }
}

/// The path of a folder below the root, its names joined by `.`.
fn write_folders(
    writer: *Writer,
    tree: *const Tree,
    folder: u32,
) Writer.Error!void {
    assert(folder > 0);
    // A folder's path is the disk's, with a `/` between its names.
    for (tree.folders[folder].path) |byte| {
        try writer.writeByte(if (byte == '/') '.' else byte);
    }
}

/// A declaration's full path, to print.
pub fn path_of(tree: *const Tree, declaration: u32) std.fmt.Alt(PathOf, PathOf.write_path) {
    assert(declaration < tree.declarations.len);
    return .{ .data = .{ .tree = tree, .declaration = declaration } };
}

const PathOf = struct {
    tree: *const Tree,
    declaration: u32,

    fn write_path(path: PathOf, writer: *Writer) Writer.Error!void {
        const names_of: compiler.story_state_keys.Path = .of(path.tree, path.declaration);
        try names_of.write(path.tree, writer);
    }
};
