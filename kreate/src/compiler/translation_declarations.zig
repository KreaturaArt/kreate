//! The declarations the engine sees, which the lock file keeps beside the lines (spec
//! §10.2.5): each character and each prop with its handle, and each item of a `.krt` enum
//! whose items the game sends with `happen`. An enum is one once an `on happen` line names it
//! or an item of it. An item of a Ziggy enum is none: the game reads its name from the schema.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const story_cue_table = @import("story_cue_table.zig");
const story_linked = @import("story_linked.zig");
const story_state_keys = @import("story_state_keys.zig");
const story_tree = @import("story_tree.zig");
const unit_tables = @import("unit_tables.zig");

const Linked = story_linked.Linked;
const Place = story_cue_table.Place;
const Table = story_cue_table.Table;
const no_record = unit_tables.no_record;
const none = story_tree.none;

pub const Kind = enum { character, prop, item };

pub const Declaration = struct {
    /// Its path; an item's is `item.Moment.fireworks` (spec §10.1.5).
    path: []const u8,
    kind: Kind,
    /// The Godot group a scene's node is in, "" for an offstage character; for an item its
    /// name, which the game sends.
    handle: []const u8,
    at: Place,
    /// A character's record in the linked story, else `none`.
    character: u32 = none,
};

/// The declarations of `linked`, sorted by path.
pub fn collect(arena: Allocator, linked: *const Linked) Allocator.Error![]const Declaration {
    const tree = &linked.tree;
    const table: Table = .{ .linked = linked };
    var list: std.ArrayList(Declaration) = .empty;
    for (linked.tables.characters, 0..) |character, record| {
        const declaration = character.declaration.to_int();
        const handle = if (character.actor == no_record)
            ""
        else
            tree.strings.get(linked.tables.actors[character.actor].handle);
        try list.append(arena, .{
            .path = try path_of(arena, linked, declaration),
            .kind = .character,
            .handle = handle,
            .at = table.declaration_place(declaration),
            .character = @intCast(record),
        });
    }
    for (linked.tables.actors) |actor| {
        if (actor.character != no_record) continue;
        const declaration = actor.declaration.to_int();
        try list.append(arena, .{
            .path = try path_of(arena, linked, declaration),
            .kind = .prop,
            .handle = tree.strings.get(actor.handle),
            .at = table.declaration_place(declaration),
        });
    }
    const sent = try sent_enums(arena, table);
    for (tree.declarations, 0..) |declaration, index| {
        if (declaration.kind != .item or declaration.origin != .script) continue;
        assert(declaration.scope != none);
        if (!sent[declaration.scope]) continue;
        const name = tree.strings.get(declaration.name);
        const enum_name = tree.strings.get(tree.declarations[declaration.scope].name);
        try list.append(arena, .{
            .path = try std.fmt.allocPrint(arena, "item.{s}.{s}", .{ enum_name, name }),
            .kind = .item,
            .handle = name,
            .at = table.declaration_place(@intCast(index)),
        });
    }
    assert(list.items.len <= tree.declarations.len);
    std.mem.sort(Declaration, list.items, {}, path_less);
    return list.items;
}

/// Which declarations are enums that an `on happen` line names, or an item of.
fn sent_enums(arena: Allocator, table: Table) Allocator.Error![]const bool {
    const declarations = table.linked.tree.declarations;
    const sent = try arena.alloc(bool, declarations.len);
    @memset(sent, false);
    for (0..table.answers_count()) |record| {
        const answer = table.answer(@intCast(record));
        if (answer.event != .happen) continue;
        const key = answer.key orelse continue;
        switch (key.kind) {
            .item => sent[declarations[key.index].scope] = true,
            .@"enum" => sent[key.index] = true,
            else => {},
        }
    }
    return sent;
}

fn path_of(
    arena: Allocator,
    linked: *const Linked,
    declaration: u32,
) Allocator.Error![]const u8 {
    var buffer: [story_state_keys.Path.bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // A path fits the longest one's bytes.
    story_cue_table.write_path(linked, &writer, declaration) catch unreachable;
    assert(writer.buffered().len > 0);
    return arena.dupe(u8, writer.buffered());
}

fn path_less(_: void, left: Declaration, right: Declaration) bool {
    return std.mem.lessThan(u8, left.path, right.path);
}
