//! A story in another language (spec §10.5, §11.1.8): what a pack gives a line, a title, a
//! name, a tag and marked data, and that a story goes the same way in every language, in the
//! same state.

const std = @import("std");
const testing = std.testing;
const compiler = @import("compiler");
const runtime = @import("runtime");
const kreate_data = @import("kreate_data");
const host_module = @import("host.zig");
const observer = @import("observer.zig");
const sample_testing = @import("sample_testing.zig");
const story_module = @import("story.zig");
const kreate_testing = @import("testing.zig");

const Allocator = std.mem.Allocator;
const Entry = compiler.story_files.Entry;
const Fixture = compiler.pack_testing.Fixture;
const Heap = runtime.values.Heap;
const Pack = compiler.pack_image.Pack;
const Pair = compiler.pack_testing.Pair;
const Story = story_module.Story;
const Value = runtime.values.Value;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const wares_schema =
    \\$ = Wares
    \\struct Wares {
    \\    /// kreate: enum WareId
    \\    list: {:}Ware,
    \\    /// kreate: text
    \\    sign: bytes,
    \\}
    \\struct Ware {
    \\    /// kreate: text
    \\    name: bytes,
    \\    /// kreate: plural
    \\    counted: []bytes,
    \\    weight: float,
    \\}
    \\
;
const wares =
    \\.list = {
    \\    "lamp": .{ .name = "lamp", .counted = ["oil lamp", "oil lamps"], .weight = 1.5 },
    \\    "bell": .{ .name = "bell", .counted = ["handbell", "handbells"], .weight = 0.5 },
    \\},
    \\.sign = "Spice",
    \\
;

/// A story of `script` with a shop's data and a translated tag, in English and German.
fn fixture_of(arena: Allocator, script: []const u8, german: []const Pair) !Fixture {
    const own = [_]Entry{
        .{ .path = "story.krt", .bytes = script },
        .{ .path = "wares.ziggy-schema", .bytes = wares_schema },
        .{ .path = "wares.ziggy", .bytes = wares },
        .{ .path = "tags.ziggy-schema", .bytes = "$ = Tags\nstruct Tags {\n" ++
            "    /// kreate: text\n    tip: ?bytes,\n    mood: ?bytes,\n}\n" },
        .{ .path = "story.ziggy", .bytes = ".{ .languages = [\"en\", \"de\"] }\n" },
        .{ .path = "story.ziggy-schema", .bytes = compiler.story_templates.manifest.schema },
    };
    var fixture: Fixture = try .init_files(arena, &own);
    try fixture.translate("de", german);
    return fixture;
}

fn german_of(fixture: *Fixture) !*const Pack {
    const pack = try fixture.arena.create(Pack);
    pack.* = try fixture.load(try fixture.pack_bytes("de"));
    return pack;
}

/// A new story in the language of `pack`.
fn story_in(arena: Allocator, fixture: *const Fixture, pack: ?*const Pack) !*Story {
    const story = try kreate_testing.story_of(arena, fixture.linked, .unbound);
    try story.set_language(pack);
    return story;
}

/// The transcript of area `a` played with `picks` in German, after the same in English was
/// found to leave the same state at every step.
fn play_german(arena: Allocator, fixture: *Fixture, picks: []const u32) ![]const u8 {
    const pack = try german_of(fixture);
    const english = try story_in(arena, fixture, null);
    const german = try story_in(arena, fixture, pack);
    try expect_same_states(english, german, "a", picks);
    const story = try story_in(arena, fixture, pack);
    return kreate_testing.transcript(arena, story, "a", picks);
}

/// Plays area `area_path` in both stories with the same picks: the hash of their states is
/// the same after each step, and what they offer has the same keys.
fn expect_same_states(
    left: *Story,
    right: *Story,
    area_path: []const u8,
    picks: []const u32,
) !void {
    const heap: Heap = .{ .words = &.{} };
    for ([_]*Story{ left, right }) |story| {
        story.seed(7);
        try story.start(story.find_area(area_path).?, &.{}, &heap);
    }
    for (0..picks.len + 1) |place| {
        const step_left = try left.step();
        const step_right = try right.step();
        try testing.expectEqual(step_left.end, step_right.end);
        try testing.expectEqual(try left.state_hash(), try right.state_hash());
        try testing.expectEqual(left.offered().len, right.offered().len);
        for (left.offered(), right.offered()) |one, other| {
            try testing.expectEqual(one.key, other.key);
            try testing.expectEqual(one.available, other.available);
        }
        if (place == picks.len) break;
        for ([_]*Story{ left, right }) |story| try story.pick(picks[place] - 1);
    }
}

