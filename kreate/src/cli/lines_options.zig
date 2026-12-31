//! The options whose path `kreate lines` changes (spec §8.11.2, §10.2.6), and with it the key
//! a game knows them by and a save's entry: an unnamed option's path ends in its title's line
//! ID, so it changes when its title gets one in the place of the stand-in, and when its cue
//! moves. Whoever recorded an old one, a game's own save say, reads here what it is now.

const std = @import("std");
const assert = std.debug.assert;
const compiler = @import("compiler");
const kreate = @import("kreate");

const line_lock = compiler.line_lock;
const line_match = compiler.line_match;
const memory_carver = compiler.memory_carver;
const story_state_keys = compiler.story_state_keys;
const translation_units = compiler.translation_units;
const Allocator = std.mem.Allocator;
const Carver = memory_carver.Carver;
const Id = line_lock.Id;
const Keys = story_state_keys.Keys;
const Lock = line_lock.Lock;
const Owners = story_state_keys.Owners;
const Units = translation_units.Units;

const alignment = std.mem.Alignment.fromByteUnits(memory_carver.alignment_max);
const none = translation_units.none;

/// An option's path before and after.
pub const Change = struct { from: []const u8, to: []const u8 };

/// The options whose path `result` changes, in the order of the units, which are a story's
/// linked without its lock file. `versions` is what the lock file was.
pub fn collect(
    arena: Allocator,
    units: *const Units,
    versions: []const Lock,
    result: *const line_match.Result,
) Allocator.Error![]const Change {
    assert(result.unit_ids.len == units.list.len);
    const linked = units.linked;
    assert(linked.line_ids.len == 0);
    const before = try find_before(arena, versions, units, result);
    const keys: Keys = linked.state_keys(try find_owners(arena, linked));
    const title_options = try arena.alloc(u32, linked.tables.messages.len);
    @memset(title_options, none);
    for (linked.tables.options, 0..) |option, record| {
        if (!option.declaration.is_none() or !option.flags.title) continue;
        title_options[option.title] = @intCast(record);
    }
    var changes: std.ArrayList(Change) = .empty;
    for (units.list, result.unit_ids, before) |*unit, id, maybe_owner| {
        if (unit.kind != .title) continue;
        const option = title_options[unit.message];
        if (option == none) continue;
        // An unnamed option's title is its cue's line (§10.2.4).
        const from = if (maybe_owner) |owner| from: {
            if (std.mem.eql(u8, owner, unit.owner)) continue;
            break :from try id_path(arena, owner, id);
        } else try stand_in_path(arena, &keys, option);
        try changes.append(arena, .{ .from = from, .to = try id_path(arena, unit.owner, id) });
    }
    return changes.items;
}

/// Each unit's owner as the lock file had it, or null for a unit whose ID is new. After a
/// merge a line may have had two: it counts as moved only if neither side has the owner.
fn find_before(
    arena: Allocator,
    versions: []const Lock,
    units: *const Units,
    result: *const line_match.Result,
) Allocator.Error![]const ?[]const u8 {
    var places: std.AutoHashMapUnmanaged(Id, u32) = .empty;
    for (result.unit_ids, 0..) |id, index| try places.put(arena, id, @intCast(index));
    const before = try arena.alloc(?[]const u8, units.list.len);
    @memset(before, null);
    for (versions) |*version| {
        for (version.lines) |*line| {
            const index = places.get(line.id) orelse continue;
            const is_same = std.mem.eql(u8, line.owner, units.list[index].owner);
            if (is_same or before[index] == null) before[index] = line.owner;
        }
    }
    return before;
}

pub fn find_owners(arena: Allocator, linked: *const kreate.Linked) Allocator.Error!*const Owners {
    const counts = Owners.counts_of(&linked.tables, @intCast(linked.tree.declarations.len));
    var counting: Carver = .counting_only;
    _ = Owners.carve(&counting, counts);
    var carver: Carver = .init(try arena.alignedAlloc(u8, alignment, @intCast(counting.used)));
    const owners = try arena.create(Owners);
    owners.* = Owners.carve(&carver, counts);
    owners.find(&linked.tables);
    return owners;
}

fn stand_in_path(arena: Allocator, keys: *const Keys, option: u32) Allocator.Error![]const u8 {
    var buffer: [story_state_keys.key_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    keys.write_stand_in(option, &writer) catch unreachable;
    assert(writer.end > 0);
    return arena.dupe(u8, writer.buffered());
}

fn id_path(arena: Allocator, cue: []const u8, id: Id) Allocator.Error![]const u8 {
    assert(cue.len > 0);
    return std.mem.concat(arena, u8, &.{ cue, story_state_keys.title_mark, id.text() });
}

/// Two lines each: `option market.greet.~9f0c… is now market.greet.~K7Q2M`, then the keys of
/// both paths.
pub fn write(changes: []const Change, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    for (changes) |change| {
        assert(!std.mem.eql(u8, change.from, change.to));
        try writer.print("option {s} is now {s}\n", .{ change.from, change.to });
        try writer.print("  key {x:0>16} is now {x:0>16}\n", .{
            story_state_keys.hash_of(change.from),
            story_state_keys.hash_of(change.to),
        });
    }
}
