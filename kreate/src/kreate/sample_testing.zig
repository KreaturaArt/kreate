//! The samples' scripted paths, the host's calls each script names, and what plays them:
//! samples_test.zig plays them to their golden transcripts, and the package's parity test
//! (test/parity.zig) on a story linked at run time and on the same one embedded. For tests
//! alone, as the compiler's `sample_testing`.

const std = @import("std");
const assert = std.debug.assert;
const limits = @import("core").limits;
const kreate_data = @import("kreate_data");
const runtime = @import("runtime");
const events = @import("events.zig");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");
const state_module = @import("state.zig");

const Story = story_module.Story;
const Host = story_module.Host;
const EventSetting = story_module.EventSetting;
const Value = runtime.values.Value;
const Heap = runtime.values.Heap;
const Linked = @import("compiler").story_linked.Linked;

/// The sample at a path under `../samples/`, linked with `kreate.link`.
pub const link_sample = kreate_testing.link_sample;
pub const story_of = kreate_testing.story_of;

/// What the host does next: `seed 11`, `level map` (`level` alone for none), `start
/// map.ferry`, `happen attempt_begins spent=.owl`, `pick 2` (from 1), `resume`, `set
/// chosen = .hare` (a variable, as during a waiting use), `function hp = 5` (what a bound
/// extern function gives from now on, whatever its arguments) or `data relics
/// stair/tests/daily_relics.ziggy` (a replaced data file).
pub const Action = union(enum) {
    seed: i32,
    level: ?[]const u8,
    start: []const u8,
    send: Event,
    pick: u32,
    @"resume",
    set: Named,
    function: Named,
    data: Replacement,
};

/// A data file's path in the story, and that of the document that replaces its own, from
/// `../samples/`.
pub const Replacement = struct { path: []const u8, file: []const u8 };

/// `talk fair.fenn`, `use fair.board lantern` or `happen knock who=2`: an event, its actor by
/// its path or its handle.
pub const Event = struct {
    kind: events.Kind,
    actor: ?[]const u8 = null,
    item: ?[]const u8 = null,
    settings: []const Named = &.{},
};

/// A name and a value: an event's setting, a variable's path or an extern function's name.
pub const Named = struct { name: []const u8, value: Literal };

