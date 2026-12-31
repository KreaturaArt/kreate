//! M0.5: the shape of the director, the autoload that stands between a game and its story. The
//! story is a stub: a run of two lines and a menu, and a bark for each 'happen'.
const SpikeDirector = @This();

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const Registry = godot.extension.Registry;
const Area2d = godot.class.Area2d;
const Array = godot.builtin.Array;
const Node = godot.class.Node;
const Node2d = godot.class.Node2d;
const Object = godot.class.Object;
const ProjectSettings = godot.class.ProjectSettings;
const SceneTree = godot.class.SceneTree;
const String = godot.builtin.String;
const StringName = godot.builtin.StringName;
const Time = godot.class.Time;
const Variant = godot.builtin.Variant;

const actors = [_][:0]const u8{ "Wren", "Pip" };
/// How far above the node of a 'talk' its actor may be (spec §12.3).
const ancestors_max = 16;
const emissions_max = 64;
const items_count = 64;

/// What the story has said and the game has not yet heard.
const Emission = union(enum) {
    line: struct { actor: u8, text: [:0]const u8 },
    bark: StringName,
    options: [:0]const u8,
    run_finished,
};

const Actor = struct {
    /// Null where the scene has no node for it, or no longer.
    node_id: ?u64 = null,
    near_last_ms: ?u64 = null,
};

pub const Line = struct { speaker: ?*Node, text: String };
pub const Bark = struct { text: StringName };
pub const Options = struct { titles: String };
pub const RunFinished = struct {};

base: *Node,
/// The naive way, for comparison: a signal is sent from where the story says it.
at_once: bool = false,
table: [actors.len]Actor = @splat(.{}),
queue: [emissions_max]Emission = undefined,
queue_first: u32 = 0,
queue_count: u32 = 0,
/// Signals are being sent: a call that comes now comes from a handler of one.
sending: bool = false,
running: bool = false,
/// The game has heard of the menu that waits.
menu_shown: bool = false,
items: [items_count]StringName = undefined,
/// The scene that `table` is of.
scene_id: ?u64 = null,

pub fn register(registry: *Registry) void {
    // The editor keeps every autoload that isn't of the game alone, and calls its '_enterTree'.
    const class = registry.createClass(SpikeDirector, registry.allocator, .{ .is_runtime = true });
    class.addProperty("at_once", .auto);
    inline for (.{ "talk", "happen", "pick", "find_actors", "on_near", "measure_items" }) |name| {
        class.addMethod(name, .auto);
    }
    inline for (.{ Line, Bark, Options, RunFinished }) |Signal| class.addSignal(Signal);
}

pub fn unregister(registry: *Registry) void {
    registry.removeClass(SpikeDirector);
}

pub fn create(allocator: *Allocator) !*SpikeDirector {
    const director = try allocator.create(SpikeDirector);
    director.* = .{ .base = .init() };
    director.fill_items();
    director.base.setInstance(SpikeDirector, director);
    return director;
}

pub fn recreate(allocator: *Allocator, object: *Object) *SpikeDirector {
    const director = allocator.create(SpikeDirector) catch @panic("out of memory");
    director.* = .{ .base = @ptrCast(object) };
    director.fill_items();
    director.base.setInstance(SpikeDirector, director);
    return director;
}

pub fn destroy(director: *SpikeDirector, allocator: *Allocator) void {
    for (&director.items) |*item| item.deinit();
    director.base.destroy();
    allocator.destroy(director);
}

pub fn _enterTree(director: *SpikeDirector) void {
    const tree = director.base.getTree().?;
    const found = tree.connect(SceneTree.SceneChanged, .fromClosure(director, &findActors));
    found catch @panic("it was connected already");
}

/// The game's first scene is no change: Godot sends no signal for it.
pub fn _ready(director: *SpikeDirector) void {
    std.debug.print("the director is ready\n", .{});
    director.look_at_scene();
}

// The calls of a game.

