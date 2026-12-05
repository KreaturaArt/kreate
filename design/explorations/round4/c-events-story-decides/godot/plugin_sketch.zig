//! Sketch, round 4 idea c: the kreate GDExtension's runtime classes in gdzig style. Never
//! compiled. The registry calls copy gdzig's example (createClass, addMethod, addProperty,
//! addSignal with signal structs); every name under `kreate.` (the Zig runtime) is invented.

const KreateDirector = @This(); // autoload "Kreate": the one runtime and its state

pub fn register(r: *Registry) void {
    const class = r.createClass(KreateDirector, r.allocator, .auto);
    class.addMethod("send", .auto); // send(event, character, item) -> Answer as int
    class.addMethod("answering", .auto); // peek: which area would answer, no change
    class.addMethod("pick", .auto);
    class.addMethod("get_value", .auto);
    class.addMethod("set_value", .auto);
    class.addMethod("save_state", .auto);
    class.addMethod("load_state", .auto);
    class.addProperty("story", .auto); // a KreateStory resource made by the importer
    class.addSignal(Line);
    class.addSignal(Bark);
    class.addSignal(Options);
    class.addSignal(RunFinished);
    class.addSignal(HostCall);
    class.addSignal(Unanswered);
}

pub const Line = struct { speaker: StringName, cue: StringName, text: String, line_id: String };
pub const Bark = struct { speaker: StringName, cue: StringName, text: String, line_id: String };
pub const Options = struct { titles: PackedStringArray };
pub const RunFinished = struct {};
pub const HostCall = struct { routine: StringName, arguments: Array };
pub const Unanswered = struct { event: StringName, character: StringName, item: StringName };

/// What `send` did. The game uses it to freeze the player (started) or not.
pub const Answer = enum(u8) { started, barked, unanswered, busy, unknown_event };

const actors_max = 64; // KreateActor nodes registered per scene
allocator: Allocator,
base: *Node,
story: ?*Resource = null,
runtime: kreate.Runtime = undefined, // statically sized at startup from the story's limits
actor_nodes: [actors_max]?*Node = @splat(null), // indexed by slot, not by character
actor_characters: [actors_max]kreate.CharacterIndex = undefined,
actor_count: u32 = 0,

/// The one entry point for nodes. Names are resolved to indices once per call; a name the
/// story doesn't declare is reported, never guessed (safety table in NOTES.md).
pub fn send(self: *KreateDirector, event: StringName, character: StringName, item: StringName) i64 {
    const event_index = self.runtime.eventByPath(event) orelse return self.report(event);
    const who = self.runtime.characterByPath(character); // null: the event takes none
    const what = self.runtime.itemByPath(item);
    if (!self.runtime.eventTakes(event_index, who != null, what != null)) return self.report(event);

    const answer = self.runtime.send(event_index, who, what); // dispatch, NOTES.md §2.3
    switch (answer) {
        .started => self.drain(),
        .barked => self.drainBark(),
        .unanswered => self.base.emit(Unanswered, .{ .event = event, .character = character,
            .item = item }) catch {},
        .busy, .unknown_event => {},
    }
    return @intFromEnum(answer);
}

/// Hands the run's output to the actors and the UI until it waits for a pick or finishes.
fn drain(self: *KreateDirector) void {
    var lines_seen: u32 = 0;
    while (self.runtime.nextOutput()) |output| : (lines_seen += 1) {
        std.debug.assert(lines_seen < kreate.lines_per_step_max);
        switch (output) {
            .line => |line| self.speak(line),
            .host_call => |call| self.base.emit(HostCall, call.toGodot()) catch {},
            .options => |options| self.base.emit(Options, options.toGodot()) catch {},
            .finished => self.base.emit(RunFinished, .{}) catch {},
        }
    }
}

fn speak(self: *KreateDirector, line: kreate.Line) void {
    if (self.actorFor(line.speaker)) |actor| actor.base.emit(KreateActor.Spoke, .{
        .cue = line.cueName(), .text = line.textString(), .line_id = line.idString(),
    }) catch {};
    // Always to the dialog box too: narration and off-scene speakers have no actor.
    self.base.emit(Line, line.toGodot()) catch {};
}

const KreateActor = struct {
    pub fn register(r: *Registry) void {
        const class = r.createClass(KreateActor, r.allocator, .auto);
        class.addProperty("character", .auto); // StringName path; the inspector's picker
        class.addProperty("character_key", .auto); // name line ID, to find a moved character
        class.addProperty("talk_on_click", .auto);
        class.addProperty("bubble_anchor", .auto);
        class.addMethod("interact", .auto); // the player controller's "talk" key
        class.addSignal(Spoke); // the actor plays the cue's animation and the voice clip
    }

    pub const Spoke = struct { cue: StringName, text: String, line_id: String };
    base: *Node,
    character: StringName = .empty,
    character_key: String = .empty,
    talk_on_click: bool = true,
    bubble_anchor: NodePath = .empty,

    pub fn _enterTree(self: *KreateActor) void {
        if (Engine.isEditorHint()) return; // the editor checks it: _get_configuration_warnings
        director().registerActor(self); // asserts the slot limit and one actor per character
    }

    pub fn interact(self: *KreateActor) void {
        std.debug.assert(!self.character.isEmpty());
        _ = director().send(.fromLatin1("talk"), self.character, .empty);
    }
};

const KreateTrigger = struct {
    pub const FireOn = enum(u8) { enter, exit, click };

    base: *Node, // child of an Area2D; connects the parent's body_entered / body_exited
    event: StringName = .empty,
    actor: NodePath = .empty, // for events that take a character
    item: StringName = .empty, // for events that take an item, e.g. ".square"
    fire_on: FireOn = .enter,
    player_group: StringName = .empty,
    repeat_after_ms: u64 = 0, // 0: every time
    fired_at_ms: ?u64 = null,

    pub fn onBodyEntered(self: *KreateTrigger, body: *Node2D) void {
        if (self.fire_on != .enter) return;
        if (!body.isInGroup(self.player_group)) return;
        const now_ms: u64 = @intCast(Time.getTicksMsec());
        if (self.fired_at_ms) |at_ms| if (now_ms - at_ms < self.repeat_after_ms) return;
        self.fired_at_ms = now_ms;
        _ = director().send(self.event, self.actorCharacter(), self.item);
    }
};

const std = @import("std");
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate = @import("kreate"); // the runtime: compiled story, state, dispatch
const Registry = godot.extension.Registry;
const Engine = godot.class.Engine;
const Node = godot.class.Node;
const Node2D = godot.class.Node2D;
const Resource = godot.class.Resource;
const Time = godot.class.Time;
const Array = godot.builtin.Array;
const NodePath = godot.builtin.NodePath;
const PackedStringArray = godot.builtin.PackedStringArray;
const String = godot.builtin.String;
const StringName = godot.builtin.StringName;
