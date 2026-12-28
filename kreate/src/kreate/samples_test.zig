//! The samples played (M4.1): each sample plays a scripted path, the host's calls a script
//! names, to the golden transcript `test/transcripts/STEM.txt`. Between the actions the
//! state saves, loads into a new story and hashes the same.

const std = @import("std");
const assert = std.debug.assert;
const testing = std.testing;
const runtime = @import("runtime");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");
const state_module = @import("state.zig");

const Story = story_module.Story;
const Host = story_module.Host;
const EventSetting = story_module.EventSetting;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Linked = @import("compiler").story_linked.Linked;

pub const golden_path = "test/transcripts";

/// What the host does next: `seed 11`, `level map` (`level` alone for none), `start
/// map.ferry`, `happen attempt_begins spent=.owl`, `pick 2` (from 1), `resume`, `set
/// chosen = .hare` (a variable, as during a waiting use) or `function hp = 5` (what a bound
/// extern function gives from now on, whatever its arguments).
pub const Action = union(enum) {
    seed: i32,
    level: ?[]const u8,
    start: []const u8,
    happen: Happen,
    pick: u32,
    @"resume",
    set: Named,
    function: Named,
};

pub const Happen = struct { item: []const u8, settings: []const Named = &.{} };

/// A name and a value: an event's setting, a variable's path or an extern function's name.
pub const Named = struct { name: []const u8, value: Literal };

pub const Literal = union(enum) {
    whole: i32,
    truth: bool,
    /// An item by its name.
    item: []const u8,
    text: []const u8,

    fn value(literal: Literal, story: *const Story, heap: *Heap) !Value {
        return switch (literal) {
            .whole => |whole| .{ .whole = whole },
            .truth => |truth| .{ .truth = truth },
            .item => |item| story.item_value(
                story.find_item(item) orelse return error.TestUnexpectedResult,
                heap,
            ),
            .text => |text| Heap.add_text(heap, text),
        };
    }

    fn write(literal: Literal, writer: *std.Io.Writer) !void {
        switch (literal) {
            .whole => |whole| try writer.print("{d}", .{whole}),
            .truth => |truth| try writer.print("{}", .{truth}),
            .item => |item| try writer.print(".{s}", .{item}),
            .text => |text| try writer.print("\"{s}\"", .{text}),
        }
    }
};

pub const Script = struct {
    /// The sample's path under `../samples/`.
    path: []const u8,
    /// The stem of its golden transcript.
    stem: []const u8,
    /// The extern functions the host binds, by their names, and what each gives first.
    functions: []const Named = &.{},
    actions: []const Action,
};

/// The most steps one action plays: a run ended by a step can answer queued events, which
/// start runs of their own.
const steps_per_action_max = 64;
const functions_max = 8;

/// A host that binds the script's extern functions and every extern routine, and writes
/// each use as it happens, `= use name(arguments)`, before the lines of its step; a
/// waiting use's `= waiting` follows them. Other extern functions give their fallbacks.
const Recorder = struct {
    writer: *std.Io.Writer,
    linked: *const Linked,
    functions: []const Named,
    values: [functions_max]Literal = undefined,
    story: ?*const Story = null,
    failed: bool = false,

    fn init(writer: *std.Io.Writer, linked: *const Linked, functions: []const Named) Recorder {
        assert(functions.len <= functions_max);
        var recorder: Recorder = .{ .writer = writer, .linked = linked, .functions = functions };
        for (functions, recorder.values[0..functions.len]) |function, *literal| {
            literal.* = function.value;
        }
        return recorder;
    }

    fn host(recorder: *Recorder) Host {
        return .{
            .context = recorder,
            .binds_function = binds_function,
            .call_function = call_function,
            .binds_routine = binds_routine,
            .call_routine = call_routine,
        };
    }

    /// The place in `functions` of the function of record `function`, or null.
    fn find(recorder: *const Recorder, function: u32) ?u32 {
        const tree = &recorder.linked.tree;
        const declaration = recorder.linked.tables.functions[function].declaration.to_int();
        const name = tree.strings.get(tree.declarations[declaration].name);
        for (recorder.functions, 0..) |bound, place| {
            if (std.mem.eql(u8, bound.name, name)) return @intCast(place);
        }
        return null;
    }

    fn set(recorder: *Recorder, name: []const u8, literal: Literal) !void {
        for (recorder.functions, 0..) |bound, place| {
            if (!std.mem.eql(u8, bound.name, name)) continue;
            recorder.values[place] = literal;
            return;
        }
        return error.TestUnexpectedResult;
    }

    fn binds_function(context: ?*anyopaque, function: u32) bool {
        const recorder: *Recorder = @ptrCast(@alignCast(context.?));
        return recorder.find(function) != null;
    }

    fn call_function(
        context: ?*anyopaque,
        function: u32,
        arguments: []const Value,
        heap: *Heap,
    ) runtime.evaluate.Error!Value {
        _ = arguments;
        const recorder: *Recorder = @ptrCast(@alignCast(context.?));
        const place = recorder.find(function).?;
        return recorder.values[place].value(recorder.story.?, heap) catch {
            recorder.failed = true;
            return error.TypeMismatch;
        };
    }

    fn binds_routine(context: ?*anyopaque, routine: u32) bool {
        _ = context;
        _ = routine;
        return true;
    }

    fn call_routine(
        context: ?*anyopaque,
        story: *Story,
        routine: u32,
        arguments: []const Value,
        heap: *const Heap,
    ) void {
        const recorder: *Recorder = @ptrCast(@alignCast(context.?));
        write_use(story, recorder.writer, routine, arguments, heap) catch {
            recorder.failed = true;
        };
    }
};

