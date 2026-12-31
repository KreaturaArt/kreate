//! What else is to do after a rename (spec §11.5.8): saves, the game and the lock file know a
//! thing by its name, and none of them is a file of the story that the rename edits.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const hovers = @import("hovers.zig");
const names = @import("names.zig");
const names_in_script = @import("names_in_script.zig");
const ranges = @import("ranges.zig");
const references = @import("references.zig");

const story_tree = compiler.story_tree;
const Allocator = std.mem.Allocator;
const Story = names.Story;
const Target = references.Target;
const Tree = story_tree.Tree;
const Writer = std.Io.Writer;

/// What to tell whoever renamed `target`, which `story` still has by its old name; null when
/// nothing outside the story's files knows it.
pub fn of(arena: Allocator, story: *const Story, target: Target) Allocator.Error!?[]const u8 {
    var text: Writer.Allocating = .init(arena);
    write(story, target, &text.writer) catch return error.OutOfMemory;
    return if (text.written().len > 0) text.written() else null;
}

fn write(story: *const Story, target: Target, writer: *Writer) Writer.Error!void {
    const tree = &story.linking.tree;
    if (target == .declaration) try write_saves(tree, target.declaration, writer);
    if (is_bound(story, target)) {
        const has_saves = writer.end > 0;
        if (has_saves) try writer.writeAll("; and ");
        const is_certain = target == .declaration and is_extern(story, target.declaration);
        try writer.print("the host {s} '{s}' by its name: ", .{
            if (is_certain) "binds" else "may bind", references.spelling_of(story, target),
        });
        try writer.writeAll("update it, and run 'kreate bind --zig'");
    }
    if (is_keyed_by(story, target)) try write_unseen(story, target, writer);
}

/// Whether a key of `@field` may find `target`: a field, an entry or an item.
fn is_keyed_by(story: *const Story, target: Target) bool {
    return switch (target) {
        .declaration => |index| story.linking.tree.declarations[index].kind == .item,
        .entry, .member => true,
        .folder, .data_file, .data_type => false,
    };
}

/// The first `@field` that has the old name as a key where only the run knows what it steps
/// into: the rename leaves it.
fn write_unseen(story: *const Story, target: Target, writer: *Writer) Writer.Error!void {
    const spelling = references.spelling_of(story, target);
    for (story.imported.units, 0..) |image, unit_index| {
        const unit = story.imported.unit(@intCast(unit_index));
        const file = story.files()[image.file];
        const keys = story.keys_in(@intCast(unit_index)) catch return error.WriteFailed;
        for (keys) |key| {
            if (key.cursor != null or !std.mem.eql(u8, key.name, spelling)) continue;
            const reference = unit.position(unit.references[key.reference].position).offset;
            const span = names_in_script.key_span(&unit, file.bytes, key);
            const start = if (span) |it| it.start else reference;
            const position = ranges.position_of(file.bytes, start, .@"utf-8");
            if (writer.end > 0) try writer.writeAll("; and ");
            return writer.print("'@field' has the key \"{s}\" at {s}:{d}:{d}, where only the " ++
                "run knows what it finds: check it", .{
                spelling, file.path, position.line + 1, position.character + 1,
            });
        }
    }
}

/// What saves made before drop on load (spec §8.1, §8.11).
fn write_saves(tree: *const Tree, index: u32, writer: *Writer) Writer.Error!void {
    const path = hovers.path_of(tree, index);
    const before = "saves made before this rename drop";
    switch (tree.declarations[index].kind) {
        .variable => try writer.print("{s} the value of {f}", .{ before, path }),
        .area => try writer.print("{s} the history of {f} and what is in it", .{ before, path }),
        .cue, .option => try writer.print("{s} the history of {f}", .{ before, path }),
        .item => {
            const name = tree.strings.get(tree.declarations[index].name);
            try writer.print("{s} the item .{s} where they hold it", .{ before, name });
        },
        .character => if (has_state(tree, index)) {
            try writer.print("{s} what {f} holds", .{ before, path });
        },
        .@"enum", .function, .routine, .parameter, .prop => {},
        // Neither names anything.
        .actor, .answer => unreachable,
    }
}

/// Whether a character has a variable, or a side cue with its history.
fn has_state(tree: *const Tree, character: u32) bool {
    assert(tree.declarations[character].kind == .character);
    for (tree.declarations) |declaration| {
        if (declaration.scope != character) continue;
        switch (declaration.kind) {
            .variable, .cue, .option => return true,
            else => {},
        }
    }
    return false;
}

/// Whether the game's bindings hold the name (spec §11.3.3).
fn is_bound(story: *const Story, target: Target) bool {
    const tree = &story.linking.tree;
    switch (target) {
        .declaration => |index| {
            const declaration = tree.declarations[index];
            switch (declaration.kind) {
                .@"enum", .item, .area, .character, .prop => return true,
                // An event or `start` sets it in the area that it enters.
                .variable => {
                    if (declaration.scope == story_tree.none) return false;
                    return tree.declarations[declaration.scope].kind == .area;
                },
                .function, .routine => return is_extern(story, index),
                .parameter, .cue, .option => return false,
                .actor, .answer => unreachable,
            }
        },
        .entry => return true,
        // A tool file is read by the tools.
        .member, .data_type => |part| {
            for (tree.data_files) |data_file| if (data_file.schema == part.file) return true;
            const files = story.files();
            return compiler.story_data.is_enum_schema(files, files[part.file]);
        },
        .folder, .data_file => unreachable,
    }
}

/// Whether a declaration is an extern routine or function.
fn is_extern(story: *const Story, index: u32) bool {
    const tree = &story.linking.tree;
    const declaration = tree.declarations[index];
    if (declaration.kind != .function and declaration.kind != .routine) return false;
    const unit = story.imported.unit(declaration.unit);
    const local = index - tree.unit_declaration_starts[declaration.unit];
    for (unit.tables.functions) |function| {
        if (function.declaration.to_int() == local) return function.flags.@"extern";
    }
    for (unit.tables.routines) |routine| {
        if (routine.declaration.to_int() == local) return routine.flags.@"extern";
    }
    unreachable;
}