const shop =
    \\var coins = 2
    \\var price = 1.5
    \\enum Tide: .low, .high
    \\enum Secret: .hidden
    \\
    \\character wren
    \\    | The wren
    \\end character
    \\
    \\function stall = | Wren's stall
    \\function some(ware: .WareId, n) = | {n} {@plural_of(n, ware.counted)}
    \\function tale(ware: .WareId) = | a {ware.name} of {stall}
    \\
    \\area a
    \\cue c
    \\    wren: | Welcome to {stall}!
    \\    # tip: Buy {coins} of it
    \\    # mood: {price}
    \\    | {coins} {@plural(coins): coin / coins}, at {price}.
    \\    | {some(.lamp, 2)} and {some(.bell, 1)}, {tale(.lamp)}.
    \\    | The tide is {.Tide}.
    \\    | The {wares.sign} is {@em: strong} and {if coins > 1: cheap / dear}.
    \\    | At {price}, {.Tide}, {wares.sign}.
    \\    do ? Buy {some(.lamp, coins)}
    \\        | Sold.
    \\    do ? Leave
    \\        finish
    \\end cue
    \\end area
    \\
;
const shop_german = [_]Pair{
    .{ "The wren", &.{"Der Zaunkönig"} },
    .{ "Wren's stall", &.{"Zaunkönigs Stand"} },
    .{ "{n} {@plural_of(n, ware.counted)}", &.{"{n} {@plural_of(n, ware.counted)}"} },
    .{ "a {ware.name} of {stall}", &.{"von {stall}: {ware.name}"} },
    .{ "Welcome to {stall}!", &.{"Willkommen an {stall}!"} },
    .{ "Buy {coins} of it", &.{"Kauf {coins} davon"} },
    .{
        "{coins} coin, at {price}.",
        &.{ "{coins} Münze zu {price}.", "{coins} Münzen zu {price}." },
    },
    .{
        "{some(.lamp, 2)} and {some(.bell, 1)}, {tale(.lamp)}.",
        &.{"{some(.bell, 1)} und {some(.lamp, 2)}, {tale(.lamp)}."},
    },
    .{ "The tide is {.Tide}.", &.{"Es ist {.Tide}."} },
    .{
        "The {wares.sign} is {@em: strong} and {if coins > 1: cheap / dear}.",
        &.{"{if coins > 1: Billig / Teuer} und {@em: stark}: {wares.sign}."},
    },
    .{ "Buy {some(.lamp, coins)}", &.{"{some(.lamp, coins)} kaufen"} },
    .{ "Sold.", &.{"Verkauft."} },
    .{ "Leave", &.{"Gehen"} },
    .{ "Spice", &.{"Gewürz"} },
    .{ "low", &.{"Ebbe"} },
    .{ "high", &.{"Flut"} },
    .{ "lamp", &.{"Lampe"} },
    .{ "handbell", &.{ "Glocke", "Glocken" } },
};

test "§10.5: lines, titles, names, tags, items and data print in the pack's language" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try fixture_of(arena, shop, &shop_german);
    try testing.expectEqualStrings(
        \\wren [Der Zaunkönig] : Willkommen an Zaunkönigs Stand! #tip: Kauf 2 davon #mood: 1.5
        \\2 Münzen zu 1,5.
        \\1 Glocke und 2 oil lamps, von Zaunkönigs Stand: Lampe.
        \\Es ist Ebbe, Flut.
        \\Billig und stark: Gewürz. {11-16 }
        \\At 1.5, low, high, Spice.
        \\= menu
        \\  1. 2 oil lamps kaufen
        \\  2. Gehen
        \\> 1
        \\Verkauft.
        \\= menu
        \\  1. Gehen
        \\> 1
        \\= finished
        \\
    , try play_german(arena, &fixture, &.{ 1, 1 }));
    try testing.expectEqual(0, fixture.remarks.items.len);
}

/// What a translation could change if it weren't for its text being worked out on copies: it
/// drops a roll, moves a variation, and a condition reads a text that is translated.
const risky =
    \\var kept = "none"
    \\var last = 0
    \\
    \\function roll(ware: .WareId)
    \\    if ware.name == "lamp": @random(1, 6)
    \\    else: 0
    \\end function
    \\function kind(ware: .WareId) = | {if ware.name == "lamp": light / sound}
    \\function named(name)
    \\    if name == "lamp": 1
    \\    else: 2
    \\end function
    \\
    \\area a
    \\cue c again
    \\    | A roll of {@random(1, 6)} and {@shuffle: red / green / blue / white}.
    \\    | It rolls {roll(.lamp)}, a {kind(.lamp)}, {named(@field(wares.list, .lamp, "name"))}.
    \\    | {if wares.sign == "Spice": A shop / No shop}{@stopping: , open / , still open}.
    \\    kept = "a " + wares.sign + " of " + 0.5
    \\    last = @random(1, 100)
    \\    | Kept: {kept}, or {"a " + wares.sign + " of " + 0.5}.
    \\    do again ? Again {@cycle: one / two}
    \\        go a
    \\    do ? Leave
    \\        finish
    \\end cue
    \\end area
    \\