/// `= use name(arguments)`, each argument as it prints.
fn write_use(
    story: *const Story,
    writer: *std.Io.Writer,
    routine: u32,
    arguments: []const Value,
    heap: *const Heap,
) !void {
    assert(routine < story.linked.tables.routines.len);
    const tree = &story.linked.tree;
    const declaration = story.linked.tables.routines[routine].declaration.to_int();
    try writer.print("= use {s}(", .{tree.strings.get(tree.declarations[declaration].name)});
    try kreate_testing.write_arguments(story, writer, arguments, heap);
    try writer.writeAll(")\n");
}

/// The transcript of `script`: each action, `> pick 2`, then what it played.
pub fn play(arena: std.mem.Allocator, script: *const Script, writer: *std.Io.Writer) !void {
    assert(script.actions.len > 0);
    const linked = try kreate_testing.link_sample(arena, script.path);
    var recorder: Recorder = .init(writer, linked, script.functions);
    const story = try kreate_testing.story_of(arena, linked, recorder.host());
    recorder.story = story;
    // The story a save loads into: it binds the same, and never plays.
    const loaded = try kreate_testing.story_of(arena, linked, recorder.host());
    var level: ?[]const u8 = null;
    for (script.actions) |action| {
        if (action == .level) level = action.level;
        try act(story, &recorder, action);
        try expect_round_trip(arena, story, loaded, level);
    }
    try testing.expect(!recorder.failed);
}

/// Plays `action` on `story`, and the steps it starts.
fn act(story: *Story, recorder: *Recorder, action: Action) !void {
    const writer = recorder.writer;
    switch (action) {
        .seed => |seed| {
            try writer.print("> seed {d}\n", .{seed});
            story.seed(seed);
        },
        .level => |level| {
            try writer.print("> level {s}\n", .{level orelse ""});
            try story.set_level(level);
        },
        .start => |path| {
            try writer.print("> start {s}\n", .{path});
            const area = story.find_area(path) orelse return error.TestUnexpectedResult;
            const heap: Heap = .{ .words = &.{} };
            story.start(area, &.{}, &heap) catch |failure| {
                return kreate_testing.write_failure(story, writer, failure);
            };
        },
        .happen => |happen| try send(story, writer, happen),
        .pick => |place| {
            try writer.print("> pick {d}\n", .{place});
            story.pick(place - 1) catch |failure| {
                return writer.print("= error {t}\n", .{failure});
            };
        },
        .@"resume" => {
            try writer.writeAll("> resume\n");
            story.@"resume"() catch |failure| {
                return writer.print("= error {t}\n", .{failure});
            };
        },
        .set => |set| {
            try writer.print("> set {s} = ", .{set.name});
            try set.value.write(writer);
            try writer.writeAll("\n");
            var words: [64]u64 = undefined;
            var heap: Heap = .{ .words = &words };
            const value = try set.value.value(story, &heap);
            story.set_value(set.name, value, &heap) catch |failure| {
                return writer.print("= error {t}\n", .{failure});
            };
        },
        .function => |function| {
            try writer.print("> function {s} = ", .{function.name});
            try function.value.write(writer);
            try writer.writeAll("\n");
            try recorder.set(function.name, function.value);
        },
    }
    try advance(story, writer);
}

