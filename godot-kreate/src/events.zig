//! The events that a game sends the story (spec §12.3, §8.7), and what each did.

const std = @import("std");
const assert = std.debug.assert;
const godot = @import("godot");
const kreate = @import("kreate");
const actors = @import("actors.zig");
const reports = @import("reports.zig");
const variants = @import("variants.zig");
const KreateDirector = @import("director.zig").KreateDirector;

const Dictionary = godot.builtin.Dictionary;
const Heap = kreate.Heap;
const Node = godot.class.Node;
const StringName = godot.builtin.StringName;

/// The settings of an event, at most (spec §8.7.7).
const settings_max = 16;

/// What sending an event did (spec §8.7.6), as GDScript names it: `KreateDirector.STARTED`.
pub const Sent = enum(i32) {
    pub const godot_name = "KreateDirector.Sent";

    /// Nothing answers it now: no line, or no area with something to show.
    UNANSWERED,
    /// A run started.
    STARTED,
    /// A bark was said.
    BARKED,
    /// A run is active: the event waits until it ends.
    QUEUED,
    /// A run is active, and the event was sent with `drop_if_busy`.
    DROPPED,
    /// A run is active, and too many events wait.
    BUSY,
    /// The node is no actor's, or the story has no such item or setting.
    UNKNOWN,

    fn of(sent: kreate.events.Sent) Sent {
        return switch (sent) {
            .unanswered => .UNANSWERED,
            .started => .STARTED,
            .barked => .BARKED,
            .queued => .QUEUED,
            .dropped => .DROPPED,
            .busy => .BUSY,
            .unknown => .UNKNOWN,
        };
    }
};

/// What goes with an event beside its actor.
pub const Call = struct {
    item: ?[]const u8 = null,
    settings: []const kreate.events.EventSetting = &.{},
    heap: *const Heap = &.{ .words = &.{} },
    /// The node that speaks its own lines of what the event starts (spec §12.2.4); the actor's
    /// for null.
    sender: ?*Node = null,
    drop_if_busy: bool = false,
};

// The calls of a game.

/// The player interacts with `node`, an actor's or below one.
pub fn talk(
    director: *KreateDirector,
    node: ?*Node,
    settings: Dictionary,
    sender: ?*Node,
    drop_if_busy: bool,
) Sent {
    if (director.story_for("talk") == null) return .UNKNOWN;
    const found = director.actors.at_or_above(node orelse return .UNKNOWN) orelse return .UNKNOWN;
    var given: Given = .{};
    if (!given.read(director, "talk", settings)) return .UNKNOWN;
    return send(director, .talk, found, given.call(null, sender, drop_if_busy));
}

/// The player uses `item` on `node`, an actor's or below one.
pub fn use(
    director: *KreateDirector,
    node: ?*Node,
    item: StringName,
    settings: Dictionary,
    sender: ?*Node,
    drop_if_busy: bool,
) Sent {
    if (director.story_for("use") == null) return .UNKNOWN;
    const found = director.actors.at_or_above(node orelse return .UNKNOWN) orelse return .UNKNOWN;
    const name = director.item_of("use", item) orelse return .UNKNOWN;
    var given: Given = .{};
    if (!given.read(director, "use", settings)) return .UNKNOWN;
    return send(director, .use, found, given.call(name, sender, drop_if_busy));
}

/// Something of the story's own happens: `item`.
pub fn happen(
    director: *KreateDirector,
    item: StringName,
    settings: Dictionary,
    sender: ?*Node,
    drop_if_busy: bool,
) Sent {
    if (director.story_for("happen") == null) return .UNKNOWN;
    const name = director.item_of("happen", item) orelse return .UNKNOWN;
    var given: Given = .{};
    if (!given.read(director, "happen", settings)) return .UNKNOWN;
    return send(director, .happen, null, given.call(name, sender, drop_if_busy));
}

/// Sends the event of `kind` about the actor `found`, and what the story says to it.
// lint: allow recursion: it calls the story's.
pub fn send(
    director: *KreateDirector,
    kind: kreate.events.Kind,
    found: ?actors.Found,
    call: Call,
) Sent {
    assert((found != null) == kreate.events.Event.takes_actor(kind));
    const story = &director.playing.?.story;
    const speaker = call.sender orelse if (found) |actor| actor.node else null;
    const handle = if (found) |actor| director.actors.list[actor.actor].handle else null;
    const sent = story.send(kind, handle, call.item, .{
        .settings = call.settings,
        .heap = call.heap,
        .drop_if_busy = call.drop_if_busy,
        .sender = if (speaker) |node| node.getInstanceId() else null,
    }) catch |failure| {
        director.report(@tagName(kind), failure);
        return .UNKNOWN;
    };
    switch (sent) {
        .started => director.announce_start(),
        .barked => {
            director.announce_lines(&story.run.bark, true);
            director.refresh_menu();
        },
        .unanswered => director.announce(.{ .unanswered = .{
            .event = kind,
            .node_id = if (found) |actor| actor.node.getInstanceId() else null,
            .item = if (call.item) |name| .fromUtf8(name) else .init(),
        } }),
        .unknown => reports.failed("{t}: not every area that answers has the variables that " ++
            "the settings set, of their types", .{kind}),
        .queued, .dropped, .busy => {},
    }
    director.go_on();
    return .of(sent);
}

/// The settings that a call gave, read.
const Given = struct {
    settings: [settings_max]kreate.events.EventSetting = undefined,
    count: u32 = 0,
    heap: Heap = undefined,

    /// Reads `dictionary`, whose keys name variables of the areas that may answer. Its values'
    /// words are the director's until the next call.
    fn read(
        given: *Given,
        director: *KreateDirector,
        call_name: []const u8,
        dictionary: Dictionary,
    ) bool {
        given.heap = .{ .words = &director.words };
        const story = &director.playing.?.story;
        var keys = dictionary.keys();
        defer keys.deinit();
        const count: usize = @intCast(keys.size());
        if (count > settings_max) {
            reports.failed("{s}: {d} settings, of {d} at most", .{
                call_name, count, settings_max,
            });
            return false;
        }
        for (0..count) |index| {
            const key = keys.get(@intCast(index));
            defer key.deinit();
            const value = dictionary.get(key, .{});
            defer value.deinit();
            var buffer: [variants.text_bytes_max]u8 = undefined;
            const name = variants.text_of(key, &buffer) orelse "";
            // Every variable's name is a string of the story's, which outlives the event.
            const id = story.linked.tree.find_string(name) orelse {
                reports.failed("{s}: nothing in the story is called '{s}'", .{ call_name, name });
                return false;
            };
            given.settings[index] = .{
                .name = story.linked.tree.strings.get(id),
                .value = variants.value_of(story, value, &given.heap) catch |failure| {
                    reports.failed("{s}: {s}: {t}", .{ call_name, name, failure });
                    return false;
                },
            };
        }
        given.count = @intCast(count);
        return true;
    }

    fn call(given: *const Given, item: ?[]const u8, sender: ?*Node, drop_if_busy: bool) Call {
        return .{
            .item = item,
            .settings = given.settings[0..given.count],
            .heap = &given.heap,
            .sender = sender,
            .drop_if_busy = drop_if_busy,
        };
    }
};
