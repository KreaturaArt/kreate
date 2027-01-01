//! What an answer line (spec §8.7) listens for, and the console's command that sends such an
//! event: for an editor, where a person plays the events of a story.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");

const Linked = compiler.story_linked.Linked;
const Path = compiler.story_state_keys.Path;
const Writer = std.Io.Writer;
const cue_table = compiler.story_cue_table;
const none = std.math.maxInt(u32);

/// The longest command.
pub const command_bytes_max = Path.bytes_max + 1024;

/// Whom and what an answer line is about, whether a key says so or the character it is in.
pub const Call = struct {
    event: compiler.story_resolve.Event,
    /// The declaration of a character or a prop, or `none`.
    subject: u32 = none,
    /// The subject's handle; empty for a character that is offstage, or without a subject.
    handle: []const u8 = "",
    /// The declaration of an item, or of an enum for all of its items, or `none`.
    item: u32 = none,

    pub fn of(linked: *const Linked, answer: *const cue_table.Answer) Call {
        const tables = &linked.tables;
        var call: Call = .{ .event = answer.event };
        var character: u32 = none;
        const scope = linked.tree.declarations[answer.declaration].scope;
        if (scope != none) character = for (tables.characters, 0..) |*found, record| {
            if (found.declaration.to_int() == scope) break @intCast(record);
        } else unreachable;
        for ([_]?@TypeOf(answer.key.?){ answer.key, answer.key_item }) |maybe_target| {
            const target = maybe_target orelse continue;
            switch (target.kind) {
                .item, .@"enum" => call.item = target.index,
                .character => character = target.index,
                .actor => {
                    const actor = &tables.actors[target.index];
                    call.subject = actor.declaration.to_int();
                    call.handle = linked.tree.strings.get(actor.handle);
                },
                // A line that links has keys of these kinds only.
                else => unreachable,
            }
        }
        if (character == none) return call;
        const found = &tables.characters[character];
        call.subject = found.declaration.to_int();
        if (found.actor != none) {
            call.handle = linked.tree.strings.get(tables.actors[found.actor].handle);
        }
        return call;
    }

    /// `use(fair.fenn, .herring)`, or `.Gift` for all items of an enum, or no item for a line
    /// that answers any.
    pub fn write_call(call: *const Call, linked: *const Linked, writer: *Writer) Writer.Error!void {
        try writer.print("{t}", .{call.event});
        if (call.subject == none and call.item == none) return;
        try writer.writeAll("(");
        if (call.subject != none) try write_path(linked, writer, call.subject);
        if (call.subject != none and call.item != none) try writer.writeAll(", ");
        if (call.item != none) {
            const name = linked.tree.declarations[call.item].name;
            try writer.print(".{s}", .{linked.tree.strings.get(name)});
        }
        try writer.writeAll(")");
    }

    /// `send use(fair.fenn, .herring)`: for a line that names no item, or an enum, with the first
    /// item that fits, for whoever plays it to change. Null where the story has none.
    pub fn command(
        call: *const Call,
        linked: *const Linked,
        buffer: *[command_bytes_max]u8,
    ) ?[]const u8 {
        var sent = call.*;
        if (call.event == .use or call.event == .happen) {
            sent.item = first_item(linked, call.item);
            if (sent.item == none) return null;
        }
        var writer: Writer = .fixed(buffer);
        writer.writeAll("send ") catch unreachable;
        sent.write_call(linked, &writer) catch unreachable;
        assert(buffer[writer.end - 1] == ')');
        return writer.buffered();
    }
};

/// The level that a scene loads for what is in the script `file`: the folder that it is in, or
/// null for the story's own (§8.9.1).
pub fn level_of(linked: *const Linked, file: u32) ?[]const u8 {
    const path = linked.files[file].path;
    const slash = std.mem.indexOfScalar(u8, path, '/') orelse return null;
    assert(slash > 0);
    return path[0..slash];
}

pub fn write_path(linked: *const Linked, writer: *Writer, declaration: u32) Writer.Error!void {
    const path: Path = .of(&linked.tree, declaration);
    try path.write(&linked.tree, writer);
}

/// `key` itself, if it is an item, or the first of the enum `key`, or of the story for `none`.
fn first_item(linked: *const Linked, key: u32) u32 {
    const declarations = linked.tree.declarations;
    if (key != none and declarations[key].kind == .item) return key;
    for (declarations, 0..) |*declaration, index| {
        if (declaration.kind != .item) continue;
        if (key == none or declaration.scope == key) return @intCast(index);
    }
    return none;
}
