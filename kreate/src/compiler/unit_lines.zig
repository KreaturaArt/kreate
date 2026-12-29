//! Which line of the lock file (line_lock.zig) each translation unit is (spec §10.2): the live
//! one of the same owner with the same text, of several the first for the first. The link finds
//! a script's lines the same way (story_line_ids.zig); this is for the tools, which also need
//! those of data texts, and all that the lock file keeps of a line.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const line_lock = @import("line_lock.zig");
const translation_units = @import("translation_units.zig");

const Line = line_lock.Line;
const Unit = translation_units.Unit;

const none = std.math.maxInt(u32);

/// The line of each of `units`, or null for one that `lock` doesn't have: `kreate lines` must
/// run again. Both are sorted, an owner's by their places.
pub fn of(
    arena: Allocator,
    units: []const Unit,
    lock: *const line_lock.Lock,
) Allocator.Error![]const ?*const Line {
    assert(std.sort.isSorted(Line, lock.lines, {}, Line.less));
    // The first line of each owner and text that no unit is yet, and after each line the next.
    var first: std.StringHashMapUnmanaged(u32) = .empty;
    const next = try arena.alloc(u32, lock.lines.len);
    for (0..lock.lines.len) |back| {
        const index = lock.lines.len - 1 - back;
        const line = &lock.lines[index];
        if (line.state != .ok) continue;
        const entry = try first.getOrPut(arena, try key_of(arena, line.owner, line.fingerprint));
        next[index] = if (entry.found_existing) entry.value_ptr.* else none;
        entry.value_ptr.* = @intCast(index);
    }
    const lines = try arena.alloc(?*const Line, units.len);
    for (lines, units) |*line, *unit| {
        line.* = null;
        const key = try key_of(arena, unit.owner, unit.fingerprint);
        const free = first.getPtr(key) orelse continue;
        if (free.* == none) continue;
        line.* = &lock.lines[free.*];
        free.* = next[free.*];
    }
    return lines;
}

fn key_of(arena: Allocator, owner: []const u8, fingerprint: u32) Allocator.Error![]const u8 {
    const key = try std.fmt.allocPrint(arena, "{x:0>8} {s}", .{ fingerprint, owner });
    assert(key.len == owner.len + 9);
    return key;
}
