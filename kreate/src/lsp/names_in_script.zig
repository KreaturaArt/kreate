//! The name at a place of a script (names.zig): one it declares, or a step of a path. The link
//! resolved each path to its end; a step before it is what the end stands in.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const names = @import("names.zig");
const ranges = @import("ranges.zig");

const story_tree = compiler.story_tree;
const tokenizer_module = compiler.tokenizer;
const Meaning = names.Meaning;
const Name = names.Name;
const Span = ranges.Span;
const Story = names.Story;
const Target = story_tree.Target;
const Unit = compiler.unit.Unit;

pub fn find(story: *const Story, file: u32, offset: u32) ?Name {
    const unit_index: u32 = for (story.imported.units, 0..) |image, index| {
        if (image.file == file) break @intCast(index);
    } else return null;
    const source = story.files()[file].bytes;
    const unit = story.imported.unit(unit_index);
    assert(unit.source_bytes == source.len);
    if (find_declared(story, unit_index, &unit, source, offset)) |name| return name;
    if (find_answer(story, unit_index, &unit, source, offset)) |name| return name;
    return find_step(story, unit_index, &unit, source, offset);
}

/// The declaration whose name stands at `offset`.
fn find_declared(
    story: *const Story,
    unit_index: u32,
    unit: *const Unit,
    source: []const u8,
    offset: u32,
) ?Name {
    for (unit.declarations, 0..) |declaration, local| {
        // An `on` line is called by its event, which it doesn't declare.
        if (declaration.kind_of() == .answer) continue;
        if (declaration.name == compiler.unit.empty_string) continue;
        const start = unit.position(declaration.position).offset;
        if (start > offset) continue;
        const span = token_at(source, start);
        if (offset > span.end) continue;
        const tree = &story.linking.tree;
        const index = tree.story_declaration(unit_index, @intCast(local));
        return .{ .span = span, .meaning = .{ .declaration = index } };
    }
    return null;
}

/// The `on` line whose `on` or event stands at `offset`.
fn find_answer(
    story: *const Story,
    unit_index: u32,
    unit: *const Unit,
    source: []const u8,
    offset: u32,
) ?Name {
    for (unit.tables.answers, 0..) |answer, record| {
        const local = answer.event.to_int();
        const event = token_at(source, unit.position(unit.references[local].position).offset);
        const before = std.mem.trimEnd(u8, source[0..event.start], " ");
        const has_on = std.mem.endsWith(u8, before, "on");
        // A comment may stand between the two.
        const start: u32 = if (has_on) @intCast(before.len - "on".len) else event.start;
        if (offset < start or offset > event.end) continue;
        const resolution = story.linking.resolved.resolution(unit_index, local);
        assert(resolution.kind == .event);
        return .{ .span = .{ .start = start, .end = event.end }, .meaning = .{ .answer = .{
            .unit = unit_index,
            .record = @intCast(record),
            .event = @fromBackingInt(@intCast(resolution.index)),
        } } };
    }
    return null;
}

/// The step at `offset` of the path that is there.
fn find_step(
    story: *const Story,
    unit_index: u32,
    unit: *const Unit,
    source: []const u8,
    offset: u32,
) ?Name {
    // No path stands in another, so it is the last to start before `offset`.
    var nearest: ?u32 = null;
    var nearest_start: u32 = 0;
    for (unit.references, 0..) |reference, local| {
        const start = unit.position(reference.position).offset;
        if (start > offset or (nearest != null and start < nearest_start)) continue;
        nearest = @intCast(local);
        nearest_start = start;
    }
    const local = nearest orelse return null;
    var start = nearest_start;
    var found: ?struct { step: u32, span: Span } = null;
    for (0..unit.references[local].names_count) |step| {
        const span = token_at(source, start);
        // Where two steps meet, the second is meant.
        if (span.start <= offset and offset <= span.end) {
            found = .{ .step = @intCast(step), .span = span };
        }
        start = span.end;
    }
    const name = found orelse return null;
    const meaning = meaning_of_step(story, unit_index, local, name.step) orelse return null;
    return .{ .span = name.span, .meaning = meaning };
}

/// The next token's bytes from `start` on.
fn token_at(source: []const u8, start: u32) Span {
    var tokenizer: tokenizer_module.Tokenizer = .init_at(source, start);
    const token = tokenizer.next();
    assert(token.tag == .identifier or token.tag == .dot_name or token.tag == .string);
    return .{ .start = token.start, .end = token.end };
}

/// What the name at `step` of unit `unit_index`'s reference `local` means.
fn meaning_of_step(story: *const Story, unit_index: u32, local: u32, step: u32) ?Meaning {
    const linking = story.linking;
    const found = linking.resolved.resolution(unit_index, local);
    if (step >= found.names_taken) {
        const paths: compiler.story_paths.Followed = .{
            .imported = story.imported,
            .tree = &linking.tree,
            .resolved = &linking.resolved,
            .facts = linking.facts,
            .documents = &linking.documents,
            .types = linking.types,
            .sink = story.sink,
        };
        return .{ .value = paths.cursor_after(unit_index, local, step + 1) orelse return null };
    }
    var target: Target = .{
        .index = found.index,
        .kind = switch (found.kind) {
            // A story that linked has none, and `find_answer` found the event of an `on` line.
            .unresolved, .event => unreachable,
            .declaration => .declaration,
            .folder => .folder,
            .data_file => .data_file,
        },
    };
    for (step + 1..found.names_taken) |_| target = outer_of(&linking.tree, target);
    return names.meaning_of(target);
}

/// What the name before the one that found `target` in a path found.
fn outer_of(tree: *const story_tree.Tree, target: Target) Target {
    switch (target.kind) {
        .declaration => {
            const declaration = tree.declarations[target.index];
            if (declaration.scope != story_tree.none) {
                return .{ .kind = .declaration, .index = declaration.scope };
            }
            return .{ .kind = .folder, .index = declaration.folder };
        },
        .data_file => {
            return .{ .kind = .folder, .index = tree.data_files[target.index].folder };
        },
        .folder => {
            assert(target.index > 0);
            return .{ .kind = .folder, .index = tree.folders[target.index].parent };
        },
    }
}
