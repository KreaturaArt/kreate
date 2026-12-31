//! The story's actors in the scene (spec §12.2): a node is an actor's by a Godot group that has the
//! actor's handle for its name. Who is in a group is asked when it matters, so a node may be freed,
//! dealt or moved at any time.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate = @import("kreate");
const reports = @import("reports.zig");

const Array = godot.builtin.Array;
const Node = godot.class.Node;
const SceneTree = godot.class.SceneTree;
const StringName = godot.builtin.StringName;

/// How far above the node of a `talk` its actor's may be (spec §12.3.1).
const ancestors_max = 16;
/// The groups of a node that are looked at, at most.
const groups_max = 64;

pub const Actor = struct {
    /// Its handle, and the group's name.
    group: StringName,
    /// The handle's text, the linked story's.
    handle: []const u8,
    /// The character whose actor it is, or `none` for a prop.
    character: u32,
    /// When it last barked at the player for coming near.
    barked_ms: ?u64 = null,

    pub fn is_prop(actor: *const Actor) bool {
        return actor.character == kreate.state.none;
    }
};

/// A node and the actor whose group it is in.
pub const Found = struct { node: *Node, actor: u32 };

pub const Actors = struct {
    list: []Actor = &.{},

    pub fn init(allocator: Allocator, linked: *const kreate.Linked) Allocator.Error!Actors {
        const records = linked.tables.actors;
        const list = try allocator.alloc(Actor, records.len);
        for (records, list) |record, *actor| {
            const handle = linked.tree.strings.get(record.handle);
            actor.* = .{
                .group = .fromUtf8(handle),
                .handle = handle,
                .character = record.character,
            };
        }
        return .{ .list = list };
    }

    pub fn deinit(actors: *Actors, allocator: Allocator) void {
        for (actors.list) |*actor| actor.group.deinit();
        allocator.free(actors.list);
        actors.* = .{};
    }

    /// The actor whose group `node` is in, if it is in one.
    pub fn of(actors: *const Actors, node: *Node) ?u32 {
        var groups = node.getGroups();
        defer groups.deinit();
        for (0..@min(groups_max, @as(usize, @intCast(groups.size())))) |index| {
            const value = groups.get(@intCast(index));
            defer value.deinit();
            var group = value.as(StringName) orelse continue;
            defer group.deinit();
            for (actors.list, 0..) |*actor, place| {
                if (address_of(&actor.group) == address_of(&group)) return @intCast(place);
            }
        }
        return null;
    }

    /// The actor of `node` or of its nearest ancestor that is one.
    pub fn at_or_above(actors: *const Actors, node: *Node) ?Found {
        var at: *Node = node;
        for (0..ancestors_max + 1) |_| {
            if (actors.of(at)) |actor| return .{ .node = at, .actor = actor };
            at = at.getParent() orelse return null;
        }
        return null;
    }

    /// A prop is one node of a scene: where two are in its group, the first is the prop's.
    pub fn report_doubles(actors: *const Actors, tree: *SceneTree) void {
        for (actors.list) |*actor| {
            if (!actor.is_prop()) continue;
            const count = tree.getNodeCountInGroup(actor.group);
            if (count < 2) continue;
            reports.warned("{d} nodes of the scene are in the group of the prop '{s}': one " ++
                "is meant", .{ count, actor.handle });
        }
    }

    /// The instance ID of the node that speaks for the character of record `character`: the
    /// sender's of its line, if that is in the character's group (spec §12.2.4), else the first
    /// of the group in the tree's order. Null for a character without an actor or a node.
    pub fn speaker_of(
        actors: *const Actors,
        tree: *SceneTree,
        character: u32,
        sender: ?u64,
    ) ?u64 {
        if (character == kreate.state.none) return null;
        const actor = for (actors.list) |*actor| {
            if (actor.character == character) break actor;
        } else return null;
        if (sender) |id| if (node_of(id)) |node| {
            if (node.isInGroup(actor.group)) return id;
        };
        const body = tree.getFirstNodeInGroup(actor.group) orelse return null;
        return body.getInstanceId();
    }
};

/// The node of the instance ID `id`, or null once it is freed or about to be.
pub fn node_of(id: u64) ?*Node {
    const Object = godot.class.Object;
    const object: *Object = @ptrCast(godot.raw.objectGetInstanceFromId(id) orelse return null);
    const node = Node.downcast(object) orelse return null;
    return if (node.isQueuedForDeletion()) null else node;
}

/// Godot has every name once, so two are the same when they are the same address.
fn address_of(name: *const StringName) usize {
    comptime assert(@sizeOf(StringName) == @sizeOf(usize));
    return @bitCast(std.mem.asBytes(name).*);
}
