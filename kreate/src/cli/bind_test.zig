//! `kreate bind --zig` (bind.zig): the whole file for a story with one of each thing it
//! writes, and the errors of a story it can't write one for. That the samples' files
//! compile is test/bindings.zig's.

const std = @import("std");
const testing = std.testing;
const cli = @import("root.zig");

const schema =
    \\$ = Game
    \\
    \\struct Game {
    \\    /// kreate: enum
    \\    union Moment {
    \\        dawn,
    \\        fed: Fed,
    \\    }
    \\
    \\    struct Fed {
    \\        /// kreate: item Animal
    \\        animal: any,
    \\        /// kreate: item Animal
    \\        all: []any,
    \\        count: ?int,
    \\        by: bytes,
    \\    }
    \\}
    \\
;

const prices_schema =
    \\$ = Prices
    \\
    \\struct Prices {
    \\    left_out: any,
    \\    /// kreate: enum Spice
    \\    spices: {:}Spice,
    \\    ferry: ?Ferry,
    \\    /// kreate: area
    \\    first: ?bytes,
    \\    /// kreate: range 1 100
    \\    chance: int,
    \\    /// kreate: range -1 1000
    \\    offset: ?int,
    \\    /// kreate: area
    \\    weights: {:}[]bytes,
    \\
    \\    struct Spice {
    \\        /// kreate: text
    \\        name: bytes,
    \\        weights: {:}[]float,
    \\        /// kreate: template Label
    \\        label: ?bytes,
    \\
    \\        struct Label {
    \\            left: int,
    \\            by: ?bytes,
    \\            /// kreate: item Spice
    \\            goes_with: any,
    \\        }
    \\    }
    \\
    \\    struct Ferry {
    \\        fare: Fare,
    \\        union Fare {
    \\            free,
    \\            coins: int,
    \\            /// kreate: range 1 9
    \\            tokens: int,
    \\        }
    \\    }
    \\}
    \\
;

const prices_document =
    \\.{
    \\    .left_out = .x,
    \\    .spices = { "pepper": .{ .name = "Pepper", .weights = {} } },
    \\    .ferry = null,
    \\    .first = "fair.opening",
    \\    .chance = 5,
    \\    .weights = { "fed": ["x"] },
    \\}
    \\
;

const story_source =
    \\enum Animal: .moth, .error
    \\extern function gold = 5
    \\extern function guests = .moth
    \\extern routine pay(amount: int, share: float) @wait
    \\extern routine greet(name: text)
    \\extern routine lose_hp(amount: int(1, 999), by: int(-1, 1))
    \\
    \\actor gate "Gate"
    \\character pip
    \\    | Pip
    \\end character
    \\
    \\on happen(.fed): fed
    \\
    \\area fed
    \\    var animal = .moth
    \\    var all = []
    \\    var count = 1
    \\    var by = "nobody"
    \\    cue only
    \\        | Fed {count}.
    \\    end cue
    \\end area
    \\
;

