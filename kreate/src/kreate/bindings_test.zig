//! A core's bindings (bindings.zig, spec §11.3.3), written here by hand as
//! `kreate bind --zig` writes them: typed events reach their areas, a host's functions take
//! and give Zig types, and a host or a story that doesn't match is refused.

const std = @import("std");
const testing = std.testing;
const bindings = @import("bindings.zig");
const kreate_testing = @import("testing.zig");
const story_module = @import("story.zig");
const compiler = @import("compiler");

const Linked = compiler.story_linked.Linked;
const alignment = std.mem.Alignment.fromByteUnits(story_module.alignment_max);

const source =
    \\enum Moment: .dawn, .fed
    \\enum Animal: .moth, .hare, .owl
    \\
    \\extern function gold = 5
    \\extern function likes(animal: .Animal, amount: int) = false
    \\extern function name_of(animal: .Animal) = "nobody"
    \\extern function weight(name: text) = 1.5
    \\extern function guests = .moth
    \\extern routine pay(amount: int, share: float, now: bool)
    \\extern routine greet(name: text, animal: .Animal)
    \\extern routine unheard
    \\
    \\actor gate "Gate"
    \\on enter(gate): walk_in
    \\on use(gate): shut
    \\character pip
    \\    | Pip
    \\    on talk: chat
    \\    on near: calls
    \\    on use(.fed): fed
    \\end character
    \\
    \\on happen(.dawn): morning
    \\on happen(.fed): fed
    \\
    \\area morning
    \\    cue only again
    \\        | {gold} {likes(.hare, 3)} {name_of(.owl)} {weight("ab")} {guests}
    \\        pay(4, 0.5, true)
    \\        greet("Hollis", .hare)
    \\        unheard()
    \\    end cue
    \\end area
    \\
    \\area walk_in
    \\    cue only again
    \\        | Through.
    \\    end cue
    \\end area
    \\area shut
    \\    cue only again
    \\        | Shut.
    \\    end cue
    \\end area
    \\area chat
    \\    cue only again
    \\        pip: | Hello.
    \\    end cue
    \\end area
    \\area calls bark
    \\    cue only again
    \\        pip: | You there!
    \\    end cue
    \\end area
    \\
    \\area fed
    \\    var animal = .moth
    \\    var all = [.moth]
    \\    var count = 1
    \\    var share = 0.5
    \\    var well = false
    \\    var by = "nobody"
    \\    cue only again
    \\        | {animal} {all} {count} {share} {well} {by}
    \\    end cue
    \\end area
    \\
;

const Moment = enum { dawn, fed };
const Animal = enum { moth, hare, owl };
const HappenEvent = union(enum) {
    dawn,
    fed: struct {
        animal: Animal,
        all: std.EnumSet(Animal),
        count: i32,
        share: f32,
        well: bool,
        by: ?[]const u8 = null,
    },
    moth,
    hare,
    owl,
};

const Character = enum { pip };
const Prop = enum { gate };
const Actor = union(enum) { character: Character, prop: Prop };

const Area = enum { morning, walk_in, shut, chat, calls, fed };
const AreaSettings = union(Area) {
    morning,
    walk_in,
    shut,
    chat,
    calls,
    fed: struct {
        animal: ?std.EnumSet(Animal) = null,
        all: ?std.EnumSet(Animal) = null,
        count: ?i32 = null,
        share: ?f32 = null,
        well: ?bool = null,
        by: ?[]const u8 = null,
    },
};

const names: bindings.Names = .{
    .enums = &.{
        .{ .name = "Moment", .type = Moment },
        .{ .name = "Animal", .type = Animal },
    },
    .level = enum {},
    .actor = Actor,
    .area = Area,
    .area_settings = AreaSettings,
    .event = HappenEvent,
    .functions = &.{
        .{ .path = "gold", .parameters = &.{}, .result = i32 },
        .{ .path = "likes", .parameters = &.{ Animal, i32 }, .result = bool },
        .{ .path = "name_of", .parameters = &.{Animal}, .result = []const u8 },
        .{ .path = "weight", .parameters = &.{[]const u8}, .result = f32 },
        .{ .path = "guests", .parameters = &.{}, .result = std.EnumSet(Animal) },
    },
    .routines = &.{
        .{ .path = "pay", .parameters = &.{ i32, f32, bool } },
        .{ .path = "greet", .parameters = &.{ []const u8, Animal } },
        .{ .path = "unheard", .parameters = &.{} },
    },
    .data_file = enum {},
    .data = &.{},
};

