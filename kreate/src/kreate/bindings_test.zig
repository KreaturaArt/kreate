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

const names: bindings.Names = .{
    .enums = &.{
        .{ .name = "Moment", .type = Moment },
        .{ .name = "Animal", .type = Animal },
    },
    .level = enum {},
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
    try bound.init(&core, linked, try memory_of(arena, linked));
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

test "a host that declares nothing binds nothing: every fallback runs" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const linked = try link_source(arena, source);
    var core: Core = .{};
    var bound: bindings.Bound(names, *Core, struct {}) = undefined;
    try bound.init(&core, linked, try memory_of(arena, linked));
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
        var core: Core = .{};
        var bound: bindings.Bound(names, *Core, CoreHost) = undefined;
        const memory = try memory_of(arena, linked);
        try testing.expectError(error.BindingsDiffer, bound.init(&core, linked, memory));
    }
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
    weights: []const bindings.Entry(f32),
};

fn data_names(comptime Root: type) bindings.Names {
    return .{
        .enums = &.{.{ .name = "Spice", .type = Spice }},
        .level = enum {},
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
    const linked = try kreate_testing.link(arena, &.{
        .{ .path = "story.krt", .bytes = "area a\ncue c\n    | Hello.\nend cue\nend area\n" },
        .{ .path = "market.ziggy", .bytes = data_document },
        .{ .path = "market.ziggy-schema", .bytes = data_schema },
    });
    const Bound = bindings.Bound(data_names(Market), *Core, struct {});
    const bytes: usize = @intCast(try Bound.memory_bytes(linked));
    const memory = try arena.alignedAlloc(u8, alignment, bytes);
    var core: Core = .{};
    var bound: Bound = undefined;
    try bound.init(&core, linked, memory);
    const market = bound.data(.market);
    try testing.expectEqual(3, market.days);
    try testing.expectEqual(null, market.stalls.open);
    try testing.expectEqualStrings("b\"c", market.stalls.names[1]);
    try testing.expectEqualSlices(Spice, &.{.clove}, market.ferry.cargo);
    try testing.expectEqual(4, market.ferry.fare.coins);
    try testing.expectEqual(9, market.spices.get(.clove).base);
    try testing.expectEqualStrings("a", market.weights[0].key);
    try testing.expectEqual(1.5, market.weights[0].value);
    try testing.expectEqualStrings("Pip", bound.text(.market, .ferry, .name));
    try testing.expectEqual(null, bound.text(.market, .ferry, .sign));

    // Bindings of an older schema, which had another field.
    const Old = bindings.Bound(data_names(struct { nights: i32 }), *Core, struct {});
    var old: Old = undefined;
    try testing.expectError(error.BindingsDiffer, old.init(&core, linked, memory));
    try testing.expectEqualStrings("market.ziggy-schema", old.diagnostic.path);
}
