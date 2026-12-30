//! The fields and entries of data that may go on a script's path (candidates.zig): what a
//! struct's schema declares and a story can read, and the keys that a map's document has.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const core = @import("core");
const kreate_data = @import("kreate_data");
const candidates_module = @import("candidates.zig");

const story_paths = compiler.story_paths;
const Allocator = std.mem.Allocator;
const Candidates = candidates_module.Candidates;
const Steps = candidates_module.Steps;
const Target = compiler.story_tree.Target;
const write_name = candidates_module.write_name;

const no_node = kreate_data.document.none;
const none = compiler.story_tree.none;

/// Adds the fields or the entries of what `target` and the `steps` after it stand for.
pub fn add_fields(
    candidates: *Candidates,
    target: Target,
    steps: *Steps,
    buffer: []u8,
) Allocator.Error!void {
    const names = candidates.names;
    // Nothing else reads data.
    if (names != .value and names != .any) return;
    const paths = candidates.story.paths();
    var cursor = paths.cursor_of(target) orelse return;
    for (0..steps.path.len + 1) |_| {
        // The cursor's name is only told of errors, so it may go.
        const name = steps.next(buffer) orelse break;
        cursor = paths.cursor_in(cursor, name) orelse return;
    } else unreachable;
    const holder = paths.entered(cursor) orelse return;
    const read = &paths.documents.reads[holder.data_file].?;
    const expected = read.schema.types[holder.type];
    switch (expected.tag) {
        .named => try add_members(candidates, holder, expected.child),
        .map => try add_entries(candidates, holder, expected.child),
        .slice, .any, .bytes, .int, .float, .bool => {},
    }
}

fn add_members(
    candidates: *Candidates,
    holder: story_paths.Cursor,
    declaration: u32,
) Allocator.Error!void {
    const story = candidates.story;
    const read = &story.linking.documents.reads[holder.data_file].?;
    const schema = &read.schema;
    if (schema.declarations[declaration].kind == .@"union") return;
    const first = schema.declarations[declaration].first_member;
    for (schema.members_of(declaration), first..) |member, position| {
        const index: u32 = @intCast(position);
        // What a story can't read is no value of it.
        if (story_paths.no_value(schema, member.type, member.marker) != null) continue;
        const name = schema.member_name(index);
        try candidates.add(.{
            .label = try write_name(story.arena, name),
            .kind = .Field,
            .detail = schema.type_text(member.type),
            .rank = .inside,
            .meaning = .{ .value = .{
                .data_file = holder.data_file,
                .type = member.type,
                .node = story_paths.field_value(&read.document, holder.node, name),
                .member = index,
            } },
        });
    }
}

/// The entries of a map, which only its document has.
fn add_entries(
    candidates: *Candidates,
    holder: story_paths.Cursor,
    entry_type: u32,
) Allocator.Error!void {
    const story = candidates.story;
    const read = &story.linking.documents.reads[holder.data_file].?;
    const document = &read.document;
    if (holder.node == no_node) return;
    var entry = document.node(holder.node).first_child;
    for (0..document.node(holder.node).child_count) |_| {
        const key = document.text(entry);
        var buffer: [core.limits.text_value_bytes_max]u8 = undefined;
        // The check decoded it.
        const name = kreate_data.values.decode_string(.string_escaped, key, &buffer) catch
            unreachable;
        try candidates.add(.{
            .label = try write_name(story.arena, try story.arena.dupe(u8, name)),
            .kind = .Value,
            .detail = read.schema.type_text(entry_type),
            .rank = .inside,
            .meaning = .{ .value = .{
                .data_file = holder.data_file,
                .type = entry_type,
                .node = document.value(entry),
                .member = none,
            } },
        });
        entry = document.node(entry).next_sibling;
    }
    assert(entry == no_node);
}