/// What the core below keeps of the story's calls.
const Core = struct {
    gold: i32 = 9,
    said_buffer: [256]u8 = undefined,
    said_count: u32 = 0,

    fn say(core: *Core, comptime format: []const u8, arguments: anytype) void {
        const rest = core.said_buffer[core.said_count..];
        const text = std.fmt.bufPrint(rest, format ++ "\n", arguments) catch unreachable;
        core.said_count += @intCast(text.len);
    }
};

const CoreHost = struct {
    pub const helper = 3;

    pub fn gold(core: *Core) i32 {
        return core.gold;
    }

    pub fn likes(core: *Core, animal: Animal, amount: i32) bool {
        core.say("likes {t} {d}", .{ animal, amount });
        return animal == .hare and amount == 3;
    }

    /// Declines every animal but the owl.
    pub fn name_of(_: *Core, animal: Animal) ?[]const u8 {
        return if (animal == .owl) "Strix" else null;
    }

    pub fn weight(_: *Core, name: []const u8) f32 {
        return @floatFromInt(name.len);
    }

    pub fn guests(_: *Core) std.EnumSet(Animal) {
        return .initMany(&.{ .moth, .owl });
    }

    pub fn pay(core: *Core, amount: i32, share: f32, now: bool) void {
        core.say("pay {d} {d} {}", .{ amount, share, now });
    }

    pub fn greet(core: *Core, name: []const u8, animal: Animal) void {
        core.say("greet {s} {t}", .{ name, animal });
    }
};

fn memory_of(
    arena: std.mem.Allocator,
    linked: *const Linked,
) ![]align(story_module.alignment_max) u8 {
    const bytes = try bindings.Bound(names, *Core, CoreHost).memory_bytes(linked);
    return arena.alignedAlloc(u8, alignment, @intCast(bytes));
}

fn link_source(arena: std.mem.Allocator, text: []const u8) !*const Linked {
    return kreate_testing.link(arena, &.{.{ .path = "story.krt", .bytes = text }});
}

test "a core plays a story by its bindings: typed events, functions and routines" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link_source(arena, source);
    var core: Core = .{};
    var bound: bindings.Bound(names, *Core, CoreHost) = undefined;
    try bound.init(&core, &.{ .linked = linked }, try memory_of(arena, linked));
    try bound.set_level(null);

    var text: std.Io.Writer.Allocating = .init(arena);
    try testing.expectEqual(.started, try bound.happen(.dawn, .{}));
    try kreate_testing.write_steps(&bound.story, &text.writer, &.{});
    try testing.expectEqual(.started, try bound.happen(.fed, .{
        .animal = .owl,
        .all = .initMany(&.{ .hare, .owl }),
        .count = 7,
        .share = 0.25,
        .well = true,
    }));
    try testing.expectEqual(.dropped, try bound.happen_or_drop(.dawn, .{}));
    try kreate_testing.write_steps(&bound.story, &text.writer, &.{});
    _ = try bound.happen(.fed, .{
        .animal = .hare,
        .all = .empty,
        .count = -1,
        .share = 1.0,
        .well = false,
        .by = "Hollis",
    });
    try kreate_testing.write_steps(&bound.story, &text.writer, &.{});
    try testing.expectEqualStrings(
        \\9 true Strix 2 moth, owl
        \\= ran out in morning
        \\owl hare, owl 7 0.25 true nobody
        \\= ran out in fed
        \\hare -1 1 false Hollis
        \\= ran out in fed
        \\
    , text.written());
    try testing.expectEqualStrings(
        \\likes hare 3
        \\pay 4 0.5 true
        \\greet Hollis hare
        \\
    , core.said_buffer[0..core.said_count]);
}