/// Sends `happen`, `> happen item who=2`, and writes how it was sent and a bark's lines.
fn send(story: *Story, writer: *std.Io.Writer, happen: Happen) !void {
    assert(happen.settings.len <= 8);
    try writer.print("> happen {s}", .{happen.item});
    var words: [64]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    var settings: [8]EventSetting = undefined;
    for (happen.settings, settings[0..happen.settings.len]) |setting, *event_setting| {
        const value = try setting.value.value(story, &heap);
        event_setting.* = .{ .name = setting.name, .value = value };
        try writer.print(" {s}=", .{setting.name});
        try setting.value.write(writer);
    }
    try writer.writeAll("\n");
    const given = settings[0..happen.settings.len];
    const sent = story.happen(happen.item, given, &heap, false) catch |failure| {
        return kreate_testing.write_failure(story, writer, failure);
    };
    try writer.print("= {t}\n", .{sent});
    try kreate_testing.write_lines(story, &story.run.bark, writer);
}

/// Plays steps while the run neither idles nor waits for the host.
fn advance(story: *Story, writer: *std.Io.Writer) !void {
    for (0..steps_per_action_max) |_| {
        const run = &story.run;
        const pending = run.picked != state_module.none or run.resumed;
        if (story.idle() or (run.waiting or run.use_waiting) and !pending) return;
        try kreate_testing.write_steps(story, writer, &.{});
    }
    return error.TestUnexpectedResult;
}

/// `story`'s state saves, loads into `loaded` and saves to the same bytes there.
fn expect_round_trip(
    arena: std.mem.Allocator,
    story: *const Story,
    loaded: *Story,
    level: ?[]const u8,
) !void {
    const bytes = try arena.alloc(u8, @intCast(try story.save_bytes()));
    var writer: std.Io.Writer = .fixed(bytes);
    try story.save_state(&writer);
    var dropped: [4]Story.Dropped = undefined;
    const result = try loaded.load_state(bytes, &dropped);
    try testing.expectEqual(0, result.dropped_count);
    try loaded.set_level(level);
    try testing.expectEqual(try story.state_hash(), try loaded.state_hash());
}

/// Checks `script`'s transcript against its golden.
fn expect_golden(script: *const Script) !void {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var text: std.Io.Writer.Allocating = .init(arena);
    play(arena, script, &text.writer) catch |failure| {
        std.debug.print("{s} failed after:\n{s}", .{ script.stem, text.written() });
        return failure;
    };
    const actual = text.written();
    const io = testing.io;
    var goldens = try std.Io.Dir.cwd().openDir(io, golden_path, .{});
    defer goldens.close(io);
    const name = try std.fmt.allocPrint(arena, "{s}.txt", .{script.stem});
    const read = goldens.readFileAlloc(io, name, arena, .limited(1024 * 1024));
    const expected = read catch |failure| {
        std.debug.print("no golden {s}: {t}; the transcript:\n{s}", .{ name, failure, actual });
        return failure;
    };
    try testing.expectEqualStrings(expected, actual);
}

fn named_item(name: []const u8, value: []const u8) Named {
    return .{ .name = name, .value = .{ .item = value } };
}

fn named_whole(name: []const u8, value: i32) Named {
    return .{ .name = name, .value = .{ .whole = value } };
}

fn named_truth(name: []const u8, value: bool) Named {
    return .{ .name = name, .value = .{ .truth = value } };
}

fn event(name: []const u8, settings: []const Named) Action {
    return .{ .happen = .{ .item = name, .settings = settings } };
}

