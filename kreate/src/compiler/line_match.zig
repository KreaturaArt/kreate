//! What `kreate lines` works out (spec §10.2): the translation units of a story as it is,
//! matched with its lock file as it was, give the lock file to write.
//!
//! The lock file keeps no text, only each line's fingerprint. So, for each owner:
//!
//! 1. **Unchanged or moved:** a unit and a line with the same fingerprint are the same; of
//!    several, the first with the first, after those the two orders start and end with.
//! 2. **Edited in place:** between two lines that kept their order, as many units are left as
//!    lines: each is the line at its place. With more of the one than of the other nothing
//!    tells which is which, so none is.
//! 3. **New and retired:** what is left. A new unit's ID is worked out from its owner and
//!    text, and is never one the lock file has or had.
//!
//! An owner that is gone and a new one that holds at least half of its lines are one owner
//! that moved (line_match_owners.zig). After a merge, both sides' lock files are matched, one
//! after the other: a line is whichever side's it fits.
//!
//! The work grows with the units and lines, sorted, and nothing compares each with each. Only
//! the tools run it: it allocates from an arena its caller frees.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const limits = @import("core").limits;
const line_lock = @import("line_lock.zig");
const line_match_declarations = @import("line_match_declarations.zig");
const line_match_owners = @import("line_match_owners.zig");
const story_cue_table = @import("story_cue_table.zig");
const translation_units = @import("translation_units.zig");

const Id = line_lock.Id;
const Line = line_lock.Line;
const Lock = line_lock.Lock;
const Place = story_cue_table.Place;
const Unit = translation_units.Unit;
const Units = translation_units.Units;
const Range = line_match_owners.Range;
pub const none = translation_units.none;

/// What became of an ID, for the command to tell.
pub const Change = struct {
    kind: Change.Kind,
    id: Id,
    /// Its owner's path, or the declaration's.
    path: []const u8,
    /// Where it stands, or null for a retired one.
    at: ?Place,

    pub const Kind = enum { new, changed, minor, retired };
};

/// An owner whose lines went to a new one.
pub const Move = struct { from: []const u8, to: []const u8 };

/// A declaration whose handle changed: a scene may still hold the old one.
pub const Handle = struct { id: Id, path: []const u8, from: []const u8, to: []const u8 };

pub const Result = struct {
    lock: Lock,
    /// Each unit's ID.
    unit_ids: []const Id,
    changes: []const Change,
    moves: []const Move,
    handles: []const Handle,
};

pub const Error = Allocator.Error || error{
    /// More lines or declarations than a lock file holds, retired ones included.
    LockFull,
    /// An owner's path is longer than a string of the lock file may be.
    PathTooLong,
    /// An ID to mark as a minor edit isn't one of a line that this run finds changed.
    NotChanged,
};

/// What a tool says of an error of `match`, but `NotChanged`, which has an ID.
pub fn message_of(failure: error{ LockFull, PathTooLong }) []const u8 {
    return switch (failure) {
        error.LockFull => std.fmt.comptimePrint(
            "the lock file holds at most {d} lines and declarations, retired ones too",
            .{limits.lock_entries_max},
        ),
        error.PathTooLong => std.fmt.comptimePrint(
            "a line's owner has a path longer than {d} bytes",
            .{limits.text_value_bytes_max},
        ),
    };
}

/// What to match a story with.
pub const Options = struct {
    /// The lock file as it was; none for a story without one, both sides' after a merge.
    versions: []const Lock,
    /// The lines whose edits need no new translation.
    minor: []const Id = &.{},
    /// Set on `error.NotChanged`.
    not_changed: ?*Id = null,
};

/// A live line of a version, and the unit it is, or `none`.
pub const Old = struct { line: *const Line, unit: u32 = none };

