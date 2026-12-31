//! A story a host plays (spec §11.3): a linked story and its state, in one block of memory
//! the host gives at init, sized by the story (`memory_bytes`). Nothing allocates after it.
//!
//! A new story has every folder's and character's variable at its starting value (§4.2.1),
//! worked out on the data as it ships; an area's variables wait for its first visit. Each of
//! the host's calls (§11.1) is here, and does its work in the file it names: runs in run.zig
//! and rows.zig, events in events.zig, saves in saves.zig and loads.zig.

const std = @import("std");
const assert = std.debug.assert;
const core = @import("core");
const limits = core.limits;
const runtime = @import("runtime");
const compiler = @import("compiler");
const kreate_data = @import("kreate_data");
const state_module = @import("state.zig");
const places_module = @import("places.zig");
const streams = @import("streams.zig");
const host_module = @import("host.zig");
const run_module = @import("run.zig");
const output_module = @import("output.zig");
const trials = @import("trials.zig");
const previews = @import("preview.zig");
const events = @import("events.zig");
const resets = @import("resets.zig");
const saves = @import("saves.zig");
const loads = @import("loads.zig");
const reloads = @import("reloads.zig");
const replacements = @import("replacements.zig");
const reads = @import("reads.zig");
const Texts = @import("texts.zig").Texts;
const languages = @import("languages.zig");
const observer_module = @import("observer.zig");

const values = runtime.values;
const evaluate = runtime.evaluate;
const Value = values.Value;
const Heap = values.Heap;
const Linked = compiler.story_linked.Linked;
const Pack = compiler.pack_image.Pack;
const Tree = compiler.story_tree.Tree;
const Carver = compiler.memory_carver.Carver;
const StartingEnv = compiler.story_starting.Env;
const DataPacks = compiler.replaced_texts.DataPacks;
const DataRead = compiler.story_data.Read;
const State = state_module.State;
const Places = places_module.Places;
pub const History = state_module.History;
const Path = places_module.Path;
pub const Host = host_module.Host;
const Notice = observer_module.Notice;
const none = state_module.none;

pub const alignment_max = compiler.memory_carver.alignment_max;

pub const Error = run_module.Error;
pub const Setting = run_module.Setting;
pub const Step = run_module.Step;
pub const Offered = run_module.Offered;
pub const Use = run_module.Use;
pub const Place = run_module.Place;
pub const Preview = previews.Preview;
pub const PreviewCall = previews.Call;

/// A run-time error (§13.3) and where it happened: the run it stopped dropped the events
/// that waited for its end.
pub const Fault = struct {
    failure: Error,
    place: Place,
    events_dropped: u32,
};
pub const Sent = events.Sent;
pub const EventSetting = events.EventSetting;
pub const EventKind = events.Kind;
pub const Sending = events.Sending;