/// Each script follows its sample's `.krtest` where one exists. Left out: `story`, which
/// sends actor events (`enter`, `talk`, `near`, `use`) from its first step, and M4.2
/// builds them. `cabin` and `stair` leave out their `talk`s, and `stair` its replaced data
/// file (`tests/daily_relics.ziggy`). `with` doesn't join side cues before M4.2 either, so
/// `00_showcase` shows no aside, and `03_lighthouse_night` never leaves its kitchen.
pub const scripts = [_]Script{
    .{ .path = "00_showcase.krt", .stem = "00_showcase", .actions = &.{
        .{ .seed = 1 },        .{ .start = "stall" }, .{ .pick = 2 }, .{ .pick = 1 },
        .{ .start = "stall" }, .{ .pick = 1 },
    } },
    .{ .path = "01_last_ferry.krt", .stem = "01_last_ferry", .actions = &.{
        .{ .seed = 2 }, .{ .start = "harbour" }, .{ .pick = 1 }, .{ .pick = 1 },
        .{ .pick = 1 }, .{ .pick = 1 },          .{ .pick = 1 }, .{ .pick = 1 },
        .{ .pick = 1 },
    } },
    .{ .path = "02_market_days", .stem = "02_market_days", .actions = &.{
        .{ .seed = 3 }, .{ .start = "morning" }, .{ .pick = 1 }, .{ .pick = 1 },
        .{ .pick = 1 }, .{ .pick = 1 },          .{ .pick = 1 }, .{ .pick = 1 },
        .{ .pick = 1 }, .{ .pick = 1 },
    } },
    .{ .path = "03_lighthouse_night", .stem = "03_lighthouse_night", .actions = &.{
        .{ .seed = 4 }, .{ .start = "lighthouse" }, .{ .pick = 1 }, .{ .pick = 1 },
        .{ .pick = 1 }, .{ .pick = 1 },
    } },
    .{ .path = "cabin", .stem = "cabin", .actions = &.{
        .{ .seed = 3 },
        .{ .level = "table" },
        event("attempt_begins", &.{}),
        event("round_begins", &.{}),
        .@"resume",
        event("sacrificed", &.{named_item("spent", "hare")}),
        event("sacrificed", &.{named_item("spent", "moth")}),
        event("reached_embers", &.{}),
        .{ .pick = 1 },
        .{ .set = named_item("chosen", "hare") },
        .@"resume",
        .{ .pick = 1 },
        event("player_lost", &.{}),
        .{ .set = .{ .name = "keepsake_name", .value = .{ .text = "Old Tom" } } },
        .@"resume",
        event("attempt_begins", &.{}),
        event("sacrificed", &.{named_item("spent", "raven")}),
    } },
    .{ .path = "stair", .stem = "stair", .functions = &.{
        named_whole("hp", 60),
        named_whole("gold", 99),
        named_truth("has_relic", false),
        named_truth("won_fight", true),
    }, .actions = &.{
        .{ .seed = 11 },
        event("attempt_begins", &.{}),
        .{ .pick = 1 },
        .{ .level = "shallows" },
        .{ .function = named_whole("hp", 5) },
        .{ .start = "shallows.sunken_chapel" },
        .{ .pick = 1 },
        .{ .pick = 2 },
        .{ .function = named_whole("gold", 10) },
        .{ .start = "shallows.wager_pit" },
        .{ .pick = 1 },
        .{ .pick = 2 },
        .{ .function = named_whole("gold", 99) },
        .{ .start = "shallows.wager_pit" },
        .{ .pick = 1 },
        .{ .pick = 1 },
        .{ .function = named_truth("won_fight", true) },
        .@"resume",
        event("attempt_ended", &.{named_whole("reached", 2)}),
        event("attempt_begins", &.{}),
        .{ .pick = 3 },
    } },
    .{ .path = "road", .stem = "road", .functions = &.{named_whole("gold", 50)}, .actions = &.{
        .{ .seed = 5 },
        .{ .level = "trail" },
        event("run_begins", &.{}),
        event("node_entered", &.{named_item("kind", "event")}),
        .{ .start = "trail.toll_bridge" },
        .{ .pick = 1 },
        .@"resume",
        event("card_sacrificed", &.{named_item("spent", "eel")}),
        event("card_sacrificed", &.{named_item("spent", "crab")}),
        event("run_lost", &.{}),
        event("run_begins", &.{}),
    } },
    .{ .path = "cardgame-workflow", .stem = "cardgame-workflow", .functions = &.{
        named_whole("gold", 40),
        named_whole("candles", 3),
        named_whole("deck_count", 1),
        named_truth("affords", true),
    }, .actions = &.{
        .{ .seed = 11 },
        .{ .level = "map" },
        event("attempt_begins", &.{}),
        event("node_entered", &.{named_item("kind", "event")}),
        .{ .start = "map.ferry" },
        .{ .pick = 1 },
        .@"resume",
        .{ .function = named_truth("affords", false) },
        .{ .start = "map.ferry" },
        .{ .pick = 1 },
        .{ .pick = 2 },
        .@"resume",
        .{ .level = "table" },
        event("fight_begins", &.{named_item("opening", "stoat")}),
        .@"resume",
        event("card_sacrificed", &.{named_item("spent", "owl")}),
        event("card_sacrificed", &.{named_item("spent", "moth")}),
        event("attempt_lost", &.{}),
        event("attempt_begins", &.{}),
        .{ .level = "map" },
        .{ .start = "map.moth_glade" },
        .{ .pick = 1 },
        .@"resume",
        .{ .level = "table" },
        event("card_sacrificed", &.{named_item("spent", "lantern_moth")}),
    } },
};

test "the samples play their scripted paths to their golden transcripts" {
    var failures: u32 = 0;
    for (&scripts) |*script| expect_golden(script) catch |failure| {
        std.debug.print("{s}: {t}\n", .{ script.stem, failure });
        failures += 1;
    };
    try testing.expectEqual(0, failures);
}
