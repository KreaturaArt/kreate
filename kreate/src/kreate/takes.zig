//! The voice take of a printed line (spec §10.4): which recording has the words that the line
//! has now. It is the line's ID, and for each choice of its inline logic that the line came to,
//! in order, the choice's number as written, from 1, or 0 where none printed; and for a value
//! that hangs on one item, `{card.name}`, the item's name: `K7Q2M.owl.2`. An item that two
//! values hang on is named once.
//!
//! A line that prints any other value has no take: nobody records every number. `kreate voice`
//! puts the same lines together with every choice (voice.zig), so its list has these names.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const compiler = @import("compiler");

const limits = core.limits;
const unit_tables = compiler.unit.unit_tables;
const CodeRange = unit_tables.CodeRange;
const Linked = compiler.story_linked.Linked;
const MessagePiece = unit_tables.MessagePiece;
const Opcode = core.code.Opcode;
const Target = core.code.Target;

/// Of what follows the line ID. A line whose choices need more has no take.
pub const bytes_max = 128;

/// The items that a line's take names, at most.
pub const items_max = 8;

pub const Take = struct {
    buffer: [bytes_max]u8 = undefined,
    count: u32 = 0,
    targets: [items_max]Target = undefined,
    targets_count: u32 = 0,
    /// Whether the line has none.
    is_free: bool = false,

    /// What follows the line ID, or null when the line has no take.
    pub fn suffix(take: *const Take) ?[]const u8 {
        return if (take.is_free) null else take.buffer[0..take.count];
    }

    /// A form of `choices` choices printed the one at `chosen`, or none, past them.
    pub fn add_choice(take: *Take, chosen: u32, choices: u32) void {
        assert(choices > 0);
        take.print(".{d}", .{if (chosen < choices) chosen + 1 else 0});
    }

    /// A value printed what hangs on the item `name`, which `target` holds.
    pub fn add_item(take: *Take, target: Target, name: []const u8) void {
        assert(name.len > 0);
        if (take.has_item(target)) return;
        if (take.targets_count == take.targets.len) return take.set_free();
        take.targets[take.targets_count] = target;
        take.targets_count += 1;
        take.print(".{s}", .{name});
    }

    pub fn has_item(take: *const Take, target: Target) bool {
        return for (take.targets[0..take.targets_count]) |named| {
            if (named == target) break true;
        } else false;
    }

    pub fn set_free(take: *Take) void {
        take.is_free = true;
    }

    fn print(take: *Take, comptime format: []const u8, arguments: anytype) void {
        const written = std.fmt.bufPrint(take.buffer[take.count..], format, arguments) catch
            return take.set_free();
        take.count += @intCast(written.len);
    }
};

/// What a value that a line prints hangs on.
pub const Kind = union(enum) {
    /// Nothing that changes: `{cards.moth.name}`.
    constant,
    /// What this variable or parameter holds, which has a take per case if that is an item.
    held: Target,
    /// More than a take can name: a sum, or what a function gives.
    free,
};

/// What the value of the code `code` hangs on.
pub fn kind_of(linked: *const Linked, code: CodeRange) Kind {
    assert(code.count > 0);
    if (code.count > 1) return .free;
    const opcode: Opcode = @fromBackingInt(@intCast(linked.tables.code_opcodes[code.start]));
    switch (opcode) {
        .integer, .decimal, .true, .false, .text => return .constant,
        .load => {},
        else => return .free,
    }
    const target: Target = @bitCast(linked.tables.code_operands[code.start]);
    const start = if (target.kind == .path) linked.paths[target.index].start else target;
    return switch (start.kind) {
        .item, .@"enum", .data_file => .constant,
        .variable, .parameter => .{ .held = start },
        else => .free,
    };
}

/// How many choices the form has that `pieces[place]` opens.
pub fn choices_at(pieces: []const MessagePiece, place: u32) u32 {
    var choices: u32 = 1;
    var depth: u32 = 0;
    for (pieces[place + 1 ..]) |piece| {
        switch (piece.kind_of()) {
            .value, .form_if, .form_builtin => depth += 1,
            .close => {
                if (depth == 0) return choices;
                depth -= 1;
            },
            .separator => choices += @intFromBool(depth == 0),
            .text, .glue, .broken => {},
        }
        assert(depth <= limits.inline_nesting_max);
    }
    // The second scanner closes each form.
    unreachable;
}
