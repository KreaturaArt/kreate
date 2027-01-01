//! What a story that plays holds (spec §11.6.3): each variable, what each extern function without
//! inputs gives, and how often each area, cue and named option played. A link has the list of
//! them, which stays as it is, and a take what the last turn changed.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const boundary = @import("../boundary.zig");
const board = @import("board.zig");
const Asks = @import("asks.zig").Asks;
const Link = @import("stage.zig").Link;
const Sheet = @import("tray.zig").Sheet;
const path_bytes_max = @import("desk.zig").path_bytes_max;

const Allocator = std.mem.Allocator;
const Fact = boundary.Fact;
const FactKind = boundary.FactKind;
const Linked = kreate.Linked;
const Rows = Sheet(boundary.PlayRow);
const Story = kreate.Story;
const Table = kreate.cue_table.Table;
const Writer = std.Io.Writer;

/// What the facts of a story may take of a scene's memory: what goes beyond isn't listed.
const facts_bytes_max: u32 = 1024 * 1024;
/// Longer values are cut.
const value_bytes_max: u32 = 1024;

/// What a link knows of a fact.
pub const Known = struct {
    kind: FactKind,
    /// The variable's, the function's, the area's, the cue's or the option's.
    record: u32,
    /// As the console's `set` and `seen` have it.
    path: []const u8,
    type: []const u8,
    /// The level that has it, or empty.
    level: []const u8,
    keeping: boundary.Keeping,
    place: kreate.page.Place,
};

/// The facts of the story of `linking`, in the order of its files.
pub fn list(arena: Allocator, linking: *const kreate.Linking) Allocator.Error![]const Known {
    const linked = linking.linked.?;
    const tree = &linked.tree;
    const records = try arena.alloc(u32, tree.declarations.len);
    @memset(records, std.math.maxInt(u32));
    const tables = &linked.tables;
    inline for (.{ "variables", "functions", "areas", "cues", "options" }) |name| {
        for (@field(tables, name), 0..) |*record, index| {
            // An option without a name has no declaration.
            if (record.declaration.is_none()) continue;
            records[record.declaration.to_int()] = @intCast(index);
        }
    }
    var facts: std.ArrayList(Known) = .empty;
    for (tree.declarations, 0..) |*declaration, index| {
        const kind: FactKind = switch (declaration.kind) {
            .variable => .variable,
            .function => .function,
            .area => .area,
            .cue => .cue,
            .option => .option,
            else => continue,
        };
        const record = records[index];
        if (kind == .function) {
            const flags = tables.functions[record].flags;
            if (!flags.@"extern" or flags.inputs) continue;
        }
        const number: u32 = @intCast(index);
        const level = kreate.answer_calls.level_of(linked, declaration.file) orelse "";
        const is_of_visit = declaration.scope != std.math.maxInt(u32) and
            tree.declarations[declaration.scope].kind == .area;
        try facts.append(arena, .{
            .kind = kind,
            .record = record,
            .path = try path_of(arena, linked, number),
            .type = if (kind.has_value()) try type_of(arena, linking, number) else "",
            .level = level,
            .keeping = if (kind == .variable and is_of_visit)
                .visit
            else if (level.len > 0) .level else .story,
            .place = (Table{ .linked = linked }).declaration_place(number),
        });
    }
    return facts.items;
}

fn path_of(arena: Allocator, linked: *const Linked, declaration: u32) Allocator.Error![]const u8 {
    var text: Writer.Allocating = .init(arena);
    kreate.answer_calls.write_path(linked, &text.writer, declaration) catch
        return error.OutOfMemory;
    return text.written();
}

/// Empty for what the link doesn't know.
fn type_of(
    arena: Allocator,
    linking: *const kreate.Linking,
    declaration: u32,
) Allocator.Error![]const u8 {
    const found = linking.types[declaration];
    if (found.kind == .unknown) return "";
    var text: Writer.Allocating = .init(arena);
    kreate.write_type(&text.writer, &linking.linked.?.tree, found) catch return error.OutOfMemory;
    return text.written();
}