test "a core sends the events about an actor typed, and drops them on demand" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link_source(arena, source);
    var core: Core = .{};
    const Bound = bindings.Bound(names, *Core, CoreHost);
    var bound: Bound = undefined;
    try bound.init(&core, &.{ .linked = linked }, try memory_of(arena, linked));
    var text: std.Io.Writer.Allocating = .init(arena);
    const story = &bound.story;

    try testing.expectEqual(.started, try bound.talk(.{ .character = .pip }));
    try testing.expectEqual(.dropped, try bound.talk_or_drop(.{ .character = .pip }));
    try testing.expectEqual(.dropped, try bound.enter_or_drop(.gate));
    try testing.expectEqual(.dropped, try bound.use_or_drop(.{ .prop = .gate }, .moth, .{}));
    // A bark is never dropped.
    try testing.expectEqual(.barked, try bound.near(.pip));
    try testing.expectEqual(.barked, try bound.near_or_drop(.pip));
    try kreate_testing.write_steps(story, &text.writer, &.{});
    try testing.expectEqual(.started, try bound.enter(.gate));
    try kreate_testing.write_steps(story, &text.writer, &.{});
    try testing.expectEqual(.started, try bound.use(.{ .prop = .gate }, .moth, .{}));
    try kreate_testing.write_steps(story, &text.writer, &.{});
    try testing.expectEqual(.unanswered, try bound.talk(.{ .prop = .gate }));
    try testing.expectEqual(.started, try bound.use(.{ .character = .pip }, .fed, .{
        .animal = .hare,
        .all = .initOne(.moth),
        .count = 2,
        .share = 0.5,
        .well = true,
        .by = "Pip",
    }));
    try kreate_testing.write_steps(story, &text.writer, &.{});
    try testing.expectEqualStrings(
        \\pip [Pip] : Hello.
        \\= ran out in chat
        \\Through.
        \\= ran out in walk_in
        \\Shut.
        \\= ran out in shut
        \\hare moth 2 0.5 true Pip
        \\= ran out in fed
        \\
    , text.written());

    // A prop is no argument of `near`, nor a character of `enter`: neither compiles.
    const near_takes = @typeInfo(@TypeOf(Bound.near)).@"fn".param_types;
    const enter_takes = @typeInfo(@TypeOf(Bound.enter)).@"fn".param_types;
    try testing.expect(near_takes[1] == Character and !@hasField(Character, "gate"));
    try testing.expect(enter_takes[1] == Prop and !@hasField(Prop, "pip"));
}

test "§11.1.1: a core starts an area typed, with its variables set or as written" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link_source(arena, source);
    var core: Core = .{};
    var bound: bindings.Bound(names, *Core, CoreHost) = undefined;
    try bound.init(&core, &.{ .linked = linked }, try memory_of(arena, linked));
    var text: std.Io.Writer.Allocating = .init(arena);
    const story = &bound.story;
    for (std.enums.values(Area)) |area| {
        try testing.expectEqual(story.find_area(@tagName(area)).?, bound.record_of(area));
        try testing.expect(try bound.would_play(area));
    }
    try testing.expect(story.idle());

    try bound.start(.chat);
    try testing.expectError(error.RunActive, bound.start(.fed));
    try kreate_testing.write_steps(story, &text.writer, &.{});
    try bound.start(.fed);
    try kreate_testing.write_steps(story, &text.writer, &.{});
    const settings: AreaSettingsOfFed = .{
        .animal = .initOne(.owl),
        .all = .initMany(&.{ .hare, .owl }),
        .share = 0.25,
        .by = "Hollis",
    };
    try testing.expect(try bound.would_play_with(.fed, settings));
    try bound.start_with(.fed, settings);
    try kreate_testing.write_steps(story, &text.writer, &.{});
    try bound.start_with(.shut, .{});
    try kreate_testing.write_steps(story, &text.writer, &.{});
    try testing.expectEqualStrings(
        \\pip [Pip] : Hello.
        \\= ran out in chat
        \\moth moth 1 0.5 false nobody
        \\= ran out in fed
        \\owl hare, owl 1 0.25 false Hollis
        \\= ran out in fed
        \\Shut.
        \\= ran out in shut
        \\
    , text.written());
}

const AreaSettingsOfFed = @FieldType(AreaSettings, "fed");