pub const Literal = union(enum) {
    whole: i32,
    decimal: f32,
    truth: bool,
    /// An item by its name.
    item: []const u8,
    text: []const u8,

    fn value(literal: Literal, story: *const Story, heap: *Heap) !Value {
        return switch (literal) {
            .whole => |whole| .{ .whole = whole },
            .decimal => |decimal| .{ .decimal = decimal },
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
            .decimal => |decimal| try writer.print("{d}", .{decimal}),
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
pub const steps_per_action_max = 64;
const functions_max = 8;

/// A host that binds the script's extern functions and every extern routine, and writes
/// each use as it happens, `= use name(arguments)`, before the lines of its step; a
/// waiting use's `= waiting` follows them. Other extern functions give their fallbacks.
pub const Recorder = struct {
    writer: *std.Io.Writer,
    linked: *const Linked,
    functions: []const Named,
    values: [functions_max]Literal = undefined,
    /// Set once the story is made: a function's item is one of its.
    story: ?*const Story = null,
    /// What the documents a `data` action puts in the story take: they stay to its end.
    arena: ?std.mem.Allocator = null,
    failed: bool = false,

    pub fn init(writer: *std.Io.Writer, linked: *const Linked, functions: []const Named) Recorder {
        assert(functions.len <= functions_max);
        var recorder: Recorder = .{ .writer = writer, .linked = linked, .functions = functions };
        for (functions, recorder.values[0..functions.len]) |function, *literal| {
            literal.* = function.value;
        }
        return recorder;
    }

    pub fn host(recorder: *Recorder) Host {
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
    ) runtime.evaluate.Error!?Value {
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

/// Plays `action` on `story`, and the steps it starts.
pub fn act(story: *Story, recorder: *Recorder, action: Action) !void {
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
        .send => |sent| try send_event(story, writer, sent),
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
        .data => |replacement| try replace(story, recorder, &replacement),
    }
    try advance(story, writer);
}

/// Replaces a data file, and writes what the replacement dropped.
fn replace(story: *Story, recorder: *Recorder, replacement: *const Replacement) !void {
    const writer = recorder.writer;
    const arena = recorder.arena.?;
    try writer.print("> data {s} {s}\n", .{ replacement.path, replacement.file });
    const io = std.testing.io;
    var samples = try std.Io.Dir.cwd().openDir(io, "../samples", .{});
    defer samples.close(io);
    const limit: std.Io.Limit = .limited(limits.data_file_bytes_max);
    const bytes = try samples.readFileAlloc(io, replacement.file, arena, limit);
    const memory_bytes: usize = @intCast(Story.data_memory_bytes(bytes.len));
    const alignment = comptime std.mem.Alignment.fromByteUnits(story_module.alignment_max);
    const memory = try arena.alignedAlloc(u8, alignment, memory_bytes);
    var diagnostic: kreate_data.Diagnostic = .{};
    var lost: [8]Story.Lost = undefined;
    const replaced = try story.set_data(replacement.path, bytes, memory, &diagnostic, &lost);
    for (replaced.lost) |item| {
        try writer.print("= lost {t} ", .{item});
        try story.write_lost(item, writer);
        try writer.writeAll("\n");
    }
}

/// Sends `given`, `> happen item who=2`, and writes how it was sent and a bark's lines.
fn send_event(story: *Story, writer: *std.Io.Writer, given: Event) !void {
    assert(given.settings.len <= 8);
    try writer.print("> {t}", .{given.kind});
    if (given.actor) |actor| try writer.print(" {s}", .{actor});
    if (given.item) |item| try writer.print(" {s}", .{item});
    var words: [64]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    var settings: [8]EventSetting = undefined;
    for (given.settings, settings[0..given.settings.len]) |setting, *event_setting| {
        const value = try setting.value.value(story, &heap);
        event_setting.* = .{ .name = setting.name, .value = value };
        try writer.print(" {s}=", .{setting.name});
        try setting.value.write(writer);
    }
    try writer.writeAll("\n");
    const sent = story.send(given.kind, given.actor, given.item, .{
        .settings = settings[0..given.settings.len],
        .heap = &heap,
    }) catch |failure| {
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

fn named_item(name: []const u8, value: []const u8) Named {
    return .{ .name = name, .value = .{ .item = value } };
}

fn named_whole(name: []const u8, value: i32) Named {
    return .{ .name = name, .value = .{ .whole = value } };
}

fn named_decimal(name: []const u8, value: f32) Named {
    return .{ .name = name, .value = .{ .decimal = value } };
}

fn named_truth(name: []const u8, value: bool) Named {
    return .{ .name = name, .value = .{ .truth = value } };
}

fn event(name: []const u8, settings: []const Named) Action {
    return .{ .send = .{ .kind = .happen, .item = name, .settings = settings } };
}

fn about(kind: events.Kind, actor: []const u8) Action {
    return .{ .send = .{ .kind = kind, .actor = actor } };
}

fn use(actor: []const u8, item: []const u8) Action {
    return .{ .send = .{ .kind = .use, .actor = actor, .item = item } };
}

/// Each script follows its sample's `.krtest` where one exists.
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
        .{ .seed = 4 }, .{ .start = "lighthouse" }, .{ .pick = 3 }, .{ .pick = 2 },
        .{ .pick = 2 }, .{ .pick = 2 },             .{ .pick = 1 }, .{ .pick = 1 },
        .{ .pick = 1 }, .{ .pick = 4 },             .{ .pick = 1 }, .{ .pick = 1 },
        .{ .pick = 1 }, .{ .pick = 1 },
    } },
    .{
        .path = "story",
        .stem = "story",
        .actions = &.{
            .{ .seed = 7 },
            .{ .level = "harbour" },
            about(.talk, "harbour.mara"),
            .{ .pick = 1 },
            .{ .pick = 1 },
            .{ .pick = 1 },
            .{ .pick = 1 },
            .{ .pick = 1 },
            about(.talk, "harbour.mara"),
            .{ .pick = 1 },
            .{ .pick = 1 },
            .{ .pick = 1 },
            .{ .pick = 1 },
            .{ .pick = 2 },
            .{ .level = "market" },
            about(.enter, "MarketGate"),
            .{ .pick = 1 },
            .{ .pick = 2 },
            about(.talk, "Hilde"),
            .{ .pick = 1 },
            .{ .pick = 1 },
            .{ .pick = 2 },
            .{ .level = "fair" },
            about(.talk, "fair.coll"),
            .{ .pick = 1 },
            about(.talk, "fair.fenn"),
            event("fireworks", &.{}),
            .{ .pick = 2 },
            .{ .pick = 2 },
            about(.near, "fair.tam"),
            // Pip's own level has no line for him; the fair does, and answers after the stall.
            about(.talk, "harbour.pip"),
            .{ .pick = 1 },
            .{ .pick = 4 },
            .{ .pick = 1 },
            about(.near, "harbour.pip"),
            use("fair.board", "lantern"),
            .{ .pick = 1 },
            .{ .level = "market" },
            about(.talk, "harbour.pip"),
            use("Wren", "herring"),
        },
    },
    .{ .path = "cabin", .stem = "cabin", .actions = &.{
        .{ .seed = 3 },
        .{ .level = "table" },
        event("attempt_begins", &.{}),
        event("round_begins", &.{}),
        .@"resume",
        event("sacrificed", &.{named_item("spent", "hare")}),
        event("sacrificed", &.{named_item("spent", "moth")}),
        about(.talk, "wick"),
        .{ .pick = 1 },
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
        about(.talk, "wick"),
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
        about(.talk, "shallows.brute"),
        event("attempt_ended", &.{named_whole("reached", 2)}),
        .{ .data = .{ .path = "relics", .file = "stair/tests/daily_relics.ziggy" } },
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
        event("attempt_lost", &.{ named_decimal("miles", 3.5), named_item("stops", "event") }),
        event("attempt_begins", &.{}),
        .{ .level = "map" },
        .{ .start = "map.moth_glade" },
        .{ .pick = 1 },
        .@"resume",
        .{ .level = "table" },
        event("card_sacrificed", &.{named_item("spent", "lantern_moth")}),
    } },
};