const expected =
    \\//! Written by `kreate bind --zig` from the linked story (spec §11.3.3). Every build
    \\//! writes it anew: don't edit it, and don't check it in.
    \\
    \\const std = @import("std");
    \\pub const kreate = @import("kreate");
    \\
    \\/// The story with its languages, as `kreate.addStory` embeds it, for
    \\/// `kreate.Bundle.load_trusted`.
    \\pub fn bundle() []const u8 {
    \\    return @embedFile("story_bundle");
    \\}
    \\
    \\pub const Animal = enum {
    \\    moth,
    \\    @"error",
    \\};
    \\
    \\pub const Spice = enum {
    \\    pepper,
    \\};
    \\
    \\pub const Moment = enum {
    \\    dawn,
    \\    fed,
    \\};
    \\
    \\/// The story's languages, the one it is written in first, for `Bound.set_language`.
    \\pub const Language = enum {
    \\    en,
    \\};
    \\
    \\/// The story's levels, for `Bound.set_level`.
    \\pub const Level = enum {
    \\    fair,
    \\};
    \\
    \\/// The story's characters, for `Bound.near`.
    \\pub const Character = enum {
    \\    @"fair.fenn",
    \\    pip,
    \\};
    \\
    \\/// The story's props, for `Bound.enter`.
    \\pub const Prop = enum {
    \\    gate,
    \\};
    \\
    \\/// A character or a prop, for `Bound.talk` and `Bound.use`.
    \\pub const Actor = union(enum) {
    \\    character: Character,
    \\    prop: Prop,
    \\};
    \\
    \\/// The story's areas, for `Bound.start` and `Bound.would_play`.
    \\pub const Area = enum {
    \\    @"fair.opening",
    \\    fed,
    \\};
    \\
    \\/// Each area's variables, for `Bound.start_with`: one left null starts as written.
    \\pub const AreaSettings = union(Area) {
    \\    @"fair.opening",
    \\    fed: struct {
    \\        animal: ?std.EnumSet(Animal) = null,
    \\        count: ?i32 = null,
    \\        by: ?[]const u8 = null,
    \\    },
    \\};
    \\
    \\/// Every item, with the settings its event carries, for `Bound.happen` and `Bound.use`.
    \\pub const HappenEvent = union(enum) {
    \\    moth,
    \\    @"error",
    \\    pepper,
    \\    dawn,
    \\    fed: struct {
    \\        animal: Animal,
    \\        all: std.EnumSet(Animal),
    \\        count: ?i32 = null,
    \\        by: []const u8,
    \\    },
    \\};
    \\
    \\/// The story's data files, for `Bound.data` and `Bound.text`.
    \\pub const DataFile = enum {
    \\    @"fair.prices",
    \\};
    \\
    \\const story = @This();
    \\
    \\/// Each data file's types, by its schema's names.
    \\pub const data = struct {
    \\    pub const @"fair.prices" = struct {
    \\        pub const Prices = struct {
    \\            spices: std.EnumArray(story.Spice, story.data.@"fair.prices".Prices.Spice),
    \\            ferry: ?story.data.@"fair.prices".Prices.Ferry,
    \\            first: ?story.Area,
    \\            chance: u8,
    \\            offset: ?i16,
    \\            weights: []const kreate.bindings.KeyedEntry(story.Area, []const []const u8),
    \\
    \\            pub const Spice = struct {
    \\                name: []const u8,
    \\                weights: []const kreate.bindings.Entry([]const f32),
    \\                label: ?[]const u8,
    \\
    \\                pub const Label = struct {
    \\                    left: i32,
    \\                    by: ?[]const u8,
    \\                    goes_with: ?story.Spice,
    \\                };
    \\            };
    \\
    \\            pub const Ferry = struct {
    \\                fare: story.data.@"fair.prices".Prices.Ferry.Fare,
    \\
    \\                pub const Fare = union(enum) {
    \\                    free,
    \\                    coins: i32,
    \\                    tokens: u8,
    \\                };
    \\            };
    \\        };
    \\    };
    \\};
    \\
    \\/// The story, played by a core whose `Host` declares a `pub` function for each extern
    \\/// it implements: `context` comes first, then the extern's parameters. An extern it
    \\/// doesn't declare is unbound, and its fallback runs.
    \\pub fn Bound(comptime Context: type, comptime Host: type) type {
    \\    return kreate.bindings.Bound(names, Context, Host);
    \\}
    \\
    \\/// The story's text templates, rendered with no story running; `Bound.texts` has a
    \\/// playing story's.
    \\pub const Texts = kreate.bindings.Texts(names);
    \\
    \\const names: kreate.bindings.Names = .{
    \\    .level = Level,
    \\    .actor = Actor,
    \\    .area = Area,
    \\    .area_settings = AreaSettings,
    \\    .event = HappenEvent,
    \\    .language = Language,
    \\    .enums = &.{
    \\        .{ .name = "Animal", .type = Animal },
    \\        .{ .name = "Spice", .type = Spice },
    \\        .{ .name = "Moment", .type = Moment },
    \\    },
    \\    .functions = &.{
    \\        .{ .path = "gold", .parameters = &.{}, .result = i32 },
    \\        .{ .path = "guests", .parameters = &.{}, .result = std.EnumSet(Animal) },
    \\    },
    \\    .routines = &.{
    \\        .{ .path = "fair.ring", .parameters = &.{} },
    \\        .{ .path = "pay", .parameters = &.{ i32, f32 } },
    \\        .{ .path = "greet", .parameters = &.{[]const u8} },
    \\        .{ .path = "lose_hp", .parameters = &.{ u16, i8 } },
    \\    },
    \\    .data_file = DataFile,
    \\    .data = &.{
    \\        .{ .path = "fair.prices", .type = story.data.@"fair.prices".Prices, .texts = &.{
    \\            .{ .type = story.data.@"fair.prices".Prices.Spice, .field = "name" },
    \\        }, .templates = &.{
    \\            .{
    \\                .type = story.data.@"fair.prices".Prices.Spice,
    \\                .field = "label",
    \\                .slots = story.data.@"fair.prices".Prices.Spice.Label,
    \\            },
    \\        } },
    \\    },
    \\};
    \\
