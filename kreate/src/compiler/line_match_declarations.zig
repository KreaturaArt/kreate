//! The declarations the engine sees, matched with the lock file's (spec §10.2.5), after the
//! lines (line_match.zig). A character's ID is its name line's. A prop, an item, or a
//! character whose name line is empty, keeps the ID its path had, or, under a new path, the ID
//! its handle had; else it gets one worked out from its path and handle.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const line_lock = @import("line_lock.zig");
const line_match = @import("line_match.zig");
const translation_declarations = @import("translation_declarations.zig");

const Declaration = line_lock.Declaration;
const Found = translation_declarations.Declaration;
const Id = line_lock.Id;
const Kind = line_lock.Kind;
const Matching = line_match.Matching;
const none = line_match.none;

/// A declaration's path or handle, with its kind.
const Key = struct { kind: Kind, text: []const u8 };

const KeyContext = struct {
    pub fn hash(_: KeyContext, key: Key) u64 {
        return std.hash.Wyhash.hash(@backingInt(key.kind), key.text);
    }

    pub fn eql(_: KeyContext, left: Key, right: Key) bool {
        return left.kind == right.kind and std.mem.eql(u8, left.text, right.text);
    }
};

const Keys = std.HashMapUnmanaged(Key, *const Declaration, KeyContext, 80);
const Ids = std.AutoHashMapUnmanaged(Id, *const Declaration);

/// What the lock files had: the live declarations by their paths, handles and IDs.
const Before = struct {
    paths: Keys = .empty,
    handles: Keys = .empty,
    ids: Ids = .empty,
    /// The IDs of lines, live or retired: no declaration without a name line has one.
    line_ids: std.AutoHashMapUnmanaged(Id, void) = .empty,

    fn read(matching: *const Matching) Allocator.Error!Before {
        const arena = matching.arena;
        var before: Before = .{};
        for (matching.options.versions) |*version| {
            for (version.lines) |*line| try before.line_ids.put(arena, line.id, {});
            for (version.declarations) |*it| {
                if (it.state == .retired) continue;
                // The first version's counts.
                const path_key: Key = .{ .kind = it.kind, .text = it.path };
                const path = try before.paths.getOrPut(arena, path_key);
                if (!path.found_existing) path.value_ptr.* = it;
                const id = try before.ids.getOrPut(arena, it.id);
                if (!id.found_existing) id.value_ptr.* = it;
                if (it.handle.len == 0) continue;
                const key: Key = .{ .kind = it.kind, .text = it.handle };
                const handle = try before.handles.getOrPut(arena, key);
                if (!handle.found_existing) handle.value_ptr.* = it;
            }
        }
        assert(before.paths.count() == 0 or before.ids.count() > 0);
        return before;
    }
};

/// The story's declarations with their IDs, and the retired ones, sorted. `unit_ids` are the
/// units' IDs.
pub fn match(
    matching: *Matching,
    unit_ids: []const Id,
) line_match.Error![]const Declaration {
    const arena = matching.arena;
    const units = matching.units;
    assert(unit_ids.len == units.list.len);
    var before: Before = try .read(matching);
    const ids = try arena.alloc(?Id, units.declarations.len);
    var given: std.AutoHashMapUnmanaged(Id, void) = .empty;
    for (units.declarations, ids) |*found, *id| {
        id.* = name_id(matching, found, unit_ids) orelse
            old_id(&before, before.paths.get(.{ .kind = found.kind, .text = found.path }), &given);
        if (id.*) |it| try given.put(arena, it, {});
    }
    var declarations: std.ArrayList(Declaration) = .empty;
    for (units.declarations, ids) |*found, maybe_id| {
        const key: Key = .{ .kind = found.kind, .text = found.handle };
        const id = maybe_id orelse
            old_id(&before, before.handles.get(key), &given) orelse
            try add_new(matching, found);
        try given.put(arena, id, {});
        try declarations.append(arena, .{
            .id = id,
            .path = found.path,
            .kind = found.kind,
            .handle = found.handle,
            .state = .ok,
        });
        const old = before.ids.get(id) orelse continue;
        if (std.mem.eql(u8, old.handle, found.handle)) continue;
        try matching.handles.append(arena, .{
            .id = id,
            .path = found.path,
            .from = old.handle,
            .to = found.handle,
        });
    }
    try add_retired(matching, &before, &given, &declarations);
    std.mem.sort(Declaration, declarations.items, {}, Declaration.less);
    return declarations.items;
}

/// A character's: its name line's, unless that is empty.
fn name_id(matching: *const Matching, found: *const Found, unit_ids: []const Id) ?Id {
    assert((found.character != none) == (found.kind == .character));
    if (found.character == none) return null;
    const unit = matching.units.character_units[found.character];
    return if (unit == none) null else unit_ids[unit];
}

/// The ID of the declaration `maybe_old`, unless it was a line's too or is given out again.
fn old_id(
    before: *const Before,
    maybe_old: ?*const Declaration,
    given: *const std.AutoHashMapUnmanaged(Id, void),
) ?Id {
    const old = maybe_old orelse return null;
    if (before.line_ids.contains(old.id) or given.contains(old.id)) return null;
    return old.id;
}

fn add_new(matching: *Matching, found: *const Found) line_match.Error!Id {
    assert(found.path.len > 0);
    const id = try matching.new_id(found.path, &.{found.handle}, none);
    try matching.changes.append(matching.arena, .{
        .kind = .new,
        .id = id,
        .path = found.path,
        .at = found.at,
    });
    return id;
}

/// Every declaration whose ID no declaration has any more, once.
fn add_retired(
    matching: *Matching,
    before: *const Before,
    given: *std.AutoHashMapUnmanaged(Id, void),
    declarations: *std.ArrayList(Declaration),
) Allocator.Error!void {
    const arena = matching.arena;
    for (matching.options.versions) |*version| {
        for (version.declarations) |*it| {
            if ((try given.getOrPut(arena, it.id)).found_existing) continue;
            var retired = it.*;
            retired.state = .retired;
            try declarations.append(arena, retired);
            // A character's name line was told as retired already.
            if (it.state == .retired or before.line_ids.contains(it.id)) continue;
            try matching.changes.append(arena, .{
                .kind = .retired,
                .id = it.id,
                .path = it.path,
                .at = null,
            });
        }
    }
}