pub const Story = struct {
    linked: *const Linked,
    /// What a starting value reads: data, items, enums and functions, never the state.
    starting: StartingEnv,
    /// Each data file's document as it ships or as the host replaced it (§3.6.9), which
    /// `starting` reads: not state (§8.1).
    documents: []?DataRead,
    /// The translations that the host gave with each replaced one (§11.1.9).
    data_packs: []DataPacks,
    state: State,
    places: Places,
    host: Host,
    /// Whether the host binds each function and routine: always false but for extern ones
    /// it binds.
    functions_bound: []bool,
    routines_bound: []bool,
    /// The run's buffers (run.zig).
    run: run_module.Run,
    /// The items in their names' order, for saves (saves.zig).
    item_order: saves.ItemOrder,
    /// The loaded level's folder (§8.9), or `none`: not state (§8.1).
    level: u32 = none,
    /// The run-time error the last `start`, `step` or `happen` met, if it met one.
    fault: ?Fault = null,
    /// The story's tags go with the first line it prints, a step's or a bark's (§9.4.2):
    /// not state (§8.1): a new story delivers them again, a load into this one doesn't.
    story_tags_due: bool = true,
    /// A dev console that is told what happens here (§11.3.8); a reload keeps it.
    observer: ?observer_module.Observer = null,

    /// The bytes of memory `init` needs for `linked`.
    pub fn memory_bytes(linked: *const Linked) u64 {
        var carver: Carver = .counting_only;
        _ = carver.take_aligned_bytes(compiler.story_starting.memory_bytes(&linked.tree));
        _ = carver.take(?DataRead, linked.documents.reads.len);
        _ = carver.take(DataPacks, linked.documents.reads.len);
        _ = State.carve(&carver, linked);
        _ = Places.carve(&carver, linked);
        _ = carver.take(bool, linked.tables.functions.len);
        _ = carver.take(bool, linked.tables.routines.len);
        _ = run_module.Run.carve(&carver, linked, &.{});
        _ = saves.ItemOrder.carve(&carver, &linked.tree);
        assert(carver.used > 0);
        return carver.used;
    }

    /// A new story state for `linked`, in `memory`, `memory_bytes(linked)` long, bound to
    /// `host`, its streams seeded with 0. A starting value that fails, as data can make one
    /// (§13.3.10), fails the init.
    pub fn init(
        linked: *const Linked,
        memory: []align(alignment_max) u8,
        host: Host,
    ) Error!Story {
        assert(memory.len >= memory_bytes(linked));
        assert(linked.variable_kinds.len == linked.tables.variables.len);
        var carver: Carver = .init(memory);
        const starting_bytes = compiler.story_starting.memory_bytes(&linked.tree);
        const starting_memory = carver.take_aligned_bytes(starting_bytes);
        var starting: StartingEnv = .init(linked, starting_memory);
        const documents = carver.take(?DataRead, linked.documents.reads.len);
        @memcpy(documents, linked.documents.reads);
        starting.documents.reads = documents;
        const data_packs = carver.take(DataPacks, linked.documents.reads.len);
        @memset(data_packs, &.{});
        starting.data_packs = data_packs;
        var story: Story = .{
            .linked = linked,
            .starting = starting,
            .documents = documents,
            .data_packs = data_packs,
            .state = .carve(&carver, linked),
            .places = .carve(&carver, linked),
            .host = host,
            .functions_bound = carver.take(bool, linked.tables.functions.len),
            .routines_bound = carver.take(bool, linked.tables.routines.len),
            .run = .carve(&carver, linked, starting.buffers.heap),
            .item_order = .carve(&carver, &linked.tree),
        };
        assert(carver.used <= memory.len);
        story.item_order.sort(&story.starting.enums_table);
        story.bind() catch unreachable;
        story.seed_streams(0);
        try story.start_values();
        return story;
    }

    /// Tells the observer, if there is one.
    pub fn tell(story: *Story, notice: Notice) void {
        const observer = story.observer orelse return;
        observer.observe(observer.context, story, notice);
    }

    /// Asks the host which extern functions and routines it binds: `init` does, and a host
    /// that binds one later, or takes one back, between steps.
    pub fn bind(story: *Story) error{EventInStep}!void {
        if (story.run.stepping) return error.EventInStep;
        const host = story.host;
        const tables = &story.linked.tables;
        for (tables.functions, story.functions_bound, 0..) |function, *bound, record| {
            const binds = host.binds_function orelse {
                bound.* = false;
                continue;
            };
            bound.* = function.flags.@"extern" and binds(host.context, @intCast(record));
        }
        for (tables.routines, story.routines_bound, 0..) |routine, *bound, record| {
            const binds = host.binds_routine orelse {
                bound.* = false;
                continue;
            };
            bound.* = routine.flags.@"extern" and binds(host.context, @intCast(record));
        }
        const functions = std.mem.indexOfScalar(bool, story.functions_bound, true) != null;
        const routines = std.mem.indexOfScalar(bool, story.routines_bound, true) != null;
        assert(host.call_function != null or !functions);
        assert(host.call_routine != null or !routines);
    }

    /// Starts a run in the area of record `area` (§8.2.1, §11.1.1), its settings' texts and
    /// sets with their words in `heap`.
    pub fn start(
        story: *Story,
        area: u32,
        settings: []const Setting,
        heap: *const Heap,
    ) Error!void {
        story.fault = null;
        run_module.start(story, area, settings, heap) catch |failure| switch (failure) {
            error.RunActive, error.NotAreaVariable => return failure,
            else => return story.fail(failure),
        };
        story.tell(.{ .start = .{ .area = area, .settings = settings, .heap = heap } });
    }

    /// Whether a visit of the area of record `area` would play a cue, with `settings`, as
    /// a trial run works it out (§8.7.3, §11.1.1): it changes nothing.
    pub fn would_play(
        story: *Story,
        area: u32,
        settings: []const Setting,
        heap: *const Heap,
    ) Error!bool {
        return trials.would_play(story, area, settings, heap, .nobody);
    }

    /// The bytes of memory `preview` needs for an option of `linked`.
    pub fn preview_memory_bytes(linked: *const Linked) u64 {
        return previews.memory_bytes(linked);
    }

    /// What a pick of the option at `place` of the menu that waits would call (§11.1.12): the
    /// extern routines the host binds, in order, with their arguments, and why the list ends
    /// there. A greyed option's too. It calls no routine and changes nothing. It is in `memory`,
    /// `preview_memory_bytes(linked)` long, until the host uses that again. Not during a step.
    pub fn preview(
        story: *Story,
        place: u32,
        memory: []align(alignment_max) u8,
    ) Error!Preview {
        return previews.of_option(story, place, memory);
    }

    /// Names the loaded level (§8.9.1, §11.1.3), a subfolder of the root by its name, or
    /// none for null.
    pub fn set_level(story: *Story, path: ?[]const u8) Error!void {
        try events.set_level(story, path);
        story.tell(.{ .level = path });
    }

    /// The player interacts with `actor`, given by its path or its handle (§8.7.1).
    pub fn talk(story: *Story, actor: []const u8, sending: Sending) Error!Sent {
        return story.send(.talk, actor, null, sending);
    }

    /// The player comes near the character `actor`.
    pub fn near(story: *Story, actor: []const u8, sending: Sending) Error!Sent {
        return story.send(.near, actor, null, sending);
    }

    /// The player enters the zone of the prop `actor`.
    pub fn enter(story: *Story, actor: []const u8, sending: Sending) Error!Sent {
        return story.send(.enter, actor, null, sending);
    }

    /// The player uses `item`, given by its name, on `actor`.
    pub fn use(story: *Story, actor: []const u8, item: []const u8, sending: Sending) Error!Sent {
        return story.send(.use, actor, item, sending);
    }

    /// Something of the story's own happens: `item`, given by its name.
    pub fn happen(story: *Story, item: []const u8, sending: Sending) Error!Sent {
        return story.send(.happen, null, item, sending);
    }

    /// Sends an event (§8.7, §11.1.2). During a run, one that doesn't bark waits for the run
    /// to end, or is dropped with `drop_if_busy` (§8.7.5). A bark collects a menu that waits
    /// again (§8.8.7).
    pub fn send(
        story: *Story,
        kind: events.Kind,
        actor: ?[]const u8,
        item: ?[]const u8,
        sending: Sending,
    ) Error!Sent {
        story.fault = null;
        const sent = events.send(story, kind, actor, item, sending) catch |failure| {
            switch (failure) {
                error.EventInStep => return failure,
                else => return story.fail(failure),
            }
        };
        if (sent == .barked) loads.collect_again(story);
        switch (sent) {
            .started, .barked, .queued, .unanswered => story.tell(.{ .send = .{
                .kind = kind,
                .actor = actor,
                .item = item,
                .sending = &sending,
                .sent = sent,
            } }),
            .busy, .dropped, .unknown => {},
        }
        return sent;
    }

    /// Sets back everything under the folders at `paths` while the story idles (§8.12.4):
    /// each path a folder's, `map` or `fair.stalls`.
    pub fn reset(story: *Story, paths: []const []const u8) Error!void {
        try resets.reset_paths(story, paths);
        story.tell(.{ .reset = paths });
    }

    pub const SaveError = saves.Error;

    /// Writes exactly the state of §8.1 (§8.11, docs/save_format.md): its bytes are the
    /// same for the same state, whatever files and declaration order the story has. Refused
    /// while a pick or a `resume` waits for its step.
    pub fn save_state(story: *const Story, writer: *std.Io.Writer) SaveError!void {
        return saves.save(story, writer);
    }

    /// The bytes `save_state` writes.
    pub fn save_bytes(story: *const Story) error{StepPending}!u64 {
        return saves.save_bytes(story);
    }

    /// `std.hash.Wyhash` with seed 0 over the bytes `save_state` would write (§11.3.6).
    pub fn state_hash(story: *const Story) error{StepPending}!u64 {
        return saves.state_hash(story);
    }

    pub const LoadError = loads.Error;
    pub const Dropped = loads.Dropped;
    pub const Loaded = loads.Loaded;

    /// Loads the save `bytes`, between steps or while the story idles (§8.11.3–5,
    /// §11.1.7), into this story or a patched one: what it no longer has is dropped, and
    /// `dropped` takes the first of it, its paths in `bytes`. A damaged save is refused,
    /// and the story keeps its state. The host sets the level again after.
    pub fn load_state(story: *Story, bytes: []const u8, dropped: []Dropped) LoadError!Loaded {
        const loaded = try loads.load(story, bytes, dropped);
        story.tell(.load);
        return loaded;
    }

    pub const ReloadError = reloads.Error;
    pub const Reloaded = reloads.Reloaded;

    /// The bytes of memory `reload` onto `linked` needs, from the state as it is now.
    pub fn reload_memory_bytes(
        story: *const Story,
        linked: *const Linked,
    ) error{StepPending}!u64 {
        return reloads.memory_bytes(story, linked);
    }

    /// Puts the newly linked story `linked` in this one's place between two steps, for a
    /// dev build (§11.3.7), in `memory`, `reload_memory_bytes(linked)` long and not this
    /// story's own. On an error this story plays on as it was. After it, the memory and the
    /// linked story from before are the host's to reuse, a menu that waits is offered anew,
    /// and the last step's lines are gone.
    pub fn reload(
        story: *Story,
        linked: *const Linked,
        memory: []align(alignment_max) u8,
        dropped: []Dropped,
    ) ReloadError!Reloaded {
        return reloads.reload(story, linked, memory, dropped);
    }

    pub const DataError = replacements.Error;
    pub const Lost = replacements.Lost;
    pub const Replaced = replacements.Replaced;

    /// The bytes of memory `set_data` needs for a document of `bytes` bytes.
    pub fn data_memory_bytes(bytes: u64) u64 {
        return replacements.memory_bytes(bytes);
    }

    /// Puts the document `bytes` in the place of the data file at `path`, `cards` or
    /// `map.events`, between steps or while the story idles (§3.6.9, §11.1.9). It is copied
    /// into `memory`, `data_memory_bytes(bytes.len)` long, the host's again once the file is
    /// replaced again or cleared; until then it stays, and no save holds it. A document that
    /// breaks its schema or the story is refused, as `diagnostic` says, and the one before
    /// stays. A variable that held data the new document lacks takes its starting value, and
    /// `lost` takes the first of what was dropped so.
    pub fn set_data(
        story: *Story,
        path: []const u8,
        bytes: []const u8,
        memory: []align(alignment_max) u8,
        diagnostic: *kreate_data.Diagnostic,
        lost: []Lost,
    ) DataError!Replaced {
        const replaced = try replacements.set(story, path, bytes, memory, diagnostic, lost);
        story.tell(.{ .set_data = path });
        return replaced;
    }

    /// Gives the texts of the replaced data file at `path` their translations: `packs`, which
    /// `kreate build --mod` made of its document, any number of languages at once, none to take
    /// them away. A text that the document changed shows the one in the story's language, or
    /// the one that falls back on; the others keep the story's. The story reads `packs` until
    /// the file is replaced again or cleared.
    pub fn translate_data(
        story: *Story,
        path: []const u8,
        packs: DataPacks,
    ) replacements.TranslateError!void {
        try replacements.translate(story, path, packs);
        story.tell(.{ .translate_data = path });
    }

    /// Goes back to the shipped document of the data file at `path`, if it is replaced.
    pub fn clear_data(story: *Story, path: []const u8, lost: []Lost) DataError!Replaced {
        const replaced = try replacements.clear(story, path, lost);
        story.tell(.{ .clear_data = path });
        return replaced;
    }

    /// Writes what a replacement dropped: a variable's or a body's key, or an event's actor
    /// or item.
    pub fn write_lost(
        story: *const Story,
        lost: Lost,
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        const tree = &story.linked.tree;
        switch (lost) {
            .variable => |variable| try story.write_state_key(.of(.variable, variable), writer),
            .use => |place| try story.write_place(place, writer),
            // Item names are the story's own, without their enum's.
            .event => |event| if (event.actor == none) {
                try writer.writeAll(tree.strings.get(tree.declarations[event.item].name));
            } else {
                const path: Path = .of(tree, event.actor);
                try path.write(tree, writer);
            },
        }
    }

    pub const LanguageError = languages.Error;

    /// Prints in the language of `pack` from now on, between steps or while the story idles
    /// (§10.5, §11.1.8), or in the source language for null. The story reads the pack, and
    /// the memory it was loaded into, until its language changes or it is reloaded. A menu
    /// that waits is offered anew with its titles in the language; nothing else changes, and
    /// no save holds the language.
    pub fn set_language(story: *Story, pack: ?*const Pack) LanguageError!void {
        try languages.set(story, pack);
        story.tell(.{ .language = story.language() });
    }

    /// The code of the language it prints in, `de`, or null for the source language.
    pub fn language(story: *const Story) ?[]const u8 {
        return languages.code_of(story);
    }

    /// Which way that language is written, for a game that lays the text out.
    pub fn direction(story: *const Story) languages.Direction {
        return languages.direction_of(story);
    }

    /// Plays a step (§8.5): its printed lines are `run.output`'s until the next step.
    pub fn step(story: *Story) Error!Step {
        story.fault = null;
        const played = run_module.step(story) catch |failure| switch (failure) {
            // The host's call came at the wrong time: nothing ran.
            error.NoRun, error.UseWaiting, error.PickNeeded => return failure,
            else => return story.fail(failure),
        };
        story.tell(.{ .step = played });
        return played;
    }

    /// A run-time error (§13.3): reported with where it happened, it stops the run without
    /// its end, and the events queued for that end are dropped (the maintainer's decision of
    /// 2026-12-28).
    fn fail(story: *Story, failure: Error) Error {
        const run = &story.run;
        story.fault = .{
            .failure = failure,
            .place = run.place,
            .events_dropped = run.queue_count,
        };
        run.mode = .step;
        run.frames_floor = 0;
        run_module.stop(story);
        run.queue_count = 0;
        run.queue_heap.top = 0;
        run.heap.top = 0;
        assert(story.idle());
        story.tell(.{ .failed = failure });
        return failure;
    }

    /// Writes where a fault happened: its cue's, option's or area's key, or its routine's
    /// path, or nothing.
    pub fn write_place(
        story: *const Story,
        place: Place,
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        const tables = &story.linked.tables;
        switch (place) {
            .none => {},
            .area => |area| try story.write_state_key(.of(.area, area), writer),
            .cue => |cue| try story.write_state_key(.of(.cue, cue), writer),
            .option => |option| try story.write_state_key(.of(.option, option), writer),
            .routine => |routine| {
                const declaration = tables.routines[routine].declaration.to_int();
                const path: Path = .of(&story.linked.tree, declaration);
                try path.write(&story.linked.tree, writer);
            },
        }
    }

    /// Picks the option at `place` of the menu that waits (§8.5.6): the next step plays it.
    pub fn pick(story: *Story, place: u32) Error!void {
        try run_module.pick(story, place);
        story.tell(.{ .pick = place });
    }

    /// The options of the menu that waits, each title a line of `run.menu`.
    pub fn offered(story: *const Story) []const Offered {
        const run = &story.run;
        assert(run.offered_count <= run.offered.len);
        return if (run.waiting) run.offered[0..run.offered_count] else &.{};
    }

    /// The place, for `pick`, of the option whose key is `key` in the menu that waits, a
    /// greyed one too, or null: no menu waits, or it doesn't offer that option.
    pub fn find_offered(story: *const Story, key: u64) ?u32 {
        for (story.offered(), 0..) |option, place| {
            if (option.key == key) return @intCast(place);
        }
        return null;
    }

    /// Ends the use that waits (§8.6.4): the next step goes on after it.
    pub fn @"resume"(story: *Story) Error!void {
        try run_module.resume_use(story);
        story.tell(.@"resume");
    }

    /// The use that waits for `resume` (§8.6.4), if one does: `step` ended with `.waiting`.
    pub fn waiting_use(story: *const Story) ?Use {
        return run_module.waiting_use(story);
    }

    /// Ends the run, if one is active, and answers the events that waited for its end
    /// (§8.7.5): one may start a run.
    pub fn stop(story: *Story) Error!void {
        if (story.run.stepping) return error.EventInStep;
        story.run.bark.clear();
        run_module.stop(story);
        try events.answer_queue(story);
        story.tell(.stop);
    }

    /// Whether no run is active (§8.2.1).
    pub fn idle(story: *const Story) bool {
        return !story.state.running;
    }

    /// Seeds every random stream from `seed` and its area's path (§8.13.2).
    pub fn seed(story: *Story, seed_value: i32) void {
        story.seed_streams(seed_value);
        story.tell(.{ .seed = seed_value });
    }

    /// `seed` without its notice: the story's own `@seed_random`, a new story and a load.
    pub fn seed_streams(story: *Story, seed_value: i32) void {
        const tree = &story.linked.tree;
        for (story.linked.tables.areas, story.state.streams) |area, *stream| {
            const path: Path = .of(tree, area.declaration.to_int());
            var buffer: [Path.bytes_max]u8 = undefined;
            var writer: std.Io.Writer = .fixed(&buffer);
            path.write(tree, &writer) catch unreachable;
            stream.* = streams.seeded(seed_value, writer.buffered());
        }
    }

    /// Every folder's and character's variable at its starting value (§4.2.1).
    pub fn start_values(story: *Story) Error!void {
        const tree = &story.linked.tree;
        const variables = story.linked.tables.variables;
        for (variables, 0..) |variable, record| {
            const declaration = tree.declarations[variable.declaration.to_int()];
            if (declaration.scope != none and
                tree.declarations[declaration.scope].kind != .character) continue;
            try story.start_value(@intCast(record));
        }
    }

    /// A folder's or character's variable of record `record` at its starting value, worked
    /// out on the data as it is: it reads no state.
    pub fn start_value(story: *Story, record: u32) Error!void {
        const variable = story.linked.tables.variables[record];
        const tree = &story.linked.tree;
        const declaration = tree.declarations[variable.declaration.to_int()];
        assert(declaration.scope == none or
            tree.declarations[declaration.scope].kind == .character);
        var heap: Heap = .{ .words = story.starting.buffers.heap };
        const value = try story.starting_value(record, &heap);
        // A reset stores a value of another kind than the one held, as the start does.
        story.state.held[record] = false;
        try story.state.store(story.linked.variable_kinds, record, value, &heap);
    }

    /// The starting value of a folder's or character's variable, its words on `heap`.
    pub fn starting_value(story: *Story, record: u32, heap: *Heap) Error!Value {
        const code = story.linked.tables.variables[record].value;
        var evaluator: evaluate.Evaluator(StartingEnv) = .init(
            &story.starting,
            heap,
            story.starting.buffers.stack,
            story.starting.buffers.ends,
            limits.evaluation_steps_per_starting_value_max,
        );
        return evaluator.run(.{ .start = code.start, .count = code.count });
    }

    /// Sets the variable at `path` to `value`, whose text or set has its words in `heap`
    /// (§11.1.4): of its type, as an effect's (§5.3.4). A menu that waits is collected
    /// again (§8.8.7).
    pub fn set_value(story: *Story, path: []const u8, value: Value, heap: *const Heap) Error!void {
        const variable = story.find_variable(path) orelse return error.UnknownPath;
        try story.state.store(story.linked.variable_kinds, variable, value, heap);
        assert(story.state.held[variable]);
        loads.collect_again(story);
        story.tell(.{ .set = .{ .path = path, .value = value, .heap = heap } });
    }

    /// Marks the area, cue or option whose path is `path` (§8.11.1) as played once, as if it
    /// had been visited, played or picked, if it never was (§6.5): the story test's `seen`
    /// (§11.2.3), so a test of a later cue doesn't replay the ones before. It sets only the
    /// history; an area's variables hold their values from its first real visit.
    pub fn mark_seen(story: *Story, path: []const u8) Error!void {
        const state = &story.state;
        const entry = reads.find_history(story, path) orelse return error.UnknownPath;
        const record = entry.record;
        switch (entry.kind_of()) {
            .area => if (state.areas[record].visits == 0) {
                state.areas[record] = .{ .visits = 1, .visit_pick = state.pick };
                // A visited area's variables hold values (§4.2.5), as after a load.
                loads.start_area_values(story);
            },
            .cue => if (state.cues[record].count == 0) story.mark_cue(record),
            .option => if (state.options[record].count == 0) {
                state.options[record] = .{ .count = 1, .last_pick = state.pick };
            },
            .variable, .site => unreachable,
        }
        story.tell(.{ .seen = path });
    }

    /// A cue that never played, as if it had played in its area's latest visit, or before
    /// the first: a `once` cue's rows have then run (§8.3.3).
    fn mark_cue(story: *Story, cue: u32) void {
        const state = &story.state;
        assert(state.cues[cue].count == 0);
        const area = story.places.cue_areas[cue];
        // A character's side cue has joined no area yet.
        const visit: state_module.Visit = if (area == none) .{} else state.visit_of(area);
        const once = story.linked.tables.cues[cue].flags.once;
        state.cues[cue] = .{
            .count = 1,
            .last_pick = state.pick,
            .visit = visit,
            .visit_count = @intFromBool(visit.number > 0),
            .rows_visit = if (once) @max(visit.number, 1) else visit.number,
        };
        assert(state.cues[cue].count == 1);
    }

    /// The record of the area at `path`, `market` or `town.market`, or null.
    pub fn find_area(story: *const Story, path: []const u8) ?u32 {
        const declaration = story.find_declaration(path) orelse return null;
        for (story.linked.tables.areas, 0..) |area, record| {
            if (area.declaration.to_int() == declaration) return @intCast(record);
        }
        return null;
    }

    /// The declaration of the item named `name` (§3.5.2): item names are the story's own.
    pub fn find_item(story: *const Story, name: []const u8) ?u32 {
        const tree = &story.linked.tree;
        const id = tree.find_string(name) orelse return null;
        const target = tree.find(.items, id) orelse return null;
        if (target.kind != .declaration) return null;
        if (tree.declarations[target.index].kind != .item) return null;
        return target.index;
    }

    /// The value of the item of declaration `item`, its set's words on `heap`.
    pub fn item_value(story: *const Story, item: u32, heap: *Heap) Error!Value {
        assert(story.linked.tree.declarations[item].kind == .item);
        const target: core.code.Target = .of(.item, item);
        const load = try story.starting.load(@bitCast(target), heap);
        return load.value;
    }

    /// What `path` names (§11.1.4, §11.1.9), its text or set with its words on `heap`: a
    /// variable's value, `coins` or `customer.who`; whether an area, a cue or an option was
    /// visited, played or picked, `pier.gulls`; or data, `cards.moth.name`, a replacement's
    /// if one stands, and a marked text in the story's language. Null if nothing is there, an
    /// area's variable holds nothing yet, or the data is `null`.
    pub fn get_value(story: *const Story, path: []const u8, heap: *Heap) Error!?Value {
        return reads.value_at(story, path, heap);
    }

    /// A count of the history at `path` (§6.5.2–4), or null if it names none. An area has no
    /// `.this_visit`: `TypeMismatch`.
    pub fn get_history(story: *const Story, path: []const u8, history: History) Error!?i32 {
        return reads.history_at(story, path, history);
    }

    /// The form of the plural text at `path` for `number` in the story's language (§11.1.9), its
    /// bytes on `heap`, or null if nothing is there.
    // lint: allow recursion: it calls the reads' `plural_of`, not itself.
    pub fn plural_of(
        story: *const Story,
        number: Value,
        path: []const u8,
        heap: *Heap,
    ) Error!?Value {
        return reads.plural_of(story, number, path, heap);
    }

    /// The tags at the top of the story (§9.4.2, §11.1.7).
    pub fn story_tags_count(story: *const Story) u32 {
        return @intCast(story.linked.tables.story_tags.len);
    }

    /// Writes the story's tag `place`, before any run too, its inline logic worked out on
    /// the state as it is now: nothing changes, and the first printed line still brings the
    /// tags. Not during a step.
    pub fn write_story_tag(
        story: *Story,
        place: u32,
        writer: *std.Io.Writer,
    ) (Error || std.Io.Writer.Error)!void {
        if (story.run.stepping) return error.EventInStep;
        return output_module.write_story_tag(story, place, writer);
    }

    /// The record of the area that plays or played last (§8.1.2), or null before the first
    /// run; `write_state_key` writes its path.
    pub fn current_area(story: *const Story) ?u32 {
        return if (story.state.area == none) null else story.state.area;
    }

    /// How many options the linked story has, each a record from 0 (§11.1.1): in every cue, an
    /// `ask` and a side cue too, a character's also.
    pub fn option_count(story: *const Story) u32 {
        return @intCast(story.linked.tables.options.len);
    }

    /// Writes the path of the option of record `option`, below `option_count` (§11.1.1): a
    /// named option's own, an unnamed one's its cue's and its title's line ID, or the stand-in
    /// for one, a fallback's its cue's and its place, as a save keys it (§8.11.2).
    pub fn write_option_path(
        story: *const Story,
        option: u32,
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        assert(option < story.option_count());
        return story.write_state_key(.of(.option, option), writer);
    }

    /// The key `offered` gives the option of record `option` (§11.1.1): `std.hash.Wyhash`,
    /// seed 0, over what `write_option_path` writes. Neither needs a run, nor one before: a
    /// host may list every option when it loads the story.
    pub fn option_key(story: *const Story, option: u32) u64 {
        var buffer: [compiler.story_state_keys.key_bytes_max]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        // A key fits `key_bytes_max`.
        story.write_option_path(option, &writer) catch unreachable;
        return compiler.story_state_keys.hash_of(writer.buffered());
    }

    /// Writes the key of state entry `entry` (§8.11.1).
    pub fn write_state_key(
        story: *const Story,
        entry: compiler.story_state_keys.Entry,
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        return story.linked.state_keys(&story.places.owners).write_key(entry, writer);
    }

    /// The story's own texts, which read its data as the host replaced it, in its language, and
    /// nothing of its state (§11.1.11): its text templates render at any time, during a step
    /// too. They stay until a reload.
    pub fn texts(story: *const Story) Texts {
        return .{
            .linked = story.linked,
            .starting = &story.starting,
            .language = .of_story,
        };
    }

    /// The variable record at `path`: each name but the last is a folder, an area or a
    /// character, looked up from the root.
    pub fn find_variable(story: *const Story, path: []const u8) ?u32 {
        const declaration = story.find_declaration(path) orelse return null;
        if (story.linked.tree.declarations[declaration].kind != .variable) return null;
        return story.starting.buffers.records[declaration];
    }

    /// The declaration at `path`: each name but the last is a folder, an area or a
    /// character, looked up from the root.
    pub fn find_declaration(story: *const Story, path: []const u8) ?u32 {
        var names = std.mem.splitScalar(u8, path, '.');
        const target = reads.find_first(&story.linked.tree, &names) orelse return null;
        if (target.kind != .declaration or names.peek() != null) return null;
        return target.index;
    }
};
