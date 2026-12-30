//! What stands at a place of a linked story's file (spec §11.5.7): the name there, and what it
//! means. names_in_script.zig finds it in a script, names_in_data.zig in a Ziggy file, and
//! names_in_template.zig in a text template there.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const names_in_data = @import("names_in_data.zig");
const names_in_script = @import("names_in_script.zig");
const open_story = @import("open_story.zig");
const ranges = @import("ranges.zig");

const story_resolve = compiler.story_resolve;
const Linking = compiler.story_link.Linking;
const Imported = compiler.story_import.Imported;
const Sink = compiler.story_diagnostics.Sink;
const Schema = kreate_data.schema.Schema;

/// A name in a file's text, and what it means.
pub const Name = struct { span: ranges.Span, meaning: Meaning };

pub const Meaning = union(enum) {
    /// A declaration of the tree.
    declaration: u32,
    /// A folder of the tree.
    folder: u32,
    /// A data file of the tree.
    data_file: u32,
    /// An `on` line's event, which kreate declares.
    answer: Answer,
    /// A value in a data file, or what its schema says of it, where a script's path steps to.
    value: compiler.story_paths.Cursor,
    /// A field or a case that a document fills in, or a text template's slot.
    member: Member,
    /// A struct that holds a text template's slots.
    slots: Member,
};

/// An `on` line: its record in its unit's table.
pub const Answer = struct { unit: u32, record: u32, event: story_resolve.Event };

/// A member or a declaration of a schema.
pub const Member = struct {
    /// The schema's file, in the listing.
    file: u32,
    schema: Schema,
    index: u32,
};

/// A story that linked, and what is needed to look into it.
pub const Story = struct {
    imported: *const Imported,
    linking: *const Linking,
    /// Memory for the answer.
    arena: std.mem.Allocator,
    /// Takes nothing, as the story linked.
    sink: *Sink,

    pub fn of(link: *const open_story.Link, arena: std.mem.Allocator, sink: *Sink) Story {
        assert(link.worked());
        return .{
            .imported = &link.imported,
            .linking = &link.linking.?,
            .arena = arena,
            .sink = sink,
        };
    }

    pub fn files(story: *const Story) []const compiler.story_files.File {
        return story.imported.listing.files;
    }

    /// To follow a path into data.
    pub fn paths(story: *const Story) compiler.story_paths.Followed {
        const linking = story.linking;
        assert(linking.types.len == linking.tree.declarations.len);
        return .{
            .imported = story.imported,
            .tree = &linking.tree,
            .resolved = &linking.resolved,
            .facts = linking.facts,
            .documents = &linking.documents,
            .types = linking.types,
            .sink = story.sink,
        };
    }
};

/// The name at byte `offset` of the story's file at index `file`, whose end counts as in it.
pub fn name_at(story: *const Story, file: u32, offset: u32) ?Name {
    const found = story.files()[file];
    assert(offset <= found.bytes.len);
    const name = switch (found.kind) {
        .script => names_in_script.find(story, file, offset),
        .document => names_in_data.find_in_document(story, file, offset),
        .schema => names_in_data.find_in_schema(story, file, offset),
    } orelse return null;
    assert(name.span.start <= offset and offset <= name.span.end);
    assert(name.span.end <= found.bytes.len);
    return name;
}

pub fn meaning_of(target: compiler.story_tree.Target) Meaning {
    return switch (target.kind) {
        .declaration => .{ .declaration = target.index },
        .folder => .{ .folder = target.index },
        .data_file => .{ .data_file = target.index },
    };
}
