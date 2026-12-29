//! The owners of the lines a lock file has, as `kreate lines` matches them (line_match.zig):
//! which of an earlier lock file's lines each owner of the story starts from. An owner whose
//! path is there still starts from its own. One whose path is gone moved, if a new owner
//! holds at least half of its lines, by their texts (spec §10.2.3): to the one that holds the
//! most; of several, to the one whose path ends as its own does. Two owners that moved to
//! one give it both their lines.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const limits = @import("core").limits;
const line_lock = @import("line_lock.zig");
const line_match = @import("line_match.zig");
const translation_units = @import("translation_units.zig");

const Line = line_lock.Line;
const Lock = line_lock.Lock;
const Matching = line_match.Matching;
const Old = line_match.Old;
const Unit = translation_units.Unit;
const none = line_match.none;

pub const Range = struct {
    start: u32,
    count: u32,

    pub fn end(range: Range) u32 {
        return range.start + range.count;
    }
};

/// The live lines of one lock file, those of one owner together.
pub const Version = struct {
    olds: []Old,
    /// For each owner of the story, the lines it starts from, in `olds`.
    sequences: []Range,
};

/// The units of each owner: they are sorted by its path.
pub fn unit_owners(arena: Allocator, units: []const Unit) Allocator.Error![]const Range {
    var owners: std.ArrayList(Range) = .empty;
    for (units, 0..) |*unit, index| {
        if (index > 0 and std.mem.eql(u8, units[index - 1].owner, unit.owner)) {
            owners.items[owners.items.len - 1].count += 1;
            continue;
        }
        assert(index == 0 or std.mem.lessThan(u8, units[index - 1].owner, unit.owner));
        try owners.append(arena, .{ .start = @intCast(index), .count = 1 });
    }
    return owners.items;
}

/// The lines of `lock`, and which each of the story's `owners` starts from.
pub fn read_version(
    matching: *Matching,
    owners: []const Range,
    lock: *const Lock,
) Allocator.Error!Version {
    const arena = matching.arena;
    const lines = try live_lines(arena, lock);
    const old_owners = try line_owners(arena, lines);
    // Where each old owner's lines go: an owner of the story, or `none`.
    const targets = try arena.alloc(u32, old_owners.len);
    @memset(targets, none);
    const is_new = try arena.alloc(bool, owners.len);
    find_kept_owners(matching, owners, lines, old_owners, targets, is_new);
    try find_moved_owners(matching, owners, lines, old_owners, targets, is_new);
    const olds = try arena.alloc(Old, lines.len);
    const sequences = try arena.alloc(Range, owners.len);
    for (sequences) |*sequence| sequence.* = .{ .start = 0, .count = 0 };
    for (old_owners, targets) |old_owner, target| {
        if (target != none) sequences[target].count += old_owner.count;
    }
    var start: u32 = 0;
    for (sequences) |*sequence| {
        sequence.start = start;
        start += sequence.count;
        sequence.count = 0;
    }
    assert(start <= olds.len);
    for (old_owners, targets) |old_owner, target| {
        if (target == none) continue;
        const sequence = &sequences[target];
        for (lines[old_owner.start..][0..old_owner.count]) |line| {
            olds[sequence.end()] = .{ .line = line };
            sequence.count += 1;
        }
    }
    return .{ .olds = olds[0..start], .sequences = sequences };
}

/// The live lines, sorted: a file that git merged may be out of order.
fn live_lines(arena: Allocator, lock: *const Lock) Allocator.Error![]const *const Line {
    var lines: std.ArrayList(*const Line) = .empty;
    for (lock.lines) |*line| {
        if (line.state == .ok) try lines.append(arena, line);
    }
    std.mem.sort(*const Line, lines.items, {}, line_less);
    return lines.items;
}

fn line_less(_: void, left: *const Line, right: *const Line) bool {
    return Line.less({}, left.*, right.*);
}

fn line_owners(
    arena: Allocator,
    lines: []const *const Line,
) Allocator.Error![]const Range {
    var owners: std.ArrayList(Range) = .empty;
    for (lines, 0..) |line, index| {
        if (index > 0 and std.mem.eql(u8, lines[index - 1].owner, line.owner)) {
            owners.items[owners.items.len - 1].count += 1;
        } else {
            try owners.append(arena, .{ .start = @intCast(index), .count = 1 });
        }
    }
    return owners.items;
}

/// The owners whose path is still there: both lists are sorted by it.
fn find_kept_owners(
    matching: *const Matching,
    owners: []const Range,
    lines: []const *const Line,
    old_owners: []const Range,
    targets: []u32,
    is_new: []bool,
) void {
    assert(targets.len == old_owners.len and is_new.len == owners.len);
    const units = matching.units.list;
    @memset(is_new, true);
    var old: u32 = 0;
    for (owners, is_new, 0..) |owner, *new, index| {
        const path = units[owner.start].owner;
        while (old < old_owners.len) : (old += 1) {
            switch (std.mem.order(u8, lines[old_owners[old].start].owner, path)) {
                .lt => {},
                .gt => break,
                .eq => {
                    targets[old] = @intCast(index);
                    new.* = false;
                },
            }
        }
    }
}

/// How many units of a new owner have one text.
const Text = struct {
    fingerprint: u32,
    owner: u32,
    count: u32,

    fn less(_: void, left: Text, right: Text) bool {
        if (left.fingerprint != right.fingerprint) return left.fingerprint < right.fingerprint;
        return left.owner < right.owner;
    }
};