;
const risky_german = [_]Pair{
    .{
        "A roll of {@random(1, 6)} and {@shuffle: red / green / blue / white}.",
        &.{"Ein Wurf, {@shuffle: rot / grün / blau / weiß}."},
    },
    .{
        "It rolls {roll(.lamp)}, a {kind(.lamp)}, {named(@field(wares.list, .lamp, \"name\"))}.",
        &.{"{kind(.lamp)}, {named(@field(wares.list, .lamp, \"name\"))}."},
    },
    .{ "{if ware.name == \"lamp\": light / sound}", &.{"{if ware.name == \"lamp\": Licht / Ton}"} },
    .{
        "{if wares.sign == \"Spice\": A shop / No shop}{@stopping: , open / , still open}.",
        &.{"{@stopping: Offen / Noch offen}: {if wares.sign == \"Spice\": Laden / kein Laden}."},
    },
    .{
        "Kept: {kept}, or {\"a \" + wares.sign + \" of \" + 0.5}.",
        &.{"Behalten: {kept}, oder {\"a \" + wares.sign + \" of \" + 0.5}."},
    },
    .{ "Again {@cycle: one / two}", &.{"Noch {@cycle: eins / zwei}"} },
    .{ "Leave", &.{"Gehen"} },
    .{ "Spice", &.{"Gewürz"} },
    .{ "lamp", &.{"Lampe"} },
};

test "§10.5: a translation changes no roll, no variation and no value, and decides nothing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try fixture_of(arena, risky, &risky_german);
    // A variable holds the source's text, which a text joined where it is printed isn't: a
    // number in it is written as in the source's (§9.5).
    try testing.expectEqualStrings(
        \\Ein Wurf, blau.
        \\Licht, 1.
        \\Offen: Laden.
        \\Behalten: a Spice of 0.5, oder a Gewürz of 0.5.
        \\= menu
        \\  1. Noch eins
        \\  2. Gehen
        \\> 1
        \\Ein Wurf, rot.
        \\Licht, 1.
        \\Noch offen: Laden.
        \\Behalten: a Spice of 0.5, oder a Gewürz of 0.5.
        \\= menu
        \\  1. Noch zwei
        \\  2. Gehen
        \\> 1
        \\Ein Wurf, weiß.
        \\Licht, 1.
        \\Noch offen: Laden.
        \\Behalten: a Spice of 0.5, oder a Gewürz of 0.5.
        \\= menu
        \\  1. Noch eins
        \\  2. Gehen
        \\> 2
        \\= finished
        \\
    , try play_german(arena, &fixture, &.{ 1, 1, 2 }));
}

test "§10.5: a translation that can't be printed gives way to its source's text" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const script =
        \\var size = 0
        \\function wide = "0123456789012345678901234567890123456789012345678901234567890123"
        \\function wider = wide + wide + wide + wide
        \\area a
        \\cue c
        \\    | {1 / size + 1} coins.
        \\end cue
        \\end area
        \\area b
        \\cue c
        \\    | All of it: {wider}{size}.
        \\    # tip: Buy it
        \\    | Bought.
        \\end cue
        \\end area
        \\
    ;
    const long = "Alles davon: {wider}{wider}{wider}{wider}{wider}{size}.";
    var fixture = try fixture_of(arena, script, &.{
        .{ "All of it: {wider}{size}.", &.{long} },
        .{ "Bought.", &.{"Gekauft."} },
        .{ "Buy it", &.{"Kauf es"} },
    });
    const story = try story_in(arena, &fixture, try german_of(&fixture));
    const written = try kreate_testing.transcript(arena, story, "a", &.{});
    // An error of the source's text is one in every language.
    try testing.expectEqualStrings("= error DivisionByZero in a.c\n", written);
    const again = try kreate_testing.transcript(arena, story, "b", &.{});
    try testing.expect(std.mem.startsWith(u8, again, "All of it: 0123456789"));
    try testing.expect(std.mem.endsWith(u8, again, "0. #tip: Kauf es\nGekauft.\n= ran out in b\n"));
}