/// What the last turn of a take changed.
pub const Changes = struct {
    /// Of each fact's value, before the turn that is done.
    hashes: []u64,
    is_changed: []bool,

    pub fn init(arena: Allocator, count: usize) Allocator.Error!Changes {
        const changes: Changes = .{
            .hashes = try arena.alloc(u64, count),
            .is_changed = try arena.alloc(bool, count),
        };
        @memset(changes.is_changed, false);
        return changes;
    }

    /// Before what may be a turn.
    pub fn remember(changes: *Changes, facts: []const Known, story: *const Story) void {
        assert(facts.len == changes.hashes.len);
        for (changes.hashes, facts) |*hash, *fact| hash.* = hash_of(fact, story);
    }

    /// After it. What came to nothing, such as a command that is refused, leaves the marks.
    pub fn compare(changes: *Changes, facts: []const Known, story: *const Story) void {
        assert(facts.len == changes.hashes.len);
        for (changes.hashes, facts) |hash, *fact| {
            if (hash != hash_of(fact, story)) break;
        } else return;
        for (changes.hashes, changes.is_changed, facts) |hash, *is_changed, *fact| {
            is_changed.* = hash != hash_of(fact, story);
        }
    }

    fn hash_of(fact: *const Known, story: *const Story) u64 {
        // What a function gives is the host's.
        if (fact.kind == .function) return 0;
        var buffer: [value_bytes_max]u8 = undefined;
        var text: Writer = .fixed(&buffer);
        if (fact.kind == .variable) {
            write_variable(&text, fact, story) catch {};
        } else {
            text.print("{d}", .{count_of(fact, story)}) catch unreachable;
        }
        return boundary.hash_of(text.buffered());
    }
};

/// The facts of the story of `link` as `story`, which plays it, has them.
pub fn show(
    rows: *Rows,
    link: *const Link,
    changes: *const Changes,
    asks: *Asks,
    story: *const Story,
    root: []const u8,
) error{NoRoom}!boundary.Facts {
    const count: u32 = @intCast(@min(link.facts.len, facts_bytes_max / @sizeOf(Fact)));
    const facts = try rows.reserve_list(Fact, count);
    const end = rows.bytes_start;
    for (facts, link.facts[0..count], 0..) |*fact, *known, index| {
        if (end - rows.bytes_start > facts_bytes_max) {
            return .{ .first = facts.ptr, .len = index };
        }
        const spot = link.spot_of(known.place);
        fact.* = .{
            .path = try rows.copy(known.path),
            .level = try rows.copy(known.level),
            .type = try rows.copy(known.type),
            .line = spot.line,
            .column = spot.column,
            .kind = known.kind,
            .keeping = known.keeping,
            .is_changed = changes.is_changed[index],
        };
        var path_buffer: [2 * path_bytes_max]u8 = undefined;
        const path = board.join(&path_buffer, root, spot.path) orelse "";
        fact.file = try rows.copy_path(path);
        var buffer: [value_bytes_max]u8 = undefined;
        var text: Writer = .fixed(&buffer);
        // A long one is cut.
        switch (known.kind) {
            .variable => write_variable(&text, known, story) catch {},
            .function => asks.write_function(&text, known.record, story) catch {},
            .area, .cue, .option => fact.count = count_of(known, story),
        }
        fact.value = try rows.copy(cut(text.buffered()));
    }
    return .{ .first = facts.ptr, .len = facts.len };
}

/// The value as the console's `set` takes it, or nothing for an area's before its first visit.
fn write_variable(out: *Writer, fact: *const Known, story: *const Story) Writer.Error!void {
    assert(fact.kind == .variable);
    var words: [1024]u64 = undefined;
    var heap: kreate.Heap = .{ .words = &words };
    const value = story.state.read(fact.record, &heap) catch return out.writeAll("…");
    if (value) |held| try kreate.expressions.write_value(story, out, held, &heap);
}

/// How often it played.
fn count_of(fact: *const Known, story: *const Story) u32 {
    const state = &story.state;
    return switch (fact.kind) {
        .variable, .function => unreachable,
        .area => state.areas[fact.record].visits,
        .cue => state.cues[fact.record].count,
        .option => state.options[fact.record].count,
    };
}

/// `text` without a part of a letter at its end.
pub fn cut(text: []const u8) []const u8 {
    if (std.unicode.utf8ValidateSlice(text)) return text;
    for (1..@min(4, text.len + 1)) |count| {
        const shorter = text[0 .. text.len - count];
        if (std.unicode.utf8ValidateSlice(shorter)) return shorter;
    }
    return "";
}
