//! What a translated line's code reads, beside the line it translates (spec §10.1.6.4): a
//! value may be replaced by another that reads the same names and changes nothing, so the
//! translation reads no variable, parameter, history or extern function that the line
//! doesn't. The condition of an `if` may read anything, but it may not draw a random number
//! or print a variation that the line doesn't: those change the run, and then a story would
//! go another way in another language.
//!
//! What a function reads counts as read by whoever calls it. Data and items are free: they
//! are how a language's own functions find a word's form.
//!
//! A value may go, but not a number: it is what the line tells the reader.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const core = @import("core");
const line_heads = @import("line_heads.zig");
const linked_types = @import("linked_types.zig");
const story_linked = @import("story_linked.zig");
const story_reach = @import("story_reach.zig");
const translated_text = @import("translated_text.zig");
const unit_builtins = @import("unit_builtins.zig");
const unit_instructions = @import("unit_instructions.zig");
const unit_tables = @import("unit_tables.zig");

const CodeRange = unit_tables.CodeRange;
const Head = line_heads.Head;
const Linked = story_linked.Linked;
const MessagePiece = unit_tables.MessagePiece;
const Opcode = unit_instructions.Opcode;
const Target = core.code.Target;

/// One thing that code reads.
const Read = struct {
    what: enum { state, builtin, variation },
    /// A `Target`, a built-in's id, or a message.
    index: u32,

    /// Whether reading it changes the run.
    fn is_change(read: Read) bool {
        return switch (read.what) {
            .state => false,
            .variation => true,
            .builtin => is_random[read.index],
        };
    }
};

const is_random: [unit_builtins.builtins.len]bool = ids: {
    var result: [unit_builtins.builtins.len]bool = @splat(false);
    for ([_][]const u8{ "@random", "@random_item" }) |name| {
        result[unit_builtins.ids.get(name).?] = true;
    }
    break :ids result;
};

/// What the check of one line found.
pub const Found = struct {
    /// The rule it breaks, or null.
    fault: ?[]const u8 = null,
    /// The values of the line that neither stand in the translation nor are replaced there,
    /// none of them known to be a number.
    dropped: []const []const u8 = &.{},
};

pub const Pair = struct {
    /// The line's message, the same in both stories, and its inline logic in each.
    message: u32,
    source: []const Head,
    translation: []const Head,
};

