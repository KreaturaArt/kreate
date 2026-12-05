//! Sketch, not compiled: the director of idea a-script-names-node in gdzig style.
//! Registration follows gdzig's examples (createClass, addMethod, addSignal, base.emit);
//! every other binding name (getTree, getNodesInGroup, ObjectId) is a guess.
//! `kreate` is the Zig runtime: statically allocated, no Godot types.

const KreateDirector = @This();

pub const actors_max = 256; // = characters per story (Screenplay+ limit)
pub const starts_max = 1024; // starts per story: 8 per area, at most 1024 in all

pub fn register(r: *Registry) void {
    const class = r.createClass(KreateDirector, r.allocator, .auto);
    class.addMethod("talk", .auto); // the game's interact code calls this once
    class.addMethod("pick", .auto);
    class.addMethod("get_quality", .auto);
    class.addMethod("set_quality", .auto);
    class.addMethod("save_state", .auto);
    class.addMethod("load_state", .auto);
    class.addSignal(ConversationStarted);
    class.addSignal(LineSpoken);
    class.addSignal(OptionsOffered);
    class.addSignal(RoutineCalled);
    class.addSignal(ConversationFinished);
}

pub const ConversationStarted = struct { area: String };
/// speaker is null for narration, an offstage character or a missing actor.
pub const LineSpoken = struct {
    speaker: ?*Node,
    character: String,
    cue: String,
    text: String,
    line_id: String,
};
pub const OptionsOffered = struct { titles: PackedStringArray };
pub const RoutineCalled = struct { path: String, arguments: Array };
pub const ConversationFinished = struct { area: String };

base: *Node,
story: *kreate.Story, // compiled tables: actors, starts, cards; from the KreateStory resource
runner: *kreate.Runner, // state of one story; buffers sized at extension init
/// Per actor index, the node found in the current scene, kept as an id, never a
/// pointer: a node freed mid-conversation then resolves to null.
actor_node: [actors_max]ObjectId = [_]ObjectId{.none} ** actors_max,
actor_count: u32 = 0,

/// SceneTree.scene_changed: resolve every actor and connect every `on enter` zone.
pub fn resolve(self: *KreateDirector) void {
    const tree = self.base.getTree().?;
    assert(self.story.actor_count <= actors_max);
    self.actor_count = self.story.actor_count;
    var index: u32 = 0;
    while (index < self.actor_count) : (index += 1) {
        const handle = self.story.actorHandle(index);
        const nodes = tree.getNodesInGroup(handle);
        self.actor_node[index] = if (nodes.size() > 0) nodes.get(0).objectId() else .none;
        if (nodes.size() > 1) {
            pushError("{s}: actor \"{s}\": {d} nodes in this scene, using the first",
                .{ self.story.actorSource(index), handle, nodes.size() });
        }
    }
    self.connectZones(tree);
    assert(index == self.actor_count);
}

/// `talk`: the game calls this with the node the player interacted with.
/// Returns false when the node starts nothing or a conversation already runs.
pub fn talk(self: *KreateDirector, node: *Node) bool {
    if (self.runner.isRunning()) return false;
    const actor = self.actorOf(node) orelse return false;
    const area = self.story.startFor(.talk, .{ .actor = actor }) orelse return false;
    assert(area < self.story.area_count);
    self.runner.start(area);
    self.base.emit(ConversationStarted, .{ .area = self.story.areaPath(area) }) catch {};
    self.flush();
    return true;
}

fn actorOf(self: *const KreateDirector, node: *Node) ?u32 {
    const id = node.objectId();
    var index: u32 = 0;
    while (index < self.actor_count) : (index += 1) {
        if (self.actor_node[index] == id) return index;
    }
    assert(index == self.actor_count);
    return null;
}

/// Area2D/Area3D body_entered for a zone of `on enter "Handle"`.
fn onBodyEntered(self: *KreateDirector, body: *Node, start: u32) void {
    assert(start < self.story.start_count);
    if (!body.isInGroup(settings.player_group)) return;
    if (self.runner.isRunning()) return;
    self.runner.start(self.story.startArea(start));
    self.flush();
}

/// Deliver what the runner printed until it waits for a pick or finishes.
fn flush(self: *KreateDirector) void {
    var lines: u32 = 0;
    while (self.runner.nextLine()) |line| : (lines += 1) {
        assert(lines < kreate.lines_per_step_max);
        const speaker = self.speakerNode(line.character);
        self.base.emit(LineSpoken, .{
            .speaker = speaker,
            .character = self.story.characterName(line.character),
            .cue = self.story.cueName(line.cue),
            .text = line.text,
            .line_id = line.id,
        }) catch {};
        if (speaker) |node| playCue(node, self.story.cueName(line.cue)); // AnimationPlayer
    }
    if (self.runner.isFinished()) {
        const area = self.story.areaPath(self.runner.lastArea());
        self.base.emit(ConversationFinished, .{ .area = area }) catch {};
    } else {
        self.base.emit(OptionsOffered, .{ .titles = self.runner.optionTitles() }) catch {};
    }
}

fn speakerNode(self: *const KreateDirector, character: kreate.CharacterIndex) ?*Node {
    const actor = self.story.actorOfCharacter(character) orelse return null; // offstage
    assert(actor < self.actor_count);
    return instanceFromId(Node, self.actor_node[actor]); // null if freed meanwhile
}

pub fn pick(self: *KreateDirector, option: u32) void {
    assert(self.runner.isWaiting());
    assert(option < self.runner.optionCount());
    self.runner.pick(option);
    self.flush();
}

// The editor side (KreateEditorPlugin, KreateImporter, KreateDock, KreateInspector,
// registered with .{ .level = .editor }) is described in NOTES.md §3.

const std = @import("std");
const assert = std.debug.assert;
const kreate = @import("kreate");
const settings = @import("settings.zig");
const godot = @import("godot");
const Registry = godot.extension.Registry;
const Node = godot.class.Node;
const String = godot.builtin.String;
const Array = godot.builtin.Array;
const PackedStringArray = godot.builtin.PackedStringArray;
const ObjectId = godot.ObjectId; // guess
const instanceFromId = godot.instanceFromId; // guess
const pushError = godot.pushError; // guess
const playCue = @import("cue.zig").play;
