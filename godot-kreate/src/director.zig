//! The director (spec §12.4): the autoload `Kreate`, a node that holds the story and its state
//! across scenes, and stands between them and the game. A game calls it and hears its signals.
//!
//! A call reaches the story at once and gives its true answer. What the story says to it goes to a
//! queue, which the outermost call sends, one signal after the other: a handler may call what it
//! likes, and every handler hears the same order (godot-kreate/SPIKES.md, M0.5). The story plays
//! its next step only once the queue is empty, so a handler of `run_finished` acts before the next
//! run says anything.

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const godot = @import("godot");
const kreate = @import("kreate");
const members = @import("members.zig");
const reports = @import("reports.zig");
const variants = @import("variants.zig");
const Announcement = @import("announcements.zig").Announcement;
const Announcements = @import("announcements.zig").Announcements;
const KreateLine = @import("kreate_line.zig").KreateLine;
const KreateOption = @import("kreate_option.zig").KreateOption;
const PlayingStory = @import("playing_story.zig").PlayingStory;

const Array = godot.builtin.Array;
const Dictionary = godot.builtin.Dictionary;
const Heap = kreate.Heap;
const Node = godot.class.Node;
const Object = godot.class.Object;
const Output = kreate.output.Output;
const ProjectSettings = godot.class.ProjectSettings;
const Registry = godot.extension.Registry;
const String = godot.builtin.String;
const StringName = godot.builtin.StringName;
const Variant = godot.builtin.Variant;

/// The signals that one call of the game may bring about, and the steps: past them, two handlers
/// answer each other without end.
const signals_per_call_max = 64 * 1024;
/// The settings of a call, and the words that their texts and sets take.
const settings_max = 64;
const heap_words = 4 * 1024;