/// Compares the reads of lines in `source`, the story, and in `translated`, the same with its
/// lines translated. The functions they call are read in `source`: each line is checked by
/// itself.
pub const Comparison = struct {
    arena: Allocator,
    source: *const Linked,
    translated: *const Linked,
    /// The functions a walk has visited, by their records: `walk` for this one.
    visited: []u32,
    walk: u32 = 0,

    pub fn init(
        arena: Allocator,
        source: *const Linked,
        translated: *const Linked,
    ) Allocator.Error!Comparison {
        assert(source.tables.messages.len == translated.tables.messages.len);
        assert(source.tree.declarations.len == translated.tree.declarations.len);
        const visited = try arena.alloc(u32, source.tables.functions.len);
        @memset(visited, 0);
        return .{
            .arena = arena,
            .source = source,
            .translated = translated,
            .visited = visited,
        };
    }

    pub fn compare(comparison: *Comparison, pair: *const Pair) Allocator.Error!Found {
        const arena = comparison.arena;
        const message = pair.message;
        const codes = try comparison.codes_of(comparison.source, message, pair.source);
        const source = try comparison.reads_of(comparison.source, codes);
        const own_codes = try comparison.codes_of(comparison.translated, message, pair.translation);
        const own = try comparison.reads_of(comparison.translated, own_codes);
        const known = try std.mem.concat(arena, Read, source);
        for (pair.translation, own) |*head, reads| {
            for (reads) |read| {
                if (has_read(known, read)) continue;
                if (head.is_condition() and !read.is_change()) continue;
                return .{ .fault = try comparison.fault_of(message, head, read) };
            }
        }
        var dropped: std.ArrayList([]const u8) = .empty;
        for (pair.source, source, codes) |*head, reads, code| {
            if (!is_value(head) or has_head(pair.translation, head)) continue;
            const is_replaced = for (pair.translation, own) |*other, other_reads| {
                if (!is_value(other) or has_head(pair.source, other)) continue;
                if (has_all(other_reads, reads)) break true;
            } else false;
            if (is_replaced) continue;
            // The function or routine that holds the line, whose parameters it may name.
            const callable = comparison.source.tables.messages[message].owner.to_int();
            const the_type = try linked_types.type_of(arena, comparison.source, callable, code);
            if (the_type.is_number()) {
                const format = translated_text.number_dropped;
                return .{ .fault = try std.fmt.allocPrint(arena, format, .{head.code}) };
            }
            try dropped.append(arena, head.code);
        }
        return .{ .dropped = dropped.items };
    }

    /// The code of each of `heads`, those of `message` in `linked`.
    fn codes_of(
        comparison: *const Comparison,
        linked: *const Linked,
        message: u32,
        heads: []const Head,
    ) Allocator.Error![]const CodeRange {
        const codes = try comparison.arena.alloc(CodeRange, heads.len);
        var count: u32 = 0;
        for (pieces_of(linked, message)) |*piece| {
            switch (piece.kind_of()) {
                .text, .separator, .close, .glue => continue,
                .value, .form_if, .form_builtin => {},
                // The story linked.
                .broken => unreachable,
            }
            codes[count] = piece.code;
            count += 1;
        }
        assert(count == heads.len);
        return codes;
    }

    /// What each of `codes`, of `linked`, reads.
    fn reads_of(
        comparison: *Comparison,
        linked: *const Linked,
        codes: []const CodeRange,
    ) Allocator.Error![]const []const Read {
        const reads = try comparison.arena.alloc([]const Read, codes.len);
        for (reads, codes) |*read, code| read.* = try comparison.walk_code(linked, code);
        return reads;
    }

    const Frame = struct { linked: *const Linked, code: CodeRange, in_function: bool };

    fn walk_code(
        comparison: *Comparison,
        linked: *const Linked,
        code: CodeRange,
    ) Allocator.Error![]const Read {
        const arena = comparison.arena;
        comparison.walk += 1;
        var reads: std.ArrayList(Read) = .empty;
        var frames: std.ArrayList(Frame) = .empty;
        try frames.append(arena, .{ .linked = linked, .code = code, .in_function = false });
        while (frames.pop()) |frame| {
            const tables = &frame.linked.tables;
            const range = frame.code;
            const opcodes = tables.code_opcodes[range.start..][0..range.count];
            const operands = tables.code_operands[range.start..][0..range.count];
            for (opcodes, operands) |byte, operand| {
                const opcode: Opcode = @fromBackingInt(@intCast(byte));
                const maybe_read = try comparison.step(frame, opcode, operand, &frames);
                const read = maybe_read orelse continue;
                if (!has_read(reads.items, read)) try reads.append(arena, read);
            }
        }
        return reads.items;
    }

    /// What one instruction reads. The code it leads to is added to `frames`.
    fn step(
        comparison: *Comparison,
        frame: Frame,
        opcode: Opcode,
        operand: u32,
        frames: *std.ArrayList(Frame),
    ) Allocator.Error!?Read {
        switch (opcode) {
            .load, .call, .reference => {
                const named: Target = @bitCast(operand);
                const target = if (named.kind == .path)
                    frame.linked.paths[named.index].start
                else
                    named;
                const read: Read = .{ .what = .state, .index = @bitCast(target) };
                switch (target.kind) {
                    .variable, .cue, .option, .area, .folder => return read,
                    // A function's own is what it was called with.
                    .parameter => return if (frame.in_function) null else read,
                    .function => {},
                    else => return null,
                }
                const function = comparison.source.tables.functions[target.index];
                if (function.flags.@"extern") return read;
                try comparison.visit(target.index, frames);
                return null;
            },
            .builtin => {
                const call: unit_instructions.BuiltinCall = @bitCast(operand);
                if (!story_reach.run_builtins[call.builtin]) return null;
                return .{ .what = .builtin, .index = call.builtin };
            },
            .message => {
                var has_variation = false;
                for (pieces_of(frame.linked, operand)) |*piece| {
                    if (piece.site != unit_tables.no_record) has_variation = true;
                    if (piece.code.count == 0) continue;
                    var slot = frame;
                    slot.code = piece.code;
                    try frames.append(comparison.arena, slot);
                }
                return if (has_variation) .{ .what = .variation, .index = operand } else null;
            },
            else => return null,
        }
    }

    /// Adds the code of function `record`, once a walk.
    fn visit(
        comparison: *Comparison,
        record: u32,
        frames: *std.ArrayList(Frame),
    ) Allocator.Error!void {
        assert(comparison.walk > 0);
        if (comparison.visited[record] == comparison.walk) return;
        comparison.visited[record] = comparison.walk;
        const linked = comparison.source;
        const function = linked.tables.functions[record];
        const arms = linked.tables.arms[function.arms.start..][0..function.arms.count];
        const arena = comparison.arena;
        const value = function.value;
        try frames.append(arena, .{ .linked = linked, .code = value, .in_function = true });
        for (arms) |arm| {
            for ([_]CodeRange{ arm.condition, arm.value }) |code| {
                try frames.append(arena, .{ .linked = linked, .code = code, .in_function = true });
            }
        }
    }

    /// `'{akk(day)}' reads the variable 'day', and the text doesn't`.
    fn fault_of(
        comparison: *const Comparison,
        message: u32,
        head: *const Head,
        read: Read,
    ) Allocator.Error![]const u8 {
        const arena = comparison.arena;
        const linked = comparison.source;
        const tables = &linked.tables;
        const verb, const name = switch (read.what) {
            .variation => .{ "prints a variation, which counts how often", "" },
            .builtin => .{ "uses", unit_builtins.builtins[read.index].name },
            .state => state: {
                const target: Target = @bitCast(read.index);
                if (target.kind == .folder) break :state .{ "reads the history of", "a folder" };
                const verb, const declaration = switch (target.kind) {
                    .variable => .{
                        "reads the variable",
                        tables.variables[target.index].declaration.to_int(),
                    },
                    .function => .{
                        "calls the extern function",
                        tables.functions[target.index].declaration.to_int(),
                    },
                    // Its function or routine holds the line, and its parameters follow it.
                    .parameter => .{
                        "reads",
                        tables.messages[message].owner.to_int() + 1 + target.index,
                    },
                    else => .{ "reads the history of", history_of(tables, target) },
                };
                const found = linked.tree.declarations[declaration];
                break :state .{ verb, linked.tree.strings.get(found.name) };
            },
        };
        assert(verb.len > 0);
        const quote = if (name.len == 0) "" else " '";
        return std.fmt.allocPrint(arena, "'{f}' {s}{s}{s}{s}, and the text doesn't", .{
            head.*, verb, quote, name, if (name.len == 0) "" else "'",
        });
    }
};