/// Starts the run, if `node` is an actor's or below one.
pub fn talk(director: *SpikeDirector, node: ?*Node) bool {
    director.look_at_scene();
    const actor = director.actor_of(node orelse return false) orelse return false;
    if (director.running) return false;
    director.running = true;
    director.say(.{ .line = .{ .actor = actor, .text = "Morning." } });
    director.say(.{ .line = .{ .actor = actor, .text = "Tea or fish?" } });
    director.say(.{ .options = "Tea, Fish" });
    director.send();
    return true;
}

pub fn happen(director: *SpikeDirector, item: StringName) bool {
    director.say(.{ .bark = .copy(item) });
    director.send();
    return true;
}

/// False where no menu waits that the game has heard of.
pub fn pick(director: *SpikeDirector, index: i64) bool {
    if (!director.menu_shown and !director.at_once) return false;
    director.menu_shown = false;
    director.say(.{ .line = .{ .actor = 0, .text = if (index == 0) "Tea it is." else "Fish." } });
    director.say(.run_finished);
    director.running = false;
    director.send();
    return true;
}

// The signals.

fn say(director: *SpikeDirector, emission: Emission) void {
    if (director.at_once) return director.emit(emission);
    assert(director.queue_count < emissions_max);
    const place = (director.queue_first + director.queue_count) % emissions_max;
    director.queue[place] = emission;
    director.queue_count += 1;
}

/// Sends what waits, in order. A handler that calls the director adds to it, and returns first.
fn send(director: *SpikeDirector) void {
    if (director.sending) return;
    director.sending = true;
    defer director.sending = false;
    for (0..1024) |_| {
        if (director.queue_count == 0) return;
        const emission = director.queue[director.queue_first];
        director.queue_first = (director.queue_first + 1) % emissions_max;
        director.queue_count -= 1;
        director.emit(emission);
    }
    std.debug.print("handlers that answer each other: 1024 signals from one call\n", .{});
}

fn emit(director: *SpikeDirector, emission: Emission) void {
    const sent = switch (emission) {
        .line => |line| sent: {
            var text: String = .fromLatin1(line.text);
            defer text.deinit();
            const speaker = director.node_of(line.actor);
            break :sent director.base.emit(Line, .{ .speaker = speaker, .text = text });
        },
        .bark => |item| director.base.emit(Bark, .{ .text = item }),
        .options => |titles| sent: {
            director.menu_shown = true;
            var text: String = .fromLatin1(titles);
            defer text.deinit();
            break :sent director.base.emit(Options, .{ .titles = text });
        },
        .run_finished => director.base.emit(RunFinished, .{}),
    };
    sent catch @panic("the signal is registered");
}

// The actors, and the zones around them.

/// Godot calls it when a scene has changed.
pub fn findActors(director: *SpikeDirector) void {
    std.debug.print("scene_changed\n", .{});
    director.look_at_scene();
}

/// Finds the scene's actors by their groups, once for each scene.
fn look_at_scene(director: *SpikeDirector) void {
    const tree = director.base.getTree().?;
    const scene = tree.getCurrentScene() orelse return;
    if (director.scene_id == scene.getInstanceId()) return;
    director.scene_id = scene.getInstanceId();
    for (actors, 0..) |handle, i| {
        director.table[i] = .{};
        var nodes = tree.getNodesInGroup(.fromLatin1(handle, true));
        defer nodes.deinit();
        if (nodes.size() == 0) continue;
        const node = node_at(&nodes, 0);
        director.table[i].node_id = node.getInstanceId();
        director.connect_zones(node, i);
    }
    std.debug.print("actors: {any}, {any}\n", .{
        director.table[0].node_id != null,
        director.table[1].node_id != null,
    });
}