;

const Ran = struct { status: cli.Status, out: []const u8, err: []const u8 };

fn run(arena: std.mem.Allocator, cwd: std.Io.Dir, arguments: []const []const u8) Ran {
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const context: cli.Context = .{
        .io = testing.io,
        .arena = arena,
        .gpa = testing.allocator,
        .cwd = cwd,
        .out = &out.writer,
        .err = &err.writer,
    };
    const status = cli.run(&context, arguments);
    return .{ .status = status, .out = out.written(), .err = err.written() };
}

test "kreate bind --zig writes every name, to standard output or a file" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const folder = temporary.dir;
    try folder.createDirPath(io, "tale/fair");
    try folder.writeFile(io, .{ .sub_path = "tale/story.krt", .data = story_source });
    try folder.writeFile(io, .{ .sub_path = "tale/game.ziggy-schema", .data = schema });
    const fair = "extern routine ring\ncharacter fenn\n    | Fenn\nend character\n" ++
        "area opening @event\ncue only\n    | Open.\nend cue\nend area\n";
    try folder.writeFile(io, .{ .sub_path = "tale/fair/fair.krt", .data = fair });
    const prices = "tale/fair/prices.ziggy";
    try folder.writeFile(io, .{ .sub_path = prices, .data = prices_document });
    try folder.writeFile(io, .{ .sub_path = prices ++ "-schema", .data = prices_schema });

    const printed = run(arena, folder, &.{ "bind", "--zig", "tale" });
    try testing.expectEqualStrings("", printed.err);
    try testing.expectEqual(.ok, printed.status);
    try testing.expectEqualStrings(expected, printed.out);
    const saved = run(arena, folder, &.{ "bind", "tale", "--zig", "-o", "tale.zig" });
    try testing.expectEqual(.ok, saved.status);
    try testing.expectEqualStrings("", saved.out);
    const written = try folder.readFileAlloc(io, "tale.zig", arena, .unlimited);
    try testing.expectEqualStrings(expected, written);

    // A strict file differs where it says so.
    const strict = run(arena, folder, &.{ "bind", "--zig", "--strict", "tale" });
    try testing.expectEqual(.ok, strict.status);
    try testing.expect(std.mem.indexOf(u8, strict.out, "    .strict = true,\n") != null);
    try testing.expect(std.mem.indexOf(u8, strict.out, "is a compile error") != null);
    try testing.expect(std.mem.indexOf(u8, expected, "strict") == null);
}