/// The declaration of the cue, option or area `target`.
fn history_of(tables: *const unit_tables.Tables, target: Target) u32 {
    return switch (target.kind) {
        .cue => tables.cues[target.index].declaration.to_int(),
        .option => tables.options[target.index].declaration.to_int(),
        .area => tables.areas[target.index].declaration.to_int(),
        else => unreachable,
    };
}

fn pieces_of(linked: *const Linked, message: u32) []const MessagePiece {
    const range = linked.tables.messages[message].pieces;
    return linked.tables.message_pieces[range.start..][0..range.count];
}

/// Whether `head` prints a value; a pause is checked by its words.
fn is_value(head: *const Head) bool {
    return !head.is_form and head.name.len == 0;
}

fn has_head(heads: []const Head, wanted: *const Head) bool {
    for (heads) |*head| {
        if (is_value(head) and std.mem.eql(u8, head.code, wanted.code)) return true;
    }
    return false;
}

fn has_read(reads: []const Read, wanted: Read) bool {
    for (reads) |read| {
        if (read.what == wanted.what and read.index == wanted.index) return true;
    }
    return false;
}

fn has_all(reads: []const Read, wanted: []const Read) bool {
    for (wanted) |read| {
        if (!has_read(reads, read)) return false;
    }
    return true;
}