pub const Matching = struct {
    arena: Allocator,
    units: *const Units,
    options: Options,
    /// Each unit's line, or null for a new one.
    lines: []?*const Line,
    /// Every ID the lock files have or had, or that was given out; and the unit it is of, or
    /// `none`.
    ids: std.AutoHashMapUnmanaged(Id, u32) = .empty,
    changes: std.ArrayList(Change) = .empty,
    moves: std.ArrayList(Move) = .empty,
    handles: std.ArrayList(Handle) = .empty,

    /// Whether `old` is still to be found among the units. An ID may stand in two versions,
    /// and in one after git merged it.
    fn is_free(matching: *const Matching, old: *const Old) bool {
        return old.unit == none and matching.ids.get(old.line.id).? == none;
    }

    fn pair(matching: *Matching, old: *Old, unit: u32) void {
        assert(matching.is_free(old));
        assert(matching.lines[unit] == null);
        matching.lines[unit] = old.line;
        old.unit = unit;
        matching.ids.putAssumeCapacity(old.line.id, unit);
    }

    fn agree(matching: *const Matching, old: *const Old, unit: u32) bool {
        if (old.unit == unit) return true;
        if (matching.lines[unit] != null or !matching.is_free(old)) return false;
        return old.line.fingerprint == matching.units.list[unit].fingerprint;
    }

    /// Notes that an owner moved: after a merge, both sides' lock files may tell it.
    pub fn add_move(matching: *Matching, move: Move) Allocator.Error!void {
        if (matching.options.versions.len > 1) {
            for (matching.moves.items) |other| {
                if (!std.mem.eql(u8, other.from, move.from)) continue;
                if (std.mem.eql(u8, other.to, move.to)) return;
            }
        }
        try matching.moves.append(matching.arena, move);
    }

    /// The first ID of `forms` in `owner` that nothing has or had.
    pub fn new_id(
        matching: *Matching,
        owner: []const u8,
        forms: []const []const u8,
        unit: u32,
    ) Error!Id {
        // Of 2^25 IDs a lock file has a sixteenth at most: this many are never all taken.
        for (0..attempts_max) |attempt| {
            const id: Id = .from_text(owner, forms, @intCast(attempt));
            const entry = try matching.ids.getOrPut(matching.arena, id);
            if (entry.found_existing) continue;
            entry.value_ptr.* = unit;
            return id;
        }
        return error.LockFull;
    }
};

const attempts_max = 1024;

/// Matches `units` with the lock file's `options.versions`.
pub fn match(arena: Allocator, units: *const Units, options: Options) Error!Result {
    assert(options.versions.len <= 2);
    var matching: Matching = .{
        .arena = arena,
        .units = units,
        .options = options,
        .lines = try arena.alloc(?*const Line, units.list.len),
    };
    @memset(matching.lines, null);
    for (units.list) |*unit| {
        if (unit.owner.len > limits.text_value_bytes_max) return error.PathTooLong;
    }
    for (options.versions) |*version| {
        for (version.lines) |*line| try matching.ids.put(arena, line.id, none);
        for (version.declarations) |*it| try matching.ids.put(arena, it.id, none);
    }
    const owners = try line_match_owners.unit_owners(arena, units.list);
    const versions = try arena.alloc(line_match_owners.Version, options.versions.len);
    for (versions, options.versions) |*version, *lock| {
        version.* = try line_match_owners.read_version(&matching, owners, lock);
        try match_version(&matching, owners, version, match_equal);
    }
    // An edit is what no version knows unchanged.
    for (versions) |*version| try match_version(&matching, owners, version, match_edited);
    return write_result(&matching);
}

fn match_version(
    matching: *Matching,
    owners: []const Range,
    version: *line_match_owners.Version,
    comptime match_owner: fn (*Matching, Range, []Old, Scratch) void,
) Allocator.Error!void {
    assert(owners.len == version.sequences.len);
    const scratch: Scratch = try .reserve(matching.arena, version.olds.len, matching.lines.len);
    for (owners, version.sequences) |owner, sequence| {
        const olds = version.olds[sequence.start..][0..sequence.count];
        if (olds.len > 0) match_owner(matching, owner, olds, scratch);
    }
}

/// Room for the lines and the units of the largest owner.
const Scratch = struct {
    olds: []u32,
    units: []u32,
    tails: []u32,
    before: []u32,

    fn reserve(arena: Allocator, olds: usize, units: usize) Allocator.Error!Scratch {
        return .{
            .olds = try arena.alloc(u32, olds),
            .units = try arena.alloc(u32, units),
            .tails = try arena.alloc(u32, olds),
            .before = try arena.alloc(u32, olds),
        };
    }
};