test "§3.6.5: a keyed map's enum has its items in the order the keys are written in" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const folder = temporary.dir;
    try folder.createDirPath(io, "tale");
    const story = "area a\ncue c\n    | Hello.\nend cue\nend area\n";
    try folder.writeFile(io, .{ .sub_path = "tale/story.krt", .data = story });
    const cases = [_][2][]const u8{
        .{
            "{ \"owl\": .{}, \"horseshoe\": .{}, \"bell\": .{} }",
            "owl,\n    horseshoe,\n    bell",
        },
        // The last key moved to the front, and the bindings written again.
        .{
            "{ \"bell\": .{}, \"owl\": .{}, \"horseshoe\": .{} }",
            "bell,\n    owl,\n    horseshoe",
        },
    };
    // The map is the document's root, or a field of the struct that is; its values' struct may
    // have the enum's name.
    const layouts = [_]struct { schema: []const u8, before: []const u8, after: []const u8 }{
        .{
            .schema = "/// kreate: enum Relic\n$ = {:}Relic\nstruct Relic { cost: ?int }\n",
            .before = "",
            .after = "",
        },
        .{
            .schema = "$ = File\nstruct File {\n    hand: int,\n    /// kreate: enum Relic\n" ++
                "    relics: {:}Relic,\n    struct Relic { cost: ?int }\n}\n",
            .before = ".hand = 3,\n.relics = ",
            .after = ",\n",
        },
    };
    for (layouts) |layout| for (cases) |case| {
        const schema_path = "tale/relics.ziggy-schema";
        try folder.writeFile(io, .{ .sub_path = schema_path, .data = layout.schema });
        const parts = [_][]const u8{ layout.before, case[0], layout.after };
        const data = try std.mem.concat(arena, u8, &parts);
        try folder.writeFile(io, .{ .sub_path = "tale/relics.ziggy", .data = data });
        const printed = run(arena, folder, &.{ "bind", "--zig", "tale" });
        try testing.expectEqualStrings("", printed.err);
        const written = try std.fmt.allocPrint(arena, "enum {{\n    {s},\n}};", .{case[1]});
        try testing.expect(std.mem.indexOf(u8, printed.out, "Relic = " ++ "enum {") != null);
        try testing.expect(std.mem.indexOf(u8, printed.out, written) != null);
    };
}

test "§3.6.4: a field's default is the Zig field's, but for a case with a value" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const folder = temporary.dir;
    try folder.createDirPath(io, "tale");
    const story = "area a\ncue c\n    | Hello.\nend cue\nend area\n";
    try folder.writeFile(io, .{ .sub_path = "tale/story.krt", .data = story });
    const relics_schema =
        \\/// kreate: enum Relic
        \\$ = {:}Relic
        \\struct Relic {
        \\    cost: int = -1,
        \\    ratio: float = 0.5,
        \\    far: float = -inf,
        \\    lit: bool = true,
        \\    bonus: ?int = null,
        \\    /// kreate: item Relic
        \\    next: ?any = .bell,
        \\    reward: Reward = .nothing,
        \\    special: Reward = .gold(2),
        \\    union Reward { nothing, gold: int }
        \\}
        \\
    ;
    try folder.writeFile(io, .{ .sub_path = "tale/relics.ziggy-schema", .data = relics_schema });
    try folder.writeFile(io, .{ .sub_path = "tale/relics.ziggy", .data = "{ \"bell\": .{} }" });
    const printed = run(arena, folder, &.{ "bind", "--zig", "tale" });
    try testing.expectEqualStrings("", printed.err);
    const fields = [_][]const u8{
        "cost: i32 = -1,",
        "ratio: f32 = 0.5,",
        "far: f32 = -std.math.inf(f32),",
        "lit: bool = true,",
        "bonus: ?i32 = null,",
        "next: ?story.Relic = .bell,",
        "reward: story.data.relics.Relic.Reward = .nothing,",
        "special: story.data.relics.Relic.Reward,",
    };
    for (fields) |field| {
        errdefer std.debug.print("missing {s} in\n{s}\n", .{ field, printed.out });
        try testing.expect(std.mem.indexOf(u8, printed.out, field) != null);
    }
}