pub const KreateDirector = struct {
    base: *Node,
    allocator: Allocator,
    playing: ?PlayingStory = null,
    announcements: Announcements = .{},
    /// Signals are being sent: a call that comes now comes from a handler of one.
    sending: bool = false,
    /// The game has heard of the menu that waits, as the hash `menu_heard` has it.
    menu_heard: ?u64 = null,
    /// What a call's settings hold: used within one call and empty between them.
    words: [heap_words]u64 = undefined,

    pub fn register(registry: *Registry) void {
        // The editor keeps every autoload that isn't of the game alone, and calls it.
        const class = registry.createClass(KreateDirector, registry.allocator, .{
            .name = "KreateDirector",
            .is_runtime = true,
        });
        members.add_method(class, KreateDirector, "start", .{
            .names = &.{ "area", "settings" },
            .optional = 1,
        });
        members.add_method(class, KreateDirector, "would_play", .{
            .names = &.{ "area", "settings" },
            .optional = 1,
        });
        members.add_method(class, KreateDirector, "pick", .{ .names = &.{"index"} });
        members.add_method(class, KreateDirector, "resume", .{});
        members.add_method(class, KreateDirector, "stop", .{});
        members.add_method(class, KreateDirector, "is_running", .{});
        const Area = struct { area: String };
        const Line = struct { line: *KreateLine };
        const Menu = struct { options: Array };
        members.add_signal(class, KreateDirector, "run_started", Area, "");
        members.add_signal(class, KreateDirector, "line", Line, "");
        members.add_signal(class, KreateDirector, "bark", Line, "");
        members.add_signal(class, KreateDirector, "options", Menu, "KreateOption");
        members.add_signal(class, KreateDirector, "run_finished", Area, "");
    }

    pub fn unregister(registry: *Registry) void {
        registry.removeClass(KreateDirector);
    }

    // lint: allow recursion: it calls the allocator's.
    pub fn create(allocator: *Allocator) !*KreateDirector {
        const director = try allocator.create(KreateDirector);
        director.* = .{ .base = .init(), .allocator = allocator.* };
        director.base.setInstance(KreateDirector, director);
        return director;
    }

    pub fn recreate(allocator: *Allocator, object: *Object) *KreateDirector {
        const director = allocator.create(KreateDirector) catch @panic("out of memory");
        director.* = .{ .base = @ptrCast(object), .allocator = allocator.* };
        director.base.setInstance(KreateDirector, director);
        return director;
    }

    // lint: allow recursion: it calls the base's and the allocator's.
    pub fn destroy(director: *KreateDirector, allocator: *Allocator) void {
        director.announcements.clear();
        if (director.playing) |*playing| playing.deinit();
        director.base.destroy();
        allocator.destroy(director);
    }

    /// Before the first scene is in the tree, so that its nodes' `_ready` finds the story.
    pub fn _enterTree(director: *KreateDirector) void {
        if (director.playing == null) director.load_story();
    }

    fn load_story(director: *KreateDirector) void {
        assert(director.playing == null);
        var root: [variants.text_bytes_max]u8 = undefined;
        const folder = text_setting("kreate/story", "res://story", &root);
        var buffer: [reports.text_bytes_max]u8 = undefined;
        var errors: std.Io.Writer = .fixed(&buffer);
        director.playing = @as(PlayingStory, undefined);
        const playing = &director.playing.?;
        playing.init(director.allocator, folder, .unbound, &errors) catch |failure| {
            director.playing = null;
            switch (failure) {
                error.NotLinked => reports.failed("the story in {s} has errors:\n{s}", .{
                    folder, errors.buffered(),
                }),
                error.NotAStory => reports.warned("no story in {s}: the project setting " ++
                    "kreate/story names its folder", .{folder}),
                else => reports.failed("the story in {s} can't be loaded: {t}", .{
                    folder, failure,
                }),
            }
        };
    }

    // The calls of a game.

    /// Starts a run in the area at the path `area`, its variables set as `settings` has them.
    /// False when one is active already, or nothing has that name.
    // lint: allow recursion: it calls the story's.
    pub fn start(director: *KreateDirector, area: String, settings: Dictionary) bool {
        const story = director.story_for("start") orelse return false;
        var heap: Heap = .{ .words = &director.words };
        var read: [settings_max]kreate.run.Setting = undefined;
        const visit = director.visit_of("start", area, settings, &heap, &read) orelse return false;
        story.start(visit.area, visit.settings, &heap) catch |failure| {
            director.report("start", failure);
            return false;
        };
        director.announce_start();
        director.go_on();
        return true;
    }

    /// Whether a visit of the area would play a cue now: it changes nothing (spec §8.7.3).
    // lint: allow recursion: it calls the story's.
    pub fn would_play(director: *KreateDirector, area: String, settings: Dictionary) bool {
        const story = director.story_for("would_play") orelse return false;
        var heap: Heap = .{ .words = &director.words };
        var read: [settings_max]kreate.run.Setting = undefined;
        const visit = director.visit_of("would_play", area, settings, &heap, &read) orelse
            return false;
        return story.would_play(visit.area, visit.settings, &heap) catch |failure| {
            director.report("would_play", failure);
            return false;
        };
    }

    /// Picks the option at `index` of the menu that the last `options` told of. False when no
    /// menu waits that the game has heard of.
    // lint: allow recursion: it calls the story's.
    pub fn pick(director: *KreateDirector, index: i64) bool {
        const story = director.story_for("pick") orelse return false;
        if (director.menu_heard == null) return false;
        if (index < 0 or index >= story.offered().len) return false;
        story.pick(@intCast(index)) catch |failure| {
            director.report("pick", failure);
            return false;
        };
        director.menu_heard = null;
        director.go_on();
        return true;
    }

    /// The game has done what `host_call` asked for: the story goes on. False when it doesn't
    /// wait.
    // lint: allow recursion: it calls the story's.
    pub fn @"resume"(director: *KreateDirector) bool {
        const story = director.story_for("resume") orelse return false;
        if (story.waiting_use() == null) return false;
        story.@"resume"() catch |failure| {
            director.report("resume", failure);
            return false;
        };
        director.go_on();
        return true;
    }

    /// Ends the run, if one is active, and answers the events that waited for its end.
    // lint: allow recursion: it calls the story's.
    pub fn stop(director: *KreateDirector) void {
        const story = director.story_for("stop") orelse return;
        if (story.idle()) return;
        const area = director.current_area();
        story.stop() catch |failure| return director.report("stop", failure);
        director.menu_heard = null;
        director.announce_end(area);
        director.go_on();
    }

    pub fn is_running(director: *KreateDirector) bool {
        const playing = &(director.playing orelse return false);
        return !playing.story.idle();
    }

    // Playing.

    /// Sends what the story has said, and plays its steps, until it waits for the game. A call
    /// from a handler leaves that to the call that sends.
    fn go_on(director: *KreateDirector) void {
        if (director.sending) return;
        director.sending = true;
        defer director.sending = false;
        for (0..signals_per_call_max) |_| {
            if (director.announcements.take()) |next| {
                var announcement = next;
                defer announcement.deinit();
                director.send(&announcement);
            } else {
                if (!director.has_step()) return;
                director.play_step();
            }
        }
        director.give_up();
    }

    /// Whether the story has something to play now, and waits neither for a pick nor `resume`.
    fn has_step(director: *const KreateDirector) bool {
        const playing = &(director.playing orelse return false);
        const run = &playing.story.run;
        if (playing.story.idle()) return false;
        if (run.waiting) return run.picked != kreate.state.none;
        return !run.use_waiting or run.resumed;
    }

    fn play_step(director: *KreateDirector) void {
        const story = &director.playing.?.story;
        const area = director.current_area();
        const played = story.step() catch |failure| {
            // What it printed before the error was said.
            director.announce_lines(&story.run.output, false);
            director.report("the story", failure);
            director.menu_heard = null;
            director.announce_end(area);
            return;
        };
        director.announce_lines(&story.run.output, false);
        switch (played.end) {
            .menu => director.announce_menu(),
            .waiting => {},
            .finished, .ran_out => director.announce_end(played.area),
        }
    }

    /// Two handlers that answer each other never end: the run does.
    fn give_up(director: *KreateDirector) void {
        director.announcements.clear();
        director.menu_heard = null;
        const story = &director.playing.?.story;
        const area = director.current_area();
        story.stop() catch unreachable;
        reports.failed("{d} signals from one call: the handlers of a signal bring it about " ++
            "again. The run was stopped", .{signals_per_call_max});
        var finished: Announcement = .{ .run_finished = area_name(story, area) };
        defer finished.deinit();
        director.send(&finished);
    }

    /// The record of the area that plays or played last.
    fn current_area(director: *const KreateDirector) u32 {
        return director.playing.?.story.current_area() orelse kreate.state.none;
    }

    // What the story says.

    fn announce(director: *KreateDirector, announcement: Announcement) void {
        if (director.announcements.add(announcement)) return;
        reports.failed("too many signals wait: one was dropped", .{});
    }

    fn announce_start(director: *KreateDirector) void {
        const story = &director.playing.?.story;
        assert(!story.idle());
        director.announce(.{ .run_started = area_name(story, director.current_area()) });
    }

    /// A run in the area `area` has ended; an event that waited for that may have barked, or
    /// started the next one (spec §8.7.5).
    fn announce_end(director: *KreateDirector, area: u32) void {
        const story = &director.playing.?.story;
        director.announce(.{ .run_finished = area_name(story, area) });
        director.announce_lines(&story.run.bark, true);
        if (!story.idle()) director.announce_start();
    }

    fn announce_lines(director: *KreateDirector, output: *const Output, barks: bool) void {
        const story = &director.playing.?.story;
        for (0..output.lines_count) |place| {
            const index: u32 = @intCast(place);
            const line: *KreateLine = .of(&director.allocator, story, output, index, null);
            director.announce(if (barks) .{ .bark = line } else .{ .line = line });
        }
    }

    /// The menu that waits, unless the game has heard of it as it is.
    fn announce_menu(director: *KreateDirector) void {
        const story = &director.playing.?.story;
        const offered = story.offered();
        assert(offered.len > 0);
        const hash = menu_hash(story);
        if (director.menu_heard == hash) return;
        director.menu_heard = null;
        var options = variants.array_of(KreateOption);
        for (0..offered.len) |index| {
            const option: *KreateOption = .of(&director.allocator, story, @intCast(index), null);
            defer option.release();
            variants.append(&options, .init(*KreateOption, option));
        }
        director.announce(.{ .options = options });
    }

    fn send(director: *KreateDirector, announcement: *const Announcement) void {
        switch (announcement.*) {
            .run_started => |area| director.emit("run_started", .init(String, area)),
            .line => |line| director.emit("line", .init(*KreateLine, line)),
            .bark => |line| director.emit("bark", .init(*KreateLine, line)),
            .options => |options| {
                const story = &director.playing.?.story;
                // It went, or changed, while its signal waited.
                if (story.offered().len == 0) return;
                director.menu_heard = menu_hash(story);
                director.emit("options", .init(Array, options));
            },
            .run_finished => |area| director.emit("run_finished", .init(String, area)),
        }
    }

    fn emit(director: *KreateDirector, comptime name: [:0]const u8, argument: Variant) void {
        defer argument.deinit();
        const signal: StringName = .fromComptimeLatin1(name);
        // Without a listener it answers `err_unavailable`: nobody wants to know.
        _ = Object.upcast(director.base).emitRaw(signal, .{argument});
    }

    // Reading what a call gives.

    fn story_for(director: *KreateDirector, call: []const u8) ?*kreate.Story {
        if (director.playing) |*playing| return &playing.story;
        reports.failed("{s}: no story is loaded", .{call});
        return null;
    }

    const Visit = struct { area: u32, settings: []const kreate.run.Setting };

    /// The area at `path` and the variables of it that `given` sets, their values in `heap`.
    fn visit_of(
        director: *KreateDirector,
        call: []const u8,
        path: String,
        given: Dictionary,
        heap: *Heap,
        settings: *[settings_max]kreate.run.Setting,
    ) ?Visit {
        const story = &director.playing.?.story;
        var buffer: [variants.text_bytes_max]u8 = undefined;
        const name = variants.bytes_of(path, &buffer) orelse "";
        const area = if (name.len > 0) story.find_area(name) else null;
        const record = area orelse {
            reports.failed("{s}: no area is called '{s}'", .{ call, name });
            return null;
        };
        var keys = given.keys();
        defer keys.deinit();
        const count: usize = @intCast(keys.size());
        if (count > settings_max) {
            reports.failed("{s}: {d} settings, of {d} at most", .{ call, count, settings_max });
            return null;
        }
        for (settings[0..count], 0..) |*setting, index| {
            const key = keys.get(@intCast(index));
            defer key.deinit();
            const value = given.get(key, .{});
            defer value.deinit();
            setting.* = director.setting_of(call, name, key, value, heap) orelse return null;
        }
        return .{ .area = record, .settings = settings[0..count] };
    }

    fn setting_of(
        director: *KreateDirector,
        call: []const u8,
        area: []const u8,
        key: Variant,
        value: Variant,
        heap: *Heap,
    ) ?kreate.run.Setting {
        const story = &director.playing.?.story;
        var key_buffer: [variants.text_bytes_max]u8 = undefined;
        const name = variants.text_of(key, &key_buffer) orelse "";
        var path_buffer: [2 * variants.text_bytes_max + 1]u8 = undefined;
        const path = std.fmt.bufPrint(&path_buffer, "{s}.{s}", .{ area, name }) catch unreachable;
        const variable = story.find_variable(path) orelse {
            reports.failed("{s}: the area {s} has no variable '{s}'", .{ call, area, name });
            return null;
        };
        const read = variants.value_of(story, value, heap) catch |failure| {
            reports.failed("{s}: {s}: {t}", .{ call, path, failure });
            return null;
        };
        return .{ .variable = variable, .value = read };
    }

    /// A call the story refused, or an error it met while it played, and where.
    fn report(director: *KreateDirector, call: []const u8, failure: anyerror) void {
        const story = &director.playing.?.story;
        const fault = story.fault orelse
            return reports.failed("{s}: {t}", .{ call, failure });
        var buffer: [reports.text_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        story.write_place(fault.place, &writer) catch {};
        reports.failed("{s}: {t} in '{s}'. The run was stopped", .{
            call, failure, writer.buffered(),
        });
        if (fault.events_dropped == 0) return;
        reports.failed("{d} events that waited for the run's end were dropped", .{
            fault.events_dropped,
        });
    }
};

/// The path of the area of record `area`; empty for none.
fn area_name(story: *const kreate.Story, area: u32) String {
    if (area == kreate.state.none) return .init();
    var buffer: [variants.text_bytes_max]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    // An area's path fits: it is a key of a save too.
    story.write_place(.{ .area = area }, &writer) catch unreachable;
    return variants.string_of(writer.buffered());
}

/// What tells the menu that waits from another: its options, their titles and which are greyed.
fn menu_hash(story: *const kreate.Story) u64 {
    var hasher: std.hash.Wyhash = .init(0);
    const menu = &story.run.menu;
    for (story.offered()) |offered| {
        hasher.update(std.mem.asBytes(&offered.key));
        hasher.update(&.{@intFromBool(offered.available)});
        hasher.update(menu.text_of(menu.lines[offered.title].text));
        hasher.update(&.{0});
    }
    return hasher.final();
}

/// The text of the project setting `path`, in `buffer`, or `default` where the project has none.
fn text_setting(
    comptime path: [:0]const u8,
    comptime default: [:0]const u8,
    buffer: *[variants.text_bytes_max]u8,
) []const u8 {
    if (!ProjectSettings.hasSetting(.fromLatin1(path))) return default;
    const value = ProjectSettings.getSetting(.fromLatin1(path), .{});
    defer value.deinit();
    const text = variants.text_of(value, buffer) orelse return default;
    return if (text.len == 0) default else std.mem.trimEnd(u8, text, "/");
}