test "§11.3.7: a story that gains an area, or an area's other variables, plays on" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const more = "area dusk\n    cue only\n        | Dusk.\n    end cue\nend area\narea morning\n";
    const gained = try std.mem.replaceOwned(u8, arena, source, "area morning\n", more);
    const counted = try std.mem.replaceOwned(u8, arena, gained, "var count = 1", "var count = 1.5");
    const changed = try std.mem.replaceOwned(u8, arena, counted, "{share} ", "");
    const without = try std.mem.replaceOwned(u8, arena, changed, "    var share = 0.5\n", "");
    // The event's data has them all: its line goes.
    const linked = try link_source(
        arena,
        try std.mem.replaceOwned(u8, arena, without, "on happen(.fed): fed\n", ""),
    );
    var core: Core = .{};
    var bound: bindings.Bound(names, *Core, CoreHost) = undefined;
    try bound.init(&core, &.{ .linked = linked }, try memory_of(arena, linked));
    // Every record after the new area's has moved.
    try testing.expectEqual(bound.story.find_area("shut").?, bound.record_of(.shut));
    try testing.expect(bound.record_of(.shut) != @backingInt(Area.shut));
    try testing.expect(try bound.would_play_with(.fed, .{ .well = true }));
    try testing.expectError(error.NotAreaVariable, bound.start_with(.fed, .{ .share = 1.0 }));
    try testing.expectError(error.TypeMismatch, bound.start_with(.fed, .{ .count = 2 }));
    try testing.expect(bound.story.idle());
    try bound.start_with(.fed, .{ .well = true });
    try testing.expect(!bound.story.idle());
}

test "a host that declares nothing binds nothing: every fallback runs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link_source(arena, source);
    var core: Core = .{};
    var bound: bindings.Bound(names, *Core, struct {}) = undefined;
    try bound.init(&core, &.{ .linked = linked }, try memory_of(arena, linked));
    var text: std.Io.Writer.Allocating = .init(arena);
    _ = try bound.happen(.dawn, .{});
    try kreate_testing.write_steps(&bound.story, &text.writer, &.{});
    try testing.expectEqualStrings(
        \\5 false nobody 1.5 moth
        \\= ran out in morning
        \\
    , text.written());
}

test "a story the bindings weren't written from is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const changes = [_][2][]const u8{
        .{ "enum Moment: .dawn, .fed", "enum Hour: .dawn, .fed" },
        .{ ".hare, .owl\n", ".owl, .hare\n" },
        .{ ".hare, .owl\n", ".hare, .owl, .lynx\n" },
        .{ "gold = 5", "gold = 5.0" },
        .{ "gate", "door" },
        .{ "shut", "closed" },
        .{ "pip", "wren" },
        .{ "actor gate", "actor lamp \"Lamp\"\nactor gate" },
        .{ "on happen(.dawn)", "character wren\n    | Wren\nend character\non happen(.dawn)" },
        .{ "extern routine unheard\n", "extern routine unheard\nextern routine more\n" },
        .{ "pay(amount: int, share", "pay(amount, share" },
        .{ "greet(name: text, animal: .Animal)", "greet(name: text, animal: .Moment)" },
    };
    for (changes) |change| {
        // The last change's use would no longer link: the area's rows go.
        const at = std.mem.indexOf(u8, source, "        pay(").?;
        const end = std.mem.indexOf(u8, source, "        unheard(").?;
        const short = try std.mem.concat(arena, u8, &.{ source[0..at], source[end..] });
        const changed = try std.mem.replaceOwned(u8, arena, short, change[0], change[1]);
        try testing.expect(!std.mem.eql(u8, short, changed));
        const linked = try link_source(arena, changed);
        try expect_refused(names, arena, linked);
    }
}

/// `linked` isn't the story that `own_names` were written from: a core hears of it when it
/// asks for the memory, as when it loads the story, and from `init`.
fn expect_refused(
    comptime own_names: bindings.Names,
    arena: std.mem.Allocator,
    linked: *const Linked,
) !void {
    const Bound = bindings.Bound(own_names, *Core, struct {});
    try testing.expectError(error.BindingsDiffer, Bound.memory_bytes(linked));
    var core: Core = .{};
    var bound: Bound = undefined;
    // More than any of the test stories takes.
    const memory = try arena.alignedAlloc(u8, alignment, 4 * 1024 * 1024);
    try testing.expect(story_module.Story.memory_bytes(linked) < memory.len / 2);
    const made = bound.init(&core, &.{ .linked = linked }, memory);
    try testing.expectError(error.BindingsDiffer, made);
}