/// Pairs the lines and units of one owner that have the same text.
fn match_equal(matching: *Matching, owner: Range, olds: []Old, scratch: Scratch) void {
    assert(owner.count > 0 and olds.len > 0);
    for (olds) |*old| {
        // Another version had the line: it is this unit, if it is one of the owner's.
        const unit = matching.ids.get(old.line.id).?;
        if (unit != none and unit >= owner.start and unit < owner.end()) old.unit = unit;
    }
    var unit_start = owner.start;
    var unit_end = owner.end();
    var old_start: u32 = 0;
    var old_end: u32 = @intCast(olds.len);
    while (unit_start < unit_end and old_start < old_end) {
        if (!matching.agree(&olds[old_start], unit_start)) break;
        if (olds[old_start].unit == none) matching.pair(&olds[old_start], unit_start);
        unit_start += 1;
        old_start += 1;
    }
    while (unit_start < unit_end and old_start < old_end) {
        if (!matching.agree(&olds[old_end - 1], unit_end - 1)) break;
        unit_end -= 1;
        old_end -= 1;
        if (olds[old_end].unit == none) matching.pair(&olds[old_end], unit_end);
    }
    const free_olds = list_free_olds(matching, olds, old_start, old_end, scratch.olds);
    const free_units = list_free_units(matching, unit_start, unit_end, scratch.units);
    std.mem.sort(u32, free_olds, @as([]const Old, olds), old_text_less);
    std.mem.sort(u32, free_units, matching.units.list, unit_text_less);
    var next: usize = 0;
    for (free_olds) |index| {
        const old = &olds[index];
        const text = old.line.fingerprint;
        const list = matching.units.list;
        while (next < free_units.len and list[free_units[next]].fingerprint < text) next += 1;
        if (next == free_units.len) break;
        // The same ID twice in one version: the first line had it.
        if (list[free_units[next]].fingerprint != text or !matching.is_free(old)) continue;
        matching.pair(old, free_units[next]);
        next += 1;
    }
}

/// The lines of `olds[start..end]` that are no unit yet.
fn list_free_olds(
    matching: *const Matching,
    olds: []const Old,
    start: u32,
    end: u32,
    buffer: []u32,
) []u32 {
    assert(start <= end and end <= olds.len);
    var count: u32 = 0;
    for (start..end) |index| {
        if (!matching.is_free(&olds[index])) continue;
        buffer[count] = @intCast(index);
        count += 1;
    }
    return buffer[0..count];
}

/// The units from `start` to `end` that have no line yet.
fn list_free_units(matching: *const Matching, start: u32, end: u32, buffer: []u32) []u32 {
    assert(start <= end and end <= matching.lines.len);
    var count: u32 = 0;
    for (start..end) |index| {
        if (matching.lines[index] != null) continue;
        buffer[count] = @intCast(index);
        count += 1;
    }
    return buffer[0..count];
}

fn old_text_less(olds: []const Old, left: u32, right: u32) bool {
    const left_text = olds[left].line.fingerprint;
    const right_text = olds[right].line.fingerprint;
    return if (left_text != right_text) left_text < right_text else left < right;
}

fn unit_text_less(units: []const Unit, left: u32, right: u32) bool {
    const left_text = units[left].fingerprint;
    const right_text = units[right].fingerprint;
    return if (left_text != right_text) left_text < right_text else left < right;
}

/// Pairs the lines and units of one owner that are left between two that kept their order,
/// where they are as many.
fn match_edited(matching: *Matching, owner: Range, olds: []Old, scratch: Scratch) void {
    const kept = find_kept(olds, scratch);
    var old_start: u32 = 0;
    var unit_start = owner.start;
    for (0..kept.len + 1) |position| {
        const is_last = position == kept.len;
        const old_end: u32 = if (is_last) @intCast(olds.len) else kept[position];
        const unit_end = if (is_last) owner.end() else olds[old_end].unit;
        const free_olds = list_free_olds(matching, olds, old_start, old_end, scratch.olds);
        const free_units = list_free_units(matching, unit_start, unit_end, scratch.units);
        if (free_olds.len == free_units.len) {
            for (free_olds, free_units) |index, unit| {
                // The same ID twice in one version: the first line had it.
                if (matching.is_free(&olds[index])) matching.pair(&olds[index], unit);
            }
        }
        if (is_last) break;
        old_start = old_end + 1;
        unit_start = unit_end + 1;
    }
}

/// The most lines whose units are in the lines' order: the longest increasing subsequence of
/// their units, by the smallest unit that ends one of each length.
fn find_kept(olds: []const Old, scratch: Scratch) []const u32 {
    assert(olds.len <= scratch.tails.len);
    var length: u32 = 0;
    for (olds, 0..) |*old, index| {
        if (old.unit == none) continue;
        var low: u32 = 0;
        var high = length;
        while (low < high) {
            const middle = low + (high - low) / 2;
            if (olds[scratch.tails[middle]].unit < old.unit) low = middle + 1 else high = middle;
        }
        scratch.before[index] = if (low == 0) none else scratch.tails[low - 1];
        scratch.tails[low] = @intCast(index);
        length = @max(length, low + 1);
    }
    // From the last one back, over the ends, which aren't needed any more.
    var current = if (length == 0) none else scratch.tails[length - 1];
    var left = length;
    while (current != none) {
        left -= 1;
        scratch.tails[left] = current;
        current = scratch.before[current];
    }
    assert(left == 0);
    return scratch.tails[0..length];
}