/// A new owner that holds lines of the owner that is gone.
const Candidate = struct {
    owner: u32,
    common: u32,
    /// How many names the two paths end with alike.
    names: u32,
    /// Whether another owner moved there already.
    is_taken: bool,

    fn is_better(candidate: Candidate, than: Candidate) bool {
        if (candidate.common != than.common) return candidate.common > than.common;
        if (candidate.names != than.names) return candidate.names > than.names;
        if (candidate.is_taken != than.is_taken) return than.is_taken;
        return candidate.owner < than.owner;
    }
};

fn find_moved_owners(
    matching: *Matching,
    owners: []const Range,
    lines: []const *const Line,
    old_owners: []const Range,
    targets: []u32,
    is_new: []const bool,
) Allocator.Error!void {
    const arena = matching.arena;
    const units = matching.units.list;
    const texts = try new_texts(arena, units, owners, is_new);
    if (texts.len == 0) return;
    assert(targets.len == old_owners.len);
    const commons = try arena.alloc(u32, owners.len);
    @memset(commons, 0);
    const is_taken = try arena.alloc(bool, owners.len);
    @memset(is_taken, false);
    const fingerprints = try arena.alloc(u32, lines.len);
    var touched: std.ArrayList(u32) = .empty;
    for (old_owners, targets) |old_owner, *target| {
        if (target.* != none) continue;
        const own_lines = lines[old_owner.start..][0..old_owner.count];
        const own = fingerprints[0..own_lines.len];
        for (own, own_lines) |*fingerprint, line| fingerprint.* = line.fingerprint;
        std.mem.sort(u32, own, {}, std.sort.asc(u32));
        try count_common(arena, texts, own, commons, &touched);
        const path = own_lines[0].owner;
        var best: ?Candidate = null;
        for (touched.items) |owner| {
            const candidate: Candidate = .{
                .owner = owner,
                .common = commons[owner],
                .names = names_alike(path, units[owners[owner].start].owner),
                .is_taken = is_taken[owner],
            };
            commons[owner] = 0;
            if (2 * @as(u64, candidate.common) < own.len) continue;
            if (best == null or candidate.is_better(best.?)) best = candidate;
        }
        touched.clearRetainingCapacity();
        const found = best orelse continue;
        target.* = found.owner;
        is_taken[found.owner] = true;
        const to = units[owners[found.owner].start].owner;
        try matching.add_move(.{ .from = path, .to = to });
    }
}

/// The texts of the new owners, sorted.
fn new_texts(
    arena: Allocator,
    units: []const Unit,
    owners: []const Range,
    is_new: []const bool,
) Allocator.Error![]const Text {
    var all: std.ArrayList(Text) = .empty;
    for (owners, is_new, 0..) |owner, new, index| {
        if (!new) continue;
        for (units[owner.start..][0..owner.count]) |*unit| {
            try all.append(arena, .{
                .fingerprint = unit.fingerprint,
                .owner = @intCast(index),
                .count = 1,
            });
        }
    }
    assert(all.items.len <= units.len);
    std.mem.sort(Text, all.items, {}, Text.less);
    var count: u32 = 0;
    for (all.items) |text| {
        const last = if (count == 0) null else &all.items[count - 1];
        if (last) |it| {
            if (it.fingerprint == text.fingerprint and it.owner == text.owner) {
                it.count += 1;
                continue;
            }
        }
        all.items[count] = text;
        count += 1;
    }
    return all.items[0..count];
}

/// Adds to `commons` how many of the sorted `fingerprints` each new owner has, and lists the
/// owners with one.
fn count_common(
    arena: Allocator,
    texts: []const Text,
    fingerprints: []const u32,
    commons: []u32,
    touched: *std.ArrayList(u32),
) Allocator.Error!void {
    assert(fingerprints.len > 0 and touched.items.len == 0);
    var start: usize = 0;
    while (start < fingerprints.len) {
        const fingerprint = fingerprints[start];
        var end = start + 1;
        while (end < fingerprints.len and fingerprints[end] == fingerprint) end += 1;
        const own_count: u32 = @intCast(end - start);
        start = end;
        const first = std.sort.lowerBound(Text, texts, fingerprint, order_text);
        var last = first;
        while (last < texts.len and texts[last].fingerprint == fingerprint) last += 1;
        // A text that so many have tells nothing of where a line went.
        if (last - first > limits.lock_owners_per_text_max) continue;
        for (texts[first..last]) |text| {
            if (commons[text.owner] == 0) try touched.append(arena, text.owner);
            commons[text.owner] += @min(own_count, text.count);
        }
    }
}

fn order_text(fingerprint: u32, text: Text) std.math.Order {
    return std.math.order(fingerprint, text.fingerprint);
}

/// How many names two paths end with alike: 1 for `market.wren` and `fair.wren`.
fn names_alike(left: []const u8, right: []const u8) u32 {
    var names: u32 = 0;
    const length = @min(left.len, right.len);
    for (1..length + 1) |back| {
        const byte = left[left.len - back];
        if (byte != right[right.len - back]) return names;
        if (byte == '.') names += 1;
    }
    // One path ends the other, which has more names before it, or is the same.
    const rest = if (left.len > right.len) left else right;
    if (rest.len == length or rest[rest.len - length - 1] == '.') names += 1;
    return names;
}

test "names_alike counts whole names from the end" {
    const cases = [_]struct { []const u8, []const u8, u32 }{
        .{ "market.wren", "fair.wren", 1 },
        .{ "market.wren.hello", "fair.wren.hello", 2 },
        .{ "wren", "fair.wren", 1 },
        .{ "wren", "fair.owren", 0 },
        .{ "market.wren", "fair.oren", 0 },
        .{ "", "fair", 0 },
    };
    for (cases) |case| {
        try std.testing.expectEqual(case[2], names_alike(case[0], case[1]));
        try std.testing.expectEqual(case[2], names_alike(case[1], case[0]));
    }
}