test "§11.3.4: what a union declares stands in it, and a story's enum declares nothing" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const folder = temporary.dir;
    try folder.createDirPath(io, "tale");
    const story = "area a\ncue c\n    | Hello.\nend cue\nend area\n";
    try folder.writeFile(io, .{ .sub_path = "tale/story.krt", .data = story });
    const deal_schema =
        \\$ = Deal
        \\struct Deal {
        \\    reward: Reward,
        \\    mood: Mood,
        \\    union Reward {
        \\        nothing,
        \\        gold: Purse,
        \\        struct Purse { coins: int }
        \\    }
        \\    /// kreate: enum
        \\    union Mood {
        \\        glad,
        \\        struct Unused { n: int }
        \\    }
        \\}
        \\
    ;
    try folder.writeFile(io, .{ .sub_path = "tale/deal.ziggy-schema", .data = deal_schema });
    const data = ".reward = .gold(.{ .coins = 3 }),\n.mood = .glad,\n";
    try folder.writeFile(io, .{ .sub_path = "tale/deal.ziggy", .data = data });
    const printed = run(arena, folder, &.{ "bind", "--zig", "tale" });
    try testing.expectEqualStrings("", printed.err);
    const nested =
        \\        pub const Deal = struct {
        \\            reward: story.data.deal.Deal.Reward,
        \\            mood: story.Mood,
        \\
        \\            pub const Reward = union(enum) {
        \\                nothing,
        \\                gold: story.data.deal.Deal.Reward.Purse,
        \\
        \\                pub const Purse = struct {
        \\                    coins: i32,
        \\                };
        \\            };
        \\        };
        \\
    ;
    errdefer std.debug.print("{s}\n", .{printed.out});
    try testing.expect(std.mem.indexOf(u8, printed.out, nested) != null);
    try testing.expect(std.mem.indexOf(u8, printed.out, "Unused") == null);
}

test "kreate bind refuses what Zig can't name or type, each at its place" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var temporary = testing.tmpDir(.{});
    defer temporary.cleanup();
    const source =
        \\enum Level: .low, .high
        \\enum Animal: .moth
        \\extern function anyone = [.moth, .low]
        \\extern routine give(what, count: int)
        \\
    ;
    try temporary.dir.writeFile(testing.io, .{ .sub_path = "tale.krt", .data = source });
    const refused = run(arena, temporary.dir, &.{ "bind", "--zig", "tale.krt", "-o", "a.zig" });
    try testing.expectEqual(.failed, refused.status);
    const expected_errors = "tale.krt:1:6: the bindings have a 'Level' of their own: " ++
        "give the enum another name\n" ++
        "tale.krt:3:17: 'anyone' gives no type a Zig host can return: a number, a truth " ++
        "value, a text or items of one enum\n" ++
        "tale.krt:4:21: the parameter 'what' of the extern 'give' has no type: a Zig host " ++
        "needs one\n";
    try testing.expectEqualStrings(expected_errors, refused.err);
    try testing.expectError(
        error.FileNotFound,
        temporary.dir.statFile(testing.io, "a.zig", .{}),
    );
    try testing.expectEqual(.usage, run(arena, temporary.dir, &.{ "bind", "tale.krt" }).status);
}

test "kreate bind refuses samples/story, whose give(what) takes the items of two enums" {
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    var samples = try std.Io.Dir.cwd().openDir(testing.io, "../samples", .{});
    defer samples.close(testing.io);
    const refused = run(arena_state.allocator(), samples, &.{ "bind", "--zig", "story" });
    try testing.expectEqual(.failed, refused.status);
    try testing.expectEqualStrings("", refused.out);
    try testing.expectEqual(2, std.mem.count(u8, refused.err, "the parameter 'what'"));
}