test "a host's function of another name or type is a mistake, named when it compiles" {
    const cases = .{
        .{ CoreHost, null },
        .{ struct {
            pub fn silver(_: *Core) i32 {
                return 1;
            }
        }, "Host.silver names no extern function or routine of the story" },
        .{ struct {
            pub fn gold(_: *Core) i64 {
                return 1;
            }
        }, "the story's extern function takes (*bindings_test.Core) and returns i32, " ++
            "or ?i32 to let its fallback run" },
        .{ struct {
            pub fn likes(_: *Core, _: i32, _: Animal) bool {
                return true;
            }
        }, "takes (*bindings_test.Core, bindings_test.Animal, i32) and returns bool, " ++
            "or ?bool to let its fallback run" },
        .{ struct {
            pub fn pay(_: *Core, _: i32) void {}
        }, "the story's extern routine takes (*bindings_test.Core, i32, f32, bool) and " ++
            "returns void" },
        .{ struct {
            pub fn unheard(_: *Core) bool {
                return true;
            }
        }, "takes (*bindings_test.Core) and returns void" },
        // One item will do where a function gives items.
        .{ struct {
            pub fn guests(_: *Core) ?Animal {
                return null;
            }
        }, null },
    };
    inline for (cases) |case| {
        const Host, const expected = case;
        const found = comptime bindings.mistake(names, *Core, Host);
        if (@TypeOf(expected) == @TypeOf(null)) {
            try testing.expectEqual(null, found);
        } else {
            try testing.expectStringEndsWith(found.?, expected);
        }
    }
}

test "a strict host that lacks externs is a mistake that names each of them" {
    const strict = comptime strict: {
        var strict = names;
        strict.strict = true;
        break :strict strict;
    };
    const Lacking = struct {
        pub const gold = CoreHost.gold;
        pub const likes = CoreHost.likes;
        pub const name_of = CoreHost.name_of;
        pub const guests = CoreHost.guests;
        pub const pay = CoreHost.pay;
    };
    try testing.expectEqual(null, comptime bindings.mistake(names, *Core, Lacking));
    try testing.expectEqualStrings(
        "a strict build needs a function in Host for each extern of the story; it lacks:" ++
            "\n    extern function weight\n    extern routine greet" ++
            "\n    extern routine unheard",
        comptime bindings.mistake(strict, *Core, Lacking).?,
    );
    const Complete = struct {
        pub const gold = CoreHost.gold;
        pub const likes = CoreHost.likes;
        pub const name_of = CoreHost.name_of;
        pub const weight = CoreHost.weight;
        pub const guests = CoreHost.guests;
        pub const pay = CoreHost.pay;
        pub const greet = CoreHost.greet;
        pub fn unheard(_: *Core) void {}
    };
    try testing.expectEqual(null, comptime bindings.mistake(strict, *Core, Complete));
    // It compiles as a story's host.
    try testing.expect(@sizeOf(bindings.Bound(strict, *Core, Complete)) > 0);
}

const data_schema =
    \\$ = Market
    \\
    \\struct Market {
    \\    days: int,
    \\    stalls: Stalls,
    \\    ferry: Ferry,
    \\    /// kreate: enum Spice
    \\    spices: {:}Price,
    \\    /// kreate: area
    \\    weights: {:}float,
    \\
    \\    struct Stalls { open: ?bool, names: []bytes, best: any }
    \\    struct Ferry {
    \\        /// kreate: text
    \\        name: bytes,
    \\        /// kreate: text
    \\        sign: ?bytes,
    \\        /// kreate: item Spice
    \\        cargo: []any,
    \\        fare: Fare,
    \\        union Fare { free, coins: int }
    \\    }
    \\    struct Price { base: int }
    \\}
    \\
;

const data_document =
    \\.{
    \\    .days = 3,
    \\    .stalls = .{ .open = null, .names = ["a", "b\"c"], .best = .x },
    \\    .ferry = .{ .name = "Pip", .sign = null, .cargo = [.clove], .fare = .coins(4) },
    \\    .spices = { "pepper": .{ .base = 2 }, "clove": .{ .base = 9 } },
    \\    .weights = { "a": 1.5 },
    \\}
    \\
;

const Spice = enum { pepper, clove };
const Price = struct { base: i32 };
const Ferry = struct {
    name: []const u8,
    sign: ?[]const u8,
    cargo: []const Spice,
    fare: union(enum) { free, coins: i32 },
};
const Market = struct {
    days: i32,
    stalls: struct { open: ?bool, names: []const []const u8 },
    ferry: Ferry,
    spices: std.EnumArray(Spice, Price),
    weights: []const bindings.KeyedEntry(MarketArea, f32),
};

const MarketArea = enum { a };