fn connect_zones(director: *SpikeDirector, node: *Node, actor: usize) void {
    var children = node.getChildren(.{});
    defer children.deinit();
    for (0..@intCast(children.size())) |i| {
        const child = node_at(&children, i);
        if (!child.isInGroup(.fromComptimeLatin1("kreate_near"))) continue;
        const area = Area2d.downcast(child) orelse continue;
        // The signal names only the body, so the actor comes with the connection.
        const near = godot.builtin.Callable.fromClosure(director, &onNear);
        area.connect(Area2d.BodyEntered, near.bind(.{@as(i64, @intCast(actor))})) catch {};
    }
}

/// 'Array.get': gdzig's 'Array.index' doesn't compile.
fn node_at(nodes: *const Array, index: usize) *Node {
    var value = nodes.get(@intCast(index));
    defer value.deinit();
    return value.as(*Node).?;
}

/// The node of `actor`, null once it is gone or about to go.
fn node_of(director: *SpikeDirector, actor: u8) ?*Node {
    const id = director.table[actor].node_id orelse return null;
    const object: *Object = @ptrCast(godot.raw.objectGetInstanceFromId(id) orelse return null);
    const node = Node.downcast(object) orelse return null;
    return if (node.isQueuedForDeletion()) null else node;
}

fn actor_of(director: *SpikeDirector, node: *Node) ?u8 {
    var at: ?*Node = node;
    for (0..ancestors_max + 1) |_| {
        const id = (at orelse return null).getInstanceId();
        for (director.table, 0..) |actor, i| if (actor.node_id == id) return @intCast(i);
        at = at.?.getParent();
    }
    return null;
}

pub fn onNear(director: *SpikeDirector, body: ?*Node2d, actor: i64) void {
    const player = setting("kreate/player_group", "player");
    if (!body.?.isInGroup(player)) return;
    const near = &director.table[@intCast(actor)].near_last_ms;
    const now_ms = Time.getTicksMsec();
    const cooldown_ms = 200;
    if (near.*) |last_ms| if (now_ms - last_ms < cooldown_ms) return;
    near.* = now_ms;
    _ = director.happen(.fromComptimeLatin1("near"));
}

fn setting(comptime path: [:0]const u8, comptime default: [:0]const u8) StringName {
    if (!ProjectSettings.hasSetting(.fromLatin1(path))) return .fromComptimeLatin1(default);
    var value = ProjectSettings.getSetting(.fromLatin1(path), .{});
    defer value.deinit();
    return .fromString(value.as(String).?);
}

// Items by name.

fn fill_items(director: *SpikeDirector) void {
    for (&director.items, 0..) |*item, i| {
        var buffer: [32]u8 = undefined;
        const name = std.fmt.bufPrint(&buffer, "item_{d}", .{i}) catch unreachable;
        item.* = .fromUtf8(name);
    }
}

/// Godot has every name once, so two are the same when they are the same address.
fn address_of(name: *const StringName) usize {
    comptime assert(@sizeOf(StringName) == @sizeOf(usize));
    return @bitCast(std.mem.asBytes(name).*);
}

fn item_of(director: *const SpikeDirector, name: StringName) ?u32 {
    for (&director.items, 0..) |*item, i| {
        if (address_of(item) == address_of(&name)) return @intCast(i);
    }
    return null;
}

/// How long the last of the items takes to find by its address, and by its text.
pub fn measureItems(director: *SpikeDirector, name: StringName) i64 {
    const rounds = 1_000_000;
    var found: u64 = 0;
    const start = Time.getTicksUsec();
    for (0..rounds) |_| found += director.item_of(name).?;
    const by_address = Time.getTicksUsec() - start;
    var bytes_count: u64 = 0;
    for (0..rounds) |_| {
        var text: String = .fromStringName(name);
        defer text.deinit();
        var buffer: [64]u8 = undefined;
        bytes_count += text.toUtf8Buf(&buffer).len;
    }
    const by_text = Time.getTicksUsec() - start - by_address;
    std.debug.print("an item of {d}: {d} ns by its address, {d} ns to read its text\n", .{
        items_count,
        by_address * 1000 / rounds,
        by_text * 1000 / rounds,
    });
    return @intCast(found / rounds);
}
