//! What the scene sends the story by itself (spec §12.3): the player's body enters a zone, or the
//! player clicks an actor. Every node that comes into the tree is looked at once, so an actor that
//! the game adds while it plays works like one of the scene's.

const std = @import("std");
const assert = std.debug.assert;
const godot = @import("godot");
const kreate = @import("kreate");
const actors = @import("actors.zig");
const events = @import("events.zig");
const settings = @import("settings.zig");
const variants = @import("variants.zig");
const KreateDirector = @import("director.zig").KreateDirector;

const Area2d = godot.class.Area2d;
const Area3d = godot.class.Area3d;
const Callable = godot.builtin.Callable;
const CollisionObject2d = godot.class.CollisionObject2d;
const CollisionObject3d = godot.class.CollisionObject3d;
const InputEvent = godot.class.InputEvent;
const InputEventMouseButton = godot.class.InputEventMouseButton;
const Node = godot.class.Node;
const Object = godot.class.Object;
const SceneTree = godot.class.SceneTree;
const StringName = godot.builtin.StringName;
const Time = godot.class.Time;
const Variant = godot.builtin.Variant;
const Vector3 = godot.builtin.Vector3;

/// The group of an area below a character's node that is the character's zone (spec §12.3.2).
const near_group = "kreate_near";
/// Marks a node whose signals are the director's already: one that leaves the tree may come back.
const heard_mark = "kreate_heard";

/// The project's settings, as they are when the game starts.
pub const Rules = struct {
    player_group: StringName,
    bark_cooldown_ms: u64,
    talk_on_click: bool,

    pub fn init() Rules {
        var buffer: [variants.text_bytes_max]u8 = undefined;
        const group = settings.text_of(
            "kreate/player_group",
            settings.player_group_default,
            &buffer,
        );
        return .{
            .player_group = .fromUtf8(group),
            .bark_cooldown_ms = settings.milliseconds_of(
                "kreate/bark_cooldown_ms",
                settings.bark_cooldown_ms_default,
            ),
            .talk_on_click = settings.truth_of("kreate/talk_on_click"),
        };
    }

    // lint: allow recursion: it calls the name's.
    pub fn deinit(rules: *Rules) void {
        rules.player_group.deinit();
        rules.* = undefined;
    }
};

/// Hears of every node that comes into the tree from now on: before the first scene does.
pub fn watch(director: *KreateDirector) void {
    const tree = director.base.getTree().?;
    connect(.upcast(tree), "node_added", director, "_node_added");
}

/// A node came into the tree: an area that is a zone, or something to click.
pub fn node_added(director: *KreateDirector, added: ?*Node, _: ?*Object) void {
    const node = added orelse return;
    if (director.playing == null) return;
    const object: *Object = .upcast(node);
    const area = Area2d.downcast(node) != null or Area3d.downcast(node) != null;
    const click = director.rules.talk_on_click and
        (CollisionObject2d.downcast(node) != null or CollisionObject3d.downcast(node) != null);
    if (!area and !click) return;
    const zone = area and is_zone(director, node);
    const button = click and director.actors.at_or_above(node) != null;
    if (!zone and !button) return;
    const mark: StringName = .fromComptimeLatin1(heard_mark);
    if (object.hasMeta(mark)) return;
    object.setMeta(mark, .init(bool, true));
    if (zone) connect(object, "body_entered", director, "_zone_entered");
    if (!button) return;
    if (CollisionObject2d.downcast(node) != null) {
        connect(object, "input_event", director, "_clicked_2d");
    } else connect(object, "input_event", director, "_clicked_3d");
}

/// Whether `area` is a character's zone or a prop's.
fn is_zone(director: *KreateDirector, area: *Node) bool {
    if (area.isInGroup(.fromComptimeLatin1(near_group))) return true;
    const actor = director.actors.of(area) orelse return false;
    return director.actors.list[actor].is_prop();
}

/// Connects the signal of `sender` to the director's method, which gets the sender last.
fn connect(
    sender: *Object,
    comptime signal: [:0]const u8,
    director: *KreateDirector,
    comptime method: [:0]const u8,
) void {
    const receiver: *Object = .upcast(director.base);
    var callable: Callable = .initObjectMethod(receiver, .fromComptimeLatin1(method));
    defer callable.deinit();
    var bound = callable.bind(.{sender});
    defer bound.deinit();
    const connected = sender.connectRaw(.fromComptimeLatin1(signal), bound, .{});
    assert(connected == .ok);
}

/// A body entered the zone `area`: `near` for a character's, `enter` for a prop that is an area.
pub fn zone_entered(director: *KreateDirector, entered: ?*Node, area: ?*Node) void {
    const body = entered orelse return;
    if (!body.isInGroup(director.rules.player_group)) return;
    const zone = area orelse return;
    if (zone.isInGroup(.fromComptimeLatin1(near_group))) {
        const owner = zone.getParent() orelse return;
        const actor = director.actors.of(owner) orelse return;
        if (!director.actors.list[actor].is_prop()) send(director, .near, owner, actor);
    } else {
        const actor = director.actors.of(zone) orelse return;
        if (director.actors.list[actor].is_prop()) send(director, .enter, zone, actor);
    }
}

/// An actor that barked at the player says nothing more for a while.
fn send(director: *KreateDirector, kind: kreate.events.Kind, node: *Node, place: u32) void {
    if (director.story_for(@tagName(kind)) == null) return;
    const actor = &director.actors.list[place];
    const now_ms = Time.getTicksMsec();
    if (actor.barked_ms) |barked_ms| {
        if (now_ms - barked_ms < director.rules.bark_cooldown_ms) return;
    }
    const found: actors.Found = .{ .node = node, .actor = place };
    const sent = events.send(director, .of(kind, found, null, false));
    if (sent == .BARKED) director.actors.list[place].barked_ms = now_ms;
}

pub fn clicked_2d(
    director: *KreateDirector,
    _: ?*Node,
    event: ?*InputEvent,
    _: i64,
    node: ?*Node,
) void {
    clicked(director, event, node);
}

pub fn clicked_3d(
    director: *KreateDirector,
    _: ?*Node,
    event: ?*InputEvent,
    _: Vector3,
    _: Vector3,
    _: i64,
    node: ?*Node,
) void {
    clicked(director, event, node);
}

/// A touch comes as a click too, as Godot makes one of it.
fn clicked(director: *KreateDirector, event: ?*InputEvent, node: ?*Node) void {
    const button = InputEventMouseButton.downcast(event orelse return) orelse return;
    if (button.getButtonIndex() != .mouse_button_left or !button.isPressed()) return;
    const found = director.actors.at_or_above(node orelse return) orelse return;
    if (director.story_for("talk") == null) return;
    _ = events.send(director, .of(.talk, found, null, false));
}
