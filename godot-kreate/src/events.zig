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
const kept_max = 16;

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

/// An event, and what goes with it.
pub const Call = struct {
    kind: kreate.events.Kind,
    /// The actor it is about, by its place in the director's list, and its node.
    actor: ?u32 = null,
    node_id: ?u64 = null,
    item: ?[]const u8 = null,
    settings: []const kreate.events.EventSetting = &.{},
    heap: Heap = .{ .words = &.{} },
    /// The node that speaks its own lines of what the event starts (spec §12.2.4); the actor's
    /// unless the game names another.
    sender_id: ?u64 = null,
    drop_if_busy: bool = false,

    pub fn of(
        kind: kreate.events.Kind,
        found: ?actors.Found,
        sender: ?*Node,
        drop_if_busy: bool,
    ) Call {
        assert((found != null) == kreate.events.Event.takes_actor(kind));
        const node_id = if (found) |actor| actor.node.getInstanceId() else null;
        return .{
            .kind = kind,
            .actor = if (found) |actor| actor.actor else null,
            .node_id = node_id,
            .sender_id = if (sender) |node| node.getInstanceId() else node_id,
            .drop_if_busy = drop_if_busy,
        };
    }
};

/// The events that came while a step played, from a handler of `host_call`: the story takes them
/// once the step is over. As many as the story's own queue holds.
pub const Kept = struct {
    list: [kept_max]Call = undefined,
    settings: [kept_max][settings_max]kreate.events.EventSetting = undefined,
    count: u32 = 0,

    /// Keeps `call`, its settings and their words as copies.
    fn add(kept: *Kept, allocator: std.mem.Allocator, call: Call) Sent {
        if (call.drop_if_busy) return .DROPPED;
        if (kept.count == kept_max) return .BUSY;
        const settings = kept.settings[kept.count][0..call.settings.len];
        @memcpy(settings, call.settings);
        const words = allocator.dupe(u64, call.heap.words[0..call.heap.top]) catch
            @panic("out of memory");
        kept.list[kept.count] = call;
        kept.list[kept.count].settings = settings;
        kept.list[kept.count].heap = .{ .words = words, .top = @intCast(words.len) };
        kept.count += 1;
        return .QUEUED;
    }

    pub fn clear(kept: *Kept, allocator: std.mem.Allocator) void {
        for (kept.list[0..kept.count]) |*call| allocator.free(call.heap.words);
        kept.count = 0;
    }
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
    return send(director, given.with(.of(.talk, found, sender, drop_if_busy)));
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
    var call: Call = .of(.use, found, sender, drop_if_busy);
    call.item = name;
    return send(director, given.with(call));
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
    var call: Call = .of(.happen, null, sender, drop_if_busy);
    call.item = name;
    return send(director, given.with(call));
}

/// Sends the event `call`, and what the story says to it.
// lint: allow recursion: it calls the story's.
pub fn send(director: *KreateDirector, call: Call) Sent {
    const story = &director.playing.?.story;
    if (story.run.stepping) return director.kept.add(director.allocator, call);
    const handle = if (call.actor) |actor| director.actors.list[actor].handle else null;
    director.debug_log.sending = true;
    const result = story.send(call.kind, handle, call.item, .{
        .settings = call.settings,
        .heap = &call.heap,
        .drop_if_busy = call.drop_if_busy,
        .sender = call.sender_id,
    });
    director.debug_log.sending = false;
    const sent = result catch |failure| {
        director.report(@tagName(call.kind), failure);
        return .UNKNOWN;
    };
    switch (sent) {
        .started => director.announce_start(),
        .barked => {
            director.announce_lines(&story.run.bark, 0, true);
            director.refresh_menu();
        },
        .unanswered => director.announce(.{ .unanswered = .{
            .event = call.kind,
            .node_id = call.node_id,
            .item = if (call.item) |name| .fromUtf8(name) else .init(),
        } }),
        .unknown => reports.failed("{t}: not every area that answers has the variables that " ++
            "the settings set, of their types", .{call.kind}),
        .queued, .dropped, .busy => {},
    }
    const refused: ?[]const u8 = switch (sent) {
        .started, .barked, .unanswered, .queued => null,
        .dropped => " was dropped: a run is active",
        .busy => " was refused: a run is active, and too many events wait",
        .unknown => " was refused: its settings don't fit",
    };
    if (refused) |why| {
        director.debug_log.refused(story, call.kind, handle, call.item, why);
    }
    director.go_on();
    return .of(sent);
}

/// Sends the events that the step just over kept waiting, in their order.
pub fn send_kept(director: *KreateDirector) void {
    assert(director.sending and !director.playing.?.story.run.stepping);
    const kept = &director.kept;
    for (kept.list[0..kept.count]) |call| {
        if (send(director, call) != .BUSY) continue;
        reports.failed("{t}: too many events wait: it was dropped", .{call.kind});
    }
    kept.clear(director.allocator);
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

    fn with(given: *const Given, call: Call) Call {
        var whole = call;
        whole.settings = given.settings[0..given.count];
        whole.heap = given.heap;
        return whole;
    }
};