fn write_result(matching: *Matching) Error!Result {
    const arena = matching.arena;
    const units = matching.units.list;
    const unit_ids = try arena.alloc(Id, units.len);
    var lines: std.ArrayList(Line) = try .initCapacity(arena, units.len);
    for (units, matching.lines, unit_ids, 0..) |*unit, maybe_line, *id, index| {
        const line = maybe_line orelse {
            id.* = try matching.new_id(unit.owner, unit.forms, @intCast(index));
            lines.appendAssumeCapacity(live_line(unit, id.*));
            try matching.changes.append(arena, change_of(unit, id.*, .new));
            continue;
        };
        id.* = line.id;
        var next = live_line(unit, line.id);
        next.moved_from = if (std.mem.eql(u8, line.owner, unit.owner))
            line.moved_from
        else
            line.owner;
        if (line.fingerprint == unit.fingerprint) {
            next.older = line.older;
        } else {
            const minor = contains(matching.options.minor, line.id);
            if (minor) next.older = try older_of(arena, line, unit.fingerprint);
            const kind: Change.Kind = if (minor) .minor else .changed;
            try matching.changes.append(arena, change_of(unit, line.id, kind));
        }
        lines.appendAssumeCapacity(next);
    }
    if (find_not_changed(matching)) |id| {
        if (matching.options.not_changed) |target| target.* = id;
        return error.NotChanged;
    }
    try add_retired(matching, &lines);
    const declarations = try line_match_declarations.match(matching, unit_ids);
    if (lines.items.len > limits.lock_entries_max) return error.LockFull;
    if (declarations.len > limits.lock_entries_max) return error.LockFull;
    std.mem.sort(Line, lines.items, {}, Line.less);
    return .{
        .lock = .{ .lines = lines.items, .declarations = declarations },
        .unit_ids = unit_ids,
        .changes = matching.changes.items,
        .moves = matching.moves.items,
        .handles = matching.handles.items,
    };
}

fn live_line(unit: *const Unit, id: Id) Line {
    assert(unit.place > 0);
    return .{
        .id = id,
        .owner = unit.owner,
        .place = unit.place,
        .fingerprint = unit.fingerprint,
        .state = .ok,
    };
}

fn change_of(unit: *const Unit, id: Id, kind: Change.Kind) Change {
    assert(kind != .retired);
    return .{ .kind = kind, .id = id, .path = unit.owner, .at = unit.at };
}

fn contains(ids: []const Id, wanted: Id) bool {
    for (ids) |id| if (id.eql(wanted)) return true;
    return false;
}

/// The texts that still count after a minor edit to the one of `fingerprint`: those before,
/// and the one it was.
fn older_of(arena: Allocator, line: *const Line, fingerprint: u32) Allocator.Error![]const u32 {
    assert(line.fingerprint != fingerprint);
    var older: std.ArrayList(u32) = try .initCapacity(arena, line.older.len + 1);
    for (line.older) |text| {
        if (text != fingerprint and text != line.fingerprint) older.appendAssumeCapacity(text);
    }
    older.appendAssumeCapacity(line.fingerprint);
    return older.items;
}

/// The first of the IDs to mark that this run doesn't find changed, or null.
fn find_not_changed(matching: *const Matching) ?Id {
    for (matching.options.minor) |id| {
        const is_minor = for (matching.changes.items) |change| {
            if (change.kind == .minor and change.id.eql(id)) break true;
        } else false;
        if (!is_minor) return id;
    }
    return null;
}

/// Every ID of a line that is no unit's any more, once, as long as the lock file is kept.
fn add_retired(matching: *Matching, lines: *std.ArrayList(Line)) Allocator.Error!void {
    var seen: std.AutoHashMapUnmanaged(Id, void) = .empty;
    for (matching.options.versions) |*version| {
        for (version.lines) |*line| {
            if (matching.ids.get(line.id).? != none) continue;
            if ((try seen.getOrPut(matching.arena, line.id)).found_existing) continue;
            try lines.append(matching.arena, .{
                .id = line.id,
                .owner = line.owner,
                .place = 0,
                .fingerprint = 0,
                .state = .retired,
            });
            if (line.state == .retired) continue;
            try matching.changes.append(matching.arena, .{
                .kind = .retired,
                .id = line.id,
                .path = line.owner,
                .at = null,
            });
        }
    }
}