const market_files = [_]compiler.story_files.Entry{
    .{ .path = "story.krt", .bytes = "area a\ncue c\n    | Hello.\nend cue\nend area\n" },
    .{ .path = "market.ziggy", .bytes = data_document },
    .{ .path = "market.ziggy-schema", .bytes = data_schema },
};

fn data_names(comptime Root: type) bindings.Names {
    return .{
        .enums = &.{.{ .name = "Spice", .type = Spice }},
        .level = enum {},
        .actor = union(enum) { character: enum {}, prop: enum {} },
        .area = MarketArea,
        .area_settings = union(MarketArea) { a },
        .event = union(enum) { pepper, clove },
        .functions = &.{},
        .routines = &.{},
        .data_file = enum { market },
        .data = &.{.{ .path = "market", .type = Root, .texts = &.{
            .{ .type = Ferry, .field = "name" },
            .{ .type = Ferry, .field = "sign" },
        } }},
    };
}

test "a core reads the story's data in its schema's types" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try kreate_testing.link(arena, &market_files);
    const Bound = bindings.Bound(data_names(Market), *Core, struct {});
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    const memory = try arena.alignedAlloc(u8, alignment, bytes);
    var core: Core = .{};
    var bound: Bound = undefined;
    try bound.init(&core, &.{ .linked = linked }, memory);
    const market = bound.data(.market);
    try testing.expectEqual(3, market.days);
    try testing.expectEqual(null, market.stalls.open);
    try testing.expectEqualStrings("b\"c", market.stalls.names[1]);
    try testing.expectEqualSlices(Spice, &.{.clove}, market.ferry.cargo);
    try testing.expectEqual(4, market.ferry.fare.coins);
    try testing.expectEqual(9, market.spices.get(.clove).base);
    try testing.expectEqual(MarketArea.a, market.weights[0].key);
    try testing.expectEqual(1.5, market.weights[0].value);
    try testing.expectEqualStrings("Pip", bound.text(.market, .ferry, .name));
    try testing.expectEqual(null, bound.text(.market, .ferry, .sign));

    // Bindings of an older schema, which had another field.
    const Old = bindings.Bound(data_names(struct { nights: i32 }), *Core, struct {});
    var old: Old = undefined;
    const made = old.init(&core, &.{ .linked = linked }, memory);
    try testing.expectError(error.BindingsDiffer, made);
    try testing.expectEqualStrings("market.ziggy-schema", old.diagnostic.path);
}

test "a story whose data the bindings weren't written from is refused" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const more_script = "area a\ncue c\n    | Hello.\nend cue\nend area\n" ++
        "area b\ncue c\n    | Hi.\nend cue\nend area\n";
    // The place of a file, and what changes in it.
    const Change = struct { u32, []const u8, []const u8 };
    const changes = [_]Change{
        // A key more, a key less, one of another name, and keys that moved: another enum.
        .{ 1, "\"clove\": .{", "\"mace\": .{ .base = 1 }, \"clove\": .{" },
        .{ 1, "\"pepper\": .{ .base = 2 }, ", "" },
        .{ 1, "\"pepper\"", "\"mace\"" },
        .{ 1, "{ \"pepper\": .{ .base = 2 }, \"clove\": .{ .base = 9 } }", "{ \"clove\": " ++
            ".{ .base = 9 }, \"pepper\": .{ .base = 2 } }" },
        // Another type.
        .{ 2, "open: ?bool", "open: ?int" },
        // An area more is no matter (below), but data that names it is.
        .{ 1, "{ \"a\": 1.5 }", "{ \"a\": 1.5, \"b\": 2.0 }" },
    };
    var files = market_files;
    files[0].bytes = more_script;
    for (changes) |change| {
        const place, const from, const to = change;
        const before = files[place].bytes;
        defer files[place].bytes = before;
        files[place].bytes = try std.mem.replaceOwned(u8, arena, before, from, to);
        try testing.expect(!std.mem.eql(u8, before, files[place].bytes));
        const linked = try kreate_testing.link(arena, &files);
        try expect_refused(data_names(Market), arena, linked);
    }
    const wider = try kreate_testing.link(arena, &files);
    _ = try bindings.Bound(data_names(Market), *Core, struct {}).memory_bytes(wider);
    const gone = try kreate_testing.link(arena, files[0..1]);
    try expect_refused(data_names(Market), arena, gone);
}