test "§11.1.8: a menu that waits is offered anew, and a pick or a step isn't interrupted" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try fixture_of(arena, shop, &shop_german);
    const pack = try german_of(&fixture);
    const story = try story_in(arena, &fixture, null);
    try testing.expectEqual(null, story.language());
    _ = try kreate_testing.transcript(arena, story, "a", &.{});
    const hash = try story.state_hash();
    var written: std.Io.Writer.Allocating = .init(arena);
    const writer = &written.writer;
    for ([_]?*const Pack{ pack, null, pack }) |own| {
        try story.set_language(own);
        try testing.expectEqual(hash, try story.state_hash());
        try kreate_testing.play_on(story, writer, &.{});
    }
    try testing.expectEqualStrings(
        \\= menu
        \\  1. 2 oil lamps kaufen
        \\  2. Gehen
        \\= menu
        \\  1. Buy 2 oil lamps
        \\  2. Leave
        \\= menu
        \\  1. 2 oil lamps kaufen
        \\  2. Gehen
        \\
    , written.written());
    try testing.expectEqualStrings("de", story.language().?);
    try story.pick(1);
    try testing.expectError(error.StepPending, story.set_language(null));
    _ = try story.step();
    try story.set_language(null);
    try testing.expect(story.idle());
}

test "§10.5: a save holds no language, and loads in any" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try fixture_of(arena, shop, &shop_german);
    const pack = try german_of(&fixture);
    const german = try story_in(arena, &fixture, pack);
    _ = try kreate_testing.transcript(arena, german, "a", &.{1});
    var saved: std.Io.Writer.Allocating = .init(arena);
    try german.save_state(&saved.writer);

    const english = try story_in(arena, &fixture, null);
    _ = try english.load_state(saved.written(), &.{});
    try testing.expectEqual(null, english.language());
    try testing.expectEqualStrings("Leave", title_of(english, 0));
    // A story keeps its own through a load.
    _ = try german.load_state(saved.written(), &.{});
    try testing.expectEqualStrings("Gehen", title_of(german, 0));
    try testing.expectEqual(try english.state_hash(), try german.state_hash());
}

fn title_of(story: *const Story, place: u32) []const u8 {
    const menu = &story.run.menu;
    return menu.text_of(menu.lines[story.offered()[place].title].text);
}

test "§10.5: a pack of another story is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try fixture_of(arena, shop, &shop_german);
    var other = try fixture_of(arena, risky, &risky_german);
    const story = try story_in(arena, &fixture, try german_of(&fixture));
    try testing.expectError(error.PackOfAnotherStory, story.set_language(try german_of(&other)));
    // The one before stays.
    try testing.expectEqualStrings("de", story.language().?);
}

/// What `path` reads as, a text or its form for `number`.
fn read_text(story: *const Story, path: []const u8, number: ?i32, heap: *Heap) ![]const u8 {
    const value = if (number) |own|
        try story.plural_of(.{ .whole = own }, path, heap)
    else
        try story.get_value(path, heap);
    try testing.expectEqual(Value.text, std.meta.activeTag(value.?));
    // It is a text of its own: the host sees no other beside it.
    try testing.expectEqual(runtime.values.Text.none, value.?.text.translation_bytes);
    return heap.text_bytes(value.?.text);
}

test "§11.1.9: the host reads marked data in the story's language, a replacement's as it is" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const script = "var sign = wares.sign\n" ++ shop;
    var fixture = try fixture_of(arena, script, &shop_german);
    const story = try story_in(arena, &fixture, try german_of(&fixture));
    var words: [256]u64 = undefined;
    var heap: Heap = .{ .words = &words };
    const bell = "wares.list.bell.counted";
    try testing.expectEqualStrings("Gewürz", try read_text(story, "wares.sign", null, &heap));
    try testing.expectEqualStrings("Glocke", try read_text(story, bell, 1, &heap));
    try testing.expectEqualStrings("Glocken", try read_text(story, bell, 2, &heap));
    const lamp = "wares.list.lamp.counted";
    try testing.expectEqualStrings("oil lamps", try read_text(story, lamp, 2, &heap));
    // A variable holds the source's text.
    try testing.expectEqualStrings("Spice", try read_text(story, "sign", null, &heap));

    const memory = try arena.alignedAlloc(u8, alignment, @intCast(Story.data_memory_bytes(4096)));
    var diagnostic: kreate_data.Diagnostic = .{};
    _ = try story.set_data("wares", wares, memory, &diagnostic, &.{});
    try testing.expectEqualStrings("Spice", try read_text(story, "wares.sign", null, &heap));
    try testing.expectEqualStrings("handbells", try read_text(story, bell, 2, &heap));
    _ = try story.clear_data("wares", &.{});
    try testing.expectEqualStrings("Gewürz", try read_text(story, "wares.sign", null, &heap));
    try story.set_language(null);
    try testing.expectEqualStrings("Spice", try read_text(story, "wares.sign", null, &heap));
}

