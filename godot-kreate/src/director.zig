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
const actors_module = @import("actors.zig");
const bindings_module = @import("bindings.zig");
const events = @import("events.zig");
const cast = @import("cast.zig");
const data_files_module = @import("data_files.zig");
const language = @import("language.zig");
const members = @import("members.zig");
const playing_story = @import("playing_story.zig");
const reloading_module = @import("reloading.zig");
const rendering = @import("rendering.zig");
const reports = @import("reports.zig");
const saving = @import("saving.zig");
const settings_module = @import("settings.zig");
const state_calls = @import("state_calls.zig");
const variants = @import("variants.zig");
const zones = @import("zones.zig");
const Announcement = @import("announcements.zig").Announcement;
const Actors = actors_module.Actors;
const announcements_max = @import("announcements.zig").announcements_max;
const Announcements = @import("announcements.zig").Announcements;
const DebugLog = @import("debug_log.zig").DebugLog;
const KreateLine = @import("kreate_line.zig").KreateLine;
const KreateOption = @import("kreate_option.zig").KreateOption;
const PlayingStory = playing_story.PlayingStory;
const Reloading = reloading_module.Reloading;

const Array = godot.builtin.Array;
const Dictionary = godot.builtin.Dictionary;
const Heap = kreate.Heap;
const Node = godot.class.Node;
const Object = godot.class.Object;
const Os = godot.class.Os;
const Output = kreate.output.Output;
const PackedStringArray = godot.builtin.PackedStringArray;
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
    /// It stays where it is: its translations point into it.
    playing: ?*PlayingStory = null,
    /// Swaps the story for the one that was saved, in a game that runs from the editor.
    reloading: ?*Reloading = null,
    announcements: Announcements = .{},
    /// What the editor's debugger is told, in a game that runs from it.
    debug_log: DebugLog,
    /// Signals are being sent: a call that comes now comes from a handler of one.
    sending: bool = false,
    /// The hash of the menu that waits, as the game was or will be told of it, and whether it
    /// has heard it.
    menu_told: ?u64 = null,
    menu_heard: bool = false,
    actors: Actors = .{},
    rules: zones.Rules,
    /// The scene whose level the story was told of.
    scene_id: ?u64 = null,
    bindings: bindings_module.Bindings = .{},
    data_files: data_files_module.DataFiles = .{},
    /// The language that the game set, or empty to follow Godot's.
    language_set: String,
    /// The story is to change its language as soon as it can.
    language_due: bool = true,
    /// What the last load or replaced data file dropped, each by its path.
    dropped: PackedStringArray,
    /// A bound function works out its value: it may read the story, not change it.
    asking: bool = false,
    /// The lines of the step that plays that the game was or will be told of.
    lines_told: u32 = 0,
    /// What a handler of `host_call` asked for that waits for the step's end.
    kept: events.Kept = .{},
    stop_kept: bool = false,
    /// What a value that is read holds: apart from `words`, as a bound function may read.
    read_words: [heap_words]u64 = undefined,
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
        register_events(class);
        register_values(class);
        register_state(class);
        register_language(class);
        const Area = struct { area: String };
        const Line = struct { line: *KreateLine };
        const Menu = struct { options: Array };
        members.add_signal(class, KreateDirector, "run_started", Area, "");
        members.add_signal(class, KreateDirector, "line", Line, "");
        members.add_signal(class, KreateDirector, "bark", Line, "");
        members.add_signal(class, KreateDirector, "options", Menu, "KreateOption");
        members.add_signal(class, KreateDirector, "run_finished", Area, "");
        const Unanswered = struct { event: StringName, actor: ?*Node, item: StringName };
        members.add_signal(class, KreateDirector, "unanswered", Unanswered, "");
        const HostCall = struct { routine: String, arguments: Array, waits: bool };
        members.add_signal(class, KreateDirector, "host_call", HostCall, "");
    }

    fn register_values(class: anytype) void {
        members.add_method(class, KreateDirector, "get_value", .{ .names = &.{"path"} });
        members.add_method(class, KreateDirector, "get_items", .{
            .names = &.{"path"},
            .elements = "StringName",
        });
        members.add_method(class, KreateDirector, "set_value", .{
            .names = &.{ "path", "value" },
        });
        members.add_method(class, KreateDirector, "plural_of", .{
            .names = &.{ "number", "path" },
        });
        members.add_method(class, KreateDirector, "bind_function", .{
            .names = &.{ "path", "callable" },
        });
        members.add_method(class, KreateDirector, "bind_routine", .{ .names = &.{"path"} });
        members.add_method(class, KreateDirector, "unbind", .{ .names = &.{"path"} });
    }

    fn register_state(class: anytype) void {
        members.add_method(class, KreateDirector, "save_state", .{});
        members.add_method(class, KreateDirector, "load_state", .{ .names = &.{"bytes"} });
        members.add_method(class, KreateDirector, "reset", .{ .names = &.{"paths"} });
        members.add_method(class, KreateDirector, "seed", .{ .names = &.{"value"} });
        members.add_method(class, KreateDirector, "get_dropped", .{});
        members.add_method(class, KreateDirector, "set_data", .{
            .names = &.{ "path", "text" },
        });
        members.add_method(class, KreateDirector, "translate_data", .{
            .names = &.{ "path", "packs" },
        });
        members.add_method(class, KreateDirector, "clear_data", .{ .names = &.{"path"} });
        members.add_method(class, KreateDirector, "render", .{
            .names = &.{ "path", "slots" },
            .optional = 1,
        });
    }

    fn register_language(class: anytype) void {
        members.add_method(class, KreateDirector, "set_language", .{ .names = &.{"code"} });
        members.add_method(class, KreateDirector, "get_language", .{});
        members.add_method(class, KreateDirector, "get_languages", .{});
        members.add_method(class, KreateDirector, "is_right_to_left", .{});
        members.add_method(class, KreateDirector, "get_cast", .{ .names = &.{"character"} });
    }

    pub const get_cast = cast.get_cast;
    pub const set_language = language.set_language;
    pub const get_language = language.get_language;
    pub const get_languages = language.get_languages;
    pub const is_right_to_left = language.is_right_to_left;
    pub const _notification = language.notification;
    pub const save_state = saving.save_state;
    pub const load_state = saving.load_state;
    pub const reset = saving.reset;
    pub const seed = saving.seed;
    pub const get_dropped = saving.get_dropped;
    pub const set_data = data_files_module.set_data;
    pub const translate_data = data_files_module.translate_data;
    pub const clear_data = data_files_module.clear_data;
    pub const render = rendering.render;
    pub const get_value = state_calls.get_value;
    pub const get_items = state_calls.get_items;
    pub const set_value = state_calls.set_value;
    pub const plural_of = state_calls.plural_of;
    pub const bind_function = bindings_module.bind_function;
    pub const bind_routine = bindings_module.bind_routine;
    pub const unbind = bindings_module.unbind;

    fn register_events(class: anytype) void {
        class.addEnum(events.Sent);
        members.add_method(class, KreateDirector, "talk", .{
            .names = &.{ "node", "settings", "sender", "drop_if_busy" },
            .optional = 3,
        });
        members.add_method(class, KreateDirector, "use", .{
            .names = &.{ "node", "item", "settings", "sender", "drop_if_busy" },
            .optional = 3,
        });
        members.add_method(class, KreateDirector, "happen", .{
            .names = &.{ "item", "settings", "sender", "drop_if_busy" },
            .optional = 3,
        });
        // What the engine calls.
        members.add_method(class, KreateDirector, "_node_added", .{
            .names = &.{ "node", "tree" },
        });
        members.add_method(class, KreateDirector, "_zone_entered", .{
            .names = &.{ "body", "zone" },
        });
        members.add_method(class, KreateDirector, "_clicked_2d", .{
            .names = &.{ "viewport", "event", "shape", "node" },
        });
        members.add_method(class, KreateDirector, "_clicked_3d", .{
            .names = &.{ "camera", "event", "position", "normal", "shape", "node" },
        });
    }

    pub const talk = events.talk;
    pub const use = events.use;
    pub const happen = events.happen;
    pub const _node_added = zones.node_added;
    pub const _zone_entered = zones.zone_entered;
    pub const _clicked_2d = zones.clicked_2d;
    pub const _clicked_3d = zones.clicked_3d;

    pub fn unregister(registry: *Registry) void {
        registry.removeClass(KreateDirector);
    }

    // lint: allow recursion: it calls the allocator's.
    pub fn create(allocator: *Allocator) !*KreateDirector {
        const director = try allocator.create(KreateDirector);
        director.* = .{
            .base = .init(),
            .allocator = allocator.*,
            .debug_log = .init(),
            .rules = .init(),
            .language_set = .init(),
            .dropped = .init(),
        };
        director.base.setInstance(KreateDirector, director);
        return director;
    }

    pub fn recreate(allocator: *Allocator, object: *Object) *KreateDirector {
        const director = allocator.create(KreateDirector) catch @panic("out of memory");
        director.* = .{
            .base = @ptrCast(object),
            .allocator = allocator.*,
            .debug_log = .init(),
            .rules = .init(),
            .language_set = .init(),
            .dropped = .init(),
        };
        director.base.setInstance(KreateDirector, director);
        return director;
    }

    // lint: allow recursion: it calls the base's and the allocator's.
    pub fn destroy(director: *KreateDirector, allocator: *Allocator) void {
        director.announcements.clear();
        director.actors.deinit(director.allocator);
        director.bindings.deinit(director.allocator);
        director.data_files.deinit(director.allocator);
        director.dropped.deinit();
        director.language_set.deinit();
        director.kept.clear(director.allocator);
        director.rules.deinit();
        if (director.reloading) |watched| watched.destroy(director.allocator);
        director.reloading = null;
        director.forget_story();
        director.debug_log.deinit();
        director.base.destroy();
        allocator.destroy(director);
    }

    /// Before the first scene is in the tree, so that its nodes' `_ready` finds the story.
    pub fn _enterTree(director: *KreateDirector) void {
        if (director.playing != null) return;
        director.load_story();
        zones.watch(director);
        // An exported game's story has no files to watch.
        const is_bundled = if (director.playing) |playing| playing.linking == null else false;
        if (!is_bundled) director.reloading = Reloading.create(director.allocator);
    }

    pub const _process = reloading_module.process;

    fn forget_story(director: *KreateDirector) void {
        const playing = director.playing orelse return;
        playing.deinit();
        director.allocator.destroy(playing);
        director.playing = null;
    }

    /// The story as its files are now, or as an exported game has it, from its beginning.
    pub fn load_story(director: *KreateDirector) void {
        assert(director.playing == null);
        var root: [variants.text_bytes_max]u8 = undefined;
        const folder = settings_module.story_folder(&root);
        var path: [settings_module.bundle_path_bytes_max]u8 = undefined;
        const source = source_of(folder, &path);
        var buffer: [reports.text_bytes_max]u8 = undefined;
        var errors: std.Io.Writer = .fixed(&buffer);
        const playing = director.allocator.create(PlayingStory) catch @panic("out of memory");
        director.playing = playing;
        const host = bindings_module.host_of(director);
        playing.init(director.allocator, source, host, &errors) catch |failure| {
            director.allocator.destroy(playing);
            director.playing = null;
            return report_unloaded(source, failure, errors.buffered());
        };
        const linked = playing.story.linked;
        director.actors = Actors.init(director.allocator, linked) catch @panic("out of memory");
        director.bindings = bindings_module.Bindings.init(director.allocator, linked) catch
            @panic("out of memory");
        director.data_files = data_files_module.DataFiles.init(director.allocator, linked) catch
            @panic("out of memory");
        director.debug_log.follow(&playing.story);
        // Else every game would shuffle alike.
        playing.story.seed(@truncate(godot.random.randi()));
        language.take_up(director);
    }

    /// A game that runs from the editor has the story's files, and an exported one the bundle that
    /// the export plugin made of them, at a path in `path`.
    fn source_of(
        folder: []const u8,
        path: *[settings_module.bundle_path_bytes_max]u8,
    ) PlayingStory.Source {
        const bundle = settings_module.bundle_path(folder, path);
        var editor: String = .fromLatin1("editor");
        defer editor.deinit();
        if (!Os.hasFeature(editor)) return .{ .bundle = bundle };
        // The editor's program also plays an exported pack, which is no folder on the disk.
        var project: String = .fromLatin1("res://");
        defer project.deinit();
        var place = ProjectSettings.globalizePath(project);
        defer place.deinit();
        return if (place.isEmpty()) .{ .bundle = bundle } else .{ .folder = folder };
    }

    fn report_unloaded(
        source: PlayingStory.Source,
        failure: playing_story.Error,
        errors: []const u8,
    ) void {
        const place = switch (source) {
            .folder, .bundle => |path| path,
            .files => unreachable,
        };
        switch (failure) {
            error.NotLinked => reports.story_errors(place, errors),
            error.NotAStory => reports.warned("no story in {s}: the project setting " ++
                "kreate/story names its folder", .{place}),
            error.NoBundle => reports.failed("the game has no story: {s} is missing, which an " ++
                "export from Godot's editor puts into it", .{place}),
            else => reports.failed("the story in {s} can't be loaded: {t}", .{ place, failure }),
        }
    }

    /// Tells the story of its level when the scene has changed: the scene's file, `fair.tscn`,
    /// is named as the level's folder (spec §8.9.1). Every call looks, as Godot says so only
    /// after the new scene's `_ready`, and nothing for the first one.
    pub fn look_at_scene(director: *KreateDirector) void {
        const story = &director.playing.?.story;
        const scene = director.base.getTree().?.getCurrentScene() orelse return;
        const id = scene.getInstanceId();
        if (director.scene_id == id or story.run.stepping) return;
        director.scene_id = id;
        var path = scene.getSceneFilePath();
        defer path.deinit();
        // A scene that a script built has no file: it is called what its root is.
        var name = scene.getName();
        defer name.deinit();
        var file_buffer: [variants.text_bytes_max]u8 = undefined;
        var name_buffer: [variants.text_bytes_max]u8 = undefined;
        const file = variants.bytes_of(path, &file_buffer) orelse "";
        const value: Variant = .init(StringName, name);
        defer value.deinit();
        const root = variants.text_of(value, &name_buffer) orelse "";
        const level = if (file.len > 0) std.fs.path.stem(file) else root;
        // Null for a scene that is no level of the story: a title screen, or a check.
        story.set_level(level) catch story.set_level(null) catch unreachable;
        director.actors.report_doubles(director.base.getTree().?);
    }

    /// As after a load, which leaves the story without a level.
    pub fn look_at_scene_again(director: *KreateDirector) void {
        director.scene_id = null;
        director.look_at_scene();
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
        const story = director.story_between_steps("would_play") orelse return false;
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
        if (!director.menu_heard) return false;
        if (index < 0 or index >= story.offered().len) return false;
        story.pick(@intCast(index)) catch |failure| {
            // A greyed one that has nothing to say: the menu keeps waiting (spec §8.5.6).
            if (failure == error.Refused) return false;
            director.report("pick", failure);
            return false;
        };
        director.forget_menu();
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
        if (story.run.stepping) {
            director.stop_kept = true;
            return;
        }
        const area = director.current_area();
        story.stop() catch |failure| return director.report("stop", failure);
        director.forget_menu();
        director.announce_end(area);
        director.go_on();
    }

    pub fn is_running(director: *KreateDirector) bool {
        const playing = director.playing orelse return false;
        return !playing.story.idle();
    }

    // Playing.

    /// Sends what the story has said, and plays its steps, until it waits for the game. A call
    /// from a handler leaves that to the call that sends.
    pub fn go_on(director: *KreateDirector) void {
        if (director.sending) return;
        director.sending = true;
        defer director.sending = false;
        for (0..signals_per_call_max) |_| {
            language.take_up(director);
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
        const playing = director.playing orelse return false;
        const run = &playing.story.run;
        if (playing.story.idle()) return false;
        if (run.waiting) return run.picked != kreate.state.none;
        return !run.use_waiting or run.resumed;
    }

    fn play_step(director: *KreateDirector) void {
        const story = &director.playing.?.story;
        const area = director.current_area();
        director.lines_told = 0;
        director.stop_kept = false;
        const played = story.step() catch |failure| {
            // What it printed before the error was said.
            director.announce_said();
            director.report("the story", failure);
            director.forget_menu();
            director.announce_end(area);
            return events.send_kept(director);
        };
        director.announce_said();
        switch (played.end) {
            .menu => director.announce_menu(),
            .waiting => bindings_module.announce_waiting(director),
            .finished, .ran_out => director.announce_end(played.area),
        }
        const goes_on = played.end == .menu or played.end == .waiting;
        if (director.stop_kept and goes_on) director.stop();
        events.send_kept(director);
    }

    /// Sends what waits while a step plays: the lines before a `host_call`, and the call.
    pub fn send_waiting(director: *KreateDirector) void {
        assert(director.sending and director.playing.?.story.run.stepping);
        for (0..announcements_max + 1) |_| {
            var next = director.announcements.take() orelse return;
            defer next.deinit();
            director.send(&next);
        }
        // No call from a handler adds to them before the step is over.
        unreachable;
    }

    /// Two handlers that answer each other never end: the run does.
    fn give_up(director: *KreateDirector) void {
        director.announcements.clear();
        director.forget_menu();
        const story = &director.playing.?.story;
        const area = director.current_area();
        story.stop() catch unreachable;
        reports.failed("{d} signals from one call: the handlers of a signal bring it about " ++
            "again. The run was stopped", .{signals_per_call_max});
        var finished: Announcement = .{ .run_finished = director.path_of(.{ .area = area }) };
        defer finished.deinit();
        director.send(&finished);
    }

    /// The record of the area that plays or played last.
    pub fn current_area(director: *const KreateDirector) u32 {
        return director.playing.?.story.current_area() orelse kreate.state.none;
    }

    // What the story says.

    pub fn announce(director: *KreateDirector, announcement: Announcement) void {
        if (director.announcements.add(announcement)) return;
        reports.failed("too many signals wait: one was dropped", .{});
    }

    pub fn announce_start(director: *KreateDirector) void {
        const story = &director.playing.?.story;
        assert(!story.idle());
        const area = director.path_of(.{ .area = director.current_area() });
        director.announce(.{ .run_started = area });
    }

    /// A run in the area `area` has ended; an event that waited for that may have barked, or
    /// started the next one (spec §8.7.5).
    fn announce_end(director: *KreateDirector, area: u32) void {
        const story = &director.playing.?.story;
        director.announce(.{ .run_finished = director.path_of(.{ .area = area }) });
        director.announce_lines(&story.run.bark, 0, true);
        if (!story.idle()) director.announce_start();
    }

    /// Tells of the lines that the step has printed since the last time.
    pub fn announce_said(director: *KreateDirector) void {
        const output = &director.playing.?.story.run.output;
        assert(director.lines_told <= output.lines_count);
        director.announce_lines(output, director.lines_told, false);
        director.lines_told = output.lines_count;
    }

    pub fn announce_lines(
        director: *KreateDirector,
        output: *const Output,
        first: u32,
        barks: bool,
    ) void {
        const story = &director.playing.?.story;
        for (first..output.lines_count) |place| {
            const index: u32 = @intCast(place);
            const speaker_id = director.speaker_of(&output.lines[index]);
            const line: *KreateLine = .of(&director.allocator, story, output, index, speaker_id);
            director.announce(if (barks) .{ .bark = line } else .{ .line = line });
        }
    }

    /// The menu that waits, unless the game has heard of it as it is.
    fn announce_menu(director: *KreateDirector) void {
        const story = &director.playing.?.story;
        const offered = story.offered();
        assert(offered.len > 0);
        const hash = menu_hash(story);
        if (director.menu_told == hash) return;
        director.menu_told = hash;
        director.menu_heard = false;
        var options = variants.array_of(KreateOption);
        for (offered, 0..) |*one, place| {
            const index: u32 = @intCast(place);
            const speaker_id = director.speaker_of(&story.run.menu.lines[one.title]);
            const option: *KreateOption = .of(&director.allocator, story, index, speaker_id);
            defer option.release();
            variants.append(&options, .init(*KreateOption, option));
        }
        director.announce(.{ .options = .{ .list = options, .hash = hash } });
    }

    /// Tells of what a loaded state waits for: a pick, or the end of a use.
    pub fn announce_what_waits(director: *KreateDirector) void {
        const story = &director.playing.?.story;
        director.refresh_menu();
        if (story.waiting_use() != null and !story.run.resumed) {
            bindings_module.announce_waiting(director);
        }
    }

    /// Tells of the menu that waits again if a bark or the game changed it (spec §8.8.7).
    pub fn refresh_menu(director: *KreateDirector) void {
        const story = &director.playing.?.story;
        if (story.offered().len > 0 and story.run.picked == kreate.state.none) {
            director.announce_menu();
        } else director.forget_menu();
    }

    pub fn forget_menu(director: *KreateDirector) void {
        director.menu_told = null;
        director.menu_heard = false;
    }

    /// The node that speaks `line`, by its ID.
    fn speaker_of(director: *const KreateDirector, line: *const kreate.output.Line) ?u64 {
        const tree = director.base.getTree() orelse return null;
        return director.actors.speaker_of(tree, line.speaker, line.sender);
    }

    fn send(director: *KreateDirector, announcement: *const Announcement) void {
        switch (announcement.*) {
            .run_started => |area| director.emit("run_started", .init(String, area)),
            .line => |line| director.emit("line", .init(*KreateLine, line)),
            .bark => |line| director.emit("bark", .init(*KreateLine, line)),
            .options => |options| {
                // It went, or changed, while its signal waited.
                if (director.menu_told != options.hash) return;
                director.menu_heard = true;
                director.emit("options", .init(Array, options.list));
            },
            .unanswered => |event| {
                const name: Variant = .init(StringName, .fromLatin1(@tagName(event.event), true));
                defer name.deinit();
                const id = event.node_id orelse 0;
                const node: Variant = .init(?*Node, actors_module.node_of(id));
                const item: Variant = .init(StringName, event.item);
                defer item.deinit();
                const signal: StringName = .fromComptimeLatin1("unanswered");
                _ = Object.upcast(director.base).emitRaw(signal, .{ name, node, item });
            },
            .host_call => |call| {
                const routine: Variant = .init(String, call.routine);
                defer routine.deinit();
                const arguments: Variant = .init(Array, call.arguments);
                defer arguments.deinit();
                const waits: Variant = .init(bool, call.waits);
                const signal: StringName = .fromComptimeLatin1("host_call");
                const base = Object.upcast(director.base);
                _ = base.emitRaw(signal, .{ routine, arguments, waits });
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

    /// The story that `call` is about, told of the scene that is loaded now. Null for a call
    /// from a bound function, which may change nothing.
    pub fn story_for(director: *KreateDirector, call: []const u8) ?*kreate.Story {
        if (director.asking) {
            reports.failed("{s}: not from a bound function, which may only read", .{call});
            return null;
        }
        const story = director.story_to_read(call) orelse return null;
        director.look_at_scene();
        return story;
    }

    /// The story that `call` changes as a whole: not in the middle of a step.
    pub fn story_between_steps(director: *KreateDirector, call: []const u8) ?*kreate.Story {
        const story = director.story_for(call) orelse return null;
        if (!story.run.stepping) return story;
        reports.failed("{s}: not from a handler of host_call, as a step of the story plays", .{
            call,
        });
        return null;
    }

    pub fn story_to_read(director: *KreateDirector, call: []const u8) ?*kreate.Story {
        if (director.playing) |playing| return &playing.story;
        reports.failed("{s}: no story is loaded", .{call});
        return null;
    }

    /// The name of `item` in the story, if it has an item of that name.
    pub fn item_of(director: *KreateDirector, call: []const u8, item: StringName) ?[]const u8 {
        const story = &director.playing.?.story;
        var buffer: [variants.text_bytes_max]u8 = undefined;
        const value: Variant = .init(StringName, item);
        defer value.deinit();
        const name = variants.text_of(value, &buffer) orelse "";
        if (name.len > 0) if (story.find_item(name)) |found| {
            const tree = &story.linked.tree;
            return tree.strings.get(tree.declarations[found].name);
        };
        reports.failed("{s}: no item is called '{s}'", .{ call, name });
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

    // What a load or a replaced data file dropped.

    pub fn forget_dropped(director: *KreateDirector) void {
        director.dropped.clear();
    }

    pub fn note_dropped(
        director: *KreateDirector,
        comptime format: []const u8,
        arguments: anytype,
    ) void {
        var buffer: [3 * variants.text_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        writer.print(format, arguments) catch {};
        // A name of a save's may be cut in the middle of a character, or be none.
        var text = String.fromUtf8(writer.buffered()) catch return;
        defer text.deinit();
        _ = director.dropped.append(text);
    }

    pub fn report_dropped(director: *KreateDirector, call: []const u8, count: u32) void {
        if (count == 0) return;
        assert(director.dropped.size() <= count);
        reports.warned("{s}: dropped what the story no longer has, {d} in all: get_dropped " ++
            "names it", .{ call, count });
    }

    /// The path of an area or a routine of the story; empty for an area's record of none.
    pub fn path_of(director: *const KreateDirector, place: kreate.run.Place) String {
        if (place == .area and place.area == kreate.state.none) return .init();
        var buffer: [variants.text_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A path fits: an area's is a key of a save too.
        director.playing.?.story.write_place(place, &writer) catch unreachable;
        return variants.string_of(writer.buffered());
    }

    /// A call the story refused, or an error it met while it played, and where.
    pub fn report(director: *KreateDirector, call: []const u8, failure: anyerror) void {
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