test "§11.3.7: a reload prints in the source language, and says so" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fixture = try fixture_of(arena, shop, &shop_german);
    const story = try story_in(arena, &fixture, try german_of(&fixture));
    _ = try kreate_testing.transcript(arena, story, "a", &.{});
    for ([_]bool{ true, false }) |is_dropped| {
        const bytes = try story.reload_memory_bytes(fixture.linked);
        const memory = try arena.alignedAlloc(u8, alignment, @intCast(bytes));
        const reloaded = try story.reload(fixture.linked, memory, &.{});
        try testing.expectEqual(is_dropped, reloaded.dropped_language);
        try testing.expectEqual(null, story.language());
        try testing.expectEqualStrings("Leave", title_of(story, 1));
    }
}

/// The hashes of a story's state after each of its steps.
const Hashes = struct {
    list: std.ArrayList(u64) = .empty,
    arena: Allocator,

    fn observe(context: *anyopaque, story: *Story, notice: observer.Notice) void {
        if (notice != .step) return;
        const hashes: *Hashes = @ptrCast(@alignCast(context));
        // No pick waits for its step at the end of one.
        const hash = story.state_hash() catch unreachable;
        hashes.list.append(hashes.arena, hash) catch @panic("OOM");
    }
};

/// Plays `script` in the language of `pack`: its transcript, the hashes among it.
fn play_script(
    arena: Allocator,
    script: *const sample_testing.Script,
    translated: *const kreate_testing.Translated,
    pack: ?*const Pack,
    hashes: *Hashes,
) ![]const u8 {
    var written: std.Io.Writer.Allocating = .init(arena);
    var recorder: sample_testing.Recorder =
        .init(&written.writer, translated.linked, script.functions);
    const story = try kreate_testing.story_of(arena, translated.linked, recorder.host());
    recorder.story = story;
    recorder.arena = arena;
    story.observer = .{ .context = hashes, .observe = Hashes.observe };
    try story.set_language(pack);
    for (script.actions) |action| {
        try sample_testing.act(story, &recorder, action);
        try hashes.list.append(arena, try story.state_hash());
    }
    try testing.expect(!recorder.failed);
    return written.written();
}

test "§10.5: each translated sample is in the same state in every language at every step" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var played: u32 = 0;
    for (&sample_testing.scripts) |*script| {
        for (try kreate_testing.link_translated(arena, script.path)) |*translated| {
            var source: Hashes = .{ .arena = arena };
            var other: Hashes = .{ .arena = arena };
            const lines = try play_script(arena, script, translated, null, &source);
            const others = try play_script(arena, script, translated, translated.pack, &other);
            try testing.expectEqualSlices(u64, source.list.items, other.list.items);
            // It did play in the other language.
            try testing.expect(!std.mem.eql(u8, lines, others));
            played += 1;
        }
    }
    try testing.expect(played > 0);
}

/// A host whose one routine tries to switch the language of the story that uses it.
const Switching = struct {
    failure: ?anyerror = null,

    fn host(switching: *Switching) host_module.Host {
        return .{
            .context = switching,
            .binds_routine = binds_routine,
            .call_routine = call_routine,
        };
    }

    fn binds_routine(context: ?*anyopaque, routine: u32) bool {
        _ = .{ context, routine };
        return true;
    }

    fn call_routine(
        context: ?*anyopaque,
        story: *Story,
        routine: u32,
        arguments: []const Value,
        heap: *const Heap,
    ) void {
        _ = .{ routine, arguments, heap };
        const switching: *Switching = @ptrCast(@alignCast(context.?));
        story.set_language(null) catch |failure| {
            switching.failure = failure;
        };
    }
};

test "§11.1.8: a language isn't switched within a step" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var switching: Switching = .{};
    const story = try kreate_testing.story_from(arena,
        \\extern routine switch_it
        \\area a
        \\cue c
        \\    switch_it()
        \\    | On.
        \\end cue
        \\end area
        \\
    , switching.host());
    _ = try kreate_testing.transcript(arena, story, "a", &.{});
    try testing.expectEqual(error.EventInStep, switching.failure.?);
}
